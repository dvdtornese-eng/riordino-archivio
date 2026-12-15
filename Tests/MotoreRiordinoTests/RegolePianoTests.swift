// RegolePianoTests.swift
// Prove delle regole del Pianificatore senza l'archivio finto: date nei nomi, nomi sicuri, nomi doppi,
// impronta SHA-256, e uno zip con percorsi che proverebbero a uscire dalla cartella del risultato.

import XCTest
@testable import MotoreRiordino

final class DataNelNomeTests: XCTestCase {
    func testNomiConData() {
        XCTAssertEqual(DataNelNome.giorno("IMG_20190714_123456.jpg")?.testo, "2019-07-14")
        XCTAssertEqual(DataNelNome.giorno("PXL_20230101_000102345.MP.jpg")?.testo, "2023-01-01")
        XCTAssertEqual(DataNelNome.giorno("Screenshot_2021-06-15-12-34-56.png")?.testo, "2021-06-15")
        XCTAssertEqual(DataNelNome.giorno("2018-12-25 10.00.00.heic")?.testo, "2018-12-25")
        XCTAssertEqual(DataNelNome.giorno("WhatsApp Image 2020.02.29 at 10.00.jpeg")?.testo, "2020-02-29")
        XCTAssertEqual(DataNelNome.giorno("VID_19991231_235959.mp4")?.testo, "1999-12-31")
    }

    func testNomiSenzaData() {
        XCTAssertNil(DataNelNome.giorno("IMG_0001.JPG"))
        XCTAssertNil(DataNelNome.giorno("DSC_20191399.JPG"), "mese 13")
        XCTAssertNil(DataNelNome.giorno("IMG_20190230_1.jpg"), "30 febbraio")
        XCTAssertNil(DataNelNome.giorno("2021-02-29.jpg"), "il 2021 non è bisestile")
        XCTAssertNil(DataNelNome.giorno("foto_120190714.jpg"), "nove cifre di fila: non è una data")
        XCTAssertNil(DataNelNome.giorno("18000101.jpg"), "anno fuori dall'intervallo")
        XCTAssertNil(DataNelNome.giorno("vacanze.20190714"), "la data è nell'estensione, non nel nome")
    }

    func testGiorni() {
        XCTAssertNotNil(Giorno(anno: 2024, mese: 2, giorno: 29))
        XCTAssertNil(Giorno(anno: 1900, mese: 2, giorno: 29))
        XCTAssertNotNil(Giorno(anno: 2000, mese: 2, giorno: 29))
        XCTAssertEqual(Giorno(anno: 2019, mese: 7, giorno: 14)?.esteso, "14 luglio 2019")
        // 31 dicembre 2023, 23:30 UTC
        let istante: Int64 = 1_704_065_400
        XCTAssertEqual(Giorno.di(istante: istante, fuso: TimeZone(identifier: "UTC")!)?.testo, "2023-12-31")
        XCTAssertEqual(Giorno.di(istante: istante, fuso: TimeZone(identifier: "Europe/Rome")!)?.testo, "2024-01-01")
        XCTAssertEqual(SchemaFoto.annoMese.cartelle(Giorno(anno: 2019, mese: 7, giorno: 4)!), ["2019", "2019-07"])
        XCTAssertEqual(DataModifica.dos(0x4E8E).flatMap { Giorno.di($0, fuso: TimeZone(identifier: "UTC")!)?.testo },
                       "2019-04-14", "data DOS: (2019-1980)<<9 | 4<<5 | 14")
        XCTAssertNil(DataModifica.dos(0))
    }
}

final class NomiSicuriTests: XCTestCase {
    func testNomiCheEsconoDallaCartella() {
        XCTAssertEqual(NomiSicuri.nome("..", compatibili: false).nome, "__")
        XCTAssertEqual(NomiSicuri.nome(".", compatibili: false).nome, "_")
        XCTAssertEqual(NomiSicuri.nome("", compatibili: false).nome, "_")
        XCTAssertEqual(NomiSicuri.nome("a/b", compatibili: false).nome, "a_b")
        XCTAssertEqual(NomiSicuri.nome("..nascosto", compatibili: false).nome, "..nascosto")
        XCTAssertNil(NomiSicuri.nome("IMG_0001.JPG", compatibili: false).motivo)
    }

