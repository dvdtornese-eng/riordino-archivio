// PianificatoreTests.swift
// Prove del Pianificatore (passo 2) sull'archivio finto di prove/crea-archivio-finto.py:
// destino di ogni file, conti che tornano, doppioni, nomi doppi, foto senza data, album come viste,
// Drive con le sottocartelle, stesso piano due volte, e la promessa: nessun file toccato.

import XCTest
@testable import MotoreRiordino

final class PianificatoreTests: XCTestCase {

    private func cartella(_ sotto: String) throws -> URL {
        let base = try ArchivioFinto.condiviso.cartella()
        return sotto.isEmpty ? base : base.appendingPathComponent(sotto)
    }

    /// Opzioni fisse, così le prove non dipendono dal fuso orario del computer.
    private func opzioni(_ fuso: String = "Europe/Rome") -> OpzioniPiano {
        var o = OpzioniPiano()
        o.fusoOrario = TimeZone(identifier: fuso)!
        return o
    }

    private func piano(_ sotto: String = "takeout", _ o: OpzioniPiano? = nil) throws -> Piano {
        try Pianificatore.pianifica(cartella: cartella(sotto), opzioni: o ?? opzioni())
    }

    /// La voce del file che finisce con questo percorso (dentro lo zip o nella cartella).
    private func voce(_ p: Piano, _ fine: String, file: StaticString = #filePath, line: UInt = #line) throws -> VocePiano {
        let trovate = p.file.filter { $0.da.hasSuffix("/" + fine) || $0.da.hasSuffix("!" + fine) || $0.da == fine }
        XCTAssertEqual(trovate.count, 1, "«\(fine)» trovato \(trovate.count) volte", file: file, line: line)
        return try XCTUnwrap(trovate.first, file: file, line: line)
    }

    private func codici(_ p: Piano) -> [String: Problema.Gravita] {
        Dictionary(p.problemi.map { ($0.codice, $0.gravita) }, uniquingKeysWith: { a, _ in a })
    }

    // MARK: - conti

    func testOgniFileHaUnSoloDestino() throws {
        for sotto in ["takeout", "takeout-estratto"] {
            let p = try piano(sotto)
            let inventario = try Inventario.crea(cartella: cartella(sotto))
            XCTAssertTrue(p.pronto, sotto)
            XCTAssertTrue(p.soloLettura)
            XCTAssertTrue(p.conti.tornano, sotto)
            // l'invariante della spec (§ 11.1): somma dei file con destino = file inventariati
            XCTAssertEqual(p.file.count, inventario.elementi.count, sotto)
            XCTAssertEqual(p.conti.nelBackup.file, inventario.elementi.count, sotto)
            XCTAssertEqual(p.conti.conDestino, p.conti.nelBackup, sotto)
            XCTAssertEqual(p.conti.perDestino.values.reduce(0) { $0 + $1.file }, inventario.elementi.count, sotto)
            XCTAssertEqual(p.conti.perDestino.values.reduce(UInt64(0)) { $0 + $1.byte }, p.conti.nelBackup.byte, sotto)
            XCTAssertEqual(p.conti.perCategoria.values.reduce(0) { $0 + $1.file }, inventario.elementi.count, sotto)
            XCTAssertEqual(p.file.map(\.n), Array(1...p.file.count), sotto)
            // scritti + doppioni + illeggibili = tutti
            XCTAssertEqual(p.conti.daScrivere.file + p.conti.risparmiatiDoppioni.file + p.conti.illeggibili, p.file.count, sotto)
            XCTAssertEqual(p.conti.daEstrarre.byte + p.conti.daCopiare.byte, p.conti.daScrivere.byte, sotto)
            // mai due file nello stesso posto (come li confronta il disco: maiuscole e accenti uguali)
            let posti = p.file.compactMap(\.a) + p.viste.map(\.a)
            XCTAssertEqual(Set(posti.map { NomiSicuri.chiave(Percorsi.componenti($0)) }).count, posti.count, sotto)
            // nessun percorso esce dalla cartella del risultato
            for a in posti {
                XCTAssertFalse(a.hasPrefix("/"), a)
                XCTAssertFalse(Percorsi.componenti(a).contains { $0 == "." || $0 == ".." }, a)
            }
            // la verifica se ne accorge se un file sparisce dal piano
            XCTAssertFalse(Pianificazione.verifica(voci: Array(p.file.dropLast()), viste: p.viste, elementi: inventario.elementi))
        }
        let p = try piano()
        XCTAssertEqual(p.file.count, 74)
        XCTAssertEqual(p.conti.perDestino["sistemato"]?.file, 41)
        XCTAssertEqual(p.conti.perDestino["metadati"]?.file, 26)
        XCTAssertEqual(p.conti.perDestino["doppione"]?.file, 3)
        XCTAssertEqual(p.conti.perDestino["lasciato-com-e"]?.file, 3)
        XCTAssertEqual(p.conti.perDestino["non-riconosciuto"]?.file, 1)
        XCTAssertEqual(p.conti.daScrivere.file, 71)
        XCTAssertEqual(p.conti.daEstrarre.file, 71, "tutto viene dagli zip")
        XCTAssertEqual(p.conti.daCopiare.file, 0)
        XCTAssertEqual(p.conti.perCartella.keys.sorted(), ["Altro", "Da controllare", "Drive", "Foto", "Posta"])
        XCTAssertEqual(try piano("takeout-estratto").conti.daCopiare.file, 66, "69 file sciolti meno 3 doppioni")
    }

