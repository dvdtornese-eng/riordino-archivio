// PausaTests.swift
// Prove della PAUSA chiesta dall'interfaccia (passo 9, spec § 10): copia nuova, riordino sul posto e annullamento
// si fermano solo fra un file e l'altro (nessun temporaneo, nessun «intento» senza «fatto»), e rilanciati finiscono
// con lo stesso risultato di un lavoro mai fermato. In più: l'avanzamento ha le sue fasi in ordine (file, viste,
// posta, verifica) e i numeri non tornano mai indietro. Sempre su copie dell'archivio finto in cartelle temporanee.

import XCTest
@testable import MotoreRiordino

final class PausaTests: XCTestCase {

    // MARK: - aiuti

    private func sorgente(_ sotto: String) throws -> URL {
        try ArchivioFinto.condiviso.cartella().appendingPathComponent(sotto)
    }

    private func opzioniCopia(_ dest: URL) -> OpzioniEsecuzione {
        var p = OpzioniPiano()
        p.fusoOrario = TimeZone(identifier: "Europe/Rome")!
        p.destinazione = dest
        var o = OpzioniEsecuzione(piano: p)
        o.margine = 0
        o.tentaCloni = false
        return o
    }

    private func opzioniSulPosto(_ backup: URL) -> OpzioniSulPosto {
        var p = OpzioniPiano()
        p.fusoOrario = TimeZone(identifier: "Europe/Rome")!
        p.destinazione = backup.appendingPathComponent("Riordinato")
        var o = OpzioniSulPosto(piano: p)
        o.consenso = Registro.parolaConsenso
        o.margine = 0
        o.tentaCloni = false
        return o
    }

    /// Una pausa che si accende quando l'avanzamento arriva a `dopo` file.
    private func pausaDopo(_ dopo: Int) -> (RichiestaPausa, (Avanzamento) -> Void) {
        let pausa = RichiestaPausa()
        return (pausa, { a in if a.fase == .file && a.fileFatti >= dopo { pausa.chiedi() } })
    }

    /// I temporanei del programma rimasti nella cartella (dopo una pausa non ce ne devono essere).
    private func temporanei(_ cartella: URL) -> [String] {
        var r: [String] = []
        guard let giro = FileManager.default.enumerator(atPath: cartella.path) else { return r }
        while let relativo = giro.nextObject() as? String {
            if Percorsi.nome(relativo).hasPrefix(Recinto.prefissoTemporaneo) { r.append(relativo) }
        }
        return r
    }

    /// Nel registro ogni «intento» di un file ha il suo «fatto» e il suo «verificato» (o un «errore»): niente a metà.
    private func registroSenzaMeta(_ dest: URL, file: StaticString = #filePath, line: UInt = #line) {
        guard let lettura = LetturaRegistro.leggi(destinazione: dest) else {
            return XCTFail("registro illeggibile", file: file, line: line)
        }
        XCTAssertEqual(lettura.illeggibili, 0, file: file, line: line)
        for (k, s) in lettura.stati where s.tentativi > 0 {
            if case .file = k {
                XCTAssertTrue(s.verificato != nil || s.errore != nil, "\(k) lasciato a metà dalla pausa", file: file, line: line)
            }
        }
    }

    // MARK: - copia nuova

