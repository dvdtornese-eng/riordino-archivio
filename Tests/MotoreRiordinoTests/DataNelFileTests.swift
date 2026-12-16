// DataNelFileTests.swift
// Prove della data scritta dentro il file (spec § 8.1): l'EXIF di una JPEG e il box «mvhd» di un MOV. I file di prova
// sono costruiti qui, byte per byte, così non dipendono da nessun archivio.

import XCTest
@testable import MotoreRiordino

final class DataNelFileTests: XCTestCase {

    private func le16(_ v: Int) -> [UInt8] { [UInt8(v & 0xFF), UInt8((v >> 8) & 0xFF)] }
    private func le32(_ v: Int) -> [UInt8] { (0..<4).map { UInt8((v >> (8 * $0)) & 0xFF) } }
    private func be16(_ v: Int) -> [UInt8] { [UInt8((v >> 8) & 0xFF), UInt8(v & 0xFF)] }
    private func be32(_ v: Int) -> [UInt8] { (0..<4).reversed().map { UInt8((v >> (8 * $0)) & 0xFF) } }

    /// Un TIFF «II» (little endian): IFD0 → puntatore all'EXIF → DateTimeOriginal = `testo` (19 caratteri, più NUL).
    private func tiffII(_ testo: String) -> [UInt8] {
        var t: [UInt8] = [0x49, 0x49, 0x2A, 0x00]
        t += le32(8)                                   // IFD0 a 8
        t += le16(1)                                   // IFD0: una voce
        t += le16(0x8769); t += le16(4); t += le32(1); t += le32(26)   // puntatore all'EXIF a 26
        t += le32(0)                                   // fine IFD0
        t += le16(1)                                   // ExifIFD a 26: una voce
        t += le16(0x9003); t += le16(2); t += le32(20); t += le32(44)  // DateTimeOriginal, 20 byte a 44
        t += le32(0)
        t += Array(testo.utf8) + [0]
        return t
    }

    /// Lo stesso TIFF in big endian («MM»).
    private func tiffMM(_ testo: String) -> [UInt8] {
        var t: [UInt8] = [0x4D, 0x4D, 0x00, 0x2A]
        t += be32(8)
        t += be16(1)
        t += be16(0x8769); t += be16(4); t += be32(1); t += be32(26)
        t += be32(0)
        t += be16(1)
        t += be16(0x9003); t += be16(2); t += be32(20); t += be32(44)
        t += be32(0)
        t += Array(testo.utf8) + [0]
        return t
    }

    /// Una JPEG: SOI, un segmento JFIF, poi APP1 con l'EXIF, poi EOI.
    private func jpeg(_ tiff: [UInt8]) -> [UInt8] {
        let app1: [UInt8] = [0x45, 0x78, 0x69, 0x66, 0, 0] + tiff
        var f: [UInt8] = [0xFF, 0xD8]
        f += [0xFF, 0xE0, 0x00, 0x10, 0x4A, 0x46, 0x49, 0x46, 0x00, 0x01, 0x01, 0x00, 0x00, 0x01, 0x00, 0x01, 0x00, 0x00]
        f += [0xFF, 0xE1]
        f += be16(app1.count + 2)
        f += app1
        f += [0xFF, 0xD9]
        return f
    }

    /// Un box MP4/MOV: dimensione (4 byte), tipo (4 caratteri), contenuto.
    private func box(_ tipo: String, _ contenuto: [UInt8]) -> [UInt8] {
        be32(8 + contenuto.count) + Array(tipo.utf8) + contenuto
    }

    /// Un file con «ftyp» e «moov» → «mvhd» (versione 0) con il tempo di creazione dato (secondi dal 1904).
    private func movConCreazione(_ creazione1904: Int) -> [UInt8] {
        let versioneEFlag: [UInt8] = [0, 0, 0, 0]
        let mvhd = box("mvhd", versioneEFlag + be32(creazione1904) + be32(creazione1904))
        return box("ftyp", Array("qt  ".utf8) + be32(0)) + box("moov", mvhd)
    }

    /// Lo stesso, con il tempo di creazione in secondi Unix (1970).
    private func movUnix(_ secondiUnix: Int) -> [UInt8] {
        movConCreazione(secondiUnix + 2_082_844_800)
    }

    func testEXIFDataOriginale() {
        let f = jpeg(tiffII("2019:07:14 10:15:00"))
        XCTAssertEqual(DataNelFile.exifGiorno(f)?.testo, "2019-07-14")
    }

    func testEXIFBigEndian() {
        XCTAssertEqual(DataNelFile.exifGiorno(jpeg(tiffMM("2020:02:29 08:00:00")))?.testo, "2020-02-29")
    }

    func testEXIFDataZeroOImpossibileNonVale() {
        XCTAssertNil(DataNelFile.exifGiorno(jpeg(tiffII("0000:00:00 00:00:00"))))
        XCTAssertNil(DataNelFile.exifGiorno(jpeg(tiffII("2019:02:30 10:00:00"))), "il 30 febbraio non esiste")
    }

    func testJPEGSenzaEXIFOFileNonJPEG() {
        let jfifSolo: [UInt8] = [0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10, 0x4A, 0x46, 0x49, 0x46, 0x00, 0x01, 0x01,
                                 0x00, 0x00, 0x01, 0x00, 0x01, 0x00, 0x00, 0xFF, 0xD9]
        XCTAssertNil(DataNelFile.exifGiorno(jfifSolo))
        XCTAssertNil(DataNelFile.exifGiorno([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A]), "un PNG non è una JPEG")
    }

    func testDataFotoDallEXIFIlGiornoScrittoSenzaFuso() throws {
        let rome = try XCTUnwrap(TimeZone(identifier: "Europe/Rome"))
        let d = try XCTUnwrap(DataNelFile.dataFoto(jpeg(tiffII("2019:07:14 23:50:00")), estensione: "jpg", fuso: rome))
        XCTAssertEqual(d.giorno, "2019-07-14", "l'EXIF non ha fuso: il giorno è quello scritto")
        XCTAssertEqual(d.fonte, .dentroIlFile)
        XCTAssertNil(d.istante)
    }

    func testVideoDalBoxMvhdPortatoNelFusoDelPiano() throws {
        let rome = try XCTUnwrap(TimeZone(identifier: "Europe/Rome"))
        // 2019-07-14 10:15:00 UTC è le 12:15 a Roma: stesso giorno
        let giorno = try XCTUnwrap(DataNelFile.dataFoto(movUnix(1_563_099_300), estensione: "mov", fuso: rome))
        XCTAssertEqual(giorno.giorno, "2019-07-14")
        XCTAssertEqual(giorno.fonte, .dentroIlFile)
        XCTAssertEqual(giorno.istante, 1_563_099_300)
        // 2019-07-14 23:30 UTC è già il 15 a Roma (01:30)
        let notte = try XCTUnwrap(DataNelFile.dataFoto(movUnix(1_563_147_000), estensione: "mp4", fuso: rome))
        XCTAssertEqual(notte.giorno, "2019-07-15")
    }

    func testMvhdSenzaDataOEstensioneNonLetta() throws {
        let rome = try XCTUnwrap(TimeZone(identifier: "Europe/Rome"))
        XCTAssertNil(DataNelFile.dataFoto(movConCreazione(0), estensione: "mov", fuso: rome), "creazione a zero: niente data")
        XCTAssertNil(DataNelFile.dataFoto(movUnix(1_563_099_300), estensione: "png", fuso: rome), "il PNG non si legge")
    }
}