    // MARK: - destino di ogni tipo di file

    func testDestinoDeiFile() throws {
        let p = try piano()
        func controlla(_ fine: String, _ destino: TipoDestino, _ a: String?, fonte: FonteData? = nil,
                       line: UInt = #line) throws {
            let v = try voce(p, fine, line: line)
            XCTAssertEqual(v.destino, destino, fine, line: line)
            XCTAssertEqual(v.a, a, fine, line: line)
            XCTAssertFalse(v.motivo.isEmpty, line: line)
            if let f = fonte { XCTAssertEqual(v.data?.fonte, f, fine, line: line) }
        }
        let foto = "Takeout/Google Foto/"
        // foto e video: per data, dal JSON e dalle altre fonti
        try controlla(foto + "Photos from 2019/IMG_0001.JPG", .sistemato, "Foto/2019/2019-05/IMG_0001.JPG", fonte: .json)
        try controlla(foto + "Photos from 2020/IMG_0004-modificato.JPG", .sistemato,
                      "Foto/2020/2020-07/IMG_0004-modificato.JPG", fonte: .jsonOriginale)
        try controlla(foto + "Photos from 2021/IMG_0005.MP4", .sistemato, "Foto/2021/2021-03/IMG_0005.MP4", fonte: .jsonCompagna)
        try controlla(foto + "Foto del 2023/DSC_0100.NEF", .sistemato, "Foto/2023/2023-03/DSC_0100.NEF", fonte: .stessoNome)
        try controlla(foto + "Foto del 2023/IMG_20230812_101500.jpg", .sistemato,
                      "Foto/2023/2023-08/IMG_20230812_101500.jpg", fonte: .nomeFile)
        XCTAssertEqual(try voce(p, foto + "Foto del 2023/DSC_0100.NEF").data?.da, try voce(p, foto + "Foto del 2023/DSC_0100.JPG").n)
        XCTAssertNil(try voce(p, foto + "Foto del 2023/IMG_20230812_101500.jpg").data?.istante)
        // foto tenute separate
        try controlla(foto + "Archivio/IMG_0030.JPG", .sistemato, "Foto/Archivio/2022/2022-04/IMG_0030.JPG")
        try controlla(foto + "Cestino/IMG_0031.JPG", .sistemato, "Foto/Cestino di Google/2022/2022-05/IMG_0031.JPG")
        try controlla(foto + "Locked Folder/IMG_0090.JPG", .sistemato, "Foto/Bloccate/2022/2022-11/IMG_0090.JPG")
        try controlla(foto + "Foto del 2023/IMG_0080.JPG", .sistemato, "Foto/Condivise dal partner/2024/2024-01/IMG_0080.JPG")
        // file di dati: in Foto/.metadati con lo stesso percorso relativo della foto (D6, § 8.1)
        try controlla(foto + "Photos from 2019/IMG_0001.JPG.json", .metadati, "Foto/.metadati/2019/2019-05/IMG_0001.JPG.json")
        try controlla(foto + "Locked Folder/IMG_0090.JPG.supplemental-metadata.json", .metadati,
                      "Foto/.metadati/Bloccate/2022/2022-11/IMG_0090.JPG.supplemental-metadata.json")
        // il JSON della copia nell'album va accanto alla vista dell'album, come i dati dell'album
        try controlla(foto + "Vacanze in Città/IMG_0001.JPG.json", .metadati, "Foto/.metadati/Album/Vacanze in Città/IMG_0001.JPG.json")
        try controlla(foto + "Vacanze in Città/metadati.json", .metadati, "Foto/.metadati/Album/Vacanze in Città/metadati.json")
        // un JSON senza la sua foto tiene il percorso che aveva nel backup
        try controlla(foto + "Photos from 2022/IMG_0050.JPG.supplemental-metadata.json", .metadati,
                      "Foto/.metadati/Photos from 2022/IMG_0050.JPG.supplemental-metadata.json")
        XCTAssertTrue(try voce(p, foto + "Photos from 2022/IMG_0050.JPG.supplemental-metadata.json").motivo.contains("senza la sua foto"))
        // posta: la mbox resta intera (D5)
        try controlla("Takeout/Posta/Tutta la posta, inclusi Spam e Cestino.mbox", .sistemato,
                      "Posta/Tutta la posta, inclusi Spam e Cestino.mbox")
        // servizi non gestiti e file di Takeout: copiati com'erano
        try controlla("Takeout/Calendar/Personale.ics", .lasciatoComE, "Altro/Calendar/Personale.ics")
        try controlla("Takeout/archive_browser.html", .lasciatoComE, "Altro/archive_browser.html")
        // un file che non è né foto, né video, né JSON nella cartella delle foto: da controllare
        try controlla(foto + "Foto del 2023/descrizione.txt", .nonRiconosciuto,
                      "Da controllare/Takeout/Google Foto/Foto del 2023/descrizione.txt")
        XCTAssertEqual(codici(p)["da-controllare"], .avviso)
        // lo zip troncato: le voci recuperate ci sono, quella tagliata no
        XCTAssertEqual(try voce(p, "Takeout/Drive/Lavoro/Preventivo.pdf").a, "Drive/Lavoro/Preventivo.pdf")
        XCTAssertFalse(p.file.contains { $0.da.hasSuffix("IMG_0071.JPG") })
        // azione: dagli zip si estrae, i doppioni non si scrivono
        for v in p.file { XCTAssertEqual(v.azione, v.a == nil ? .nessuna : .estrai, v.da) }
        // la posta e il rapporto nasceranno dopo: i loro nomi restano liberi
        XCTAssertEqual(p.daProdurre.map(\.a).prefix(2), ["Posta/indice.csv", "Posta/Allegati"])
        XCTAssertTrue(p.daProdurre.allSatisfy { d in !p.file.contains { $0.a == d.a } })
    }

