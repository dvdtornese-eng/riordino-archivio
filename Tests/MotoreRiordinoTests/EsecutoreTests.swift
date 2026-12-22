// EsecutoreTests.swift
// Prove dell'Esecutore (passo 3: copia nuova, registro, verifica) sull'archivio finto di prove/crea-archivio-finto.py:
// tutti i file copiati e verificati con la SHA-256 della sorgente, il backup identico prima e dopo, mai sopra un file
// che c'è già, ripresa dopo un'interruzione (a metà file e dopo il nome finale), registro ben fatto, Viste.html con
// collegamenti validi, conti che tornano, stessi nomi a ogni copia, destinazioni rifiutate senza scrivere nulla.

import XCTest
@testable import MotoreRiordino
#if canImport(Glibc)
import Glibc
#elseif canImport(Darwin)
import Darwin
#endif

final class EsecutoreTests: XCTestCase {

    // MARK: - aiuti

    private func sorgente(_ sotto: String) throws -> URL {
        try ArchivioFinto.condiviso.cartella().appendingPathComponent(sotto)
    }

    /// Opzioni fisse (fuso di Roma, niente margine: le prove non dipendono dal disco del computer).
    private func opzioni(_ dest: URL, schema: SchemaFoto = .annoMese) -> OpzioniEsecuzione {
        var p = OpzioniPiano()
        p.fusoOrario = TimeZone(identifier: "Europe/Rome")!
        p.schemaFoto = schema
        p.destinazione = dest
        var o = OpzioniEsecuzione(piano: p)
        o.margine = 0
        // Le prove contano i file come su un disco senza cloni (Linux, exFAT): sul Mac con APFS
        // le viste diventerebbero cloni e i conti cambierebbero. I cloni hanno la loro prova.
        o.tentaCloni = false
        return o
    }

    #if os(macOS)
    /// Sul Mac, su APFS (la cartella temporanea del Mac lo è), ogni vista è un clone uguale al file vero.
    func testSuAPFSLeVisteSonoCloni() throws {
        let c = try CartellaProva()
        let dest = c.url.appendingPathComponent("R")
        var o = opzioni(dest)
        o.tentaCloni = nil
        let r = try copia("takeout", o)
        XCTAssertEqual(r.stato, .completa, r.spiegazione)
        let p = try piano("takeout", dest)
        let albero = try Self.albero(dest)
        for v in p.viste {
            let percorso = Percorsi.nfc(v.a)
            XCTAssertNotNil(albero[percorso], "clone mancante: \(v.a)")
        }
        XCTAssertEqual(r.conti?.visteClonate, p.viste.count)
        XCTAssertEqual(r.conti?.visteDaControllare, 0)
    }
    #endif

    private func copia(_ sotto: String, _ o: OpzioniEsecuzione) throws -> RapportoCopia {
        try Esecutore.copia(cartella: sorgente(sotto), opzioni: o)
    }

    private func piano(_ sotto: String, _ dest: URL) throws -> Piano {
        try Pianificatore.pianifica(cartella: sorgente(sotto), opzioni: opzioni(dest).piano)
    }

    static func sha(_ byte: [UInt8]) -> String {
        var s = SHA256()
        s.aggiungi(byte)
        return SHA256.esadecimale(impronta: s.fine())
    }

    static func sha(file url: URL) throws -> String { sha([UInt8](try Data(contentsOf: url))) }

    /// Ogni file del risultato (fuori da .riordino): percorso → SHA-256 (e, se chiesto, la data di modifica).
    /// Senza «RAPPORTO.html», che il programma riscrive a ogni giro e non è un file del piano: ha le sue prove
    /// (RapportoHTMLTests).
    static func albero(_ cartella: URL, date: Bool = false) throws -> [String: String] {
        var r: [String: String] = [:]
        guard let giro = FileManager.default.enumerator(atPath: cartella.path) else { return r }
        while let relativo = giro.nextObject() as? String {
            if relativo == Recinto.cartellaLavoro { giro.skipDescendants(); continue }
            if relativo == RapportoHTML.nomeFile { continue }
            guard (giro.fileAttributes?[.type] as? FileAttributeType) == .typeRegular else { continue }
            let url = cartella.appendingPathComponent(relativo)
            var valore = try sha(file: url)
            if date, relativo != NomiRisultato.indiceViste, let m = modifica(url.path) { valore += " \(m.secondi).\(m.nano)" }
            r[Percorsi.nfc(relativo)] = valore
        }
        return r
    }

