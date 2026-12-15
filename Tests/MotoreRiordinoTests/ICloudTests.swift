// ICloudTests.swift
// Prove del passo 8 (spec § 18 punto 8, procedura A): le copie di iCloud Foto passano dalle stesse fasi di Google
// Takeout (piano → copia nuova o sul posto → verifica → annullamento), senza una strada a parte. Archivio finto di
// prove/crea-archivio-finto.py: «icloud» (3 zip di privacy.apple.com), «icloud-estratto» (le stesse 3 parti già
// estratte), «icloudpd» (cartelle AAAA/MM/GG). Si prova: le date di «Photo Details.csv» (anche le varianti lette con
// prudenza, e quelle che si scartano), il destino di ogni file, i conti, gli album come viste, lo stesso scatto
// insieme (Live Photo, versione modificata, .AAE), i nascosti, gli eliminati e i file «non più su iCloud» separati,
// zip ed estratto con lo stesso risultato, la copia verificata e annullata, il riordino sul posto (senza consenso:
// nulla; con il consenso: gli zip tolti) e il suo annullamento, il backup intatto.

import XCTest
@testable import MotoreRiordino

final class ICloudTests: XCTestCase {

    // MARK: - aiuti

    private func cartella(_ sotto: String) throws -> URL {
        try ArchivioFinto.condiviso.cartella().appendingPathComponent(sotto)
    }

    /// Opzioni fisse (fuso di Roma, cartelle anno/mese), così le prove non dipendono dal computer.
    private func opzioni(_ fuso: String = "Europe/Rome") -> OpzioniPiano {
        var o = OpzioniPiano()
        o.fusoOrario = TimeZone(identifier: fuso)!
        o.schemaFoto = .annoMese
        return o
    }

    private func piano(_ sotto: String, fuso: String = "Europe/Rome") throws -> Piano {
        try Pianificatore.pianifica(cartella: cartella(sotto), opzioni: opzioni(fuso))
    }

    /// Il «da» di una voce con la parte scritta allo stesso modo per gli zip e per le cartelle estratte:
    /// «iCloud Photos Part 1 of 3.zip!Photos/x.JPG» e «iCloud Photos Part 1 of 3/Photos/x.JPG» danno lo stesso testo.
    private static func origine(_ da: String) -> String {
        Percorsi.nfc(da.replacingOccurrences(of: ".zip!", with: "/"))
    }

    /// Ogni voce del piano: origine → destinazione (o «doppione»).
    private static func destini(_ p: Piano) -> [String: String] {
        var r: [String: String] = [:]
        for v in p.file { r[origine(v.da)] = v.a.map(Percorsi.nfc) ?? "doppione" }
        return r
    }

    private func voce(_ p: Piano, _ fine: String, file: StaticString = #filePath, line: UInt = #line) throws -> VocePiano {
        let trovate = p.file.filter { Self.origine($0.da).hasSuffix(Percorsi.nfc(fine)) }
        XCTAssertEqual(trovate.count, 1, "«\(fine)» trovato \(trovate.count) volte", file: file, line: line)
        return try XCTUnwrap(trovate.first, file: file, line: line)
    }

    private func codici(_ p: Piano) -> [String: Problema.Gravita] {
        Dictionary(p.problemi.map { ($0.codice, $0.gravita) }, uniquingKeysWith: { a, _ in a })
    }

    private func opzioniCopia(_ dest: URL) -> OpzioniEsecuzione {
        var p = opzioni()
        p.destinazione = dest
        var o = OpzioniEsecuzione(piano: p)
        o.margine = 0
        o.tentaCloni = false   // le viste restano nell'indice anche sul Mac: i conti non dipendono dal disco
        return o
    }

    private func opzioniSulPosto(_ backup: URL, consenso: String? = Registro.parolaConsenso) -> OpzioniSulPosto {
        var p = opzioni()
        p.destinazione = backup.appendingPathComponent("Riordinato")
        var o = OpzioniSulPosto(piano: p)
        o.consenso = consenso
        o.margine = 0
        o.tentaCloni = false
        return o
    }

    private func annulla(_ dest: URL, esegui: Bool) throws -> RapportoAnnullamento {
        var o = OpzioniAnnullamento()
        o.esegui = esegui
        o.margine = 0
        return try Annullatore.annulla(destinazione: dest, opzioni: o)
    }

    /// Una copia privata di una parte dell'archivio finto: il riordino sul posto cambia il backup.
    private func copiaPrivata(_ sotto: String) throws -> (CartellaProva, URL) {
        let c = try CartellaProva()
        let b = c.url.appendingPathComponent("backup")
        try FileManager.default.copyItem(at: try cartella(sotto), to: b)
        return (c, b)
    }

    static let zipICloud = ["iCloud Photos Part 1 of 3.zip", "iCloud Photos Part 2 of 3.zip", "iCloud Photos Part 3 of 3.zip"]

    // MARK: - le date di Apple