    /// Senza JSON, senza data dentro il file e nel nome: resta l'anno della cartella di Google («Foto del 2023»).
    func testFotoConSoloLAnno() throws {
        let fine = "Takeout/Google Foto/Foto del 2023/IMG_0062.PNG"
        let p = try piano()
        let v = try voce(p, fine)
        XCTAssertEqual(v.destino, .sistemato)
        XCTAssertEqual(v.a, "Foto/2023/Senza mese/IMG_0062.PNG")
        XCTAssertEqual(v.data, DataFoto(giorno: "2023", fonte: .cartellaAnno, istante: nil, da: nil))
        XCTAssertTrue(v.motivo.contains("solo l'anno, il 2023"), v.motivo)
        XCTAssertEqual(p.conti.fotoSenzaData, 0)
        XCTAssertNil(codici(p)["foto-senza-data"])
        XCTAssertEqual(codici(p)["foto-solo-anno"], .info)
        // nessun'altra foto finisce lì, e nessuna in «Senza data»
        XCTAssertEqual(p.file.filter { $0.a?.contains("/Senza mese/") == true }.count, 1)
        XCTAssertFalse(p.file.contains { $0.a?.hasPrefix("Foto/Senza data/") == true })
        // con lo schema per anno la cartella dell'anno basta
        var o = opzioni()
        o.schemaFoto = .anno
        XCTAssertEqual(try voce(piano("takeout", o), fine).a, "Foto/2023/IMG_0062.PNG")
        o.schemaFoto = .annoMeseGiorno
        XCTAssertEqual(try voce(piano("takeout", o), fine).a, "Foto/2023/Senza mese/IMG_0062.PNG")
    }

