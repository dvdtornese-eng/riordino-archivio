// DataNelFile.swift
// La data di scatto scritta DENTRO il file (spec § 8.1), quando le altre fonti non la sanno. Solo lettura.
//
// Il formato si riconosce dai primi byte, non dall'estensione (un JPEG chiamato .HEIC si legge lo stesso):
//   JPEG                         EXIF nel segmento APP1
//   HEIC, HEIF, AVIF             EXIF nell'elemento «Exif» del box «meta» (iinf + iloc)
//   PNG, WebP                    EXIF nel blocco «eXIf» / «EXIF»
//   TIFF, DNG e altri RAW        i dati EXIF sono quelli del TIFF stesso
//   MOV, MP4, M4V, 3GP           «com.apple.quicktime.creationdate» (il giorno com'è scritto sull'iPhone), poi la data
//                                di creazione del box «mvhd» (in UTC), ovunque stia «moov», anche in fondo
// Le foto senza queste informazioni (GIF, PNG ripuliti…) restano senza data da questa fonte.
//
// Il file si legge a salti (SorgenteByte): anche di un video da 10 GB si leggono pochi KB. Di un file compresso in uno
// zip si può leggere solo in avanti: per i video lo fa CercatoreMoov, senza tenere il video in memoria.

import Foundation

/// I byte di un file da leggere a salti: da dove e quanti (di meno se il file finisce prima, nessuno se non si legge).
struct SorgenteByte {
    let dimensione: UInt64
    private let lettura: (UInt64, Int) -> [UInt8]

    init(dimensione: UInt64, lettura: @escaping (UInt64, Int) -> [UInt8]) {
        self.dimensione = dimensione
        self.lettura = lettura
    }

    init(_ byte: [UInt8]) {
        self.init(dimensione: UInt64(byte.count)) { da, quanti in
            let inizio = Int(da)
            return Array(byte[inizio..<(inizio + quanti)])
        }
    }

    func leggi(_ da: UInt64, _ quanti: Int) -> [UInt8] {
        guard quanti > 0, da < dimensione else { return [] }
        return lettura(da, Int(min(UInt64(quanti), dimensione - da)))
    }

    /// I byte da `da` a `fine`, al più `massimo`.
    func leggi(da: UInt64, fine: UInt64, massimo: Int) -> [UInt8] {
        guard fine > da else { return [] }
        return leggi(da, Int(min(UInt64(massimo), fine - da)))
    }
}

enum DataNelFile {
    /// Una data trovata dentro il file.
    struct Trovata: Equatable {
        let giorno: Giorno
        /// Istante in secondi Unix, se la data è in UTC (box «mvhd» dei video).
        let istante: Int64?
        /// Vero se è proprio la data dello scatto (EXIF «DateTimeOriginal», data scritta dall'iPhone); falso se può essere
        /// quella di una modifica o di un'esportazione («DateTime» dell'immagine, creazione del contenitore video).
        let sicura: Bool
    }

    /// I primi byte che bastano per una JPEG e per capire il formato: un segmento APP1 (EXIF) può arrivare a 64 KB, più
    /// i segmenti prima.
    static let byteDaLeggere = 128 * 1024
    /// Un'immagine compressa in uno zip si legge intera solo fino a questa dimensione.
    static let massimoImmagine: UInt64 = 64_000_000
    /// Il box «moov» di un video compresso in uno zip si tiene in memoria al più fino a qui.
    static let massimoMoov = 32_000_000
    private static let massimoEXIF = 256 * 1024

    /// Le estensioni da cui si prova a leggere una data (le altre non hanno una data dentro, o non si sa leggere).
    static let estensioni: Set<String> = [
        "jpg", "jpeg", "jpe", "heic", "heif", "avif", "png", "webp", "tif", "tiff",
        "dng", "cr2", "nef", "arw", "orf", "rw2", "srw", "pef",
        "mov", "mp4", "m4v", "3gp", "3g2", "mp", "mv",
    ]

    /// Il formato, dai primi byte.
    enum Formato { case jpeg, heif, png, webp, tiff, video }

