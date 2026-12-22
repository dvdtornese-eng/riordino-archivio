// RegoleTests.swift
// Prove delle regole senza file: sequenza delle parti, abbinamento foto–JSON, riconoscimento,
// lettori di CSV, JSON e mbox.

import XCTest
@testable import MotoreRiordino

final class SequenzaPartiTests: XCTestCase {
    func testTakeoutConBuchiEDoppie() {
        let s = SequenzaParti.trova(nomiZip: [
            "takeout-20261201T101500Z-001.zip", "takeout-20261201T101500Z-002.zip",
            "takeout-20261201T101500Z-002 (1).zip", "takeout-20261201T101500Z-005.zip",
            "foto-vacanze.zip",
        ])
        XCTAssertEqual(s.count, 1)
        XCTAssertEqual(s[0].tipo, .takeout)
        XCTAssertEqual(s[0].prefisso, "takeout-20261201T101500Z")
        XCTAssertEqual(s[0].trovate, [1, 2, 5])
        XCTAssertEqual(s[0].mancanti, [3, 4])
        XCTAssertEqual(s[0].doppie, [2])
        XCTAssertNil(s[0].totaleDichiarato)
    }

    func testDueEsportazioniEContatoreInMezzo() {
        let s = SequenzaParti.trova(nomiZip: [
            "takeout-20261201T101500Z-3-001.zip", "takeout-20261201T101500Z-3-002.zip",
            "takeout-20250105T080000Z-001.zip",
        ])
        XCTAssertEqual(s.map(\.prefisso), ["takeout-20250105T080000Z", "takeout-20261201T101500Z-3"])
        XCTAssertEqual(s.map(\.mancanti), [[], []])
    }

    func testICloudConTotaleNelNome() {
        let s = SequenzaParti.trova(nomiZip: ["iCloud Photos Part 1 of 3.zip", "iCloud Photos Part 3 of 3.zip"])
        XCTAssertEqual(s.count, 1)
        XCTAssertEqual(s[0].tipo, .icloud)
        XCTAssertEqual(s[0].totaleDichiarato, 3)
        XCTAssertEqual(s[0].mancanti, [2])
        XCTAssertTrue(SequenzaParti.eNomeICloud("icloud photos part 2 of 3 (1).zip"))
        XCTAssertFalse(SequenzaParti.eNomeTakeout("takeout.zip"))
    }

    /// Lo zip 003 è solo su iCloud Drive (segnaposto «.nome.zip.icloud»): la parte c'è, quindi non si dice «manca».
    func testZipSoloSuICloudContanoComePresenti() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("segnaposto-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        for nome in ["takeout-20261201T101500Z-001.zip", "takeout-20261201T101500Z-002.zip",
                     ".takeout-20261201T101500Z-003.zip.icloud"] {
            FileManager.default.createFile(atPath: dir.appendingPathComponent(nome).path, contents: Data())
        }
        let inventario = try Inventario.crea(cartella: dir)
        XCTAssertEqual(inventario.zipSegnaposto, ["takeout-20261201T101500Z-003.zip"])
        XCTAssertEqual(inventario.parti.count, 1)
        XCTAssertEqual(inventario.parti[0].mancanti, [])
    }
}

