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
        while true {
            // sul Mac i dati letti da FileHandle restano nella riserva «autorelease» fino alla fine del giro:
            // senza svuotarla a ogni pezzo, un file da 400 MB letto tutto restava in memoria (misurato: 1,2 GB)
            let pezzo = try senzaAccumulo { () -> [UInt8]? in
                guard let d = try h.read(upToCount: 256 * 1024), !d.isEmpty else { return nil }
                return [UInt8](d)
            }
            guard let p = pezzo else { return }
            if try !ricevi(p) { return }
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

    /// Il file si può leggere a salti (sciolto, o nello zip senza compressione)? Uno compresso solo dall'inizio in avanti.
    func siLeggeASalti(_ e: Elemento) -> Bool {
        guard let v = e.voce else { return true }
        return v.metodo == 0 && !v.cifrata
    }

    /// Dà a `corpo` i byte dell'elemento da leggere a salti (vedi `siLeggeASalti`): serve per trovare poche informazioni in
    /// un file grande senza leggerlo tutto. Un byte che non si legge è come se mancasse: chi cerca non trova.
    func conSalti<T>(_ e: Elemento, _ corpo: (SorgenteByte) -> T) throws -> T {
        if let a = e.archivio, let v = e.voce {
            let z = try zip(a)
            let inizio = try z.inizioDati(v)
            return corpo(SorgenteByte(dimensione: v.dimensioneCompressa) { da, quanti in
                (try? z.leggiByte(da: inizio + da, quanti: quanti)) ?? []
            })
        }
        let h = try FileHandle(forReadingFrom: inventario.cartella.appendingPathComponent(e.percorso))
        defer { try? h.close() }
        return corpo(SorgenteByte(dimensione: e.dimensione) { da, quanti in
            let letti = try? senzaAccumulo { () -> [UInt8] in
                try h.seek(toOffset: da)
                guard let d = try h.read(upToCount: quanti) else { return [] }
                return [UInt8](d)
            }
            return letti ?? []
        })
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

/// Esegue `corpo` svuotando, sul Mac, la riserva «autorelease» di Foundation alla fine: i dati e le stringhe
/// temporanee che Foundation crea (per esempio i pezzi letti da FileHandle) non restano in memoria fino alla fine
/// del programma. Nei cicli lunghi (file da decine di GB, caselle di posta) si chiama a ogni pezzo. Su Linux non c'è
/// la riserva: esegue `corpo` e basta.
@inline(__always)
func senzaAccumulo<T>(_ corpo: () throws -> T) rethrows -> T {
    #if canImport(ObjectiveC)
    return try autoreleasepool(invoking: corpo)
    #else
    return try corpo()
    #endif
}
