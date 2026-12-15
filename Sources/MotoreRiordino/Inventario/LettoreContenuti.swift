// LettoreContenuti.swift
// Legge il contenuto (o solo l'inizio) di un elemento dell'inventario, che sia un file sciolto
// o un file dentro uno zip. Solo lettura.

import Foundation

public final class LettoreContenuti {
    private let inventario: Inventario
    private var zipAperti: [Int: LettoreZip] = [:]

    public init(_ inventario: Inventario) {
        self.inventario = inventario
    }

    /// Passa il contenuto a pezzi a `ricevi` (che risponde `false` per fermarsi).
    public func scorri(_ e: Elemento, _ ricevi: ([UInt8]) throws -> Bool) throws {
        if let a = e.archivio, let v = e.voce {
            try zip(a).scorri(v, ricevi)
            return
        }
        let url = inventario.cartella.appendingPathComponent(e.percorso)
        let h = try FileHandle(forReadingFrom: url)
        defer { try? h.close() }
        while let d = try h.read(upToCount: 256 * 1024), !d.isEmpty {
            if try !ricevi([UInt8](d)) { return }
        }
    }

    /// Il contenuto intero, oppure solo i primi `massimo` byte.
    public func leggi(_ e: Elemento, massimo: Int? = nil) throws -> [UInt8] {
        if let a = e.archivio, let v = e.voce { return try zip(a).leggi(v, massimo: massimo) }
        var risultato: [UInt8] = []
        try scorri(e) { pezzo in
            risultato.append(contentsOf: pezzo)
            if let m = massimo, risultato.count >= m {
                risultato.removeLast(risultato.count - m)
                return false
            }
            return true
        }
        return risultato
    }

    /// CRC-32 del contenuto (per gli zip è già scritto nell'elenco).
    public func crc(_ e: Elemento) throws -> UInt32 {
        if let c = e.crc { return c }
        var calcolo = CalcoloCRC()
        try scorri(e) { calcolo.aggiungi($0); return true }
        return calcolo.valore
    }

    private func zip(_ indice: Int) throws -> LettoreZip {
        if let z = zipAperti[indice] { return z }
        let url = inventario.cartella.appendingPathComponent(inventario.archivi[indice].nome)
        let z = try LettoreZip(url: url)
        zipAperti[indice] = z
        return z
    }
}
