// PostaTests.swift
// Prove della posta (passo 7, spec § 8.2, D5):
//  - le decodifiche, una per una: parole codificate (RFC 2047) nei charset che si incontrano, nomi RFC 2231,
//    quoted-printable e base64 a pezzi, date, la riga «From » che separa i messaggi e quella protetta «>From »;
//  - la lettura della mbox dell'archivio finto: il risultato non dipende da come il file arriva a pezzi;
//  - una mbox grande, generata a pezzi e mai tutta in memoria (con un allegato base64 su una riga sola);
//  - la copia dell'archivio finto: indice CSV (riletto con un lettore CSV a parte), allegati identici byte per byte,
//    allegati uguali scritti una volta, «Da controllare.mbox», registro, conti, casella e backup intatti;
//  - interruzioni e ripresa, anche senza `.riordino/posta.json`;
//  - annullamento: toglie indice e allegati controllando l'impronta, la casella originale resta (copia e sul posto).

import XCTest
@testable import MotoreRiordino
#if canImport(Glibc)
import Glibc
#elseif canImport(Darwin)
import Darwin
#endif

final class PostaTests: XCTestCase {

    // MARK: - aiuti

    private func sorgente(_ sotto: String) throws -> URL {
        try ArchivioFinto.condiviso.cartella().appendingPathComponent(sotto)
    }

    /// Le stesse opzioni fisse delle altre prove (fuso di Roma, niente margine, niente cloni).
    private func opzioni(_ dest: URL) -> OpzioniEsecuzione {
        var p = OpzioniPiano()
        p.fusoOrario = TimeZone(identifier: "Europe/Rome")!
        p.destinazione = dest
        var o = OpzioniEsecuzione(piano: p)
        o.margine = 0
        o.tentaCloni = false
        return o
    }

    private func copia(_ sotto: String, _ dest: URL, _ cambia: ((inout OpzioniEsecuzione) -> Void)? = nil) throws -> RapportoCopia {
        var o = opzioni(dest)
        cambia?(&o)
        return try Esecutore.copia(cartella: try sorgente(sotto), opzioni: o)
    }

    private func annulla(_ dest: URL, si: Bool) throws -> RapportoAnnullamento {
        var o = OpzioniAnnullamento()
        o.esegui = si
        return try Annullatore.annulla(destinazione: dest, opzioni: o)
    }

    static let casella = "Posta/Tutta la posta, inclusi Spam e Cestino.mbox"
    static let casellaNelBackup = "Takeout/Posta/Tutta la posta, inclusi Spam e Cestino.mbox"

    private func byte(_ url: URL) throws -> [UInt8] { [UInt8](try Data(contentsOf: url)) }

    /// Legge una mbox a pezzi di `pezzo` byte.
    private func leggi(_ mbox: [UInt8], pezzo: Int) throws -> (messaggi: [MessaggioLetto], tratti: [String], sha: String) {
        var messaggi: [MessaggioLetto] = []
        let l = LettoreMbox(mbox: 0) { messaggi.append($0) }
        var i = 0
        while i < mbox.count {
            try l.aggiungi(Array(mbox[i..<min(i + pezzo, mbox.count)]))
            i += pezzo
        }
        let sha = try l.fine()
        return (messaggi, l.tratti.map { "\($0.inizio)-\($0.fine) \($0.motivo)" }, sha)
    }

    /// Un lettore CSV a parte (RFC 4180, separatore «;»), per rileggere l'indice come farebbe un foglio di calcolo.
    static func leggiCSV(_ byte: [UInt8]) throws -> [[String]] {
        XCTAssertEqual(Array(byte.prefix(3)), [0xEF, 0xBB, 0xBF], "manca il BOM")
        let testo = try XCTUnwrap(String(bytes: byte.dropFirst(3), encoding: .utf8), "l'indice non è UTF-8")
        var righe: [[String]] = []
        var riga: [String] = []
        var campo = String.UnicodeScalarView()
        var virgolette = false
        var appenaChiuse = false
        var scalari = Array(testo.unicodeScalars)[...]
        while let c = scalari.popFirst() {
            if virgolette {
                if c == "\"" {
                    if scalari.first == "\"" { scalari.removeFirst(); campo.append("\"") } else { virgolette = false; appenaChiuse = true }
                } else {
                    campo.append(c)
                }
                continue
            }
            switch c {
            case "\"":
                XCTAssertTrue(campo.isEmpty && !appenaChiuse, "virgolette in mezzo a un campo")
                virgolette = true
            case ";":
                riga.append(String(campo)); campo = String.UnicodeScalarView(); appenaChiuse = false
            case "\r":
                XCTAssertEqual(scalari.popFirst(), "\n", "una riga non finisce con CRLF")
                riga.append(String(campo)); campo = String.UnicodeScalarView(); appenaChiuse = false
                righe.append(riga); riga = []
            case "\n":
                XCTFail("a capo senza CR fuori dalle virgolette")
            default:
                XCTAssertFalse(appenaChiuse, "testo dopo le virgolette di chiusura")
                campo.append(c)
            }
        }
        XCTAssertFalse(virgolette, "virgolette non chiuse")
        XCTAssertTrue(riga.isEmpty && campo.isEmpty, "l'ultima riga non finisce con CRLF")
        return righe
    }