    func testCaratteriVietatiSuExFAT() {
        let r = NomiSicuri.nome("Domande: chi? cosa?.txt", compatibili: true)
        XCTAssertEqual(r.nome, "Domande_ chi_ cosa_.txt")
        XCTAssertNotNil(r.motivo)
        XCTAssertEqual(NomiSicuri.nome("Domande: chi? cosa?.txt", compatibili: false).nome, "Domande: chi? cosa?.txt")
        XCTAssertEqual(NomiSicuri.nome("a<b>c|d\"e*f\\g", compatibili: true).nome, "a_b_c_d_e_f_g")
    }

    func testNFCEAccenti() {
        let nfd = "Citta\u{300}.jpg"
        let r = NomiSicuri.nome(nfd, compatibili: false)
        XCTAssertTrue(Percorsi.stessiScalari(r.nome, "Citt\u{E0}.jpg"))
        XCTAssertEqual(NomiSicuri.chiave(["Foto", "CITTÀ.JPG"]), NomiSicuri.chiave(["foto", nfd]))
    }

    func testNomiTroppoLunghi() {
        let lungo = String(repeating: "è", count: 200) + ".jpeg"
        let r = NomiSicuri.nome(lungo, compatibili: false)
        XCTAssertLessThanOrEqual(r.nome.utf8.count, 255)
        XCTAssertTrue(r.nome.hasSuffix(".jpeg"))
        XCTAssertNotNil(r.motivo)
        let conNumero = NomiSicuri.conNumero(r.nome, 12)
        XCTAssertLessThanOrEqual(conNumero.utf8.count, 255)
        XCTAssertTrue(conNumero.hasSuffix(" (12).jpeg"))
    }

    func testNumeroPrimaDellEstensione() {
        XCTAssertEqual(NomiSicuri.conNumero("IMG_0001.JPG", 2), "IMG_0001 (2).JPG")
        XCTAssertEqual(NomiSicuri.conNumero("archivio.tar.gz", 3), "archivio.tar (3).gz")
        XCTAssertEqual(NomiSicuri.conNumero("LEGGIMI", 2), "LEGGIMI (2)")
        XCTAssertEqual(NomiSicuri.conNumero(".nascosto", 2), ".nascosto (2)")
    }

    func testRiservatore() {
        // chi viene prima tiene il nome; il nome «(2)» che c'era già nel backup non viene mai tolto
        var r = Riservatore(cartelleDi: [])
        let fine = r.assegna([["Foto", "x.jpg"], ["Foto", "X.JPG"], ["Foto", "x (2).jpg"], ["Foto", "x.jpg"]])
        XCTAssertEqual(fine, [["Foto", "x.jpg"], ["Foto", "X (3).JPG"], ["Foto", "x (2).jpg"], ["Foto", "x (4).jpg"]])
        // i nomi già presi restano presi anche per le richieste dopo
        XCTAssertEqual(r.assegna([["Foto", "x.jpg"]]), [["Foto", "x (5).jpg"]])
        // un file non prende il nome di una cartella del risultato
        var c = Riservatore(cartelleDi: [["Drive", "Casa", "a.pdf"]])
        XCTAssertEqual(c.assegna([["Drive", "casa"], ["Drive", "Casa", "a.pdf"]]), [["Drive", "casa (2)"], ["Drive", "Casa", "a.pdf"]])
        // NFC e NFD sono lo stesso nome
        var n = Riservatore(cartelleDi: [])
        XCTAssertEqual(n.assegna([["Citt\u{E0}.jpg"], ["Citta\u{300}.jpg"]]).map { $0[0].hasPrefix("Citt") }, [true, true])
        XCTAssertEqual(n.presi.count, 2)
    }
}

final class SHA256Tests: XCTestCase {
    private func impronta(_ byte: [UInt8], aPezzi pezzo: Int? = nil) -> String {
        var s = SHA256()
        if let p = pezzo {
            var i = 0
            while i < byte.count { s.aggiungi(Array(byte[i..<min(i + p, byte.count)])); i += p }
        } else {
            s.aggiungi(byte)
        }
        return SHA256.esadecimale(impronta: s.fine())
    }

