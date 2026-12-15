// AnteprimaAnnullaTests.swift
// Prove delle correzioni all'anteprima e ad «Annulla» (audit, gruppo A): l'anteprima «Sul posto» senza gli avvisi della
// copia nuova (A1), «Annulla» che ferma anche un backup senza doppioni (A2), la barra della lettura che non torna
// indietro e conta anche i CRC dei file sciolti (A3), la guida che non tiene il modo di prima (A4), gli zip solo su
// iCloud Drive detti per nome e mai contati due volte (A5). Girano su Linux come le altre prove della guida; l'archivio
// finto non si tocca mai (si legge, o se ne usa una copia).

import XCTest
import Foundation
@testable import MotoreRiordino
@testable import GuidaRiordino

// MARK: - aiuti

/// Opzioni fisse per queste prove (il fuso decide le cartelle per data).
private func opzioniProva() -> OpzioniPiano {
    var o = OpzioniPiano()
    o.fusoOrario = TimeZone(identifier: "Europe/Rome")!
    return o
}

/// Una cartella temporanea vuota; la prova la toglie alla fine.
private func cartellaVuota(_ nome: String) throws -> URL {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("\(nome)-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
}

/// File vuoti con questi nomi (finti zip e segnaposto di iCloud Drive).
private func creaVuoti(_ nomi: [String], in dir: URL) {
    for nome in nomi {
        FileManager.default.createFile(atPath: dir.appendingPathComponent(nome).path, contents: Data())
    }
}

/// I conti del passo 3 fatti a mano: la copia nuova che basta o no sul disco proposto, il sul posto possibile o no.
private func contiDiProva(copiaBasta: Bool, sulPostoBasta: Bool) -> ContiModi {
    let spazio = Spazio(daScrivere: 10, margine: 1, necessario: 11, necessarioConCloni: nil,
                        libero: copiaBasta ? 100 : 5, basta: copiaBasta, spiegazione: "")
    let piano = Piano(sorgente: "/prova",
                      riconoscimento: Riconoscimento(tipo: .googleTakeout, formaICloud: nil, segnali: [], spiegazione: ""),
                      pronto: true, spiegazione: "",
                      opzioni: OpzioniRegistrate(schemaFoto: .annoMese, fusoOrario: "UTC", nomiCompatibili: false,
                                                 regoleContesto: []),
                      file: [], viste: [], daProdurre: [], conti: Conti(), destinazione: nil, spazio: spazio, problemi: [])
    var rapporto = RapportoSulPosto(backup: "/prova", destinazione: "/prova/Riordinato", stato: .anteprima, codice: 0,
                                    spiegazione: "")
    rapporto.spazio = SpazioSulPosto(picco: 0, margine: 0, necessario: 0, liberi: 1, basta: sulPostoBasta, liberabili: 0,
                                     spiegazione: "")
    return ContiModi(pianoCopia: piano, sulPosto: rapporto)
}

/// Raccoglie gli avanzamenti della lettura (chiamati sul filo della prova).
private final class Raccolta: @unchecked Sendable {
    var coppie: [(letti: UInt64, daLeggere: UInt64)] = []
}

/// Tiene il controllo, per fermarlo da dentro il suo stesso avanzamento.
private final class Scatola: @unchecked Sendable {
    var controllo: ControlloPiano?
}

final class AnteprimaAnnullaTests: XCTestCase {

    // MARK: - A1: anteprima «Sul posto»

    /// L'anteprima «Sul posto» non è il piano di una copia nuova dentro il backup: niente «destinazione dentro il
    /// backup» né «spazio insufficiente», e i nomi compatibili sono quelli del disco del backup.
    func testAnteprimaSulPostoSenzaGliAvvisiDellaCopia() throws {
        let prova = try Prova("takeout")
        let prima = Prova.fotografia(prova.backup)
        var s = StatoGuida()
        s.scegliProcedura(.googleTakeout)
        XCTAssertTrue(s.avanti())
        s.scegliBackup(prova.backup)
        s.registraAnalisi(try Servizi.analizza(prova.backup))
        XCTAssertTrue(s.avanti())
        let conti = try Servizi.conti(backup: prova.backup, opzioni: opzioniProva())
        s.registraConti(conti)
        XCTAssertTrue(conti.sulPostoPossibile, conti.sulPostoNonPossibilePerche ?? "")
        s.scegliModo(.sulPosto)
        s.parola = Consenso.parola
        XCTAssertTrue(s.avanti())
        s.scegliDestinazione(Proposte.sulPosto(backup: prova.backup))
        XCTAssertTrue(s.avanti())
        XCTAssertEqual(s.passo, .anteprima)

        let piano = try XCTUnwrap(try Servizi.pianoFinale(stato: s, opzioni: opzioniProva()))
        let codici = piano.problemi.map(\.codice)
        XCTAssertFalse(codici.contains("destinazione-nel-backup"), "\(codici)")
        XCTAssertFalse(codici.contains("spazio-insufficiente"), "\(codici)")
        XCTAssertNil(piano.destinazione, "sul posto il piano non esamina una destinazione")
        XCTAssertTrue(piano.conti.tornano)
        let tipoVolume = EsameDestinazione.volume(di: EsameDestinazione.risolvi(prova.backup)).tipo
        XCTAssertEqual(piano.opzioni.nomiCompatibili, EsameDestinazione.vuoleNomiCompatibili(tipoVolume))
        s.registraPianoFinale(piano)
        XCTAssertNil(s.perCheFermo, "dall'anteprima sul posto si può cominciare")
        XCTAssertEqual(Prova.fotografia(prova.backup), prima, "l'anteprima non tocca nulla")

        // il difetto di prima: lo stesso backup pianificato come copia nuova dentro «Riordinato» dà l'avviso
        var o = opzioniProva()
        o.destinazione = Proposte.sulPosto(backup: prova.backup)
        let comeCopia = try Pianificatore.pianifica(cartella: prova.backup, opzioni: o)
        XCTAssertTrue(comeCopia.problemi.contains { $0.codice == "destinazione-nel-backup" })
    }

    // MARK: - A2: «Annulla» ferma sempre

    /// Un backup senza doppioni non legge nessun file per i doppioni: «Annulla» lo ferma lo stesso (prima finiva).
    func testAnnullaFermaAncheUnBackupSenzaDoppioni() throws {
        let fm = FileManager.default
        let dir = try cartellaVuota("annulla")
        defer { try? fm.removeItem(at: dir) }
        let drive = dir.appendingPathComponent("Takeout/Drive")
        try fm.createDirectory(at: drive, withIntermediateDirectories: true)
        try Data("<html></html>".utf8).write(to: dir.appendingPathComponent("Takeout/archive_browser.html"))
        try Data("uno".utf8).write(to: drive.appendingPathComponent("uno.txt"))
        try Data("due!!".utf8).write(to: drive.appendingPathComponent("due.txt"))

        // senza «Annulla» il piano si fa: nessun doppione e nessun file letto per i doppioni
        let piano = try Pianificatore.pianifica(cartella: dir, opzioni: opzioniProva())
        XCTAssertEqual(piano.riconoscimento.tipo, .googleTakeout, piano.riconoscimento.spiegazione)
        XCTAssertFalse(piano.file.isEmpty)
        XCTAssertFalse(piano.file.contains { $0.destino == .doppione })
        XCTAssertTrue(piano.file.allSatisfy { $0.sha256 == nil }, "nessun file letto per i doppioni")

        // «Annulla» già chiesto: il piano (e l'anteprima sul posto) si fermano
        let controllo = ControlloPiano()
        controllo.ferma()
        var o = opzioniProva()
        o.controllo = controllo
        XCTAssertThrowsError(try Pianificatore.pianifica(cartella: dir, opzioni: o)) { errore in
            XCTAssertTrue(errore is PianoFermato, "\(errore)")
        }
        XCTAssertThrowsError(try SulPosto.pianoAnteprima(backup: dir, opzioni: o)) { errore in
            XCTAssertTrue(errore is PianoFermato, "\(errore)")
        }
    }

    /// «Annulla» premuto quando la lettura dei doppioni è appena cominciata: il piano si ferma, senza risultato.
    func testAnnullaDuranteLaLettura() throws {
        let estratto = try Archivio.condiviso.base().appendingPathComponent("takeout-estratto")
        let scatola = Scatola()
        let controllo = ControlloPiano(intervallo: 0) { _, _ in scatola.controllo?.ferma() }
        scatola.controllo = controllo
        var o = opzioniProva()
        o.controllo = controllo
        XCTAssertThrowsError(try Pianificatore.pianifica(cartella: estratto, opzioni: o)) { errore in
            XCTAssertTrue(errore is PianoFermato, "\(errore)")
        }
        XCTAssertTrue(controllo.fermatoChiesto, "la lettura è cominciata (è arrivato un avanzamento)")
    }

    // MARK: - A3: la barra della lettura

    /// Il totale della barra si sa prima di leggere e non cambia; i byte letti non tornano indietro, non lo superano
    /// e comprendono i CRC dei file sciolti (oltre alle impronte).
    func testLaBarraNonTornaIndietroEContaICRCDeiFileSciolti() throws {
        let estratto = try Archivio.condiviso.base().appendingPathComponent("takeout-estratto")
        let raccolta = Raccolta()
        var o = opzioniProva()
        o.controllo = ControlloPiano(intervallo: 0) { letti, daLeggere in raccolta.coppie.append((letti: letti, daLeggere: daLeggere)) }
        let piano = try Pianificatore.pianifica(cartella: estratto, opzioni: o)
        let inventario = try Inventario.crea(cartella: estratto)
        XCTAssertEqual(inventario.elementi.count, piano.file.count)

        let coppie = raccolta.coppie
        XCTAssertFalse(coppie.isEmpty, "l'archivio finto ha doppioni: deve arrivare un avanzamento")
        let totale = try XCTUnwrap(coppie.first).daLeggere
        XCTAssertGreaterThan(totale, 0)
        XCTAssertEqual(coppie.first?.letti, 0, "il primo avanzamento arriva prima di leggere")
        for (i, c) in coppie.enumerated() {
            XCTAssertEqual(c.daLeggere, totale, "il totale non cambia mentre si legge")
            XCTAssertLessThanOrEqual(c.letti, c.daLeggere)
            if i > 0 { XCTAssertGreaterThanOrEqual(c.letti, coppie[i - 1].letti, "la barra non torna indietro") }
        }

        // i byte letti davvero: l'impronta di ogni file che ce l'ha, più il CRC di ogni file sciolto confrontato
        var soloImpronte: UInt64 = 0
        var attesi: UInt64 = 0
        for v in piano.file {
            if v.sha256 != nil { soloImpronte += v.dim; attesi += v.dim }
            if v.crc != nil && inventario.elementi[v.n - 1].archivio == nil { attesi += v.dim }
        }
        XCTAssertGreaterThan(attesi, soloImpronte, "nell'archivio estratto si leggono anche i CRC")
        XCTAssertEqual(coppie.last?.letti, attesi, "la barra conta anche le letture dei CRC")
    }

    // MARK: - A4: la guida non tiene il modo di prima

    /// Cambiare backup o procedura riporta alla copia nuova; i conti nuovi decidono di nuovo. Quando i conti propongono
    /// il sul posto, la cartella, l'anteprima e la parola di prima si cancellano, e l'avviso dice «potrebbe non bastare».
    func testIlModoSiRifaConIContiNuovi() throws {
        var s = StatoGuida()
        s.scegliProcedura(.googleTakeout)
        s.scegliBackup(URL(fileURLWithPath: "/prova"))
        s.scegliDestinazione(URL(fileURLWithPath: "/altrove/Backup riordinato"))
        s.parola = "qualcosa"

        // la copia potrebbe non bastare e il sul posto si può fare: si propone il sul posto (decisione invariata)
        let conti = contiDiProva(copiaBasta: false, sulPostoBasta: true)
        s.registraConti(conti)
        XCTAssertEqual(s.modo, .sulPosto)
        XCTAssertNil(s.destinazione, "la cartella della copia non resta con il sul posto")
        XCTAssertNil(s.pianoFinale)
        XCTAssertEqual(s.parola, "")
        let avviso = try XCTUnwrap(s.avviso)
        XCTAssertTrue(avviso.contains("potrebbe non bastare (la stima conta anche i doppioni)"), avviso)
        XCTAssertFalse(avviso.contains("non basta."), avviso)
        XCTAssertTrue(conti.spazioCopia.contains("potrebbero non bastare (la stima conta anche i doppioni)"),
                      conti.spazioCopia)

        // un altro backup: si riparte dalla copia nuova
        s.scegliBackup(URL(fileURLWithPath: "/prova2"))
        XCTAssertEqual(s.modo, .copiaNuova)
        XCTAssertNil(s.conti)
        // con i conti nuovi che bastano resta la copia nuova, senza avviso
        s.registraConti(contiDiProva(copiaBasta: true, sulPostoBasta: true))
        XCTAssertEqual(s.modo, .copiaNuova)
        XCTAssertNil(s.avviso)

        // un'altra procedura: si riparte dalla copia nuova
        s.registraConti(contiDiProva(copiaBasta: false, sulPostoBasta: true))
        XCTAssertEqual(s.modo, .sulPosto)
        s.scegliProcedura(.iCloudFoto)
        XCTAssertEqual(s.modo, .copiaNuova)
        XCTAssertNil(s.conti)

        // il sul posto scelto non si può più fare con i conti nuovi: si torna alla copia nuova, senza resti
        s.registraConti(contiDiProva(copiaBasta: false, sulPostoBasta: true))
        XCTAssertEqual(s.modo, .sulPosto)
        s.parola = Consenso.parola
        s.scegliDestinazione(Proposte.sulPosto(backup: URL(fileURLWithPath: "/prova2")))
        s.registraConti(contiDiProva(copiaBasta: true, sulPostoBasta: false))
        XCTAssertEqual(s.modo, .copiaNuova)
        XCTAssertNil(s.destinazione)
        XCTAssertEqual(s.parola, "")
    }

    // MARK: - A5: zip solo su iCloud Drive

    /// Lo zip solo su iCloud Drive conta come parte presente, ma si dice per nome che i suoi file mancheranno.
    func testZipSoloOnlineConIlSuoNome() throws {
        let dir = try cartellaVuota("zip-online")
        defer { try? FileManager.default.removeItem(at: dir) }
        creaVuoti(["takeout-20261201T101500Z-001.zip", ".takeout-20261201T101500Z-002.zip.icloud",
                   ".IMG_0001.JPG.icloud"], in: dir)
        let analisi = try Analizzatore.analizza(cartella: dir)
        let codici = analisi.problemi.map(\.codice)
        XCTAssertFalse(codici.contains("parte-mancante"), "\(codici)")
        XCTAssertFalse(codici.contains("parte-doppia"), "\(codici)")
        let avvisoZip = try XCTUnwrap(analisi.problemi.first { $0.codice == "zip-solo-online" }, "\(codici)")
        XCTAssertEqual(avvisoZip.gravita, .avviso)
        XCTAssertEqual(avvisoZip.quanti, 1)
        XCTAssertEqual(avvisoZip.esempi, ["takeout-20261201T101500Z-002.zip"])
        XCTAssertTrue(avvisoZip.messaggio.contains("«takeout-20261201T101500Z-002.zip»"), avvisoZip.messaggio)
        XCTAssertTrue(avvisoZip.messaggio.contains("mancheranno"), avvisoZip.messaggio)
        // gli altri file solo online restano nell'avviso di sempre, senza lo zip
        let altri = try XCTUnwrap(analisi.problemi.first { $0.codice == "solo-online" }, "\(codici)")
        XCTAssertEqual(altri.quanti, 1)
        XCTAssertEqual(altri.esempi, [".IMG_0001.JPG.icloud"])
    }

    /// Il segnaposto rimasto accanto allo zip già scaricato (con lo stesso nome o come «… (1).zip») non è una parte
    /// doppia e non è uno zip solo online.
    func testSegnapostoAccantoAlloZipScaricato() throws {
        for scaricato in ["takeout-20261201T101500Z-002.zip", "takeout-20261201T101500Z-002 (1).zip"] {
            let dir = try cartellaVuota("zip-scaricato")
            defer { try? FileManager.default.removeItem(at: dir) }
            creaVuoti(["takeout-20261201T101500Z-001.zip", scaricato, ".takeout-20261201T101500Z-002.zip.icloud"], in: dir)
            let inventario = try Inventario.crea(cartella: dir)
            XCTAssertEqual(inventario.zipSegnaposto, [], scaricato)
            XCTAssertEqual(inventario.parti.count, 1, scaricato)
            XCTAssertEqual(inventario.parti.first?.doppie, [], scaricato)
            XCTAssertEqual(inventario.parti.first?.mancanti, [], scaricato)
            let codici = try Analizzatore.analizza(cartella: dir).problemi.map(\.codice)
            XCTAssertFalse(codici.contains("parte-doppia"), "\(scaricato): \(codici)")
            XCTAssertFalse(codici.contains("zip-solo-online"), "\(scaricato): \(codici)")
            XCTAssertFalse(codici.contains("parte-mancante"), "\(scaricato): \(codici)")
        }
    }
}