    // I contenuti degli allegati della mbox finta (gli stessi di prove/crea-archivio-finto.py).
    static let allegatoPDF = Array("%PDF-1.4\n% allegato finto\n".utf8)
    static let fatturaPDF = Array("%PDF-1.4\n% fattura finta n° 12\n".utf8)
    static let noteTXT = Array("Prima riga delle note è accentata.\nSeconda riga con soft break e un uguale =.".utf8)
    static let nomeStranoTXT = Array("contenuto del file con il nome strano\n".utf8)
    static let senzaNomeBIN: [UInt8] = Array("dati senza nome".utf8) + [0, 1, 2]
    static let datiBIN: [UInt8] = (0..<256).map(UInt8.init) + (0..<44).map(UInt8.init)
    static let inoltratoEML = Array(("From: Persona di prova <persona@example.invalid>\r\nSubject: Messaggio inoltrato\r\n"
        + "Date: Wed, 31 Aug 2022 10:00:00 +0200\r\n\r\nTesto del messaggio inoltrato.").utf8)
    static var immaginePNG: [UInt8] { [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A] + riempitivo("immagine nel testo", 12000) }

    /// `riempitivo` di crea-archivio-finto.py: una catena di SHA-256.
    static func riempitivo(_ seme: String, _ n: Int) -> [UInt8] {
        var fuori: [UInt8] = []
        var blocco = Array(seme.utf8)
        while fuori.count < n {
            var s = SHA256()
            s.aggiungi(blocco)
            blocco = s.fine()
            fuori += blocco
        }
        return Array(fuori.prefix(n))
    }

    // MARK: - decodifiche

    func testParoleCodificateRFC2047() {
        func d(_ s: String) -> TestoLetto { ParoleCodificate.decodifica(Array(s.utf8)) }
        XCTAssertEqual(d("=?UTF-8?B?U29jaWV0w6AgZGkgcHJvdmE=?= <s@example.invalid>").testo, "Società di prova <s@example.invalid>")
        XCTAssertEqual(d("=?ISO-8859-1?Q?Citt=E0_di_prova?=").testo, "Città di prova")
        XCTAssertEqual(d("=?iso-8859-15?Q?=A4uro?=").testo, "€uro")
        XCTAssertEqual(d("=?windows-1252?Q?=93nuovo=94_=96_giugno?=").testo, "“nuovo” – giugno")
        // due parole codificate vicine: lo spazio fra loro non conta (RFC 2047 § 6.2)
        XCTAssertEqual(d("=?UTF-8?Q?Buon?= =?UTF-8?Q?giorno?=").testo, "Buongiorno")
        XCTAssertEqual(d("Prima =?UTF-8?Q?=C3=A8?= dopo").testo, "Prima è dopo")
        // un carattere UTF-8 spezzato fra due parole
        XCTAssertEqual(d("=?UTF-8?B?w6A=?==?UTF-8?Q?=C3?= =?UTF-8?Q?=A8?=").testo, "àè")
        // charset sconosciuto: il testo resta com'era, con la nota
        let strano = d("=?x-sconosciuto?Q?Oggetto_strano?=")
        XCTAssertEqual(strano.testo, "=?x-sconosciuto?Q?Oggetto_strano?=")
        XCTAssertEqual(strano.note.count, 1)
        XCTAssertTrue(strano.note[0].contains("x-sconosciuto"), "\(strano.note)")
        // non codificato: resta com'è; byte non UTF-8 senza charset: letti come windows-1252, con la nota
        XCTAssertEqual(d("Oggetto semplice").testo, "Oggetto semplice")
        let grezzo = ParoleCodificate.decodifica(Array("Citt".utf8) + [0xE0])
        XCTAssertEqual(grezzo.testo, "Città")
        XCTAssertFalse(grezzo.note.isEmpty)
    }

    func testNomiRFC2231ERFC2047() {
        func v(_ s: String) -> ValoreConParametri { ValoreConParametri(Array(s.utf8)) }
        let spezzato = v("attachment;\n filename*0*=UTF-8''fattura%20n%C2%B0%20;\n filename*1=\"12.pdf\"")
        XCTAssertEqual(spezzato.valore, "attachment")
        XCTAssertEqual(spezzato.testo("filename")?.testo, "fattura n° 12.pdf")
        XCTAssertEqual(v("attachment; filename*=iso-8859-1'it'Citt%E0.txt").testo("filename")?.testo, "Città.txt")
        XCTAssertEqual(v("attachment; filename=\"=?UTF-8?Q?note_=C3=A8.txt?=\"").testo("filename")?.testo, "note è.txt")
        XCTAssertEqual(v("Attachment; FileName=\"con \\\"virgolette\\\" e ; punto e virgola.txt\"").testo("filename")?.testo,
                       "con \"virgolette\" e ; punto e virgola.txt")
        // il nome con «*» vale più di quello senza
        XCTAssertEqual(v("attachment; filename=\"vecchio.txt\"; filename*=UTF-8''nuovo%C3%A8.txt").testo("filename")?.testo,
                       "nuovoè.txt")
        XCTAssertEqual(v("multipart/mixed; boundary=b5").parametri["boundary"].map { String(decoding: $0, as: UTF8.self) }, "b5")
        XCTAssertEqual(v("text/plain; charset=UTF-8; name=\"a.txt\"").valore, "text/plain")
        XCTAssertNil(v("inline").testo("filename"))
    }