    static func modifica(_ percorso: String) -> Istante? { Esecutore.istanteFile(percorso) }

    static func inode(_ percorso: String) -> UInt64? {
        var st = stat()
        guard lstat(percorso, &st) == 0 else { return nil }
        return UInt64(st.st_ino)
    }

    static func righe(_ dest: URL) throws -> [RigaRegistro] {
        let dati = try Data(contentsOf: dest.appendingPathComponent(".riordino/registro.jsonl"))
        let l = LetturaRegistro(dati: dati)
        XCTAssertEqual(l.illeggibili, 0)
        return l.righe
    }

    // MARK: - copia completa

    func testCopiaTakeoutCompletaEVerificata() throws {
        let c = try CartellaProva()
        let dest = c.url.appendingPathComponent("Risultato")
        let r = try copia("takeout", opzioni(dest))
        XCTAssertEqual(r.stato, .completa, r.spiegazione)
        XCTAssertEqual(r.codice, 0)
        XCTAssertFalse(r.ripresa)
        XCTAssertEqual(r.scrittiInQuestoGiro.file, 71)
        XCTAssertEqual(r.file.count, 74)
        XCTAssertEqual(r.file.filter { $0.esito == .scritto }.count, 71)
        XCTAssertEqual(r.file.filter { $0.esito == .doppione }.count, 3)
        XCTAssertTrue(r.fileEstranei.isEmpty, "\(r.fileEstranei)")
        XCTAssertTrue(r.temporaneiRimasti.isEmpty)
        XCTAssertEqual(r.indiceViste, NomiRisultato.indiceViste)
        XCTAssertNotNil(r.rinomina)

        // ogni file del piano è nel risultato, uguale all'originale (SHA-256 e CRC dello zip)
        let p = try piano("takeout", dest)
        let inventario = try Inventario.crea(cartella: sorgente("takeout"))
        let lettore = LettoreContenuti(inventario)
        var fuso = Calendar(identifier: .gregorian)
        fuso.timeZone = TimeZone(identifier: "Europe/Rome")!
        for v in p.file {
            guard let a = v.a else { continue }
            let url = dest.appendingPathComponent(a)
            let scritto = [UInt8](try Data(contentsOf: url))
            let originale = try lettore.leggi(inventario.elementi[v.n - 1])
            XCTAssertEqual(Self.sha(scritto), Self.sha(originale), a)
            XCTAssertEqual(UInt64(scritto.count), v.dim, a)
            var crc = CalcoloCRC()
            crc.aggiungi(scritto)
            XCTAssertEqual(String(format: "%08x", crc.valore), v.crc, a)
            XCTAssertEqual(r.file[v.n - 1].sha256, Self.sha(scritto))
            // la data di modifica è quella scritta nello zip (ora MS-DOS), letta nel fuso del piano
            let m = try XCTUnwrap(Self.modifica(url.path), a)
            let e = inventario.elementi[v.n - 1]
            if let voce = e.voce, voce.modificaUnix == nil {
                XCTAssertEqual(m, Esecutore.istanteDOS(data: voce.dataDOS, ora: voce.oraDOS, fuso: fuso.timeZone), a)
                let data = Date(timeIntervalSince1970: TimeInterval(m.secondi))
                XCTAssertEqual(fuso.component(.hour, from: data), Int(voce.oraDOS >> 11), a)
                XCTAssertEqual(fuso.component(.minute, from: data), Int((voce.oraDOS >> 5) & 0x3F), a)
            }
        }
        // nient'altro nel risultato: i file del piano, Viste.html (le viste non si copiano) e i 10 file della posta
        // (indice, 8 allegati, Da controllare.mbox)
        let albero = try Self.albero(dest)
        XCTAssertEqual(albero.count, 82)
        XCTAssertNotNil(albero["Posta/indice.csv"])
        XCTAssertNotNil(albero[NomiRisultato.indiceViste])
        for v in p.viste { XCTAssertNil(albero[Percorsi.nfc(v.a)], "vista copiata: \(v.a)") }
        // il rapporto è in .riordino, in JSON e in parole
        let lavoro = dest.appendingPathComponent(".riordino")
        let salvato = try JSONDecoder().decode(RapportoCopia.self, from: Data(contentsOf: lavoro.appendingPathComponent("rapporto.json")))
        XCTAssertEqual(salvato.stato, .completa)
        let testo = try String(contentsOf: lavoro.appendingPathComponent("rapporto.txt"), encoding: .utf8)
        XCTAssertTrue(testo.contains("I conti tornano"))
        XCTAssertTrue(testo.contains("Nel backup non è stato scritto"))
        XCTAssertNotNil(Esecutore.esecuzioneIniziata(destinazione: dest))
    }

