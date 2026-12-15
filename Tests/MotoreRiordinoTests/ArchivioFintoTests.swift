// ArchivioFintoTests.swift
// Prove sull'archivio finto di prove/crea-archivio-finto.py: i numeri della scheda devono essere esatti.
//
// L'archivio si prende da RIORDINO_ARCHIVIO_FINTO (come fa la CI) oppure si crea in una cartella
// temporanea con python3. Se python3 non c'è e la variabile non è impostata, le prove si saltano.

import XCTest
import CZlib
@testable import MotoreRiordino

/// L'archivio finto, creato una volta sola per tutte le prove.
final class ArchivioFinto: @unchecked Sendable {
    static let condiviso = ArchivioFinto()

    private let lock = NSLock()
    private var risultato: Result<URL, Error>?

    struct Mancante: Error, CustomStringConvertible { let description: String }

    func cartella() throws -> URL {
        lock.lock()
        defer { lock.unlock() }
        if risultato == nil { risultato = Result { try Self.prepara() } }
        return try risultato!.get()
    }

    private static func prepara() throws -> URL {
        if let percorso = ProcessInfo.processInfo.environment["RIORDINO_ARCHIVIO_FINTO"], !percorso.isEmpty {
            let url = URL(fileURLWithPath: percorso, isDirectory: true)
            guard FileManager.default.fileExists(atPath: url.appendingPathComponent("takeout").path) else {
                throw Mancante(description: "RIORDINO_ARCHIVIO_FINTO=\(percorso) ma lì non c'è l'archivio finto")
            }
            return url
        }
        // Tests/MotoreRiordinoTests/ArchivioFintoTests.swift → cartella del pacchetto
        let pacchetto = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let script = pacchetto.appendingPathComponent("prove/crea-archivio-finto.py")
        let uscita = FileManager.default.temporaryDirectory.appendingPathComponent("riordino-archivio-finto-\(UUID().uuidString)")
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        p.arguments = ["python3", "-I", script.path, uscita.path]
        p.standardOutput = FileHandle.nullDevice
        try p.run()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else {
            throw XCTSkip("python3 non disponibile (o lo script è fallito): imposta RIORDINO_ARCHIVIO_FINTO")
        }
        return uscita
    }
}

final class ArchivioFintoTests: XCTestCase {

    private func analizza(_ sottocartella: String) throws -> Analisi {
        let base = try ArchivioFinto.condiviso.cartella()
        let url = sottocartella.isEmpty ? base : base.appendingPathComponent(sottocartella)
        return try Analizzatore.analizza(cartella: url)
    }

    private func codici(_ a: Analisi) -> [String: Problema.Gravita] {
        Dictionary(a.problemi.map { ($0.codice, $0.gravita) }, uniquingKeysWith: { p, _ in p })
    }

