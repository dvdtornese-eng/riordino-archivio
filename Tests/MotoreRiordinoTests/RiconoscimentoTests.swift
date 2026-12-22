// RiconoscimentoTests.swift
// Prove del riconoscimento fuori dai casi classici: una cartella di foto qualsiasi, le foto scaricate da iCloud.com, un
// backup di Google senza la cartella «Takeout» (scelta «Google Foto», un solo album, «Takeout» con un altro nome, solo la
// posta), gli zip dell'utente dentro Drive, le parti scaricate a metà senza «.zip», la libreria di Foto accanto ad altro,
// il tipo scelto dall'utente. Di ognuno si prova il piano, non solo il nome del tipo. Nomi e contenuti sono inventati.

import XCTest
@testable import MotoreRiordino

final class RiconoscimentoTests: XCTestCase {

    // MARK: - aiuti

    /// Opzioni fisse (fuso di Roma, cartelle anno/mese), così le prove non dipendono dal computer.
    private func opzioni(_ tipo: TipoBackup? = nil) -> OpzioniPiano {
        var o = OpzioniPiano()
        o.fusoOrario = TimeZone(identifier: "Europe/Rome")!
        o.schemaFoto = .annoMese
        o.analisi.tipoForzato = tipo
        return o
    }

    private func piano(_ cartella: URL, tipo: TipoBackup? = nil) throws -> Piano {
        let p = try Pianificatore.pianifica(cartella: cartella, opzioni: opzioni(tipo))
        XCTAssertTrue(p.conti.tornano, p.spiegazione)
        return p
    }

    /// Ogni voce del piano: origine → destinazione (o «doppione»).
    private func destini(_ p: Piano) -> [String: String] {
        var r: [String: String] = [:]
        for v in p.file { r[Percorsi.nfc(v.da)] = v.a.map(Percorsi.nfc) ?? "doppione" }
        return r
    }

    private func viste(_ p: Piano) -> [String] { p.viste.map { Percorsi.nfc($0.a) }.sorted() }

    private func codici(_ problemi: [Problema]) -> [String: Problema.Gravita] {
        Dictionary(problemi.map { ($0.codice, $0.gravita) }, uniquingKeysWith: { a, _ in a })
    }

    /// Una foto con la data di scatto dentro (nel 2019, il 14 luglio se non si dice altro).
    private func foto(_ data: String = "2019:07:14 10:00:00") -> [UInt8] { FileConData.jpeg(FileConData.tiff(data)) }

