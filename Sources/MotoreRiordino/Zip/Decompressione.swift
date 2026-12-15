// Decompressione.swift
// Il metodo «deflate» degli zip e il CRC-32, con la zlib del sistema (Linux e Mac).
// Solo lettura: qui non si scrive nessun file.

import CZlib

/// Decomprime un flusso «deflate» puro (senza intestazioni zlib), un pezzo alla volta.
final class Decompressore {
    private var flusso = z_stream()
    private(set) var finito = false

    init() throws {
        // -MAX_WBITS = deflate «puro», come dentro gli zip
        let esito = inflateInit2_(&flusso, -MAX_WBITS, zlibVersion(), Int32(MemoryLayout<z_stream>.size))
        guard esito == Z_OK else { throw ErroreZip.datiRovinati("non riesco a preparare la decompressione (zlib \(esito))") }
    }

    deinit { inflateEnd(&flusso) }

    /// Decomprime `ingresso` e passa i byte prodotti a `consegna`, al massimo 64 KB alla volta: anche un file
    /// molto compresso (mille volte) non riempie mai la memoria. `consegna` risponde `false` per fermarsi;
    /// la funzione restituisce `false` se ci si è fermati. Dopo la fine del flusso ignora il resto.
    func aggiungi(_ ingresso: [UInt8], consegna: ([UInt8]) throws -> Bool) throws -> Bool {
        if finito { return true }
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        var copia = ingresso
        var continua = true
        try copia.withUnsafeMutableBufferPointer { pezzo in
            flusso.next_in = pezzo.baseAddress
            flusso.avail_in = uInt(pezzo.count)
            defer { flusso.next_in = nil; flusso.avail_in = 0 }
            while true {
                let (esito, prodotti) = buffer.withUnsafeMutableBufferPointer { dest -> (Int32, Int) in
                    flusso.next_out = dest.baseAddress
                    flusso.avail_out = uInt(dest.count)
                    let e = inflate(&flusso, Z_NO_FLUSH)
                    let n = dest.count - Int(flusso.avail_out)
                    flusso.next_out = nil
                    return (e, n)
                }
                if prodotti > 0, try !consegna(Array(buffer[0..<prodotti])) {
                    continua = false
                    return
                }
                if esito == Z_STREAM_END { finito = true; return }
                if esito == Z_BUF_ERROR { return }  // serve altro ingresso
                guard esito == Z_OK else {
                    throw ErroreZip.datiRovinati("dati compressi rovinati (zlib \(esito))")
                }
                // ingresso finito e uscita non piena: aspetta il pezzo successivo
                if flusso.avail_in == 0 && prodotti < buffer.count { return }
            }
        }
        return continua
    }

    /// Decomprime `ingresso` e restituisce tutti i byte prodotti (solo per pezzi piccoli).
    func aggiungi(_ ingresso: [UInt8]) throws -> [UInt8] {
        var uscita: [UInt8] = []
        _ = try aggiungi(ingresso) { uscita.append(contentsOf: $0); return true }
        return uscita
    }
}

/// CRC-32 come negli zip (stesso polinomio della zlib).
struct CalcoloCRC {
    private(set) var valore: UInt32 = 0

    mutating func aggiungi(_ byte: [UInt8]) {
        guard !byte.isEmpty else { return }
        let nuovo = byte.withUnsafeBufferPointer { p in
            crc32(uLong(valore), p.baseAddress, uInt(p.count))
        }
        valore = UInt32(truncatingIfNeeded: nuovo)
    }

    static func di(_ byte: [UInt8]) -> UInt32 {
        var c = CalcoloCRC()
        c.aggiungi(byte)
        return c.valore
    }
}
