// CloniTests.swift
// Prove dei file sciolti nella copia nuova quando il backup è sullo stesso volume APFS: si clonano invece di copiarli.
// Su Linux i cloni non ci sono: si prova che il ripiego sulla copia dà lo stesso risultato, che lo spazio si conta
// come nel piano e che la copia di ripiego si ferma se non ci sta. Sul Mac si prova che i cloni si fanno davvero, che
// l'originale non cambia, che la ripresa funziona e che l'annullamento li toglie.

import XCTest
@testable import MotoreRiordino
#if canImport(Glibc)
import Glibc
#elseif canImport(Darwin)
import Darwin
#endif

final class CloniTests: XCTestCase {

    // MARK: - aiuti

    /// Il backup con i file sciolti dell'archivio finto.
    private func estratto() throws -> URL {
        try ArchivioFinto.condiviso.cartella().appendingPathComponent("takeout-estratto")
    }

    /// Le opzioni fisse delle prove dell'Esecutore (fuso di Roma, niente margine); `cloni` come `tentaCloni`.
    private func opzioni(_ dest: URL, cloni: Bool?) -> OpzioniEsecuzione {
        var p = OpzioniPiano()
        p.fusoOrario = TimeZone(identifier: "Europe/Rome")!
        p.destinazione = dest
        var o = OpzioniEsecuzione(piano: p)
        o.margine = 0
        o.tentaCloni = cloni
        return o
    }

    /// Quanti file sono stati clonati: le righe «fatto» con `azione` «clona».
    private func clonati(_ dest: URL) throws -> Int {
        try EsecutoreTests.righe(dest).filter { $0.n != nil && $0.fase == .fatto && $0.azione == "clona" }.count
    }

    /// I file del risultato con le loro date, senza le viste: con `tentaCloni` sul Mac si clonano anche quelle.
    private func senzaViste(_ dest: URL) throws -> [String: String] {
        let piano = try Pianificatore.pianifica(cartella: estratto(), opzioni: opzioni(dest, cloni: nil).piano)
        var albero = try EsecutoreTests.albero(dest, date: true)
        for v in piano.viste { albero[Percorsi.nfc(v.a)] = nil }
        return albero
    }

    // MARK: - lo spazio

    func testSiClonaSoloSulloStessoVolumeConICloni() {
        func info(_ stessoVolume: Bool?, _ cloni: Bool?) -> InfoDestinazione {
            InfoDestinazione(percorso: "/r", esiste: false, eCartella: false, vuota: nil, dentroIlBackup: false,
                             contieneIlBackup: false, stessoVolume: stessoVolume, scrivibile: true, tipoVolume: nil,
                             cloni: cloni, liberi: nil, usabile: true)
        }
        XCTAssertTrue(Esecutore.clonaFileSciolti(info(true, true), tentaCloni: nil))
        XCTAssertFalse(Esecutore.clonaFileSciolti(info(false, true), tentaCloni: nil))
        XCTAssertFalse(Esecutore.clonaFileSciolti(info(true, false), tentaCloni: nil))
        XCTAssertFalse(Esecutore.clonaFileSciolti(info(nil, nil), tentaCloni: nil))
        XCTAssertFalse(Esecutore.clonaFileSciolti(nil, tentaCloni: nil))
        XCTAssertTrue(Esecutore.clonaFileSciolti(info(false, false), tentaCloni: true))
        XCTAssertFalse(Esecutore.clonaFileSciolti(info(true, true), tentaCloni: false))
    }

