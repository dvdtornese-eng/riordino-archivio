// SHA256.swift
// Impronta SHA-256 (FIPS 180-4) scritta da zero, solo Swift: su Linux non c'è CryptoKit e il motore
// usa solo Foundation. Serve a confermare i doppioni (spec § 8.1: «stesso SHA-256», mai il solo nome
// né il solo CRC) e, nei passi successivi, a verificare le copie.
// Si usa a pezzi: `aggiungi` quante volte serve, poi `fine()`.

import Foundation

public struct SHA256: Sendable {
    private var stato: [UInt32] = [
        0x6a09_e667, 0xbb67_ae85, 0x3c6e_f372, 0xa54f_f53a, 0x510e_527f, 0x9b05_688c, 0x1f83_d9ab, 0x5be0_cd19,
    ]
    /// Byte che non riempiono ancora un blocco da 64.
    private var resto: [UInt8] = []
    private var lunghezza: UInt64 = 0

    private static let k: [UInt32] = [
        0x428a_2f98, 0x7137_4491, 0xb5c0_fbcf, 0xe9b5_dba5, 0x3956_c25b, 0x59f1_11f1, 0x923f_82a4, 0xab1c_5ed5,
        0xd807_aa98, 0x1283_5b01, 0x2431_85be, 0x550c_7dc3, 0x72be_5d74, 0x80de_b1fe, 0x9bdc_06a7, 0xc19b_f174,
        0xe49b_69c1, 0xefbe_4786, 0x0fc1_9dc6, 0x240c_a1cc, 0x2de9_2c6f, 0x4a74_84aa, 0x5cb0_a9dc, 0x76f9_88da,
        0x983e_5152, 0xa831_c66d, 0xb003_27c8, 0xbf59_7fc7, 0xc6e0_0bf3, 0xd5a7_9147, 0x06ca_6351, 0x1429_2967,
        0x27b7_0a85, 0x2e1b_2138, 0x4d2c_6dfc, 0x5338_0d13, 0x650a_7354, 0x766a_0abb, 0x81c2_c92e, 0x9272_2c85,
        0xa2bf_e8a1, 0xa81a_664b, 0xc24b_8b70, 0xc76c_51a3, 0xd192_e819, 0xd699_0624, 0xf40e_3585, 0x106a_a070,
        0x19a4_c116, 0x1e37_6c08, 0x2748_774c, 0x34b0_bcb5, 0x391c_0cb3, 0x4ed8_aa4a, 0x5b9c_ca4f, 0x682e_6ff3,
        0x748f_82ee, 0x78a5_636f, 0x84c8_7814, 0x8cc7_0208, 0x90be_fffa, 0xa450_6ceb, 0xbef9_a3f7, 0xc671_78f2,
    ]

    public init() {}

    public mutating func aggiungi(_ byte: [UInt8]) {
        lunghezza &+= UInt64(byte.count)
        var inizio = 0
        if !resto.isEmpty {
            let servono = 64 - resto.count
            if byte.count < servono {
                resto.append(contentsOf: byte)
                return
            }
            resto.append(contentsOf: byte[0..<servono])
            let blocco = resto
            blocco.withUnsafeBufferPointer { comprimi($0, da: 0) }
            resto.removeAll(keepingCapacity: true)
            inizio = servono
        }
        byte.withUnsafeBufferPointer { p in
            while p.count - inizio >= 64 {
                comprimi(p, da: inizio)
                inizio += 64
            }
        }
        if inizio < byte.count { resto.append(contentsOf: byte[inizio...]) }
    }

    /// L'impronta finale (32 byte).
    public mutating func fine() -> [UInt8] {
        let bit = lunghezza &* 8
        var coda: [UInt8] = [0x80]
        let usati = (resto.count + 1) % 64
        coda.append(contentsOf: [UInt8](repeating: 0, count: usati <= 56 ? 56 - usati : 120 - usati))
        for i in (0..<8).reversed() { coda.append(UInt8(truncatingIfNeeded: bit >> (UInt64(i) * 8))) }
        let salvata = lunghezza
        aggiungi(coda)
        lunghezza = salvata
        var uscita: [UInt8] = []
        uscita.reserveCapacity(32)
        for h in stato {
            uscita.append(UInt8(truncatingIfNeeded: h >> 24))
            uscita.append(UInt8(truncatingIfNeeded: h >> 16))
            uscita.append(UInt8(truncatingIfNeeded: h >> 8))
            uscita.append(UInt8(truncatingIfNeeded: h))
        }
        return uscita
    }

    /// L'impronta di un array di byte, in 64 cifre esadecimali minuscole.
    public static func esadecimale(_ byte: [UInt8]) -> String {
        var s = SHA256()
        s.aggiungi(byte)
        return esadecimale(impronta: s.fine())
    }

    public static func esadecimale(impronta: [UInt8]) -> String {
        let cifre = Array("0123456789abcdef".utf8)
        var uscita: [UInt8] = []
        uscita.reserveCapacity(impronta.count * 2)
        for b in impronta {
            uscita.append(cifre[Int(b >> 4)])
            uscita.append(cifre[Int(b & 0x0F)])
        }
        return String(decoding: uscita, as: UTF8.self)
    }

    @inline(__always)
    private static func ruota(_ x: UInt32, _ n: UInt32) -> UInt32 { (x >> n) | (x << (32 - n)) }

    private mutating func comprimi(_ p: UnsafeBufferPointer<UInt8>, da inizio: Int) {
        // le 64 parole del blocco stanno in una memoria temporanea (niente array nuovo a ogni blocco)
        let v = withUnsafeTemporaryAllocation(of: UInt32.self, capacity: 64) { w in
            for i in 0..<16 {
                let j = inizio + i * 4
                w[i] = UInt32(p[j]) << 24 | UInt32(p[j + 1]) << 16 | UInt32(p[j + 2]) << 8 | UInt32(p[j + 3])
            }
            for i in 16..<64 {
                let s0 = Self.ruota(w[i - 15], 7) ^ Self.ruota(w[i - 15], 18) ^ (w[i - 15] >> 3)
                let s1 = Self.ruota(w[i - 2], 17) ^ Self.ruota(w[i - 2], 19) ^ (w[i - 2] >> 10)
                w[i] = w[i - 16] &+ s0 &+ w[i - 7] &+ s1
            }
            var a = stato[0], b = stato[1], c = stato[2], d = stato[3]
            var e = stato[4], f = stato[5], g = stato[6], h = stato[7]
            for i in 0..<64 {
                let s1 = Self.ruota(e, 6) ^ Self.ruota(e, 11) ^ Self.ruota(e, 25)
                let scelta = (e & f) ^ (~e & g)
                let t1 = h &+ s1 &+ scelta &+ Self.k[i] &+ w[i]
                let s0 = Self.ruota(a, 2) ^ Self.ruota(a, 13) ^ Self.ruota(a, 22)
                let maggioranza = (a & b) ^ (a & c) ^ (b & c)
                let t2 = s0 &+ maggioranza
                h = g; g = f; f = e; e = d &+ t1
                d = c; c = b; b = a; a = t1 &+ t2
            }
            return (a, b, c, d, e, f, g, h)
        }
        stato[0] &+= v.0; stato[1] &+= v.1; stato[2] &+= v.2; stato[3] &+= v.3
        stato[4] &+= v.4; stato[5] &+= v.5; stato[6] &+= v.6; stato[7] &+= v.7
    }
}
