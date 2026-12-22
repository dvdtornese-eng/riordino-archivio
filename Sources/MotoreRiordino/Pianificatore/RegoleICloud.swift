// RegoleICloud.swift
// Le regole del Pianificatore per le copie di iCloud Foto (spec § 6.2 e § 8.1; ricerca-icloud-e-sicurezza.md § A1-A5)
// che non dipendono dai file: le date di «Photo Details.csv», lo «stesso scatto» (Live Photo, versione modificata,
// istruzioni .AAE, .xmp di icloudpd), i nomi delle cartelle di Apple e di icloudpd, e quello che dicono i nomi delle
// cartelle dell'utente quando gli elenchi di Apple non ci sono.

import Foundation

/// Nomi usati da Apple e da icloudpd, solo come conferma. [DA VERIFICARE] su un export vero del 2026.
enum NomiApple {
    /// La cartella delle foto eliminate di recente: la cita una sola fonte (ricerca § A1, «Recently Deleted»).
    static let eliminatiDiRecente: Set<String> = ["Recently Deleted", "Eliminati di recente"]
    /// Dove icloudpd mette i file che non sono più su iCloud (opzione --prune-orphans, ricerca § A4).
    static let potati = ".icloudpd-pruned"
    /// Le cartelle degli elenchi di privacy.apple.com.
    static let album = "Albums"
    static let ricordi = "Memories"
}

/// Una data della colonna «originalCreationDate» di «Photo Details.csv».
///
/// Il formato visto negli export è «Saturday June 4,2022 12:11 PM GMT», in UTC (ricerca § A1). [DA VERIFICARE] su un
/// export del 2026: per prudenza si leggono anche le varianti vicine (senza il giorno della settimana, con uno spazio
/// dopo la virgola, con «at», con le ore da 0 a 23, con i secondi, con «UTC», «Z» o «+0000», con i nomi dei mesi in
/// italiano) e la forma ISO «2022-06-04T12:11:00Z». Una data che non torna con nessuna regola non si indovina mai:
/// si scarta, e la foto prende la data dalle altre fonti (spec § 8.1). Una data senza fuso orario vale per il giorno
/// scritto, senza istante.
public struct DataApple: Sendable, Equatable {
    /// Il giorno così come è scritto (nel fuso della data, se lo dice).
    public let giorno: Giorno
    /// Istante in secondi Unix, se la data ha l'ora e il fuso orario; nil altrimenti.
    public let istante: Int64?

    /// Il giorno nel fuso orario del piano: dall'istante, se c'è; altrimenti quello scritto.
    public func giorno(fuso: TimeZone) -> Giorno? {
        if let i = istante { return Giorno.di(istante: i, fuso: fuso) }
        return giorno
    }

    static let mesi: [String: Int] = {
        var m: [String: Int] = [:]
        let inglesi = ["january", "february", "march", "april", "may", "june", "july", "august", "september",
                       "october", "november", "december"]
        for (i, n) in inglesi.enumerated() {
            m[n] = i + 1
            m[String(n.prefix(3))] = i + 1
        }
        m["sept"] = 9
        for (i, n) in Giorno.nomiMesi.enumerated() { m[n] = i + 1 }
        return m
    }()

    static let settimana: Set<String> = [
        "monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday",
        "mon", "tue", "wed", "thu", "fri", "sat", "sun",
        "lunedì", "martedì", "mercoledì", "giovedì", "venerdì", "sabato", "domenica",
    ]