    func testConICloniContanoSoloIFileDaEstrarre() throws {
        let c = try CartellaProva()
        let dest = c.url.appendingPathComponent("R")
        let vuoto = LetturaRegistro()
        for sotto in ["takeout", "takeout-estratto"] {
            let p = try Pianificatore.pianifica(cartella: ArchivioFinto.condiviso.cartella().appendingPathComponent(sotto),
                                                opzioni: opzioni(dest, cloni: nil).piano)
            XCTAssertEqual(Esecutore.byteDaScrivere(p.file, letto: vuoto, conCloni: false), p.conti.daScrivere.byte, sotto)
            XCTAssertEqual(Esecutore.byteDaScrivere(p.file, letto: vuoto, conCloni: true), p.conti.daEstrarre.byte, sotto)
        }
        XCTAssertTrue(Esecutore.spazioBasta(liberi: 10, daScrivere: 7, margine: 3))
        XCTAssertFalse(Esecutore.spazioBasta(liberi: 10, daScrivere: 8, margine: 3))
        XCTAssertFalse(Esecutore.spazioBasta(liberi: 10, daScrivere: 1, margine: UInt64.max))
    }

    // MARK: - stesso risultato

    func testConICloniIlRisultatoEIdentico() throws {
        let c = try CartellaProva()
        let copiata = c.url.appendingPathComponent("copiata")
        let clonata = c.url.appendingPathComponent("clonata")
        let uno = try Esecutore.copia(cartella: estratto(), opzioni: opzioni(copiata, cloni: false))
        let due = try Esecutore.copia(cartella: estratto(), opzioni: opzioni(clonata, cloni: true))
        XCTAssertEqual(uno.stato, .completa, uno.spiegazione)
        XCTAssertEqual(due.stato, .completa, due.spiegazione)
        XCTAssertEqual(due.scrittiInQuestoGiro, uno.scrittiInQuestoGiro)
        XCTAssertEqual(try senzaViste(clonata), try senzaViste(copiata))
        XCTAssertTrue(due.temporaneiRimasti.isEmpty)
        XCTAssertEqual(try clonati(copiata), 0)
        // l'intento dice «copia» in tutti e due i casi: ripresa, verifica e annullamento non cambiano
        let intenti = try EsecutoreTests.righe(clonata).filter { $0.n != nil && $0.fase == .intento }
        XCTAssertTrue(intenti.allSatisfy { $0.azione == "copia" })
        #if !os(macOS)
        XCTAssertEqual(try clonati(clonata), 0)
        #endif
    }

    /// Il piano conta sui cloni, ma il disco non li sa fare: la copia al loro posto si ferma se non ci sta.
    func testSenzaCloniELoSpazioNonBastaSiFerma() throws {
        let c = try CartellaProva()
        let dest = c.url.appendingPathComponent("R")
        var o = opzioni(dest, cloni: true)
        o.liberiDiProva = 1
        let r = try Esecutore.copia(cartella: estratto(), opzioni: o)
        #if os(macOS)
        // i cloni si fanno: lo spazio per i file sciolti non serve
        XCTAssertEqual(r.stato, .completa, r.spiegazione)
        #else
        XCTAssertEqual(r.stato, .fermata, r.spiegazione)
        XCTAssertEqual(r.codice, 5)
        XCTAssertTrue(r.problemi.contains { $0.codice == "spazio-finito" })
        XCTAssertEqual(try EsecutoreTests.albero(dest), [:])
        // liberato lo spazio, si riprende
        let dopo = try Esecutore.copia(cartella: estratto(), opzioni: opzioni(dest, cloni: true))
        XCTAssertEqual(dopo.stato, .completa, dopo.spiegazione)
        #endif
    }

    // MARK: - ripresa