    /// Le righe di una parte, divise in pezzi in tutti i modi possibili, danno sempre gli stessi byte.
    func testQuotedPrintableEBase64APezzi() throws {
        func decodifica(_ corpo: String, _ c: CodificaParte, pezzo: Int) throws -> [UInt8] {
            let byte = Array(corpo.utf8)
            let d = DivisoreRighe()
            var p = CorpoParte(c)
            var uscita: [UInt8] = []
            var i = 0
            while i < byte.count {
                try d.aggiungi(Array(byte[i..<min(i + pezzo, byte.count)])) { p.riga($0, &uscita) }
                i += pezzo
            }
            try d.fine { p.riga($0, &uscita) }
            p.fine(&uscita)
            XCTAssertNil(p.decodifica.errore)
            return uscita
        }
        // l'a capo prima del confine non è del contenuto: il corpo qui finisce con «\n» come davanti a un confine
        let qp = "Prima riga delle note =C3=A8 accentata.   \nSeconda riga con soft=\n break e un uguale =3D.\n"
        let b64 = "JVBERi0xLjQK\r\nJSBhbGxlZ2F0\r\nbyBmaW50bwo=\r\n"
        for pezzo in [1, 2, 3, 5, 7, 64, 4096] {
            XCTAssertEqual(try decodifica(qp, .quotedPrintable, pezzo: pezzo), Self.noteTXT, "pezzi da \(pezzo)")
            XCTAssertEqual(try decodifica(b64, .base64, pezzo: pezzo), Self.allegatoPDF, "pezzi da \(pezzo)")
        }
        // senza codifica le righe restano con le loro fine riga, tranne l'ultima (del confine)
        XCTAssertEqual(try decodifica("uno\r\ndue\nfine\n", .nessuna, pezzo: 3), Array("uno\r\ndue\nfine".utf8))
        // base64 rotto: errore, il chiamante non estrae
        var p = CorpoParte(.base64)
        var u: [UInt8] = []
        p.riga(Riga(contenuto: Array("JVBERi0x@@@@".utf8)[...], fine: .lf, inizio: 0, primoPezzo: true, ultimoPezzo: true), &u)
        p.fine(&u)
        XCTAssertNotNil(p.decodifica.errore)
    }

    func testDateDellaPosta() throws {
        func utc(_ s: String) -> String? {
            DatePosta.intestazione(s).map { DatePosta.nelFuso($0, TimeZone(identifier: "UTC")!).testo }
        }
        XCTAssertEqual(utc("Thu, 10 Jun 2021 17:45:00 +0200"), "2021-06-10 15:45:00")
        XCTAssertEqual(utc("10 Jun 2021 17:45 +0200 (CEST)"), "2021-06-10 15:45:00")
        XCTAssertEqual(utc("Mon, 3 Feb 2020 09:30:00 GMT"), "2020-02-03 09:30:00")
        XCTAssertEqual(utc("Mon, 3 Feb 20 09:30:00 EST"), "2020-02-03 14:30:00")
        XCTAssertEqual(utc("Sat May  4 10:00:00 2019"), "2019-05-04 10:00:00")
        XCTAssertTrue(DatePosta.intestazione("Sat May  4 10:00:00 2019")?.senzaFuso == true)
        XCTAssertNil(utc("ieri pomeriggio"))
        XCTAssertNil(utc("Thu, 10 Jun 1066 17:45:00 +0200"))
        let roma = TimeZone(identifier: "Europe/Rome")!
        let i = try XCTUnwrap(DatePosta.intestazione("Sat, 31 Dec 2022 23:30:00 +0000"))
        let r = DatePosta.nelFuso(i, roma)
        XCTAssertEqual(r.testo, "2023-01-01 00:30:00")
        XCTAssertEqual(r.giorno, "2023-01-01")
        XCTAssertEqual(r.anno, 2023)
        // la riga «From » di Gmail
        let from = Array("From 1000000000000000001@xxx Sat May 04 10:00:00 +0000 2019".utf8)[...]
        XCTAssertEqual(DatePosta.rigaFrom(from).map { DatePosta.nelFuso($0, TimeZone(identifier: "UTC")!).testo },
                       "2019-05-04 10:00:00")
        XCTAssertNil(DatePosta.rigaFrom(Array("From qui nel testo non apre un messaggio".utf8)[...]))
        XCTAssertNil(DatePosta.rigaFrom(Array("From a b 2020".utf8)[...]))
    }