    /// Legge una data; nil se non è una data che si capisce con certezza.
    public static func leggi(_ testo: String) -> DataApple? {
        let s = Percorsi.nfc(testo.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !s.isEmpty, s.count <= 80 else { return nil }
        if s.first?.isNumber == true, s.contains("-") { return leggiISO(s) }

        var mese: Int?
        var numeri: [Substring] = []
        var ora: (Int, Int, Int)?
        var pomeriggio: Bool?
        var scarto: Int?   // secondi da aggiungere all'ora scritta per avere UTC
        for parola in s.split(whereSeparator: { $0 == " " || $0 == "," }) {
            let p = parola.lowercased()
            let senzaPunto = p.hasSuffix(".") ? String(p.dropLast()) : p
            if let m = mesi[senzaPunto] {
                guard mese == nil else { return nil }
                mese = m
            } else if settimana.contains(senzaPunto) || p == "at" || p == "alle" || p == "ore" {
                continue
            } else if p == "am" || p == "pm" || p == "a.m." || p == "p.m." {
                guard pomeriggio == nil else { return nil }
                pomeriggio = p.hasPrefix("p")
            } else if p == "gmt" || p == "utc" || p == "z" {
                guard scarto == nil else { return nil }
                scarto = 0
            } else if p.contains(":"), p.first?.isNumber == true {
                guard ora == nil, let o = leggiOra(p) else { return nil }
                ora = o
            } else if p.first == "+" || p.first == "-" {
                guard scarto == nil, let f = leggiFuso(p) else { return nil }
                scarto = f
            } else if p.allSatisfy({ $0.isASCII && $0.isNumber }) {
                numeri.append(parola)
            } else {
                return nil
            }
        }
        guard let m = mese, numeri.count == 2 else { return nil }
        let anni = numeri.filter { $0.count == 4 }
        let giorni = numeri.filter { $0.count <= 2 }
        guard anni.count == 1, giorni.count == 1, let a = Int(anni[0]), let g = Int(giorni[0]) else { return nil }
        if var o = ora, let pm = pomeriggio {
            guard (1...12).contains(o.0) else { return nil }
            o.0 = o.0 % 12 + (pm ? 12 : 0)
            ora = o
        } else if pomeriggio != nil {
            return nil   // «PM» senza l'ora
        }
        return costruisci(anno: a, mese: m, giorno: g, ora: ora, scarto: scarto)
    }

    /// «12:11», «12:11:05», «9:05».
    static func leggiOra(_ p: String) -> (Int, Int, Int)? {
        let parti = p.split(separator: ":", omittingEmptySubsequences: false)
        guard parti.count == 2 || parti.count == 3,
              parti.allSatisfy({ !$0.isEmpty && $0.count <= 2 && $0.allSatisfy { $0.isASCII && $0.isNumber } }),
              let h = Int(parti[0]), let m = Int(parti[1]) else { return nil }
        let sec = parti.count == 3 ? Int(parti[2]) ?? 99 : 0
        guard (0...23).contains(h), (0...59).contains(m), (0...59).contains(sec) else { return nil }
        return (h, m, sec)
    }

    /// «+0200», «+02:00», «-0500», «+00»: secondi da aggiungere all'ora scritta per avere UTC.
    static func leggiFuso(_ p: String) -> Int? {
        let segno = p.first == "-" ? 1 : -1
        let cifre = p.dropFirst().filter { $0 != ":" }
        guard (cifre.count == 2 || cifre.count == 4), cifre.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        let h = Int(cifre.prefix(2))!
        let m = cifre.count == 4 ? Int(cifre.suffix(2))! : 0
        guard h <= 14, m <= 59 else { return nil }
        return segno * (h * 3600 + m * 60)
    }

    /// «2022-06-04», «2022-06-04T12:11:00Z», «2022-06-04 12:11:00 +0000», «2022-06-04T12:11:00.123+02:00».
    static func leggiISO(_ s: String) -> DataApple? {
        let c = Array(s.unicodeScalars)
        func numero(_ da: Int, _ quante: Int) -> Int? {
            guard da + quante <= c.count else { return nil }
            var v = 0
            for i in da..<(da + quante) {
                guard c[i].isASCII, let d = Int(String(c[i])) else { return nil }
                v = v * 10 + d
            }
            return v
        }
        guard c.count >= 10, let a = numero(0, 4), c[4] == "-", let m = numero(5, 2), c[7] == "-",
              let g = numero(8, 2) else { return nil }
        var i = 10
        var ora: (Int, Int, Int)?
        if i < c.count, c[i] == "T" || c[i] == " " {
            guard let h = numero(i + 1, 2), i + 3 < c.count, c[i + 3] == ":", let mi = numero(i + 4, 2) else {
                return nil
            }
            i += 6
            var sec = 0
            if i < c.count, c[i] == ":" {
                guard let x = numero(i + 1, 2) else { return nil }
                sec = x
                i += 3
                if i < c.count, c[i] == "." {   // frazioni di secondo
                    i += 1
                    while i < c.count, c[i].isASCII, Int(String(c[i])) != nil { i += 1 }
                }
            }
            guard (0...23).contains(h), (0...59).contains(mi), (0...59).contains(sec) else { return nil }
            ora = (h, mi, sec)
        }
        let resto = String(String.UnicodeScalarView(c[i...])).trimmingCharacters(in: .whitespaces)
        var scarto: Int?
        if !resto.isEmpty {
            switch resto.lowercased() {
            case "z", "utc", "gmt": scarto = 0
            default:
                guard let f = leggiFuso(resto) else { return nil }
                scarto = f
            }
        }
        return costruisci(anno: a, mese: m, giorno: g, ora: ora, scarto: scarto)
    }

    static func costruisci(anno: Int, mese: Int, giorno: Int, ora: (Int, Int, Int)?, scarto: Int?) -> DataApple? {
        guard (1900...2100).contains(anno), let gg = Giorno(anno: anno, mese: mese, giorno: giorno) else { return nil }
        guard let o = ora, let f = scarto else { return DataApple(giorno: gg, istante: nil) }
        let secondi = giorniDal1970(anno, mese, giorno) * 86_400 + Int64(o.0 * 3600 + o.1 * 60 + o.2) + Int64(f)
        return DataApple(giorno: gg, istante: secondi)
    }

    /// Giorni dal 1° gennaio 1970 (calendario gregoriano), senza dipendere dal calendario del computer.
    static func giorniDal1970(_ anno: Int, _ mese: Int, _ giorno: Int) -> Int64 {
        let a = Int64(mese <= 2 ? anno - 1 : anno)
        let era = (a >= 0 ? a : a - 399) / 400
        let annoDellEra = a - era * 400
        let m = Int64(mese)
        let giornoDellAnno = (153 * (m + (m > 2 ? -3 : 9)) + 2) / 5 + Int64(giorno) - 1
        let giornoDellEra = annoDellEra * 365 + annoDellEra / 4 - annoDellEra / 100 + giornoDellAnno
        return era * 146_097 + giornoDellEra - 719_468
    }
}

/// Lo «stesso scatto» di Apple (ricerca § A4-A5, spec § 8.1: «si spostano insieme»): la foto, il video della Live
/// Photo, la versione modificata (IMG_E1234), le istruzioni della modifica (IMG_1234.AAE, IMG_O1234.AAE) e il .xmp
/// di icloudpd (IMG_1234.HEIC.xmp). Si riconoscono dal nome, solo nella stessa cartella dello stesso zip: il nome da
/// solo non basta mai fra cartelle o parti diverse (gli stessi nomi si ripetono). [DA VERIFICARE] su un export vero:
/// come privacy.apple.com chiama le versioni modificate e i video delle Live Photo (ricerca § A1, «non verificato»).
public enum ScattoApple {
    /// La chiave dello scatto: il nome senza estensione, senza il «_HEVC» che icloudpd dà al video delle Live Photo,
    /// senza la «E» delle versioni modificate e la «O» delle istruzioni sull'originale; per un .xmp anche senza
    /// l'estensione della foto. In minuscolo: «IMG_1234.HEIC» e «img_1234.mov» sono lo stesso scatto.
    public static func chiave(_ nome: String) -> String {
        var r = Percorsi.radice(Percorsi.nfc(nome))
        if Percorsi.estensione(nome) == "xmp", TipiFile.eMedia(Percorsi.estensione(r)) { r = Percorsi.radice(r) }
        if r.uppercased().hasSuffix("_HEVC") { r = String(r.dropLast(5)) }
        if let numero = numeroDopo(r, ["IMG_E", "IMG_O"]) { r = "IMG_" + numero }
        return r.lowercased()
    }

