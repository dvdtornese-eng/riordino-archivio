// SulPostoTests.swift
// Prove del riordino SUL POSTO (passo 6, spec § 9.2-9.4) e del suo annullamento. Ogni prova lavora su una COPIA
// dell'archivio finto in una cartella temporanea, mai sull'originale: il riordino sul posto cambia il backup.
// Si prova: senza consenso niente si tocca; i file sciolti si spostano (stesso file, stessa impronta); gli zip si
// svuotano, si verificano e si tolgono solo con il consenso; uno zip con un file che non torna resta; interruzioni e
// ripresa (anche a metà di uno zip e fra la rimozione di uno zip e la sua riga); annullamento con gli zip ancora lì
// (backup identico) e dopo averli tolti (nessun file perso: tornano come cartelle); conti per file; spazio che non
// basta; ordine degli zip; destinazioni rifiutate; il Recinto sul posto.

import XCTest
@testable import MotoreRiordino
#if canImport(Glibc)
import Glibc
#elseif canImport(Darwin)
import Darwin
#endif

final class SulPostoTests: XCTestCase {

    // MARK: - aiuti

    /// Una copia di una parte dell'archivio finto, in una cartella temporanea che sparisce con `CartellaProva`.
    private func copia(_ sotto: String) throws -> (CartellaProva, URL) {
        let c = try CartellaProva()
        let backup = c.url.appendingPathComponent("backup")
        try FileManager.default.copyItem(at: try ArchivioFinto.condiviso.cartella().appendingPathComponent(sotto), to: backup)
        return (c, backup)
    }

    /// Opzioni fisse (fuso di Roma, niente margine, niente cloni: le prove non dipendono dal disco del computer).
    private func opzioni(_ backup: URL, consenso: String? = Registro.parolaConsenso,
                         destinazione nome: String = "Riordinato") -> OpzioniSulPosto {
        var p = OpzioniPiano()
        p.fusoOrario = TimeZone(identifier: "Europe/Rome")!
        p.schemaFoto = .annoMese
        p.destinazione = backup.appendingPathComponent(nome)
        var o = OpzioniSulPosto(piano: p)
        o.consenso = consenso
        o.margine = 0
        o.tentaCloni = false
        return o
    }

    private func riordina(_ backup: URL, _ o: OpzioniSulPosto? = nil) throws -> RapportoSulPosto {
        try SulPosto.riordina(cartella: backup, opzioni: o ?? opzioni(backup))
    }

    private func annulla(_ dest: URL, esegui: Bool = true, margine: UInt64 = 0,
                         _ cambia: ((inout OpzioniAnnullamento) -> Void)? = nil) throws -> RapportoAnnullamento {
        var o = OpzioniAnnullamento()
        o.esegui = esegui
        o.margine = margine
        cambia?(&o)
        return try Annullatore.annulla(destinazione: dest, opzioni: o)
    }

    /// Ogni file sotto `cartella`, fuori dalla cartella del risultato: percorso → SHA-256 e numero del file (inode).
    static func fotografia(_ cartella: URL, fuori: String = "Riordinato") throws -> [String: String] {
        var r: [String: String] = [:]
        guard let giro = FileManager.default.enumerator(atPath: cartella.path) else { return r }
        while let relativo = giro.nextObject() as? String {
            if relativo == fuori { giro.skipDescendants(); continue }
            guard (giro.fileAttributes?[.type] as? FileAttributeType) == .typeRegular else { continue }
            let url = cartella.appendingPathComponent(relativo)
            r[Percorsi.nfc(relativo)] = try EsecutoreTests.sha(file: url) + " " + String(EsecutoreTests.inode(url.path) ?? 0)
        }
        return r
    }

    /// I contenuti di un backup, per il «da» del piano («zip!percorso» o percorso del file sciolto): SHA-256.
    static func contenuti(_ cartella: URL) throws -> [String: String] {
        let inv = try Inventario.crea(cartella: cartella)
        let lettore = LettoreContenuti(inv)
        var r: [String: String] = [:]
        for e in inv.elementi {
            let da = e.archivio.map { inv.archivi[$0].nome + "!" + e.percorso } ?? e.percorso
            if r[da] == nil { r[da] = EsecutoreTests.sha(try lettore.leggi(e)) }
        }
        return r
    }

    /// Il risultato senza «Viste.html» (che nomina la cartella del backup, diversa da una prova all'altra) e senza
    /// «RAPPORTO.html» (che racconta il giro: cambia alla ripresa).
    static func senzaIndice(_ a: [String: String]) -> [String: String] {
        a.filter { $0.key != NomiRisultato.indiceViste && Percorsi.nome($0.key) != RapportoHTML.nomeFile }
    }

    static func esiste(_ url: URL) -> Bool {
        var st = stat()
        return lstat(url.path, &st) == 0
    }