    func testDateDiPhotoDetails() throws {
        func data(_ s: String, file: StaticString = #filePath, line: UInt = #line) throws -> DataApple {
            try XCTUnwrap(DataApple.leggi(s), "«\(s)» non letta", file: file, line: line)
        }
        let giugno = try XCTUnwrap(Giorno(anno: 2022, mese: 6, giorno: 4))
        // la forma vista negli export (in UTC) e le varianti vicine: stesso istante
        for s in ["Saturday June 4,2022 12:11 PM GMT", "June 4, 2022 12:11 PM UTC", "Sat Jun 4,2022 12:11:00 PM GMT",
                  "Saturday June 4,2022 at 12:11 PM GMT", "June 4,2022 12:11 GMT", "4 June 2022 12:11 PM GMT",
                  "2022-06-04T12:11:00Z", "2022-06-04 14:11:00 +0200", "2022-06-04T12:11:00.250Z",
                  "sabato 4 giugno 2022 alle 14:11 +02:00", "June 4,2022 8:11 AM -0400"] {
            let d = try data(s)
            XCTAssertEqual(d.giorno(fuso: TimeZone(identifier: "UTC")!), giugno, s)
            XCTAssertEqual(d.istante, 1_654_344_660, s)
        }
        XCTAssertEqual(try data("Saturday June 4,2022 12:11 AM GMT").istante, 1_654_301_460)
        XCTAssertEqual(try data("Saturday June 4,2022 0:11 GMT").istante, 1_654_301_460)
        // l'istante cade in un giorno diverso a Roma e a Londra
        let tarda = try data("Wednesday July 31,2019 11:30 PM GMT")
        XCTAssertEqual(tarda.istante, 1_564_615_800)
        XCTAssertEqual(tarda.giorno(fuso: TimeZone(identifier: "Europe/Rome")!)?.testo, "2019-08-01")
        XCTAssertEqual(tarda.giorno(fuso: TimeZone(identifier: "UTC")!)?.testo, "2019-07-31")
        // senza ora o senza fuso: vale il giorno scritto, senza istante
        for s in ["June 4,2022", "4 giugno 2022", "2022-06-04", "June 4,2022 12:11 PM", "2022-06-04T12:11:00"] {
            let d = try data(s)
            XCTAssertNil(d.istante, s)
            XCTAssertEqual(d.giorno, giugno, s)
            XCTAssertEqual(d.giorno(fuso: TimeZone(identifier: "Pacific/Auckland")!), giugno, s)
        }
        // quello che non si capisce con certezza non si indovina mai
        for s in ["", "il giorno di Pasqua", "February 30,2022 10:00 AM GMT", "June 2022", "13:00 PM",
                  "June 4,2022 13:11 PM GMT", "2022-13-01", "June 4,2022 12:11 PM GMT UTC", "June July 4,2022",
                  "Saturday June 4,2022 12:11 PM PST", "January 1,1850", "June 4,2022 12:61 PM GMT", "June 4 22",
                  "June 4,2022 PM", "4/6/2022", "2022-06-04T12:11:00+25:00", "June 4,2022,2023"] {
            XCTAssertNil(DataApple.leggi(s), "«\(s)» non andava letta")
        }
    }

    func testStessoScattoDalNome() {
        for nome in ["IMG_1234.HEIC", "IMG_1234.MOV", "img_1234.mov", "IMG_E1234.JPG", "IMG_O1234.AAE", "IMG_1234.AAE",
                     "IMG_1234_HEVC.MOV", "IMG_1234.HEIC.xmp"] {
            XCTAssertEqual(ScattoApple.chiave(nome), "img_1234", nome)
        }
        XCTAssertEqual(ScattoApple.chiave("IMG_Extra.JPG"), "img_extra")
        XCTAssertEqual(ScattoApple.chiave("IMG_E12a.JPG"), "img_e12a")
        XCTAssertEqual(ScattoApple.chiave("Cafe\u{301}, al mare.JPG"), "caf\u{e9}, al mare")
        XCTAssertNotEqual(ScattoApple.chiave("IMG_1234.JPG"), ScattoApple.chiave("IMG_12345.JPG"))
        XCTAssertTrue(ScattoApple.modificata("IMG_E0102.JPG"))
        XCTAssertFalse(ScattoApple.modificata("IMG_0102.JPG"))
        XCTAssertFalse(ScattoApple.modificata("IMG_EDIT.JPG"))
    }

    // MARK: - il piano

    func testRiconoscimento() throws {
        for (sotto, forma) in [("icloud", FormaICloud.privacyApple), ("icloud-estratto", .privacyApple), ("icloudpd", .icloudpd)] {
            let a = try Analizzatore.analizza(cartella: cartella(sotto))
            XCTAssertEqual(a.riconoscimento.tipo, .iCloudFoto, sotto)
            XCTAssertEqual(a.riconoscimento.formaICloud, forma, sotto)
            XCTAssertTrue(Pianificatore.siRiordina(a.riconoscimento), sotto)
        }
    }

