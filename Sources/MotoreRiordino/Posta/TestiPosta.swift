// TestiPosta.swift
// I TESTI delle intestazioni della posta (passo 7, spec § 8.2): da byte a parole leggibili.
//  - charset: utf-8, us-ascii, iso-8859-1, iso-8859-15 e windows-1252 scritti qui (uguali su Mac e Linux); gli altri
//    li prova Foundation (sul Mac anche per nome IANA); quello che non si sa decodificare resta GREZZO e si segnala;
//  - RFC 2047: le «parole codificate» =?charset?B|Q?…?= (anche più parole di fila con lo stesso charset, che si
//    uniscono prima di decodificare: un carattere UTF-8 può stare a cavallo di due parole);
//  - RFC 2231: i parametri estesi filename*=charset'lingua'%xx… e spezzati filename*0*=…; filename*1=…;
//  - i parametri delle intestazioni strutturate (Content-Type, Content-Disposition), anche scritti male.
// Tutto qui legge soltanto: nessun file, nessuna scrittura.

import Foundation
#if canImport(Darwin)
import CoreFoundation
#endif

/// Un testo decodificato e, se qualcosa non si è potuto leggere bene, il perché (per la colonna «Note»).
struct TestoLetto: Equatable {
    var testo: String
    var note: [String] = []
}

enum Charset {
    /// Nome del charset come lo si confronta: minuscolo, senza spazi e senza la lingua di RFC 2231 («utf-8*it»).
    static func normalizza(_ nome: String) -> String {
        var n = nome.trimmingCharacters(in: .whitespaces).lowercased()
        if let stella = n.firstIndex(of: "*") { n = String(n[..<stella]) }
        if n.hasPrefix("\"") && n.hasSuffix("\"") && n.count >= 2 { n = String(n.dropFirst().dropLast()) }
        return n
    }

    static let utf8: Set<String> = ["utf-8", "utf8"]
    static let ascii: Set<String> = ["us-ascii", "ascii", "ansi_x3.4-1968", "iso646-us", "us"]
    static let latin1: Set<String> = ["iso-8859-1", "iso8859-1", "iso_8859-1", "latin1", "latin-1", "l1", "cp819",
                                      "iso-ir-100", "iso_8859-1:1987"]
    static let latin9: Set<String> = ["iso-8859-15", "iso8859-15", "iso_8859-15", "latin-9", "latin9", "l9"]
    static let cp1252: Set<String> = ["windows-1252", "cp1252", "x-cp1252", "cp-1252"]

    /// windows-1252 da 0x80 a 0x9F (0 = posizione non usata: diventa U+FFFD).
    static let tabella1252: [UInt32] = [
        0x20AC, 0, 0x201A, 0x0192, 0x201E, 0x2026, 0x2020, 0x2021, 0x02C6, 0x2030, 0x0160, 0x2039, 0x0152, 0, 0x017D, 0,
        0, 0x2018, 0x2019, 0x201C, 0x201D, 0x2022, 0x2013, 0x2014, 0x02DC, 0x2122, 0x0161, 0x203A, 0x0153, 0, 0x017E, 0x0178,
    ]

    /// Le otto posizioni dove iso-8859-15 è diverso da iso-8859-1.
    static let differenze15: [UInt8: UInt32] = [
        0xA4: 0x20AC, 0xA6: 0x0160, 0xA8: 0x0161, 0xB4: 0x017D, 0xB8: 0x017E, 0xBC: 0x0152, 0xBD: 0x0153, 0xBE: 0x0178,
    ]