    func testFusoOrarioESchema() throws {
        let fine = "Takeout/Google Foto/Foto del 2023/IMG_0080.JPG"
        // 31 dicembre 2023, 23:30 UTC: a Roma è già il 2024
        XCTAssertEqual(try voce(piano("takeout", opzioni("UTC")), fine).a, "Foto/Condivise dal partner/2023/2023-12/IMG_0080.JPG")
        XCTAssertEqual(try voce(piano("takeout", opzioni("UTC")), fine).data?.giorno, "2023-12-31")
        XCTAssertEqual(try voce(piano(), fine).data?.giorno, "2024-01-01")
        var o = opzioni()
        o.schemaFoto = .anno
        XCTAssertEqual(try voce(piano("takeout", o), "Photos from 2019/IMG_0001.JPG").a, "Foto/2019/IMG_0001.JPG")
        o.schemaFoto = .annoMeseGiorno
        XCTAssertEqual(try voce(piano("takeout", o), "Photos from 2019/IMG_0001.JPG").a, "Foto/2019/2019-05-04/IMG_0001.JPG")
    }

    // MARK: - doppioni e viste

    func testDoppioni() throws {
        let p = try piano()
        // la stessa foto nell'album e nella cartella dell'anno: si tiene quella dell'anno
        let album = try voce(p, "Vacanze in Città/IMG_0001.JPG")
        let anno = try voce(p, "Photos from 2019/IMG_0001.JPG")
        XCTAssertEqual(album.destino, .doppione)
        XCTAssertEqual(album.doppioneDi, anno.n)
        XCTAssertNil(album.a)
        XCTAssertEqual(album.azione, .nessuna)
        XCTAssertNotNil(album.sha256)
        XCTAssertEqual(album.sha256, anno.sha256)
        // una copia identica in Drive: un solo file, al posto della copia un collegamento
        let copia = try voce(p, "Takeout/Drive/Casa/Copia di Bilancio familiare.xlsx")
        let originale = try voce(p, "Takeout/Drive/Casa/Bilancio familiare.xlsx")
        XCTAssertEqual(copia.doppioneDi, originale.n)
        XCTAssertTrue(p.viste.contains { $0.tipo == .doppione && $0.a == "Drive/Casa/Copia di Bilancio familiare.xlsx" && $0.di == originale.n })
        // la stessa foto in Google Foto e in Drive: vince l'albero delle foto, Drive ha il collegamento
        let inDrive = try voce(p, "Takeout/Drive/Foto scansionate/IMG_0002.JPG")
        let inFoto = try voce(p, "Photos from 2019/IMG_0002.JPG")
        XCTAssertEqual(inDrive.doppioneDi, inFoto.n)
        XCTAssertEqual(inFoto.a, "Foto/2019/2019-08/IMG_0002.JPG")
        XCTAssertTrue(p.viste.contains { $0.tipo == .doppione && $0.a == "Drive/Foto scansionate/IMG_0002.JPG" && $0.di == inFoto.n })
        // i doppioni non occupano spazio
        XCTAssertEqual(p.conti.risparmiatiDoppioni.file, 3)
        XCTAssertEqual(p.conti.risparmiatiDoppioni.byte, album.dim + copia.dim + inDrive.dim)
        XCTAssertEqual(p.conti.daScrivere.byte + p.conti.risparmiatiDoppioni.byte, p.conti.nelBackup.byte)
        XCTAssertEqual(codici(p)["doppioni"], .info)
        // stesso nome ma contenuto diverso non è un doppione
        XCTAssertEqual(try voce(p, "Photos from 2020/IMG_0003(1).JPG").destino, .sistemato)
        XCTAssertEqual(try voce(p, "Photos from 2021/IMG_0006(1).HEIC").destino, .sistemato)
    }

    func testAlbumSonoViste() throws {
        let p = try piano()
        let album = p.viste.filter { $0.tipo == .album }
        XCTAssertEqual(album.map(\.a), ["Foto/Album/Vacanze in Città/Caffè al bar.jpg", "Foto/Album/Vacanze in Città/IMG_0001.JPG",
                                        "Foto/Album/Vacanze in Città/IMG_0020.JPG"])
        // ogni vista mostra un file che sta nell'albero per data, e nessun file è scritto dentro Album
        for v in album {
            let mostrato = p.file[v.di - 1]
            XCTAssertNotNil(mostrato.a)
            XCTAssertTrue(mostrato.a!.hasPrefix("Foto/20"), mostrato.a!)
        }
        XCTAssertFalse(p.file.contains { $0.a?.hasPrefix("Foto/Album/") == true })
        // le foto che stanno solo nell'album vanno nella cartella della loro data
        XCTAssertEqual(try voce(p, "Vacanze in Città/IMG_0020.JPG").a, "Foto/2022/2022-08/IMG_0020.JPG")
        XCTAssertEqual(p.conti.viste["album"], 3)
        // le viste sono numerate in ordine di percorso
        XCTAssertEqual(p.viste.map(\.n), Array(1...p.viste.count))
        XCTAssertEqual(p.viste.map(\.a), p.viste.map(\.a).sorted())
    }

