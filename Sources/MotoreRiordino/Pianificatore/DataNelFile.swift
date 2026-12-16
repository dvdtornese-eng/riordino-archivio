// DataNelFile.swift
// La data di scatto scritta dentro il file (spec § 8.1): l'EXIF di una JPEG («DateTimeOriginal») e la data di
// creazione del box «mvhd» di un MOV o di un MP4. Si legge solo l'inizio del file: se il box «moov» sta in fondo
// (senza «faststart») la data non si trova e la foto resta com'era, senza questa fonte.

import Foundation

enum DataNelFile {
    /// Quanti byte iniziali leggere di ogni file. Un segmento APP1 (EXIF) può arrivare a 64 KB, più i segmenti prima.
    static let byteDaLeggere = 128 * 1024

    /// Le estensioni da cui si prova a leggere una data.
    static let estensioni: Set<String> = ["jpg", "jpeg", "mov", "mp4", "m4v"]

    /// La data dai primi byte del file. Per le foto l'EXIF non ha fuso e la data è quella scritta; per i video l'istante
    /// è UTC e si porta al fuso del piano.
    static func dataFoto(_ byte: [UInt8], estensione: String, fuso: TimeZone) -> DataFoto? {
        switch estensione {
        case "jpg", "jpeg":
            guard let g = exifGiorno(byte) else { return nil }
            return DataFoto(giorno: g.testo, fonte: .dentroIlFile, istante: nil, da: nil)
        case "mov", "mp4", "m4v":
            guard let istante = creazioneMP4(byte), let g = Giorno.di(istante: istante, fuso: fuso) else { return nil }
            return DataFoto(giorno: g.testo, fonte: .dentroIlFile, istante: istante, da: nil)
        default:
            return nil
        }
    }

    // MARK: - JPEG: EXIF

    /// «DateTimeOriginal» dell'EXIF, poi «DateTimeDigitized», poi «DateTime» dell'immagine. Nil se non c'è o non è valida.
    static func exifGiorno(_ b: [UInt8]) -> Giorno? {
        guard b.count >= 4, b[0] == 0xFF, b[1] == 0xD8 else { return nil }   // SOI: è una JPEG
        var i = 2
        while i + 4 <= b.count {
            guard b[i] == 0xFF else { return nil }
            let marcatore = b[i + 1]
            if marcatore == 0xFF { i += 1; continue }                         // riempimento
            if marcatore == 0x01 || marcatore == 0xD8 || (0xD0...0xD7).contains(marcatore) { i += 2; continue }
            if marcatore == 0xDA { return nil }                               // SOS: l'immagine, l'EXIF viene prima
            let lunghezza = (Int(b[i + 2]) << 8) | Int(b[i + 3])
            guard lunghezza >= 2 else { return nil }
            let inizio = i + 4
            let fine = min(i + 2 + lunghezza, b.count)
            if marcatore == 0xE1, fine - inizio >= 6, Array(b[inizio..<(inizio + 6)]) == [0x45, 0x78, 0x69, 0x66, 0, 0] {
                return exifTIFF(b, da: inizio + 6, fine: fine)
            }
            i += 2 + lunghezza
        }
        return nil
    }

    /// L'intestazione TIFF dentro l'APP1 («II» little endian o «MM» big endian). Gli scostamenti sono da lì.
    static func exifTIFF(_ b: [UInt8], da base: Int, fine: Int) -> Giorno? {
        guard base + 8 <= fine else { return nil }
        let intel: Bool
        if b[base] == 0x49 && b[base + 1] == 0x49 {
            intel = true
        } else if b[base] == 0x4D && b[base + 1] == 0x4D {
            intel = false
        } else {
            return nil
        }
        // numero senza segno di `n` byte in `p` (assoluto), solo se tutto sta dentro l'APP1
        func numero(_ p: Int, _ n: Int) -> Int? {
            guard p >= 0, p + n <= fine else { return nil }
            var v = 0
            for k in 0..<n {
                let posto = intel ? k : n - 1 - k
                v |= Int(b[p + k]) << (8 * posto)
            }
            return v
        }
        // la voce (12 byte) di un tag dentro un IFD, o nil
        func trova(_ ifd: Int, _ tag: Int) -> Int? {
            guard let quante = numero(base + ifd, 2) else { return nil }
            for k in 0..<quante {
                let voce = base + ifd + 2 + 12 * k
                if numero(voce, 2) == tag { return voce }
            }
            return nil
        }
        // il testo ASCII di una voce: inline se sta in 4 byte, altrimenti all'scostamento indicato
        func testo(_ voce: Int) -> [UInt8]? {
            guard numero(voce + 2, 2) == 2, let conta = numero(voce + 4, 4), conta > 0 else { return nil }
            let dove = conta <= 4 ? voce + 8 : base + (numero(voce + 8, 4) ?? -1)
            guard dove >= base, dove + conta <= fine else { return nil }
            return Array(b[dove..<(dove + min(conta, 20))])
        }

        guard let ifd0 = numero(base + 4, 4) else { return nil }
        var testi: [[UInt8]] = []
        if let voceExif = trova(ifd0, 0x8769), let exifIfd = numero(voceExif + 8, 4) {
            if let p = trova(exifIfd, 0x9003), let t = testo(p) { testi.append(t) }   // DateTimeOriginal
            if let p = trova(exifIfd, 0x9004), let t = testo(p) { testi.append(t) }   // DateTimeDigitized
        }
        if let p = trova(ifd0, 0x0132), let t = testo(p) { testi.append(t) }          // DateTime
        for t in testi {
            if let g = giornoDaTesto(t) { return g }
        }
        return nil
    }

