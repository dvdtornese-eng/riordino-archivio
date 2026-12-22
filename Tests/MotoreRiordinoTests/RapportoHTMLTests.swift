// RapportoHTMLTests.swift
// Prove di «RAPPORTO.html» e dell'accettazione (spec § 12) sull'archivio finto di prove/crea-archivio-finto.py: i
// nomi cattivi non diventano HTML, la pagina si riscrive a ogni giro, un file dell'utente con quel nome non si tocca,
// accettare scrive l'ora nel registro e nella pagina senza cambiare nulla del risultato (e un altro giro o un
// annullamento la fanno decadere), l'annullamento toglie la pagina solo se è ancora quella del programma.

import XCTest
@testable import MotoreRiordino

final class RapportoHTMLTests: XCTestCase {

    // MARK: - aiuti

    private func sorgente(_ sotto: String) throws -> URL {
        try ArchivioFinto.condiviso.cartella().appendingPathComponent(sotto)
    }

    private func opzioniPiano(_ dest: URL) -> OpzioniPiano {
        var p = OpzioniPiano()
        p.fusoOrario = TimeZone(identifier: "Europe/Rome")!
        p.schemaFoto = .annoMese
        p.destinazione = dest
        return p
    }

    /// Le stesse opzioni fisse delle prove dell'Esecutore (fuso di Roma, niente margine, niente cloni).
    private func opzioni(_ dest: URL) -> OpzioniEsecuzione {
        var o = OpzioniEsecuzione(piano: opzioniPiano(dest))
        o.margine = 0
        o.tentaCloni = false
        return o
    }

    @discardableResult
    private func copia(_ dest: URL) throws -> RapportoCopia {
        try Esecutore.copia(cartella: sorgente("takeout"), opzioni: opzioni(dest))
    }

    @discardableResult
    private func annulla(_ dest: URL, si: Bool = true) throws -> RapportoAnnullamento {
        var o = OpzioniAnnullamento()
        o.esegui = si
        o.margine = 0
        return try Annullatore.annulla(destinazione: dest, opzioni: o)
    }

    private func pagina(_ dest: URL) throws -> String {
        try String(contentsOf: dest.appendingPathComponent(RapportoHTML.nomeFile), encoding: .utf8)
    }

    private func esiste(_ url: URL) -> Bool { SulPostoTests.esiste(url) }

    /// Aggiunge una riga in fondo alla pagina, come farebbe l'utente.
    private func cambiaLaPagina(_ dest: URL) throws -> Data {
        let url = dest.appendingPathComponent(RapportoHTML.nomeFile)
        var dati = try Data(contentsOf: url)
        dati.append(contentsOf: Array("una nota mia\n".utf8))
        try dati.write(to: url)
        return dati
    }

    // MARK: - la pagina da sola

    func testINomiCattiviNonDiventanoHTML() {
        let cattivo = "<b>&\""
        var r = RapportoCopia(sorgente: "/tmp/" + cattivo, destinazione: "/tmp/r " + cattivo, stato: .daControllare,
                              codice: 7, spiegazione: "<script>alert(1)</script>")
        r.nomiCambiati = [VoceSpiegata(da: cattivo + ".jpg", a: cattivo + " (2).jpg", perche: "<i>perché</i>")]
        r.fileEstranei = [cattivo + ".txt"]
        r.problemi = [Problema(gravita: .avviso, codice: "prova", messaggio: "<script>no</script>", quanti: 1)]
        let html = String(decoding: RapportoHTML.html(r, accettato: nil), as: UTF8.self)
        XCTAssertFalse(html.contains("<script"), html)
        XCTAssertFalse(html.contains("<b>"), html)
        XCTAssertFalse(html.contains("<i>"), html)
        XCTAssertTrue(html.contains("&lt;b&gt;&amp;&quot;.jpg"), html)
        XCTAssertTrue(html.contains("href=\"./%3Cb%3E%26%22.txt\""), html)
        XCTAssertTrue(html.hasPrefix("<!DOCTYPE html>\n<html lang=\"it\">"))
        XCTAssertTrue(html.contains("prefers-color-scheme: dark"))
        XCTAssertFalse(html.contains("id=\"accettazione\""))
        XCTAssertEqual(RapportoHTML.html(r, accettato: nil), RapportoHTML.html(r, accettato: nil))
    }