    /// Il file di dati di Google di una foto scattata il 14 luglio 2019.
    private func json(_ titolo: String) -> [UInt8] {
        Array(#"{"title":"\#(titolo)","photoTakenTime":{"timestamp":"1563099300"}}"#.utf8)
    }

    private let posta: [UInt8] = Array(("From 1234@xxx Sat May 04 10:00:00 +0000 2019\n"
        + "X-GM-THRID: 1234\nX-Gmail-Labels: Posta in arrivo\nFrom: a@example.invalid\nSubject: prova\n\nciao\n").utf8)

    private func zip(_ voci: [(String, [UInt8])]) -> [UInt8] {
        var z = ZipFinto()
        z.voci = voci.map { VoceFinta($0.0, $0.1) }
        return z.costruisci()
    }

    // MARK: - una cartella di foto qualsiasi

    func testCartellaDiFotoQualsiasi() throws {
        let c = try CartellaProva()
        try c.scrivi("IMG_1.jpg", foto())
        try c.scrivi("Vacanze/Sardegna 2019/DCIM/100APPLE/IMG_2.jpg", byteDiProva(50))
        try c.scrivi("Vacanze/Sardegna 2019/DCIM/100APPLE/IMG_3.jpg", foto("2019:08:02 10:00:00"))
        try c.scrivi("2020-02-29 Compleanno/DSC_1.jpg", byteDiProva(60))
        try c.scrivi("Roma, 14 luglio 2019/foto.png", byteDiProva(70))
        try c.scrivi("Backup 2024/vecchia.jpg", byteDiProva(80))
        try c.scrivi("elenco.csv", Array("nome,luogo\nuno,mare\n".utf8))
        try c.scrivi("note.txt", Array("appunti".utf8))
        let p = try piano(c.url)
        XCTAssertEqual(p.riconoscimento.tipo, .iCloudFoto)
        XCTAssertEqual(p.riconoscimento.formaICloud, .cartellaFoto)
        XCTAssertEqual(Pianificatore.codiceDiUscita(p), 0)
        XCTAssertEqual(destini(p), [
            "IMG_1.jpg": "Foto/2019/2019-07/IMG_1.jpg",
            "Vacanze/Sardegna 2019/DCIM/100APPLE/IMG_2.jpg": "Foto/2019/Senza mese/IMG_2.jpg",
            "Vacanze/Sardegna 2019/DCIM/100APPLE/IMG_3.jpg": "Foto/2019/2019-08/IMG_3.jpg",
            "2020-02-29 Compleanno/DSC_1.jpg": "Foto/2020/2020-02/DSC_1.jpg",
            "Roma, 14 luglio 2019/foto.png": "Foto/2019/2019-07/foto.png",
            "Backup 2024/vecchia.jpg": "Foto/Senza data/vecchia.jpg",
            "elenco.csv": "Da controllare/elenco.csv",
            "note.txt": "Da controllare/note.txt",
        ])
        XCTAssertEqual(viste(p), [
            "Foto/Album/2020-02-29 Compleanno/DSC_1.jpg",
            "Foto/Album/Roma, 14 luglio 2019/foto.png",
            "Foto/Album/Vacanze – Sardegna 2019/IMG_2.jpg",
            "Foto/Album/Vacanze – Sardegna 2019/IMG_3.jpg",
        ])
        let sardegna = try XCTUnwrap(p.file.first { $0.da.hasSuffix("IMG_2.jpg") })
        XCTAssertEqual(sardegna.data, DataFoto(giorno: "2019", fonte: .cartellaAnno, istante: nil, da: nil))
        XCTAssertTrue(sardegna.motivo.contains("solo l'anno, il 2019"), sardegna.motivo)
        XCTAssertEqual(p.file.first { $0.da.hasSuffix("DSC_1.jpg") }?.data?.fonte, .cartellaGiorno)
        let problemi = codici(p.problemi)
        XCTAssertEqual(problemi["foto-solo-anno"], .info)
        XCTAssertEqual(problemi["foto-senza-data"], .info)
        XCTAssertEqual(problemi["da-controllare"], .avviso)
        XCTAssertNil(problemi["csv-non-letto"], "un CSV dell'utente non è un elenco di Apple")
        XCTAssertTrue(Scheda.testo(try Analizzatore.analizza(cartella: c.url)).contains("Tipo: cartella di foto e video."))
        withExtendedLifetime(c) {}
    }

    /// La cartella dell'anno contro la data di una copia, e lo stesso scatto quando di un file si sa solo l'anno.
    func testAnnoDellaCartellaEStessoScatto() throws {
        let c = try CartellaProva()
        try c.scrivi("Foto del 2015/video.mov", FileConData.movUnix(1_563_099_300))      // creato nel 2019: una copia
        try c.scrivi("Foto del 2015/foto.jpg", foto())                                   // scattata nel 2019: vale lo scatto
        try c.scrivi("Foto del 2015/IMG_5.jpg", foto("2015:05:01 10:00:00"))
        try c.scrivi("Foto del 2015/IMG_5.mov", byteDiProva(90))
        let p = try piano(c.url)
        XCTAssertEqual(destini(p), [
            "Foto del 2015/video.mov": "Foto/2015/Senza mese/video.mov",
            "Foto del 2015/foto.jpg": "Foto/2019/2019-07/foto.jpg",
            "Foto del 2015/IMG_5.jpg": "Foto/2015/2015-05/IMG_5.jpg",
            "Foto del 2015/IMG_5.mov": "Foto/2015/2015-05/IMG_5.mov",
        ])
        XCTAssertEqual(p.file.first { $0.da.hasSuffix("IMG_5.mov") }?.data?.fonte, .stessoScatto)
        XCTAssertTrue(p.viste.isEmpty, "«Foto del 2015» dice solo una data: non è un album")
        withExtendedLifetime(c) {}
    }

    func testNomiDelleCartelleDellUtente() {
        XCTAssertEqual(CartelleUtente.album(["Vacanze", "Sardegna 2019", "DCIM", "101_PANA"], zip: nil), "Vacanze – Sardegna 2019")
        XCTAssertEqual(CartelleUtente.album(["Mare"], zip: "Mare"), "Mare")
        XCTAssertEqual(CartelleUtente.album(["Mare"], zip: "iCloud Photos (1)"), "Mare")
        XCTAssertEqual(CartelleUtente.album(["100 giorni"], zip: nil), "100 giorni")
        XCTAssertEqual(CartelleUtente.album(["2019MARE"], zip: nil), "2019MARE")
        for niente in ["DCIM", "100APPLE", "202307_a", "2019", "2019-07", "07 - Luglio", "Foto del 2019", "Foto esportate",
                       "Backup 2024", "Takeout 2", "Google Foto", ".nascosta", "drive-download-20240105T101112Z-001",
                       "Vacanze-20240105T101112Z-001"] {
            XCTAssertNil(CartelleUtente.album([niente], zip: nil), niente)
        }
        XCTAssertEqual(CartelleUtente.anno("Sardegna 2019"), 2019)
        XCTAssertEqual(CartelleUtente.anno("2019 Mare"), 2019)
        XCTAssertNil(CartelleUtente.anno("2018-2019"))
        XCTAssertNil(CartelleUtente.anno("Canon 2000D"))
        XCTAssertNil(CartelleUtente.anno("Dal 2019 a casa"))
        XCTAssertEqual(CartelleUtente.giorno("2019.07.14"), Giorno(anno: 2019, mese: 7, giorno: 14))
        XCTAssertEqual(CartelleUtente.giorno("Roma, 14 luglio 2019"), Giorno(anno: 2019, mese: 7, giorno: 14))
        XCTAssertNil(CartelleUtente.giorno("Sardegna 2019"))
        // la cartella più vicina al file vince; la data dello scaricamento e l'anno di una copia non valgono
        XCTAssertEqual(CartelleUtente.data(["2018", "2019-07-14 Mare"], zip: nil)?.giorno, "2019-07-14")
        XCTAssertEqual(CartelleUtente.data(["2018", "Mare"], zip: nil)?.giorno, "2018")
        XCTAssertNil(CartelleUtente.data(["Backup 2024"], zip: "Vacanze-20240105T101112Z-001"))
        XCTAssertEqual(CartelleUtente.data([], zip: "Foto 2019")?.giorno, "2019")
        XCTAssertNil(CartelleUtente.data([], zip: "foto_20240105"), "il giorno nel nome di uno zip è quello della copia")
    }

    /// Le foto sono almeno la metà dei file: è una cartella di foto. Altrimenti il tipo lo dice l'utente.
    func testQuandoEUnaCartellaDiFoto() {
        var i = Indizi()
        i.elementi = 10
        i.media = 5
        XCTAssertEqual(Riconoscitore.decidi(i).formaICloud, .cartellaFoto)
        i.media = 4
        XCTAssertEqual(Riconoscitore.decidi(i).tipo, .sconosciuto)
        XCTAssertNil(Riconoscitore.decidi(i).formaICloud)
        let scelto = Riconoscitore.decidi(i, forzato: .iCloudFoto)
        XCTAssertEqual(scelto.tipo, .iCloudFoto)
        XCTAssertEqual(scelto.formaICloud, .cartellaFoto)
        XCTAssertEqual(Riconoscitore.decidi(i, forzato: .googleTakeout).tipo, .googleTakeout)
        XCTAssertEqual(Riconoscitore.decidi(Indizi(), forzato: .googleTakeout).tipo, .vuoto)
        i.mediaICloudWeb = 1
        XCTAssertEqual(Riconoscitore.decidi(i).formaICloud, .iCloudWeb)
    }

    // MARK: - iCloud.com

    func testZipDiICloudWeb() throws {
        let c = try CartellaProva()
        try c.scrivi("iCloud Photos.zip", zip([("iCloud Photos/IMG_1.HEIC", FileConData.heic(FileConData.tiff("2021:03:04 10:00:00"))),
                                               ("iCloud Photos/IMG_1.MOV", byteDiProva(40))]))
        try c.scrivi("iCloud Photos (1).zip", zip([("IMG_2.JPG", foto())]))
        let p = try piano(c.url)
        XCTAssertEqual(p.riconoscimento.formaICloud, .iCloudWeb)
        XCTAssertTrue(p.riconoscimento.segnali.contains { $0.codice == "icloud-com" && $0.natura == .struttura })
        XCTAssertEqual(destini(p), [
            "iCloud Photos.zip!iCloud Photos/IMG_1.HEIC": "Foto/2021/2021-03/IMG_1.HEIC",
            "iCloud Photos.zip!iCloud Photos/IMG_1.MOV": "Foto/2021/2021-03/IMG_1.MOV",
            "iCloud Photos (1).zip!IMG_2.JPG": "Foto/2019/2019-07/IMG_2.JPG",
        ])
        XCTAssertTrue(p.viste.isEmpty, "il nome che dà iCloud.com non è un album")
        // la stessa cartella già estratta, scelta direttamente
        try c.scrivi("estratta/iCloud Photos/IMG_2.JPG", foto())
        let estratta = try piano(c.url.appendingPathComponent("estratta/iCloud Photos"))
        XCTAssertEqual(estratta.riconoscimento.formaICloud, .iCloudWeb)
        XCTAssertEqual(destini(estratta), ["IMG_2.JPG": "Foto/2019/2019-07/IMG_2.JPG"])
        withExtendedLifetime(c) {}
    }

    private func opzioniSulPosto(_ backup: URL) -> OpzioniSulPosto {
        var p = opzioni()
        p.destinazione = backup.appendingPathComponent("Riordinato")
        var o = OpzioniSulPosto(piano: p)
        o.consenso = Registro.parolaConsenso
        o.margine = 0
        o.tentaCloni = false
        return o
    }

    /// Sul posto «iCloud Photos.zip» è una parte del backup: svuotato e verificato si toglie, e annullando i file tornano.
    func testSulPostoConZipDiICloudWeb() throws {
        let c = try CartellaProva()
        try c.scrivi("backup/iCloud Photos.zip", zip([("iCloud Photos/IMG_1.JPG", foto()),
                                                      ("iCloud Photos/IMG_2.JPG", byteDiProva(400))]))
        let b = c.url.appendingPathComponent("backup")
        let prima = Set(try SulPostoTests.contenuti(b).values)
        let r = try SulPosto.riordina(cartella: b, opzioni: opzioniSulPosto(b))
        XCTAssertEqual(r.stato, .completo, r.spiegazione)
        XCTAssertEqual(r.zip.map(\.nome), ["iCloud Photos.zip"])
        XCTAssertEqual(r.zip.first?.esito, .tolto, r.zip.first?.motivo ?? "")
        XCTAssertEqual(try SulPostoTests.elenco(b), ["Riordinato"])
        var o = OpzioniAnnullamento()
        o.esegui = true
        o.margine = 0
        let u = try Annullatore.annulla(destinazione: b.appendingPathComponent("Riordinato"), opzioni: o)
        XCTAssertEqual(u.stato, .completo, u.spiegazione)
        XCTAssertEqual(Set(try SulPostoTests.contenuti(b).values), prima)
        XCTAssertEqual(try Analizzatore.analizza(cartella: b).riconoscimento.formaICloud, .iCloudWeb)
        withExtendedLifetime(c) {}
    }

    // MARK: - Google senza «Takeout»

    /// Gli stessi file con «Takeout», senza, con un altro nome al suo posto e in uno zip: stesso posto per ogni file.
    func testGoogleFotoSenzaTakeout() throws {
        let file: [(String, [UInt8])] = [
            ("Foto del 2019/IMG_1.jpg", byteDiProva(100)), ("Foto del 2019/IMG_1.jpg.json", json("IMG_1.jpg")),
            ("Foto del 2019/IMG_3.jpg", byteDiProva(130)),
            ("Gita/IMG_2.jpg", byteDiProva(120)), ("Gita/IMG_2.jpg.json", json("IMG_2.jpg")),
        ]
        let attesi = [
            "Foto del 2019/IMG_1.jpg": "Foto/2019/2019-07/IMG_1.jpg",
            "Foto del 2019/IMG_1.jpg.json": "Foto/.metadati/2019/2019-07/IMG_1.jpg.json",
            "Foto del 2019/IMG_3.jpg": "Foto/2019/Senza mese/IMG_3.jpg",
            "Gita/IMG_2.jpg": "Foto/2019/2019-07/IMG_2.jpg",
            "Gita/IMG_2.jpg.json": "Foto/.metadati/2019/2019-07/IMG_2.jpg.json",
        ]
        /// Il piano di una cartella: origine (solo la cartella e il nome) → destinazione.
        func controlla(_ cartella: URL, _ quale: String) throws {
            let p = try piano(cartella)
            XCTAssertEqual(p.riconoscimento.tipo, .googleTakeout, quale)
            var trovati: [String: String] = [:]
            for (da, a) in destini(p) {
                let c = da.split(whereSeparator: { $0 == "/" || $0 == "!" }).map(String.init)
                trovati[c.suffix(2).joined(separator: "/")] = a
            }
            XCTAssertEqual(trovati, attesi, quale)
            XCTAssertEqual(viste(p), ["Foto/Album/Gita/IMG_2.jpg"], quale)
        }
        for davanti in ["Takeout/Google Foto/", "Google Foto/", "Copia di Google/Google Foto/", "Le mie foto/"] {
            let c = try CartellaProva()
            for (nome, byte) in file { try c.scrivi(davanti + nome, byte) }
            try controlla(c.url, davanti)
            // scelta direttamente la cartella delle foto
            try controlla(c.url.appendingPathComponent(davanti), "dentro " + davanti)
            withExtendedLifetime(c) {}
        }
        for davanti in ["Google Foto/", ""] {
            let c = try CartellaProva()
            try c.scrivi("da Google.zip", zip(file.map { (davanti + $0.0, $0.1) }))
            try controlla(c.url, "zip «\(davanti)»")
            withExtendedLifetime(c) {}
        }
        let c = try CartellaProva()
        for (nome, byte) in file { try c.scrivi("Google Foto/" + nome, byte) }
        let a = try Analizzatore.analizza(cartella: c.url)
        XCTAssertTrue(a.riconoscimento.segnali.contains { $0.codice == "senza-takeout" && $0.quanti == 5 })
        XCTAssertEqual(a.google?.senzaTakeout, true)
        XCTAssertEqual(a.google?.fileFuoriTakeout, 0)
        XCTAssertEqual(a.google?.foto?.cartella, "Google Foto")
        XCTAssertEqual(a.google?.foto?.cartelleAnno, 1)
        XCTAssertEqual(a.google?.foto?.album, 1)
        withExtendedLifetime(c) {}
    }

    /// Scelta una sola cartella di Google Foto: quella di un anno resta un anno, quella di un album è un album.
    func testUnaSolaCartellaDiGoogleFoto() throws {
        let c = try CartellaProva()
        for cartella in ["Foto del 2019", "Gita"] {
            try c.scrivi(cartella + "/IMG_1.jpg", byteDiProva(100))
            try c.scrivi(cartella + "/IMG_1.jpg.json", json("IMG_1.jpg"))
            try c.scrivi(cartella + "/IMG_3.jpg", byteDiProva(130))
        }
        let anno = try piano(c.url.appendingPathComponent("Foto del 2019"))
        XCTAssertEqual(anno.riconoscimento.tipo, .googleTakeout)
        XCTAssertEqual(destini(anno)["IMG_1.jpg"], "Foto/2019/2019-07/IMG_1.jpg")
        XCTAssertEqual(destini(anno)["IMG_3.jpg"], "Foto/2019/Senza mese/IMG_3.jpg")
        XCTAssertTrue(anno.viste.isEmpty)
        let album = try piano(c.url.appendingPathComponent("Gita"))
        XCTAssertEqual(destini(album)["IMG_1.jpg"], "Foto/2019/2019-07/IMG_1.jpg")
        XCTAssertEqual(destini(album)["IMG_3.jpg"], "Foto/Senza data/IMG_3.jpg")
        XCTAssertEqual(viste(album), ["Foto/Album/Gita/IMG_1.jpg", "Foto/Album/Gita/IMG_3.jpg"])
        withExtendedLifetime(c) {}
    }

    func testTakeoutConUnAltroNome() throws {
        let c = try CartellaProva()
        try c.scrivi("Il mio Google/Google Foto/Foto del 2019/IMG_1.jpg", byteDiProva(100))
        try c.scrivi("Il mio Google/Google Foto/Foto del 2019/IMG_1.jpg.json", json("IMG_1.jpg"))
        try c.scrivi("Il mio Google/Posta/Tutti i messaggi.mbox", posta)
        try c.scrivi("Il mio Google/Drive/Lavoro/Documento.pdf", Array("documento".utf8))
        try c.scrivi("Il mio Google/Calendario/eventi.ics", Array("BEGIN:VCALENDAR\nEND:VCALENDAR\n".utf8))
        try c.scrivi("Il mio Google/archive_browser.html", Array("<html></html>".utf8))
        try c.scrivi("appunti.txt", Array("appunti".utf8))
        let p = try piano(c.url)
        XCTAssertEqual(p.riconoscimento.tipo, .googleTakeout)
        XCTAssertEqual(destini(p), [
            "Il mio Google/Google Foto/Foto del 2019/IMG_1.jpg": "Foto/2019/2019-07/IMG_1.jpg",
            "Il mio Google/Google Foto/Foto del 2019/IMG_1.jpg.json": "Foto/.metadati/2019/2019-07/IMG_1.jpg.json",
            "Il mio Google/Posta/Tutti i messaggi.mbox": "Posta/Tutti i messaggi.mbox",
            "Il mio Google/Drive/Lavoro/Documento.pdf": "Drive/Lavoro/Documento.pdf",
            "Il mio Google/Calendario/eventi.ics": "Altro/Calendario/eventi.ics",
            "Il mio Google/archive_browser.html": "Altro/archive_browser.html",
            "appunti.txt": "Da controllare/appunti.txt",
        ])
        let appunti = try XCTUnwrap(p.file.first { $0.da == "appunti.txt" })
        XCTAssertFalse(appunti.motivo.contains("Takeout"), appunti.motivo)
        let a = try Analizzatore.analizza(cartella: c.url)
        XCTAssertEqual(a.google?.posta?.messaggi, 1)
        XCTAssertEqual(a.google?.altriServizi.map(\.contenuto), ["calendario"])
        withExtendedLifetime(c) {}
    }

    /// Le cartelle delle foto accanto a quella della posta, senza «Google Foto» sopra.
    func testAlbumAccantoAllaPosta() throws {
        let c = try CartellaProva()
        try c.scrivi("Foto del 2019/IMG_1.jpg", byteDiProva(100))
        try c.scrivi("Foto del 2019/IMG_1.jpg.json", json("IMG_1.jpg"))
        try c.scrivi("Posta/Tutti i messaggi.mbox", posta)
        try c.scrivi("Posta/Impostazioni.txt", Array("firma".utf8))
        try c.scrivi("Drive/Documento.pdf", Array("documento".utf8))
        XCTAssertEqual(destini(try piano(c.url)), [
            "Foto del 2019/IMG_1.jpg": "Foto/2019/2019-07/IMG_1.jpg",
            "Foto del 2019/IMG_1.jpg.json": "Foto/.metadati/2019/2019-07/IMG_1.jpg.json",
            "Posta/Tutti i messaggi.mbox": "Posta/Tutti i messaggi.mbox",
            "Posta/Impostazioni.txt": "Posta/Impostazioni.txt",
            "Drive/Documento.pdf": "Drive/Documento.pdf",
        ])
        withExtendedLifetime(c) {}
    }

    func testSoloLaPosta() throws {
        let c = try CartellaProva()
        try c.scrivi("Tutti i messaggi.mbox", posta)
        try c.scrivi("foto.jpg", foto())
        try c.scrivi("altro.txt", Array("altro".utf8))
        let p = try piano(c.url)
        XCTAssertEqual(p.riconoscimento.tipo, .googleTakeout)
        XCTAssertEqual(destini(p), [
            "Tutti i messaggi.mbox": "Posta/Tutti i messaggi.mbox", "foto.jpg": "Foto/2019/2019-07/foto.jpg",
            "altro.txt": "Da controllare/altro.txt",
        ])
        withExtendedLifetime(c) {}
    }

    /// Accanto agli elenchi di Apple i file di dati di Google non bastano a dire «Google».
    func testAccantoAdAppleNonSiIndovina() throws {
        let c = try CartellaProva()
        try c.scrivi("2021/06/04/IMG_1.JPG", byteDiProva(30))
        try c.scrivi("Google Foto/Gita/IMG_2.jpg", byteDiProva(120))
        try c.scrivi("Google Foto/Gita/IMG_2.jpg.json", json("IMG_2.jpg"))
        XCTAssertEqual(try Analizzatore.analizza(cartella: c.url).riconoscimento.formaICloud, .icloudpd)
        withExtendedLifetime(c) {}
    }

    // MARK: - zip dell'utente e parti scaricate a metà

    func testZipDentroDriveRestaIntero() throws {
        let c = try CartellaProva()
        let dentro = zip([("dentro.txt", Array("dentro".utf8))])
        try c.scrivi("Takeout/Drive/Progetti/sorgenti.zip", dentro)
        try c.scrivi("Takeout/Google Foto/Foto del 2019/IMG_1.jpg", byteDiProva(100))
        try c.scrivi("Takeout/Google Foto/Foto del 2019/IMG_1.jpg.json", json("IMG_1.jpg"))
        let p = try piano(c.url)
        XCTAssertEqual(destini(p)["Takeout/Drive/Progetti/sorgenti.zip"], "Drive/Progetti/sorgenti.zip")
        XCTAssertEqual(p.file.count, 3)
        XCTAssertTrue(try Inventario.crea(cartella: c.url).archivi.isEmpty)
        withExtendedLifetime(c) {}
    }

    func testPartiSenzaEstensione() throws {
        let c = try CartellaProva()
        try c.scrivi("takeout-20261201T101500Z-001.zip",
                     zip([("Takeout/Google Foto/Foto del 2019/IMG_1.jpg", byteDiProva(100)),
                          ("Takeout/Google Foto/Foto del 2019/IMG_1.jpg.json", json("IMG_1.jpg"))]))
        let seconda = zip([("Takeout/Google Foto/Foto del 2019/IMG_2.jpg", byteDiProva(120)),
                           ("Takeout/Google Foto/Foto del 2019/IMG_2.jpg.json", json("IMG_2.jpg"))])
        try c.scrivi("takeout-20261201T101500Z-002.zip.crdownload", Array(seconda.dropLast(40)))
        // il nome di una parte, ma non è uno zip: un file come gli altri
        try c.scrivi("takeout-20261201T101500Z-003", Array("non sono uno zip".utf8))
        let a = try Analizzatore.analizza(cartella: c.url)
        XCTAssertEqual(a.archivi.map(\.stato), [.integro, .troncato])
        XCTAssertEqual(a.parti.first?.trovate, [1, 2])
        XCTAssertEqual(a.parti.first?.mancanti, [])
        XCTAssertEqual(codici(a.problemi)["zip-troncato"], .grave)
        let p = try piano(c.url)
        XCTAssertEqual(destini(p)["takeout-20261201T101500Z-002.zip.crdownload!Takeout/Google Foto/Foto del 2019/IMG_2.jpg"],
                       "Foto/2019/2019-07/IMG_2.jpg")
        XCTAssertEqual(destini(p)["takeout-20261201T101500Z-003"], "Da controllare/takeout-20261201T101500Z-003")
        withExtendedLifetime(c) {}
    }

    /// Sul posto uno zip senza «.zip» si svuota ma non si toglie mai, e il rapporto dice perché.
    func testSulPostoZipSenzaEstensioneResta() throws {
        let c = try CartellaProva()
        for (n, parte) in ["-001.zip", "-002"].enumerated() {
            let nome = "IMG_\(n + 1).jpg"
            let contenuto = zip([("Takeout/Google Foto/Foto del 2019/\(nome)", byteDiProva(100 + n)),
                                 ("Takeout/Google Foto/Foto del 2019/\(nome).json", json(nome))])
            try c.scrivi("backup/takeout-20261201T101500Z" + parte, contenuto)
        }
        let b = c.url.appendingPathComponent("backup")
        let r = try SulPosto.riordina(cartella: b, opzioni: opzioniSulPosto(b))
        XCTAssertEqual(r.stato, .completo, r.spiegazione)
        XCTAssertEqual(r.zip.first { $0.nome.hasSuffix("-001.zip") }?.esito, .tolto)
        let resta = try XCTUnwrap(r.zip.first { $0.nome.hasSuffix("-002") })
        XCTAssertEqual(resta.esito, .resta)
        XCTAssertEqual(resta.file, 2)
        XCTAssertTrue(resta.motivo?.contains("«.zip»") == true, resta.motivo ?? "")
        XCTAssertEqual(try SulPostoTests.elenco(b), ["Riordinato", "takeout-20261201T101500Z-002"])
        XCTAssertTrue(SulPostoTests.esiste(b.appendingPathComponent("Riordinato/Foto/2019/2019-07/IMG_2.jpg")))
        withExtendedLifetime(c) {}
    }

    // MARK: - la libreria di Foto accanto ad altro

    func testLibreriaAccantoAdAltro() throws {
        let c = try CartellaProva()
        try c.scrivi("Foto.photoslibrary/database/Photos.sqlite", Array("finta".utf8))
        try c.scrivi("Estate/IMG_1.jpg", foto())
        let p = try piano(c.url)
        XCTAssertEqual(p.riconoscimento.formaICloud, .cartellaFoto)
        XCTAssertEqual(destini(p), ["Estate/IMG_1.jpg": "Foto/2019/2019-07/IMG_1.jpg"])
        XCTAssertEqual(codici(p.problemi)["libreria-foto-accanto"], .avviso)
        // accanto a Takeout il backup non è «misto»
        try c.scrivi("Takeout/Google Foto/Gita/IMG_2.jpg", byteDiProva(120))
        try c.scrivi("Takeout/Google Foto/Gita/IMG_2.jpg.json", json("IMG_2.jpg"))
        let a = try Analizzatore.analizza(cartella: c.url)
        XCTAssertEqual(a.riconoscimento.tipo, .googleTakeout)
        XCTAssertEqual(codici(a.problemi)["libreria-foto-accanto"], .avviso)
        withExtendedLifetime(c) {}
    }

    // MARK: - il tipo scelto dall'utente

    func testTipoSceltoDallUtente() throws {
        let c = try CartellaProva()
        try c.scrivi("Foto del 2019/IMG_1.jpg", byteDiProva(100))
        for n in 1...3 { try c.scrivi("Documenti/\(n).txt", Array("documento \(n)".utf8)) }
        XCTAssertEqual(try Analizzatore.analizza(cartella: c.url).riconoscimento.tipo, .sconosciuto)
        let icloud = try piano(c.url, tipo: .iCloudFoto)
        XCTAssertTrue(icloud.pronto, icloud.spiegazione)
        XCTAssertEqual(icloud.opzioni.tipo, .iCloudFoto)
        XCTAssertEqual(destini(icloud)["Foto del 2019/IMG_1.jpg"], "Foto/2019/Senza mese/IMG_1.jpg")
        let google = try piano(c.url, tipo: .googleTakeout)
        XCTAssertEqual(google.riconoscimento.tipo, .googleTakeout)
        XCTAssertEqual(destini(google)["Foto del 2019/IMG_1.jpg"], "Foto/2019/Senza mese/IMG_1.jpg")
        XCTAssertEqual(destini(google)["Documenti/1.txt"], "Da controllare/Documenti/1.txt")
        withExtendedLifetime(c) {}

        // «Takeout» trattato come una cartella qualsiasi, perché l'ha detto l'utente
        let t = try CartellaProva()
        try t.scrivi("Takeout/Google Foto/Gita/IMG_2.jpg", byteDiProva(120))
        try t.scrivi("Takeout/Google Foto/Gita/IMG_2.jpg.json", json("IMG_2.jpg"))
        let p = try piano(t.url, tipo: .iCloudFoto)
        XCTAssertEqual(p.riconoscimento.tipo, .iCloudFoto)
        XCTAssertEqual(destini(p)["Takeout/Google Foto/Gita/IMG_2.jpg"], "Foto/Senza data/IMG_2.jpg")
        XCTAssertEqual(viste(p), ["Foto/Album/Gita/IMG_2.jpg"])
        withExtendedLifetime(t) {}
    }

    /// Il tipo scelto si registra con le altre opzioni e torna alla ripresa; i registri scritti senza si leggono ancora.
    func testTipoRegistratoERipreso() throws {
        let registrate = OpzioniRegistrate(schemaFoto: .anno, fusoOrario: "Asia/Tokyo", nomiCompatibili: true,
                                           regoleContesto: [], tipo: .googleTakeout)
        let lette = try JSONDecoder().decode(OpzioniRegistrate.self, from: JSONEncoder().encode(registrate))
        var o = OpzioniPiano()
        o.usa(lette)
        XCTAssertEqual(o.schemaFoto, .anno)
        XCTAssertEqual(o.fusoOrario.identifier, "Asia/Tokyo")
        XCTAssertEqual(o.nomiCompatibili, true)
        XCTAssertTrue(o.regoleContesto.isEmpty)
        XCTAssertEqual(o.analisi.tipoForzato, .googleTakeout)
        let vecchio = #"{"schemaFoto":"anno-mese","fusoOrario":"Europe/Rome","nomiCompatibili":false,"regoleContesto":[]}"#
        XCTAssertNil(try JSONDecoder().decode(OpzioniRegistrate.self, from: Data(vecchio.utf8)).tipo)
    }
}