    func testCopiaCartellaGiaEstratta() throws {
        let c = try CartellaProva()
        let dest = c.url.appendingPathComponent("Risultato")
        let r = try copia("takeout-estratto", opzioni(dest))
        XCTAssertEqual(r.stato, .completa, r.spiegazione)
        let p = try piano("takeout-estratto", dest)
        let base = try sorgente("takeout-estratto")
        var scritti = 0
        for v in p.file {
            guard let a = v.a else { continue }
            XCTAssertEqual(v.azione, .copia)
            let origine = base.appendingPathComponent(v.da)
            let url = dest.appendingPathComponent(a)
            XCTAssertEqual(try Self.sha(file: url), try Self.sha(file: origine), a)
            // la data di modifica dell'originale resta, al nanosecondo
            XCTAssertEqual(Self.modifica(url.path), Self.modifica(origine.path), a)
            scritti += 1
        }
        XCTAssertEqual(scritti, 66)
        XCTAssertEqual(r.conti?.dopo.file, 66)
    }

    func testIlBackupNonCambia() throws {
        let base = try ArchivioFinto.condiviso.cartella()
        let prima = try ArchivioFintoTests.impronta(base)
        let c = try CartellaProva()
        _ = try copia("takeout", opzioni(c.url.appendingPathComponent("uno")))
        _ = try copia("takeout-estratto", opzioni(c.url.appendingPathComponent("due")))
        var interrotta = opzioni(c.url.appendingPathComponent("tre"))
        interrotta.interruzione = Interruzione(dopoFile: 5)
        XCTAssertThrowsError(try copia("takeout", interrotta))
        _ = try copia("takeout", opzioni(c.url.appendingPathComponent("tre")))
        XCTAssertEqual(prima, try ArchivioFintoTests.impronta(base))
    }

    func testContiTornano() throws {
        let c = try CartellaProva()
        let r = try copia("takeout", opzioni(c.url.appendingPathComponent("R")))
        let conti = try XCTUnwrap(r.conti)
        XCTAssertTrue(conti.tornano)
        let p = try piano("takeout", c.url.appendingPathComponent("R"))
        XCTAssertEqual(conti.prima.file, 74)
        XCTAssertEqual(conti.prima.byte, p.conti.nelBackup.byte)
        XCTAssertEqual(conti.perEsito.values.reduce(0) { $0 + $1.file }, 74)
        XCTAssertEqual(conti.dopo.byte, p.conti.daScrivere.byte)
        XCTAssertEqual(conti.dopo.file, p.conti.daScrivere.file)
        XCTAssertEqual(conti.perEsito["doppione"]?.byte, p.conti.risparmiatiDoppioni.byte)
        // ogni differenza ha il suo numero e insieme spiegano tutto
        let spiegati = Int64(conti.primaSuDisco) - conti.differenze.reduce(Int64(0)) { $0 + $1.byte }
        XCTAssertEqual(spiegati, Int64(conti.dopo.byte))
        XCTAssertEqual(conti.viste, p.viste.count)
        XCTAssertEqual(conti.visteNellIndice, p.viste.count)
        XCTAssertEqual(conti.visteDaControllare, 0)
        // ogni file ha uno e un solo esito
        XCTAssertEqual(Set(r.file.map(\.n)), Set(1...74))
    }

    // MARK: - registro