    /// La corrente manca fra il clone (o la copia) e il nome finale, e fra il nome finale e la riga «fatto».
    func testRipresaConICloni() throws {
        let c = try CartellaProva()
        let intera = c.url.appendingPathComponent("intera")
        _ = try Esecutore.copia(cartella: estratto(), opzioni: opzioni(intera, cloni: false))
        let dest = c.url.appendingPathComponent("a-pezzi")
        var giri = 0
        var finito = false
        while !finito && giri < 30 {
            giri += 1
            var o = opzioni(dest, cloni: true)
            o.interruzione = Interruzione(dopoFile: 7, punto: giri % 2 == 0 ? .dopoIlNomeFinale : .aMetaFile)
            do {
                let r = try Esecutore.copia(cartella: estratto(), opzioni: o)
                XCTAssertEqual(r.stato, .completa, r.spiegazione)
                XCTAssertTrue(r.temporaneiRimasti.isEmpty)
                finito = true
            } catch is InterruzioneSimulata {
                continue
            }
        }
        XCTAssertTrue(finito)
        XCTAssertGreaterThan(giri, 5)
        XCTAssertEqual(try senzaViste(dest), try senzaViste(intera))
    }

    #if os(macOS)
    /// Sul Mac, su APFS (la cartella temporanea lo è): i file sciolti sono cloni veri, l'originale resta intatto anche
    /// se si cambia la copia, un originale bloccato si copia, e l'annullamento toglie tutto.
    func testSuAPFSIFileSciolti() throws {
        let c = try CartellaProva()
        let backup = c.url.appendingPathComponent("backup")
        try FileManager.default.copyItem(at: estratto(), to: backup)   // sullo stesso volume del risultato
        let dest = c.url.appendingPathComponent("R")
        let foto = try Pianificatore.pianifica(cartella: backup, opzioni: opzioni(dest, cloni: nil).piano).file
            .filter { $0.a != nil && $0.azione == .copia && $0.categoria == .foto }
        XCTAssertGreaterThan(foto.count, 2)
        // un originale in sola lettura e uno bloccato (come «Bloccato» nel Finder)
        let solaLettura = foto[0]
        let bloccato = foto[1]
        let percorsoBloccato = backup.appendingPathComponent(bloccato.da).path
        try FileManager.default.setAttributes([.posixPermissions: 0o444],
                                              ofItemAtPath: backup.appendingPathComponent(solaLettura.da).path)
        try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: percorsoBloccato)
        defer { try? FileManager.default.setAttributes([.immutable: false], ofItemAtPath: percorsoBloccato) }
        let prima = try AnnullatoreTests.tutto(backup)

        let r = try Esecutore.copia(cartella: backup, opzioni: opzioni(dest, cloni: nil))
        XCTAssertEqual(r.stato, .completa, r.spiegazione)
        XCTAssertGreaterThan(try clonati(dest), 0)
        let righe = try EsecutoreTests.righe(dest)
        func clonato(_ v: VocePiano) -> Bool { righe.contains { $0.n == v.n && $0.fase == .fatto && $0.azione == "clona" } }
        XCTAssertTrue(clonato(solaLettura))
        XCTAssertFalse(clonato(bloccato))
        for v in [solaLettura, bloccato] {
            var st = stat()
            XCTAssertEqual(lstat(dest.appendingPathComponent(v.a!).path, &st), 0)
            XCTAssertEqual(st.st_mode & 0o200, 0o200, v.a!)   // il proprietario può scrivere
        }
        // cambiare la copia non cambia l'originale
        let h = try FileHandle(forWritingTo: dest.appendingPathComponent(foto[2].a!))
        try h.seekToEnd()
        try h.write(contentsOf: Data([1, 2, 3]))
        try h.close()
        XCTAssertEqual(try AnnullatoreTests.tutto(backup), prima)

        // l'annullamento toglie i cloni (resta solo il file cambiato) e il backup è com'era
        var o = OpzioniAnnullamento()
        o.esegui = true
        let tolti = try Annullatore.annulla(destinazione: dest, opzioni: o)
        XCTAssertEqual(tolti.voci.filter { $0.esito == .daControllare }.map(\.a), [foto[2].a!], tolti.spiegazione)
        for v in [solaLettura, bloccato] {
            XCTAssertFalse(FileManager.default.fileExists(atPath: dest.appendingPathComponent(v.a!).path))
        }
        XCTAssertEqual(try AnnullatoreTests.tutto(backup), prima)
    }
    #endif
}