    /// Byte → testo nel charset indicato. nil se il charset non si conosce (il chiamante tiene il testo grezzo).
    static func decodifica<C: Collection>(_ byte: C, charset: String) -> String? where C.Element == UInt8 {
        let n = normalizza(charset)
        if utf8.contains(n) { return String(decoding: byte, as: UTF8.self) }
        if ascii.contains(n) {
            // dichiarato ASCII ma con byte a 8 bit: succede; si prova UTF-8, poi windows-1252
            if byte.allSatisfy({ $0 < 0x80 }) { return String(decoding: byte, as: UTF8.self) }
            return utf8Valido(byte) ?? windows1252(byte)
        }
        if latin1.contains(n) { return String(String.UnicodeScalarView(byte.map { Unicode.Scalar($0) })) }
        if latin9.contains(n) {
            var s = String.UnicodeScalarView()
            for b in byte { s.append(differenze15[b].flatMap(Unicode.Scalar.init) ?? Unicode.Scalar(b)) }
            return String(s)
        }
        if cp1252.contains(n) { return windows1252(byte) }
        return foundation(Data(byte), n)
    }

    static func windows1252<C: Collection>(_ byte: C) -> String where C.Element == UInt8 {
        var s = String.UnicodeScalarView()
        for b in byte {
            if b >= 0x80 && b <= 0x9F {
                let v = tabella1252[Int(b) - 0x80]
                s.append(Unicode.Scalar(v == 0 ? 0xFFFD : v) ?? "\u{FFFD}")
            } else {
                s.append(Unicode.Scalar(b))
            }
        }
        return String(s)
    }

    /// Il testo se i byte sono UTF-8 valido, altrimenti nil.
    static func utf8Valido<C: Collection>(_ byte: C) -> String? where C.Element == UInt8 {
        var restanti = 0
        var minimo: UInt32 = 0
        var valore: UInt32 = 0
        for b in byte {
            if restanti > 0 {
                guard b & 0xC0 == 0x80 else { return nil }
                valore = valore << 6 | UInt32(b & 0x3F)
                restanti -= 1
                if restanti == 0, valore < minimo || (0xD800...0xDFFF).contains(valore) || valore > 0x10FFFF { return nil }
                continue
            }
            switch b {
            case 0x00...0x7F: continue
            case 0xC2...0xDF: restanti = 1; minimo = 0x80; valore = UInt32(b & 0x1F)
            case 0xE0...0xEF: restanti = 2; minimo = 0x800; valore = UInt32(b & 0x0F)
            case 0xF0...0xF4: restanti = 3; minimo = 0x10000; valore = UInt32(b & 0x07)
            default: return nil
            }
        }
        guard restanti == 0 else { return nil }
        return String(decoding: byte, as: UTF8.self)
    }

    /// I charset che Foundation sa leggere (gli stessi nomi su Mac e Linux); sul Mac anche ogni nome IANA che il
    /// sistema conosce. [DA VERIFICARE su un Takeout vero] quali charset rari compaiono davvero.
    static func foundation(_ dati: Data, _ nome: String) -> String? {
        let noti: [String: String.Encoding] = [
            "iso-8859-2": .isoLatin2, "iso8859-2": .isoLatin2, "latin2": .isoLatin2,
            "windows-1250": .windowsCP1250, "cp1250": .windowsCP1250,
            "windows-1251": .windowsCP1251, "cp1251": .windowsCP1251,
            "windows-1253": .windowsCP1253, "cp1253": .windowsCP1253,
            "windows-1254": .windowsCP1254, "cp1254": .windowsCP1254,
            "shift_jis": .shiftJIS, "shift-jis": .shiftJIS, "sjis": .shiftJIS,
            "euc-jp": .japaneseEUC, "iso-2022-jp": .iso2022JP,
            "utf-16": .utf16, "utf-16be": .utf16BigEndian, "utf-16le": .utf16LittleEndian,
            "utf-32": .utf32, "utf-32be": .utf32BigEndian, "utf-32le": .utf32LittleEndian,
            "macintosh": .macOSRoman, "mac": .macOSRoman,
        ]
        if let e = noti[nome] { return String(data: dati, encoding: e) }
        #if canImport(Darwin)
        let cf = CFStringConvertIANACharSetNameToEncoding(nome as CFString)
        if cf != kCFStringEncodingInvalidId {
            let e = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(cf))
            return String(data: dati, encoding: e)
        }
        #endif
        return nil
    }

    /// Byte senza charset dichiarato (intestazioni scritte con byte a 8 bit): UTF-8 se è valido, altrimenti
    /// windows-1252, con la nota.
    static func senzaCharset<C: Collection>(_ byte: C) -> TestoLetto where C.Element == UInt8 {
        if byte.allSatisfy({ $0 < 0x80 }) { return TestoLetto(testo: String(decoding: byte, as: UTF8.self)) }
        if let s = utf8Valido(byte) { return TestoLetto(testo: s) }
        return TestoLetto(testo: windows1252(byte), note: ["intestazione con byte non UTF-8, letta come windows-1252"])
    }
}