    func testVettoriUfficiali() {
        XCTAssertEqual(impronta([]), "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
        XCTAssertEqual(impronta(Array("abc".utf8)), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        XCTAssertEqual(impronta(Array("abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq".utf8)),
                       "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1")
        let milione = [UInt8](repeating: UInt8(ascii: "a"), count: 1_000_000)
        XCTAssertEqual(impronta(milione), "cdc76e5c9914fb9281a1c7e284d73e67f1809a48a497200e046d39ccc7112cd0")
        // a pezzi di misure strane: stesso risultato
        XCTAssertEqual(impronta(milione, aPezzi: 997), "cdc76e5c9914fb9281a1c7e284d73e67f1809a48a497200e046d39ccc7112cd0")
        // 55, 56 e 64 byte: i casi di confine del riempimento
        XCTAssertEqual(impronta([UInt8](repeating: 0x61, count: 55)), "9f4390f8d30c2dd92ec9f095b65e2b9ae9b0a925a5258e241c9f1e910f734318")
        XCTAssertEqual(impronta([UInt8](repeating: 0x61, count: 56)), "b35439a4ac6f0948b6d6f9e3c6af0f5f590ce20f1bde7090ef7970686ec6738a")
        XCTAssertEqual(impronta([UInt8](repeating: 0x61, count: 64)), "ffe054fe7ae0cb6dc65c3af9b61d5209f439851db43d0ba5997337df154668eb")
    }
}

final class PercorsiNelloZipTests: XCTestCase {
    /// Uno zip di Takeout con nomi che proverebbero a uscire dalla cartella del risultato («..», «/» in testa):
    /// nel piano ogni percorso resta dentro la destinazione.
    func testNessunPercorsoEsce() throws {
        let c = try CartellaProva()
        var z = ZipFinto()
        let json = Array("""
        {"title": "IMG_1.JPG", "photoTakenTime": {"timestamp": "1563100000"}, "creationTime": {"timestamp": "1563100000"},
         "geoData": {"latitude": 0.0, "longitude": 0.0}}
        """.utf8)
        z.voci = [
            VoceFinta("Takeout/archive_browser.html", Array("<html></html>".utf8)),
            VoceFinta("Takeout/Google Foto/Photos from 2019/IMG_1.JPG", [0xFF, 0xD8, 0xFF, 0xE0] + byteDiProva(300)),
            VoceFinta("Takeout/Google Foto/Photos from 2019/IMG_1.JPG.supplemental-metadata.json", json),
            VoceFinta("Takeout/Drive/../../../fuori.txt", Array("fuori".utf8)),
            VoceFinta("Takeout/Drive/./punto/../dentro.txt", Array("dentro".utf8)),
            VoceFinta("/Takeout/Drive/assoluto.txt", Array("assoluto".utf8)),
            VoceFinta("../fuori-da-takeout.txt", Array("su".utf8)),
        ]
        try c.scrivi("takeout-20261201T101500Z-001.zip", z.costruisci())
        var o = OpzioniPiano()
        o.fusoOrario = TimeZone(identifier: "UTC")!
        let p = try Pianificatore.pianifica(cartella: c.url, opzioni: o)
        XCTAssertEqual(p.riconoscimento.tipo, .googleTakeout)
        XCTAssertTrue(p.pronto)
        XCTAssertTrue(p.conti.tornano)
        XCTAssertEqual(p.file.count, 7)
        for v in p.file {
            let a = try XCTUnwrap(v.a, v.da)
            XCTAssertFalse(a.hasPrefix("/"), a)
            XCTAssertFalse(Percorsi.componenti(a).contains { $0 == "." || $0 == ".." }, a)
            // il percorso risolto resta dentro la destinazione
            let risolto = URL(fileURLWithPath: "/destinazione").appendingPathComponent(a).standardizedFileURL.path
            XCTAssertTrue(risolto.hasPrefix("/destinazione/"), risolto)
        }
        XCTAssertEqual(p.file.first { $0.da.hasSuffix("fuori.txt") && $0.da.contains("Drive") }?.a, "Drive/__/__/__/fuori.txt")
        XCTAssertEqual(p.file.first { $0.da.hasSuffix("IMG_1.JPG") }?.a, "Foto/2019/2019-07/IMG_1.JPG")
    }
}