final class AbbinatoreTests: XCTestCase {
    func testRegoleDiAbbinamento() {
        typealias M = AbbinatoreGoogle.Media
        typealias J = AbbinatoreGoogle.DatiJSON
        let lungo = "Screenshot_20230115-101010_Applicazione.jpg"
        let jsonLungo = String((lungo + ".supplemental-metadata").prefix(46)) + ".json"
        let titoloLungo = "Una foto con un nome davvero molto lungo per Google.jpg"
        let media: [M] = [
            M(cartella: "F", nome: "IMG_0001.JPG"),                  // 0 esatto (nuovo formato)
            M(cartella: "F", nome: "IMG_0002.JPG"),                  // 1 esatto (vecchio formato)
            M(cartella: "F", nome: lungo),                           // 2 nome del JSON tagliato a 46
            M(cartella: "F", nome: "IMG_0003(1).JPG"),               // 3 «(1)» spostato
            M(cartella: "F", nome: "IMG_0003.JPG"),                  // 4 esatto
            M(cartella: "F", nome: "IMG_0004.JPG"),                  // 5 esatto
            M(cartella: "F", nome: "IMG_0004-modificato.JPG"),       // 6 usa il JSON dell'originale
            M(cartella: "F", nome: "IMG_0005.HEIC"),                 // 7 esatto
            M(cartella: "F", nome: "IMG_0005.MP4"),                  // 8 video della Live Photo
            M(cartella: "F", nome: "Una foto con un nome davvero molto lungo per Go.jpg"),   // 9 dal «title»
            M(cartella: "F", nome: "IMG_0099.PNG"),                  // 10 senza dati
            M(cartella: "Album", nome: "IMG_0100.JPG"),              // 11 il JSON sta in un'altra cartella
        ]
        let json: [J] = [
            J(cartella: "F", nome: "IMG_0001.JPG.supplemental-metadata.json", titolo: "IMG_0001.JPG"),
            J(cartella: "F", nome: "IMG_0002.JPG.json", titolo: "IMG_0002.JPG"),
            J(cartella: "F", nome: jsonLungo, titolo: lungo),
            J(cartella: "F", nome: "IMG_0003.JPG.supplemental-metadata(1).json", titolo: "IMG_0003.JPG"),
            J(cartella: "F", nome: "IMG_0003.JPG.supplemental-metadata.json", titolo: "IMG_0003.JPG"),
            J(cartella: "F", nome: "IMG_0004.JPG.supplemental-metadata.json", titolo: "IMG_0004.JPG"),
            J(cartella: "F", nome: "IMG_0005.HEIC.supplemental-metadata.json", titolo: "IMG_0005.HEIC"),
            J(cartella: "F", nome: "Una foto con un nome davvero molto lu.json", titolo: titoloLungo),
            J(cartella: "F", nome: "IMG_0098.JPG.supplemental-metadata.json", titolo: "IMG_0098.JPG"),
            J(cartella: "Altro", nome: "IMG_0100.JPG.supplemental-metadata.json", titolo: "IMG_0100.JPG"),
        ]
        let r = AbbinatoreGoogle.abbina(media: media, json: json)
        XCTAssertEqual(r.esiti, [
            .proprio(json: 0, regola: .esatto), .proprio(json: 1, regola: .esatto),
            .proprio(json: 2, regola: .troncato), .proprio(json: 3, regola: .numeroSpostato),
            .proprio(json: 4, regola: .esatto), .proprio(json: 5, regola: .esatto),
            .dallOriginale(json: 5), .proprio(json: 6, regola: .esatto), .dallaCompagna(json: 6),
            .proprio(json: 7, regola: .titolo), .nessuno, .nessuno,
        ])
        XCTAssertEqual(r.conDatiPropri, 8)
        XCTAssertEqual(r.datiDellOriginale, 1)
        XCTAssertEqual(r.datiDellaCompagna, 1)
        XCTAssertEqual(r.senzaDati, 2)
        XCTAssertEqual(r.datiSenzaFoto, 2)
        XCTAssertEqual(r.perRegola, ["esatto": 5, "troncato": 1, "numero-spostato": 1, "titolo": 1])
    }

    func testNomiEAccenti() {
        // stessa foto con il nome scritto in NFD (Mac) e il JSON in NFC: si abbinano
        let r = AbbinatoreGoogle.abbina(
            media: [.init(cartella: "Città", nome: "Caffe\u{0300}.jpg")],
            json: [.init(cartella: "Citta\u{0300}", nome: "Caffè.jpg.supplemental-metadata.json", titolo: nil)])
        XCTAssertEqual(r.conDatiPropri, 1)
        // il «(n)» è quello dell'originale (la copia numerata): si tiene
        XCTAssertEqual(AbbinatoreGoogle.nomeOriginale("IMG_1-edited(1).jpg"), "IMG_1(1).jpg")
        XCTAssertNil(AbbinatoreGoogle.nomeOriginale("-edited.jpg"))
        XCTAssertEqual(AbbinatoreGoogle.nomeMediaDelJSON("IMG_1.JPG.supplemental-met(2).json"), "IMG_1.JPG")
    }
}

final class RiconoscitoreTests: XCTestCase {
    func testGoogleSoloConSegnaliDiContenutoOStruttura() {
        var i = Indizi()
        i.elementi = 20
        i.zipConNomeTakeout = 3
        i.nomiLocalizzatiGoogle = 10
        XCTAssertEqual(Riconoscitore.decidi(i).tipo, .sconosciuto, "i soli nomi non bastano")
        i.jsonFotoGoogle = 5
        let r = Riconoscitore.decidi(i)
        XCTAssertEqual(r.tipo, .googleTakeout)
        XCTAssertNil(r.formaICloud)
        XCTAssertEqual(r.segnali.map(\.codice), ["json-foto-google", "nome-zip-takeout", "nomi-localizzati"])
    }

