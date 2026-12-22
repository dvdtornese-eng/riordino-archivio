// RecintoTests.swift
// Prove del Recinto, l'unico punto del motore che scrive: niente fuori dalla destinazione (né con «..», né con i
// collegamenti simbolici), mai sopra un file che c'è già, si tolgono solo i temporanei del programma, e nessun
// altro file del motore usa funzioni che scrivono, rinominano o cancellano.

import XCTest
@testable import MotoreRiordino

final class RecintoTests: XCTestCase {

    /// Una sorgente finta (vuota) e una destinazione accanto, in una cartella di prova.
    private func recinto(_ c: CartellaProva) throws -> Recinto {
        try FileManager.default.createDirectory(at: c.url.appendingPathComponent("backup"), withIntermediateDirectories: true)
        return try Recinto(destinazione: c.url.appendingPathComponent("risultato"),
                           sorgente: c.url.appendingPathComponent("backup"), crea: true)
    }

    private func scrivi(_ r: Recinto, _ percorso: String, _ testo: String, parte: String = ".riordino-parte-prova") throws {
        try r.scriviNuovo(try Recinto.componenti(percorso), parte: parte, modifica: nil) { try $0(Array(testo.utf8)) }
    }

    private func contenuto(_ url: URL) -> [String] {
        ((try? FileManager.default.subpathsOfDirectory(atPath: url.path)) ?? []).sorted()
    }

    func testPercorsiNonValidi() {
        for p in ["..", "../fuori.txt", "Foto/../../fuori.txt", "/etc/passwd", "Foto//a.jpg", "", ".", "Foto/./a.jpg",
                  "Foto/a\u{0}b.jpg", "Foto/", String(repeating: "x", count: 256)] {
            XCTAssertThrowsError(try Recinto.componenti(p), p) { e in
                XCTAssertEqual(e as? ErroreRecinto, .percorsoNonValido(p))
            }
        }
        XCTAssertEqual(try Recinto.componenti("Foto/2019/IMG 1.JPG"), ["Foto", "2019", "IMG 1.JPG"])
        XCTAssertEqual(try Recinto.componenti("..a/b.."), ["..a", "b.."])   // nomi che iniziano con «..» vanno bene
    }

    func testScriveSoloDentroLaDestinazione() throws {
        let c = try CartellaProva()
        let r = try recinto(c)
        try scrivi(r, "Foto/2019/a.txt", "ciao")
        XCTAssertEqual(try String(contentsOf: c.url.appendingPathComponent("risultato/Foto/2019/a.txt"), encoding: .utf8), "ciao")
        XCTAssertThrowsError(try scrivi(r, "../fuori.txt", "no"))
        XCTAssertThrowsError(try r.scriviNuovo(["..", "fuori.txt"], parte: ".riordino-parte-x", modifica: nil) { try $0([1]) })
        XCTAssertThrowsError(try r.scriviNuovo(["/tmp", "fuori.txt"], parte: ".riordino-parte-x", modifica: nil) { try $0([1]) })
        // il temporaneo deve avere il nome del programma, ed essere un nome semplice
        XCTAssertThrowsError(try r.scriviNuovo(["b.txt"], parte: "b.tmp", modifica: nil) { try $0([1]) })
        XCTAssertThrowsError(try r.scriviNuovo(["b.txt"], parte: "../.riordino-parte-x", modifica: nil) { try $0([1]) })
        XCTAssertEqual(contenuto(c.url), ["backup", "risultato", "risultato/Foto", "risultato/Foto/2019", "risultato/Foto/2019/a.txt"])
    }