    func testDestinoDiOgniFile() throws {
        let p = try piano("icloud")
        XCTAssertTrue(p.pronto, p.spiegazione)
        XCTAssertTrue(p.soloLettura)
        XCTAssertEqual(Pianificatore.codiceDiUscita(p), 0)
        let parte = { (n: Int, resto: String) in "iCloud Photos Part \(n) of 3/" + resto }
        let attesi: [String: String] = [
            parte(1, "Photos/IMG_0101.HEIC"): "Foto/2021/2021-06/IMG_0101.HEIC",
            parte(1, "Photos/IMG_0101.MOV"): "Foto/2021/2021-06/IMG_0101.MOV",
            parte(1, "Photos/IMG_0102.JPG"): "Foto/2022/2022-01/IMG_0102.JPG",
            parte(1, "Photos/IMG_E0102.JPG"): "Foto/2022/2022-01/IMG_E0102.JPG",
            parte(1, "Photos/IMG_0102.AAE"): "Foto/.metadati/2022/2022-01/IMG_0102.AAE",
            parte(1, "Photos/IMG_0103.PNG"): "Foto/Nascosti/2022/2022-02/IMG_0103.PNG",
            parte(1, "Photos/IMG_0105.MOV"): "Foto/2020/2020-07/IMG_0105.MOV",
            parte(1, "Photos/Café, al mare.JPG"): "Foto/2019/2019-08/Café, al mare.JPG",
            parte(1, "Photos/IMG_0110.JPG"): "Foto/2023/2023-03/IMG_0110.JPG",
            parte(1, "Photos/Photo Details.csv"): "Foto/.metadati/iCloud Photos Part 1 of 3/Photos/Photo Details.csv",
            parte(1, "Albums/Vacanze.csv"): "Foto/.metadati/iCloud Photos Part 1 of 3/Albums/Vacanze.csv",
            parte(2, "Photos/IMG_0104.JPG"): "doppione",
            parte(2, "Photos/IMG_0105.MOV"): "Foto/2025/2025-05/IMG_0105.MOV",
            parte(2, "Photos/IMG_0106.HEIC"): "Foto/Eliminati di recente/2024/2024-04/IMG_0106.HEIC",
            parte(2, "Photos/IMG_0107.JPG"): "Foto/Senza data/IMG_0107.JPG",
            parte(2, "Photos/IMG_0109.JPG"): "Foto/Senza data/IMG_0109.JPG",
            parte(2, "Photos/IMG_20180505_101010.JPG"): "Foto/2018/2018-05/IMG_20180505_101010.JPG",
            parte(2, "Photos/Photo Details.csv"): "Foto/.metadati/iCloud Photos Part 2 of 3/Photos/Photo Details.csv",
            parte(2, "Albums/Preferite.csv"): "Foto/.metadati/iCloud Photos Part 2 of 3/Albums/Preferite.csv",
            parte(2, "Memories/Estate 2022.csv"): "Foto/.metadati/iCloud Photos Part 2 of 3/Memories/Estate 2022.csv",
            parte(3, "Photos/IMG_0111.HEIC"): "Foto/2023/2023-01/IMG_0111.HEIC",
            parte(3, "Photos/IMG_0111.MOV"): "Foto/2023/2023-01/IMG_0111.MOV",
            parte(3, "Photos/IMG_0111.AAE"): "Foto/.metadati/2023/2023-01/IMG_0111.AAE",
            parte(3, "Photos/IMG_0112.JPG"): "Foto/Nascosti/2022/2022-08/IMG_0112.JPG",
            parte(3, "Photos/IMG_0112.MOV"): "Foto/Nascosti/2022/2022-08/IMG_0112.MOV",
            parte(3, "Photos/IMG_0113.JPG"): "Foto/2016/2016-01/IMG_0113.JPG",
            parte(3, "Photos/IMG_0113.MOV"): "Foto/2022/2022-09/IMG_0113.MOV",
            parte(3, "Recently Deleted/IMG_0120.JPG"): "Foto/Eliminati di recente/Senza data/IMG_0120.JPG",
            parte(3, "Photos/Photo Details.csv"): "Foto/.metadati/iCloud Photos Part 3 of 3/Photos/Photo Details.csv",
            parte(3, "Albums/Città d'arte.csv"): "Foto/.metadati/iCloud Photos Part 3 of 3/Albums/Città d'arte.csv",
        ]
        let trovati = Self.destini(p)
        XCTAssertEqual(trovati.count, attesi.count)
        for (da, a) in attesi { XCTAssertEqual(trovati[Percorsi.nfc(da)], Percorsi.nfc(a), da) }

        // da dove viene la data
        let cafe = try voce(p, "Photos/Café, al mare.JPG")
        XCTAssertEqual(cafe.data?.fonte, .csvApple)
        XCTAssertEqual(cafe.data?.istante, 1_564_615_800)
        XCTAssertEqual(cafe.data?.da, try voce(p, "Part 1 of 3/Photos/Photo Details.csv").n)
        XCTAssertTrue(cafe.motivo.contains("Photo Details.csv"), cafe.motivo)
        XCTAssertEqual(try voce(p, "IMG_20180505_101010.JPG").data?.fonte, .nomeFile)
        XCTAssertNil(try voce(p, "IMG_0107.JPG").data, "senza riga e senza data nel nome")
        XCTAssertNil(try voce(p, "IMG_0109.JPG").data, "la data «il giorno di Pasqua» non si indovina")
        let heic = try voce(p, "IMG_0111.HEIC")
        let mov = try voce(p, "IMG_0111.MOV")
        XCTAssertEqual(heic.data?.fonte, .csvApple)
        XCTAssertEqual(mov.data?.fonte, .stessoScatto)
        XCTAssertEqual(mov.data?.da, heic.n)
        // il doppione: IMG_0104 (parte 2) ha lo stesso contenuto di IMG_0110 (parte 1); si tiene il primo nell'ordine
        // fisso delle parti, uguale per gli zip e per le cartelle estratte
        let doppione = try voce(p, "IMG_0104.JPG")
        XCTAssertEqual(doppione.destino, .doppione)
        XCTAssertEqual(doppione.doppioneDi, try voce(p, "IMG_0110.JPG").n)
        XCTAssertEqual(doppione.azione, .nessuna)
        // gli elenchi e le istruzioni sono metadati, mai foto
        for v in p.file where v.a?.hasPrefix("Foto/.metadati/") == true {
            XCTAssertEqual(v.destino, .metadati, v.da)
            XCTAssertEqual(v.categoria, .datiFoto, v.da)
        }
    }