    func testTakeoutDivisoInParti() throws {
        let a = try analizza("takeout")
        XCTAssertEqual(a.riconoscimento.tipo, .googleTakeout)
        XCTAssertTrue(a.soloLettura)

        // zip, parti, zip troncato
        XCTAssertEqual(a.totale.zip, 4)
        XCTAssertEqual(a.totale.file, 74)
        XCTAssertEqual(a.totale.fileNegliZip, 74)
        XCTAssertEqual(a.totale.fileSciolti, 0)
        XCTAssertEqual(a.archivi.map(\.file), [33, 11, 27, 3])
        XCTAssertEqual(a.archivi.map(\.stato), [.integro, .integro, .integro, .troncato])
        XCTAssertEqual(a.archivi[3].vociRecuperate, 3)
        XCTAssertEqual(a.archivi[0].nomiUTF8ConFlag, 7)
        XCTAssertEqual(a.parti.count, 1)
        XCTAssertEqual(a.parti[0].trovate, [1, 2, 4, 5])
        XCTAssertEqual(a.parti[0].mancanti, [3])
        XCTAssertEqual(a.parti[0].doppie, [])
        XCTAssertEqual(a.percorsiInPiuZip.uguali + a.percorsiInPiuZip.diversi, 0)

        // Google Foto
        let f = try XCTUnwrap(a.google?.foto)
        XCTAssertEqual(f.cartella, "Google Foto")
        XCTAssertEqual(f.riconosciutaDa, "contenuto")
        XCTAssertEqual(f.immagini, 27)
        XCTAssertEqual(f.video, 2)
        XCTAssertEqual(f.annoDa, 2019)
        XCTAssertEqual(f.annoA, 2023)
        XCTAssertEqual(f.cartelleAnno, 5)
        XCTAssertEqual(f.album, 1)
        XCTAssertEqual(f.inArchivio, 1)
        XCTAssertEqual(f.nelCestino, 1)
        XCTAssertEqual(f.bloccate, 1)
        XCTAssertEqual(f.copieInPiu, 1)
        XCTAssertEqual(f.soloInAlbum, 2)
        XCTAssertEqual(f.fileDiDati, 25)
        XCTAssertEqual(f.datiAlbum, 1)
        XCTAssertEqual(f.estensioneSbagliata, 1)
        XCTAssertEqual(f.nomiNFD, 1)
        XCTAssertEqual(f.abbinamento.conDatiPropri, 24)
        XCTAssertEqual(f.abbinamento.datiDellOriginale, 1)
        XCTAssertEqual(f.abbinamento.datiDellaFotoCompagna, 1)
        XCTAssertEqual(f.abbinamento.senzaDati, 3)
        XCTAssertEqual(f.abbinamento.datiSenzaFoto, 1)
        XCTAssertEqual(f.abbinamento.perRegola, ["esatto": 19, "numero-spostato": 2, "troncato": 2, "titolo": 1])
        XCTAssertEqual(f.abbinamento.esempiSenzaDati, ["Takeout/Google Foto/Foto del 2023/IMG_0062.PNG",
                                                    "Takeout/Google Foto/Foto del 2023/IMG_20230812_101500.jpg",
                                                    "Takeout/Google Foto/Foto del 2023/DSC_0100.NEF"])

        // Posta, Drive, altri servizi
        let p = try XCTUnwrap(a.google?.posta)
        XCTAssertEqual(p.fileMbox, 1)
        XCTAssertEqual(p.conIntestazioniGmail, 1)
        XCTAssertEqual(p.messaggi, 8)
        XCTAssertEqual(p.annoDa, 2019)
        XCTAssertEqual(p.annoA, 2023)
        XCTAssertEqual(p.etichette, 8)
        let d = try XCTUnwrap(a.google?.drive)
        XCTAssertEqual(d.file, 14)
        XCTAssertEqual(d.cartelle, 8)
        XCTAssertEqual(d.nomiNumerati, 1)
        XCTAssertEqual(d.perTipo, ["PDF": 6, "Fogli di calcolo": 2, "Testo semplice": 2, "Documenti di testo": 1,
                                   "Presentazioni": 1, "Immagini": 2])
        XCTAssertEqual(a.google?.altriServizi.map(\.cartella), ["Calendar", "Contatti"])
        XCTAssertEqual(a.google?.altriServizi.map(\.contenuto), ["calendario", "contatti"])
        XCTAssertEqual(a.google?.fileTakeout, 1)
        XCTAssertNil(a.icloud)

        let c = codici(a)
        XCTAssertEqual(c["zip-troncato"], .grave)
        XCTAssertEqual(c["parte-mancante"], .avviso)
        XCTAssertEqual(c["foto-senza-dati"], .info)
        XCTAssertEqual(c["dati-senza-foto"], .info)
        XCTAssertEqual(c["estensione-sbagliata"], .info)
        XCTAssertEqual(c["nomi-nfd"], .info)
        XCTAssertEqual(a.problemi.count, 6)
    }