    func testCollegamentiSimboliciNonSiSeguono() throws {
        let c = try CartellaProva()
        let r = try recinto(c)
        let fuori = c.url.appendingPathComponent("fuori")
        try FileManager.default.createDirectory(at: fuori, withIntermediateDirectories: true)
        try Data("segreto".utf8).write(to: fuori.appendingPathComponent("file.txt"))
        let dest = c.url.appendingPathComponent("risultato")
        // una cartella del percorso è un collegamento che porta fuori
        try FileManager.default.createSymbolicLink(at: dest.appendingPathComponent("Foto"), withDestinationURL: fuori)
        XCTAssertThrowsError(try scrivi(r, "Foto/a.txt", "no")) { e in
            XCTAssertEqual(e as? ErroreRecinto, .fuoriDallaDestinazione("Foto"))
        }
        XCTAssertThrowsError(try r.leggi(["Foto", "file.txt"]) { _ in })
        XCTAssertThrowsError(try r.togliTemporaneo(cartella: ["Foto"], nome: ".riordino-parte-x"))
        // il nome finale è un collegamento che porta fuori: non si scrive attraverso, non si sostituisce
        try FileManager.default.createSymbolicLink(at: dest.appendingPathComponent("b.txt"),
                                                   withDestinationURL: fuori.appendingPathComponent("file.txt"))
        XCTAssertThrowsError(try scrivi(r, "b.txt", "no")) { e in XCTAssertEqual(e as? ErroreRecinto, .esisteGia("b.txt")) }
        XCTAssertEqual(try r.tipo(["b.txt"]), .altro)
        XCTAssertThrowsError(try r.impronta(["b.txt"]))
        // il temporaneo è un collegamento (messo da qualcun altro): non si apre e non si toglie
        try FileManager.default.createSymbolicLink(at: dest.appendingPathComponent(".riordino-parte-y"),
                                                   withDestinationURL: fuori.appendingPathComponent("file.txt"))
        XCTAssertThrowsError(try scrivi(r, "c.txt", "no", parte: ".riordino-parte-y"))
        XCTAssertThrowsError(try r.togliTemporaneo(cartella: [], nome: ".riordino-parte-y"))
        // .riordino è un collegamento: niente registro, niente blocco
        let d2 = c.url.appendingPathComponent("risultato2")
        try FileManager.default.createDirectory(at: d2, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: d2.appendingPathComponent(".riordino"), withDestinationURL: fuori)
        let r2 = try Recinto(destinazione: d2, sorgente: c.url.appendingPathComponent("backup"), crea: false)
        XCTAssertThrowsError(try r2.apriInAggiunta("registro.jsonl"))
        XCTAssertThrowsError(try r2.blocca())
        XCTAssertThrowsError(try r2.scriviDatoDiLavoro("rapporto.json", [1], sostituisci: true))
        // fuori non è cambiato nulla
        XCTAssertEqual(contenuto(fuori), ["file.txt"])
        XCTAssertEqual(try String(contentsOf: fuori.appendingPathComponent("file.txt"), encoding: .utf8), "segreto")
    }

    func testDestinazioneDentroOIntornoAlBackup() throws {
        let c = try CartellaProva()
        let backup = c.url.appendingPathComponent("backup")
        try FileManager.default.createDirectory(at: backup, withIntermediateDirectories: true)
        let casi = [
            backup,
            backup.appendingPathComponent("risultato"),
            URL(fileURLWithPath: backup.path + "/../backup/risultato"),
            c.url,
            // maiuscole diverse: sul Mac di solito è la stessa cartella, e nel dubbio si rifiuta
            c.url.appendingPathComponent("BACKUP/risultato"),
        ]
        for d in casi {
            XCTAssertThrowsError(try Recinto(destinazione: d, sorgente: backup, crea: true), d.path) { e in
                guard case .destinazioneNelBackup? = e as? ErroreRecinto else { return XCTFail("\(e)") }
            }
        }
        // attraverso un collegamento simbolico
        let scorciatoia = c.url.appendingPathComponent("scorciatoia")
        try FileManager.default.createSymbolicLink(at: scorciatoia, withDestinationURL: backup)
        XCTAssertThrowsError(try Recinto(destinazione: scorciatoia.appendingPathComponent("r"), sorgente: backup, crea: true))
        XCTAssertEqual(contenuto(backup), [])
        // la destinazione stessa è un collegamento: si risolve prima, e si scrive nella cartella vera
        let altrove = c.url.appendingPathComponent("altrove")
        try FileManager.default.createDirectory(at: altrove, withIntermediateDirectories: true)
        let finta = c.url.appendingPathComponent("finta")
        try FileManager.default.createSymbolicLink(at: finta, withDestinationURL: altrove)
        let r = try Recinto(destinazione: finta, sorgente: backup, crea: true)
        XCTAssertEqual(r.radice.lastPathComponent, "altrove")   // risolto prima: si scrive nella cartella vera
    }

