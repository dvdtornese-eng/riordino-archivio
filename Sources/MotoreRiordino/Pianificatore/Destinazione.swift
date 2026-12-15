// Destinazione.swift
// Guarda la cartella dove andrà il risultato, SOLO LEGGENDO (spec § 7.1, § 9.4): esiste? è vuota?
// sta dentro il backup? stesso volume del backup? quanto spazio libero c'è? che disco è?
// Non crea la cartella, non ci scrive e non ci lascia nessun file.

import Foundation

enum EsameDestinazione {
    static func esamina(_ destinazione: URL, sorgente: URL) -> InfoDestinazione {
        let fm = FileManager.default
        let dest = risolvi(destinazione)
        let sorg = risolvi(sorgente)
        var isDir: ObjCBool = false
        let esiste = fm.fileExists(atPath: dest.path, isDirectory: &isDir)
        let eCartella = esiste && isDir.boolValue

        var vuota: Bool?
        if eCartella {
            // .DS_Store e simili non contano: per chi guarda, la cartella è vuota
            let contenuto = (try? fm.contentsOfDirectory(atPath: dest.path)) ?? []
            vuota = contenuto.allSatisfy { $0 == ".DS_Store" || $0.hasPrefix("._") }
        }
        // confronto senza maiuscole e con gli accenti in un modo solo: sul Mac il disco di solito non li distingue,
        // e nel dubbio è meglio rifiutare una cartella in più che scrivere dentro il backup
        func chiave(_ p: String) -> String { Percorsi.nfc(p.hasSuffix("/") ? p : p + "/").lowercased() }
        let pd = chiave(dest.path)
        let ps = chiave(sorg.path)
        let dentroIlBackup = pd.hasPrefix(ps)          // anche se sono la stessa cartella
        let contieneIlBackup = ps.hasPrefix(pd)

        // per lo spazio e il volume si guarda la cartella stessa, o la prima cartella sopra che esiste
        var esistente = dest
        while !fm.fileExists(atPath: esistente.path) && esistente.pathComponents.count > 1 {
            esistente = esistente.deletingLastPathComponent()
        }
        let attributiSorgente = try? fm.attributesOfItem(atPath: sorg.path)
        let attributiDest = try? fm.attributesOfItem(atPath: esistente.path)
        var stessoVolume: Bool?
        if let a = (attributiSorgente?[.systemNumber] as? NSNumber)?.uint64Value,
           let b = (attributiDest?[.systemNumber] as? NSNumber)?.uint64Value {
            stessoVolume = a == b
        }
        let scrivibile: Bool? = fm.isWritableFile(atPath: esistente.path)
        var liberi = ((try? fm.attributesOfFileSystem(forPath: esistente.path))?[.systemFreeSize] as? NSNumber)?.uint64Value
        var tipoVolume: String?
        var cloni: Bool?
        #if os(macOS)
        // Sul Mac: lo spazio «per un uso importante» comprende quello che il sistema può liberare da solo.
        if let v = try? esistente.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey,
                                                         .volumeSupportsFileCloningKey]) {
            if let c = v.volumeAvailableCapacityForImportantUsage, c > 0 { liberi = UInt64(c) }
            cloni = v.volumeSupportsFileCloning
        }
        // Il nome del tipo di volume (apfs, exfat…) esiste solo da macOS 13.3: prima resta sconosciuto.
        if #available(macOS 13.3, *),
           let v = try? esistente.resourceValues(forKeys: [.volumeTypeNameKey]) {
            tipoVolume = v.volumeTypeName?.lowercased()
        }
        #endif
        let usabile = (!esiste || eCartella) && !dentroIlBackup && !contieneIlBackup && scrivibile != false
        return InfoDestinazione(percorso: dest.path, esiste: esiste, eCartella: eCartella, vuota: vuota,
                                dentroIlBackup: dentroIlBackup, contieneIlBackup: contieneIlBackup,
                                stessoVolume: stessoVolume, scrivibile: scrivibile, tipoVolume: tipoVolume,
                                cloni: cloni, liberi: liberi, usabile: usabile)
    }

    /// Percorso vero, con i collegamenti risolti anche se la cartella non esiste ancora
    /// (si risolve la prima cartella sopra che esiste e si riattacca il resto: sul Mac /tmp è /private/tmp).
    static func risolvi(_ url: URL) -> URL {
        let fm = FileManager.default
        var base = url.standardizedFileURL
        var coda: [String] = []
        while !fm.fileExists(atPath: base.path) && base.pathComponents.count > 1 {
            coda.insert(base.lastPathComponent, at: 0)
            base = base.deletingLastPathComponent()
        }
        var risolto = base.resolvingSymlinksInPath()
        for c in coda { risolto.appendPathComponent(c) }
        return risolto
    }

    /// Volumi dove i nomi devono evitare i caratteri vietati da Windows (exFAT, FAT, NTFS).
    static func vuoleNomiCompatibili(_ tipoVolume: String?) -> Bool {
        guard let t = tipoVolume else { return false }
        return ["exfat", "msdos", "fat", "fat16", "fat32", "vfat", "ntfs", "ufsd_ntfs"].contains(t)
    }
}