    func testDriveConSottocartelleEDocumenti() throws {
        for sotto in ["takeout", "takeout-estratto"] {
            let p = try piano(sotto)
            // la struttura di Drive resta com'era, anche profonda
            XCTAssertEqual(try voce(p, "Takeout/Drive/Progetti/2021/Cliente Rossi/Bozze/Vecchie/nota.txt").a,
                           "Drive/Progetti/2021/Cliente Rossi/Bozze/Vecchie/nota.txt", sotto)
            XCTAssertEqual(try voce(p, "Takeout/Drive/Lavoro/Relazione(1).pdf").a, "Drive/Lavoro/Relazione(1).pdf", sotto)
            XCTAssertEqual(try voce(p, "Takeout/Drive/Documento senza titolo.docx").a, "Drive/Documento senza titolo.docx", sotto)
            // vista per tipo e anno di modifica (dallo zip o dalla data del file: lo stesso anno)
            let documenti = Set(p.viste.filter { $0.tipo == .documenti }.map(\.a))
            XCTAssertTrue(documenti.contains("Documenti/Testi/2021/nota.txt"), sotto)
            XCTAssertTrue(documenti.contains("Documenti/Fogli/2025/Bilancio familiare.xlsx"), sotto)
            XCTAssertTrue(documenti.contains("Documenti/Presentazioni/2024/Presentazione.pptx"), sotto)
            XCTAssertTrue(documenti.contains("Documenti/Immagini/2022/scansione_001.png"), sotto)
            // vista per contesto: «Bolletta» nel nome
            let bolletta = try voce(p, "Takeout/Drive/Casa/Bolletta luce marzo.pdf")
            XCTAssertEqual(p.viste.filter { $0.tipo == .contesto }.map(\.a), ["Documenti/Per contesto/Bollette/Bolletta luce marzo.pdf"], sotto)
            XCTAssertEqual(p.viste.first { $0.tipo == .contesto }?.di, bolletta.n, sotto)
            // nessun file di Drive viene scritto in Documenti: solo collegamenti
            XCTAssertFalse(p.file.contains { $0.a?.hasPrefix("Documenti/") == true }, sotto)
            XCTAssertEqual(codici(p)["drive-solo-mio-drive"], .info)
        }
    }

    // MARK: - nomi

    func testNomiDoppiNellaStessaCartella() throws {
        let p = try piano()
        // «relazione.PDF» e «Relazione.pdf» nella stessa cartella: per il disco sono lo stesso nome
        let primo = try voce(p, "Takeout/Drive/Casa/Relazione.pdf")
        let secondo = try voce(p, "Takeout/Drive/Casa/relazione.PDF")
        XCTAssertEqual(primo.a, "Drive/Casa/Relazione.pdf")
        XCTAssertNil(primo.nomeCambiato)
        XCTAssertEqual(secondo.a, "Drive/Casa/relazione (2).PDF")
        XCTAssertTrue(secondo.nomeCambiato?.contains("relazione (2).PDF") == true)
        // il nome «(1)» di Google resta com'è: non è un nome doppio
        XCTAssertNil(try voce(p, "Takeout/Drive/Lavoro/Relazione(1).pdf").nomeCambiato)
        // nella vista dei documenti tre «Relazione» dello stesso anno: (2) e (3), mai sovrascritti
        let pdf2024 = p.viste.filter { $0.a.hasPrefix("Documenti/PDF/2024/") }
        let lavoro = try voce(p, "Takeout/Drive/Lavoro/Relazione.pdf")
        XCTAssertEqual(pdf2024.first { $0.a == "Documenti/PDF/2024/Relazione.pdf" }?.di, lavoro.n)
        XCTAssertEqual(pdf2024.first { $0.a == "Documenti/PDF/2024/Relazione (2).pdf" }?.di, primo.n)
        XCTAssertEqual(pdf2024.first { $0.a == "Documenti/PDF/2024/relazione (3).PDF" }?.di, secondo.n)
        XCTAssertEqual(codici(p)["nomi-cambiati"], .info)
        // senza nomi compatibili i due punti e il punto di domanda restano
        XCTAssertEqual(try voce(p, "Takeout/Drive/Lavoro/Domande: chi? cosa?.txt").a, "Drive/Lavoro/Domande: chi? cosa?.txt")
    }

