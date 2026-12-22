// JsonAbbinamentoTests.swift
// Prove dell'abbinamento foto ↔ file di dati (JSON) di Google Foto nei casi difficili: parti del Takeout estratte in
// «Takeout» e «Takeout 2», Live Photo e copie numerate, nomi lunghi con una copia «(1)», versioni modificate numerate,
// JSON senza l'estensione della foto, JSON che non si leggono, data di scatto a 0.

import XCTest
@testable import MotoreRiordino

final class JsonAbbinamentoTests: XCTestCase {
    typealias M = AbbinatoreGoogle.Media
    typealias J = AbbinatoreGoogle.DatiJSON

    /// Un file di dati di Google Foto con il titolo e l'istante di scatto (secondi dal 1970, UTC).
    private func datiFoto(_ titolo: String, _ istante: Int64) -> [UInt8] {
        Array("""
        {"title": "\(titolo)", "imageViews": "1", "photoTakenTime": {"timestamp": "\(istante)", "formatted": "prova"}}
        """.utf8)
    }

    /// Fuso fisso, così le date non dipendono dal computer.
    private func opzioniUTC() -> OpzioniPiano {
        var o = OpzioniPiano()
        o.fusoOrario = TimeZone(secondsFromGMT: 0)!
        return o
    }

    /// La voce del piano del file che finisce con questo nome.
    private func voce(_ p: Piano, _ fine: String, file: StaticString = #filePath, line: UInt = #line) throws -> VocePiano {
        let trovate = p.file.filter { $0.da.hasSuffix("/" + fine) }
        XCTAssertEqual(trovate.count, 1, "«\(fine)» trovato \(trovate.count) volte", file: file, line: line)
        return try XCTUnwrap(trovate.first, file: file, line: line)
    }

    // MARK: - B1: parti in cartelle diverse

    /// Il Mac estrae gli zip di un Takeout in «Takeout», «Takeout 2»…: una foto e il suo JSON possono stare in parti
    /// diverse, e così il RAW e il JPEG dello stesso scatto.
    func testFotoEJSONInPartiDiverse() throws {
        let c = try CartellaProva()
        let dentro = "Google Foto/Photos from 2022/"
        try c.scrivi("Takeout/" + dentro + "IMG_0001.JPG", byteDiProva(300, seme: 1))
        try c.scrivi("Takeout 2/" + dentro + "IMG_0001.JPG.supplemental-metadata.json", datiFoto("IMG_0001.JPG", 1_646_820_000))
        try c.scrivi("Takeout/" + dentro + "DSC_0200.JPG", byteDiProva(310, seme: 2))
        try c.scrivi("Takeout 2/" + dentro + "DSC_0200.JPG.supplemental-metadata.json", datiFoto("DSC_0200.JPG", 1_646_820_000))
        try c.scrivi("Takeout 2/" + dentro + "DSC_0200.NEF", byteDiProva(320, seme: 3))

        let a = try Analizzatore.analizza(cartella: c.url)
        XCTAssertEqual(a.riconoscimento.tipo, .googleTakeout)
        let f = try XCTUnwrap(a.google?.foto)
        XCTAssertEqual(f.abbinamento.conDatiPropri, 2)
        XCTAssertEqual(f.abbinamento.senzaDati, 1, "solo il RAW, che non ha un JSON suo")
        XCTAssertEqual(f.abbinamento.datiSenzaFoto, 0)

        let p = try Pianificatore.pianifica(cartella: c.url, opzioni: opzioniUTC())
        let foto = try voce(p, "IMG_0001.JPG")
        XCTAssertEqual(foto.a, "Foto/2022/2022-03/IMG_0001.JPG")
        XCTAssertEqual(foto.data?.fonte, .json)
        // ripiego «stesso nome»: il RAW nella seconda parte prende la data del JPEG nella prima
        let raw = try voce(p, "DSC_0200.NEF")
        XCTAssertEqual(raw.a, "Foto/2022/2022-03/DSC_0200.NEF")
        XCTAssertEqual(raw.data?.fonte, .stessoNome)
        withExtendedLifetime(c) {}
    }

    // MARK: - B2: Live Photo e copie numerate