    static func formato(_ b: [UInt8]) -> Formato? {
        switch TipiFile.tipoVero(b) {
        case .jpeg: return .jpeg
        case .heic, .avif: return .heif
        case .png: return .png
        case .webp: return .webp
        case .tiff: return .tiff
        case .gif: return nil
        case .video:
            // i RAW Canon .CR3 hanno lo stesso contenitore, ma non sono video: la loro data non si legge qui
            return Array(b[8..<12]) == Array("crx ".utf8) ? nil : .video
        case .sconosciuto:
            guard b.count >= 8 else { return nil }
            // RAW Olympus (IIRO, IIRS) e Panasonic (IIU): un TIFF con un altro numero di riconoscimento
            if b[0] == 0x49, b[1] == 0x49, (b[2] == 0x52 && (b[3] == 0x4F || b[3] == 0x53)) || (b[2] == 0x55 && b[3] == 0) {
                return .tiff
            }
            // i MOV vecchi non cominciano con «ftyp»
            let primo = sigla(b, 4)
            return ["moov", "mdat", "wide", "free", "skip", "pnot"].contains { sigla($0) == primo } ? .video : nil
        }
    }

    /// La data scritta dentro un file che si può leggere a salti.
    static func trova(_ s: SorgenteByte, fuso: TimeZone) -> Trovata? {
        guard let f = formato(s.leggi(0, 32)) else { return nil }
        switch f {
        case .jpeg: return exifJPEG(s.leggi(0, byteDaLeggere))
        case .heif: return exifHEIF(s)
        case .png: return exifPNG(s)
        case .webp: return exifWebP(s)
        case .tiff: return exifTIFF(s)
        case .video:
            var moov: SorgenteByte?
            riquadri(s, da: 0, fine: s.dimensione) { tipo, inizio, fine in
                guard tipo == sigla("moov") else { return true }
                moov = SorgenteByte(dimensione: fine - inizio) { da, quanti in s.leggi(inizio + da, quanti) }
                return false
            }
            return moov.flatMap { dataVideo(moov: $0, fuso: fuso) }
        }
    }

    // MARK: - JPEG: EXIF