    func testFormeDiICloud() {
        var i = Indizi()
        i.elementi = 5
        i.mediaInAnnoMeseGiorno = 5
        XCTAssertEqual(Riconoscitore.decidi(i).formaICloud, .icloudpd)
        i.photoDetails = 1
        XCTAssertEqual(Riconoscitore.decidi(i).formaICloud, .privacyApple)
        i.librerieFoto = 1
        XCTAssertEqual(Riconoscitore.decidi(i).formaICloud, .privacyApple, "la libreria accanto al resto non decide")
        var l = Indizi()
        l.librerieFoto = 1
        XCTAssertEqual(Riconoscitore.decidi(l).tipo, .iCloudFoto)
        XCTAssertEqual(Riconoscitore.decidi(l).formaICloud, .libreriaFoto)
        var e = Indizi()
        e.elementi = 2
        e.aaeApple = 1
        XCTAssertEqual(Riconoscitore.decidi(e).tipo, .iCloudFoto)
        XCTAssertEqual(Riconoscitore.decidi(e).formaICloud, .esportazioneFoto)
    }

    func testMistoSoloConSegnaliAppleForti() {
        var i = Indizi()
        i.elementi = 30
        i.jsonFotoGoogle = 10
        i.fileSottoTakeout = 30
        i.aaeApple = 2
        XCTAssertEqual(Riconoscitore.decidi(i).tipo, .googleTakeout, ".AAE da soli non fanno un backup Apple")
        i.photoDetails = 1
        XCTAssertEqual(Riconoscitore.decidi(i).tipo, .misto)
    }

    func testVuoto() {
        XCTAssertEqual(Riconoscitore.decidi(Indizi()).tipo, .vuoto)
    }
}

final class LettoriTestoTests: XCTestCase {
    func testCSV() {
        let testo = "\u{FEFF}imgName,nota\r\n\"IMG, 1.JPG\",\"detto \"\"ciao\"\"\"\r\nIMG_2.JPG,\n\n"
        XCTAssertEqual(LettoreCSV.righe(Array(testo.utf8)), [
            ["imgName", "nota"], ["IMG, 1.JPG", "detto \"ciao\""], ["IMG_2.JPG", ""],
        ])
        XCTAssertEqual(LettoreCSV.annoApple("Saturday June 4,2022 12:11 PM GMT"), 2022)
        XCTAssertNil(LettoreCSV.annoApple("ieri"))
    }

    func testJSONDiGoogleFoto() {
        let sidecar = #"{"title":"IMG_1.JPG","photoTakenTime":{"timestamp":"1577836800"},"archived":true}"#
        let info = InfoJSON.leggi(Array(sidecar.utf8), nomeFile: "IMG_1.JPG.supplemental-metadata.json")
        XCTAssertEqual(info?.sidecar, true)
        XCTAssertEqual(info?.titolo, "IMG_1.JPG")
        XCTAssertEqual(info?.annoScatto, 2020)
        XCTAssertEqual(info?.archiviato, true)
        XCTAssertEqual(info?.cestinato, false)
        let album = InfoJSON.leggi(Array(#"{"title":"Vacanze"}"#.utf8), nomeFile: "metadati.json")
        XCTAssertEqual(album?.album, true)
        XCTAssertEqual(album?.sidecar, false)
        XCTAssertNil(InfoJSON.leggi(Array("non json".utf8), nomeFile: "x.json"))
    }

    func testPostaGmailLettaAPezzi() {
        let mbox = """
        From 1234@xxx Sat May 04 10:00:00 +0000 2019
        X-GM-THRID: 1
        X-Gmail-Labels: Posta in arrivo,Importante,
         "Lavoro, 2019"
        Subject: uno

        From qui nel testo non apre un messaggio
        From 1235@xxx Mon Jan 02 10:00:00 +0000 2023
        X-Gmail-Labels: Posta inviata
        Subject: due

        corpo
        """
        var c = ContatorePosta()
        // pezzi piccolissimi: le righe si ricompongono a cavallo dei pezzi
        let byte = Array(mbox.utf8)
        stride(from: 0, to: byte.count, by: 7).forEach { c.aggiungi(Array(byte[$0..<min($0 + 7, byte.count)])) }
        c.fine()
        XCTAssertEqual(c.messaggi, 2)
        XCTAssertEqual(c.annoDa, 2019)
        XCTAssertEqual(c.annoA, 2023)
        XCTAssertEqual(c.etichette, ["Posta in arrivo", "Importante", "Lavoro, 2019", "Posta inviata"])
        XCTAssertTrue(c.conIntestazioniGmail)
        XCTAssertTrue(ContatorePosta.eGmail(Array(mbox.utf8.prefix(120))))
        XCTAssertFalse(ContatorePosta.eGmail(Array("From a b 2020\nSubject: x\n\n".utf8)))
    }
}