    func testNomiCompatibili() throws {
        var o = opzioni()
        o.nomiCompatibili = true
        let p = try piano("takeout", o)
        let v = try voce(p, "Takeout/Drive/Lavoro/Domande: chi? cosa?.txt")
        XCTAssertEqual(v.a, "Drive/Lavoro/Domande_ chi_ cosa_.txt")
        XCTAssertNotNil(v.nomeCambiato)
        XCTAssertTrue(p.opzioni.nomiCompatibili)
        XCTAssertEqual(codici(p)["nomi-compatibili"], .info)
        XCTAssertTrue(p.viste.contains { $0.a == "Documenti/Testi/2023/Domande_ chi_ cosa_.txt" })
        XCTAssertTrue(p.conti.tornano)
    }

    // MARK: - stesso backup, stesso piano

    func testStessoPianoDueVolte() throws {
        let codifica = JSONEncoder()
        codifica.outputFormatting = [.sortedKeys]
        for sotto in ["takeout", "takeout-estratto", "icloud", "icloud-estratto", "icloudpd", ""] {
            let uno = try codifica.encode(try piano(sotto))
            let due = try codifica.encode(try piano(sotto))
            XCTAssertEqual(uno, due, "«\(sotto)»: due piani diversi per lo stesso backup")
        }
        let p = try piano()
        XCTAssertEqual(Anteprima.testo(p), Anteprima.testo(try piano()))
        // nel JSON i nomi dei campi che leggeranno gli altri passi
        let oggetto = try XCTUnwrap(JSONSerialization.jsonObject(with: codifica.encode(p)) as? [String: Any])
        XCTAssertEqual(oggetto["soloLettura"] as? Bool, true)
        XCTAssertEqual(oggetto["versione"] as? Int, 1)
        let prima = try XCTUnwrap((oggetto["file"] as? [[String: Any]])?.first)
        XCTAssertEqual(Set(prima.keys).isSuperset(of: ["n", "da", "dim", "categoria", "destino", "azione", "a", "motivo"]), true)
    }

    // MARK: - destinazione e solo lettura