    func testCopiaInPausaFraUnFileELAltroERipresa() throws {
        let c = try CartellaProva()
        let intera = c.url.appendingPathComponent("intera")
        let r0 = try Esecutore.copia(cartella: sorgente("takeout"), opzioni: opzioniCopia(intera))
        XCTAssertEqual(r0.stato, .completa, r0.spiegazione)

        let dest = c.url.appendingPathComponent("in-pausa")
        let (pausa, segui) = pausaDopo(7)
        var o = opzioniCopia(dest)
        o.pausa = pausa
        XCTAssertThrowsError(try Esecutore.copia(cartella: sorgente("takeout"), opzioni: o, avanzamento: segui)) { e in
            XCTAssertTrue(e is PausaRichiesta, "\(e)")
        }
        XCTAssertEqual(temporanei(dest), [], "la pausa non lascia temporanei")
        registroSenzaMeta(dest)
        let provati = LetturaRegistro.leggi(destinazione: dest)!.stati.filter { $0.value.tentativi > 0 }.count
        XCTAssertEqual(provati, 7, "si ferma subito dopo il settimo file, non prima e non dopo")

        // ripresa: un giro nuovo, senza pausa, finisce come la copia intera
        let r = try Esecutore.copia(cartella: sorgente("takeout"), opzioni: opzioniCopia(dest))
        XCTAssertEqual(r.stato, .completa, r.spiegazione)
        XCTAssertTrue(r.ripresa)
        XCTAssertEqual(r.giri, 2)
        XCTAssertEqual(r.conti?.tornano, true)
        XCTAssertEqual(try SulPostoTests.senzaIndice(EsecutoreTests.albero(dest)),
                       try SulPostoTests.senzaIndice(EsecutoreTests.albero(intera)))
    }

    func testPausaChiestaPrimaDiCominciareNonScriveFile() throws {
        let c = try CartellaProva()
        let dest = c.url.appendingPathComponent("subito")
        let pausa = RichiestaPausa()
        pausa.chiedi()
        var o = opzioniCopia(dest)
        o.pausa = pausa
        XCTAssertThrowsError(try Esecutore.copia(cartella: sorgente("takeout"), opzioni: o)) { XCTAssertTrue($0 is PausaRichiesta) }
        // solo i dati di lavoro: nessun file del piano
        XCTAssertEqual(try EsecutoreTests.albero(dest), [:])
        let r = try Esecutore.copia(cartella: sorgente("takeout"), opzioni: opzioniCopia(dest))
        XCTAssertEqual(r.stato, .completa, r.spiegazione)
    }

    func testFasiDellAvanzamentoInOrdine() throws {
        let c = try CartellaProva()
        let dest = c.url.appendingPathComponent("fasi")
        var visti: [Avanzamento] = []
        let r = try Esecutore.copia(cartella: sorgente("takeout"), opzioni: opzioniCopia(dest)) { visti.append($0) }
        XCTAssertEqual(r.stato, .completa, r.spiegazione)
        // le fasi arrivano in quest'ordine, ognuna una volta sola come blocco
        var fasi: [FaseAvanzamento] = []
        for a in visti where fasi.last != a.fase { fasi.append(a.fase) }
        XCTAssertEqual(fasi, [.file, .viste, .posta, .verifica])
        // i numeri non tornano mai indietro e finiscono al totale
        for (a, b) in zip(visti, visti.dropFirst()) {
            XCTAssertLessThanOrEqual(a.fileFatti, b.fileFatti)
            XCTAssertLessThanOrEqual(a.byteFatti, b.byteFatti)
        }
        let ultimo = try XCTUnwrap(visti.last)
        XCTAssertEqual(ultimo.fileFatti, ultimo.fileTotali)
        XCTAssertEqual(ultimo.byteFatti, ultimo.byteTotali)
        XCTAssertEqual(visti.first?.fileFatti, 0, "il primo avanzamento dice il totale prima di cominciare")
    }

    // MARK: - sul posto