// MARK: - RFC 2047

enum ParoleCodificate {
    private enum Pezzo {
        case testo([UInt8])
        case parola(charset: String, byte: [UInt8], grezza: [UInt8])
    }

    /// Decodifica un valore d'intestazione (già senza a capo) con le sue parole codificate.
    static func decodifica(_ valore: [UInt8]) -> TestoLetto {
        var pezzi: [Pezzo] = []
        var testo: [UInt8] = []
        var i = 0
        let n = valore.count
        while i < n {
            if valore[i] == 0x3D, i + 1 < n, valore[i + 1] == 0x3F, let (fine, parola) = leggiParola(valore, da: i) {
                if !testo.isEmpty { pezzi.append(.testo(testo)); testo.removeAll() }
                pezzi.append(parola)
                i = fine
                continue
            }
            testo.append(valore[i])
            i += 1
        }
        if !testo.isEmpty { pezzi.append(.testo(testo)) }

        // fra due parole codificate gli spazi non contano; parole vicine con lo stesso charset si uniscono
        var uniti: [Pezzo] = []
        for (k, p) in pezzi.enumerated() {
            if case .testo(let t) = p, t.allSatisfy({ $0 == 0x20 || $0 == 0x09 }),
               k > 0, k + 1 < pezzi.count, case .parola = pezzi[k - 1], case .parola = pezzi[k + 1] {
                continue
            }
            if case .parola(let c, let b, let g) = p, case .parola(let c0, let b0, let g0)? = uniti.last,
               Charset.normalizza(c) == Charset.normalizza(c0) {
                uniti[uniti.count - 1] = .parola(charset: c0, byte: b0 + b, grezza: g0 + g)
                continue
            }
            uniti.append(p)
        }

        var r = TestoLetto(testo: "")
        for p in uniti {
            switch p {
            case .testo(let t):
                let l = Charset.senzaCharset(t)
                r.testo += l.testo
                r.note += l.note
            case .parola(let c, let b, let g):
                if let s = Charset.decodifica(b, charset: c) {
                    r.testo += s
                } else {
                    r.testo += String(decoding: g, as: UTF8.self)
                    r.note.append("charset sconosciuto «\(Charset.normalizza(c))»: testo lasciato com'era")
                }
            }
        }
        r.note = unici(r.note)
        return r
    }

    /// Legge «=?charset?X?testo?=» a partire da `da`: la fine (dopo «?=») e il pezzo, o nil se non è una parola.
    private static func leggiParola(_ v: [UInt8], da: Int) -> (Int, Pezzo)? {
        var i = da + 2
        let n = v.count
        let inizioCharset = i
        while i < n, v[i] != 0x3F {
            if v[i] <= 0x20 || v[i] >= 0x7F { return nil }
            i += 1
        }
        guard i < n, i > inizioCharset, i + 2 < n, v[i + 2] == 0x3F else { return nil }
        let charset = String(decoding: v[inizioCharset..<i], as: UTF8.self)
        let codifica = v[i + 1] | 0x20   // minuscola
        guard codifica == 0x62 || codifica == 0x71 else { return nil }   // b, q
        let inizioTesto = i + 3
        var j = inizioTesto
        while j + 1 < n, !(v[j] == 0x3F && v[j + 1] == 0x3D) {
            if v[j] == 0x20 || v[j] == 0x09 { return nil }   // una parola codificata non ha spazi
            j += 1
        }
        guard j + 1 < n else { return nil }
        let contenuto = v[inizioTesto..<j]
        let byte: [UInt8]
        if codifica == 0x62 {
            guard let b = Base64.decodificaTutto(contenuto) else { return nil }
            byte = b
        } else {
            byte = quotedQ(contenuto)
        }
        return (j + 2, .parola(charset: charset, byte: byte, grezza: Array(v[da..<(j + 2)])))
    }