    func testDestinazione() throws {
        let prova = try CartellaProva()
        // non esiste ancora: va bene, e lo spazio libero si legge dalla cartella che la conterrà
        var o = opzioni()
        o.destinazione = prova.url.appendingPathComponent("Riordino/nuova")
        var p = try piano("takeout", o)
        let d = try XCTUnwrap(p.destinazione)
        XCTAssertFalse(d.esiste)
        XCTAssertTrue(d.usabile)
        XCTAssertNotNil(d.liberi)
        XCTAssertNotNil(p.spazio.basta)
        XCTAssertEqual(p.spazio.necessario, p.conti.daScrivere.byte + Pianificatore.margineDiLavoro)
        XCTAssertFalse(FileManager.default.fileExists(atPath: o.destinazione!.path), "l'anteprima non crea la destinazione")
        if p.spazio.basta == true { XCTAssertEqual(Pianificatore.codiceDiUscita(p), 0) }

        // non vuota: si può usare ma si avvisa
        try prova.scrivi("piena/qualcosa.txt", Array("ciao".utf8))
        o.destinazione = prova.url.appendingPathComponent("piena")
        p = try piano("takeout", o)
        XCTAssertEqual(p.destinazione?.vuota, false)
        XCTAssertEqual(codici(p)["destinazione-non-vuota"], .avviso)

        // dentro il backup: no
        o.destinazione = try cartella("takeout").appendingPathComponent("Riordino")
        p = try piano("takeout", o)
        XCTAssertEqual(p.destinazione?.dentroIlBackup, true)
        XCTAssertEqual(p.destinazione?.usabile, false)
        XCTAssertEqual(codici(p)["destinazione-nel-backup"], .grave)
        XCTAssertEqual(Pianificatore.codiceDiUscita(p), 1)

        // il backup dentro la destinazione: no
        o.destinazione = try cartella("")
        p = try piano("takeout", o)
        XCTAssertEqual(p.destinazione?.contieneIlBackup, true)
        XCTAssertEqual(Pianificatore.codiceDiUscita(p), 1)

        // un file al posto della cartella: no
        o.destinazione = prova.url.appendingPathComponent("piena/qualcosa.txt")
        p = try piano("takeout", o)
        XCTAssertEqual(p.destinazione?.eCartella, false)
        XCTAssertEqual(codici(p)["destinazione-non-cartella"], .grave)
        XCTAssertEqual(Pianificatore.codiceDiUscita(p), 1)

        // spazio che non basta: codice 5
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(try piano())) as? [String: Any])
        var spazio = try XCTUnwrap(json["spazio"] as? [String: Any])
        spazio["basta"] = false
        json["spazio"] = spazio
        let corto = try JSONDecoder().decode(Piano.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertEqual(Pianificatore.codiceDiUscita(corto), 5)
        XCTAssertEqual(Pianificatore.codiceDiUscita(try piano()), 0)
    }

    /// I backup che non hanno un piano: la libreria di Foto del Mac (codice 3, con il consiglio di esportarla),
    /// le cartelle miste (codice 2), vuote o non riconosciute (codice 3). iCloud Foto ha il suo piano dal passo 8.
    func testBackupSenzaPiano() throws {
        let libreria = try CartellaProva()
        try libreria.scrivi("Foto.photoslibrary/database/Photos.sqlite", Array("finta".utf8))
        try libreria.scrivi("Foto.photoslibrary/originals/0/IMG_0001.HEIC", Array("foto".utf8))
        let l = try Pianificatore.pianifica(cartella: libreria.url, opzioni: opzioni())
        XCTAssertEqual(l.riconoscimento.tipo, .iCloudFoto)
        XCTAssertEqual(l.riconoscimento.formaICloud, .libreriaFoto)
        XCTAssertFalse(Pianificatore.siRiordina(l.riconoscimento))
        XCTAssertFalse(l.pronto)
        XCTAssertTrue(l.file.isEmpty)
        XCTAssertEqual(Pianificatore.codiceDiUscita(l), 3)
        XCTAssertTrue(Anteprima.testo(l).contains("esporta"))

        let icloud = try piano("icloud")
        XCTAssertTrue(Pianificatore.siRiordina(icloud.riconoscimento))
        XCTAssertTrue(icloud.pronto)
        XCTAssertEqual(Pianificatore.codiceDiUscita(icloud), 0)

        let misto = try piano("")
        XCTAssertFalse(misto.pronto)
        XCTAssertEqual(Pianificatore.codiceDiUscita(misto), 2)

        let vuota = try CartellaProva()
        let p = try Pianificatore.pianifica(cartella: vuota.url)
        XCTAssertFalse(p.pronto)
        XCTAssertEqual(Pianificatore.codiceDiUscita(p), 3)
        XCTAssertThrowsError(try Pianificatore.pianifica(cartella: vuota.url.appendingPathComponent("non-esiste")))
    }

    /// La promessa del passo 2: dopo il piano il backup e la destinazione sono identici, byte per byte.
    func testSoloLettura() throws {
        let base = try ArchivioFinto.condiviso.cartella()
        let prova = try CartellaProva()
        try prova.scrivi("destinazione/gia-qui.txt", Array("non toccare".utf8))
        let destinazione = prova.url.appendingPathComponent("destinazione")
        let nuova = prova.url.appendingPathComponent("nuova")
        let primaBackup = try ArchivioFintoTests.impronta(base)
        let primaDest = try ArchivioFintoTests.impronta(prova.url)
        XCTAssertGreaterThan(primaBackup.count, 70)

        for sotto in ["takeout", "takeout-estratto", "icloud", "icloud-estratto", "icloudpd", ""] {
            for d in [destinazione, nuova, base.appendingPathComponent("takeout/dentro")] {
                var o = opzioni()
                o.destinazione = d
                let p = try Pianificatore.pianifica(cartella: sotto.isEmpty ? base : base.appendingPathComponent(sotto), opzioni: o)
                _ = Anteprima.testo(p)
                _ = try JSONEncoder().encode(p)
            }
        }
        XCTAssertEqual(try ArchivioFintoTests.impronta(base), primaBackup)
        XCTAssertEqual(try ArchivioFintoTests.impronta(prova.url), primaDest)
        XCTAssertFalse(FileManager.default.fileExists(atPath: nuova.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: base.appendingPathComponent("takeout/dentro").path))
    }

    // MARK: - anteprima in parole

    func testAnteprimaInParole() throws {
        let p = try piano()
        let t = Anteprima.testo(p)
        XCTAssertTrue(t.hasPrefix("Anteprima del riordino\n"))
        XCTAssertTrue(t.contains("Come diventerebbe\n  Foto/  — 54 file"))
        XCTAssertTrue(t.contains("Senza mese/  — 1 file"), t)
        XCTAssertTrue(t.contains("    Album/  — 3 collegamenti"))
        XCTAssertTrue(t.contains("Posta/indice.csv"))
        XCTAssertTrue(t.contains("Nel backup: 74 file, 71 KB una volta estratti."))
        XCTAssertTrue(t.contains("I conti tornano: ogni file del backup ha uno e un solo posto."))
        XCTAssertTrue(t.hasSuffix("Questa è solo un'anteprima: non ho scritto, spostato o cancellato nulla, né nel backup né nella destinazione.\n"))
        // un riassunto, non l'elenco di tutti i file
        XCTAssertLessThan(t.split(separator: "\n").count, 150)
        XCTAssertFalse(t.contains("IMG_0030.JPG"), "le cartelle oltre il terzo livello non si aprono")
    }

    /// Molte cartelle per data: si mostrano le prime e le ultime, quelle in mezzo in una riga.
    func testAnteprimaRiassumeLeCartelleTante() throws {
        var voci: [VocePiano] = []
        for anno in 2001...2020 {
            voci.append(VocePiano(n: voci.count + 1, da: "x\(anno).jpg", dim: 10, crc: nil, categoria: .foto, destino: .sistemato,
                                  azione: .estrai, a: "Foto/\(anno)/x\(anno).jpg", motivo: "prova", data: nil, doppioneDi: nil,
                                  sha256: nil, nomeCambiato: nil))
        }
        let radice = Anteprima.costruisci(PianoDiProva.con(voci))
        let righe = Anteprima.righeDi(radice.figli["Foto"]!, livello: 1)
        XCTAssertTrue(righe.contains { $0.contains("2001/") })
        XCTAssertTrue(righe.contains { $0.contains("2020/") })
        XCTAssertFalse(righe.contains { $0.contains("2010/") })
        XCTAssertTrue(righe.contains { $0.contains("… 16 altre cartelle (16 file)") })
    }

    /// Il controllo fermato prima di cominciare: niente piano, e nessun file letto per i doppioni.
    func testFermaLaLetturaDeiDoppioni() throws {
        var o = opzioni()
        let controllo = ControlloPiano()
        controllo.ferma()
        XCTAssertTrue(controllo.fermatoChiesto)
        o.controllo = controllo
        XCTAssertThrowsError(try Pianificatore.pianifica(cartella: cartella("takeout"), opzioni: o)) { errore in
            XCTAssertTrue(errore is PianoFermato, "\(errore)")
        }
    }

    /// Mentre cerca i doppioni, l'avanzamento non supera mai il totale da leggere (e arriva a qualcosa se ci sono doppioni).
    func testAvanzamentoDellaLetturaNonSuperaIlTotale() throws {
        final class Raccolta: @unchecked Sendable {
            var coppie: [(UInt64, UInt64)] = []
        }
        let raccolta = Raccolta()
        var o = opzioni()
        o.controllo = ControlloPiano(intervallo: 0) { letti, daLeggere in raccolta.coppie.append((letti, daLeggere)) }
        _ = try Pianificatore.pianifica(cartella: cartella("takeout"), opzioni: o)
        XCTAssertFalse(raccolta.coppie.isEmpty, "l'archivio finto ha doppioni: deve arrivare un avanzamento")
        for (letti, daLeggere) in raccolta.coppie {
            XCTAssertLessThanOrEqual(letti, daLeggere)
        }
    }
}

/// Un piano minimo per provare l'anteprima senza archivio.
enum PianoDiProva {
    static func con(_ voci: [VocePiano]) -> Piano {
        Piano(sorgente: "/prova", riconoscimento: Riconoscimento(tipo: .googleTakeout, formaICloud: nil, segnali: [], spiegazione: ""),
              pronto: true, spiegazione: "", opzioni: OpzioniRegistrate(schemaFoto: .annoMese, fusoOrario: "UTC", nomiCompatibili: false,
                                                                         regoleContesto: []),
              file: voci, viste: [], daProdurre: [], conti: Conti(), destinazione: nil,
              spazio: Spazio(daScrivere: 0, margine: 0, necessario: 0, necessarioConCloni: nil, libero: nil, basta: nil, spiegazione: ""),
              problemi: [])
    }
}
