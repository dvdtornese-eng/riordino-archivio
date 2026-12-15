// AnnullatoreTests.swift
// Prove dell'annullamento (passo 5: spec § 4.2, § 9.5, § 18 punto 5) sull'archivio finto di prove/crea-archivio-finto.py:
// dopo copia e annullamento la destinazione torna com'era (solo `.riordino/` con la storia), i file messi dall'utente
// restano, un file cambiato dopo la copia resta («da controllare»), una copia il cui originale è sparito o cambiato
// nel backup resta, si annulla anche una copia interrotta, un annullamento interrotto si riprende, l'anteprima non
// tocca nulla (nemmeno il registro), il backup non cambia mai, e un collegamento che porta fuori non si segue.

import XCTest
@testable import MotoreRiordino
#if canImport(Glibc)
import Glibc
#elseif canImport(Darwin)
import Darwin
#endif

final class AnnullatoreTests: XCTestCase {

    // MARK: - aiuti

    private func sorgente(_ sotto: String) throws -> URL {
        try ArchivioFinto.condiviso.cartella().appendingPathComponent(sotto)
    }

    /// Le stesse opzioni fisse delle prove dell'Esecutore (fuso di Roma, niente margine, niente cloni).
    private func opzioni(_ dest: URL) -> OpzioniEsecuzione {
        var p = OpzioniPiano()
        p.fusoOrario = TimeZone(identifier: "Europe/Rome")!
        p.destinazione = dest
        var o = OpzioniEsecuzione(piano: p)
        o.margine = 0
        o.tentaCloni = false
        return o
    }

    @discardableResult
    private func copia(_ cartella: URL, _ dest: URL, interruzione: Interruzione? = nil,
                       cloni: Bool = false) throws -> RapportoCopia {
        var o = opzioni(dest)
        o.interruzione = interruzione
        if cloni { o.tentaCloni = nil }
        return try Esecutore.copia(cartella: cartella, opzioni: o)
    }

    private func annulla(_ dest: URL, si: Bool, backup: URL? = nil, interruzione: Int? = nil) throws
        -> RapportoAnnullamento {
        var o = OpzioniAnnullamento()
        o.esegui = si
        o.backup = backup
        o.interruzione = interruzione
        return try Annullatore.annulla(destinazione: dest, opzioni: o)
    }

    /// TUTTO quello che c'è nella cartella, `.riordino/` compresa: percorso → tipo, SHA-256, data di modifica.
    static func tutto(_ cartella: URL) throws -> [String: String] {
        var r: [String: String] = [:]
        guard let giro = FileManager.default.enumerator(atPath: cartella.path) else { return r }
        while let relativo = giro.nextObject() as? String {
            let url = cartella.appendingPathComponent(relativo)
            var st = stat()
            XCTAssertEqual(lstat(url.path, &st), 0)
            let m = Esecutore.istanteFile(url.path).map { "\($0.secondi).\($0.nano)" } ?? "?"
            switch st.st_mode & S_IFMT {
            case S_IFREG: r[Percorsi.nfc(relativo)] = "file \(try EsecutoreTests.sha(file: url)) \(m)"
            case S_IFDIR: r[Percorsi.nfc(relativo)] = "cartella"
            case S_IFLNK: r[Percorsi.nfc(relativo)] = "collegamento " + (try FileManager.default.destinationOfSymbolicLink(atPath: url.path))
            default: r[Percorsi.nfc(relativo)] = "altro"
            }
        }
        return r
    }

