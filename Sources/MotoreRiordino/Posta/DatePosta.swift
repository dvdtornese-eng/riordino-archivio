// DatePosta.swift
// Le DATE della posta e la riga che apre un messaggio nella mbox (passo 7).
//  - La riga «From »: «From <mittente> <giorno> <mese> <gg> <hh:mm:ss> [fuso] <anno> [fuso]», come la scrive Gmail
//    («From 1234…@xxx Sat May 04 10:00:00 +0000 2019») e come la scrivono gli altri programmi (senza fuso). Apre un
//    messaggio solo se la riga DOPO sembra un'intestazione («Nome: …»): una riga del testo che comincia per «From »
//    con una data dentro non basta. [DA VERIFICARE su un Takeout vero] se Google protegge con «>» le righe «From »
//    dei testi (mboxo/mboxrd): se non lo fa, questa è la difesa.
//  - L'intestazione «Date:» (RFC 5322, anche con le forme vecchie: anno a due cifre, fusi EST/PDT…, senza secondi).
//  - Il giorno e l'ora nel fuso orario del riordino, calcolati qui (stesso risultato su Mac e Linux).

import Foundation

/// Un istante della posta: secondi dal 1970 (UTC) e, se il fuso non era scritto, una nota.
struct IstantePosta: Equatable {
    let secondi: Int64
    var senzaFuso = false
}

