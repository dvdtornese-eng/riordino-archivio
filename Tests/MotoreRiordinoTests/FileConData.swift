// FileConData.swift
// Costruisce, byte per byte, foto e video finti con una data scritta dentro: servono alle prove della data nel file.

import Foundation

enum FileConData {
    static func be16(_ v: Int) -> [UInt8] { [UInt8((v >> 8) & 0xFF), UInt8(v & 0xFF)] }
    static func be32(_ v: Int) -> [UInt8] { (0..<4).reversed().map { UInt8((v >> (8 * $0)) & 0xFF) } }
    static func testo(_ s: String) -> [UInt8] { Array(s.utf8) }
    static func zeri(_ n: Int) -> [UInt8] { [UInt8](repeating: 0, count: n) }
    static func unisci(_ pezzi: [UInt8]...) -> [UInt8] { Array(pezzi.joined()) }

    /// Un TIFF: IFD0 → puntatore all'EXIF → `tag` = `data` (19 caratteri, più NUL). Con `soloModifica` niente EXIF: la
    /// data è «DateTime» (0x0132) dell'IFD0, quella dell'ultima modifica.
    static func tiff(_ data: String, intel: Bool = true, tag: Int = 0x9003, soloModifica: Bool = false) -> [UInt8] {
        func n16(_ v: Int) -> [UInt8] { intel ? Array(be16(v).reversed()) : be16(v) }
        func n32(_ v: Int) -> [UInt8] { intel ? Array(be32(v).reversed()) : be32(v) }
        // una voce: tag, tipo, quanti, valore (o scostamento)
        func voce(_ t: Int, _ tipo: Int, _ quanti: Int, _ valore: Int) -> [UInt8] {
            unisci(n16(t), n16(tipo), n32(quanti), n32(valore))
        }
        let testa = unisci(intel ? [0x49, 0x49, 0x2A, 0x00] : [0x4D, 0x4D, 0x00, 0x2A], n32(8))   // IFD0 a 8
        let ifd0 = unisci(n16(1), soloModifica ? voce(0x0132, 2, 20, 26) : voce(0x8769, 4, 1, 26), n32(0))
        let exif = soloModifica ? [] : unisci(n16(1), voce(tag, 2, 20, 44), n32(0))               // a 26; la data a 44
        return unisci(testa, ifd0, exif, testo(data), [0])
    }

    private static let intestazioneEXIF: [UInt8] = [0x45, 0x78, 0x69, 0x66, 0, 0]

    /// Una JPEG: SOI, un segmento JFIF, poi APP1 con l'EXIF, poi EOI.
    static func jpeg(_ tiff: [UInt8]) -> [UInt8] {
        let app1 = unisci(intestazioneEXIF, tiff)
        let jfif: [UInt8] = [0xFF, 0xE0, 0x00, 0x10, 0x4A, 0x46, 0x49, 0x46, 0x00, 0x01, 0x01, 0x00, 0x00, 0x01, 0x00, 0x01, 0x00, 0x00]
        return unisci([0xFF, 0xD8], jfif, [0xFF, 0xE1], be16(app1.count + 2), app1, [0xFF, 0xD9])
    }

    /// Un PNG con il blocco «eXIf» dopo l'intestazione (senza immagine vera: il CRC dei blocchi non si controlla).
    static func png(_ tiff: [UInt8]) -> [UInt8] {
        func blocco(_ tipo: String, _ b: [UInt8]) -> [UInt8] { unisci(be32(b.count), testo(tipo), b, zeri(4)) }
        return unisci([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A], blocco("IHDR", zeri(13)), blocco("tEXt", testo("a")),
                      blocco("eXIf", tiff), blocco("IDAT", [1, 2, 3]), blocco("IEND", []))
    }

    /// Un WebP con il blocco «EXIF» in fondo, dopo un blocco di lunghezza dispari.
    static func webp(_ tiff: [UInt8]) -> [UInt8] {
        func le32(_ v: Int) -> [UInt8] { Array(be32(v).reversed()) }
        func blocco(_ tipo: String, _ b: [UInt8]) -> [UInt8] { unisci(testo(tipo), le32(b.count), b, zeri(b.count % 2)) }
        let dentro = unisci(testo("WEBP"), blocco("VP8 ", [1, 2, 3]), blocco("EXIF", unisci(intestazioneEXIF, tiff)))
        return unisci(testo("RIFF"), le32(dentro.count), dentro)
    }

