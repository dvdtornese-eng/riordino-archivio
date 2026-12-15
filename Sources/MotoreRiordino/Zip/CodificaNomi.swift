// CodificaNomi.swift
// Come sono scritti i nomi dei file dentro uno zip.
// Regola dello zip (APPNOTE): con il bit 11 acceso il nome è UTF-8, altrimenti è nella vecchia
// codifica IBM 437. Molti programmi però scrivono UTF-8 senza accendere il bit: se i byte sono
// UTF-8 valido li leggiamo come UTF-8 e lo segnaliamo.

import Foundation

public enum CodificaNome: String, Codable, Sendable {
    /// Solo caratteri ASCII: nessun dubbio.
    case ascii
    /// UTF-8 con il bit 11 acceso, come vuole la regola.
    case utf8ConFlag = "utf8-con-flag"
    /// UTF-8 valido ma senza il bit 11 (molti programmi fanno così).
    case utf8SenzaFlag = "utf8-senza-flag"
    /// Nome preso dal campo extra «Info-ZIP Unicode Path» (0x7075).
    case campoUnicode = "campo-unicode"
    /// Vecchia codifica IBM 437 (il nome non era UTF-8 valido).
    case cp437
}

enum DecodificaNomi {
    /// I 128 caratteri alti della codifica IBM 437 (byte 0x80…0xFF).
    static let cp437Alti: [Character] = Array(
        "ÇüéâäàåçêëèïîìÄÅ" + "ÉæÆôöòûùÿÖÜ¢£¥₧ƒ" + "áíóúñÑªº¿⌐¬½¼¡«»" + "░▒▓│┤╡╢╖╕╣║╗╝╜╛┐" +
        "└┴┬├─┼╞╟╚╔╩╦╠═╬╧" + "╨╤╥╙╘╒╓╫╪┘┌█▄▌▐▀" + "αßΓπΣσµτΦΘΩδ∞φε∩" + "≡±≥≤⌠⌡÷≈°∙·√ⁿ²■\u{00A0}")

    static func cp437(_ byte: [UInt8]) -> String {
        var s = ""
        s.reserveCapacity(byte.count)
        for b in byte {
            if b < 0x80 { s.append(Character(Unicode.Scalar(b))) } else { s.append(cp437Alti[Int(b - 0x80)]) }
        }
        return s
    }

    static func decodifica(_ byte: [UInt8], flag: UInt16, nomeUnicode: String?) -> (String, CodificaNome) {
        if let u = nomeUnicode { return (u, .campoUnicode) }
        let soloASCII = byte.allSatisfy { $0 < 0x80 }
        if soloASCII { return (String(decoding: byte, as: UTF8.self), .ascii) }
        if flag & 0x0800 != 0 { return (String(decoding: byte, as: UTF8.self), .utf8ConFlag) }
        if let s = String(bytes: byte, encoding: .utf8) { return (s, .utf8SenzaFlag) }
        return (cp437(byte), .cp437)
    }
}
