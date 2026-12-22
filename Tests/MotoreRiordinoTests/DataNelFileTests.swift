// DataNelFileTests.swift
// Prove della data scritta dentro il file (spec § 8.1): EXIF di JPEG, HEIC, PNG, WebP e TIFF, data di ripresa dei video.
// I file di prova sono costruiti byte per byte (FileConData.swift), così non dipendono da nessun archivio.

import XCTest
@testable import MotoreRiordino

final class DataNelFileTests: XCTestCase {
    private let roma = TimeZone(identifier: "Europe/Rome")!

    private func trova(_ f: [UInt8]) -> DataNelFile.Trovata? { DataNelFile.trova(SorgenteByte(f), fuso: roma) }

    // MARK: - foto

    func testOgniFormatoDiFoto() throws {
        let luglio = FileConData.tiff("2019:07:14 23:50:00")
        let formati: [(String, [UInt8])] = [
            ("JPEG", FileConData.jpeg(luglio)),
            ("JPEG big endian", FileConData.jpeg(FileConData.tiff("2019:07:14 23:50:00", intel: false))),
            ("HEIC", FileConData.heic(luglio)),
            ("HEIC con l'EXIF lontano", FileConData.heic(luglio, immagine: 600_000)),
            ("HEIC con iloc 0", FileConData.heic(luglio, versioneIloc: 0)),
            ("PNG", FileConData.png(luglio)),
            ("WebP", FileConData.webp(luglio)),
            ("TIFF", luglio),
        ]
        for (nome, f) in formati {
            let t = try XCTUnwrap(trova(f), nome)
            XCTAssertEqual(t.giorno.testo, "2019-07-14", "\(nome): l'EXIF non ha fuso, il giorno è quello scritto")
            XCTAssertNil(t.istante, nome)
            XCTAssertTrue(t.sicura, nome)
        }
    }

    func testDataDellaModificaNonESicura() throws {
        let t = try XCTUnwrap(trova(FileConData.jpeg(FileConData.tiff("2022:03:01 10:00:00", soloModifica: true))))
        XCTAssertEqual(t.giorno.testo, "2022-03-01")
        XCTAssertFalse(t.sicura, "«DateTime» può essere quella di una modifica")
        let digitale = try XCTUnwrap(trova(FileConData.jpeg(FileConData.tiff("2022:03:01 10:00:00", tag: 0x9004))))
        XCTAssertTrue(digitale.sicura)
    }

    func testDateZeroOImpossibiliNonValgono() {
        for testo in ["0000:00:00 00:00:00", "2019:02:30 10:00:00", "    :  :     :  :  ", "1970:01:01 00:00:00",
                      "1980:01:01 00:00:00", "1904:01:01 00:00:00"] {
            XCTAssertNil(trova(FileConData.jpeg(FileConData.tiff(testo))), testo)
        }
    }

    func testFileSenzaDataOTagliati() {
        let jfifSolo: [UInt8] = [0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10, 0x4A, 0x46, 0x49, 0x46, 0x00, 0x01, 0x01,
                                 0x00, 0x00, 0x01, 0x00, 0x01, 0x00, 0x00, 0xFF, 0xD9]
        XCTAssertNil(trova(jfifSolo))
        XCTAssertNil(trova(Array("GIF89a".utf8) + byteDiProva(100)))
        XCTAssertNil(trova([]))
        // nessun file tagliato a metà fa cadere il programma: o la data c'è già, o non si trova
        let luglio = FileConData.tiff("2019:07:14 10:00:00")
        let interi: [[UInt8]] = [
            FileConData.jpeg(luglio), FileConData.heic(luglio, immagine: 20), FileConData.png(luglio), FileConData.webp(luglio), luglio,
            FileConData.movUnix(1_563_099_300, dataScritta: "2019-07-14T12:15:00+0200", dati: 20),
        ]
        for f in interi {
            for n in 0..<f.count {
                if let t = trova(Array(f[0..<n])) { XCTAssertEqual(t.giorno.testo, "2019-07-14") }
                // un byte rovinato: qualunque risposta, ma una risposta
                var rotto = f
                rotto[n] ^= 0xFF
                _ = trova(rotto)
            }
        }
    }

    // MARK: - video

    func testVideoDallaCreazionePortataNelFusoDelPiano() throws {
        for inFondo in [true, false] {
            // 2019-07-14 10:15 UTC sono le 12:15 a Roma: stesso giorno
            let giorno = try XCTUnwrap(trova(FileConData.movUnix(1_563_099_300, moovInFondo: inFondo)))
            XCTAssertEqual(giorno.giorno.testo, "2019-07-14")
            XCTAssertEqual(giorno.istante, 1_563_099_300)
            XCTAssertFalse(giorno.sicura, "può essere la data di un'esportazione")
            // 2019-07-14 23:30 UTC è già il 15 a Roma (01:30)
            XCTAssertEqual(trova(FileConData.movUnix(1_563_147_000, moovInFondo: inFondo))?.giorno.testo, "2019-07-15")
        }
    }