    /// Un box HEIF/MOV: dimensione (4 byte), tipo (4 caratteri), contenuto.
    static func box(_ tipo: String, _ contenuto: [UInt8]...) -> [UInt8] {
        let dentro = Array(contenuto.joined())
        return unisci(be32(8 + dentro.count), testo(tipo), dentro)
    }

    /// Un HEIC: «meta» elenca due elementi (l'immagine e l'EXIF) e dice dove stanno; l'EXIF è in fondo al file, dopo
    /// `immagine` byte.
    static func heic(_ tiff: [UInt8], immagine: Int = 500, versioneIloc: UInt8 = 1) -> [UInt8] {
        let ftyp = box("ftyp", testo("heic"), zeri(4), testo("mif1heic"))
        let exif = unisci(be32(6), intestazioneEXIF, tiff)
        func infe(_ n: Int, _ tipo: String) -> [UInt8] { box("infe", [2, 0, 0, 0], be16(n), be16(0), testo(tipo), [0]) }
        let iinf = box("iinf", zeri(4), be16(2), infe(1, "hvc1"), infe(2, "Exif"))
        func elemento(_ n: Int, _ da: Int, _ quanti: Int) -> [UInt8] {
            unisci(be16(n), zeri(versioneIloc > 0 ? 2 : 0), be16(0), be16(1), be32(da), be32(quanti))
        }
        func meta(_ inizioDati: Int) -> [UInt8] {
            let iloc = box("iloc", [versioneIloc, 0, 0, 0, 0x44, 0x00], be16(2), elemento(1, inizioDati, immagine),
                           elemento(2, inizioDati + immagine, exif.count))
            return box("meta", zeri(4), box("hdlr", zeri(24)), iinf, iloc)
        }
        let inizioDati = ftyp.count + meta(0).count + 8
        return unisci(ftyp, meta(inizioDati), box("mdat", [UInt8](repeating: 9, count: immagine), exif))
    }

    /// Un video: «ftyp», i dati e «moov» (in fondo, come lo scrivono gli iPhone, o all'inizio) con la creazione di «mvhd»
    /// in secondi dal 1904 e, se c'è, la data scritta dall'iPhone.
    static func mov(creazione1904: Int, dataScritta: String? = nil, dati: Int = 200, moovInFondo: Bool = true) -> [UInt8] {
        let mvhd = box("mvhd", zeri(4), be32(creazione1904), be32(creazione1904), zeri(88))
        var meta: [UInt8] = []
        if let d = dataScritta {
            func chiave(_ s: String) -> [UInt8] { unisci(be32(8 + s.utf8.count), testo("mdta"), testo(s)) }
            func valore(_ n: Int, _ s: String) -> [UInt8] {
                let dato = box("data", be32(1), be32(0), testo(s))
                return unisci(be32(8 + dato.count), be32(n), dato)
            }
            let keys = box("keys", be32(0), be32(2), chiave("com.apple.quicktime.make"), chiave("com.apple.quicktime.creationdate"))
            let ilst = box("ilst", valore(1, "Apple"), valore(2, d))
            meta = box("meta", box("hdlr", zeri(24)), keys, ilst)
        }
        let moov = box("moov", mvhd, meta)
        let ftyp = box("ftyp", testo("qt  "), zeri(4))
        let mdat = box("mdat", [UInt8](repeating: 5, count: dati))
        return moovInFondo ? unisci(ftyp, mdat, moov) : unisci(ftyp, moov, mdat)
    }

    /// Lo stesso, con la creazione in secondi Unix.
    static func movUnix(_ secondi: Int, dataScritta: String? = nil, dati: Int = 200, moovInFondo: Bool = true) -> [UInt8] {
        mov(creazione1904: secondi + 2_082_844_800, dataScritta: dataScritta, dati: dati, moovInFondo: moovInFondo)
    }
}
