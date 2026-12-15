// ZipFinto.swift
// Costruisce piccoli zip in memoria, solo per le prove del lettore.
// Segue la regola dello zip (APPNOTE) e permette di creare apposta i casi difficili:
// ZIP64, nomi in varie codifiche, campo Unicode, commento in coda, byte in più all'inizio,
// dati dopo i file («data descriptor»), voci cifrate o con un metodo non gestito.

import Foundation
import CZlib

struct VoceFinta {
    var nome: [UInt8]
    var dati: [UInt8]
    var flag: UInt16 = 0
    /// 0 = senza compressione, 8 = deflate; altri numeri si scrivono così come sono (dati non compressi).
    var metodo: UInt16 = 0
    /// Scrive i campi ZIP64 (dimensioni e posizione in 64 bit) anche se non servirebbero.
    var zip64 = false
    /// Aggiunge il campo «Info-ZIP Unicode Path» (0x7075) con questo nome.
    var nomeUnicode: String?
    /// Se vero, nel campo Unicode si scrive un CRC sbagliato (il campo va ignorato).
    var crcNomeSbagliato = false
    /// Dimensioni e CRC dopo i dati (bit 3).
    var descrittore = false
    /// Scrive un CRC sbagliato nell'elenco dei file.
    var crcSbagliato = false

    init(_ nome: String, _ dati: [UInt8]) {
        self.nome = Array(nome.utf8)
        self.dati = dati
    }

    init(byteNome: [UInt8], _ dati: [UInt8]) {
        self.nome = byteNome
        self.dati = dati
    }
}

struct ZipFinto {
    var voci: [VoceFinta] = []
    /// Byte prima dello zip (come negli zip «autoestraenti»); le posizioni restano quelle dello zip da solo.
    var prefisso: [UInt8] = []
    var commento: [UInt8] = []
    /// Chiude con la fine ZIP64 (record + localizzatore) e i campi a 0xFFFF / 0xFFFFFFFF.
    var fineZip64 = false

    /// Posizione (nello zip senza prefisso) dell'intestazione locale di ogni voce.
    private(set) var posizioniLocali: [Int] = []

    mutating func costruisci() -> [UInt8] {
        var zip: [UInt8] = []
        var centrale: [UInt8] = []
        posizioniLocali = []
        for v in voci {
            let crcVero = crc(v.dati)
            let compressi = v.metodo == 8 ? comprimi(v.dati) : v.dati
            let crcScritto = v.crcSbagliato ? crcVero ^ 0xFFFF_FFFF : crcVero
            var flag = v.flag
            if v.descrittore { flag |= 0x0008 }
            let versione: UInt16 = v.zip64 ? 45 : 20
            let posizione = zip.count
            posizioniLocali.append(posizione)

            var extraUnicode: [UInt8] = []
            if let u = v.nomeUnicode {
                let byteU = Array(u.utf8)
                extraUnicode.u16(0x7075); extraUnicode.u16(UInt16(5 + byteU.count))
                extraUnicode.append(1)
                extraUnicode.u32(v.crcNomeSbagliato ? crc(v.nome) ^ 1 : crc(v.nome))
                extraUnicode.append(contentsOf: byteU)
            }

            // intestazione locale
            var extraLocale: [UInt8] = []
            if v.zip64 {
                extraLocale.u16(0x0001); extraLocale.u16(16)
                extraLocale.u64(v.descrittore ? 0 : UInt64(v.dati.count))
                extraLocale.u64(v.descrittore ? 0 : UInt64(compressi.count))
            }
            extraLocale += extraUnicode
            zip.u32(0x0403_4b50)
            zip.u16(versione); zip.u16(flag); zip.u16(v.metodo)
            zip.u16(0); zip.u16(0x21)                   // 1 gennaio 1980
            zip.u32(v.descrittore ? 0 : crcScritto)
            if v.zip64 {
                zip.u32(0xFFFF_FFFF); zip.u32(0xFFFF_FFFF)
            } else {
                zip.u32(v.descrittore ? 0 : UInt32(compressi.count))
                zip.u32(v.descrittore ? 0 : UInt32(v.dati.count))
            }
            zip.u16(UInt16(v.nome.count)); zip.u16(UInt16(extraLocale.count))
            zip += v.nome
            zip += extraLocale
            zip += compressi
            if v.descrittore {
                zip.u32(0x0807_4b50); zip.u32(crcScritto)
                if v.zip64 { zip.u64(UInt64(compressi.count)); zip.u64(UInt64(v.dati.count)) }
                else { zip.u32(UInt32(compressi.count)); zip.u32(UInt32(v.dati.count)) }
            }

            // voce dell'elenco centrale
            var extraCentrale: [UInt8] = []
            if v.zip64 {
                extraCentrale.u16(0x0001); extraCentrale.u16(24)
                extraCentrale.u64(UInt64(v.dati.count))
                extraCentrale.u64(UInt64(compressi.count))
                extraCentrale.u64(UInt64(posizione))
            }
            extraCentrale += extraUnicode
            centrale.u32(0x0201_4b50)
            centrale.u16(0x031E); centrale.u16(versione); centrale.u16(flag); centrale.u16(v.metodo)
            centrale.u16(0); centrale.u16(0x21)
            centrale.u32(crcScritto)
            if v.zip64 {
                centrale.u32(0xFFFF_FFFF); centrale.u32(0xFFFF_FFFF)
            } else {
                centrale.u32(UInt32(compressi.count)); centrale.u32(UInt32(v.dati.count))
            }
            centrale.u16(UInt16(v.nome.count)); centrale.u16(UInt16(extraCentrale.count)); centrale.u16(0)
            centrale.u16(0); centrale.u16(0); centrale.u32(0)
            centrale.u32(v.zip64 ? 0xFFFF_FFFF : UInt32(posizione))
            centrale += v.nome
            centrale += extraCentrale
        }
        let inizioCentrale = zip.count
        zip += centrale
        if fineZip64 {
            let inizioFine64 = zip.count
            zip.u32(0x0606_4b50); zip.u64(44)
            zip.u16(45); zip.u16(45); zip.u32(0); zip.u32(0)
            zip.u64(UInt64(voci.count)); zip.u64(UInt64(voci.count))
            zip.u64(UInt64(centrale.count)); zip.u64(UInt64(inizioCentrale))
            zip.u32(0x0706_4b50); zip.u32(0); zip.u64(UInt64(inizioFine64)); zip.u32(1)
        }
        zip.u32(0x0605_4b50)
        zip.u16(0); zip.u16(0)
        if fineZip64 {
            zip.u16(0xFFFF); zip.u16(0xFFFF); zip.u32(0xFFFF_FFFF); zip.u32(0xFFFF_FFFF)
        } else {
            zip.u16(UInt16(voci.count)); zip.u16(UInt16(voci.count))
            zip.u32(UInt32(centrale.count)); zip.u32(UInt32(inizioCentrale))
        }
        zip.u16(UInt16(commento.count))
        zip += commento
        return prefisso + zip
    }

