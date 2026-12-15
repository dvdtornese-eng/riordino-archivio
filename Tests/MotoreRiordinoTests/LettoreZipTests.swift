// LettoreZipTests.swift
// Prove del lettore di zip: elenco dei file senza estrarre, ZIP64, nomi, zip rovinati.

import XCTest
@testable import MotoreRiordino

final class LettoreZipTests: XCTestCase {

    private func lettore(_ zip: inout ZipFinto, _ cartella: CartellaProva, nome: String = "prova.zip") throws -> LettoreZip {
        try LettoreZip(url: cartella.scrivi(nome, zip.costruisci()))
    }

    func testSenzaCompressioneEDeflate() throws {
        let c = try CartellaProva()
        let grande = byteDiProva(300_000)          // più del pezzo di lettura e del buffer della zlib
        var z = ZipFinto()
        z.voci = [VoceFinta("a.txt", Array("ciao".utf8)), VoceFinta("cartella/", [])]
        var compresso = VoceFinta("cartella/grande.bin", grande)
        compresso.metodo = 8
        z.voci.append(compresso)
        let l = try lettore(&z, c)
        let indice = try l.leggiIndice()
        XCTAssertFalse(indice.zip64)
        XCTAssertEqual(indice.voci.map(\.nome), ["a.txt", "cartella/", "cartella/grande.bin"])
        XCTAssertEqual(indice.voci[1].eCartella, true)
        XCTAssertEqual(indice.voci[2].metodo, 8)
        XCTAssertEqual(indice.voci[2].dimensione, 300_000)
        XCTAssertLessThan(indice.voci[2].dimensioneCompressa, 300_000)
        XCTAssertEqual(try l.leggi(indice.voci[0]), Array("ciao".utf8))
        XCTAssertEqual(try l.leggi(indice.voci[2]), grande)
        XCTAssertEqual(try l.leggi(indice.voci[2], massimo: 10), Array(grande[0..<10]))
        XCTAssertEqual(try l.leggi(indice.voci[1]), [])
    }

    func testZip64() throws {
        let c = try CartellaProva()
        var z = ZipFinto()
        var v1 = VoceFinta("uno.bin", byteDiProva(5000))
        v1.zip64 = true
        var v2 = VoceFinta("due.bin", byteDiProva(70_000, seme: 3))
        v2.zip64 = true
        v2.metodo = 8
        z.voci = [v1, v2]
        z.fineZip64 = true
        let l = try lettore(&z, c)
        let indice = try l.leggiIndice()
        XCTAssertTrue(indice.zip64)
        XCTAssertEqual(indice.voci.count, 2)
        XCTAssertTrue(indice.voci.allSatisfy(\.zip64))
        XCTAssertEqual(indice.voci[0].dimensione, 5000)
        XCTAssertEqual(indice.voci[1].dimensione, 70_000)
        XCTAssertEqual(try l.leggi(indice.voci[0]), byteDiProva(5000))
        XCTAssertEqual(try l.leggi(indice.voci[1]), byteDiProva(70_000, seme: 3))
        // anche il recupero sa leggere le intestazioni locali ZIP64
        let recupero = l.recuperaVoci()
        XCTAssertEqual(recupero.voci.map(\.nome), ["uno.bin", "due.bin"])
        XCTAssertEqual(recupero.voci.map(\.dimensione), [5000, 70_000])
    }

    func testCodificaDeiNomi() throws {
        let c = try CartellaProva()
        var z = ZipFinto()
        var conFlag = VoceFinta("Città.jpg", [1])
        conFlag.flag = 0x0800
        let senzaFlag = VoceFinta("Perù.jpg", [2])
        let cp437 = VoceFinta(byteNome: Array("Caf".utf8) + [0x82] + Array(".txt".utf8), [3])   // 0x82 = «é» in IBM 437
        var unicode = VoceFinta(byteNome: Array("Caf".utf8) + [0x82] + Array("2.txt".utf8), [4])
        unicode.nomeUnicode = "Cafè2.txt"
        var unicodeSbagliato = VoceFinta(byteNome: Array("Caf".utf8) + [0x82] + Array("3.txt".utf8), [5])
        unicodeSbagliato.nomeUnicode = "Altro.txt"
        unicodeSbagliato.crcNomeSbagliato = true
        z.voci = [VoceFinta("semplice.txt", [0]), conFlag, senzaFlag, cp437, unicode, unicodeSbagliato]
        let voci = try lettore(&z, c).leggiIndice().voci
        XCTAssertEqual(voci.map(\.nome), ["semplice.txt", "Città.jpg", "Perù.jpg", "Café.txt", "Cafè2.txt", "Café3.txt"])
        XCTAssertEqual(voci.map(\.codifica), [.ascii, .utf8ConFlag, .utf8SenzaFlag, .cp437, .campoUnicode, .cp437])
    }

    func testCommentoEByteInPiuAllInizio() throws {
        let c = try CartellaProva()
        var z = ZipFinto()
        z.voci = [VoceFinta("x.txt", Array("dentro".utf8))]
        z.prefisso = byteDiProva(1000)
        // il commento contiene la firma della fine: va scelta quella vera, che arriva alla fine del file
        z.commento = Array("nota PK".utf8) + [0x50, 0x4b, 0x05, 0x06] + Array(" fine".utf8)
        let l = try lettore(&z, c)
        let voci = try l.leggiIndice().voci
        XCTAssertEqual(voci.map(\.nome), ["x.txt"])
        XCTAssertEqual(voci[0].offsetIntestazione, 1000)
        XCTAssertEqual(try l.leggi(voci[0]), Array("dentro".utf8))
    }