    /// «AAAA:MM:GG HH:MM:SS»: si legge solo il giorno. Zeri o date impossibili danno nil.
    static func giornoDaTesto(_ s: [UInt8]) -> Giorno? {
        guard s.count >= 10, s[4] == 0x3A, s[7] == 0x3A else { return nil }
        func cifre(_ a: Int, _ n: Int) -> Int? {
            var v = 0
            for k in a..<(a + n) {
                guard (0x30...0x39).contains(s[k]) else { return nil }
                v = v * 10 + Int(s[k] - 0x30)
            }
            return v
        }
        guard let anno = cifre(0, 4), let mese = cifre(5, 2), let giorno = cifre(8, 2),
              (1900...2100).contains(anno) else { return nil }
        return Giorno(anno: anno, mese: mese, giorno: giorno)
    }

    // MARK: - MOV / MP4: box «mvhd»

    /// Il «creation_time» del box «mvhd» (secondi dal 1 gennaio 1904, UTC) portato in secondi Unix. Nil se è zero.
    static func creazioneMP4(_ b: [UInt8]) -> Int64? {
        guard let moov = riquadro(b, da: 0, fine: b.count, tipo: "moov"),
              let mvhd = riquadro(b, da: moov.inizio, fine: moov.fine, tipo: "mvhd"),
              mvhd.inizio < mvhd.fine else { return nil }
        // «mvhd»: versione (1 byte), flag (3 byte), poi il tempo di creazione: 4 byte, o 8 se la versione è 1
        let lunghezza = b[mvhd.inizio] == 1 ? 8 : 4
        let p = mvhd.inizio + 4
        guard p + lunghezza <= mvhd.fine else { return nil }
        var secondi: UInt64 = 0
        for k in 0..<lunghezza {
            secondi = (secondi << 8) | UInt64(b[p + k])
        }
        guard secondi > 0 else { return nil }
        let unix = Int64(clamping: secondi) - 2_082_844_800   // dal 1904 al 1970, in secondi
        return unix > 0 ? unix : nil
    }

    /// Il primo box di questo tipo fra `da` e `fine`. Il contenuto del box inizia a `inizio` e il box finisce a `fine`.
    static func riquadro(_ b: [UInt8], da: Int, fine: Int, tipo: String) -> (inizio: Int, fine: Int)? {
        let nome = Array(tipo.utf8)
        var p = da
        while p + 8 <= fine {
            var lunghezza = grande(b, p, 4)
            var intestazione = 8
            if lunghezza == 1 {                       // dimensione a 64 bit
                guard p + 16 <= fine else { return nil }
                lunghezza = grande(b, p + 8, 8)
                intestazione = 16
            } else if lunghezza == 0 {                // fino alla fine
                lunghezza = fine - p
            }
            guard lunghezza >= intestazione else { return nil }
            if Array(b[(p + 4)..<(p + 8)]) == nome {
                let finBox = lunghezza > fine - p ? fine : p + lunghezza
                return (p + intestazione, finBox)
            }
            guard lunghezza <= fine - p else { return nil }   // un box che esce dall'inizio letto: qui non si trova più niente
            p += lunghezza
        }
        return nil
    }

    /// Un numero senza segno di `n` byte, big endian, portato in Int senza traboccare.
    static func grande(_ b: [UInt8], _ p: Int, _ n: Int) -> Int {
        var v: UInt64 = 0
        for k in 0..<n {
            v = (v << 8) | UInt64(b[p + k])
        }
        return Int(clamping: v)
    }
}