    func testSulPostoInPausaERipresoConIlConsenso() throws {
        let c = try CartellaProva()
        let intero = c.url.appendingPathComponent("intero")
        try FileManager.default.copyItem(at: sorgente("takeout"), to: intero)
        let r0 = try SulPosto.riordina(cartella: intero, opzioni: opzioniSulPosto(intero))
        XCTAssertEqual(r0.stato, .completo, r0.spiegazione)

        let backup = c.url.appendingPathComponent("backup")
        try FileManager.default.copyItem(at: sorgente("takeout"), to: backup)
        let zipPrima = try FileManager.default.contentsOfDirectory(atPath: backup.path).filter { $0.hasSuffix(".zip") }.sorted()
        let (pausa, segui) = pausaDopo(3)
        var o = opzioniSulPosto(backup)
        o.pausa = pausa
        XCTAssertThrowsError(try SulPosto.riordina(cartella: backup, opzioni: o, avanzamento: segui)) {
            XCTAssertTrue($0 is PausaRichiesta, "\($0)")
        }
        let dest = backup.appendingPathComponent("Riordinato")
        XCTAssertEqual(temporanei(backup), [])
        registroSenzaMeta(dest)
        // a metà del primo zip: nessuno zip è stato tolto
        let zipDopo = try FileManager.default.contentsOfDirectory(atPath: backup.path).filter { $0.hasSuffix(".zip") }.sorted()
        XCTAssertEqual(zipDopo, zipPrima)

        // senza la parola, la ripresa è solo un'anteprima: il consenso vale per un giro
        var senza = opzioniSulPosto(backup)
        senza.consenso = nil
        XCTAssertEqual(try SulPosto.riordina(cartella: backup, opzioni: senza).stato, .anteprima)
        // con la parola riprende e finisce come un riordino mai fermato
        let r = try SulPosto.riordina(cartella: backup, opzioni: opzioniSulPosto(backup))
        XCTAssertEqual(r.stato, .completo, r.spiegazione)
        XCTAssertEqual(r.giri, 2)
        XCTAssertEqual(r.zipTolti.file, r0.zipTolti.file)
        XCTAssertEqual(try SulPostoTests.senzaIndice(EsecutoreTests.albero(dest)),
                       try SulPostoTests.senzaIndice(EsecutoreTests.albero(intero.appendingPathComponent("Riordinato"))))
        let fasi = LetturaRegistro.leggi(destinazione: dest)!.righe.map(\.fase)
        XCTAssertEqual(fasi.filter { $0 == .consenso }.count, 2, "un consenso per ogni giro")
    }

    // MARK: - annullamento

    func testAnnullamentoInPausaERipreso() throws {
        let c = try CartellaProva()
        let dest = c.url.appendingPathComponent("da-annullare")
        XCTAssertEqual(try Esecutore.copia(cartella: sorgente("takeout"), opzioni: opzioniCopia(dest)).stato, .completa)
        let (pausa, segui) = pausaDopo(5)
        var o = OpzioniAnnullamento()
        o.esegui = true
        o.pausa = pausa
        XCTAssertThrowsError(try Annullatore.annulla(destinazione: dest, opzioni: o, avanzamento: segui)) {
            XCTAssertTrue($0 is PausaRichiesta, "\($0)")
        }
        // ogni «togli» ha il suo «tolto»: niente a metà
        let righe = LetturaRegistro.leggi(destinazione: dest)!.righe
        XCTAssertEqual(righe.filter { $0.fase == .togli }.count, righe.filter { $0.fase == .tolto }.count)
        XCTAssertFalse(try EsecutoreTests.albero(dest).isEmpty, "si è fermato prima della fine")

        var avanti: [Avanzamento] = []
        var o2 = OpzioniAnnullamento()
        o2.esegui = true
        let r = try Annullatore.annulla(destinazione: dest, opzioni: o2) { avanti.append($0) }
        XCTAssertEqual(r.stato, .completo, r.spiegazione)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dest.path), [Recinto.cartellaLavoro])
        XCTAssertEqual(avanti.last?.fileFatti, avanti.last?.fileTotali)
        XCTAssertGreaterThan(avanti.last?.fileTotali ?? 0, 0)
    }

    func testRichiestaPausaDaUnAltroThread() throws {
        let pausa = RichiestaPausa()
        XCTAssertFalse(pausa.chiesta)
        let fatto = expectation(description: "chiesta da un altro thread")
        DispatchQueue.global().async {
            pausa.chiedi()
            fatto.fulfill()
        }
        wait(for: [fatto], timeout: 5)
        XCTAssertTrue(pausa.chiesta)
    }
}