    /// In ordine alfabetico «(» viene prima di «.»: il JSON con «(1)» non deve finire al video senza numero.
    func testLivePhotoConCopiaNumerata() {
        let media: [M] = [
            M(cartella: "F", nome: "IMG_4488.HEIC"),            // 0
            M(cartella: "F", nome: "IMG_4488(1).HEIC"),         // 1
            M(cartella: "F", nome: "IMG_4488.MP4"),             // 2 video della foto 0
            M(cartella: "F", nome: "IMG_4488(1).MP4"),          // 3 video della foto 1
            M(cartella: "F", nome: "IMG_4488-edited.HEIC"),     // 4 modifica della foto 0
            M(cartella: "F", nome: "IMG_4488-edited(1).HEIC"),  // 5 modifica della foto 1
        ]
        let json: [J] = [
            J(cartella: "F", nome: "IMG_4488.HEIC.supplemental-metadata(1).json", titolo: "IMG_4488.HEIC"),
            J(cartella: "F", nome: "IMG_4488.HEIC.supplemental-metadata.json", titolo: "IMG_4488.HEIC"),
        ]
        let r = AbbinatoreGoogle.abbina(media: media, json: json)
        XCTAssertEqual(r.esiti, [
            .proprio(json: 1, regola: .esatto), .proprio(json: 0, regola: .numeroSpostato),
            .dallaCompagna(json: 1), .dallaCompagna(json: 0),
            .dallOriginale(json: 1), .dallOriginale(json: 0),
        ])
    }

    /// La stessa cosa fino al piano: ogni video della Live Photo prende la data della sua foto.
    func testLivePhotoPrendeLaDataGiusta() throws {
        let c = try CartellaProva()
        let a = "Takeout/Google Foto/Photos from 2021/"
        try c.scrivi(a + "IMG_4488.HEIC", byteDiProva(300, seme: 11))
        try c.scrivi(a + "IMG_4488.MP4", byteDiProva(310, seme: 12))
        try c.scrivi(a + "IMG_4488(1).HEIC", byteDiProva(320, seme: 13))
        try c.scrivi(a + "IMG_4488(1).MP4", byteDiProva(330, seme: 14))
        try c.scrivi(a + "IMG_4488.HEIC.supplemental-metadata.json", datiFoto("IMG_4488.HEIC", 1_615_888_800))     // 16 marzo
        try c.scrivi(a + "IMG_4488.HEIC.supplemental-metadata(1).json", datiFoto("IMG_4488.HEIC", 1_623_751_200))  // 15 giugno

        let p = try Pianificatore.pianifica(cartella: c.url, opzioni: opzioniUTC())
        XCTAssertEqual(try voce(p, "IMG_4488.HEIC").a, "Foto/2021/2021-03/IMG_4488.HEIC")
        XCTAssertEqual(try voce(p, "IMG_4488(1).HEIC").a, "Foto/2021/2021-06/IMG_4488(1).HEIC")
        let video = try voce(p, "IMG_4488.MP4")
        XCTAssertEqual(video.a, "Foto/2021/2021-03/IMG_4488.MP4")
        XCTAssertEqual(video.data?.fonte, .jsonCompagna)
        let copia = try voce(p, "IMG_4488(1).MP4")
        XCTAssertEqual(copia.a, "Foto/2021/2021-06/IMG_4488(1).MP4")
        XCTAssertEqual(copia.data?.fonte, .jsonCompagna)
        withExtendedLifetime(c) {}
    }

    // MARK: - B3: ordine dei passi e nomi tagliati

    /// Nome lungo con una copia «(1)» che viene prima nell'elenco: ognuna prende il suo JSON tagliato, le date non
    /// si scambiano.
    func testNomeLungoConCopiaNonScambiaLeDate() {
        let x = "Vacanze al mare con tutta la famiglia e gli amici di sempre"
        let tagliato = String(x.prefix(46))
        let r = AbbinatoreGoogle.abbina(
            media: [M(cartella: "F", nome: x + "(1).jpg"), M(cartella: "F", nome: x + ".jpg")],
            json: [J(cartella: "F", nome: tagliato + ".json", titolo: x + ".jpg"),
                   J(cartella: "F", nome: tagliato + "(1).json", titolo: x + ".jpg")])
        XCTAssertEqual(r.esiti, [.proprio(json: 1, regola: .numeroSpostato), .proprio(json: 0, regola: .troncato)])
    }