    /// La riga «From » separa i messaggi solo se ha la data ed è seguita da un'intestazione; «>From » nel testo di un
    /// allegato torna «From » (mboxrd) e il messaggio lo dice nelle note.
    func testSeparatoreERigheProtette() throws {
        let mbox = """
        From 1@xxx Sat May 04 10:00:00 +0000 2019
        Subject: uno
        Content-Type: multipart/mixed; boundary=c

        --c
        Content-Type: text/plain; name="testo.txt"

        From qui nel testo non apre un messaggio
        From 2@xxx Sat May 04 11:00:00 +0000 2019
        e nemmeno una riga «From » con la data, se dopo non c'è un'intestazione
        >From questa era protetta
        >>From questa due volte
        --c--

        From 3@xxx Mon Jan 02 10:00:00 +0000 2023
        Subject: due

        corpo
        """
        let (messaggi, tratti, _) = try leggi(Array(mbox.utf8), pezzo: 5)
        XCTAssertEqual(messaggi.count, 2)
        XCTAssertTrue(tratti.isEmpty, "\(tratti)")
        let a = try XCTUnwrap(messaggi.first?.allegati.first)
        XCTAssertEqual(a.nome, "testo.txt")
        XCTAssertTrue(messaggi[0].note.contains { $0.contains(">From") }, "\(messaggi[0].note)")
        // l'allegato si estrae dal suo tratto con le stesse regole: stessi byte della lettura
        let byte = Array(mbox.utf8)
        var e = EstrazioneAllegato(a)
        var fuori: [UInt8] = []
        try e.aggiungi(Array(byte[Int(a.inizio)..<Int(a.fine)])) { fuori += $0 }
        try e.fine { fuori += $0 }
        XCTAssertEqual(String(decoding: fuori, as: UTF8.self), """
        From qui nel testo non apre un messaggio
        From 2@xxx Sat May 04 11:00:00 +0000 2019
        e nemmeno una riga «From » con la data, se dopo non c'è un'intestazione
        From questa era protetta
        >From questa due volte
        """)
        XCTAssertEqual(EsecutoreTests.sha(fuori), a.sha256)
        XCTAssertEqual(UInt64(fuori.count), a.dim)
        // l'analisi conta i messaggi con la stessa regola
        var c = ContatorePosta()
        c.aggiungi(byte)
        c.fine()
        XCTAssertEqual(c.messaggi, 2)
    }

    func testCelleDellIndiceCSV() {
        XCTAssertEqual(IndiceCSV.cella("semplice", numero: false), "semplice")
        XCTAssertEqual(IndiceCSV.cella("a;b", numero: false), "\"a;b\"")
        XCTAssertEqual(IndiceCSV.cella("detto \"così\"", numero: false), "\"detto \"\"così\"\"\"")
        XCTAssertEqual(IndiceCSV.cella("uno\ndue", numero: false), "\"uno\ndue\"")
        // niente formule: Excel non deve eseguire nulla di quello che c'è nei messaggi
        XCTAssertEqual(IndiceCSV.cella("=HYPERLINK(\"x\")", numero: false), "\"'=HYPERLINK(\"\"x\"\")\"")
        XCTAssertEqual(IndiceCSV.cella("+39 333", numero: false), "'+39 333")
        XCTAssertEqual(IndiceCSV.cella("-5", numero: true), "-5")
        // caratteri di controllo: spazi
        XCTAssertEqual(IndiceCSV.cella("a\u{1}b\tc\r", numero: false), "\"a b c \"")
    }

    // MARK: - lettura della mbox dell'archivio finto

    func testMboxDellArchivioFintoLettaAPezzi() throws {
        let mbox = try byte(try sorgente("takeout-estratto").appendingPathComponent(Self.casellaNelBackup))
        let intera = try leggi(mbox, pezzo: mbox.count)
        XCTAssertEqual(intera.messaggi.count, 8)
        XCTAssertEqual(intera.sha, EsecutoreTests.sha(mbox))
        for pezzo in [1, 3, 64, 1000] {
            let aPezzi = try leggi(mbox, pezzo: pezzo)
            XCTAssertEqual(aPezzi.tratti, intera.tratti, "pezzi da \(pezzo)")
            XCTAssertEqual(aPezzi.messaggi.map(\.allegati), intera.messaggi.map(\.allegati), "pezzi da \(pezzo)")
            XCTAssertEqual(aPezzi.messaggi.map(\.note), intera.messaggi.map(\.note), "pezzi da \(pezzo)")
            XCTAssertEqual(aPezzi.messaggi.map(\.oggetto), intera.messaggi.map(\.oggetto), "pezzi da \(pezzo)")
        }
        // i messaggi coprono tutto il file, uno dopo l'altro
        XCTAssertEqual(intera.messaggi.first?.inizio, 0)
        for (a, b) in zip(intera.messaggi, intera.messaggi.dropFirst()) { XCTAssertEqual(a.fine, b.inizio) }
        XCTAssertEqual(intera.messaggi.last?.fine, UInt64(mbox.count))
        // due messaggi illeggibili: l'allegato rotto e le intestazioni a metà
        XCTAssertEqual(intera.messaggi.filter { $0.illeggibile != nil }.map(\.oggetto.testo), ["Allegato rotto", "Messaggio rotto"])
        // l'analisi conta gli stessi messaggi
        var c = ContatorePosta()
        c.aggiungi(mbox)
        c.fine()
        XCTAssertEqual(c.messaggi, intera.messaggi.count)
    }

    // MARK: - una mbox grande, sempre a pezzi