    func testRegistroBenFatto() throws {
        let c = try CartellaProva()
        let dest = c.url.appendingPathComponent("R")
        let r = try copia("takeout", opzioni(dest))
        let dati = try Data(contentsOf: dest.appendingPathComponent(".riordino/registro.jsonl"))
        let testo = String(decoding: dati, as: UTF8.self)
        XCTAssertTrue(testo.hasSuffix("\n"))
        let codificatore = JSONEncoder()
        codificatore.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let ore = ISO8601DateFormatter()
        var righe: [RigaRegistro] = []
        for riga in testo.split(separator: "\n") {
            let r = try JSONDecoder().decode(RigaRegistro.self, from: Data(riga.utf8))
            // forma unica: chiavi in ordine alfabetico, niente spazi
            XCTAssertEqual(String(decoding: try codificatore.encode(r), as: UTF8.self), String(riga))
            XCTAssertNotNil(ore.date(from: r.t), r.t)
            righe.append(r)
        }
        XCTAssertEqual(righe.first?.fase, .avvio)
        XCTAssertEqual(righe.first?.esecuzione, r.esecuzione)
        XCTAssertEqual(righe.last?.fase, .fine)
        XCTAssertEqual(righe.last?.motivo, "completa")
        XCTAssertEqual(r.righeRegistro, righe.count - 1)   // il rapporto è scritto prima della riga «fine»
        // per ogni file: intento → fatto → verificato, una volta sola, con i dati del piano
        let p = try piano("takeout", dest)
        for v in p.file where v.a != nil {
            let mie = righe.enumerated().filter { $0.element.n == v.n }
            XCTAssertEqual(mie.map(\.element.fase), [.intento, .fatto, .verificato], "file \(v.n)")
            let intento = mie[0].element
            XCTAssertEqual(intento.a, v.a)
            XCTAssertEqual(intento.da, v.da)
            XCTAssertEqual(intento.dim, v.dim)
            XCTAssertEqual(intento.crc, v.crc)
            XCTAssertEqual(intento.azione, "estrai")
            XCTAssertEqual(intento.parte, ".riordino-parte-f\(v.n)")
            XCTAssertEqual(mie[1].element.sha256, mie[2].element.sha256)
        }
        // i doppioni e i file illeggibili non hanno righe
        for v in p.file where v.a == nil { XCTAssertFalse(righe.contains { $0.n == v.n }) }
        // Viste.html: prodotto con le stesse tre fasi
        XCTAssertEqual(righe.filter { $0.produci == NomiRisultato.indiceViste }.map(\.fase), [.intento, .fatto, .verificato])
        // ordine di lavoro (§ 10): i dati delle foto prima delle foto
        let ordine = righe.filter { $0.fase == .intento && $0.n != nil }.map { p.file[$0.n! - 1].categoria }
        let primaFoto = try XCTUnwrap(ordine.firstIndex { $0 == .foto || $0 == .video })
        XCTAssertFalse(ordine[primaFoto...].contains(.datiFoto))
    }

    // MARK: - ripresa

    func testRipresaDopoInterruzioneAMetaFile() throws {
        let c = try CartellaProva()
        let intera = c.url.appendingPathComponent("intera")
        _ = try copia("takeout", opzioni(intera))
        let dest = c.url.appendingPathComponent("interrotta")
        var o = opzioni(dest)
        o.interruzione = Interruzione(dopoFile: 10, punto: .aMetaFile)
        XCTAssertThrowsError(try copia("takeout", o)) { XCTAssertTrue($0 is InterruzioneSimulata) }

        // sul disco: 10 file verificati, un «intento» senza «fatto» e il suo temporaneo mezzo scritto
        let righe = try Self.righe(dest)
        let verificati = righe.filter { $0.fase == .verificato && $0.n != nil }.compactMap(\.n)
        XCTAssertEqual(verificati.count, 10)
        let ultimo = try XCTUnwrap(righe.last)
        XCTAssertEqual(ultimo.fase, .intento)
        let a = try XCTUnwrap(ultimo.a)
        let temporaneo = dest.appendingPathComponent(Percorsi.cartella(a)).appendingPathComponent(try XCTUnwrap(ultimo.parte))
        XCTAssertTrue(FileManager.default.fileExists(atPath: temporaneo.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: dest.appendingPathComponent(a).path))
        let p = try piano("takeout", dest)
        let inode = Dictionary(uniqueKeysWithValues: verificati.map { n in
            (n, Self.inode(dest.appendingPathComponent(p.file[n - 1].a!).path))
        })

        // ripresa: senza interruzione
        let r = try copia("takeout", opzioni(dest))
        XCTAssertEqual(r.stato, .completa, r.spiegazione)
        XCTAssertTrue(r.ripresa)
        XCTAssertEqual(r.giri, 2)
        XCTAssertEqual(r.scrittiInQuestoGiro.file, 61)
        XCTAssertFalse(FileManager.default.fileExists(atPath: temporaneo.path))
        XCTAssertTrue(r.temporaneiRimasti.isEmpty)
        // i file già verificati non si riscrivono: stesso file sul disco, un solo «intento»
        let dopo = try Self.righe(dest)
        for n in verificati {
            XCTAssertEqual(Self.inode(dest.appendingPathComponent(p.file[n - 1].a!).path), inode[n]!)
            XCTAssertEqual(dopo.filter { $0.n == n && $0.fase == .intento }.count, 1)
        }
        // quello interrotto si è rifatto da capo
        XCTAssertEqual(dopo.filter { $0.n == ultimo.n && $0.fase == .intento }.count, 2)
        // il risultato è identico a quello di una copia senza interruzioni (contenuto e date)
        XCTAssertEqual(try Self.albero(dest, date: true), try Self.albero(intera, date: true))
    }