    /// La «Q» di RFC 2047: «_» è lo spazio, «=XX» un byte.
    static func quotedQ(_ s: ArraySlice<UInt8>) -> [UInt8] {
        var r: [UInt8] = []
        r.reserveCapacity(s.count)
        var i = s.startIndex
        while i < s.endIndex {
            let c = s[i]
            if c == 0x5F {
                r.append(0x20)
            } else if c == 0x3D, i + 2 < s.endIndex, let a = Esadecimale.valore(s[i + 1]), let b = Esadecimale.valore(s[i + 2]) {
                r.append(a << 4 | b)
                i += 3
                continue
            } else {
                r.append(c)
            }
            i += 1
        }
        return r
    }

    static func unici(_ note: [String]) -> [String] {
        var visti = Set<String>()
        return note.filter { visti.insert($0).inserted }
    }
}

enum Esadecimale {
    static func valore(_ c: UInt8) -> UInt8? {
        switch c {
        case 0x30...0x39: return c - 0x30
        case 0x41...0x46: return c - 0x41 + 10
        case 0x61...0x66: return c - 0x61 + 10
        default: return nil
        }
    }
}

// MARK: - intestazioni strutturate e RFC 2231

/// Un'intestazione come «Content-Type: multipart/mixed; boundary="x"» divisa in valore e parametri.
struct ValoreConParametri {
    /// Il valore principale, minuscolo («multipart/mixed», «attachment»).
    var valore: String
    /// Parametri (nome minuscolo → byte del valore, senza virgolette), così come sono scritti.
    var parametri: [String: [UInt8]] = [:]