    func testZipTroncatoERecupero() throws {
        let c = try CartellaProva()
        var z = ZipFinto()
        z.voci = [VoceFinta("1.txt", byteDiProva(100)), VoceFinta("2.txt", byteDiProva(200)), VoceFinta("3.txt", byteDiProva(300))]
        let intero = z.costruisci()
        let taglio = z.posizioniLocali[2] + 30 + 5 + 50     // a metà dei dati del terzo file
        let l = try LettoreZip(url: c.scrivi("tagliato.zip", Array(intero[0..<taglio])))
        XCTAssertThrowsError(try l.leggiIndice()) { XCTAssertEqual($0 as? ErroreZip, .troncato) }
        let recupero = l.recuperaVoci()
        XCTAssertEqual(recupero.voci.map(\.nome), ["1.txt", "2.txt"])
        XCTAssertEqual(recupero.motivoFine, "il file si interrompe a metà di un file")
        XCTAssertEqual(try l.leggi(recupero.voci[1]), byteDiProva(200))

        // tagliato dentro l'elenco centrale: anche qui «troncato»
        let l2 = try LettoreZip(url: c.scrivi("tagliato2.zip", Array(intero[0..<(intero.count - 30)])))
        XCTAssertThrowsError(try l2.leggiIndice()) { XCTAssertEqual($0 as? ErroreZip, .troncato) }
        XCTAssertEqual(l2.recuperaVoci().voci.count, 3)
    }

    func testNonEUnoZip() throws {
        let c = try CartellaProva()
        let testo = try LettoreZip(url: c.scrivi("finto.zip", Array(String(repeating: "non sono uno zip ", count: 10).utf8)))
        XCTAssertThrowsError(try testo.leggiIndice()) { XCTAssertEqual($0 as? ErroreZip, .nonEUnoZip) }
        let corto = try LettoreZip(url: c.scrivi("corto.zip", [1, 2, 3]))
        XCTAssertThrowsError(try corto.leggiIndice()) { XCTAssertEqual($0 as? ErroreZip, .nonEUnoZip) }
        let vuoto = try LettoreZip(url: c.scrivi("vuoto.zip", []))
        XCTAssertThrowsError(try vuoto.leggiIndice()) { XCTAssertEqual($0 as? ErroreZip, .nonEUnoZip) }
        XCTAssertThrowsError(try LettoreZip(url: c.url.appendingPathComponent("non-esiste.zip")))
    }

    func testCifratoEMetodoNonGestito() throws {
        let c = try CartellaProva()
        var z = ZipFinto()
        var cifrata = VoceFinta("segreto.txt", byteDiProva(50))
        cifrata.flag = 0x0001
        var bzip2 = VoceFinta("strano.bin", byteDiProva(50))
        bzip2.metodo = 12
        z.voci = [cifrata, bzip2]
        let l = try lettore(&z, c)
        let voci = try l.leggiIndice().voci
        XCTAssertTrue(voci[0].cifrata)
        XCTAssertFalse(voci[1].metodoGestito)
        XCTAssertThrowsError(try l.leggi(voci[0])) { XCTAssertEqual($0 as? ErroreZip, .cifrato) }
        XCTAssertThrowsError(try l.leggi(voci[1])) { XCTAssertEqual($0 as? ErroreZip, .metodoNonGestito(12)) }
    }

    func testCRCSbagliato() throws {
        let c = try CartellaProva()
        var z = ZipFinto()
        var v = VoceFinta("rovinato.txt", byteDiProva(80))
        v.crcSbagliato = true
        z.voci = [v]
        let l = try lettore(&z, c)
        let voce = try l.leggiIndice().voci[0]
        XCTAssertThrowsError(try l.leggi(voce)) { errore in
            guard case .datiRovinati? = errore as? ErroreZip else { return XCTFail("atteso datiRovinati, avuto \(errore)") }
        }
        // leggendo solo l'inizio il CRC non si può controllare: nessun errore
        XCTAssertEqual(try l.leggi(voce, massimo: 8), Array(byteDiProva(80)[0..<8]))
    }

    func testDatiDopoIlFile() throws {
        let c = try CartellaProva()
        var z = ZipFinto()
        var v = VoceFinta("dopo.txt", byteDiProva(4000))
        v.metodo = 8
        v.descrittore = true
        z.voci = [v, VoceFinta("altro.txt", [9])]
        let l = try lettore(&z, c)
        let voci = try l.leggiIndice().voci
        XCTAssertEqual(voci[0].dimensione, 4000)
        XCTAssertEqual(try l.leggi(voci[0]), byteDiProva(4000))
        // senza elenco centrale le dimensioni non si conoscono: il recupero si ferma e lo dice
        let recupero = l.recuperaVoci()
        XCTAssertEqual(recupero.voci.count, 0)
        XCTAssertTrue(recupero.motivoFine.contains("dopo i dati"))
    }
}