    func testRipresaDopoIlNomeFinale() throws {
        let c = try CartellaProva()
        let dest = c.url.appendingPathComponent("R")
        var o = opzioni(dest)
        o.interruzione = Interruzione(dopoFile: 7, punto: .dopoIlNomeFinale)
        XCTAssertThrowsError(try copia("takeout", o))
        let ultimo = try XCTUnwrap(try Self.righe(dest).last)
        XCTAssertEqual(ultimo.fase, .intento)
        let n = try XCTUnwrap(ultimo.n)
        // il file ha già il suo nome, intero, ma il registro non lo sa
        let url = dest.appendingPathComponent(try XCTUnwrap(ultimo.a))
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        let inodePrima = Self.inode(url.path)

        let r = try copia("takeout", opzioni(dest))
        XCTAssertEqual(r.stato, .completa, r.spiegazione)
        XCTAssertEqual(r.file[n - 1].ripreso, true)
        XCTAssertEqual(Self.inode(url.path), inodePrima)   // riconosciuto e verificato, non riscritto
        let mie = try Self.righe(dest).filter { $0.n == n }
        XCTAssertEqual(mie.map(\.fase), [.intento, .fatto, .verificato])
        XCTAssertNotNil(mie[1].motivo)
    }

    func testInterruzioniRipetute() throws {
        let c = try CartellaProva()
        let intera = c.url.appendingPathComponent("intera")
        _ = try copia("takeout", opzioni(intera))
        let dest = c.url.appendingPathComponent("a-pezzi")
        var giri = 0
        var finito = false
        while !finito && giri < 60 {
            giri += 1
            var o = opzioni(dest)
            o.interruzione = Interruzione(dopoFile: 3, punto: giri % 2 == 0 ? .dopoIlNomeFinale : .aMetaFile)
            do {
                let r = try copia("takeout", o)
                XCTAssertEqual(r.stato, .completa)
                finito = true
            } catch is InterruzioneSimulata {
                continue
            }
        }
        XCTAssertTrue(finito)
        XCTAssertGreaterThan(giri, 10)
        XCTAssertEqual(try Self.albero(dest, date: true), try Self.albero(intera, date: true))
    }

    func testRigaTagliataNelRegistro() throws {
        let c = try CartellaProva()
        let dest = c.url.appendingPathComponent("R")
        var o = opzioni(dest)
        o.interruzione = Interruzione(dopoFile: 4)
        XCTAssertThrowsError(try copia("takeout", o))
        // la corrente è mancata mentre si scriveva una riga: metà riga in fondo al registro
        let h = try FileHandle(forWritingTo: dest.appendingPathComponent(".riordino/registro.jsonl"))
        try h.seekToEnd()
        try h.write(contentsOf: Data("{\"fase\":\"fat".utf8))
        try h.close()
        let r = try copia("takeout", opzioni(dest))
        XCTAssertEqual(r.stato, .completa, r.spiegazione)
        XCTAssertEqual(r.righeIlleggibili, 1)
        // le righe nuove sono intere: dopo quella tagliata si legge tutto
        let l = LetturaRegistro(dati: try Data(contentsOf: dest.appendingPathComponent(".riordino/registro.jsonl")))
        XCTAssertEqual(l.illeggibili, 1)
        XCTAssertEqual(l.righe.last?.fase, .fine)
    }

    func testRilanciareUnaCopiaFinitaNonRiscriveNulla() throws {
        let c = try CartellaProva()
        let dest = c.url.appendingPathComponent("R")
        _ = try copia("takeout", opzioni(dest))
        let prima = try Self.albero(dest, date: true)
        let r = try copia("takeout", opzioni(dest))
        XCTAssertEqual(r.stato, .completa)
        XCTAssertEqual(r.scrittiInQuestoGiro.file, 0)
        XCTAssertEqual(try Self.albero(dest, date: true), prima)
        // 71 file, Viste.html e i 10 file della posta, una volta; l'indice della posta e «Da controllare.mbox» hanno
        // una seconda riga «intento», con l'impronta, prima di prendere il loro nome
        XCTAssertEqual(try Self.righe(dest).filter { $0.fase == .intento }.count, 84)
    }