    /// La data scritta dall'iPhone vince: resta quella della ripresa anche quando il video è stato esportato dopo.
    func testVideoDellIPhone() throws {
        let t = try XCTUnwrap(trova(FileConData.movUnix(1_700_000_000, dataScritta: "2019-07-14T23:50:00+0200")))
        XCTAssertEqual(t.giorno.testo, "2019-07-14")
        XCTAssertNil(t.istante)
        XCTAssertTrue(t.sicura)
    }

    func testOrologiMaiRegolati() {
        XCTAssertNil(trova(FileConData.mov(creazione1904: 0)), "zero")
        XCTAssertNil(trova(FileConData.movUnix(0)), "1970")
        XCTAssertNil(trova(FileConData.movUnix(315_532_800)), "1980")
        // certi apparecchi scrivono i secondi dal 1970 invece che dal 1904
        XCTAssertEqual(trova(FileConData.mov(creazione1904: 1_563_099_300))?.giorno.testo, "2019-07-14")
    }

    /// Un video compresso in uno zip si legge solo in avanti: il box «moov» si trova anche a pezzi di qualunque misura.
    func testCercatoreMoov() throws {
        for (inFondo, dati) in [(true, 1000), (false, 1000), (true, 0)] {
            let f = FileConData.movUnix(1_563_099_300, dataScritta: "2019-07-14T12:15:00+0200", dati: dati, moovInFondo: inFondo)
            for pezzo in [1, 7, 64, 100_000] {
                var c = CercatoreMoov()
                for i in stride(from: 0, to: f.count, by: pezzo) {
                    if !c.aggiungi(Array(f[i..<min(i + pezzo, f.count)])) { break }
                }
                let t = try XCTUnwrap(DataNelFile.dataVideo(moov: SorgenteByte(c.moov), fuso: roma))
                XCTAssertEqual(t.giorno.testo, "2019-07-14")
                XCTAssertTrue(t.sicura)
            }
        }
        var senza = CercatoreMoov()
        _ = senza.aggiungi(FileConData.unisci(FileConData.box("ftyp", [1, 2, 3, 4]), FileConData.box("mdat", byteDiProva(50))))
        XCTAssertTrue(senza.moov.isEmpty)
    }

    // MARK: - nel piano

    private func opzioni() -> OpzioniPiano {
        var o = OpzioniPiano()
        o.fusoOrario = roma
        return o
    }

    private func destini(_ p: Piano) -> [String: String] {
        Dictionary(uniqueKeysWithValues: p.file.map { (Percorsi.nome($0.da), $0.a ?? $0.destino.rawValue) })
    }