enum DatePosta {
    static let mesi = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]
    static let giorni = ["mon", "tue", "wed", "thu", "fri", "sat", "sun"]
    /// Anni che si accettano come veri (fuori: la data è sbagliata e si usa quella della riga «From »).
    static let anniPlausibili = 1971...2099

    // MARK: la riga «From »

    /// La data della riga che apre un messaggio, o nil se la riga non ha la forma giusta.
    static func rigaFrom(_ r: ArraySlice<UInt8>) -> IstantePosta? {
        guard r.count >= 20, r.count <= 1000, r[r.startIndex] == 0x46, r[r.startIndex + 1] == 0x72,
              r[r.startIndex + 2] == 0x6F, r[r.startIndex + 3] == 0x6D, r[r.startIndex + 4] == 0x20 else { return nil }
        let parole = r.split(whereSeparator: { $0 == 0x20 || $0 == 0x09 }).map { String(decoding: $0, as: UTF8.self) }
        // «From», il mittente, poi la data
        guard parole.count >= 6 else { return nil }
        return asctime(Array(parole[2...]))
    }

    /// «Sat May 04 10:00:00 +0000 2019», «Sat May  4 10:00:00 2019», «May 4 10:00:00 2019 GMT».
    static func asctime(_ p: [String]) -> IstantePosta? {
        var i = 0
        if i < p.count, giorni.contains(p[i].lowercased().prefix(3).description), p[i].count <= 9,
           p[i].allSatisfy({ $0.isLetter || $0 == "," }) { i += 1 }
        guard i + 3 < p.count, let mese = mese(p[i]), let giorno = Int(p[i + 1]), (1...31).contains(giorno),
              let (h, m, s) = ora(p[i + 2]) else { return nil }
        var resto = Array(p[(i + 3)...])
        var fuso: Int?
        if let primo = resto.first, primo.count != 4 || !primo.allSatisfy(\.isNumber), let f = fusoOrario(primo) {
            fuso = f
            resto.removeFirst()
        }
        guard let annoTesto = resto.first, annoTesto.count == 4, let anno = Int(annoTesto) else { return nil }
        resto.removeFirst()
        if fuso == nil, let ultimo = resto.first, let f = fusoOrario(ultimo) {
            fuso = f
            resto.removeFirst()
        }
        guard resto.isEmpty, let g = giorniDal1970(anno, mese, giorno) else { return nil }
        let secondi = g * 86_400 + Int64(h * 3600 + m * 60 + s) - Int64(fuso ?? 0)
        return IstantePosta(secondi: secondi, senzaFuso: fuso == nil)
    }

    // MARK: l'intestazione «Date:»

    /// «Sat, 4 May 2019 10:00:00 +0000 (UTC)» e simili. nil se non si capisce o se l'anno non è plausibile.
    static func intestazione(_ testo: String) -> IstantePosta? {
        // i commenti fra parentesi non contano; le virgole sono separatori
        var pulito = ""
        var profondita = 0
        for c in testo {
            if c == "(" { profondita += 1; continue }
            if c == ")" { profondita = max(0, profondita - 1); continue }
            if profondita == 0 { pulito.append(c == "," ? " " : c) }
        }
        var p = pulito.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
        guard !p.isEmpty else { return nil }
        if let primo = p.first, primo.allSatisfy(\.isLetter), giorni.contains(String(primo.lowercased().prefix(3))) {
            p.removeFirst()
        }
        // forma abituale: giorno mese anno ora [fuso]
        if p.count >= 4, let giorno = Int(p[0]), let mese = mese(p[1]), var anno = Int(p[2]), let (h, m, s) = ora(p[3]) {
            if p[2].count == 2 { anno += anno < 50 ? 2000 : 1900 } else if p[2].count == 3 { anno += 1900 }
            var fuso: Int?
            if p.count >= 5 { fuso = fusoOrario(p[4]) }
            guard (1...31).contains(giorno), anniPlausibili.contains(anno), let g = giorniDal1970(anno, mese, giorno) else {
                return nil
            }
            return IstantePosta(secondi: g * 86_400 + Int64(h * 3600 + m * 60 + s) - Int64(fuso ?? 0), senzaFuso: fuso == nil)
        }
        // forma di asctime: mese giorno ora anno
        if let i = asctime(p), anniPlausibili.contains(civile(i.secondi).anno) { return i }
        return nil
    }

    static func mese(_ s: String) -> Int? {
        let t = s.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
        guard t.count >= 3, let i = mesi.firstIndex(of: String(t.prefix(3))) else { return nil }
        return i + 1
    }

    /// «10:00:00» o «10:00» → ore, minuti, secondi.
    static func ora(_ s: String) -> (Int, Int, Int)? {
        let parti = s.split(separator: ":", omittingEmptySubsequences: false)
        guard parti.count == 2 || parti.count == 3, let h = Int(parti[0]), let m = Int(parti[1]),
              (0...23).contains(h), (0...59).contains(m) else { return nil }
        var sec = 0
        if parti.count == 3 {
            guard let x = Int(parti[2].prefix(2)), (0...60).contains(x) else { return nil }
            sec = min(x, 59)
        }
        return (h, m, sec)
    }

    /// Secondi da aggiungere all'UTC: «+0100» → 3600. Le sigle vecchie di RFC 5322 e qualcuna europea; le lettere
    /// militari e le sigle sconosciute valgono UTC (RFC 5322 § 4.3: «-0000», fuso non noto).
    static func fusoOrario(_ s: String) -> Int? {
        if (s.hasPrefix("+") || s.hasPrefix("-")), s.count == 5, let v = Int(s.dropFirst()) {
            let segno = s.hasPrefix("-") ? -1 : 1
            let h = v / 100, m = v % 100
            guard h <= 23, m <= 59 else { return nil }
            return segno * (h * 3600 + m * 60)
        }
        let sigle: [String: Int] = ["UT": 0, "UTC": 0, "GMT": 0, "Z": 0, "EST": -5, "EDT": -4, "CST": -6, "CDT": -5,
                                    "MST": -7, "MDT": -6, "PST": -8, "PDT": -7, "CET": 1, "CEST": 2, "MET": 1, "MEST": 2,
                                    "BST": 1, "WET": 0, "WEST": 1, "EET": 2, "EEST": 3]
        let u = s.uppercased()
        if let h = sigle[u] { return h * 3600 }
        if u.count == 1, u.first!.isLetter { return 0 }
        return nil
    }

    // MARK: calendario

    /// Giorni dal 1970-01-01 (calendario gregoriano), o nil se la data non esiste (31 aprile…).
    static func giorniDal1970(_ anno: Int, _ mese: Int, _ giorno: Int) -> Int64? {
        guard (1...12).contains(mese), giorno >= 1 else { return nil }
        let bisestile = (anno % 4 == 0 && anno % 100 != 0) || anno % 400 == 0
        let lunghezze = [31, bisestile ? 29 : 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31]
        guard giorno <= lunghezze[mese - 1] else { return nil }
        // algoritmo «days from civil» (H. Hinnant)
        let a = Int64(mese <= 2 ? anno - 1 : anno)
        let era = (a >= 0 ? a : a - 399) / 400
        let annoEra = a - era * 400
        let m = Int64(mese)
        let giornoAnno = (153 * (m + (m > 2 ? -3 : 9)) + 2) / 5 + Int64(giorno) - 1
        let giornoEra = annoEra * 365 + annoEra / 4 - annoEra / 100 + giornoAnno
        return era * 146_097 + giornoEra - 719_468
    }

    /// Anno, mese, giorno, ore, minuti, secondi di un istante (secondi dal 1970, già spostati nel fuso voluto).
    static func civile(_ secondi: Int64) -> (anno: Int, mese: Int, giorno: Int, h: Int, m: Int, s: Int) {
        var giorni = secondi / 86_400
        var resto = secondi % 86_400
        if resto < 0 { resto += 86_400; giorni -= 1 }
        let z = giorni + 719_468
        let era = (z >= 0 ? z : z - 146_096) / 146_097
        let giornoEra = z - era * 146_097
        let annoEra = (giornoEra - giornoEra / 1460 + giornoEra / 36_524 - giornoEra / 146_096) / 365
        let giornoAnno = giornoEra - (365 * annoEra + annoEra / 4 - annoEra / 100)
        let mp = (5 * giornoAnno + 2) / 153
        let giorno = Int(giornoAnno - (153 * mp + 2) / 5 + 1)
        let mese = Int(mp < 10 ? mp + 3 : mp - 9)
        let anno = Int(annoEra + era * 400) + (mese <= 2 ? 1 : 0)
        return (anno, mese, giorno, Int(resto / 3600), Int(resto % 3600 / 60), Int(resto % 60))
    }

    /// L'istante nel fuso del riordino: «2019-05-04 12:00:00» e il giorno («2019-05-04») e l'anno.
    static func nelFuso(_ i: IstantePosta, _ fuso: TimeZone) -> (testo: String, giorno: String, anno: Int) {
        let spostamento = fuso.secondsFromGMT(for: Date(timeIntervalSince1970: TimeInterval(i.secondi)))
        let c = civile(i.secondi + Int64(spostamento))
        let giorno = String(format: "%04d-%02d-%02d", c.anno, c.mese, c.giorno)
        return (giorno + String(format: " %02d:%02d:%02d", c.h, c.m, c.s), giorno, c.anno)
    }
}