    /// Un nome tagliato può essere quello di un'altra foto: il «title» del JSON decide.
    func testNomeTagliatoDiUnAltraFoto() {
        let inizio = "Gita in montagna con la neve fresca del mattino presto"
        let r = AbbinatoreGoogle.abbina(
            media: [M(cartella: "F", nome: inizio + "_alba.jpg"), M(cartella: "F", nome: inizio + "_tramonto.jpg")],
            json: [J(cartella: "F", nome: String(inizio.prefix(46)) + ".json", titolo: inizio + "_tramonto.jpg")])
        XCTAssertEqual(r.esiti, [.nessuno, .proprio(json: 0, regola: .troncato)])
    }

    /// La foto senza numero non prende il JSON con «(1)» di una copia che manca, anche se il «title» è il suo nome.
    func testJSONNumeratoNonVaAllaFotoSenzaNumero() {
        let r = AbbinatoreGoogle.abbina(
            media: [M(cartella: "F", nome: "IMG_0007.JPG")],
            json: [J(cartella: "F", nome: "IMG_0007.JPG.supplemental-metadata(1).json", titolo: "IMG_0007.JPG")])
        XCTAssertEqual(r.esiti, [.nessuno])
        XCTAssertEqual(r.datiSenzaFoto, 1)
    }

    // MARK: - B4: versione modificata di una copia numerata

    func testVersioneModificataNumerata() {
        XCTAssertEqual(AbbinatoreGoogle.nomeOriginale("IMG-edited(1).jpg"), "IMG(1).jpg")
        XCTAssertEqual(AbbinatoreGoogle.nomeOriginale("IMG_0004-modificato.JPG"), "IMG_0004.JPG")
        let r = AbbinatoreGoogle.abbina(
            media: [M(cartella: "F", nome: "IMG.jpg"), M(cartella: "F", nome: "IMG(1).jpg"),
                    M(cartella: "F", nome: "IMG-edited.jpg"), M(cartella: "F", nome: "IMG-edited(1).jpg")],
            json: [J(cartella: "F", nome: "IMG.jpg.json", titolo: "IMG.jpg"),
                   J(cartella: "F", nome: "IMG.jpg(1).json", titolo: "IMG.jpg")])
        XCTAssertEqual(r.esiti, [.proprio(json: 0, regola: .esatto), .proprio(json: 1, regola: .numeroSpostato),
                                 .dallOriginale(json: 0), .dallOriginale(json: 1)])
    }

    // MARK: - B5: JSON senza l'estensione della foto

    func testJSONSenzaEstensione() {
        let r = AbbinatoreGoogle.abbina(
            media: [M(cartella: "F", nome: "IMG_2000.jpg"),
                    M(cartella: "F", nome: "IMG_2001.jpg"), M(cartella: "F", nome: "IMG_2001.png")],
            json: [J(cartella: "F", nome: "IMG_2000.json", titolo: "IMG_2000.jpg"),
                   J(cartella: "F", nome: "IMG_2001.json", titolo: "IMG_2001.png")])
        // «IMG_2001.json» dice nel «title» che è della PNG: la JPEG con lo stesso nome resta senza
        XCTAssertEqual(r.esiti, [.proprio(json: 0, regola: .senzaEstensione), .nessuno,
                                 .proprio(json: 1, regola: .senzaEstensione)])
        XCTAssertEqual(r.perRegola, ["senza-estensione": 2])
    }

    // MARK: - B6: JSON che non si leggono