    func crc(_ b: [UInt8]) -> UInt32 {
        b.withUnsafeBufferPointer { UInt32(truncatingIfNeeded: crc32(0, $0.baseAddress, uInt($0.count))) }
    }

    /// Deflate «puro» (come dentro gli zip) con la zlib del sistema.
    func comprimi(_ dati: [UInt8]) -> [UInt8] {
        var s = z_stream()
        precondition(deflateInit2_(&s, Z_DEFAULT_COMPRESSION, Z_DEFLATED, -MAX_WBITS, 8, Z_DEFAULT_STRATEGY,
                                   zlibVersion(), Int32(MemoryLayout<z_stream>.size)) == Z_OK)
        defer { deflateEnd(&s) }
        var uscita = [UInt8](repeating: 0, count: Int(deflateBound(&s, uLong(dati.count))) + 64)
        var ingresso = dati
        let prodotti = ingresso.withUnsafeMutableBufferPointer { i in
            uscita.withUnsafeMutableBufferPointer { o -> Int in
                s.next_in = i.baseAddress; s.avail_in = uInt(i.count)
                s.next_out = o.baseAddress; s.avail_out = uInt(o.count)
                precondition(deflate(&s, Z_FINISH) == Z_STREAM_END)
                return o.count - Int(s.avail_out)
            }
        }
        return Array(uscita[0..<prodotti])
    }
}

extension Array where Element == UInt8 {
    mutating func u16(_ v: UInt16) { append(UInt8(v & 0xFF)); append(UInt8(v >> 8)) }
    mutating func u32(_ v: UInt32) { for i in 0..<4 { append(UInt8((v >> (8 * UInt32(i))) & 0xFF)) } }
    mutating func u64(_ v: UInt64) { for i in 0..<8 { append(UInt8((v >> (8 * UInt64(i))) & 0xFF)) } }
}

/// Una cartella temporanea per le prove, cancellata alla fine (è nostra, non dell'utente).
final class CartellaProva {
    let url: URL

    init() throws {
        url = FileManager.default.temporaryDirectory
            .appendingPathComponent("riordino-prova-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    @discardableResult
    func scrivi(_ nome: String, _ byte: [UInt8]) throws -> URL {
        let file = url.appendingPathComponent(nome)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(byte).write(to: file)
        return file
    }

    deinit { try? FileManager.default.removeItem(at: url) }
}

/// Byte ripetitivi (si comprimono bene) ma non tutti uguali.
func byteDiProva(_ quanti: Int, seme: UInt8 = 7) -> [UInt8] {
    (0..<quanti).map { i in UInt8(truncatingIfNeeded: (i / 13) &* 31 &+ Int(seme)) }
}