    /// È la versione modificata di una foto (IMG_E1234)?
    public static func modificata(_ nome: String) -> Bool {
        numeroDopo(Percorsi.radice(Percorsi.nfc(nome)), ["IMG_E"]) != nil
    }

    /// Le cifre dopo uno dei prefissi (maiuscole o minuscole), se il resto del nome è solo cifre.
    static func numeroDopo(_ radice: String, _ prefissi: [String]) -> String? {
        for p in prefissi where radice.uppercased().hasPrefix(p) {
            let resto = radice.dropFirst(p.count)
            if !resto.isEmpty, resto.allSatisfy({ $0.isASCII && $0.isNumber }) { return String(resto) }
        }
        return nil
    }
}

/// Quello che dicono i nomi delle cartelle quando non ci sono gli elenchi di Apple: una cartella di foto qualsiasi,
/// l'esportazione dall'app Foto (che fa una cartella per ogni album o momento), gli zip di iCloud.com.
/// [PROPOSTA] da far confermare a Davide: «Vacanze/Sardegna 2019» diventa l'album «Vacanze – Sardegna 2019», e l'anno (o il
/// giorno) scritto nel nome vale per le foto che non hanno una data propria.
enum CartelleUtente {
    /// Nomi che non dicono niente delle foto: li danno il telefono, la fotocamera, il computer. In minuscolo.
    static let generiche: Set<String> = [
        "dcim", "camera", "camera roll", "camera uploads", "rullino", "rullino foto", "photos", "photo", "foto", "fotografie",
        "all photos", "tutte le foto", "immagini", "immagine", "images", "image", "pictures", "picture", "video", "videos",
        "filmati", "movies", "media", "originals", "originali", "file", "files", "backup", "copia", "download", "downloads",
        "scaricati", "desktop", "scrivania", "documenti", "documents", "google foto", "google photos", "foto google",
        "libreria", "library", "recenti", "recents", "varie", "nuova cartella", "cartella senza titolo", "untitled folder",
        "new folder",
    ]