    func testTakeoutGiaEstratto() throws {
        let a = try analizza("takeout-estratto")
        XCTAssertEqual(a.riconoscimento.tipo, .googleTakeout)
        XCTAssertEqual(a.totale.zip, 0)
        XCTAssertEqual(a.totale.fileSciolti, 69)
        XCTAssertEqual(a.parti, [])
        let f = try XCTUnwrap(a.google?.foto)
        XCTAssertEqual(f.immagini + f.video, 28)
        XCTAssertEqual(f.copieInPiu, 1)
        XCTAssertEqual(f.abbinamento.conDatiPropri, 23)
        XCTAssertEqual(f.abbinamento.datiDellOriginale, 1)
        XCTAssertEqual(f.abbinamento.datiDellaFotoCompagna, 1)
        XCTAssertEqual(f.abbinamento.senzaDati, 3)
        XCTAssertEqual(f.abbinamento.datiSenzaFoto, 1)
        XCTAssertEqual(a.google?.drive?.file, 11, "senza i due nomi che esistono solo negli zip")
        XCTAssertEqual(a.google?.posta?.messaggi, 8)
        XCTAssertNil(codici(a)["zip-troncato"])
    }

    func testICloudDaPrivacyApple() throws {
        let a = try analizza("icloud")
        XCTAssertEqual(a.riconoscimento.tipo, .iCloudFoto)
        XCTAssertEqual(a.riconoscimento.formaICloud, .privacyApple)
        XCTAssertNil(a.google)
        XCTAssertEqual(a.totale.zip, 3)
        XCTAssertEqual(a.totale.file, 30)
        XCTAssertEqual(a.parti.count, 1)
        XCTAssertEqual(a.parti[0].tipo, .icloud)
        XCTAssertEqual(a.parti[0].trovate, [1, 2, 3])
        XCTAssertEqual(a.parti[0].totaleDichiarato, 3)
        XCTAssertEqual(a.parti[0].mancanti, [])

        let i = try XCTUnwrap(a.icloud)
        XCTAssertEqual(i.immagini, 15)
        XCTAssertEqual(i.video, 6)
        XCTAssertEqual(i.annoDa, 2016)
        XCTAssertEqual(i.annoA, 2025)
        XCTAssertEqual(i.fileDettagli, 3)
        XCTAssertEqual(i.fileDettagliConColonneGiuste, 3)
        XCTAssertEqual(i.righeDettagli, 19)
        XCTAssertEqual(i.conRiga, 18)
        XCTAssertEqual(i.senzaRiga, 3)
        XCTAssertEqual(i.righeSenzaFile, 1)
        XCTAssertEqual(i.preferite, 1)
        XCTAssertEqual(i.nascoste, 2)
        XCTAssertEqual(i.eliminate, 1)
        XCTAssertEqual(i.album, 3)
        XCTAssertEqual(i.vociAlbum, 8)
        XCTAssertEqual(i.ricordi, 1)
        XCTAssertEqual(i.modificate, 1)
        XCTAssertEqual(i.aae, 2)
        XCTAssertEqual(i.livePhoto, 4)
        XCTAssertEqual(i.nomiUgualiTraParti, 1)

        let c = codici(a)
        XCTAssertEqual(c["foto-senza-riga"], .info)
        XCTAssertEqual(c["righe-senza-file"], .info)
        XCTAssertEqual(c["nomi-uguali-tra-parti"], .info)
        XCTAssertNil(c["percorso-in-piu-zip"], "in iCloud lo stesso nome in due parti non è un doppione")
    }

    func testMistoRifiutato() throws {
        let a = try analizza("")
        XCTAssertEqual(a.riconoscimento.tipo, .misto)
        XCTAssertEqual(codici(a)["misto"], .grave)
        XCTAssertEqual(a.totale.zip, 7)
        XCTAssertEqual(a.totale.file, 211)
    }

    func testCartellaVuotaENonEsistente() throws {
        let c = try CartellaProva()
        let a = try Analizzatore.analizza(cartella: c.url)
        XCTAssertEqual(a.riconoscimento.tipo, .vuoto)
        XCTAssertEqual(codici(a)["vuoto"], .grave)
        XCTAssertThrowsError(try Analizzatore.analizza(cartella: c.url.appendingPathComponent("non-esiste")))
    }