    func testContiTornano() throws {
        for sotto in ["icloud", "icloud-estratto", "icloudpd"] {
            let p = try piano(sotto)
            let inventario = try Inventario.crea(cartella: cartella(sotto))
            XCTAssertTrue(p.pronto, sotto)
            XCTAssertTrue(p.conti.tornano, sotto)
            // l'invariante della spec (§ 11.1): ogni file inventariato ha un destino, uno solo
            XCTAssertEqual(p.file.count, inventario.elementi.count, sotto)
            XCTAssertEqual(p.conti.nelBackup.file, inventario.elementi.count, sotto)
            XCTAssertEqual(p.conti.conDestino, p.conti.nelBackup, sotto)
            XCTAssertEqual(p.conti.perDestino.values.reduce(0) { $0 + $1.file }, inventario.elementi.count, sotto)
            XCTAssertEqual(p.conti.daScrivere.file + p.conti.risparmiatiDoppioni.file + p.conti.illeggibili, p.file.count, sotto)
            XCTAssertEqual(p.file.map(\.n), Array(1...p.file.count), sotto)
            // mai due file (o un file e una vista) nello stesso posto, come li confronta il disco
            let posti = p.file.compactMap(\.a) + p.viste.map(\.a)
            XCTAssertEqual(Set(posti.map { NomiSicuri.chiave(Percorsi.componenti($0)) }).count, posti.count, sotto)
            // niente fuori da Foto/
            XCTAssertTrue(posti.allSatisfy { $0.hasPrefix("Foto/") }, sotto)
            XCTAssertNil(codici(p).first { $0.value == .grave }, sotto)
        }
        let p = try piano("icloud")
        XCTAssertEqual(p.conti.daScrivere.file, 29)
        XCTAssertEqual(p.conti.risparmiatiDoppioni.file, 1)
    }

    func testAlbumComeViste() throws {
        let p = try piano("icloud")
        var viste: [String: String] = [:]
        for v in p.viste {
            XCTAssertEqual(v.tipo, .album, v.a)
            let vero = try XCTUnwrap(p.file[v.di - 1].a, "una vista porta a un file che non si scrive: \(v.a)")
            // la vista ha il nome scritto nell'album: quello del file vero o di un suo doppione
            let nomi = [Percorsi.nome(vero)] + p.file.filter { $0.doppioneDi == v.di }.map { Percorsi.nome($0.da) }
            XCTAssertTrue(nomi.contains(Percorsi.nome(v.a)), v.a)
            viste[Percorsi.nfc(v.a)] = Percorsi.nfc(vero)
        }
        let attese: [String: String] = [
            "Foto/Album/Vacanze/IMG_0101.HEIC": "Foto/2021/2021-06/IMG_0101.HEIC",
            "Foto/Album/Vacanze/IMG_0101.MOV": "Foto/2021/2021-06/IMG_0101.MOV",       // il video della Live Photo
            "Foto/Album/Vacanze/IMG_0102.JPG": "Foto/2022/2022-01/IMG_0102.JPG",
            "Foto/Album/Vacanze/IMG_E0102.JPG": "Foto/2022/2022-01/IMG_E0102.JPG",     // la versione modificata
            // IMG_0104 è un doppione di IMG_0110: le sue viste portano al file tenuto
            "Foto/Album/Preferite/IMG_0104.JPG": "Foto/2023/2023-03/IMG_0110.JPG",
            "Foto/Album/Preferiti/IMG_0104.JPG": "Foto/2023/2023-03/IMG_0110.JPG",     // favorite = sì
            "Foto/Album/Città d'arte/IMG_0104.JPG": "Foto/2023/2023-03/IMG_0110.JPG",
            "Foto/Album/Città d'arte/IMG_0111.HEIC": "Foto/2023/2023-01/IMG_0111.HEIC",
            "Foto/Album/Città d'arte/IMG_0111.MOV": "Foto/2023/2023-01/IMG_0111.MOV",
        ]
        XCTAssertEqual(viste, Dictionary(uniqueKeysWithValues: attese.map { (Percorsi.nfc($0.key), Percorsi.nfc($0.value)) }))
        // nessuna vista per i nascosti (IMG_0112 è nell'album ma resta separato), per i ricordi, per i nomi ambigui
        XCTAssertFalse(p.viste.contains { $0.a.contains("IMG_0112") })
        XCTAssertFalse(p.viste.contains { $0.a.contains("Estate 2022") })
        XCTAssertFalse(p.viste.contains { $0.a.contains("IMG_0105") })
        let c = codici(p)
        XCTAssertEqual(c["album-nome-ambiguo"], .avviso)
        XCTAssertEqual(c["album-file-mancante"], .info)
    }