    func testMaiSopraUnFileCheCeGia() throws {
        let c = try CartellaProva()
        let r = try recinto(c)
        try scrivi(r, "a.txt", "primo")
        XCTAssertThrowsError(try scrivi(r, "a.txt", "secondo")) { e in XCTAssertEqual(e as? ErroreRecinto, .esisteGia("a.txt")) }
        XCTAssertEqual(try String(contentsOf: c.url.appendingPathComponent("risultato/a.txt"), encoding: .utf8), "primo")
        XCTAssertEqual(contenuto(c.url.appendingPathComponent("risultato")), ["a.txt"])   // nessun temporaneo rimasto
        // anche una cartella con quel nome
        try FileManager.default.createDirectory(at: c.url.appendingPathComponent("risultato/cartella"), withIntermediateDirectories: true)
        XCTAssertThrowsError(try scrivi(r, "cartella", "x"))
    }

    func testRinominaEsclusivaInOgniModo() throws {
        var modi: [ModoRinomina] = [.collegamento, .controllo]
        #if os(macOS)
        modi.append(.renameExcl)
        #endif
        for modo in modi {
            let c = try CartellaProva()
            let r = try recinto(c)
            r.modoForzato = modo
            try scrivi(r, "Posta/a.mbox", "uno")
            XCTAssertEqual(r.modoUsato, modo)
            XCTAssertThrowsError(try scrivi(r, "Posta/a.mbox", "due")) { e in
                XCTAssertEqual(e as? ErroreRecinto, .esisteGia("Posta/a.mbox"), "\(modo)")
            }
            // il nome finale è comparso fra la prima occhiata e la rinomina: la rinomina lo rifiuta lo stesso
            let cartella = try r.apriCartella(["Posta"], crea: false)
            try Data("intruso".utf8).write(to: c.url.appendingPathComponent("risultato/Posta/.riordino-parte-z"))
            try Data("suo".utf8).write(to: c.url.appendingPathComponent("risultato/Posta/b.mbox"))
            XCTAssertThrowsError(try r.rinominaEsclusiva(cartella.fd, ".riordino-parte-z", "b.mbox")) { e in
                XCTAssertEqual(e as? ErroreRecinto, .esisteGia("b.mbox"), "\(modo)")
            }
            XCTAssertEqual(try String(contentsOf: c.url.appendingPathComponent("risultato/Posta/a.mbox"), encoding: .utf8), "uno")
            XCTAssertEqual(try String(contentsOf: c.url.appendingPathComponent("risultato/Posta/b.mbox"), encoding: .utf8), "suo")
        }
    }

    func testSiTolgonoSoloITemporanei() throws {
        let c = try CartellaProva()
        let r = try recinto(c)
        try scrivi(r, "Foto/a.jpg", "foto")
        XCTAssertThrowsError(try r.togliTemporaneo(cartella: ["Foto"], nome: "a.jpg")) { e in
            XCTAssertEqual(e as? ErroreRecinto, .nonUnTemporaneo("Foto/a.jpg"))
        }
        XCTAssertThrowsError(try r.togliTemporaneo(cartella: [], nome: "../backup"))
        // una cartella con il nome di un temporaneo non si tocca
        try FileManager.default.createDirectory(at: c.url.appendingPathComponent("risultato/.riordino-parte-d"), withIntermediateDirectories: true)
        XCTAssertThrowsError(try r.togliTemporaneo(cartella: [], nome: ".riordino-parte-d"))
        // un temporaneo vero sì; se non c'è, niente
        try Data([1]).write(to: c.url.appendingPathComponent("risultato/Foto/.riordino-parte-f1"))
        try r.togliTemporaneo(cartella: ["Foto"], nome: ".riordino-parte-f1")
        try r.togliTemporaneo(cartella: ["Foto"], nome: ".riordino-parte-f1")
        try r.togliTemporaneo(cartella: ["Manca"], nome: ".riordino-parte-f1")
        XCTAssertEqual(contenuto(c.url.appendingPathComponent("risultato")), [".riordino-parte-d", "Foto", "Foto/a.jpg"])
    }