    /// Una mbox generata a pezzi (mai tutta in memoria), con un allegato base64 su UNA riga sola di decine di MB: la
    /// lettura tiene in memoria al più un pezzo di riga (1 MB) più il pezzo arrivato dal file, e i conti e le impronte
    /// tornano. La grandezza (in MB, circa) si può alzare con RIORDINO_POSTA_MB (per esempio 500 per mezzo GB).
    func testMboxGrandeAPezziConMemoriaLimitata() throws {
        let mega = max(4, Int(ProcessInfo.processInfo.environment["RIORDINO_POSTA_MB"] ?? "") ?? 32)
        let rigaSola = (mega * 9 / 16) << 20             // byte decodificati dell'allegato su una riga sola (¾ della mbox)
        let aRighe = (mega * 3 / 16) << 20               // byte decodificati dell'allegato a righe da 76 (¼)
        var attesi: [(dim: UInt64, sha: String)] = []
        var messaggi: [MessaggioLetto] = []
        let lettore = LettoreMbox(mbox: 0) { messaggi.append($0) }
        var totale: UInt64 = 0
        var piuGrande = 0
        var tutto = SHA256()
        func manda(_ b: [UInt8]) throws {
            totale += UInt64(b.count)
            piuGrande = max(piuGrande, b.count)
            tutto.aggiungi(b)
            try lettore.aggiungi(b)
        }
        // un blocco di dati generati, multiplo di 57 byte (una riga base64 da 76), riusato con il numero del pezzo in testa
        let blocco = 57 * 3449
        let base = (0..<blocco).map { UInt8(truncatingIfNeeded: $0 &* 2654435761 >> 13) }
        /// Un allegato di `n` byte (generati), codificato con Foundation e mandato a pezzi di circa 256 KB.
        func allegato(_ n: Int, seme: UInt8, aCapo: Bool) throws {
            var s = SHA256()
            var fatti = 0
            var numero: UInt64 = 0
            while fatti < n {
                var dati = Array(base.prefix(n - fatti))
                withUnsafeBytes(of: numero.littleEndian) { for (k, b) in $0.enumerated() where k < dati.count { dati[k] = b ^ seme } }
                numero += 1
                s.aggiungi(dati)
                let codificato = [UInt8](Data(dati).base64EncodedData())
                if aCapo {
                    var righe: [UInt8] = []
                    righe.reserveCapacity(codificato.count + codificato.count / 76 + 1)
                    var i = 0
                    while i < codificato.count {
                        let j = min(i + 76, codificato.count)
                        righe.append(contentsOf: codificato[i..<j])
                        righe.append(0x0A)
                        i = j
                    }
                    try manda(righe)
                } else {
                    try manda(codificato)
                }
                fatti += dati.count
            }
            if !aCapo { try manda([0x0A]) }
            attesi.append((UInt64(n), SHA256.esadecimale(impronta: s.fine())))
        }
        func testo(_ s: String) throws { try manda(Array(s.utf8)) }
        // messaggi piccoli, poi i due grandi, poi altri piccoli
        for k in 0..<500 {
            try testo("From \(k)@xxx Sat May 04 10:00:00 +0000 2019\nSubject: piccolo \(k)\n\ncorpo \(k)\n>From protetta\n\n")
        }
        try testo("From grande@xxx Sun May 05 10:00:00 +0000 2019\nSubject: grande\nContent-Type: multipart/mixed; boundary=g\n\n"
                  + "--g\nContent-Type: application/octet-stream; name=\"una riga.bin\"\nContent-Transfer-Encoding: base64\n\n")
        try allegato(rigaSola, seme: 0x5A, aCapo: false)
        try testo("--g\nContent-Type: application/octet-stream; name=\"a righe.bin\"\nContent-Transfer-Encoding: base64\n\n")
        try allegato(aRighe, seme: 0xA5, aCapo: true)
        try testo("--g--\n\n")
        for k in 0..<500 {
            try testo("From \(k)@xxx Mon May 06 10:00:00 +0000 2019\nSubject: dopo \(k)\n\ncorpo\n\n")
        }
        let sha = try lettore.fine()
        XCTAssertEqual(sha, SHA256.esadecimale(impronta: tutto.fine()))
        XCTAssertEqual(messaggi.count, 1001)
        XCTAssertTrue(lettore.tratti.isEmpty, "\(lettore.tratti)")
        let grande = try XCTUnwrap(messaggi.first { $0.oggetto.testo == "grande" })
        XCTAssertEqual(grande.allegati.map(\.nome), ["una riga.bin", "a righe.bin"])
        XCTAssertEqual(grande.allegati.map(\.dim), attesi.map(\.dim))
        XCTAssertEqual(grande.allegati.map(\.sha256), attesi.map(\.sha))
        // in memoria, al più un pezzo di riga più il pezzo arrivato (la riga sola è lunga decine di MB)
        XCTAssertLessThanOrEqual(lettore.massimoTrattenuto, DivisoreRighe.massimo + piuGrande)
        XCTAssertLessThan(piuGrande, 300 << 10)
        XCTAssertGreaterThanOrEqual(totale, UInt64(mega) << 20)
    }

    // MARK: - la copia dell'archivio finto