    func testStessoScattoInsieme() throws {
        let p = try piano("icloud")
        // Live Photo (foto e video), originale e versione modificata: stessa cartella, anche a cavallo di mezzanotte
        for (uno, due) in [("IMG_0101.HEIC", "IMG_0101.MOV"), ("IMG_0102.JPG", "IMG_E0102.JPG"),
                           ("IMG_0111.HEIC", "IMG_0111.MOV"), ("IMG_0112.JPG", "IMG_0112.MOV")] {
            let a = try XCTUnwrap(try voce(p, uno).a)
            let b = try XCTUnwrap(try voce(p, due).a)
            XCTAssertEqual(Percorsi.cartella(a), Percorsi.cartella(b), "\(uno) e \(due) separati")
        }
        // le istruzioni .AAE nella stessa cartella, sotto Foto/.metadati
        for (aae, foto) in [("IMG_0102.AAE", "IMG_0102.JPG"), ("IMG_0111.AAE", "IMG_0111.HEIC")] {
            let a = try XCTUnwrap(try voce(p, aae).a)
            let f = try XCTUnwrap(try voce(p, foto).a)
            XCTAssertEqual(Percorsi.cartella(a), "Foto/.metadati/" + Percorsi.cartella(f).dropFirst("Foto/".count), aae)
        }
        // stesso nome ma date lontane (più di un giorno): ognuno con la sua data, e si dice
        XCTAssertNotEqual(Percorsi.cartella(try voce(p, "IMG_0113.JPG").a ?? ""), Percorsi.cartella(try voce(p, "IMG_0113.MOV").a ?? ""))
        XCTAssertEqual(try voce(p, "IMG_0113.MOV").data?.fonte, .csvApple)
        // lo stesso nome in due parti diverse non è lo stesso scatto
        XCTAssertNotEqual(try voce(p, "Part 1 of 3/Photos/IMG_0105.MOV").a, try voce(p, "Part 2 of 3/Photos/IMG_0105.MOV").a)
        let c = codici(p)
        XCTAssertEqual(c["scatto-insieme"], .info)
        XCTAssertEqual(c["stesso-nome-date-lontane"], .info)
    }

    func testSeparatiEProblemi() throws {
        let p = try piano("icloud")
        let c = codici(p)
        XCTAssertEqual(c["nascosti"], .info)
        XCTAssertEqual(c["eliminati-di-recente"], .info)
        XCTAssertEqual(c["preferite"], .info)
        XCTAssertEqual(c["date-csv-illeggibili"], .avviso)
        XCTAssertEqual(c["righe-csv-storte"], .avviso)
        XCTAssertEqual(c["foto-senza-riga"], .info)
        XCTAssertEqual(c["righe-senza-file"], .info)
        XCTAssertNil(c["csv-non-letto"])
        let storte = try XCTUnwrap(p.problemi.first { $0.codice == "righe-csv-storte" })
        XCTAssertTrue(storte.esempi.contains { $0.contains("riga") }, "\(storte)")
        // i separati non finiscono mai nell'albero per data
        for v in p.file {
            guard let a = v.a else { continue }
            let separato = a.hasPrefix("Foto/Nascosti/") || a.hasPrefix("Foto/Eliminati di recente/")
            XCTAssertEqual(separato, ["IMG_0103", "IMG_0106", "IMG_0112", "IMG_0120"].contains { v.da.contains($0) }, v.da)
        }
        // icloudpd: i file tolti da iCloud (.icloudpd-pruned) a parte
        let pd = try piano("icloudpd")
        XCTAssertEqual(codici(pd)["non-piu-su-icloud"], .info)
        XCTAssertEqual(try voce(pd, ".icloudpd-pruned/IMG_2004.JPG").a, "Foto/Non più su iCloud/Senza data/IMG_2004.JPG")
    }

    func testFusoOrario() throws {
        // Café: 31 luglio 2019 alle 23:30 UTC. IMG_0111: foto alle 23:00 UTC del 31 dicembre 2022, video alle 22:59.
        let roma = try piano("icloud")
        let utc = try piano("icloud", fuso: "UTC")
        XCTAssertEqual(try voce(roma, "Café, al mare.JPG").a, Percorsi.nfc("Foto/2019/2019-08/Café, al mare.JPG"))
        XCTAssertEqual(try voce(utc, "Café, al mare.JPG").a, Percorsi.nfc("Foto/2019/2019-07/Café, al mare.JPG"))
        for nome in ["IMG_0111.HEIC", "IMG_0111.MOV"] {
            XCTAssertEqual(try voce(roma, nome).a, "Foto/2023/2023-01/" + nome)
            XCTAssertEqual(try voce(utc, nome).a, "Foto/2022/2022-12/" + nome)
        }
        XCTAssertEqual(try voce(utc, "IMG_0111.AAE").a, "Foto/.metadati/2022/2022-12/IMG_0111.AAE")
    }

    func testZipECartellaEstrattaDannoLoStessoRisultato() throws {
        let zip = try piano("icloud")
        let estratto = try piano("icloud-estratto")
        XCTAssertEqual(Self.destini(zip), Self.destini(estratto))
        XCTAssertEqual(Set(zip.viste.map { Percorsi.nfc($0.a) }), Set(estratto.viste.map { Percorsi.nfc($0.a) }))
        XCTAssertEqual(zip.conti.daScrivere, estratto.conti.daScrivere)
        XCTAssertTrue(zip.file.filter { $0.a != nil }.allSatisfy { $0.azione == .estrai })
        XCTAssertTrue(estratto.file.filter { $0.a != nil }.allSatisfy { $0.azione == .copia })
    }