    func testUnControlloCheNonTornaFermaIlFile() throws {
        let c = try CartellaProva()
        let r = try recinto(c)
        struct No: Error {}
        XCTAssertThrowsError(try r.scriviNuovo(["a.txt"], parte: ".riordino-parte-a", modifica: nil,
                                               controlla: { _ in throw No() }) { try $0([1, 2, 3]) })
        XCTAssertThrowsError(try r.scriviNuovo(["b.txt"], parte: ".riordino-parte-b", modifica: nil) { scrivi in
            try scrivi([1, 2, 3])
            throw No()   // per esempio il CRC dello zip non torna, e lo si sa dopo l'ultimo pezzo
        })
        XCTAssertEqual(contenuto(c.url.appendingPathComponent("risultato")), [])
        // le impronte sono quelle di quello che si è scritto, e la data è quella chiesta
        let i = try r.scriviNuovo(["c.txt"], parte: ".riordino-parte-c", modifica: Istante(secondi: 1_563_098_400, nano: 5)) {
            try $0(Array("abc".utf8))
        }
        XCTAssertEqual(i, ImprontaFile(dim: 3, sha256: "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad", crc: "352441c2"))
        XCTAssertEqual(try r.impronta(["c.txt"]), i)
        XCTAssertEqual(Esecutore.istanteFile(c.url.appendingPathComponent("risultato/c.txt").path),
                       Istante(secondi: 1_563_098_400, nano: 5))
    }

    func testDatiDiLavoroERegistro() throws {
        let c = try CartellaProva()
        let r = try recinto(c)
        XCTAssertThrowsError(try r.scriviDatoDiLavoro("../fuori.json", [1], sostituisci: true))
        XCTAssertThrowsError(try r.scriviDatoDiLavoro("a/b.json", [1], sostituisci: true))
        try r.scriviDatoDiLavoro("esecuzione.json", [1], sostituisci: false)
        XCTAssertThrowsError(try r.scriviDatoDiLavoro("esecuzione.json", [2], sostituisci: false))   // nasce una volta sola
        try r.scriviDatoDiLavoro("rapporto.json", [1], sostituisci: true)
        try r.scriviDatoDiLavoro("rapporto.json", [2], sostituisci: true)
        let lavoro = c.url.appendingPathComponent("risultato/.riordino")
        XCTAssertEqual([UInt8](try Data(contentsOf: lavoro.appendingPathComponent("rapporto.json"))), [2])
        XCTAssertEqual([UInt8](try Data(contentsOf: lavoro.appendingPathComponent("esecuzione.json"))), [1])
        // un registro che è un collegamento fisico a un file di qualcun altro non si apre
        let altrui = c.url.appendingPathComponent("altrui.txt")
        try Data("suo".utf8).write(to: altrui)
        try FileManager.default.linkItem(at: altrui, to: lavoro.appendingPathComponent("registro.jsonl"))
        XCTAssertThrowsError(try r.apriInAggiunta("registro.jsonl"))
        XCTAssertEqual(try String(contentsOf: altrui, encoding: .utf8), "suo")
        // il blocco: una copia alla volta
        let b = try r.blocca()
        XCTAssertTrue(b.attivo)
        let r2 = try Recinto(destinazione: c.url.appendingPathComponent("risultato"), sorgente: c.url.appendingPathComponent("backup"), crea: false)
        XCTAssertThrowsError(try r2.blocca()) { e in XCTAssertEqual(e as? ErroreRecinto, .occupato) }
        withExtendedLifetime(b) {}
    }