    /// Le stesse foto senza JSON, sciolte e in uno zip (senza compressione e compresse): stesse date.
    func testDateDentroIlFileNelPianoDiGoogle() throws {
        let cartella = "Takeout/Google Foto/Foto del 2019/"
        let luglio = FileConData.tiff("2019:07:14 10:00:00")
        let senzaMoov = FileConData.unisci(FileConData.box("ftyp", FileConData.testo("isom"), FileConData.zeri(4)), byteDiProva(90))
        let file: [(String, [UInt8])] = [
            ("IMG_1.HEIC", FileConData.heic(luglio, immagine: 300_000)),
            // un JPEG chiamato .HEIC: conta il contenuto
            ("IMG_2.HEIC", FileConData.jpeg(luglio)),
            ("IMG_3.PNG", FileConData.png(luglio)),
            // il video ha «moov» in fondo, dopo più byte di quelli che si leggono all'inizio
            ("IMG_4.MOV", FileConData.movUnix(1_563_099_300, dati: 400_000)),
            // esportato nel 2023: la data di creazione non va d'accordo con la cartella, vale la cartella
            ("IMG_5.MOV", FileConData.movUnix(1_700_000_000, dati: 100)),
            // esportato nel 2023, ma con la data dell'iPhone
            ("IMG_6.MOV", FileConData.movUnix(1_700_000_000, dataScritta: "2019-08-01T10:00:00+0200", dati: 100)),
            // il video accanto a una foto che ha la data dentro prende la sua
            ("IMG_7.HEIC", FileConData.heic(luglio, immagine: 40)),
            ("IMG_7.MP4", senzaMoov),
            ("IMG_8.JPG", byteDiProva(210)),
            // un file di dati, perché la cartella si riconosca dal contenuto
            ("IMG_9.JPG", byteDiProva(220)),
            ("IMG_9.JPG.json", Array(#"{"title":"IMG_9.JPG","photoTakenTime":{"timestamp":"1563099300"}}"#.utf8)),
        ]
        let attesi = [
            "IMG_1.HEIC": "Foto/2019/2019-07/IMG_1.HEIC", "IMG_2.HEIC": "Foto/2019/2019-07/IMG_2.HEIC",
            "IMG_3.PNG": "Foto/2019/2019-07/IMG_3.PNG", "IMG_4.MOV": "Foto/2019/2019-07/IMG_4.MOV",
            "IMG_5.MOV": "Foto/2019/Senza mese/IMG_5.MOV", "IMG_6.MOV": "Foto/2019/2019-08/IMG_6.MOV",
            "IMG_7.HEIC": "Foto/2019/2019-07/IMG_7.HEIC", "IMG_7.MP4": "Foto/2019/2019-07/IMG_7.MP4",
            "IMG_8.JPG": "Foto/2019/Senza mese/IMG_8.JPG", "IMG_9.JPG": "Foto/2019/2019-07/IMG_9.JPG",
            "IMG_9.JPG.json": "Foto/.metadati/2019/2019-07/IMG_9.JPG.json",
        ]
        let sciolte = try CartellaProva()
        for (nome, byte) in file { try sciolte.scrivi(cartella + nome, byte) }
        XCTAssertEqual(destini(try Pianificatore.pianifica(cartella: sciolte.url, opzioni: opzioni())), attesi)
        for metodo in [UInt16(0), 8] {
            var zip = ZipFinto()
            zip.voci = file.map { nome, byte in
                var v = VoceFinta(cartella + nome, byte)
                v.metodo = metodo
                return v
            }
            let c = try CartellaProva()
            try c.scrivi("takeout-20261201T101500Z-001.zip", zip.costruisci())
            let p = try Pianificatore.pianifica(cartella: c.url, opzioni: opzioni())
            XCTAssertEqual(destini(p), attesi, "zip con metodo \(metodo)")
            let heic = try XCTUnwrap(p.file.first { $0.da.hasSuffix("IMG_1.HEIC") })
            XCTAssertEqual(heic.data, DataFoto(giorno: "2019-07-14", fonte: .dentroIlFile, istante: nil, da: nil))
            XCTAssertEqual(p.file.first { $0.da.hasSuffix("IMG_7.MP4") }?.data?.fonte, .stessoNome)
            withExtendedLifetime(c) {}
        }
        // la stima dei conti non legge le foto: stessi byte da scrivere, meno date
        var stima = opzioni()
        stima.soloStima = true
        let s = try Pianificatore.pianifica(cartella: sciolte.url, opzioni: stima)
        XCTAssertEqual(s.conti.daScrivere, try Pianificatore.pianifica(cartella: sciolte.url, opzioni: opzioni()).conti.daScrivere)
        XCTAssertEqual(s.file.first { $0.da.hasSuffix("IMG_1.HEIC") }?.data?.fonte, .cartellaAnno)
        withExtendedLifetime(sciolte) {}
    }

    /// Fra due copie identiche si tiene quella di cui si sa il giorno, non quella di cui si sa solo l'anno.
    func testFraDueCopieVinceChiHaIlGiorno() throws {
        let c = try CartellaProva()
        let foto = byteDiProva(300)
        try c.scrivi("Takeout/Google Foto/Foto del 2019/IMG_1.JPG", foto)
        try c.scrivi("Takeout/Google Foto/Gita/IMG_1.JPG", foto)
        try c.scrivi("Takeout/Google Foto/Gita/IMG_1.JPG.json",
                     Array(#"{"title":"IMG_1.JPG","photoTakenTime":{"timestamp":"1563099300"}}"#.utf8))
        let p = try Pianificatore.pianifica(cartella: c.url, opzioni: opzioni())
        XCTAssertEqual(p.file.first { $0.da.contains("/Gita/IMG_1.JPG") }?.a, "Foto/2019/2019-07/IMG_1.JPG")
        XCTAssertEqual(p.file.first { $0.da.contains("/Foto del 2019/") }?.destino, .doppione)
        XCTAssertTrue(p.conti.tornano)
        withExtendedLifetime(c) {}
    }

    /// iCloud: senza riga nel CSV e senza cartelle per data vale la data dentro il file, prima di quella nel nome.
    func testDateDentroIlFileNelPianoDiICloud() throws {
        let c = try CartellaProva()
        try c.scrivi("Esportate/IMG_1.HEIC", FileConData.heic(FileConData.tiff("2019:07:14 10:00:00")))
        try c.scrivi("Esportate/IMG_1.MOV", FileConData.movUnix(1_563_099_300))
        try c.scrivi("Esportate/IMG_1.AAE", Array("<plist><key>adjustmentFormatIdentifier</key></plist>".utf8))
        try c.scrivi("Esportate/20200101_foto.jpg", FileConData.jpeg(FileConData.tiff("2018:12:25 09:00:00")))
        let p = try Pianificatore.pianifica(cartella: c.url, opzioni: opzioni())
        XCTAssertEqual(destini(p), [
            "IMG_1.HEIC": "Foto/2019/2019-07/IMG_1.HEIC", "IMG_1.MOV": "Foto/2019/2019-07/IMG_1.MOV",
            "IMG_1.AAE": "Foto/.metadati/2019/2019-07/IMG_1.AAE", "20200101_foto.jpg": "Foto/2018/2018-12/20200101_foto.jpg",
        ])
        withExtendedLifetime(c) {}
    }
}