    func testIcloudpd() throws {
        let p = try piano("icloudpd")
        let attesi: [String: String] = [
            ".icloudpd-pruned/IMG_2004.JPG": "Foto/Non più su iCloud/Senza data/IMG_2004.JPG",
            "2020/02/29/IMG_2005.JPG": "Foto/2020/2020-02/IMG_2005.JPG",
            "2021/06/04/IMG_2001.HEIC": "Foto/2021/2021-06/IMG_2001.HEIC",
            "2021/06/04/IMG_2001.HEIC.xmp": "Foto/.metadati/2021/2021-06/IMG_2001.HEIC.xmp",
            "2021/06/04/IMG_2001_HEVC.MOV": "Foto/2021/2021-06/IMG_2001_HEVC.MOV",
            "2022/01/02/IMG_2002.JPG": "Foto/2022/2022-01/IMG_2002.JPG",
            "2022/01/02/IMG_2002.MOV": "Foto/2022/2022-01/IMG_2002.MOV",
            "2023/12/31/IMG_2003.JPG": "doppione",
        ]
        XCTAssertEqual(Self.destini(p), Dictionary(uniqueKeysWithValues: attesi.map { (Percorsi.nfc($0.key), Percorsi.nfc($0.value)) }))
        XCTAssertEqual(try voce(p, "2021/06/04/IMG_2001.HEIC").data?.fonte, .cartellaGiorno)
        XCTAssertEqual(try voce(p, "2021/06/04/IMG_2001.HEIC").data?.giorno, "2021-06-04")
        XCTAssertEqual(try voce(p, "2023/12/31/IMG_2003.JPG").doppioneDi, try voce(p, "2020/02/29/IMG_2005.JPG").n)
        XCTAssertTrue(p.viste.isEmpty)
        XCTAssertEqual(Pianificatore.codiceDiUscita(p), 0)
    }

    /// L'esportazione dall'app Foto (solo .AAE accanto alle foto) ha lo stesso piano: data dal nome, se c'è.
    func testEsportazioneDallAppFoto() throws {
        let c = try CartellaProva()
        let aae = "<?xml version=\"1.0\"?><plist><dict><key>adjustmentFormatIdentifier</key>"
            + "<string>com.apple.photo</string></dict></plist>"
        try c.scrivi("Esportate/IMG_0001.JPG", Array("foto uno".utf8))
        try c.scrivi("Esportate/IMG_0001.AAE", Array(aae.utf8))
        try c.scrivi("Esportate/IMG_20190102_080910.JPG", Array("foto due".utf8))
        let p = try Pianificatore.pianifica(cartella: c.url, opzioni: opzioni())
        XCTAssertEqual(p.riconoscimento.tipo, .iCloudFoto)
        XCTAssertEqual(p.riconoscimento.formaICloud, .esportazioneFoto)
        XCTAssertTrue(p.pronto, p.spiegazione)
        XCTAssertTrue(p.conti.tornano)
        XCTAssertEqual(Self.destini(p), [
            "Esportate/IMG_0001.JPG": "Foto/Senza data/IMG_0001.JPG",
            "Esportate/IMG_0001.AAE": "Foto/.metadati/Senza data/IMG_0001.AAE",
            "Esportate/IMG_20190102_080910.JPG": "Foto/2019/2019-01/IMG_20190102_080910.JPG",
        ])
    }

    // MARK: - copia nuova, verifica, annullamento