    func testJSONConByteNonUTF8OBOM() throws {
        // «è» scritta in Latin-1 dentro il titolo: non è UTF-8 valido, ma la data si legge lo stesso
        var byte = Array(#"{"title": "Foto "#.utf8)
        byte.append(0xE8)
        byte += Array(#" al mare.jpg", "imageViews": "1", "photoTakenTime": {"timestamp": "1600000000"}}"#.utf8)
        let info = try XCTUnwrap(InfoJSON.leggi(byte, nomeFile: "Foto al mare.jpg.json"))
        XCTAssertTrue(info.sidecar)
        XCTAssertNotNil(info.titolo)
        XCTAssertEqual(info.annoScatto, 2020)
        XCTAssertEqual(info.istanteScatto, 1_600_000_000)
        // BOM all'inizio del file
        let conBOM: [UInt8] = [0xEF, 0xBB, 0xBF] + datiFoto("IMG_1.JPG", 1_600_000_000)
        XCTAssertEqual(InfoJSON.leggi(conBOM, nomeFile: "IMG_1.JPG.json")?.istanteScatto, 1_600_000_000)
        // un JSON rotto resta rotto
        XCTAssertNil(InfoJSON.leggi(Array(#"{"title": "IMG_1.JPG", "photoTakenTime": {"#.utf8), nomeFile: "IMG_1.JPG.json"))
    }

    /// Il JSON della foto c'è ma è rotto: l'analisi lo dice, e il piano dice il motivo vero («non si legge»).
    func testJSONIlleggibile() throws {
        let c = try CartellaProva()
        let a = "Takeout/Google Foto/Photos from 2022/"
        try c.scrivi(a + "IMG_0300.JPG", byteDiProva(300, seme: 4))
        try c.scrivi(a + "IMG_0300.JPG.supplemental-metadata.json", Array(#"{"title": "IMG_0300.JPG", "photoTakenTime": {"#.utf8))
        try c.scrivi(a + "IMG_0301.JPG", byteDiProva(310, seme: 5))
        try c.scrivi(a + "IMG_0301.JPG.supplemental-metadata.json", datiFoto("IMG_0301.JPG", 1_646_820_000))

        let analisi = try Analizzatore.analizza(cartella: c.url)
        let f = try XCTUnwrap(analisi.google?.foto)
        XCTAssertEqual(f.abbinamento.conDatiPropri, 2, "il JSON rotto resta il file di dati della sua foto")
        let problema = try XCTUnwrap(analisi.problemi.first(where: { $0.codice == "dati-illeggibili" }))
        XCTAssertEqual(problema.gravita, .avviso)
        XCTAssertEqual(problema.quanti, 1)
        XCTAssertEqual(problema.esempi.count, 1)
        XCTAssertTrue(problema.esempi.first?.hasSuffix("/IMG_0300.JPG.supplemental-metadata.json") == true, "\(problema.esempi)")

        let p = try Pianificatore.pianifica(cartella: c.url, opzioni: opzioniUTC())
        let v = try voce(p, "IMG_0300.JPG")
        XCTAssertEqual(v.a, "Foto/2022/\(NomiRisultato.senzaMese)/IMG_0300.JPG", "resta l'anno della cartella")
        XCTAssertTrue(v.motivo.contains("non si legge"), v.motivo)
        XCTAssertFalse(v.motivo.contains("niente file di dati"), v.motivo)
        XCTAssertEqual(try voce(p, "IMG_0301.JPG").a, "Foto/2022/2022-03/IMG_0301.JPG")
        withExtendedLifetime(c) {}
    }

    // MARK: - B7: data di scatto a 0

    func testDataAZeroNonEIl1970() throws {
        let info = try XCTUnwrap(InfoJSON.leggi(datiFoto("IMG_0400.JPG", 0), nomeFile: "IMG_0400.JPG.supplemental-metadata.json"))
        XCTAssertTrue(info.sidecar, "è comunque il file di dati di una foto")
        XCTAssertNil(info.annoScatto)
        XCTAssertNil(info.istanteScatto)

        let c = try CartellaProva()
        let a = "Takeout/Google Foto/Photos from 2021/"
        try c.scrivi(a + "IMG_0400.JPG", byteDiProva(300, seme: 6))
        try c.scrivi(a + "IMG_0400.JPG.supplemental-metadata.json", datiFoto("IMG_0400.JPG", 0))
        try c.scrivi(a + "IMG_0401.JPG", byteDiProva(310, seme: 7))
        try c.scrivi(a + "IMG_0401.JPG.supplemental-metadata.json", datiFoto("IMG_0401.JPG", 1_623_751_200))
        let analisi = try Analizzatore.analizza(cartella: c.url)
        let f = try XCTUnwrap(analisi.google?.foto)
        XCTAssertEqual(f.annoDa, 2021, "niente 1970")
        XCTAssertEqual(f.annoA, 2021)

        let p = try Pianificatore.pianifica(cartella: c.url, opzioni: opzioniUTC())
        let v = try voce(p, "IMG_0400.JPG")
        XCTAssertEqual(v.a, "Foto/2021/\(NomiRisultato.senzaMese)/IMG_0400.JPG", "resta l'anno della cartella")
        XCTAssertTrue(v.motivo.contains("non ha la data di scatto"), v.motivo)
        XCTAssertEqual(try voce(p, "IMG_0401.JPG").a, "Foto/2021/2021-06/IMG_0401.JPG")
        withExtendedLifetime(c) {}
    }
}