    func testIndiceEAllegatiDellaCopia() throws {
        let base = try ArchivioFinto.condiviso.cartella()
        let backupPrima = try ArchivioFintoTests.impronta(base)
        let c = try CartellaProva()
        let dest = c.url.appendingPathComponent("R")
        let r = try copia("takeout", dest)
        XCTAssertEqual(r.stato, .completa, r.spiegazione)
        XCTAssertEqual(r.codice, 0)
        let p = try XCTUnwrap(r.posta)

        // i conti della posta
        XCTAssertEqual(p.caselle, [Self.casella])
        XCTAssertEqual(p.messaggi, 8)
        XCTAssertEqual(p.illeggibili, 2)
        XCTAssertEqual(p.dataDallaRigaFrom, 3)
        XCTAssertEqual(p.allegati, 10)
        XCTAssertEqual(p.allegatiDiversi, 8)
        XCTAssertEqual(p.doppioni, 1)
        XCTAssertEqual(p.nonEstratti, 1)
        XCTAssertEqual(p.piccoliSenzaNome, 1)
        XCTAssertEqual(p.indice, "Posta/indice.csv")
        XCTAssertEqual(p.daControllare, "Posta/Da controllare.mbox")
        XCTAssertEqual(p.prodotti.file, 10)
        XCTAssertTrue(p.prodottiDaControllare.isEmpty, "\(p.prodottiDaControllare)")
        XCTAssertEqual(r.conti?.fileDellaPosta, 10)
        XCTAssertTrue(r.fileEstranei.isEmpty, "\(r.fileEstranei)")
        XCTAssertTrue(r.problemi.contains { $0.codice == "posta-illeggibili" })
        XCTAssertTrue(r.problemi.contains { $0.codice == "posta-allegati-non-estratti" })

        // la casella resta intatta: è la copia esatta di quella nel backup
        let mbox = try byte(try sorgente("takeout-estratto").appendingPathComponent(Self.casellaNelBackup))
        XCTAssertEqual(try byte(dest.appendingPathComponent(Self.casella)), mbox)

        // l'indice, riletto con un lettore CSV a parte
        let righe = try Self.leggiCSV(try byte(dest.appendingPathComponent("Posta/indice.csv")))
        XCTAssertEqual(righe.first, IndiceCSV.colonne)
        XCTAssertEqual(righe.count, 9)
        XCTAssertTrue(righe.allSatisfy { $0.count == IndiceCSV.colonne.count })
        let col = Dictionary(uniqueKeysWithValues: IndiceCSV.colonne.enumerated().map { ($1, $0) })
        func campo(_ riga: Int, _ nome: String) -> String { righe[riga][col[nome]!] }
        XCTAssertEqual(righe.dropFirst().map { $0[col["Data"]!] }, [
            "2019-05-04 12:00:00", "2020-02-03 10:30:00", "2021-03-09 09:00:00", "2021-06-10 17:45:00",
            "2022-09-01 10:00:00", "2023-03-03 08:15:00", "2023-05-05 13:00:00", "2023-11-15 13:00:00"])
        XCTAssertEqual(campo(3, "Oggetto"), "Città di prova")
        XCTAssertEqual(campo(4, "Da"), "Società di prova <societa@example.invalid>")
        XCTAssertEqual(campo(4, "A"), "Mittente di prova <mittente@example.invalid>, altro@example.invalid")
        XCTAssertEqual(campo(4, "Cc"), "Ufficio €uro <ufficio@example.invalid>")
        XCTAssertEqual(campo(4, "Oggetto"), "Preventivo “nuovo” – giugno")
        XCTAssertEqual(campo(4, "Etichette").components(separatedBy: "\n"), ["Viaggi, 2022", "Società", "Aperto"])
        XCTAssertEqual(campo(4, "Allegati"), "2")
        XCTAssertEqual(campo(4, "File allegati").components(separatedBy: "\n"),
                       ["Allegati/2021/2021-06-10 – Società di prova – fattura n° 12.pdf",
                        "Allegati/2021/2021-06-10 – Società di prova – note è.txt"])
        XCTAssertTrue(campo(4, "Note").contains("parte piccola senza nome"), campo(4, "Note"))
        XCTAssertEqual(campo(4, "Messaggio-ID"), "<prova-4@example.invalid>")
        XCTAssertEqual(campo(4, "Conversazione"), "1000000000000000004")
        XCTAssertEqual(campo(6, "Oggetto"), "'=?x-sconosciuto?Q?Oggetto_strano?=")   // l'apostrofo: niente formule
        XCTAssertTrue(campo(6, "Note").contains("charset sconosciuto"), campo(6, "Note"))
        XCTAssertTrue(campo(6, "Note").contains("manca l'intestazione Date"), campo(6, "Note"))
        XCTAssertTrue(campo(7, "Note").hasPrefix("illeggibile: allegato «rotto.pdf»"), campo(7, "Note"))
        XCTAssertTrue(campo(8, "Note").hasPrefix("illeggibile: le intestazioni non finiscono"), campo(8, "Note"))
        // posizione e dimensione portano esattamente ai byte del messaggio nella casella
        for i in 1...8 {
            let inizio = Int(campo(i, "Posizione"))!, dim = Int(campo(i, "Dimensione"))!
            XCTAssertTrue(mbox[inizio...].starts(with: Array("From 100000000000000000\(i)@xxx ".utf8)), "riga \(i)")
            XCTAssertTrue(inizio + dim == mbox.count || mbox[(inizio + dim)...].starts(with: Array("From ".utf8)), "riga \(i)")
            XCTAssertEqual(campo(i, "File mbox"), "Tutta la posta, inclusi Spam e Cestino.mbox")
        }

        // gli allegati: ogni file nominato nell'indice c'è, con i byte giusti; quelli uguali una volta sola
        let attesi: [String: [UInt8]] = [
            "Allegati/2020/2020-02-03 – Destinatario di prova – allegato.pdf": Self.allegatoPDF,
            "Allegati/2021/2021-06-10 – Società di prova – fattura n° 12.pdf": Self.fatturaPDF,
            "Allegati/2021/2021-06-10 – Società di prova – note è.txt": Self.noteTXT,
            "Allegati/2022/2022-09-01 – Persona di prova – .._.._fuori:prova?_.txt": Self.nomeStranoTXT,
            "Allegati/2022/2022-09-01 – Persona di prova – allegato.bin": Self.senzaNomeBIN,
            "Allegati/2022/2022-09-01 – Persona di prova – messaggio inoltrato.eml": Self.inoltratoEML,
            "Allegati/2023/2023-03-03 – Mittente di prova – dati.bin": Self.datiBIN,
            "Allegati/2023/2023-03-03 – Mittente di prova – allegato.png": Self.immaginePNG,
        ]
        let nominati = Set(righe.dropFirst().flatMap { $0[col["File allegati"]!].split(separator: "\n").map(String.init) })
        XCTAssertEqual(nominati, Set(attesi.keys))
        for (nome, contenuto) in attesi {
            XCTAssertEqual(try byte(dest.appendingPathComponent("Posta/" + nome)), contenuto, nome)
        }
        let suDisco = try FileManager.default.subpathsOfDirectory(atPath: dest.appendingPathComponent("Posta/Allegati").path)
            .filter { p in ["2020", "2021", "2022", "2023"].contains(where: { p.hasPrefix($0 + "/") }) && p.split(separator: "/").count == 2 }
        XCTAssertEqual(Set(suDisco.map { Percorsi.nfc("Allegati/" + $0) }), Set(attesi.keys.map(Percorsi.nfc)))
        // la copia identica (stessi byte, altro nome, altra codifica) punta al primo file
        XCTAssertTrue(campo(5, "File allegati").hasPrefix("Allegati/2020/2020-02-03 – Destinatario di prova – allegato.pdf\n"))
        // la data degli allegati è quella del messaggio
        let pdf = dest.appendingPathComponent("Posta/Allegati/2020/2020-02-03 – Destinatario di prova – allegato.pdf")
        XCTAssertEqual(Esecutore.istanteFile(pdf.path)?.secondi, 1_580_722_200)

        // «Da controllare.mbox»: i due messaggi illeggibili, così come sono
        let inizio7 = Int(campo(7, "Posizione"))!
        XCTAssertEqual(try byte(dest.appendingPathComponent("Posta/Da controllare.mbox")), Array(mbox[inizio7...]) + [0x0A])

        // il registro: ogni file della posta intento → fatto → verificato
        let registro = try EsecutoreTests.righe(dest)
        let prodotti = Dictionary(grouping: registro.filter { $0.produci?.hasPrefix("Posta/") == true }, by: { $0.produci! })
        XCTAssertEqual(prodotti.count, 10)
        for (nome, mie) in prodotti {
            XCTAssertEqual(mie.first?.fase, .intento, nome)
            XCTAssertEqual(Array(mie.map(\.fase).suffix(2)), [.fatto, .verificato], nome)
            XCTAssertEqual(mie.last?.sha256, try EsecutoreTests.sha(file: dest.appendingPathComponent(nome)), nome)
            // l'impronta è nel registro (in un «intento») prima che il file abbia il suo nome
            XCTAssertTrue(mie.contains { $0.fase == .intento && $0.sha256 == mie.last?.sha256 }, nome)
        }

        // il rapporto in parole
        let testo = TestoCopia.testo(r)
        XCTAssertTrue(testo.contains("Messaggi: 8 nell'indice «Posta/indice.csv»"), testo)
        XCTAssertTrue(testo.contains("Allegati: 10 nei messaggi, 8 file in «Posta/Allegati»"), testo)

        // il backup non è cambiato
        XCTAssertEqual(try ArchivioFintoTests.impronta(base), backupPrima)
    }