    func testCopiaVerificataEAnnullata() throws {
        let base = try ArchivioFinto.condiviso.cartella()
        let backupPrima = try ArchivioFintoTests.impronta(base)
        let c = try CartellaProva()
        let dest = c.url.appendingPathComponent("Risultato")
        let r = try Esecutore.copia(cartella: cartella("icloud"), opzioni: opzioniCopia(dest))
        XCTAssertEqual(r.stato, .completa, r.spiegazione)
        XCTAssertEqual(r.codice, 0)
        XCTAssertEqual(r.file.count, 30)
        XCTAssertEqual(r.scrittiInQuestoGiro.file, 29)
        XCTAssertEqual(r.file.filter { $0.esito == .scritto }.count, 29)
        XCTAssertEqual(r.file.filter { $0.esito == .doppione }.count, 1)
        XCTAssertEqual(r.conti?.tornano, true)
        XCTAssertTrue(r.fileEstranei.isEmpty, "\(r.fileEstranei)")
        XCTAssertNil(r.posta)

        // ogni file al suo posto, uguale all'originale nello zip (SHA-256 e dimensione)
        let p = try Pianificatore.pianifica(cartella: cartella("icloud"), opzioni: opzioniCopia(dest).piano)
        let inventario = try Inventario.crea(cartella: cartella("icloud"))
        let lettore = LettoreContenuti(inventario)
        for v in p.file {
            guard let a = v.a else { continue }
            let scritto = [UInt8](try Data(contentsOf: dest.appendingPathComponent(a)))
            XCTAssertEqual(EsecutoreTests.sha(scritto), EsecutoreTests.sha(try lettore.leggi(inventario.elementi[v.n - 1])), a)
            XCTAssertEqual(UInt64(scritto.count), v.dim, a)
            XCTAssertEqual(r.file[v.n - 1].sha256, EsecutoreTests.sha(scritto), a)
        }
        // nient'altro: i 29 file e Viste.html (le viste degli album sono nell'indice, non copie)
        let albero = try EsecutoreTests.albero(dest)
        XCTAssertEqual(albero.count, 30)
        XCTAssertNotNil(albero[NomiRisultato.indiceViste])
        let html = try String(contentsOf: dest.appendingPathComponent(NomiRisultato.indiceViste), encoding: .utf8)
        XCTAssertTrue(html.contains("Foto/Album/Vacanze"))
        XCTAssertTrue(html.contains("Foto/Album/Preferiti"))
        let modello = try NSRegularExpression(pattern: "<a href=\"(\\./[^\"]+)\">")
        let collegamenti = modello.matches(in: html, range: NSRange(html.startIndex..., in: html)).map {
            String(html[Range($0.range(at: 1), in: html)!])
        }
        XCTAssertEqual(collegamenti.count, p.viste.count)
        for href in collegamenti {
            let url = URL(string: href, relativeTo: dest.appendingPathComponent(NomiRisultato.indiceViste))!
            XCTAssertTrue(FileManager.default.fileExists(atPath: url.path), href)
        }
        // il backup non è cambiato di un byte
        XCTAssertEqual(try ArchivioFintoTests.impronta(base), backupPrima)

        // l'annullamento toglie tutto quello che ha scritto il programma: resta solo .riordino con la storia
        let anteprima = try annulla(dest, esegui: false)
        XCTAssertEqual(anteprima.stato, .anteprima, anteprima.spiegazione)
        XCTAssertEqual(anteprima.conti.conto(.daTogliere).file, 30)
        XCTAssertEqual(try EsecutoreTests.albero(dest), albero)
        let u = try annulla(dest, esegui: true)
        XCTAssertEqual(u.stato, .completo, u.spiegazione)
        XCTAssertEqual(u.codice, 0)
        XCTAssertEqual(u.conti.conto(.tolto).file, 30)
        XCTAssertEqual(try AnnullatoreTests.fuoriDaRiordino(dest), [])
        XCTAssertEqual(try ArchivioFintoTests.impronta(base), backupPrima)
    }

    // MARK: - sul posto

    func testSulPostoSenzaConsensoNonToccaNulla() throws {
        let (c, b) = try copiaPrivata("icloud")
        let prima = try SulPostoTests.fotografia(b)
        let r = try SulPosto.riordina(cartella: b, opzioni: opzioniSulPosto(b, consenso: nil))
        XCTAssertEqual(r.stato, .anteprima, r.spiegazione)
        XCTAssertEqual(r.codice, 0)
        XCTAssertFalse(r.consenso)
        XCTAssertEqual(r.daEstrarre?.file, 29)
        XCTAssertEqual(r.zip.filter { $0.esito == .daTogliere }.map(\.nome).sorted(), Self.zipICloud)
        XCTAssertEqual(r.avvertenze, SulPosto.avvertenze(per: .iCloudFoto))
        XCTAssertNotEqual(r.avvertenze, SulPosto.avvertenze)
        XCTAssertTrue(r.avvertenze.contains { $0.contains("iCloud ripristinato") }, "\(r.avvertenze)")
        XCTAssertTrue(r.avvertenze.contains { $0.contains("privacy.apple.com") }, "\(r.avvertenze)")
        XCTAssertEqual(r.ripristino, "iCloud ripristinato")
        XCTAssertEqual(try SulPostoTests.fotografia(b), prima)
        XCTAssertFalse(SulPostoTests.esiste(b.appendingPathComponent("Riordinato")))
        withExtendedLifetime(c) {}
    }