    /// Nessun file del motore, tranne il Recinto, usa funzioni che scrivono, rinominano, cancellano o clonano.
    func testSoloIlRecintoScrive() throws {
        // Il motore scrive solo attraverso il Recinto (Recinto.swift) e toglie solo attraverso la RimozioneControllata
        // (RimozioneControllata.swift, che è parte del Recinto): spec § 18. Nessun altro file del motore può
        // contenere una chiamata che scrive, rinomina, crea o toglie qualcosa sul disco, né lanciare programmi.
        let qui = URL(fileURLWithPath: #filePath)
        let motore = qui.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/MotoreRiordino")
        let scritture = try NSRegularExpression(pattern:
            "\\b(write|pwrite|writev|rename|renameat|renameat2|renamex_np|renameatx_np|link|linkat|"
            + "symlink|symlinkat|mkdir|mkdirat|truncate|ftruncate|futimens|utimes|utimensat|chmod|fchmod|chown|fopen|"
            + "clonefile|clonefileat|fclonefileat|chflags|fchflags|copyfile|fcopyfile|creat|exchangedata)\\s*\\("
            + "|O_WRONLY|O_RDWR|O_CREAT|O_TRUNC|O_APPEND"
            + "|\\b(createFile|moveItem|copyItem|linkItem|createDirectory|createSymbolicLink|setAttributes|"
            + "replaceItem|replaceItemAt)\\b"
            + "|forWritingTo|forUpdating|forWritingAtPath|forUpdatingAtPath|\\.write\\(to:")
        let rimozioni = try NSRegularExpression(pattern:
            "\\b(unlink|unlinkat|funlinkat|remove|removefile|rmdir)\\s*\\(|AT_REMOVEDIR"
            + "|\\b(removeItem|trashItem)\\b")
        let programmi = try NSRegularExpression(pattern:
            "\\b(Process|NSTask|posix_spawn|posix_spawnp|system|popen|execv|execve|execvp|fork|vfork)\\s*\\(")
        let togliNome = try NSRegularExpression(pattern: "\\btogliNome\\s*\\(")
        let unlinkat = try NSRegularExpression(pattern: "\\bunlinkat\\s*\\(")
        // Sul posto (passo 6): un solo punto che sposta (la rinomina esclusiva del Recinto) e un solo punto che toglie.
        // Le chiamate di sistema che danno un nome nuovo a un file stanno tutte nel Recinto; le porte che spostano
        // o tolgono un file dell'utente si aprono solo da chi deve aprirle (riordino e annullamento sul posto), e il
        // permesso di togliere uno zip svuotato nasce solo dal Registro, dopo la parola di consenso registrata.
        let rinomine = try NSRegularExpression(pattern:
            "\\b(rename|renameat|renameat2|renamex_np|renameatx_np|link|linkat)\\s*\\(")
        let porte: [(nome: String, re: NSRegularExpression, file: Set<String>)] = [
            ("ConsensoRegistrato(", try NSRegularExpression(pattern: "\\bConsensoRegistrato\\s*\\("), ["Esecutore/Registro.swift"]),
            ("togliZipSvuotato", try NSRegularExpression(pattern: "\\.togliZipSvuotato\\s*\\("), ["Esecutore/SulPosto.swift"]),
            ("sposta(daBackup:", try NSRegularExpression(pattern: "\\.sposta\\s*\\(\\s*daBackup:"), ["Esecutore/SulPosto.swift"]),
            ("rimetti(da:", try NSRegularExpression(pattern: "\\.rimetti\\s*\\(\\s*da:"), ["Annullatore/AnnullaSulPosto.swift"]),
            ("togliDoppioNome", try NSRegularExpression(pattern: "\\.togliDoppioNome\\s*\\("),
             ["Esecutore/SulPosto.swift", "Annullatore/AnnullaSulPosto.swift"]),
        ]
        var usiPorte = [String: Int]()
        var chiamateRinomina = 0
        func trova(_ re: NSRegularExpression, _ codice: String) -> Int {
            re.numberOfMatches(in: codice, range: NSRange(codice.startIndex..., in: codice))
        }
        var file = 0
        var controllati = 0
        var chiamateUnlinkat = 0
        var usiRecinto = (scritture: 0, togliNome: 0)
        var usiRimozione = (rimozioni: 0, togliNome: 0)
        guard let giro = FileManager.default.enumerator(atPath: motore.path) else { return XCTFail("non trovo \(motore.path)") }
        while let relativo = giro.nextObject() as? String {
            guard relativo.hasSuffix(".swift") else { continue }
            file += 1
            let eRecinto = relativo.hasSuffix("Esecutore/Recinto.swift")
            let eRimozione = relativo.hasSuffix("Esecutore/RimozioneControllata.swift")
            let testo = try String(contentsOf: motore.appendingPathComponent(relativo), encoding: .utf8)
            for (i, riga) in testo.components(separatedBy: "\n").enumerated() {
                let codice = riga.components(separatedBy: "//").first ?? ""
                let (s, r, t) = (trova(scritture, codice), trova(rimozioni, codice), trova(togliNome, codice))
                chiamateUnlinkat += trova(unlinkat, codice)
                let rn = trova(rinomine, codice)
                chiamateRinomina += rn
                if !eRecinto {
                    XCTAssertEqual(rn, 0, "\(relativo):\(i + 1) rinomina o collega fuori dal Recinto: \(riga)")
                }
                for porta in porte {
                    let n = trova(porta.re, codice)
                    guard n > 0 else { continue }
                    usiPorte[porta.nome, default: 0] += n
                    XCTAssertTrue(porta.file.contains(where: { relativo.hasSuffix($0) }),
                                  "\(relativo):\(i + 1) usa \(porta.nome) fuori da \(porta.file.sorted()): \(riga)")
                }
                XCTAssertEqual(trova(programmi, codice), 0, "\(relativo):\(i + 1) lancia un programma: \(riga)")
                if eRecinto {
                    usiRecinto.scritture += s
                    usiRecinto.togliNome += t
                    XCTAssertEqual(r, 0, "\(relativo):\(i + 1) toglie senza passare da togliNome: \(riga)")
                } else if eRimozione {
                    usiRimozione.rimozioni += r
                    usiRimozione.togliNome += t
                    XCTAssertEqual(s, 0, "\(relativo):\(i + 1) la rimozione controllata non deve scrivere file: \(riga)")
                } else {
                    XCTAssertEqual(s, 0, "\(relativo):\(i + 1) scrive fuori dal Recinto: \(riga)")
                    XCTAssertEqual(r, 0, "\(relativo):\(i + 1) toglie fuori dalla rimozione controllata: \(riga)")
                    XCTAssertEqual(t, 0, "\(relativo):\(i + 1) usa togliNome fuori dal Recinto: \(riga)")
                }
                controllati += 1
            }
        }
        XCTAssertGreaterThan(file, 20)
        XCTAssertGreaterThan(controllati, 1000)
        // una sola chiamata che toglie un nome dal disco in tutto il motore (dentro togliNome)
        XCTAssertEqual(chiamateUnlinkat, 1)
        // le chiamate che danno un nome nuovo: le tre strade della rinomina esclusiva, la rinomina del temporaneo di un
        // dato di lavoro (sempre nella stessa cartella) e quella di «RAPPORTO.html», la sola che prende il posto di un
        // file fuori da «.riordino», e solo se è l'ultima pagina scritta dal programma (sempre nel Recinto)
        XCTAssertEqual(chiamateRinomina, 5)
        // ogni porta è usata (la prova vede le chiamate) e il consenso nasce in un punto solo
        XCTAssertEqual(usiPorte["ConsensoRegistrato("], 1)
        XCTAssertEqual(usiPorte["togliZipSvuotato"], 1)
        XCTAssertEqual(usiPorte["sposta(daBackup:"], 1)
        XCTAssertEqual(usiPorte["rimetti(da:"], 1)
        XCTAssertEqual(usiPorte["togliDoppioNome"], 2)
        // e il Recinto e la rimozione controllata le usano davvero (la prova vede quello che deve vedere)
        XCTAssertGreaterThan(usiRecinto.scritture, 0)
        XCTAssertGreaterThan(usiRecinto.togliNome, 0)
        XCTAssertGreaterThan(usiRimozione.rimozioni, 0)
        XCTAssertGreaterThan(usiRimozione.togliNome, 1)
    }
}