    func testGliElenchiLunghiSiTagliano() {
        var r = RapportoCopia(sorgente: "/tmp/s", destinazione: "/tmp/d", stato: .completa, codice: 0, spiegazione: "ok")
        r.nomiCambiati = (1...250).map { VoceSpiegata(da: "da-\($0)-fine", a: "a-\($0)", perche: "nome doppio") }
        let html = String(decoding: RapportoHTML.html(r, accettato: "2026-01-02T03:04:05Z"), as: UTF8.self)
        XCTAssertTrue(html.contains("data-conto=\"nomi-cambiati\">250<"))
        XCTAssertTrue(html.contains("da-200-fine"))
        XCTAssertFalse(html.contains("da-201-fine"))
        XCTAssertTrue(html.contains("… e altri 50 (elenco completo in <code>.riordino/rapporto.json</code>)"))
        XCTAssertTrue(html.contains("id=\"accettazione\""))
        XCTAssertTrue(html.contains("datetime=\"2026-01-02T03:04:05Z\""))
    }

    // MARK: - scriverla senza toccare i file dell'utente

    func testUnFileDellUtenteConQuelNomeNonSiTocca() throws {
        let c = try CartellaProva()
        let dest = c.url.appendingPathComponent("D")
        let recinto = try Recinto(destinazione: dest, sorgente: c.url.appendingPathComponent("S"), crea: true)
        let url = dest.appendingPathComponent(RapportoHTML.nomeFile)
        try Data("mio".utf8).write(to: url)
        XCTAssertFalse(try recinto.scriviRapportoHTML(Array("del programma".utf8)))
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "mio")