    /// Con i nomi compatibili (dischi exFAT e FAT32) anche «:» e «?» diventano «_».
    func testNomiCompatibiliNegliAllegati() throws {
        let c = try CartellaProva()
        let dest = c.url.appendingPathComponent("R")
        let r = try copia("takeout-estratto", dest) { $0.piano.nomiCompatibili = true }
        XCTAssertEqual(r.stato, .completa, r.spiegazione)
        let cartella = dest.appendingPathComponent("Posta/Allegati/2022")
        let nomi = try FileManager.default.contentsOfDirectory(atPath: cartella.path).map(Percorsi.nfc)
        XCTAssertTrue(nomi.contains("2022-09-01 – Persona di prova – .._.._fuori_prova__.txt"), "\(nomi)")
    }

    // MARK: - interruzioni e ripresa

    /// Interrotta a metà dell'indice, a metà di un allegato, dopo il nome finale di un allegato e senza posta.json:
    /// ripresa, dà lo stesso risultato di una copia intera (nomi, byte e date).
    func testInterruzioniDellaPostaERipresa() throws {
        let c = try CartellaProva()
        let intera = c.url.appendingPathComponent("intera")
        XCTAssertEqual(try copia("takeout", intera).stato, .completa)
        let attesa = try EsecutoreTests.albero(intera, date: true)

        let casi: [(String, Interruzione, Bool)] = [
            ("indice a metà", Interruzione(dopoFile: 0, punto: .aMetaFile), false),
            ("indice con il nome", Interruzione(dopoFile: 0, punto: .dopoIlNomeFinale), true),
            ("allegato a metà", Interruzione(dopoFile: 3, punto: .aMetaFile), false),
            ("allegato con il nome", Interruzione(dopoFile: 4, punto: .dopoIlNomeFinale), true),
            ("Da controllare a metà", Interruzione(dopoFile: 9, punto: .aMetaFile), true),
        ]
        for (nome, interruzione, senzaDati) in casi {
            let dest = c.url.appendingPathComponent(nome)
            XCTAssertThrowsError(try copia("takeout", dest) { $0.interruzionePosta = interruzione }, nome) {
                XCTAssertTrue($0 is InterruzioneSimulata, nome)
            }
            if senzaDati {
                // senza l'elenco salvato si rilegge la casella (e l'indice deve tornare uguale)
                try? FileManager.default.removeItem(at: dest.appendingPathComponent(".riordino/\(DatiPosta.nomeFile)"))
            }
            let r = try copia("takeout", dest)
            XCTAssertEqual(r.stato, .completa, "\(nome): \(r.spiegazione)")
            XCTAssertEqual(r.posta?.prodotti.file, 10, nome)
            XCTAssertTrue(r.temporaneiRimasti.isEmpty, "\(nome): \(r.temporaneiRimasti)")
            XCTAssertEqual(try EsecutoreTests.albero(dest, date: true), attesa, nome)
        }
    }