    // MARK: - mai sopra un altro file

    func testNonSovrascriveUnFileMessoDaAltri() throws {
        let c = try CartellaProva()
        let dest = c.url.appendingPathComponent("R")
        var o = opzioni(dest)
        o.interruzione = Interruzione(dopoFile: 5)
        XCTAssertThrowsError(try copia("takeout", o))
        // qualcuno mette un file proprio dove il piano metterà l'ultima foto
        let p = try piano("takeout", dest)
        let bersaglio = try XCTUnwrap(p.file.last { $0.a != nil && $0.categoria == .foto })
        let url = dest.appendingPathComponent(bersaglio.a!)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("non toccare".utf8).write(to: url)

        for _ in 0..<2 {
            let r = try copia("takeout", opzioni(dest))
            XCTAssertEqual(r.stato, .daControllare)
            XCTAssertEqual(r.codice, 7)
            let esito = r.file[bersaglio.n - 1]
            XCTAssertEqual(esito.esito, .daControllare)
            XCTAssertTrue(esito.motivo?.contains("non lo sovrascrivo") == true, esito.motivo ?? "")
            XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "non toccare")
            XCTAssertTrue(r.conti?.tornano == true)
            XCTAssertEqual(r.file.filter { $0.esito == .scritto }.count, 70)
        }
    }

    func testFileCambiatoNelRisultatoNonSiRiscrive() throws {
        let c = try CartellaProva()
        let dest = c.url.appendingPathComponent("R")
        _ = try copia("takeout", opzioni(dest))
        let p = try piano("takeout", dest)
        let v = try XCTUnwrap(p.file.first { $0.a != nil && $0.categoria == .foto })
        let url = dest.appendingPathComponent(v.a!)
        let h = try FileHandle(forWritingTo: url)
        try h.seekToEnd()
        try h.write(contentsOf: Data([1, 2, 3]))
        try h.close()
        let cambiato = try Self.sha(file: url)
        for _ in 0..<2 {
            let r = try copia("takeout", opzioni(dest))
            XCTAssertEqual(r.codice, 7)
            XCTAssertEqual(r.file[v.n - 1].esito, .daControllare)
            XCTAssertEqual(try Self.sha(file: url), cambiato)
        }
    }

    // MARK: - viste

    func testVisteHTMLConCollegamentiValidi() throws {
        let c = try CartellaProva()
        let dest = c.url.appendingPathComponent("R")
        _ = try copia("takeout", opzioni(dest))
        let p = try piano("takeout", dest)
        XCTAssertFalse(p.viste.isEmpty)
        let html = try String(contentsOf: dest.appendingPathComponent(NomiRisultato.indiceViste), encoding: .utf8)
        XCTAssertTrue(html.hasPrefix("<!DOCTYPE html>"))
        XCTAssertTrue(html.contains("<html lang=\"it\">"))
        XCTAssertTrue(html.contains("<meta charset=\"utf-8\">"))
        XCTAssertFalse(html.contains("<script"))
        XCTAssertFalse(html.contains(dest.path))   // niente percorsi assoluti
        let modello = try NSRegularExpression(pattern: "<li data-vista=\"(\\d+)\" data-di=\"(\\d+)\"><a href=\"([^\"]+)\">")
        let trovate = modello.matches(in: html, range: NSRange(html.startIndex..., in: html))
        XCTAssertEqual(trovate.count, p.viste.count)
        var viste = Set<Int>()
        for t in trovate {
            let n = Int(html[Range(t.range(at: 1), in: html)!])!
            let di = Int(html[Range(t.range(at: 2), in: html)!])!
            let href = String(html[Range(t.range(at: 3), in: html)!])
            viste.insert(n)
            XCTAssertTrue(href.hasPrefix("./"))
            XCTAssertFalse(href.contains(" "))
            let vista = p.viste[n - 1]
            XCTAssertEqual(vista.di, di)
            let relativo = try XCTUnwrap(String(href.dropFirst(2)).removingPercentEncoding)
            XCTAssertEqual(relativo, p.file[di - 1].a)
            // il collegamento porta a un file vero del risultato
            let url = URL(string: href, relativeTo: dest.appendingPathComponent(NomiRisultato.indiceViste))!
            XCTAssertTrue(FileManager.default.fileExists(atPath: url.path), href)
        }
        XCTAssertEqual(viste, Set(p.viste.map(\.n)))
        // un nome con accenti, spazi e «:?» si codifica e si ritrova
        XCTAssertEqual(IndiceViste.collegamento("Foto/2022/Caffè al bar.jpg"), "./Foto/2022/Caff%C3%A8%20al%20bar.jpg")
        XCTAssertEqual(IndiceViste.collegamento("Documenti/Domande: chi? cosa?.txt"),
                       "./Documenti/Domande%3A%20chi%3F%20cosa%3F.txt")
        XCTAssertEqual(IndiceViste.testo("<a & \"b\">"), "&lt;a &amp; &quot;b&quot;&gt;")
    }

    func testSenzaCloniLeVisteRestanoNellIndice() throws {
        // si chiede di provare i cloni: dove il disco non li sa fare (qui sempre, fuori dal Mac) si ripiega sull'indice
        let c = try CartellaProva()
        let dest = c.url.appendingPathComponent("R")
        var o = opzioni(dest)
        o.tentaCloni = true
        let r = try copia("takeout", o)
        #if os(macOS)
        XCTAssertNotEqual(r.stato, .rifiutata)
        #else
        XCTAssertEqual(r.stato, .completa, r.spiegazione)
        XCTAssertEqual(r.conti?.visteClonate, 0)
        XCTAssertEqual(r.conti?.visteNellIndice, r.viste.count)
        XCTAssertTrue(r.viste.allSatisfy { $0.aPosto && $0.modo == .indice })
        let errori = try Self.righe(dest).filter { $0.vista != nil }
        XCTAssertEqual(errori.map(\.fase), [.intento, .errore])   // un tentativo solo, poi basta
        XCTAssertEqual(try Self.albero(dest).count, 82)
        #endif
    }

    // MARK: - stessi nomi

    func testDueCopieUguali() throws {
        let c = try CartellaProva()
        let a = c.url.appendingPathComponent("a")
        let b = c.url.appendingPathComponent("b")
        _ = try copia("takeout", opzioni(a))
        _ = try copia("takeout", opzioni(b))
        XCTAssertEqual(try Self.albero(a, date: true), try Self.albero(b, date: true))
        XCTAssertEqual(try Self.sha(file: a.appendingPathComponent(NomiRisultato.indiceViste)),
                       try Self.sha(file: b.appendingPathComponent(NomiRisultato.indiceViste)))
        func traccia(_ d: URL) throws -> [String] {
            try Self.righe(d).map { "\($0.n ?? 0)|\($0.fase)|\($0.a ?? "")|\($0.sha256 ?? "")" }
        }
        XCTAssertEqual(try traccia(a), try traccia(b))
    }

    func testModiDiRinomina() throws {
        for modo in [ModoRinomina.collegamento, .controllo] {
            let c = try CartellaProva()
            let dest = c.url.appendingPathComponent("R")
            var o = opzioni(dest)
            o.modoRinomina = modo
            let r = try copia("takeout", o)
            XCTAssertEqual(r.stato, .completa, "\(modo): \(r.spiegazione)")
            XCTAssertEqual(r.rinomina, modo.rawValue)
            XCTAssertEqual(try Self.albero(dest).count, 82)
        }
    }

    // MARK: - destinazioni rifiutate (senza scrivere nulla)

    func testDestinazioneNonVuota() throws {
        let c = try CartellaProva()
        let dest = c.url.appendingPathComponent("R")
        try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)
        try Data("mio".utf8).write(to: dest.appendingPathComponent("lettera.txt"))
        let r = try copia("takeout", opzioni(dest))
        XCTAssertEqual(r.stato, .rifiutata)
        XCTAssertEqual(r.codice, 1)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dest.path), ["lettera.txt"])
    }

    func testDestinazioneDentroOIntornoAlBackup() throws {
        let base = try sorgente("takeout")
        let dentro = base.appendingPathComponent("Risultato")
        let r = try copia("takeout", opzioni(dentro))
        XCTAssertEqual(r.stato, .rifiutata)
        XCTAssertEqual(r.codice, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: dentro.path))
        // con «..»: è sempre dentro
        let giro = URL(fileURLWithPath: base.path + "/../takeout/Risultato2")
        XCTAssertEqual(try copia("takeout", opzioni(giro)).codice, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: base.appendingPathComponent("Risultato2").path))
        // la cartella che contiene il backup
        XCTAssertEqual(try copia("takeout", opzioni(base.deletingLastPathComponent())).codice, 1)
        // attraverso un collegamento simbolico che porta dentro il backup
        let c = try CartellaProva()
        let collegamento = c.url.appendingPathComponent("scorciatoia")
        try FileManager.default.createSymbolicLink(at: collegamento, withDestinationURL: base)
        XCTAssertEqual(try copia("takeout", opzioni(collegamento.appendingPathComponent("R"))).codice, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: base.appendingPathComponent("R").path))
    }

    func testSpazioCheNonBasta() throws {
        let c = try CartellaProva()
        let dest = c.url.appendingPathComponent("R")
        var o = opzioni(dest)
        o.margine = UInt64.max - 10
        let r = try copia("takeout", o)
        XCTAssertEqual(r.stato, .rifiutata)
        XCTAssertEqual(r.codice, 5)
        XCTAssertFalse(FileManager.default.fileExists(atPath: dest.path))
    }

    func testPianoDiversoNonSiMescola() throws {
        let c = try CartellaProva()
        let dest = c.url.appendingPathComponent("R")
        var o = opzioni(dest)
        o.interruzione = Interruzione(dopoFile: 3)
        XCTAssertThrowsError(try copia("takeout", o))
        let prima = try Self.albero(dest)
        let r = try copia("takeout", opzioni(dest, schema: .anno))
        XCTAssertEqual(r.stato, .rifiutata)
        XCTAssertEqual(r.codice, 1)
        XCTAssertEqual(try Self.albero(dest), prima)
        // e un altro backup nella stessa cartella nemmeno
        XCTAssertEqual(try copia("takeout-estratto", opzioni(dest)).codice, 1)
    }

    func testUnaCopiaAllaVolta() throws {
        let c = try CartellaProva()
        let dest = c.url.appendingPathComponent("R")
        let altra = try Recinto(destinazione: dest, sorgente: try sorgente("takeout"), crea: true)
        let blocco = try altra.blocca()
        XCTAssertTrue(blocco.attivo)
        let r = try copia("takeout", opzioni(dest))
        XCTAssertEqual(r.stato, .rifiutata)
        XCTAssertEqual(r.codice, 1)
        XCTAssertTrue(r.spiegazione.contains("Un'altra copia"))
        withExtendedLifetime(blocco) {}
    }

    func testBackupNonRiordinabili() throws {
        let c = try CartellaProva()
        // la libreria di Foto del Mac non si apre: codice 3 e nessun file scritto
        let libreria = try CartellaProva()
        try libreria.scrivi("Foto.photoslibrary/database/Photos.sqlite", Array("finta".utf8))
        XCTAssertEqual(try Esecutore.copia(cartella: libreria.url, opzioni: opzioni(c.url.appendingPathComponent("a"))).codice, 3)
        XCTAssertEqual(try copia("", opzioni(c.url.appendingPathComponent("b"))).codice, 2)   // Google + Apple insieme
        let vuota = try CartellaProva()
        let r = try Esecutore.copia(cartella: vuota.url, opzioni: opzioni(c.url.appendingPathComponent("c")))
        XCTAssertEqual(r.codice, 3)
        for nome in ["a", "b", "c"] {
            XCTAssertFalse(FileManager.default.fileExists(atPath: c.url.appendingPathComponent(nome).path))
        }
    }

    // MARK: - date

    func testDataDOS() throws {
        // 14 luglio 2019, 12:00:00 (ora di chi ha fatto lo zip): a Roma d'estate sono le 10:00 UTC
        let data = UInt16((2019 - 1980) << 9 | 7 << 5 | 14)
        let ora = UInt16(12 << 11)
        let i = try XCTUnwrap(Esecutore.istanteDOS(data: data, ora: ora, fuso: TimeZone(identifier: "Europe/Rome")!))
        XCTAssertEqual(i.secondi, 1_563_098_400)
        XCTAssertNil(Esecutore.istanteDOS(data: UInt16((2019 - 1980) << 9 | 2 << 5 | 31), ora: 0, fuso: .current))
        XCTAssertNil(Esecutore.istanteDOS(data: 0, ora: 0, fuso: .current))
    }
}