    /// L'EXIF di una JPEG, dai suoi primi byte. Nil se non c'è o non ha una data valida.
    static func exifJPEG(_ b: [UInt8]) -> Trovata? {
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
            if marcatore == 0xE1, fine - inizio >= 6, Array(b[inizio..<(inizio + 6)]) == intestazioneEXIF {
                return exifTIFF(SorgenteByte(Array(b[(inizio + 6)..<fine])))
            }
            i += 2 + lunghezza
        }
        return nil
    }

    /// «Exif» e due zeri: viene prima del TIFF nelle JPEG (e a volte anche altrove).
    private static let intestazioneEXIF: [UInt8] = [0x45, 0x78, 0x69, 0x66, 0, 0]

    // MARK: - TIFF: la struttura dell'EXIF

    /// L'EXIF comincia come un TIFF («II» little endian o «MM» big endian) e gli scostamenti partono da lì.
    /// «DateTimeOriginal», poi «DateTimeDigitized», poi «DateTime» dell'immagine (che può essere quella di una modifica).
    static func exifTIFF(_ s: SorgenteByte) -> Trovata? {
        let testa = s.leggi(0, 8)
        guard testa.count == 8 else { return nil }
        let intel: Bool
        if testa[0] == 0x49 && testa[1] == 0x49 {
            intel = true
        } else if testa[0] == 0x4D && testa[1] == 0x4D {
            intel = false
        } else {
            return nil
        }
        // numero senza segno di `n` byte in `p`
        func numero(_ b: [UInt8], _ p: Int, _ n: Int) -> Int {
            var v = 0
            for k in 0..<n { v |= Int(b[p + k]) << (8 * (intel ? k : n - 1 - k)) }
            return v
        }
        // le voci (12 byte l'una) di un IFD
        func voci(_ ifd: Int) -> [[UInt8]] {
            let conta = s.leggi(UInt64(ifd), 2)
            guard ifd >= 8, conta.count == 2 else { return [] }
            let quante = numero(conta, 0, 2)
            let b = s.leggi(UInt64(ifd + 2), 12 * quante)
            return (0..<(b.count / 12)).map { Array(b[(12 * $0)..<(12 * $0 + 12)]) }
        }
        func voce(_ elenco: [[UInt8]], _ tag: Int) -> [UInt8]? { elenco.first { numero($0, 0, 2) == tag } }
        // il testo ASCII di una voce: lì dentro se sta in 4 byte, altrimenti allo scostamento indicato
        func giorno(_ elenco: [[UInt8]], _ tag: Int) -> Giorno? {
            guard let v = voce(elenco, tag), numero(v, 2, 2) == 2 else { return nil }
            let conta = numero(v, 4, 4)
            guard conta > 4 else { return nil }
            return giornoDaTesto(s.leggi(UInt64(numero(v, 8, 4)), min(conta, 20)))
        }

        let ifd0 = voci(numero(testa, 4, 4))
        if let puntatore = voce(ifd0, 0x8769) {
            let exif = voci(numero(puntatore, 8, 4))
            if let g = giorno(exif, 0x9003) ?? giorno(exif, 0x9004) {   // DateTimeOriginal, DateTimeDigitized
                return Trovata(giorno: g, istante: nil, sicura: true)
            }
        }
        return giorno(ifd0, 0x0132).map { Trovata(giorno: $0, istante: nil, sicura: false) }   // DateTime
    }

    /// «AAAA:MM:GG HH:MM:SS» (EXIF) o «AAAA-MM-GGTHH:MM:SS» (QuickTime): si legge solo il giorno. Zeri, date impossibili
    /// e date messe al posto di una che manca danno nil.
    static func giornoDaTesto(_ s: [UInt8]) -> Giorno? {
        guard s.count >= 10, s[4] == s[7], s[4] == 0x3A || s[4] == 0x2D else { return nil }
        func cifre(_ a: Int, _ n: Int) -> Int? {
            var v = 0
            for k in a..<(a + n) {
                guard (0x30...0x39).contains(s[k]) else { return nil }
                v = v * 10 + Int(s[k] - 0x30)
            }
            return v
        }
        guard let anno = cifre(0, 4), let mese = cifre(5, 2), let giorno = cifre(8, 2),
              (1900...2100).contains(anno), let g = Giorno(anno: anno, mese: mese, giorno: giorno) else { return nil }
        return dateFinte.contains(g.testo) ? nil : g
    }

    /// I giorni «zero» degli orologi: chi non sa la data scrive questi (1904 QuickTime, 1970 Unix, 1980 FAT).
    static let dateFinte: Set<String> = ["1904-01-01", "1970-01-01", "1980-01-01"]

    // MARK: - HEIC, HEIF, AVIF

    /// Il box «meta» elenca gli elementi del file (iinf) e dove stanno (iloc): uno è l'EXIF.
    static func exifHEIF(_ s: SorgenteByte) -> Trovata? {
        var meta: [UInt8] = []
        riquadri(s, da: 0, fine: s.dimensione) { tipo, inizio, fine in
            guard tipo == sigla("meta") else { return true }
            meta = s.leggi(da: inizio + 4, fine: fine, massimo: 4_000_000)   // dopo versione e flag
            return false
        }
        let dentro = SorgenteByte(meta)
        var iinf: [UInt8] = []
        var iloc: [UInt8] = []
        riquadri(dentro, da: 0, fine: dentro.dimensione) { tipo, inizio, fine in
            if tipo == sigla("iinf") { iinf = dentro.leggi(da: inizio, fine: fine, massimo: meta.count) }
            if tipo == sigla("iloc") { iloc = dentro.leggi(da: inizio, fine: fine, massimo: meta.count) }
            return iinf.isEmpty || iloc.isEmpty
        }
        guard let elemento = elementoEXIF(iinf), let posto = postoDellElemento(elemento, iloc) else { return nil }
        let b = s.leggi(UInt64(posto.da), min(posto.quanti, massimoEXIF))
        // 4 byte dicono quanti saltarne prima del TIFF (di solito 6, l'intestazione «Exif»)
        guard b.count > 12 else { return nil }
        let salto = 4 + grande(b, 0, 4)
        guard salto + 8 <= b.count else { return nil }
        return exifTIFF(SorgenteByte(Array(b[salto...])))
    }

    /// Il numero dell'elemento di tipo «Exif» nel box «iinf».
    static func elementoEXIF(_ iinf: [UInt8]) -> Int? {
        guard iinf.count >= 8 else { return nil }
        let s = SorgenteByte(iinf)
        var trovato: Int?
        // versione e flag (4 byte), poi quanti elementi: 2 byte, o 4 dalla versione 1
        riquadri(s, da: iinf[0] == 0 ? 6 : 8, fine: s.dimensione) { tipo, inizio, fine in
            let b = s.leggi(da: inizio, fine: fine, massimo: 14)
            guard tipo == sigla("infe"), b.count >= 12, b[0] >= 2 else { return true }
            // versione 2: numero a 2 byte; versione 3: a 4 byte; poi 2 byte di protezione e il tipo
            let lungo = b[0] == 2 ? 2 : 4
            guard b.count >= 10 + lungo, sigla(b, 6 + lungo) == sigla("Exif") else { return true }
            trovato = grande(b, 4, lungo)
            return false
        }
        return trovato
    }

    /// Dove sta un elemento nel file (il suo primo pezzo), dal box «iloc». Nil se non è nel file così com'è.
    static func postoDellElemento(_ elemento: Int, _ iloc: [UInt8]) -> (da: Int, quanti: Int)? {
        guard iloc.count >= 8 else { return nil }
        let versione = iloc[0]
        let lungoPosto = Int(iloc[4] >> 4), lungoQuanti = Int(iloc[4] & 0x0F)
        let lungoBase = Int(iloc[5] >> 4), lungoIndice = versione == 0 ? 0 : Int(iloc[5] & 0x0F)
        guard versione <= 2, lungoQuanti > 0,
              [lungoPosto, lungoQuanti, lungoBase, lungoIndice].allSatisfy({ [0, 4, 8].contains($0) }) else { return nil }
        var p = 6
        func campo(_ n: Int) -> Int? {
            guard p + n <= iloc.count else { return nil }
            defer { p += n }
            return grande(iloc, p, n)
        }
        guard let quanti = campo(versione < 2 ? 2 : 4) else { return nil }
        for _ in 0..<quanti {
            guard let numero = campo(versione < 2 ? 2 : 4) else { return nil }
            var costruzione = 0
            if versione > 0 {
                guard let c = campo(2) else { return nil }
                costruzione = c & 0x0F
            }
            guard campo(2) != nil, let base = campo(lungoBase), let pezzi = campo(2) else { return nil }
            var primo: (Int, Int)?
            for _ in 0..<pezzi {
                guard campo(lungoIndice) != nil, let da = campo(lungoPosto), let quanti = campo(lungoQuanti) else { return nil }
                if primo == nil { primo = (da, quanti) }
            }
            guard numero == elemento else { continue }
            guard costruzione == 0, let q = primo, q.1 > 0, base < Int.max / 2, q.0 < Int.max / 2 else { return nil }
            return (base + q.0, q.1)
        }
        return nil
    }

    // MARK: - PNG e WebP

    /// Il blocco «eXIf» di un PNG (lo scrivono anche le istantanee dello schermo dell'iPhone).
    static func exifPNG(_ s: SorgenteByte) -> Trovata? {
        var p: UInt64 = 8   // dopo la firma
        for _ in 0..<20_000 {
            let testa = s.leggi(p, 8)
            guard testa.count == 8, sigla(testa, 4) != sigla("IEND") else { return nil }
            let lunghezza = grande(testa, 0, 4)
            if sigla(testa, 4) == sigla("eXIf") {
                return exifTIFF(SorgenteByte(s.leggi(p + 8, min(lunghezza, massimoEXIF))))
            }
            p += 12 + UInt64(lunghezza)   // lunghezza, tipo, contenuto, CRC
        }
        return nil
    }

    /// Il blocco «EXIF» di un WebP (di solito in fondo).
    static func exifWebP(_ s: SorgenteByte) -> Trovata? {
        var p: UInt64 = 12   // dopo «RIFF», dimensione, «WEBP»
        for _ in 0..<20_000 {
            let testa = s.leggi(p, 8)
            guard testa.count == 8 else { return nil }
            let lunghezza = Int(testa[4]) | Int(testa[5]) << 8 | Int(testa[6]) << 16 | Int(testa[7]) << 24
            if sigla(testa, 0) == sigla("EXIF") {
                let b = s.leggi(p + 8, min(lunghezza, massimoEXIF))
                let conIntestazione = b.count >= 6 && Array(b[0..<6]) == intestazioneEXIF
                return exifTIFF(SorgenteByte(conIntestazione ? Array(b[6...]) : b))
            }
            p += 8 + UInt64(lunghezza) + UInt64(lunghezza & 1)   // i blocchi dispari hanno un byte in più
        }
        return nil
    }

    // MARK: - MOV e MP4

    /// La data di un video dal contenuto del suo box «moov»: prima quella scritta dall'iPhone («…creationdate», con il
    /// giorno del posto in cui si è filmato, che resta anche dopo un'esportazione), poi la creazione del box «mvhd».
    static func dataVideo(moov s: SorgenteByte, fuso: TimeZone) -> Trovata? {
        var istante: Int64?
        var scritta: Giorno?
        riquadri(s, da: 0, fine: s.dimensione) { tipo, inizio, fine in
            if tipo == sigla("mvhd") { istante = creazione(mvhd: s.leggi(da: inizio, fine: fine, massimo: 16)) }
            if tipo == sigla("meta") { scritta = creazioneQuickTime(s.leggi(da: inizio, fine: fine, massimo: 1_000_000)) }
            return scritta == nil
        }
        if let g = scritta { return Trovata(giorno: g, istante: nil, sicura: true) }
        guard let i = istante, let g = Giorno.di(istante: i, fuso: fuso) else { return nil }
        return Trovata(giorno: g, istante: i, sicura: false)
    }

    /// Il tempo di creazione del box «mvhd» in secondi Unix. È scritto in secondi dal 1904, in UTC; certi apparecchi lo
    /// scrivono già dal 1970. Prima del 1990 non c'erano questi file: è un orologio mai regolato, non una data.
    static func creazione(mvhd b: [UInt8]) -> Int64? {
        // versione (1 byte), flag (3 byte), poi il tempo: 4 byte, o 8 se la versione è 1
        guard let versione = b.first else { return nil }
        let lunghezza = versione == 1 ? 8 : 4
        guard b.count >= 4 + lunghezza else { return nil }
        let secondi = grande(b, 4, lunghezza)
        let dal1904 = 2_082_844_800
        let unix = secondi >= dal1904 ? secondi - dal1904 : secondi
        return (631_152_000..<4_133_980_800).contains(unix) ? Int64(unix) : nil   // dal 1990 al 2100
    }

    /// «com.apple.quicktime.creationdate» («2019-07-14T10:15:00+0200») dal contenuto del box «meta» di «moov»: il box
    /// «keys» elenca i nomi, «ilst» i valori, nello stesso ordine.
    static func creazioneQuickTime(_ b: [UInt8]) -> Giorno? {
        guard b.count >= 12 else { return nil }
        let s = SorgenteByte(b)
        // nei MOV il contenuto comincia subito con i box; negli MP4 prima ci sono versione e flag (4 byte)
        let primo: UInt64 = sigla(b, 4) == sigla("hdlr") ? 0 : 4
        var posto = 0
        var giorno: Giorno?
        riquadri(s, da: primo, fine: s.dimensione) { tipo, inizio, fine in
            if tipo == sigla("keys") {
                posto = postoDellaChiave("com.apple.quicktime.creationdate", s.leggi(da: inizio, fine: fine, massimo: b.count))
            } else if tipo == sigla("ilst"), posto > 0 {
                riquadri(s, da: inizio, fine: fine) { numero, da, a in
                    guard numero == UInt32(posto) else { return true }
                    riquadri(s, da: da, fine: a) { tipoValore, x, y in
                        guard tipoValore == sigla("data") else { return true }
                        giorno = giornoDaTesto(s.leggi(da: x + 8, fine: y, massimo: 20))   // dopo tipo e lingua
                        return false
                    }
                    return false
                }
                return false
            }
            return true
        }
        return giorno
    }

    /// La posizione (da 1) di una chiave nel box «keys»; 0 se non c'è.
    static func postoDellaChiave(_ nome: String, _ b: [UInt8]) -> Int {
        guard b.count >= 8 else { return 0 }
        let cercata = Array(nome.utf8)
        var p = 8   // versione, flag e quante sono
        var n = 1
        while p + 8 <= b.count {
            let lunghezza = grande(b, p, 4)
            guard lunghezza >= 8, lunghezza <= b.count - p else { return 0 }
            if Array(b[(p + 8)..<(p + lunghezza)]) == cercata { return n }
            p += lunghezza
            n += 1
        }
        return 0
    }

    // MARK: - box

    /// Quattro caratteri («moov») come numero, per confrontarli in fretta.
    static func sigla(_ s: String) -> UInt32 { s.utf8.reduce(UInt32(0)) { ($0 << 8) | UInt32($1) } }
    static func sigla(_ b: [UInt8], _ p: Int) -> UInt32 { UInt32(grande(b, p, 4)) }

    /// I box fra `da` e `fine`, uno dopo l'altro: `ricevi` ha il tipo, l'inizio e la fine del contenuto, e risponde falso
    /// per fermarsi. Un box che dice di uscire da `fine` finisce lì.
    static func riquadri(_ s: SorgenteByte, da: UInt64, fine: UInt64, _ ricevi: (UInt32, UInt64, UInt64) -> Bool) {
        var p = da
        var quanti = 0
        while p < fine, fine - p >= 8, quanti < 20_000 {
            quanti += 1
            let testa = s.leggi(da: p, fine: fine, massimo: 16)
            guard testa.count >= 8 else { return }
            var lunghezza = UInt64(grande(testa, 0, 4))
            var intestazione: UInt64 = 8
            if lunghezza == 1 {                       // dimensione a 64 bit
                guard testa.count == 16 else { return }
                lunghezza = UInt64(grande(testa, 8, 8))
                intestazione = 16
            } else if lunghezza == 0 {                // fino alla fine
                lunghezza = fine - p
            }
            guard lunghezza >= intestazione else { return }
            let finBox = lunghezza > fine - p ? fine : p + lunghezza
            if !ricevi(sigla(testa, 4), p + intestazione, finBox) { return }
            p = finBox
        }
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

/// Cerca il box «moov» in un video che si può leggere solo in avanti (compresso in uno zip): salta gli altri box e tiene
/// in memoria solo il contenuto di «moov».
struct CercatoreMoov {
    /// Il contenuto del box (senza l'intestazione), quando la ricerca è finita e il box c'è.
    private(set) var moov: [UInt8] = []
    private var testa: [UInt8] = []
    private var daSaltare = 0
    private var daTenere: Int?

    /// Riceve il pezzo successivo del file; risponde falso quando non serve leggere altro.
    mutating func aggiungi(_ pezzo: [UInt8]) -> Bool {
        var i = 0
        while i < pezzo.count {
            let restanti = pezzo.count - i
            if let mancano = daTenere {
                let n = min(mancano, restanti)
                moov.append(contentsOf: pezzo[i..<(i + n)])
                daTenere = mancano - n
                i += n
                if mancano == n { return false }
                continue
            }
            if daSaltare > 0 {
                let n = min(daSaltare, restanti)
                daSaltare -= n
                i += n
                continue
            }
            testa.append(pezzo[i])
            i += 1
            guard testa.count >= 8 else { continue }
            let corta = DataNelFile.grande(testa, 0, 4)
            if corta == 1 && testa.count < 16 { continue }   // dimensione a 64 bit
            let lunghezza = corta == 1 ? DataNelFile.grande(testa, 8, 8) : corta
            let contenuto = corta == 0 ? DataNelFile.massimoMoov : lunghezza - testa.count
            guard contenuto >= 0 else { return false }
            if DataNelFile.sigla(testa, 4) == DataNelFile.sigla("moov") {
                daTenere = min(contenuto, DataNelFile.massimoMoov)
                if contenuto == 0 { return false }
            } else {
                if corta == 0 { return false }               // questo box arriva alla fine del file
                daSaltare = contenuto
            }
            testa = []
        }
        return true
    }
}