    /// Parole che possono stare in un nome fatto solo di una data («Foto del 2019», «14 luglio 2019»).
    static let paroleDiData: Set<String> = [
        "del", "di", "dal", "da", "al", "of", "from", "to", "the", "anno", "year", "mese", "month", "giorno", "day",
        "foto", "photo", "photos", "video", "videos", "immagini", "images",
    ]

    /// Parole di un nome che parla della copia, non delle foto: l'anno che c'è accanto è quello della copia.
    static let paroleDiCopia: Set<String> = [
        "backup", "copia", "copy", "export", "exported", "esportazione", "esportate", "esportati", "download", "downloads",
        "scaricate", "scaricati", "takeout", "icloud",
    ]

    /// Il nome lo ha dato un servizio (iCloud.com, privacy.apple.com, Takeout, Google Drive) allo zip o alla cartella: non è
    /// un album, e la data che c'è scritta è quella dello scaricamento.
    static func datoDaUnServizio(_ nome: String) -> Bool {
        let n = nome.lowercased()
        if n.hasPrefix("drive-download-") || n.hasPrefix("takeout-") || NomiGoogle.eRadiceTakeout(nome) { return true }
        if SequenzaParti.eNomeICloudWeb(nome) || SequenzaParti.eCartellaICloud(nome) { return true }
        // Google Drive aggiunge al nome l'ora dello scaricamento: «Vacanze-20240105T101112Z-001»
        return n.range(of: "-[0-9]{8}t[0-9]{6}z(-|$)", options: .regularExpression) != nil
    }

    /// Le parole di un nome, in minuscolo.
    static func parole(_ nome: String) -> [String] {
        nome.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
    }

    static func soloCifre(_ s: String) -> Bool { !s.isEmpty && s.allSatisfy { $0.isASCII && $0.isNumber } }