    static func elenco(_ url: URL) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: url.path).sorted()
    }

    /// Cambia un byte nei dati del primo file (non piccolo) dello zip: l'elenco resta giusto, il contenuto no.
    static func guasta(_ url: URL) throws {
        var d = [UInt8](try Data(contentsOf: url))
        var i = 0
        while i + 30 <= d.count {
            guard d[i] == 0x50, d[i + 1] == 0x4b, d[i + 2] == 3, d[i + 3] == 4 else { i += 1; continue }
            let compresso = Int(d[i + 18]) | Int(d[i + 19]) << 8 | Int(d[i + 20]) << 16 | Int(d[i + 21]) << 24
            let n = Int(d[i + 26]) | Int(d[i + 27]) << 8
            let m = Int(d[i + 28]) | Int(d[i + 29]) << 8
            let inizio = i + 30 + n + m
            if compresso > 16, inizio + compresso <= d.count {
                d[inizio + compresso / 2] ^= 0x5A
                try Data(d).write(to: url)
                return
            }
            i = inizio
        }
        XCTFail("nessun file da guastare in \(url.lastPathComponent)")
    }

    static let zipTolti = ["takeout-20261201T101500Z-001.zip", "takeout-20261201T101500Z-002.zip",
                           "takeout-20261201T101500Z-004.zip"]
    static let zipIncompleto = "takeout-20261201T101500Z-005.zip"

    // MARK: - senza consenso: niente si tocca

    func testSenzaConsensoSoloAnteprima() throws {
        let (c, b) = try copia("takeout")
        let prima = try Self.fotografia(b)
        let r = try riordina(b, opzioni(b, consenso: nil))
        XCTAssertEqual(r.stato, .anteprima, r.spiegazione)
        XCTAssertEqual(r.codice, 0)
        XCTAssertFalse(r.consenso)
        XCTAssertEqual(r.avvertenze, SulPosto.avvertenze)
        XCTAssertEqual(r.daEstrarre?.file, 71)
        XCTAssertEqual(r.daSpostare?.file, 0)
        XCTAssertEqual(r.zip.filter { $0.esito == .daTogliere }.map(\.nome).sorted(), Self.zipTolti)
        XCTAssertEqual(r.zip.first { $0.nome == Self.zipIncompleto }?.esito, .resta)
        let spazio = try XCTUnwrap(r.spazio)
        let dimensioni = try Self.zipTolti.map { try FileManager.default.attributesOfItem(atPath: b.appendingPathComponent($0).path)[.size] as! UInt64 }
        XCTAssertEqual(spazio.liberabili, dimensioni.reduce(0, +))
        XCTAssertGreaterThan(spazio.picco, 0)
        // niente è cambiato, e la cartella del risultato non è nata
        XCTAssertEqual(try Self.fotografia(b), prima)
        XCTAssertFalse(Self.esiste(b.appendingPathComponent("Riordinato")))
        XCTAssertTrue(TestoSulPosto.testo(r).contains("Nel backup non è stato scritto, spostato o cancellato nulla."))

        // la parola sbagliata (anche solo in minuscolo) non fa lavorare
        for parola in ["riordina", "SI", ""] {
            let s = try riordina(b, opzioni(b, consenso: parola))
            XCTAssertEqual(s.stato, .rifiutato, parola)
            XCTAssertEqual(s.codice, 1, parola)
            XCTAssertEqual(try Self.fotografia(b), prima, parola)
            XCTAssertFalse(Self.esiste(b.appendingPathComponent("Riordinato")), parola)
        }
        withExtendedLifetime(c) {}
    }

    // MARK: - riordino completo

    func testRiordinoCompletoConConsenso() throws {
        let (c, b) = try copia("takeout")
        let incompleto = try EsecutoreTests.sha(file: b.appendingPathComponent(Self.zipIncompleto))
        let r = try riordina(b)
        XCTAssertEqual(r.stato, .completo, r.spiegazione)
        XCTAssertEqual(r.codice, 0)
        XCTAssertTrue(r.consenso)
        XCTAssertEqual(r.estratti.file, 71)
        XCTAssertEqual(r.spostati.file, 0)
        XCTAssertEqual(r.zipTolti.file, 3)
        // conti per file: ogni file del piano ha un esito solo
        let conti = try XCTUnwrap(r.conti)
        XCTAssertTrue(conti.tornano)
        XCTAssertEqual(conti.prima.file, 74)
        XCTAssertEqual(conti.perEsito["scritto"]?.file, 71)
        XCTAssertEqual(conti.perEsito["doppione"]?.file, 3)
        XCTAssertEqual(conti.perEsito.values.reduce(0) { $0 + $1.file }, conti.prima.file)
        XCTAssertEqual(r.file.count, 74)
        // nel backup restano solo lo zip incompleto (identico) e il risultato
        XCTAssertEqual(try Self.elenco(b), ["Riordinato", Self.zipIncompleto])
        XCTAssertEqual(try EsecutoreTests.sha(file: b.appendingPathComponent(Self.zipIncompleto)), incompleto)
        XCTAssertEqual(r.zip.first { $0.nome == Self.zipIncompleto }?.esito, .resta)

        // il risultato è lo stesso della copia nuova dello stesso backup
        let dest = b.appendingPathComponent("Riordinato")
        var oc = OpzioniEsecuzione(piano: opzioni(b).piano)
        oc.piano.destinazione = c.url.appendingPathComponent("copia")
        oc.margine = 0
        oc.tentaCloni = false
        let rc = try Esecutore.copia(cartella: try ArchivioFinto.condiviso.cartella().appendingPathComponent("takeout"), opzioni: oc)
        XCTAssertEqual(rc.stato, .completa)
        XCTAssertEqual(Self.senzaIndice(try EsecutoreTests.albero(dest)),
                       Self.senzaIndice(try EsecutoreTests.albero(c.url.appendingPathComponent("copia"))))
        XCTAssertTrue(Self.esiste(dest.appendingPathComponent(NomiRisultato.indiceViste)))

        // il registro: il consenso prima di ogni zip tolto, «togli» prima di «tolto», ogni file verificato prima
        let righe = try EsecutoreTests.righe(dest)
        let consenso = try XCTUnwrap(righe.firstIndex { $0.fase == .consenso })
        XCTAssertEqual(righe[consenso].parola, "RIORDINA")
        let togli = righe.indices.filter { righe[$0].fase == .togli && righe[$0].azione == "zip" }
        let tolto = righe.indices.filter { righe[$0].fase == .tolto && righe[$0].azione == "zip" }
        XCTAssertEqual(togli.count, 3)
        XCTAssertEqual(tolto.count, 3)
        XCTAssertTrue(togli.allSatisfy { $0 > consenso })
        XCTAssertTrue(zip(togli, tolto).allSatisfy { $0 < $1 })
        let piano = try JSONDecoder().decode(Piano.self, from: Data(contentsOf: dest.appendingPathComponent(".riordino/piano.json")))
        for i in togli {
            let nome = righe[i].da!
            for v in piano.file where v.da.hasPrefix(nome + "!") && v.a != nil {
                let verificato = righe.firstIndex { $0.n == v.n && $0.fase == .verificato }
                XCTAssertNotNil(verificato, v.da)
                XCTAssertLessThan(verificato ?? Int.max, i, "\(v.da) verificato dopo aver tolto il suo zip")
            }
        }

        // un'analisi dopo non conta il risultato nel backup
        let a = try Analizzatore.analizza(cartella: b)
        XCTAssertEqual(a.riconoscimento.tipo, .googleTakeout)
        XCTAssertTrue(a.problemi.contains { $0.codice == "risultato-del-programma" })
        XCTAssertEqual(try Inventario.crea(cartella: b).risultati, ["Riordinato"])
        XCTAssertEqual(try Inventario.crea(cartella: b).elementi.count, 3)

        // un secondo riordino in un'altra cartella si rifiuta; rilanciare lo stesso non cambia nulla
        let foto = try Self.fotografia(b, fuori: "")
        let altro = try riordina(b, opzioni(b, destinazione: "Altro"))
        XCTAssertEqual(altro.stato, .rifiutato)
        XCTAssertEqual(altro.codice, 1)
        XCTAssertFalse(Self.esiste(b.appendingPathComponent("Altro")))
        let ancora = try riordina(b)
        XCTAssertEqual(ancora.stato, .completo, ancora.spiegazione)
        XCTAssertTrue(ancora.ripresa)
        XCTAssertEqual(ancora.fattiInQuestoGiro.file, 0)
        XCTAssertEqual(ancora.zip.filter { $0.esito == .giaTolto }.count, 3)
        XCTAssertEqual(Self.senzaIndice(try Self.fotografia(b, fuori: "")).filter { !$0.key.hasPrefix("Riordinato/.riordino/") },
                       Self.senzaIndice(foto).filter { !$0.key.hasPrefix("Riordinato/.riordino/") })
    }

    // MARK: - file sciolti

    func testFileScioltiSpostatiEAnnullati() throws {
        let (c, b) = try copia("takeout-estratto")
        let prima = try Self.fotografia(b)
        let r = try riordina(b)
        XCTAssertEqual(r.stato, .completo, r.spiegazione)
        XCTAssertEqual(r.estratti.file, 0)
        XCTAssertGreaterThan(r.spostati.file, 50)
        let dest = b.appendingPathComponent("Riordinato")
        let piano = try JSONDecoder().decode(Piano.self, from: Data(contentsOf: dest.appendingPathComponent(".riordino/piano.json")))
        var spostati = 0
        for v in piano.file {
            let valore = try XCTUnwrap(prima[Percorsi.nfc(v.da)], v.da)
            if let a = v.a {
                // lo stesso file (stesso numero), con la stessa impronta, al posto nuovo; al posto vecchio non c'è più
                let qui = dest.appendingPathComponent(a)
                XCTAssertEqual(try EsecutoreTests.sha(file: qui) + " " + String(EsecutoreTests.inode(qui.path) ?? 0), valore, v.da)
                XCTAssertFalse(Self.esiste(b.appendingPathComponent(v.da)), v.da)
                spostati += 1
            } else {
                // i doppioni sciolti restano dove sono
                XCTAssertEqual(v.destino, .doppione)
                XCTAssertTrue(Self.esiste(b.appendingPathComponent(v.da)), v.da)
            }
        }
        XCTAssertEqual(spostati, r.spostati.file)
        XCTAssertEqual(r.doppioniSciolti.file, piano.file.count - spostati)
        XCTAssertEqual(r.conti?.perEsito["scritto"]?.file, spostati)
        XCTAssertTrue(r.conti?.tornano == true)

        // annullare: anteprima che non tocca nulla, poi ogni file torna al suo posto (lo stesso file)
        let durante = try Self.fotografia(b, fuori: "")
        let anteprima = try annulla(dest, esegui: false)
        XCTAssertEqual(anteprima.stato, .anteprima, anteprima.spiegazione)
        XCTAssertEqual(anteprima.modalita, SulPosto.modalita)
        XCTAssertEqual(anteprima.conti.conto(.daRimettere).file, spostati)
        XCTAssertEqual(try Self.fotografia(b, fuori: ""), durante)
        let u = try annulla(dest)
        XCTAssertEqual(u.stato, .completo, u.spiegazione)
        XCTAssertEqual(u.codice, 0)
        XCTAssertEqual(u.conti.conto(.rimesso).file, spostati)
        XCTAssertNil(u.ripristino)
        XCTAssertEqual(try Self.fotografia(b), prima)
        XCTAssertEqual(try Self.elenco(dest), [".riordino"])
        XCTAssertFalse(TestoAnnullamento.testo(u).contains("Nel backup non è stato scritto"))
        // rilanciato: niente da fare
        let ancora = try annulla(dest)
        XCTAssertEqual(ancora.stato, .completo)
        XCTAssertEqual(ancora.conti.conto(.giaFatto).file, spostati)
        XCTAssertEqual(try Self.fotografia(b), prima)
        withExtendedLifetime(c) {}
    }

    func testFileCambiatoDopoIlRiordinoResta() throws {
        let (c, b) = try copia("takeout-estratto")
        let r = try riordina(b)
        XCTAssertEqual(r.stato, .completo, r.spiegazione)
        let dest = b.appendingPathComponent("Riordinato")
        let cambiato = try XCTUnwrap(r.file.first { $0.esito == .scritto && $0.a != nil })
        let url = dest.appendingPathComponent(cambiato.a!)
        let h = try FileHandle(forWritingTo: url)
        try h.seekToEnd()
        try h.write(contentsOf: Data("cambiato".utf8))
        try h.close()
        let u = try annulla(dest)
        XCTAssertEqual(u.stato, .daControllare, u.spiegazione)
        XCTAssertEqual(u.codice, 7)
        XCTAssertEqual(u.conti.conto(.daControllare).file, 1)
        // il file cambiato resta nel risultato, gli altri sono tornati
        XCTAssertTrue(Self.esiste(url))
        XCTAssertFalse(Self.esiste(b.appendingPathComponent(cambiato.da)))
        XCTAssertEqual(u.conti.conto(.rimesso).file, r.spostati.file - 1)
        withExtendedLifetime(c) {}
    }

    // MARK: - zip che non torna

    func testZipConUnFileGuastoResta() throws {
        let (c, b) = try copia("takeout")
        let guasto = b.appendingPathComponent("takeout-20261201T101500Z-002.zip")
        try Self.guasta(guasto)
        let impronta = try EsecutoreTests.sha(file: guasto)
        let r = try riordina(b)
        XCTAssertEqual(r.stato, .daControllare, r.spiegazione)
        XCTAssertEqual(r.codice, 7)
        XCTAssertTrue(r.file.contains { $0.esito == .daControllare && $0.da.hasPrefix("takeout-20261201T101500Z-002.zip!") })
        let z = try XCTUnwrap(r.zip.first { $0.nome == "takeout-20261201T101500Z-002.zip" })
        XCTAssertEqual(z.esito, .resta)
        XCTAssertTrue(z.controllato)
        XCTAssertEqual(try EsecutoreTests.sha(file: guasto), impronta)
        // gli altri si tolgono
        XCTAssertEqual(try Self.elenco(b), ["Riordinato", "takeout-20261201T101500Z-002.zip", Self.zipIncompleto])
        withExtendedLifetime(c) {}
    }

    func testFileCambiatoNelRisultatoPrimaDiTogliereLoZip() throws {
        let (c, b) = try copia("takeout")
        var o = opzioni(b)
        o.fermaPrimaDelloZip = 0
        XCTAssertThrowsError(try riordina(b, o)) { XCTAssertTrue($0 is InterruzioneSimulata) }
        XCTAssertEqual(try Self.elenco(b).count, 5)   // nessuno zip tolto
        // un file estratto dal primo zip da togliere viene cambiato nel risultato
        let dest = b.appendingPathComponent("Riordinato")
        let piano = try JSONDecoder().decode(Piano.self, from: Data(contentsOf: dest.appendingPathComponent(".riordino/piano.json")))
        let tenuti = Set(piano.file.compactMap(\.doppioneDi))
        let v = try XCTUnwrap(piano.file.first { $0.da.hasPrefix("takeout-20261201T101500Z-001.zip!") && $0.a != nil
            && !tenuti.contains($0.n) })
        try Data("non è più lui".utf8).write(to: dest.appendingPathComponent(v.a!))
        let r = try riordina(b)
        XCTAssertEqual(r.codice, 7, r.spiegazione)
        let z = try XCTUnwrap(r.zip.first { $0.nome == "takeout-20261201T101500Z-001.zip" })
        XCTAssertEqual(z.esito, .resta)
        XCTAssertTrue(z.controllato)
        XCTAssertTrue(Self.esiste(b.appendingPathComponent("takeout-20261201T101500Z-001.zip")))
        withExtendedLifetime(c) {}
    }

    // MARK: - interruzioni e ripresa

    func testInterruzioniERipresa() throws {
        let (c0, b0) = try copia("takeout")
        let riferimento = try riordina(b0)
        XCTAssertEqual(riferimento.stato, .completo, riferimento.spiegazione)
        let atteso = Self.senzaIndice(try EsecutoreTests.albero(b0.appendingPathComponent("Riordinato")))
        let rimasti = try Self.elenco(b0)
        let casi: [(String, (inout OpzioniSulPosto) -> Void)] = [
            ("a metà del primo file", { $0.interruzione = Interruzione(dopoFile: 0, punto: .aMetaFile) }),
            ("a metà del sesto file (dentro il primo zip)", { $0.interruzione = Interruzione(dopoFile: 5, punto: .aMetaFile) }),
            ("dopo il nome finale del file 41 (dentro il secondo zip)",
             { $0.interruzione = Interruzione(dopoFile: 40, punto: .dopoIlNomeFinale) }),
            ("prima di togliere il primo zip", { $0.fermaPrimaDelloZip = 0 }),
            ("prima di togliere il secondo zip", { $0.fermaPrimaDelloZip = 1 }),
            ("tolto il primo zip, prima della riga «tolto»", { $0.fermaDopoLoZip = 0 }),
            ("tolto il terzo zip, prima della riga «tolto»", { $0.fermaDopoLoZip = 2 }),
        ]
        for (nome, prepara) in casi {
            let (c, b) = try copia("takeout")
            var o = opzioni(b)
            prepara(&o)
            XCTAssertThrowsError(try riordina(b, o), nome) { XCTAssertTrue($0 is InterruzioneSimulata, nome) }
            let r = try riordina(b)
            XCTAssertEqual(r.stato, .completo, "\(nome): \(r.spiegazione)")
            XCTAssertTrue(r.ripresa, nome)
            XCTAssertEqual(r.zipTolti.file, 3, nome)
            XCTAssertEqual(Self.senzaIndice(try EsecutoreTests.albero(b.appendingPathComponent("Riordinato"))), atteso, nome)
            XCTAssertEqual(try Self.elenco(b), rimasti, nome)
            XCTAssertEqual(r.temporaneiRimasti, [], nome)
            XCTAssertEqual(r.righeIlleggibili, 0, nome)
            withExtendedLifetime(c) {}
        }
        withExtendedLifetime(c0) {}
    }

    func testSpostamentoInterrottoFraIDueNomi() throws {
        let (c, b) = try copia("takeout-estratto")
        let prima = try Self.fotografia(b)
        var o = opzioni(b)
        o.modoRinomina = .collegamento
        o.interrompiDopoCollegamento = true
        XCTAssertThrowsError(try riordina(b, o)) { XCTAssertTrue($0 is InterruzioneSimulata) }
        let dest = b.appendingPathComponent("Riordinato")
        let intento = try XCTUnwrap(try EsecutoreTests.righe(dest).last { $0.fase == .intento })
        XCTAssertEqual(intento.azione, "sposta")
        // lo stesso file ha due nomi: nel backup e nel risultato
        let vecchio = b.appendingPathComponent(intento.da!), nuovo = dest.appendingPathComponent(intento.a!)
        XCTAssertEqual(EsecutoreTests.inode(vecchio.path), EsecutoreTests.inode(nuovo.path))
        let r = try riordina(b)
        XCTAssertEqual(r.stato, .completo, r.spiegazione)
        XCTAssertFalse(Self.esiste(vecchio))
        XCTAssertTrue(Self.esiste(nuovo))

        // e l'annullamento interrotto allo stesso punto si riprende: ogni file torna, lo stesso
        XCTAssertThrowsError(try annulla(dest) { $0.modoRinomina = .collegamento; $0.interrompiDopoCollegamento = true }) {
            XCTAssertTrue($0 is InterruzioneSimulata)
        }
        let u = try annulla(dest)
        XCTAssertEqual(u.stato, .completo, u.spiegazione)
        XCTAssertEqual(try Self.fotografia(b), prima)
        withExtendedLifetime(c) {}
    }

    // MARK: - annullamento

    func testAnnullaConGliZipAncoraNelBackup() throws {
        let (c, b) = try copia("takeout")
        let prima = try Self.fotografia(b)
        var o = opzioni(b)
        o.fermaPrimaDelloZip = 0
        XCTAssertThrowsError(try riordina(b, o)) { XCTAssertTrue($0 is InterruzioneSimulata) }
        XCTAssertEqual(try Self.fotografia(b), prima)
        let dest = b.appendingPathComponent("Riordinato")
        let durante = try EsecutoreTests.albero(dest)
        XCTAssertGreaterThan(durante.count, 30)
        let anteprima = try annulla(dest, esegui: false)
        XCTAssertEqual(anteprima.stato, .anteprima, anteprima.spiegazione)
        XCTAssertEqual(anteprima.conti.conto(.daTogliere).file, durante.count)
        XCTAssertEqual(try EsecutoreTests.albero(dest), durante)
        let u = try annulla(dest)
        XCTAssertEqual(u.stato, .completo, u.spiegazione)
        XCTAssertEqual(u.conti.conto(.tolto).file, durante.count)
        XCTAssertEqual(u.conti.conto(.rimesso).file, 0)
        XCTAssertNil(u.ripristino)
        // il backup è identico (stessi file, stessi numeri), del risultato resta solo la storia
        XCTAssertEqual(try Self.fotografia(b), prima)
        XCTAssertEqual(try Self.elenco(dest), [".riordino"])
        // un riordino annullato non si riprende
        let r = try riordina(b)
        XCTAssertEqual(r.stato, .rifiutato)
        XCTAssertEqual(r.codice, 1)
        XCTAssertEqual(try Self.fotografia(b), prima)
        withExtendedLifetime(c) {}
    }

    func testAnnullaDopoAverToltoGliZip() throws {
        let (c, b) = try copia("takeout")
        let contenuti = try Self.contenuti(b)
        let incompleto = try EsecutoreTests.sha(file: b.appendingPathComponent(Self.zipIncompleto))
        let r = try riordina(b)
        XCTAssertEqual(r.stato, .completo, r.spiegazione)
        let dest = b.appendingPathComponent("Riordinato")
        let piano = try JSONDecoder().decode(Piano.self, from: Data(contentsOf: dest.appendingPathComponent(".riordino/piano.json")))
        let durante = try Self.fotografia(b, fuori: "")
        let anteprima = try annulla(dest, esegui: false)
        XCTAssertEqual(anteprima.stato, .anteprima, anteprima.spiegazione)
        XCTAssertEqual(anteprima.ripristino, ContestoSulPosto.nomeRipristino)
        XCTAssertEqual(anteprima.conti.conto(.daRimettere).file, 68)
        XCTAssertEqual(anteprima.conti.conto(.daRicreare).file, 3)
        XCTAssertEqual(try Self.fotografia(b, fuori: ""), durante)
        XCTAssertFalse(Self.esiste(b.appendingPathComponent(ContestoSulPosto.nomeRipristino)))

        let u = try annulla(dest)
        XCTAssertEqual(u.stato, .completo, u.spiegazione)
        XCTAssertEqual(u.codice, 0)
        XCTAssertEqual(u.conti.conto(.rimesso).file, 68)
        XCTAssertEqual(u.conti.conto(.ricreato).file, 3)
        // i 3 file dello zip incompleto (ancora lì), Viste.html e i 10 file della posta
        XCTAssertEqual(u.conti.conto(.tolto).file, 14)
        XCTAssertEqual(u.ripristino, ContestoSulPosto.nomeRipristino)
        try controllaNessunFilePerso(b, piano, contenuti)
        XCTAssertEqual(try EsecutoreTests.sha(file: b.appendingPathComponent(Self.zipIncompleto)), incompleto)
        XCTAssertEqual(try Self.elenco(dest), [".riordino"])
        XCTAssertEqual(try Self.elenco(b), ["Riordinato", ContestoSulPosto.nomeRipristino, Self.zipIncompleto])
        // il backup ripristinato si riconosce ancora, e si può riordinare di nuovo (in un'altra cartella)
        XCTAssertEqual(try Analizzatore.analizza(cartella: b).riconoscimento.tipo, .googleTakeout)
        XCTAssertEqual(try Inventario.crea(cartella: b).elementi.count, 74)
        let nuovo = try riordina(b, opzioni(b, consenso: nil, destinazione: "Di nuovo"))
        XCTAssertEqual(nuovo.stato, .anteprima, nuovo.spiegazione)
        // rilanciato: niente da fare
        let ancora = try annulla(dest)
        XCTAssertEqual(ancora.stato, .completo)
        XCTAssertEqual(ancora.conti.conto(.giaFatto).file, 71)
        withExtendedLifetime(c) {}
    }

    /// Ogni file degli zip tolti è tornato, identico, in «Takeout ripristinato/<zip>/<percorso nello zip>». Il nome
    /// torna in forma composta (NFC, come ogni nome scritto dal programma), e un nome che nella stessa cartella si
    /// confonde con un altro per maiuscole e minuscole («relazione.PDF» accanto a «Relazione.pdf») torna con « (2)»:
    /// su un Mac i due nomi sarebbero lo stesso file.
    private func controllaNessunFilePerso(_ b: URL, _ piano: Piano, _ contenuti: [String: String]) throws {
        let base = b.appendingPathComponent(ContestoSulPosto.nomeRipristino)
        var tornati = 0, conAltroNome: [String] = []
        for v in piano.file {
            guard let nomeZip = Self.zipTolti.first(where: { v.da.hasPrefix($0 + "!") }) else { continue }
            let dentro = Percorsi.nfc(String(v.da.dropFirst(nomeZip.count + 1)))
            let url = base.appendingPathComponent(Percorsi.radice(nomeZip)).appendingPathComponent(dentro)
            let atteso = try XCTUnwrap(contenuti[v.da], v.da)
            tornati += 1
            if (try? EsecutoreTests.sha(file: url)) == atteso { continue }
            let est = url.pathExtension
            let altro = url.deletingLastPathComponent()
                .appendingPathComponent(url.deletingPathExtension().lastPathComponent + " (2)" + (est.isEmpty ? "" : "." + est))
            XCTAssertEqual(try? EsecutoreTests.sha(file: altro), atteso, v.da)
            conAltroNome.append(dentro)
        }
        XCTAssertEqual(tornati, 71)
        XCTAssertEqual(conAltroNome, ["Takeout/Drive/Casa/relazione.PDF"])
        // e nella cartella non c'è nient'altro: un file per ogni voce
        var trovati = 0
        let giro = FileManager.default.enumerator(atPath: base.path)
        while let r = giro?.nextObject() as? String {
            if (giro?.fileAttributes?[.type] as? FileAttributeType) == .typeRegular { trovati += 1; _ = r }
        }
        XCTAssertEqual(trovati, 71)
    }

    func testAnnullamentoInterrottoSiRiprende() throws {
        for n in [1, 10, 60] {
            let (c, b) = try copia("takeout")
            let contenuti = try Self.contenuti(b)
            let r = try riordina(b)
            XCTAssertEqual(r.stato, .completo, r.spiegazione)
            let dest = b.appendingPathComponent("Riordinato")
            let piano = try JSONDecoder().decode(Piano.self, from: Data(contentsOf: dest.appendingPathComponent(".riordino/piano.json")))
            XCTAssertThrowsError(try annulla(dest) { $0.interruzione = n }, "\(n)") { XCTAssertTrue($0 is InterruzioneSimulata) }
            let u = try annulla(dest)
            XCTAssertEqual(u.stato, .completo, "\(n): \(u.spiegazione)")
            XCTAssertEqual(u.giri, 2)
            XCTAssertEqual(u.temporaneiRimasti, [])
            try controllaNessunFilePerso(b, piano, contenuti)
            XCTAssertEqual(try Self.elenco(dest), [".riordino"])
            withExtendedLifetime(c) {}
        }
    }

    func testSenzaSpazioPerIDoppioniNessunFileSiPerde() throws {
        let (c, b) = try copia("takeout")
        let contenuti = try Self.contenuti(b)
        _ = try riordina(b)
        let dest = b.appendingPathComponent("Riordinato")
        let piano = try JSONDecoder().decode(Piano.self, from: Data(contentsOf: dest.appendingPathComponent(".riordino/piano.json")))
        let u = try annulla(dest, margine: UInt64.max - 10)
        XCTAssertEqual(u.stato, .daControllare, u.spiegazione)
        XCTAssertEqual(u.codice, 7)
        XCTAssertEqual(u.conti.conto(.daControllare).file, 3)
        XCTAssertEqual(u.conti.conto(.rimesso).file, 68)
        XCTAssertTrue(u.problemi.contains { $0.codice == "spazio-doppioni" })
        // con lo spazio, rilanciando, si rifanno: ora c'è tutto
        let v = try annulla(dest)
        XCTAssertEqual(v.stato, .completo, v.spiegazione)
        XCTAssertEqual(v.conti.conto(.ricreato).file, 3)
        try controllaNessunFilePerso(b, piano, contenuti)
        withExtendedLifetime(c) {}
    }

    // MARK: - spazio e ordine

    func testSpazioCheNonBastaSiFermaPrima() throws {
        let (c, b) = try copia("takeout")
        let prima = try Self.fotografia(b)
        var o = opzioni(b)
        o.margine = UInt64.max - 10
        let r = try riordina(b, o)
        XCTAssertEqual(r.stato, .rifiutato)
        XCTAssertEqual(r.codice, 5)
        XCTAssertEqual(r.spazio?.basta, false)
        XCTAssertEqual(try Self.fotografia(b), prima)
        XCTAssertFalse(Self.esiste(b.appendingPathComponent("Riordinato")))
        // anche l'anteprima lo dice (codice 5)
        o.consenso = nil
        let a = try riordina(b, o)
        XCTAssertEqual(a.stato, .anteprima)
        XCTAssertEqual(a.codice, 5)
        withExtendedLifetime(c) {}
    }

    func testOrdineDegliZip() {
        // prima chi restituisce almeno quanto chiede, dal più piccolo: il picco è 2 invece di 10
        let i = CompitoZip(nome: "i", estrarre: 10, libera: 10)
        let j = CompitoZip(nome: "j", estrarre: 1, libera: 9)
        XCTAssertEqual(OrdineZip.ordina([i, j]), ["j", "i"])
        XCTAssertEqual(OrdineZip.picco(["j", "i"], [i, j]), 2)
        XCTAssertEqual(OrdineZip.picco(["i", "j"], [i, j]), 10)
        // poi chi libera di più: 15 invece di 18
        let a = CompitoZip(nome: "a", estrarre: 10, libera: 5)
        let bb = CompitoZip(nome: "b", estrarre: 10, libera: 2)
        XCTAssertEqual(OrdineZip.ordina([bb, a]), ["a", "b"])
        XCTAssertEqual(OrdineZip.picco(["a", "b"], [a, bb]), 15)
        XCTAssertEqual(OrdineZip.picco(["b", "a"], [a, bb]), 18)
        // per ultimi quelli che restano; e lo stesso elenco dà sempre lo stesso ordine
        let resta = CompitoZip(nome: "r", estrarre: 1, libera: 0)
        XCTAssertEqual(OrdineZip.ordina([resta, bb, j, a, i]), ["j", "i", "a", "b", "r"])
        // un doppione fa aspettare il suo zip finché non è svuotato quello del file tenuto
        let d1 = CompitoZip(nome: "d1", estrarre: 1, libera: 5, dipende: ["d2"])
        let d2 = CompitoZip(nome: "d2", estrarre: 3, libera: 4)
        XCTAssertEqual(OrdineZip.picco(["d1", "d2"], [d1, d2]), 4)
        XCTAssertEqual(OrdineZip.picco(["d1", "d2"], [CompitoZip(nome: "d1", estrarre: 1, libera: 5), d2]), 1)
        XCTAssertEqual(OrdineZip.necessario(picco: 100, margine: 10), 120)
        XCTAssertNil(OrdineZip.necessario(picco: UInt64.max - 5, margine: 10))
    }

    // MARK: - destinazioni rifiutate

    func testDestinazioniRifiutate() throws {
        let (c, b) = try copia("takeout")
        try c.scrivi("backup/un file.txt", Array("ciao".utf8))
        try c.scrivi("backup/Piena/mio.txt", Array("mio".utf8))
        let prima = try Self.fotografia(b, fuori: "")
        func rifiutata(_ dest: URL, _ perche: String) throws {
            var o = opzioni(b)
            o.piano.destinazione = dest
            let r = try riordina(b, o)
            XCTAssertEqual(r.stato, .rifiutato, perche)
            XCTAssertEqual(r.codice, 1, perche)
            XCTAssertEqual(try Self.fotografia(b, fuori: ""), prima, perche)
        }
        try rifiutata(c.url.appendingPathComponent("Accanto"), "fuori dal backup")
        XCTAssertFalse(Self.esiste(c.url.appendingPathComponent("Accanto")))
        try rifiutata(b.appendingPathComponent("Uno/Due"), "non figlia diretta")
        XCTAssertFalse(Self.esiste(b.appendingPathComponent("Uno")))
        try rifiutata(b, "il backup stesso")
        try rifiutata(b.appendingPathComponent(".nascosta"), "nome nascosto")
        try rifiutata(b.appendingPathComponent("un file.txt"), "è un file")
        try rifiutata(b.appendingPathComponent("Piena"), "non è vuota")
        var o = opzioni(b)
        o.piano.destinazione = nil
        XCTAssertEqual(try riordina(b, o).codice, 1)
        // una libreria di Foto del Mac non si riordina: 3, nulla toccato (iCloud Foto sul posto: ICloudTests)
        let c2 = try CartellaProva()
        try c2.scrivi("backup/Foto.photoslibrary/database/Photos.sqlite", Array("finta".utf8))
        let libreria = c2.url.appendingPathComponent("backup")
        let primaLibreria = try Self.fotografia(libreria, fuori: "")
        let r = try riordina(libreria)
        XCTAssertEqual(r.stato, .rifiutato)
        XCTAssertEqual(r.codice, 3)
        XCTAssertFalse(Self.esiste(libreria.appendingPathComponent("Riordinato")))
        XCTAssertEqual(try Self.fotografia(libreria, fuori: ""), primaLibreria)
    }

    // MARK: - il Recinto sul posto

    func testRecintoSulPosto() throws {
        let c = try CartellaProva()
        let b = c.url.appendingPathComponent("b")
        try c.scrivi("b/foto.jpg", Array("ciao".utf8))
        try c.scrivi("b/nota.txt", Array("nota".utf8))
        // la cartella del risultato: solo figlia diretta, con un nome semplice e non nascosto
        XCTAssertThrowsError(try Recinto(sulPosto: b, destinazione: c.url.appendingPathComponent("fuori"), crea: true))
        XCTAssertThrowsError(try Recinto(sulPosto: b, destinazione: b.appendingPathComponent("a/b"), crea: true))
        XCTAssertThrowsError(try Recinto(sulPosto: b, destinazione: b.appendingPathComponent(".r"), crea: true))
        XCTAssertFalse(Self.esiste(c.url.appendingPathComponent("fuori")))
        XCTAssertFalse(Self.esiste(b.appendingPathComponent("a")))
        let r = try Recinto(sulPosto: b, destinazione: b.appendingPathComponent("R"), crea: true)

        // un file cambiato dopo averne letto l'impronta non si sposta
        let (_, vecchia) = try r.improntaEStato(["foto.jpg"], lato: .backup)
        try c.scrivi("b/foto.jpg", Array("cambiata".utf8))
        XCTAssertThrowsError(try r.sposta(daBackup: ["foto.jpg"], a: ["foto.jpg"], identita: vecchia))
        XCTAssertTrue(Self.esiste(b.appendingPathComponent("foto.jpg")))
        XCTAssertFalse(Self.esiste(b.appendingPathComponent("R/foto.jpg")))
        // mai sopra un file che c'è già
        let (_, identita) = try r.improntaEStato(["foto.jpg"], lato: .backup)
        try c.scrivi("b/R/foto.jpg", Array("altra".utf8))
        XCTAssertThrowsError(try r.sposta(daBackup: ["foto.jpg"], a: ["foto.jpg"], identita: identita)) {
            guard case ErroreRecinto.esisteGia? = $0 as? ErroreRecinto else { return XCTFail("\($0)") }
        }
        XCTAssertEqual(try Data(contentsOf: b.appendingPathComponent("foto.jpg")), Data("cambiata".utf8))
        XCTAssertEqual(try Data(contentsOf: b.appendingPathComponent("R/foto.jpg")), Data("altra".utf8))
        // nel backup non si entra nella cartella del risultato né in .riordino
        XCTAssertThrowsError(try r.sposta(daBackup: ["R", "foto.jpg"], a: ["x.jpg"], identita: identita))
        XCTAssertThrowsError(try r.tipo([".riordino", "x"], lato: .backup))
        // lo spostamento: lo stesso file (stesso numero), niente copie
        let numero = EsecutoreTests.inode(b.appendingPathComponent("nota.txt").path)
        let (_, id) = try r.improntaEStato(["nota.txt"], lato: .backup)
        try r.sposta(daBackup: ["nota.txt"], a: ["Documenti", "nota.txt"], identita: id)
        XCTAssertEqual(EsecutoreTests.inode(b.appendingPathComponent("R/Documenti/nota.txt").path), numero)
        XCTAssertFalse(Self.esiste(b.appendingPathComponent("nota.txt")))
        // e torna indietro
        let (_, id2) = try r.improntaEStato(["Documenti", "nota.txt"], lato: .destinazione)
        try r.rimetti(da: ["Documenti", "nota.txt"], aBackup: ["nota.txt"], identita: id2)
        XCTAssertEqual(EsecutoreTests.inode(b.appendingPathComponent("nota.txt").path), numero)
        // due nomi di file diversi: non si toglie nulla
        try c.scrivi("b/uno.txt", Array("uno".utf8))
        try c.scrivi("b/R/uno.txt", Array("uno".utf8))
        XCTAssertFalse(try r.togliDoppioNome(nelBackup: ["uno.txt"], nellaDestinazione: ["uno.txt"], togli: .backup))
        XCTAssertTrue(Self.esiste(b.appendingPathComponent("uno.txt")))
        XCTAssertTrue(Self.esiste(b.appendingPathComponent("R/uno.txt")))
        // un Recinto della copia nuova non tocca il backup
        let copia = try Recinto(destinazione: c.url.appendingPathComponent("copia"), sorgente: b, crea: true)
        XCTAssertThrowsError(try copia.tipo(["foto.jpg"], lato: .backup))
    }

    func testUnoZipSiToglieSoloConConsensoEControlli() throws {
        let c = try CartellaProva()
        let b = c.url.appendingPathComponent("b")
        try c.scrivi("b/takeout-1.zip", Array(repeating: 7, count: 100))
        try c.scrivi("b/nota.txt", Array("nota".utf8))
        let r = try Recinto(sulPosto: b, destinazione: b.appendingPathComponent("R"), crea: true)
        let registro = try Registro(recinto: r, letto: LetturaRegistro())
        let altro = try Registro(recinto: r, letto: LetturaRegistro())
        XCTAssertThrowsError(try registro.registraConsenso(parola: "riordina", esecuzione: "e", giro: "g0"))
        XCTAssertTrue(registro.lettura.consensi.isEmpty)
        let consenso = try registro.registraConsenso(parola: "RIORDINA", esecuzione: "e", giro: "g1")
        XCTAssertEqual(registro.lettura.consensi, ["g1"])
        // il consenso deve essere nel registro che si usa
        XCTAssertThrowsError(try r.togliZipSvuotato(["takeout-1.zip"], consenso: consenso, registro: altro, controlla: {}))
        // solo zip, solo nel backup (non nel risultato), solo file normali
        XCTAssertThrowsError(try r.togliZipSvuotato(["nota.txt"], consenso: consenso, registro: registro, controlla: {}))
        try c.scrivi("b/R/dentro.zip", Array(repeating: 1, count: 10))
        XCTAssertThrowsError(try r.togliZipSvuotato(["R", "dentro.zip"], consenso: consenso, registro: registro, controlla: {}))
        try FileManager.default.createSymbolicLink(at: b.appendingPathComponent("collegamento.zip"),
                                                   withDestinationURL: b.appendingPathComponent("takeout-1.zip"))
        XCTAssertThrowsError(try r.togliZipSvuotato(["collegamento.zip"], consenso: consenso, registro: registro, controlla: {}))
        XCTAssertTrue(Self.esiste(b.appendingPathComponent("collegamento.zip")))
        // se i controlli non tornano, lo zip resta
        XCTAssertThrowsError(try r.togliZipSvuotato(["takeout-1.zip"], consenso: consenso, registro: registro,
                                                    controlla: { throw NonTolto("un file non torna") }))
        XCTAssertTrue(Self.esiste(b.appendingPathComponent("takeout-1.zip")))
        XCTAssertNil(registro.lettura.zip["takeout-1.zip"])
        // tutto a posto: «togli» (sul disco prima) → lo zip → «tolto»
        try r.togliZipSvuotato(["takeout-1.zip"], consenso: consenso, registro: registro, controlla: {})
        XCTAssertFalse(Self.esiste(b.appendingPathComponent("takeout-1.zip")))
        let righe = registro.lettura.righe.suffix(2)
        XCTAssertEqual(righe.map(\.fase), [.togli, .tolto])
        XCTAssertEqual(righe.first?.dim, 100)
        XCTAssertEqual(registro.lettura.zip["takeout-1.zip"]?.tolto, true)
        XCTAssertTrue(Self.esiste(b.appendingPathComponent("nota.txt")))
    }
}