    func testZipIllegibileEConPassword() throws {
        let c = try CartellaProva()
        try c.scrivi("rotto.zip", Array("non sono uno zip".utf8))
        var z = ZipFinto()
        var cifrata = VoceFinta("segreto.jpg", byteDiProva(40))
        cifrata.flag = 0x0001
        z.voci = [cifrata]
        try c.scrivi("password.zip", z.costruisci())
        let a = try Analizzatore.analizza(cartella: c.url)
        XCTAssertEqual(a.archivi.first { $0.nome == "rotto.zip" }?.stato, .illeggibile)
        XCTAssertEqual(a.archivi.first { $0.nome == "password.zip" }?.vociCifrate, 1)
        XCTAssertEqual(codici(a)["zip-illeggibile"], .grave)
        XCTAssertNotNil(codici(a)["zip-con-password"])
    }

    /// La promessa del passo 1: dopo l'analisi la cartella è identica, byte per byte.
    func testSoloLettura() throws {
        let base = try ArchivioFinto.condiviso.cartella()
        let prima = try Self.impronta(base)
        XCTAssertGreaterThan(prima.count, 60)
        _ = try Analizzatore.analizza(cartella: base)
        _ = try Analizzatore.analizza(cartella: base.appendingPathComponent("takeout"))
        _ = try Analizzatore.analizza(cartella: base.appendingPathComponent("icloud"))
        let dopo = try Self.impronta(base)
        XCTAssertEqual(prima, dopo)
    }

    func testSchedaEJSON() throws {
        let a = try analizza("takeout")
        let testo = Scheda.testo(a)
        XCTAssertTrue(testo.hasPrefix("Cosa c'è nel tuo backup\n"))
        XCTAssertTrue(testo.contains("Tipo: Google Takeout."))
        XCTAssertTrue(testo.contains("4 zip, 69 KB compressi"))
        XCTAssertTrue(testo.contains("27 foto e 2 video, dal 2019 al 2023."))
        XCTAssertTrue(testo.contains("Manca la parte 3 (ho trovato le parti 1, 2, 4 e 5)."))
        XCTAssertTrue(testo.contains("8 messaggi dal 2019 al 2023, 8 etichette."))
        XCTAssertTrue(testo.hasSuffix("Questa è solo un'analisi: nella cartella non ho scritto, spostato o cancellato nulla.\n"))

        // lo stesso archivio dà sempre lo stesso JSON
        let codifica = JSONEncoder()
        codifica.outputFormatting = [.sortedKeys]
        let uno = try codifica.encode(a)
        let due = try codifica.encode(try analizza("takeout"))
        XCTAssertEqual(uno, due)
        let oggetto = try XCTUnwrap(JSONSerialization.jsonObject(with: uno) as? [String: Any])
        XCTAssertEqual(oggetto["soloLettura"] as? Bool, true)
        XCTAssertEqual((oggetto["riconoscimento"] as? [String: Any])?["tipo"] as? String, "google-takeout")
    }

    func testTestiSemplici() {
        XCTAssertEqual(Testo.numero(1_234_567), "1.234.567")
        XCTAssertEqual(Testo.conta(1, "foto", "foto"), "1 foto")
        XCTAssertEqual(Testo.elenco(["a", "b", "c"]), "a, b e c")
        XCTAssertEqual(Testo.byte(999), "999 byte")
        XCTAssertEqual(Testo.byte(44_223), "44,2 KB")
        XCTAssertEqual(Testo.byte(3_500_000_000), "3,5 GB")
        XCTAssertEqual(Testo.byte(999_960), "1 MB")
    }

    // MARK: - impronta della cartella (percorso, dimensione, data di modifica, CRC del contenuto)

    static func impronta(_ cartella: URL) throws -> [String: String] {
        var risultato: [String: String] = [:]
        let fm = FileManager.default
        guard let giro = fm.enumerator(atPath: cartella.path) else { return [:] }
        while let relativo = giro.nextObject() as? String {
            let url = cartella.appendingPathComponent(relativo)
            let attributi = try fm.attributesOfItem(atPath: url.path)
            let tipo = attributi[.type] as? FileAttributeType
            let data = (attributi[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
            if tipo == .typeDirectory {
                risultato[relativo] = "cartella \(data)"
            } else {
                let byte = [UInt8](try Data(contentsOf: url))
                let crc = byte.withUnsafeBufferPointer { crc32(0, $0.baseAddress, uInt($0.count)) }
                risultato[relativo] = "\(byte.count) \(data) \(crc)"
            }
        }
        return risultato
    }
}