    /// Cartelle delle fotocamere: «100APPLE», «101CANON», «100_PANA» (tre cifre e cinque lettere maiuscole o cifre) e
    /// «202307_a» (anno e mese).
    static func dellaFotocamera(_ nome: String) -> Bool {
        let c = Array(nome)
        guard c.count == 8, soloCifre(String(c[0..<3])) else { return false }
        if soloCifre(String(c[0..<6])) && c[6] == "_" { return true }
        if c[3].isNumber && (nome.hasPrefix("19") || nome.hasPrefix("20")) { return false }   // «2019MARE»: è un anno
        return c[3...].allSatisfy { $0.isASCII && ($0.isUppercase || $0.isNumber || $0 == "_") }
    }

    /// Il nome dice solo una data («2019», «2019-07», «07 - Luglio», «Foto del 2019») o che è una copia («Foto esportate»)?
    static func soloDataOCopia(_ nome: String) -> Bool {
        parole(nome).allSatisfy { p in
            soloCifre(p) || paroleDiData.contains(p) || paroleDiCopia.contains(p) || DataApple.settimana.contains(p)
                || DataApple.mesi[p] != nil
        }
    }

    /// Il nome dell'album: le cartelle che dicono qualcosa, dalla più esterna («Vacanze – Sardegna 2019»).
    /// `zip`: il nome dello zip in cui sta il file (senza «.zip»); una cartella dentro con lo stesso nome non si ripete.
    static func album(_ cartelle: [String], zip: String?) -> String? {
        var nomi: [String] = []
        for c in (zip.map { [$0] } ?? []) + cartelle {
            let nome = c.trimmingCharacters(in: .whitespaces)
            if nome.isEmpty || nome.hasPrefix(".") || generiche.contains(nome.lowercased()) { continue }
            if datoDaUnServizio(nome) || dellaFotocamera(nome) || soloDataOCopia(nome) || nomi.last == nome { continue }
            nomi.append(nome)
        }
        return nomi.isEmpty ? nil : nomi.joined(separator: " – ")
    }

    /// La data scritta nei nomi delle cartelle, dalla più vicina al file: il giorno («2019-07-14 Mare», «Roma, 14 luglio 2019»),
    /// o almeno l'anno («2019», «Sardegna 2019»). Del nome dello zip vale solo l'anno: il giorno di solito è quello della copia.
    static func data(_ cartelle: [String], zip: String?) -> DataFoto? {
        for nome in cartelle.reversed() where !datoDaUnServizio(nome) && !parlaDiUnaCopia(nome) {
            if let g = giorno(nome) { return DataFoto(giorno: g.testo, fonte: .cartellaGiorno, istante: nil, da: nil) }
            if let a = anno(nome) { return dataConAnno(a) }
        }
        if let z = zip, !datoDaUnServizio(z), !parlaDiUnaCopia(z), let a = anno(z) { return dataConAnno(a) }
        return nil
    }

    static func dataConAnno(_ a: Int) -> DataFoto {
        DataFoto(giorno: String(format: "%04d", a), fonte: .cartellaAnno, istante: nil, da: nil)
    }

    static func parlaDiUnaCopia(_ nome: String) -> Bool { parole(nome).contains(where: { paroleDiCopia.contains($0) }) }

    static func giorno(_ nome: String) -> Giorno? {
        // DataNelNome toglie l'estensione: una cartella non ce l'ha, e «2019.07.14» perderebbe il giorno
        if let g = DataNelNome.giorno(nome + ".cartella") { return g }
        if let d = DataApple.leggi(nome) { return d.giorno }
        // l'app Foto mette davanti il luogo: «Roma, 14 luglio 2019»
        guard let virgola = nome.firstIndex(of: ",") else { return nil }
        return DataApple.leggi(String(nome[nome.index(after: virgola)...]))?.giorno
    }

    /// L'anno, se nel nome ce n'è uno solo e sta all'inizio o alla fine («2019», «2019 Mare», «Sardegna 2019»).
    static func anno(_ nome: String) -> Int? {
        let p = parole(nome)
        let anni = p.filter { $0.count == 4 && soloCifre($0) && ($0.hasPrefix("19") || $0.hasPrefix("20")) }
        guard anni.count == 1, let a = anni.first, p.first == a || p.last == a else { return nil }
        return Int(a)
    }
}