        // un collegamento non si segue e non si sostituisce
        try FileManager.default.removeItem(at: url)
        let altro = try c.scrivi("altro.txt", Array("altro".utf8))
        try FileManager.default.createSymbolicLink(at: url, withDestinationURL: altro)
        XCTAssertFalse(try recinto.scriviRapportoHTML(Array("del programma".utf8)))
        XCTAssertEqual(try String(contentsOf: altro, encoding: .utf8), "altro")
    }

    func testSiRiscriveSoloLaPaginaDelProgramma() throws {
        let c = try CartellaProva()
        let dest = c.url.appendingPathComponent("D")
        let recinto = try Recinto(destinazione: dest, sorgente: c.url.appendingPathComponent("S"), crea: true)
        let url = dest.appendingPathComponent(RapportoHTML.nomeFile)
        XCTAssertTrue(try recinto.scriviRapportoHTML(Array("uno".utf8)))
        XCTAssertTrue(try recinto.scriviRapportoHTML(Array("due".utf8)))
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "due")
        // interruzione fra l'impronta e la pagina: c'è ancora quella di prima, e si riconosce
        let record = "{\"precedente\":\"\(EsecutoreTests.sha(Array("due".utf8)))\",\"sha256\":\"0\"}"
        try recinto.scriviDatoDiLavoro(RapportoHTML.datoImpronta, Array(record.utf8), sostituisci: true)
        XCTAssertTrue(try recinto.scriviRapportoHTML(Array("tre".utf8)))
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "tre")
        let lavoro = try FileManager.default.contentsOfDirectory(atPath: dest.appendingPathComponent(".riordino").path)
        XCTAssertFalse(lavoro.contains { $0.hasPrefix(Recinto.prefissoTemporaneo) }, "\(lavoro)")
    }

    // MARK: - dopo un giro

    func testLaPaginaNasceConLaCopiaESiRiscriveAlSecondoGiro() throws {
        let c = try CartellaProva()
        let dest = c.url.appendingPathComponent("R")
        let r = try copia(dest)
        XCTAssertEqual(r.stato, .completa, r.spiegazione)
        XCTAssertFalse(r.problemi.contains { $0.codice.hasPrefix("rapporto-html") })
        let prima = try pagina(dest)
        XCTAssertTrue(prima.contains("data-conto=\"prima-file\">74<"), prima)
        XCTAssertTrue(prima.contains("data-conto=\"dopo-file\">71<"), prima)
        XCTAssertTrue(prima.contains("href=\"./Viste.html\""))
        XCTAssertTrue(prima.contains("riordino accetta --destinazione"))
        XCTAssertFalse(prima.contains("id=\"accettazione\""))
        XCTAssertFalse(prima.contains("ha ripreso"))

        let ancora = try copia(dest)
        XCTAssertEqual(ancora.stato, .completa, ancora.spiegazione)
        XCTAssertTrue(ancora.fileEstranei.isEmpty, "\(ancora.fileEstranei)")
        XCTAssertFalse(ancora.problemi.contains { $0.codice.hasPrefix("rapporto-html") })
        XCTAssertTrue(try pagina(dest).contains("ha ripreso"))
    }

    func testLaPaginaCambiataDallUtenteResta() throws {
        let c = try CartellaProva()
        let dest = c.url.appendingPathComponent("R")
        try copia(dest)
        let mia = try cambiaLaPagina(dest)
        let r = try copia(dest)
        XCTAssertEqual(r.stato, .completa, r.spiegazione)
        XCTAssertEqual(try Data(contentsOf: dest.appendingPathComponent(RapportoHTML.nomeFile)), mia)
        XCTAssertEqual(r.problemi.first { $0.codice == "rapporto-html-non-toccato" }?.gravita, .info)
        XCTAssertEqual(r.fileEstranei, [RapportoHTML.nomeFile])
    }

    // MARK: - accettare

    func testAccettareScriveLOraENonCambiaNulla() throws {
        let c = try CartellaProva()
        let dest = c.url.appendingPathComponent("R")
        try copia(dest)
        XCTAssertNil(Accettazione.stato(destinazione: dest))
        let file = try EsecutoreTests.albero(dest, date: true)

        let ora = try Accettazione.registra(destinazione: dest)
        XCTAssertEqual(Accettazione.stato(destinazione: dest), ora)
        XCTAssertTrue(try pagina(dest).contains("datetime=\"\(ora)\""))
        XCTAssertTrue(try pagina(dest).contains("id=\"accettazione\""))
        XCTAssertFalse(try pagina(dest).contains("riordino accetta --destinazione"))
        XCTAssertEqual(try EsecutoreTests.albero(dest, date: true), file)
        let righe = try EsecutoreTests.righe(dest)
        XCTAssertEqual(righe.last?.fase, .accettato)
        XCTAssertEqual(righe.last?.t, ora)

        // di nuovo: la stessa ora, nessuna riga in più
        XCTAssertEqual(try Accettazione.registra(destinazione: dest), ora)
        XCTAssertEqual(try EsecutoreTests.righe(dest).count, righe.count)

        // un altro giro la fa decadere, e si può accettare di nuovo
        try copia(dest)
        XCTAssertNil(Accettazione.stato(destinazione: dest))
        XCTAssertFalse(try pagina(dest).contains("id=\"accettazione\""))
        _ = try Accettazione.registra(destinazione: dest)
        XCTAssertNotNil(Accettazione.stato(destinazione: dest))
    }

    func testQuandoNonSiPuoAccettare() throws {
        let c = try CartellaProva()
        func rifiutato(_ dest: URL, _ parola: String) {
            XCTAssertThrowsError(try Accettazione.registra(destinazione: dest)) {
                XCTAssertTrue("\($0)".contains(parola), "\($0)")
            }
            XCTAssertNil(Accettazione.stato(destinazione: dest))
        }
        rifiutato(c.url.appendingPathComponent("non-c-è"), "non esiste")
        rifiutato(c.url, "non c'è un risultato")

        // interrotto
        let interrotta = c.url.appendingPathComponent("I")
        var o = opzioni(interrotta)
        o.interruzione = Interruzione(dopoFile: 5)
        XCTAssertThrowsError(try Esecutore.copia(cartella: sorgente("takeout"), opzioni: o))
        rifiutato(interrotta, "non è arrivato in fondo")

        // un'altra esecuzione tiene la cartella
        let dest = c.url.appendingPathComponent("R")
        try copia(dest)
        let recinto = try Recinto(destinazione: dest, sorgente: sorgente("takeout"), crea: false)
        let blocco = try recinto.blocca()
        if blocco.attivo { rifiutato(dest, "sta lavorando") }
        withExtendedLifetime(blocco) {}

        // annullato
        let annullata = c.url.appendingPathComponent("A")
        try copia(annullata)
        _ = try Accettazione.registra(destinazione: annullata)
        try annulla(annullata)
        rifiutato(annullata, "annullato")
    }

    // MARK: - annullare

    func testLAnnullamentoToglieLaPagina() throws {
        let c = try CartellaProva()
        let dest = c.url.appendingPathComponent("R")
        try copia(dest)
        _ = try Accettazione.registra(destinazione: dest)

        let anteprima = try annulla(dest, si: false)
        XCTAssertTrue(anteprima.fileEstranei.isEmpty, "\(anteprima.fileEstranei)")
        XCTAssertTrue(esiste(dest.appendingPathComponent(RapportoHTML.nomeFile)))
        XCTAssertNotNil(Accettazione.stato(destinazione: dest), "l'anteprima non cambia nulla")

        let u = try annulla(dest)
        XCTAssertEqual(u.stato, .completo, u.spiegazione)
        XCTAssertEqual(u.conti.conto(.tolto).file, 82, "la pagina non entra nei conti")
        XCTAssertNil(Accettazione.stato(destinazione: dest))
        XCTAssertEqual(try SulPostoTests.elenco(dest), [".riordino"])
        let righe = try EsecutoreTests.righe(dest).filter { $0.azione == "rapporto" }
        XCTAssertEqual(righe.map(\.fase), [.togli, .tolto])
    }

    func testLAnnullamentoLasciaLaPaginaCambiata() throws {
        let c = try CartellaProva()
        let dest = c.url.appendingPathComponent("R")
        try copia(dest)
        let mia = try cambiaLaPagina(dest)
        let u = try annulla(dest)
        XCTAssertEqual(u.stato, .completo, u.spiegazione)
        XCTAssertEqual(u.fileEstranei, [RapportoHTML.nomeFile])
        XCTAssertTrue(u.problemi.contains { $0.codice == "rapporto-html-cambiato" })
        XCTAssertEqual(try Data(contentsOf: dest.appendingPathComponent(RapportoHTML.nomeFile)), mia)
    }

    // MARK: - sul posto

    func testSulPostoPaginaAccettazioneEAnnullamento() throws {
        let c = try CartellaProva()
        let b = c.url.appendingPathComponent("backup")
        try FileManager.default.copyItem(at: sorgente("takeout"), to: b)
        let dest = b.appendingPathComponent("Riordinato")
        var o = OpzioniSulPosto(piano: opzioniPiano(dest))
        o.consenso = Registro.parolaConsenso
        o.margine = 0
        o.tentaCloni = false
        let r = try SulPosto.riordina(cartella: b, opzioni: o)
        XCTAssertEqual(r.stato, .completo, r.spiegazione)
        let html = try pagina(dest)
        XCTAssertTrue(html.contains("data-conto=\"estratti-file\">71<"), html)
        XCTAssertTrue(html.contains("data-conto=\"zip-tolti\">3<"), html)
        XCTAssertTrue(html.contains("data-conto=\"zip-rimasti\">1<"), html)
        XCTAssertTrue(html.contains(SulPostoTests.zipIncompleto))

        let ora = try Accettazione.registra(destinazione: dest)
        XCTAssertEqual(Accettazione.stato(destinazione: dest), ora)
        XCTAssertTrue(try pagina(dest).contains("datetime=\"\(ora)\""))

        let u = try annulla(dest)
        XCTAssertEqual(u.stato, .completo, u.spiegazione)
        XCTAssertNil(Accettazione.stato(destinazione: dest))
        XCTAssertEqual(try SulPostoTests.elenco(dest), [".riordino"])
    }
}