    /// Cosa c'è nella cartella oltre a `.riordino/` (solo il primo livello).
    static func fuoriDaRiordino(_ cartella: URL) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: cartella.path).filter { $0 != Recinto.cartellaLavoro }.sorted()
    }

    /// I file scritti da una copia: percorso → voce del piano (solo quelli con un percorso e qualcosa da scrivere).
    private func scritti(_ cartella: URL, _ dest: URL) throws -> [VocePiano] {
        try Pianificatore.pianifica(cartella: cartella, opzioni: opzioni(dest).piano).file
            .filter { $0.a != nil && $0.azione != .nessuna }
    }

    /// Una copia privata di `takeout-estratto`, da poter cambiare senza toccare l'archivio finto condiviso.
    private func backupPrivato(_ c: CartellaProva) throws -> URL {
        let privato = c.url.appendingPathComponent("backup")
        try FileManager.default.copyItem(at: try sorgente("takeout-estratto"), to: privato)
        return privato
    }

    // MARK: - copia completa, poi annullamento

    func testCopiaEAnnullamentoRiportanoLaCartellaComEra() throws {
        let c = try CartellaProva()
        let dest = c.url.appendingPathComponent("Risultato")
        let base = try ArchivioFinto.condiviso.cartella()
        let backupPrima = try ArchivioFintoTests.impronta(base)
        let copiato = try copia(try sorgente("takeout"), dest)
        XCTAssertEqual(copiato.stato, .completa, copiato.spiegazione)
        let file = try scritti(try sorgente("takeout"), dest)
        // i file prodotti dal programma: Viste.html e i 10 della posta (indice, 8 allegati, Da controllare.mbox)
        let posta = try XCTUnwrap(copiato.posta)
        XCTAssertEqual(posta.prodotti.file, 10)
        let byteScritti = file.reduce(UInt64(0)) { $0 + $1.dim }
            + UInt64(try Data(contentsOf: dest.appendingPathComponent(NomiRisultato.indiceViste)).count)
            + posta.prodotti.byte
        XCTAssertEqual(file.count, 71)

        // 1. anteprima: conti giusti e NIENTE cambiato, nemmeno in .riordino
        let primaDellAnteprima = try Self.tutto(dest)
        let anteprima = try annulla(dest, si: false)
        XCTAssertEqual(anteprima.stato, .anteprima, anteprima.spiegazione)
        XCTAssertEqual(anteprima.codice, 0)
        XCTAssertEqual(anteprima.conti.conto(.daTogliere).file, 82)          // 71 file + Viste.html + 10 della posta
        XCTAssertEqual(anteprima.conti.conto(.daTogliere).byte, byteScritti)
        XCTAssertEqual(anteprima.conti.conto(.daControllare).file, 0)
        XCTAssertGreaterThan(anteprima.conti.cartelleDelProgramma, 0)
        XCTAssertTrue(anteprima.spiegazione.contains("non ho toccato nulla"), anteprima.spiegazione)
        XCTAssertEqual(try Self.tutto(dest), primaDellAnteprima)

        // 2. con --si: tolto tutto quello che ha scritto il programma, restano solo il registro e i rapporti
        let r = try annulla(dest, si: true)
        XCTAssertEqual(r.stato, .completo, r.spiegazione)
        XCTAssertEqual(r.codice, 0)
        XCTAssertEqual(r.conti.conto(.tolto).file, 82)
        XCTAssertEqual(r.conti.conto(.tolto).byte, byteScritti)
        XCTAssertEqual(r.conti.cartelleTolte, anteprima.conti.cartelleDelProgramma)
        XCTAssertTrue(r.cartelleRimaste.isEmpty, "\(r.cartelleRimaste)")
        XCTAssertTrue(r.fileEstranei.isEmpty, "\(r.fileEstranei)")
        XCTAssertEqual(r.giri, 1)
        XCTAssertEqual(try Self.fuoriDaRiordino(dest), [])
        // la storia resta: registro, rapporto della copia, rapporto dell'annullamento
        let lavoro = dest.appendingPathComponent(Recinto.cartellaLavoro)
        for nome in [Registro.nomeFile, "rapporto.json", "annullamento.json", "annullamento.txt", InfoEsecuzione.nomeFile] {
            XCTAssertTrue(FileManager.default.fileExists(atPath: lavoro.appendingPathComponent(nome).path), nome)
        }
        let salvato = try JSONDecoder().decode(RapportoAnnullamento.self,
                                               from: Data(contentsOf: lavoro.appendingPathComponent("annullamento.json")))
        XCTAssertEqual(salvato.stato, .completo)
        let testo = try String(contentsOf: lavoro.appendingPathComponent("annullamento.txt"), encoding: .utf8)
        XCTAssertTrue(testo.contains("Nel backup non è stato scritto"), testo)

        // 3. il registro: «annulla», per ogni file «togli» (prima) e «tolto» (dopo), «fine-annullamento»
        let righe = try EsecutoreTests.righe(dest)
        let inizio = try XCTUnwrap(righe.firstIndex { $0.fase == .annulla })
        XCTAssertEqual(righe.last?.fase, .fineAnnullamento)
        XCTAssertEqual(righe.last?.motivo, "completo")
        for v in file {
            let mie = righe[inizio...].filter { $0.n == v.n }
            XCTAssertEqual(mie.map(\.fase), [.togli, .tolto], v.a!)
            XCTAssertEqual(mie.first?.a, v.a)
        }
        let prodotti = Dictionary(grouping: righe[inizio...].filter { $0.produci != nil }, by: { $0.produci! })
        XCTAssertEqual(prodotti.count, 11)
        for (p, mie) in prodotti { XCTAssertEqual(mie.map(\.fase), [.togli, .tolto], p) }

        // 4. rilanciato: niente da fare, nulla cambia
        let dopo = try Self.tutto(dest)
        let ancora = try annulla(dest, si: false)
        XCTAssertEqual(ancora.codice, 0)
        XCTAssertEqual(ancora.conti.conto(.daTogliere).file, 0)
        XCTAssertEqual(ancora.conti.conto(.giaTolto).file, 82)
        XCTAssertTrue(ancora.spiegazione.contains("già stata annullata"), ancora.spiegazione)
        XCTAssertEqual(try Self.tutto(dest), dopo)
        let dinuovo = try annulla(dest, si: true)
        XCTAssertEqual(dinuovo.stato, .completo, dinuovo.spiegazione)
        XCTAssertEqual(dinuovo.conti.conto(.tolto).file, 0)
        XCTAssertEqual(dinuovo.conti.conto(.giaTolto).file, 82)
        XCTAssertEqual(dinuovo.giri, 2)
        XCTAssertEqual(try Self.fuoriDaRiordino(dest), [])

        // 5. il backup non è cambiato
        XCTAssertEqual(try ArchivioFintoTests.impronta(base), backupPrima)
    }

    func testCartellaGiaEstrattaEBackupIntatto() throws {
        let base = try ArchivioFinto.condiviso.cartella()
        let prima = try ArchivioFintoTests.impronta(base)
        let c = try CartellaProva()
        // destinazione che esisteva già, vuota
        let dest = c.url.appendingPathComponent("Vuota")
        try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: false)
        XCTAssertEqual(try copia(try sorgente("takeout-estratto"), dest).stato, .completa)
        let r = try annulla(dest, si: true)
        XCTAssertEqual(r.stato, .completo, r.spiegazione)
        XCTAssertEqual(r.conti.conto(.tolto).file, 77)                     // 66 file + Viste.html + 10 della posta
        XCTAssertEqual(try Self.fuoriDaRiordino(dest), [])
        XCTAssertTrue(FileManager.default.fileExists(atPath: dest.path))   // la cartella stessa resta
        XCTAssertEqual(try ArchivioFintoTests.impronta(base), prima)
    }

    // MARK: - quello che non è del programma resta

    func testIFileDellUtenteRestano() throws {
        let c = try CartellaProva()
        let dest = c.url.appendingPathComponent("R")
        try copia(try sorgente("takeout"), dest)
        let file = try scritti(try sorgente("takeout"), dest)
        // un file nella radice, uno dentro una cartella creata dal programma, e uno che si finge un temporaneo
        let cartellaDelProgramma = Percorsi.cartella(file[0].a!)
        let mio = dest.appendingPathComponent(cartellaDelProgramma).appendingPathComponent("mio.txt")
        try Data("mio".utf8).write(to: mio)
        try Data("appunti".utf8).write(to: dest.appendingPathComponent("appunti.txt"))
        let finto = dest.appendingPathComponent(cartellaDelProgramma).appendingPathComponent(".riordino-parte-mio")
        try Data("non è del programma".utf8).write(to: finto)

        let anteprima = try annulla(dest, si: false)
        XCTAssertEqual(anteprima.codice, 0)
        XCTAssertEqual(anteprima.fileEstranei.count, 3, "\(anteprima.fileEstranei)")
        let r = try annulla(dest, si: true)
        XCTAssertEqual(r.stato, .completo, r.spiegazione)
        XCTAssertEqual(r.codice, 0)
        XCTAssertEqual(r.conti.conto(.tolto).file, 82)
        XCTAssertEqual(Set(r.fileEstranei), Set(["appunti.txt", "\(cartellaDelProgramma)/mio.txt",
                                                 "\(cartellaDelProgramma)/.riordino-parte-mio"]))
        XCTAssertEqual(try String(contentsOf: mio, encoding: .utf8), "mio")
        XCTAssertEqual(try String(contentsOf: finto, encoding: .utf8), "non è del programma")
        XCTAssertEqual(try String(contentsOf: dest.appendingPathComponent("appunti.txt"), encoding: .utf8), "appunti")
        // la cartella con il file dell'utente resta (non è vuota), e con lei quelle sopra
        XCTAssertTrue(r.cartelleRimaste.contains(cartellaDelProgramma), "\(r.cartelleRimaste)")
        XCTAssertEqual(Set(try Self.fuoriDaRiordino(dest)), ["appunti.txt", Percorsi.componenti(cartellaDelProgramma)[0]])
        // nella cartella dell'utente non c'è più nessun file del programma
        let dentro = try FileManager.default.contentsOfDirectory(atPath: mio.deletingLastPathComponent().path)
        XCTAssertEqual(Set(dentro), ["mio.txt", ".riordino-parte-mio"])
        XCTAssertTrue(r.voci.allSatisfy { $0.esito == .tolto })
    }

    func testFileCambiatoDopoLaCopiaResta() throws {
        let c = try CartellaProva()
        let dest = c.url.appendingPathComponent("R")
        try copia(try sorgente("takeout"), dest)
        let file = try scritti(try sorgente("takeout"), dest).filter { $0.dim > 4 }
        // uno cambiato con la stessa dimensione, uno con dimensione diversa, uno sostituito da un altro file
        let stessa = dest.appendingPathComponent(file[0].a!)
        var byte = [UInt8](try Data(contentsOf: stessa))
        byte[byte.count / 2] ^= 0xFF
        try Data(byte).write(to: stessa)
        let diversa = dest.appendingPathComponent(file[1].a!)
        try Data("cambiato".utf8).write(to: diversa)
        let sostituito = dest.appendingPathComponent(file[2].a!)
        try FileManager.default.removeItem(at: sostituito)
        try Data(byteDiProva(Int(file[2].dim), seme: 99)).write(to: sostituito)

        // l'anteprima (controlli veloci) vede la dimensione diversa; la SHA-256 si rilegge solo con --si
        let anteprima = try annulla(dest, si: false)
        XCTAssertEqual(anteprima.codice, 7)
        XCTAssertEqual(anteprima.voci.filter { $0.esito == .daControllare }.map(\.a), [file[1].a!])

        let r = try annulla(dest, si: true)
        XCTAssertEqual(r.stato, .daControllare, r.spiegazione)
        XCTAssertEqual(r.codice, 7)
        let rimasti = r.voci.filter { $0.esito == .daControllare }
        XCTAssertEqual(Set(rimasti.map(\.a)), Set([file[0].a!, file[1].a!, file[2].a!]))
        XCTAssertTrue(rimasti.allSatisfy { ($0.motivo ?? "").contains("non lo tolgo") }, "\(rimasti.map(\.motivo))")
        XCTAssertEqual(r.conti.conto(.tolto).file, 79)
        // i tre file sono ancora lì, com'erano
        XCTAssertEqual(try EsecutoreTests.sha(file: stessa), EsecutoreTests.sha(byte))
        XCTAssertEqual(try String(contentsOf: diversa, encoding: .utf8), "cambiato")
        XCTAssertEqual(try EsecutoreTests.sha(file: sostituito), EsecutoreTests.sha(byteDiProva(Int(file[2].dim), seme: 99)))
        // nel registro: «tenuto» con il motivo, mai «togli»
        let righe = try EsecutoreTests.righe(dest)
        for v in file[0..<3] {
            XCTAssertFalse(righe.contains { $0.n == v.n && $0.fase == .togli }, v.a!)
            XCTAssertTrue(righe.contains { $0.n == v.n && $0.fase == .tenuto && $0.motivo != nil }, v.a!)
        }
        // rilanciato: restano gli stessi tre, e restano lì
        let ancora = try annulla(dest, si: true)
        XCTAssertEqual(ancora.codice, 7)
        XCTAssertEqual(Set(ancora.voci.filter { $0.esito == .daControllare }.map(\.a)), Set(rimasti.map(\.a)))
        XCTAssertTrue(FileManager.default.fileExists(atPath: stessa.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: sostituito.path))
    }

    // MARK: - l'originale deve essere ancora nel backup

    func testOriginaleSparitoOCambiatoNelBackup() throws {
        let c = try CartellaProva()
        let backup = try backupPrivato(c)
        let dest = c.url.appendingPathComponent("R")
        XCTAssertEqual(try copia(backup, dest).stato, .completa)
        // tre file con originali diversi (da), abbastanza grandi da poterli cambiare
        var visti = Set<String>()
        let file = try scritti(backup, dest).filter { $0.dim > 4 && visti.insert($0.da).inserted }
        let sparito = backup.appendingPathComponent(file[0].da)
        try FileManager.default.removeItem(at: sparito)
        let cambiatoStessaDimensione = backup.appendingPathComponent(file[1].da)
        var byte = [UInt8](try Data(contentsOf: cambiatoStessaDimensione))
        byte[0] ^= 0xFF
        try Data(byte).write(to: cambiatoStessaDimensione)
        let accorciato = backup.appendingPathComponent(file[2].da)
        try Data("corto".utf8).write(to: accorciato)
        let tutteLeCopie = try Self.tutto(dest)

        let anteprima = try annulla(dest, si: false)
        XCTAssertEqual(anteprima.codice, 7)
        XCTAssertEqual(Set(anteprima.voci.filter { $0.esito == .daControllare }.map(\.a)), Set([file[0].a!, file[2].a!]))

        let r = try annulla(dest, si: true)
        XCTAssertEqual(r.stato, .daControllare, r.spiegazione)
        XCTAssertEqual(r.codice, 7)
        let rimasti = r.voci.filter { $0.esito == .daControllare }
        XCTAssertEqual(Set(rimasti.map(\.a)), Set(file[0..<3].map { $0.a! }))
        XCTAssertTrue((rimasti.first { $0.a == file[0].a }?.motivo ?? "").contains("non è più nel backup"))
        XCTAssertTrue((rimasti.first { $0.a == file[1].a }?.motivo ?? "").contains("non è più uguale"))
        XCTAssertTrue((rimasti.first { $0.a == file[1].a }?.motivo ?? "").contains("SHA-256"))
        XCTAssertTrue((rimasti.first { $0.a == file[2].a }?.motivo ?? "").contains("dimensione diversa"))
        // le tre copie sono intatte: ora sono l'unica versione buona
        for v in file[0..<3] {
            let percorso = Percorsi.nfc(v.a!)
            XCTAssertEqual(try Self.tutto(dest)[percorso], tutteLeCopie[percorso], v.a!)
        }
    }

    func testBackupSpostato() throws {
        let c = try CartellaProva()
        let backup = try backupPrivato(c)
        let dest = c.url.appendingPathComponent("R")
        XCTAssertEqual(try copia(backup, dest).stato, .completa)
        let spostato = c.url.appendingPathComponent("altrove")
        try FileManager.default.moveItem(at: backup, to: spostato)
        let prima = try Self.tutto(dest)

        // senza il backup non si toglie nessuna copia: si tolgono solo i file prodotti dal programma (Viste.html e
        // quelli della posta), che si controllano con la loro impronta e non con il backup
        let r = try annulla(dest, si: true)
        XCTAssertEqual(r.codice, 7)
        XCTAssertTrue(r.problemi.contains { $0.codice == "backup-non-trovato" })
        XCTAssertEqual(r.conti.conto(.daControllare).file, 66)
        XCTAssertEqual(r.conti.conto(.tolto).file, 11)
        let tolti = r.voci.filter { $0.esito == .tolto }
        XCTAssertTrue(tolti.allSatisfy { $0.tipo == .prodotto })
        XCTAssertTrue(tolti.contains { $0.a == NomiRisultato.indiceViste })
        XCTAssertTrue(tolti.contains { $0.a == "Posta/indice.csv" })
        var restano = prima
        for t in tolti { restano.removeValue(forKey: Percorsi.nfc(t.a)) }
        for (k, v) in try Self.tutto(dest) where !k.hasPrefix(Recinto.cartellaLavoro) {
            XCTAssertEqual(restano[k], v, k)
        }
        // con --backup si trova e si finisce
        let finito = try annulla(dest, si: true, backup: spostato)
        XCTAssertEqual(finito.stato, .completo, finito.spiegazione)
        XCTAssertEqual(finito.conti.conto(.tolto).file, 66)
        XCTAssertEqual(try Self.fuoriDaRiordino(dest), [])
    }

    // MARK: - interruzioni

    func testAnnullaUnaCopiaInterrotta() throws {
        for punto in [Interruzione.Punto.aMetaFile, .dopoIlNomeFinale] {
            let c = try CartellaProva()
            let dest = c.url.appendingPathComponent("R")
            XCTAssertThrowsError(try copia(try sorgente("takeout"), dest,
                                           interruzione: Interruzione(dopoFile: 10, punto: punto)))
            let ultimo = try XCTUnwrap(try EsecutoreTests.righe(dest).last)
            XCTAssertEqual(ultimo.fase, .intento)

            let anteprima = try annulla(dest, si: false)
            XCTAssertEqual(anteprima.codice, 0, "\(punto): \(anteprima.spiegazione)")
            let r = try annulla(dest, si: true)
            XCTAssertEqual(r.stato, .completo, "\(punto): \(r.spiegazione)")
            XCTAssertEqual(try Self.fuoriDaRiordino(dest), [], "\(punto)")
            let interrotto = try XCTUnwrap(r.voci.first { $0.n == ultimo.n })
            switch punto {
            case .aMetaFile:
                // il file non aveva ancora il suo nome: c'era solo il temporaneo, tolto
                XCTAssertEqual(r.conti.conto(.tolto).file, 10)
                XCTAssertEqual(interrotto.esito, .assente)
                XCTAssertEqual(r.conti.temporanei, 1)
                XCTAssertEqual(anteprima.conti.temporanei, 1)
            case .dopoIlNomeFinale:
                // il file aveva già il suo nome senza «fatto»: si riconosce da dimensione, CRC e originale
                XCTAssertEqual(r.conti.conto(.tolto).file, 11)
                XCTAssertEqual(interrotto.esito, .tolto)
            }
        }
    }

    func testAnnullamentoInterrottoSiRiprende() throws {
        let c = try CartellaProva()
        let intero = c.url.appendingPathComponent("intero")
        try copia(try sorgente("takeout"), intero)
        XCTAssertEqual(try annulla(intero, si: true).stato, .completo)

        let dest = c.url.appendingPathComponent("R")
        try copia(try sorgente("takeout"), dest)
        // si ferma dopo 5 file tolti, a metà del sesto: tolto dal disco, ma senza la riga «tolto»
        XCTAssertThrowsError(try annulla(dest, si: true, interruzione: 5)) { XCTAssertTrue($0 is InterruzioneSimulata) }
        let righe = try EsecutoreTests.righe(dest)
        let ultima = try XCTUnwrap(righe.last)
        XCTAssertEqual(ultima.fase, .togli)
        XCTAssertEqual(righe.filter { $0.fase == .tolto }.count, 5)
        XCTAssertFalse(FileManager.default.fileExists(atPath: dest.appendingPathComponent(try XCTUnwrap(ultima.a)).path))

        // l'anteprima della ripresa non scrive nulla
        let fermo = try Self.tutto(dest)
        let anteprima = try annulla(dest, si: false)
        XCTAssertEqual(anteprima.conti.conto(.giaTolto).file, 6)
        XCTAssertEqual(anteprima.conti.conto(.daTogliere).file, 76)
        XCTAssertEqual(try Self.tutto(dest), fermo)

        let r = try annulla(dest, si: true)
        XCTAssertEqual(r.stato, .completo, r.spiegazione)
        XCTAssertEqual(r.giri, 2)
        XCTAssertEqual(r.conti.conto(.giaTolto).file, 5)
        XCTAssertEqual(r.conti.conto(.tolto).file, 77)
        let ripreso = try XCTUnwrap(r.voci.first { $0.a == ultima.a })
        XCTAssertEqual(ripreso.esito, .tolto)
        XCTAssertTrue((ripreso.motivo ?? "").contains("ripreso"))
        // stesso risultato di un annullamento senza interruzioni
        XCTAssertEqual(try Self.fuoriDaRiordino(dest), try Self.fuoriDaRiordino(intero))
        XCTAssertEqual(try Self.fuoriDaRiordino(dest), [])

        // interrotto anche al primo file
        let zero = c.url.appendingPathComponent("zero")
        try copia(try sorgente("takeout"), zero)
        XCTAssertThrowsError(try annulla(zero, si: true, interruzione: 0))
        XCTAssertEqual(try annulla(zero, si: true).stato, .completo)
        XCTAssertEqual(try Self.fuoriDaRiordino(zero), [])
    }

    // MARK: - quando non si comincia

    func testCopiaAlLavoroBloccaLAnnullamento() throws {
        let c = try CartellaProva()
        let dest = c.url.appendingPathComponent("R")
        try copia(try sorgente("takeout"), dest)
        let prima = try Self.tutto(dest)
        do {
            // un'altra esecuzione tiene il blocco (in questo blocco di codice)
            let altra = try Recinto(destinazione: dest, sorgente: try sorgente("takeout"), crea: false)
            let blocco = try altra.blocca()
            XCTAssertTrue(blocco.attivo)
            for si in [false, true] {
                let r = try annulla(dest, si: si)
                XCTAssertEqual(r.stato, .rifiutato)
                XCTAssertEqual(r.codice, 1)
                XCTAssertTrue(r.spiegazione.contains("sta lavorando"), r.spiegazione)
                XCTAssertTrue(r.spiegazione.contains("Non ho toccato nulla"), r.spiegazione)
            }
            XCTAssertEqual(try Self.tutto(dest), prima)
            withExtendedLifetime(blocco) {}
        }
        // finito l'altro, si annulla
        XCTAssertEqual(try annulla(dest, si: true).stato, .completo)
    }

    func testUnaCopiaAnnullataNonSiRiprende() throws {
        let c = try CartellaProva()
        let dest = c.url.appendingPathComponent("R")
        XCTAssertThrowsError(try copia(try sorgente("takeout"), dest, interruzione: Interruzione(dopoFile: 3)))
        XCTAssertEqual(try annulla(dest, si: true).stato, .completo)
        let prima = try Self.tutto(dest)
        let r = try copia(try sorgente("takeout"), dest)
        XCTAssertEqual(r.stato, .rifiutata)
        XCTAssertEqual(r.codice, 1)
        XCTAssertTrue(r.spiegazione.contains("annullata"), r.spiegazione)
        XCTAssertEqual(try Self.tutto(dest), prima)
    }

    func testSenzaCopiaNonCeNienteDaAnnullare() throws {
        let c = try CartellaProva()
        let nuova = c.url.appendingPathComponent("non-esiste")
        for si in [false, true] {
            XCTAssertEqual(try annulla(nuova, si: si).codice, 1)
            XCTAssertFalse(FileManager.default.fileExists(atPath: nuova.path))   // non la crea
        }
        let altra = c.url.appendingPathComponent("di-qualcuno")
        try FileManager.default.createDirectory(at: altra, withIntermediateDirectories: false)
        try Data("ciao".utf8).write(to: altra.appendingPathComponent("foto.jpg"))
        let prima = try Self.tutto(altra)
        let r = try annulla(altra, si: true)
        XCTAssertEqual(r.stato, .rifiutato)
        XCTAssertEqual(r.codice, 1)
        XCTAssertEqual(try Self.tutto(altra), prima)
    }

    // MARK: - collegamenti simbolici: mai fuori dalla destinazione

    func testUnCollegamentoCheEsceNonSiSegue() throws {
        let c = try CartellaProva()
        let dest = c.url.appendingPathComponent("R")
        try copia(try sorgente("takeout"), dest)
        let file = try scritti(try sorgente("takeout"), dest)
        let fuori = c.url.appendingPathComponent("fuori")
        try FileManager.default.createDirectory(at: fuori, withIntermediateDirectories: false)

        // una cartella del risultato spostata fuori e sostituita da un collegamento che porta lì: i file dentro
        // sono identici alle copie, ma stanno FUORI dalla destinazione e non si devono toccare
        let cartella = Percorsi.cartella(file[0].a!)
        let spostata = fuori.appendingPathComponent("cartella")
        try FileManager.default.moveItem(at: dest.appendingPathComponent(cartella), to: spostata)
        try FileManager.default.createSymbolicLink(at: dest.appendingPathComponent(cartella), withDestinationURL: spostata)
        // un file sostituito da un collegamento a una sua copia identica fuori
        func sotto(_ v: VocePiano) -> Bool {
            let d = Percorsi.cartella(v.a!)
            return d == cartella || d.hasPrefix(cartella + "/")
        }
        let altro = try XCTUnwrap(file.first { !sotto($0) })
        let gemello = fuori.appendingPathComponent("gemello")
        try FileManager.default.moveItem(at: dest.appendingPathComponent(altro.a!), to: gemello)
        try FileManager.default.createSymbolicLink(at: dest.appendingPathComponent(altro.a!), withDestinationURL: gemello)
        let dentroLaCartella = file.filter(sotto)
        XCTAssertFalse(dentroLaCartella.isEmpty)
        let fuoriPrima = try Self.tutto(fuori)

        for si in [false, true] {
            let r = try annulla(dest, si: si)
            XCTAssertEqual(r.codice, 7, r.spiegazione)
            let rimasti = Set(r.voci.filter { $0.esito == .daControllare }.map(\.a))
            XCTAssertEqual(rimasti, Set(dentroLaCartella.map { $0.a! } + [altro.a!]), "si: \(si)")
        }
        // fuori non è cambiato nulla, e i collegamenti sono ancora lì
        XCTAssertEqual(try Self.tutto(fuori), fuoriPrima)
        let dopo = try Self.tutto(dest)
        XCTAssertTrue(dopo[Percorsi.nfc(cartella)]?.hasPrefix("collegamento") ?? false)
        XCTAssertTrue(dopo[Percorsi.nfc(altro.a!)]?.hasPrefix("collegamento") ?? false)
        // nel registro nessuna riga «togli» per quei file
        let righe = try EsecutoreTests.righe(dest)
        for v in dentroLaCartella + [altro] {
            XCTAssertFalse(righe.contains { $0.n == v.n && $0.fase == .togli }, v.a!)
        }
    }

    func testLaRimozioneControllataRifiuta() throws {
        // la funzione unica di rimozione, chiamata direttamente: niente nomi che il registro non conosce, niente
        // `.riordino/`, niente percorsi con «..», niente file diversi da quello atteso
        let c = try CartellaProva()
        let dest = c.url.appendingPathComponent("R")
        try copia(try sorgente("takeout"), dest)
        let v = try XCTUnwrap(try scritti(try sorgente("takeout"), dest).first)
        let recinto = try Recinto(destinazione: dest, sorgente: try sorgente("takeout"), crea: false)
        let lettura = try XCTUnwrap(LetturaRegistro.leggi(destinazione: dest))
        let registro = try Registro(recinto: recinto, letto: lettura)
        let giusta = AttesaRimozione(dim: v.dim, sha256: lettura.stato(.file(v.n))?.verificato, crc: v.crc)
        let componenti = try Recinto.componenti(v.a!)

        XCTAssertThrowsError(try recinto.togliScritto(componenti, chiave: .file(v.n + 1), attesa: giusta,
                                                      registro: registro, originale: nil)) { XCTAssertTrue($0 is NonTolto) }
        XCTAssertThrowsError(try recinto.togliScritto([Recinto.cartellaLavoro, Registro.nomeFile], chiave: .file(v.n),
                                                      attesa: giusta, registro: registro, originale: nil))
        XCTAssertThrowsError(try recinto.togliScritto(["..", "fuori.txt"], chiave: .file(v.n), attesa: giusta,
                                                      registro: registro, originale: nil))
        let sbagliata = AttesaRimozione(dim: v.dim, sha256: String(repeating: "0", count: 64), crc: v.crc)
        XCTAssertThrowsError(try recinto.togliScritto(componenti, chiave: .file(v.n), attesa: sbagliata,
                                                      registro: registro, originale: nil)) { XCTAssertTrue($0 is NonTolto) }
        XCTAssertThrowsError(try recinto.togliScritto(componenti, chiave: .file(v.n), attesa: giusta, registro: registro,
                                                      originale: { _ in throw NonTolto("originale sparito") }))
        XCTAssertTrue(FileManager.default.fileExists(atPath: dest.appendingPathComponent(v.a!).path))
        XCTAssertThrowsError(try recinto.togliCartellaVuota([Recinto.cartellaLavoro], registro: registro))
        XCTAssertThrowsError(try recinto.togliTemporaneo(cartella: [], nome: ".riordino-parte-x", registro: registro))
        XCTAssertThrowsError(try recinto.togliTemporaneo(cartella: [], nome: "foto.jpg"))
        // con tutto in regola, si toglie
        XCTAssertNotNil(try recinto.togliScritto(componenti, chiave: .file(v.n), attesa: giusta, registro: registro,
                                                 originale: nil))
        XCTAssertFalse(FileManager.default.fileExists(atPath: dest.appendingPathComponent(v.a!).path))
    }

    #if os(macOS)
    /// Sul Mac, su APFS, la copia clona le viste: l'annullamento toglie anche i cloni.
    func testSuAPFSAnnullaToglieICloni() throws {
        let c = try CartellaProva()
        let dest = c.url.appendingPathComponent("R")
        let copiato = try copia(try sorgente("takeout"), dest, cloni: true)
        XCTAssertEqual(copiato.stato, .completa, copiato.spiegazione)
        let cloni = copiato.conti?.visteClonate ?? 0
        XCTAssertGreaterThan(cloni, 0)
        let r = try annulla(dest, si: true)
        XCTAssertEqual(r.stato, .completo, r.spiegazione)
        XCTAssertEqual(r.voci.filter { $0.tipo == .vista && $0.esito == .tolto }.count, cloni)
        XCTAssertEqual(try Self.fuoriDaRiordino(dest), [])
    }
    #endif
}