    /// Un file della posta cambiato nel risultato: la verifica lo segnala (codice 7) e non lo riscrive.
    func testFileDellaPostaCambiatoESegnalato() throws {
        let c = try CartellaProva()
        let dest = c.url.appendingPathComponent("R")
        XCTAssertEqual(try copia("takeout", dest).stato, .completa)
        let indice = dest.appendingPathComponent("Posta/indice.csv")
        try Data("cambiato".utf8).write(to: indice)
        let r = try copia("takeout", dest)
        XCTAssertEqual(r.stato, .daControllare, r.spiegazione)
        XCTAssertEqual(r.codice, 7)
        XCTAssertEqual(r.posta?.prodottiDaControllare.map(\.a), ["Posta/indice.csv"])
        XCTAssertEqual(try String(contentsOf: indice, encoding: .utf8), "cambiato")
    }

    // MARK: - annullamento

    func testAnnullaTogliePostaELasciaLaCasellaOriginale() throws {
        let base = try ArchivioFinto.condiviso.cartella()
        let backupPrima = try ArchivioFintoTests.impronta(base)
        let c = try CartellaProva()
        let dest = c.url.appendingPathComponent("R")
        XCTAssertEqual(try copia("takeout-estratto", dest).stato, .completa)
        // l'utente cambia un allegato: quello resta, il resto della posta si toglie
        let cambiato = dest.appendingPathComponent("Posta/Allegati/2023/2023-03-03 – Mittente di prova – dati.bin")
        try Data("mio".utf8).write(to: cambiato)
        let r = try annulla(dest, si: true)
        XCTAssertEqual(r.codice, 7, r.spiegazione)
        let rimasti = r.voci.filter { $0.esito == .daControllare }
        XCTAssertEqual(rimasti.map(\.a), ["Posta/Allegati/2023/2023-03-03 – Mittente di prova – dati.bin"])
        XCTAssertTrue(r.voci.contains { $0.a == "Posta/indice.csv" && $0.esito == .tolto && $0.tipo == .prodotto })
        XCTAssertTrue(r.voci.contains { $0.a == "Posta/Da controllare.mbox" && $0.esito == .tolto })
        XCTAssertFalse(FileManager.default.fileExists(atPath: dest.appendingPathComponent("Posta/indice.csv").path))
        XCTAssertEqual(try String(contentsOf: cambiato, encoding: .utf8), "mio")
        // la casella originale nel backup non è mai stata toccata
        XCTAssertEqual(try ArchivioFintoTests.impronta(base), backupPrima)
    }

    /// Sul posto: la casella si sposta nel risultato e la posta nasce accanto; annullando, la casella torna al suo
    /// posto nel backup, identica, e indice e allegati spariscono.
    func testSulPostoEAnnullamentoConLaPosta() throws {
        let c = try CartellaProva()
        let backup = c.url.appendingPathComponent("backup")
        try FileManager.default.copyItem(at: try sorgente("takeout-estratto"), to: backup)
        let mbox = backup.appendingPathComponent(Self.casellaNelBackup)
        let shaMbox = try EsecutoreTests.sha(file: mbox)
        var p = OpzioniPiano()
        p.fusoOrario = TimeZone(identifier: "Europe/Rome")!
        p.destinazione = backup.appendingPathComponent("Riordinato")
        var o = OpzioniSulPosto(piano: p)
        o.consenso = Registro.parolaConsenso
        o.margine = 0
        o.tentaCloni = false
        let r = try SulPosto.riordina(cartella: backup, opzioni: o)
        XCTAssertEqual(r.codice, 0, r.spiegazione)
        XCTAssertEqual(r.posta?.messaggi, 8)
        XCTAssertEqual(r.posta?.prodotti.file, 10)
        let dest = backup.appendingPathComponent("Riordinato")
        XCTAssertFalse(FileManager.default.fileExists(atPath: mbox.path))
        XCTAssertEqual(try EsecutoreTests.sha(file: dest.appendingPathComponent(Self.casella)), shaMbox)
        XCTAssertTrue(TestoSulPosto.testo(r).contains("Posta\n-----"))

        var a = OpzioniAnnullamento()
        a.esegui = true
        a.margine = 0
        let u = try Annullatore.annulla(destinazione: dest, opzioni: a)
        XCTAssertEqual(u.codice, 0, u.spiegazione)
        XCTAssertEqual(try EsecutoreTests.sha(file: mbox), shaMbox)
        XCTAssertFalse(FileManager.default.fileExists(atPath: dest.appendingPathComponent("Posta").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: backup.appendingPathComponent("Takeout/Posta/indice.csv").path))
    }
}