    init(_ byte: [UInt8]) {
        var i = 0
        let n = byte.count
        // spazi, tabulazioni e (se l'intestazione arriva ancora piegata) gli a capo
        func spazio(_ b: UInt8) -> Bool { b == 0x20 || b == 0x09 || b == 0x0D || b == 0x0A }
        func saltaSpazi() { while i < n, spazio(byte[i]) { i += 1 } }
        saltaSpazi()
        let inizio = i
        while i < n, byte[i] != 0x3B { i += 1 }
        valore = String(decoding: byte[inizio..<i], as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let commento = valore.firstIndex(of: "(") {
            valore = String(valore[..<commento]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        while i < n {
            i += 1   // il «;»
            saltaSpazi()
            let inizioNome = i
            while i < n, byte[i] != 0x3D, byte[i] != 0x3B { i += 1 }
            let nome = String(decoding: byte[inizioNome..<i], as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
            guard i < n, byte[i] == 0x3D else { continue }   // parametro senza «=»: si ignora
            i += 1
            saltaSpazi()
            var v: [UInt8] = []
            if i < n, byte[i] == 0x22 {
                i += 1
                while i < n, byte[i] != 0x22 {
                    if byte[i] == 0x5C, i + 1 < n { i += 1 }   // \" e \\ dentro le virgolette
                    v.append(byte[i])
                    i += 1
                }
                if i < n { i += 1 }   // la virgoletta che chiude
                while i < n, byte[i] != 0x3B { i += 1 }
            } else {
                // senza virgolette: fino al «;» (anche con spazi dentro, come scrivono certi programmi)
                let inizioV = i
                while i < n, byte[i] != 0x3B { i += 1 }
                var fine = i
                while fine > inizioV, spazio(byte[fine - 1]) { fine -= 1 }
                v = Array(byte[inizioV..<fine])
            }
            if !nome.isEmpty, parametri[nome] == nil { parametri[nome] = v }
        }
    }

    /// Un parametro come testo, con RFC 2231 (esteso e spezzato) e RFC 2047 (parole codificate dentro le virgolette).
    func testo(_ nome: String) -> TestoLetto? {
        if let r = esteso(nome) { return r }
        guard let v = parametri[nome] else { return nil }
        return ParoleCodificate.decodifica(v)
    }

    /// RFC 2231: «nome*=charset'lingua'valore%XX» oppure «nome*0*=…; nome*1=…».
    private func esteso(_ nome: String) -> TestoLetto? {
        var pezzi: [(Int, [UInt8], Bool)] = []
        if let v = parametri[nome + "*"] { pezzi.append((0, v, true)) }
        var k = 0
        while true {
            if let v = parametri["\(nome)*\(k)*"] {
                pezzi.append((k, v, true))
            } else if let v = parametri["\(nome)*\(k)"] {
                pezzi.append((k, v, false))
            } else {
                break
            }
            k += 1
        }
        guard !pezzi.isEmpty else { return nil }
        // «nome*=…» da solo vince; altrimenti i pezzi numerati, in ordine
        if parametri[nome + "*"] != nil { pezzi = [pezzi[0]] }
        var charset: String?
        var byte: [UInt8] = []
        for (indice, (_, v, codificato)) in pezzi.enumerated() {
            var valore = v[...]
            if codificato && indice == 0 {
                // charset'lingua'
                if let a = valore.firstIndex(of: 0x27), let b = valore[(a + 1)...].firstIndex(of: 0x27) {
                    charset = String(decoding: valore[valore.startIndex..<a], as: UTF8.self)
                    valore = valore[(b + 1)...]
                }
            }
            if codificato {
                var j = valore.startIndex
                while j < valore.endIndex {
                    if valore[j] == 0x25, j + 2 < valore.endIndex, let a = Esadecimale.valore(valore[j + 1]),
                       let b = Esadecimale.valore(valore[j + 2]) {
                        byte.append(a << 4 | b)
                        j += 3
                    } else {
                        byte.append(valore[j])
                        j += 1
                    }
                }
            } else {
                byte.append(contentsOf: valore)
            }
        }
        if let c = charset, !c.isEmpty {
            if let s = Charset.decodifica(byte, charset: c) { return TestoLetto(testo: s) }
            var r = Charset.senzaCharset(byte)
            r.note.append("charset sconosciuto «\(Charset.normalizza(c))» nel nome di un allegato")
            return r
        }
        return Charset.senzaCharset(byte)
    }
}

// MARK: - indirizzi

enum Indirizzi {
    /// «Mario Rossi <mario@example.com>» → «Mario Rossi»; «<mario@example.com>» o «mario@example.com» → l'indirizzo.
    /// Per il nome degli allegati (spec § 8.2: «AAAA-MM-GG – mittente – nomefile»).
    static func nomeBreve(_ da: String) -> String {
        let s = da.trimmingCharacters(in: .whitespaces)
        if let a = s.firstIndex(of: "<") {
            var nome = String(s[..<a]).trimmingCharacters(in: .whitespaces)
            if nome.hasPrefix("\"") && nome.hasSuffix("\"") && nome.count >= 2 { nome = String(nome.dropFirst().dropLast()) }
            nome = nome.replacingOccurrences(of: "\\\"", with: "\"").trimmingCharacters(in: .whitespaces)
            if !nome.isEmpty { return nome }
            let dopo = s[s.index(after: a)...]
            let indirizzo = dopo.prefix { $0 != ">" }.trimmingCharacters(in: .whitespaces)
            return indirizzo.isEmpty ? s : indirizzo
        }
        // «mario@example.com (Mario Rossi)»: il commento è il nome
        if let a = s.firstIndex(of: "("), let b = s.lastIndex(of: ")"), a < b {
            let nome = s[s.index(after: a)..<b].trimmingCharacters(in: .whitespaces)
            if !nome.isEmpty { return nome }
        }
        return s
    }
}