    func testSulPostoConConsensoEAnnullamento() throws {
        let (c, b) = try copiaPrivata("icloud")
        let contenuti = try SulPostoTests.contenuti(b)
        let r = try SulPosto.riordina(cartella: b, opzioni: opzioniSulPosto(b))
        XCTAssertEqual(r.stato, .completo, r.spiegazione)
        XCTAssertEqual(r.codice, 0)
        XCTAssertTrue(r.consenso)
        XCTAssertEqual(r.estratti.file, 29)
        XCTAssertEqual(r.zipTolti.file, 3)
        XCTAssertEqual(r.conti?.tornano, true)
        XCTAssertEqual(r.conti?.prima.file, 30)
        XCTAssertEqual(try SulPostoTests.elenco(b), ["Riordinato"])

        // il risultato è lo stesso della copia nuova dello stesso backup
        let dest = b.appendingPathComponent("Riordinato")
        let altra = c.url.appendingPathComponent("copia")
        let rc = try Esecutore.copia(cartella: cartella("icloud"), opzioni: opzioniCopia(altra))
        XCTAssertEqual(rc.stato, .completa, rc.spiegazione)
        XCTAssertEqual(SulPostoTests.senzaIndice(try EsecutoreTests.albero(dest)),
                       SulPostoTests.senzaIndice(try EsecutoreTests.albero(altra)))
        // il registro: il consenso prima di togliere ogni zip, ogni file verificato prima che il suo zip sparisca
        let righe = try EsecutoreTests.righe(dest)
        let consenso = try XCTUnwrap(righe.firstIndex { $0.fase == .consenso })
        let togli = righe.indices.filter { righe[$0].fase == .togli && righe[$0].azione == "zip" }
        XCTAssertEqual(togli.count, 3)
        XCTAssertTrue(togli.allSatisfy { $0 > consenso })
        let piano = try JSONDecoder().decode(Piano.self, from: Data(contentsOf: dest.appendingPathComponent(".riordino/piano.json")))
        for i in togli {
            let nome = try XCTUnwrap(righe[i].da)
            for v in piano.file where v.da.hasPrefix(nome + "!") && v.a != nil {
                let verificato = righe.firstIndex { $0.n == v.n && $0.fase == .verificato }
                XCTAssertLessThan(verificato ?? Int.max, i, "\(v.da) verificato dopo aver tolto il suo zip")
            }
        }

        // annullamento: ogni file degli zip tolti torna, identico, in «iCloud ripristinato/<parte>/<percorso>»
        let anteprima = try annulla(dest, esegui: false)
        XCTAssertEqual(anteprima.stato, .anteprima, anteprima.spiegazione)
        XCTAssertEqual(anteprima.ripristino, "iCloud ripristinato")
        XCTAssertEqual(anteprima.conti.conto(.daRimettere).file + anteprima.conti.conto(.daRicreare).file, 30)
        XCTAssertEqual(anteprima.conti.conto(.daRicreare).file, 1, "il doppione IMG_0110 non era stato scritto")
        XCTAssertFalse(SulPostoTests.esiste(b.appendingPathComponent("iCloud ripristinato")))
        let u = try annulla(dest, esegui: true)
        XCTAssertEqual(u.stato, .completo, u.spiegazione)
        XCTAssertEqual(u.codice, 0)
        XCTAssertEqual(u.conti.conto(.rimesso).file, 29)
        XCTAssertEqual(u.conti.conto(.ricreato).file, 1)
        XCTAssertEqual(u.conti.conto(.tolto).file, 1, "solo Viste.html")
        let ripristino = b.appendingPathComponent("iCloud ripristinato")
        var tornati = 0
        for v in piano.file {
            let parti = v.da.split(separator: "!", maxSplits: 1).map(String.init)
            XCTAssertEqual(parti.count, 2, v.da)
            let url = ripristino.appendingPathComponent(Percorsi.radice(parti[0])).appendingPathComponent(Percorsi.nfc(parti[1]))
            XCTAssertEqual(try EsecutoreTests.sha(file: url), contenuti[v.da], v.da)
            tornati += 1
        }
        XCTAssertEqual(tornati, 30)
        XCTAssertEqual(try SulPostoTests.elenco(dest), [".riordino"])
        XCTAssertEqual(try SulPostoTests.elenco(b), ["Riordinato", "iCloud ripristinato"])
        // il backup ripristinato si riconosce ancora (cartelle estratte) e ha di nuovo un piano completo
        let a = try Analizzatore.analizza(cartella: b)
        XCTAssertEqual(a.riconoscimento.tipo, .iCloudFoto)
        XCTAssertEqual(a.riconoscimento.formaICloud, .privacyApple)
        let ancora = try Pianificatore.pianifica(cartella: b, opzioni: opzioni())
        XCTAssertTrue(ancora.pronto, ancora.spiegazione)
        XCTAssertEqual(ancora.file.count, 30)
        withExtendedLifetime(c) {}
    }

    /// Uno zip che non ha il nome di una parte di iCloud («Foto mie.zip») non si toglie: i suoi file si estraggono,
    /// lo zip resta dov'è, e il rapporto dice perché.
    func testZipSenzaNomeDiParteResta() throws {
        let (c, b) = try copiaPrivata("icloud")
        try FileManager.default.moveItem(at: b.appendingPathComponent("iCloud Photos Part 3 of 3.zip"),
                                         to: b.appendingPathComponent("Foto mie.zip"))
        let impronta = try EsecutoreTests.sha(file: b.appendingPathComponent("Foto mie.zip"))
        let r = try SulPosto.riordina(cartella: b, opzioni: opzioniSulPosto(b))
        XCTAssertEqual(r.stato, .completo, r.spiegazione)
        let resta = try XCTUnwrap(r.zip.first { $0.nome == "Foto mie.zip" })
        XCTAssertEqual(resta.esito, .resta)
        XCTAssertTrue(resta.motivo?.contains("iCloud Photos Part 1 of 3.zip") == true, resta.motivo ?? "")
        XCTAssertEqual(r.zip.filter { $0.esito == .tolto }.map(\.nome).sorted(), Array(Self.zipICloud.prefix(2)))
        XCTAssertEqual(try SulPostoTests.elenco(b), ["Foto mie.zip", "Riordinato"])
        XCTAssertEqual(try EsecutoreTests.sha(file: b.appendingPathComponent("Foto mie.zip")), impronta)
        // i suoi file sono comunque nel risultato
        let dest = b.appendingPathComponent("Riordinato")
        XCTAssertTrue(SulPostoTests.esiste(dest.appendingPathComponent("Foto/2023/2023-01/IMG_0111.HEIC")))
        XCTAssertTrue(SulPostoTests.esiste(dest.appendingPathComponent("Foto/.metadati/Foto mie/Photos/Photo Details.csv")))
        withExtendedLifetime(c) {}
    }
}
