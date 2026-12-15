// TipiFile.swift
// Che tipo di file è: dall'estensione (per contare) e dai primi byte (il «tipo vero»).

import Foundation

public enum TipiFile {
    public static let immagini: Set<String> = [
        "jpg", "jpeg", "jpe", "heic", "heif", "png", "gif", "webp", "tif", "tiff", "bmp", "avif",
        "dng", "cr2", "cr3", "nef", "arw", "raf", "orf", "rw2", "srw", "pef",
    ]
    public static let video: Set<String> = [
        "mp4", "mov", "m4v", "3gp", "3g2", "avi", "mkv", "mts", "m2ts", "mpg", "mpeg", "wmv", "webm",
        "mp", "mv",   // Motion Photo dei telefoni Pixel
    ]

    public static func eImmagine(_ estensione: String) -> Bool { immagini.contains(estensione) }
    public static func eVideo(_ estensione: String) -> Bool { video.contains(estensione) }
    public static func eMedia(_ estensione: String) -> Bool { eImmagine(estensione) || eVideo(estensione) }

    /// Categoria di un documento (per la vista «Documenti per tipo» e per contare Drive).
    public static func categoria(_ estensione: String) -> String {
        switch estensione {
        case "pdf": return "PDF"
        case "doc", "docx", "odt", "pages", "rtf": return "Documenti di testo"
        case "xls", "xlsx", "ods", "numbers", "csv": return "Fogli di calcolo"
        case "ppt", "pptx", "odp", "key": return "Presentazioni"
        case "txt", "md": return "Testo semplice"
        case "zip", "rar", "7z", "tar", "gz", "tgz": return "Archivi compressi"
        case "mp3", "m4a", "wav", "aac", "flac", "ogg": return "Audio"
        default:
            if eImmagine(estensione) { return "Immagini" }
            if eVideo(estensione) { return "Video" }
            return "Altro"
        }
    }

    /// Il tipo vero di un'immagine dai primi byte (non dall'estensione).
    public enum TipoVero: String, Codable, Sendable {
        case jpeg, png, gif, heic, avif, webp, tiff, video, sconosciuto
    }

    public static func tipoVero(_ b: [UInt8]) -> TipoVero {
        func inizia(_ firma: [UInt8], da: Int = 0) -> Bool {
            b.count >= da + firma.count && Array(b[da..<(da + firma.count)]) == firma
        }
        if inizia([0xFF, 0xD8, 0xFF]) { return .jpeg }
        if inizia([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) { return .png }
        if inizia(Array("GIF8".utf8)) { return .gif }
        if inizia(Array("RIFF".utf8)), inizia(Array("WEBP".utf8), da: 8) { return .webp }
        if inizia([0x49, 0x49, 0x2A, 0x00]) || inizia([0x4D, 0x4D, 0x00, 0x2A]) { return .tiff }
        if inizia(Array("ftyp".utf8), da: 4), b.count >= 12 {
            let marca = String(decoding: b[8..<12], as: UTF8.self)
            if ["heic", "heix", "hevc", "heim", "heis", "mif1", "msf1"].contains(marca) { return .heic }
            if ["avif", "avis"].contains(marca) { return .avif }
            return .video
        }
        return .sconosciuto
    }

    /// Tipi vero attesi per l'estensione di un'immagine; nil se non si controlla.
    static func attesi(_ estensione: String) -> Set<TipoVero>? {
        switch estensione {
        case "jpg", "jpeg", "jpe": return [.jpeg]
        case "heic", "heif": return [.heic]
        case "png": return [.png]
        case "gif": return [.gif]
        case "webp": return [.webp]
        case "avif": return [.avif]
        default: return nil
        }
    }

    /// L'estensione non corrisponde al contenuto (per esempio un JPEG chiamato .heic)?
    public static func estensioneSbagliata(_ estensione: String, primiByte: [UInt8]) -> Bool {
        guard let attesi = attesi(estensione) else { return false }
        let vero = tipoVero(primiByte)
        return vero != .sconosciuto && !attesi.contains(vero)
    }
}
