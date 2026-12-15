// LettoreZip.swift
// Legge uno zip SENZA estrarlo: l'elenco dei file sta nella «directory centrale», in fondo al file.
// Formato pubblico: PKWARE APPNOTE.TXT (fine directory centrale, ZIP64, intestazioni locali).
// Il file si apre solo in lettura: niente viene scritto, spostato o cancellato.

import Foundation

public enum ErroreZip: Error, Equatable, Sendable, CustomStringConvertible {
    /// Il file non si apre o non si legge.
    case nonLeggibile(String)
    /// I primi byte non sono quelli di uno zip.
    case nonEUnoZip
    /// Comincia come uno zip ma manca la fine: il file è stato tagliato (download interrotto).
    case troncato
    /// La directory centrale c'è ma non torna.
    case directoryCentraleRovinata(String)
    /// Zip diviso in «dischi» (.z01, .z02…): non è il caso di Takeout né di iCloud.
    case piuDischi
    /// La voce usa un metodo di compressione che non gestiamo (solo «stored» e «deflate»).
    case metodoNonGestito(UInt16)
    /// La voce è protetta da password.
    case cifrato
    /// I dati della voce sono rovinati o il CRC non torna.
    case datiRovinati(String)
    /// I dati della voce finiscono oltre la fine del file.
    case datiIncompleti

    public var description: String {
        switch self {
        case .nonLeggibile(let m): return "non riesco a leggere il file (\(m))"
        case .nonEUnoZip: return "non è un file zip"
        case .troncato: return "il file è incompleto: manca la parte finale (l'elenco dei file)"
        case .directoryCentraleRovinata(let m): return "l'elenco dei file è rovinato (\(m))"
        case .piuDischi: return "zip diviso in più dischi: non gestito"
        case .metodoNonGestito(let m): return "metodo di compressione \(m) non gestito"
        case .cifrato: return "file protetto da password"
        case .datiRovinati(let m): return "dati rovinati (\(m))"
        case .datiIncompleti: return "i dati finiscono oltre la fine del file"
        }
    }
}

/// Una voce (file o cartella) di uno zip.
public struct VoceZip: Sendable, Hashable {
    public let nome: String
    public let codifica: CodificaNome
    public let flag: UInt16
    public let metodo: UInt16
    public let crc: UInt32
    public let dimensioneCompressa: UInt64
    public let dimensione: UInt64
    /// Posizione dell'intestazione locale nel file (già corretta se lo zip ha byte in più all'inizio).
    public let offsetIntestazione: UInt64
    /// La voce usa i campi ZIP64 (dimensioni o posizione oltre 4 GB).
    public let zip64: Bool
    /// Data e ora MS-DOS della voce (ora locale di chi ha creato lo zip, senza fuso orario); 0 se mancano.
    public let dataDOS: UInt16
    public let oraDOS: UInt16
    /// Data di modifica precisa (secondi Unix) dal campo «tempo esteso» 0x5455, se lo zip lo scrive.
    public let modificaUnix: Int64?

    public var eCartella: Bool { nome.hasSuffix("/") }
    public var cifrata: Bool { flag & 0x0001 != 0 }
    public var metodoGestito: Bool { metodo == 0 || metodo == 8 }
    /// Bit 3: dimensioni e CRC scritti dopo i dati (nel «data descriptor»).
    var conDescrittore: Bool { flag & 0x0008 != 0 }
}

/// Quello che si ricava dalla directory centrale.
public struct IndiceZip: Sendable {
    public let voci: [VoceZip]
    public let zip64: Bool
}

/// Quello che si riesce a salvare da uno zip troncato, leggendo le intestazioni locali dall'inizio.
public struct RecuperoZip: Sendable {
    public let voci: [VoceZip]
    /// Perché la lettura si è fermata, in parole semplici.
    public let motivoFine: String
}

public final class LettoreZip {
    public let url: URL
    public let dimensioneFile: UInt64
    private let handle: FileHandle

    static let firmaFine: UInt32 = 0x0605_4b50          // fine della directory centrale
    static let firmaLocalizzatore64: UInt32 = 0x0706_4b50
    static let firmaFine64: UInt32 = 0x0606_4b50
    static let firmaCentrale: UInt32 = 0x0201_4b50
    static let firmaLocale: UInt32 = 0x0403_4b50
    static let firmaDescrittore: UInt32 = 0x0807_4b50

    public init(url: URL) throws {
        self.url = url
        do {
            handle = try FileHandle(forReadingFrom: url)
            dimensioneFile = try handle.seekToEnd()
        } catch {
            throw ErroreZip.nonLeggibile(error.localizedDescription)
        }
    }

    deinit { try? handle.close() }

    // MARK: - lettura grezza

    /// Legge fino a `quanti` byte da `offset` (meno se il file finisce prima).
    func leggiByte(da offset: UInt64, quanti: Int) throws -> [UInt8] {
        guard quanti > 0, offset < dimensioneFile else { return [] }
        do {
            try handle.seek(toOffset: offset)
            var risultato: [UInt8] = []
            risultato.reserveCapacity(quanti)
            while risultato.count < quanti {
                // sul Mac: riserva «autorelease» svuotata a ogni lettura (vedi `senzaAccumulo`)
                let letti = try senzaAccumulo { () -> Int in
                    guard let d = try handle.read(upToCount: quanti - risultato.count), !d.isEmpty else { return 0 }
                    risultato.append(contentsOf: d)
                    return d.count
                }
                if letti == 0 { break }
            }
            return risultato
        } catch {
            throw ErroreZip.nonLeggibile(error.localizedDescription)
        }
    }

    // MARK: - directory centrale

    /// Legge l'elenco completo dei file dalla directory centrale (non estrae nulla).
    public func leggiIndice() throws -> IndiceZip {
        guard dimensioneFile >= 22 else {
            throw try iniziaComeZip() ? ErroreZip.troncato : ErroreZip.nonEUnoZip
        }
        // La fine della directory centrale (22 byte + commento fino a 65535) sta in coda al file.
        let lunghezzaCoda = Int(min(dimensioneFile, 22 + 65_535))
        let inizioCoda = dimensioneFile - UInt64(lunghezzaCoda)
        let coda = try leggiByte(da: inizioCoda, quanti: lunghezzaCoda)
        guard let posizioneFine = Self.cercaFine(in: coda) else {
            throw try iniziaComeZip() ? ErroreZip.troncato : ErroreZip.nonEUnoZip
        }
        var fine = CursoreByte(coda, da: posizioneFine + 4)
        let disco = try fine.u16()
        let discoDirectory = try fine.u16()
        _ = try fine.u16()                               // voci in questo disco
        var totaleVoci = UInt64(try fine.u16())
        var dimensioneDirectory = UInt64(try fine.u32())
        var offsetDirectory = UInt64(try fine.u32())
        let posizioneFineAssoluta = inizioCoda + UInt64(posizioneFine)
        var zip64 = false
        var inizioStrutturaFinale = posizioneFineAssoluta

        // ZIP64: il «localizzatore» sta 20 byte prima della fine della directory centrale.
        if posizioneFineAssoluta >= 20 {
            let loc = try leggiByte(da: posizioneFineAssoluta - 20, quanti: 20)
            var l = CursoreByte(loc, da: 0)
            if loc.count == 20, try l.u32() == Self.firmaLocalizzatore64 {
                zip64 = true
                _ = try l.u32()                          // disco con la fine ZIP64
                let offsetFine64 = try l.u64()
                let dischi = try l.u32()
                guard dischi <= 1 else { throw ErroreZip.piuDischi }
                let rec = try leggiByte(da: offsetFine64, quanti: 56)
                var r = CursoreByte(rec, da: 0)
                guard rec.count == 56, try r.u32() == Self.firmaFine64 else {
                    throw ErroreZip.directoryCentraleRovinata("fine ZIP64 non trovata dove indicato")
                }
                _ = try r.u64()                          // lunghezza del record
                _ = try r.u16(); _ = try r.u16()         // versioni
                let disco64 = try r.u32()
                let discoDirectory64 = try r.u32()
                guard disco64 == 0, discoDirectory64 == 0 else { throw ErroreZip.piuDischi }
                _ = try r.u64()                          // voci in questo disco
                totaleVoci = try r.u64()
                dimensioneDirectory = try r.u64()
                offsetDirectory = try r.u64()
                inizioStrutturaFinale = offsetFine64
            }
        }
        guard zip64 || (disco == 0 && discoDirectory == 0) else { throw ErroreZip.piuDischi }
        guard dimensioneDirectory <= inizioStrutturaFinale else {
            throw ErroreZip.directoryCentraleRovinata("dimensioni impossibili")
        }
        guard dimensioneDirectory < 2_000_000_000 else {
            throw ErroreZip.directoryCentraleRovinata("elenco troppo grande")
        }
        // Se prima dello zip ci sono byte in più (zip «autoestraente»), tutte le posizioni si spostano.
        let attesa = inizioStrutturaFinale - dimensioneDirectory
        let spostamento: UInt64
        if offsetDirectory == attesa {
            spostamento = 0
        } else if offsetDirectory < attesa {
            spostamento = attesa - offsetDirectory
        } else {
            throw ErroreZip.directoryCentraleRovinata("l'elenco dei file è fuori dal file")
        }

        let directory = try leggiByte(da: offsetDirectory + spostamento, quanti: Int(dimensioneDirectory))
        guard directory.count == Int(dimensioneDirectory) else { throw ErroreZip.troncato }
        var b = CursoreByte(directory, da: 0)
        var voci: [VoceZip] = []
        voci.reserveCapacity(Int(min(totaleVoci, 1_000_000)))
        var n: UInt64 = 0
        while n < totaleVoci {
            guard try b.u32() == Self.firmaCentrale else {
                throw ErroreZip.directoryCentraleRovinata("voce \(n + 1) senza firma")
            }
            _ = try b.u16()                              // versione che ha creato lo zip
            _ = try b.u16()                              // versione necessaria
            let flag = try b.u16()
            let metodo = try b.u16()
            let oraDOS = try b.u16()                     // ora MS-DOS
            let dataDOS = try b.u16()                    // data MS-DOS
            let crc = try b.u32()
            var compressa = UInt64(try b.u32())
            var normale = UInt64(try b.u32())
            let lunghezzaNome = Int(try b.u16())
            let lunghezzaExtra = Int(try b.u16())
            let lunghezzaCommento = Int(try b.u16())
            let discoInizio = try b.u16()
            _ = try b.u16()                              // attributi interni
            _ = try b.u32()                              // attributi esterni
            var offsetLocale = UInt64(try b.u32())
            let nomeGrezzo = try b.byte(lunghezzaNome)
            let extra = try b.byte(lunghezzaExtra)
            _ = try b.byte(lunghezzaCommento)

            var usaZip64 = false
            var nomeUnicode: String?
            var modificaUnix: Int64?
            try Self.scorriExtra(extra) { id, dati in
                if id == 0x5455 { modificaUnix = Self.tempoEsteso(dati) }
                if id == 0x0001 {
                    // ZIP64: ci sono solo i campi che nell'intestazione valgono 0xFFFFFFFF, in quest'ordine
                    usaZip64 = true
                    var z = CursoreByte(dati, da: 0)
                    if normale == 0xFFFF_FFFF { normale = try z.u64() }
                    if compressa == 0xFFFF_FFFF { compressa = try z.u64() }
                    if offsetLocale == 0xFFFF_FFFF { offsetLocale = try z.u64() }
                } else if id == 0x7075, dati.count > 5, dati[0] == 1 {
                    // Info-ZIP Unicode Path: vale solo se il CRC del nome originale torna
                    var z = CursoreByte(dati, da: 1)
                    let crcNome = try z.u32()
                    if crcNome == CalcoloCRC.di(nomeGrezzo) {
                        nomeUnicode = String(decoding: dati[5...], as: UTF8.self)
                    }
                }
            }
            guard discoInizio == 0 || (discoInizio == 0xFFFF && usaZip64) else { throw ErroreZip.piuDischi }
            let (nome, codifica) = DecodificaNomi.decodifica(nomeGrezzo, flag: flag, nomeUnicode: nomeUnicode)
            voci.append(VoceZip(nome: nome, codifica: codifica, flag: flag, metodo: metodo, crc: crc,
                                dimensioneCompressa: compressa, dimensione: normale,
                                offsetIntestazione: offsetLocale + spostamento, zip64: usaZip64 || zip64,
                                dataDOS: dataDOS, oraDOS: oraDOS, modificaUnix: modificaUnix))
            n += 1
        }
        return IndiceZip(voci: voci, zip64: zip64 || voci.contains { $0.zip64 })
    }

    /// Cerca all'indietro la firma della fine della directory centrale.
    /// Preferisce quella il cui commento arriva esattamente alla fine del file.
    static func cercaFine(in coda: [UInt8]) -> Int? {
        guard coda.count >= 22 else { return nil }
        var inesatta: Int?
        var i = coda.count - 22
        while i >= 0 {
            if coda[i] == 0x50, coda[i + 1] == 0x4b, coda[i + 2] == 0x05, coda[i + 3] == 0x06 {
                let commento = Int(coda[i + 20]) | Int(coda[i + 21]) << 8
                if i + 22 + commento == coda.count { return i }
                if inesatta == nil { inesatta = i }
            }
            i -= 1
        }
        return inesatta
    }

    /// Campo «tempo esteso» (0x5455): un byte di bandierine, poi la data di modifica in secondi Unix
    /// (con segno, 32 bit) se la bandierina 1 è accesa.
    static func tempoEsteso(_ dati: [UInt8]) -> Int64? {
        guard dati.count >= 5, dati[0] & 0x01 != 0 else { return nil }
        let v = UInt32(dati[1]) | UInt32(dati[2]) << 8 | UInt32(dati[3]) << 16 | UInt32(dati[4]) << 24
        return Int64(Int32(bitPattern: v))
    }

    static func scorriExtra(_ extra: [UInt8], _ ricevi: (UInt16, [UInt8]) throws -> Void) throws {
        var e = CursoreByte(extra, da: 0)
        while e.restanti >= 4 {
            let id = try e.u16()
            let lunghezza = Int(try e.u16())
            guard lunghezza <= e.restanti else { return }   // campo extra tagliato: lo ignoro
            try ricevi(id, try e.byte(lunghezza))
        }
    }

    private func iniziaComeZip() throws -> Bool {
        let inizio = try leggiByte(da: 0, quanti: 4)
        return inizio == [0x50, 0x4b, 0x03, 0x04]
    }

    // MARK: - recupero da uno zip troncato

    /// Legge le intestazioni locali dall'inizio del file, una dopo l'altra, finché i dati sono interi.
    /// Serve quando la directory centrale manca (zip troncato): dice quali file si possono ancora salvare.
    public func recuperaVoci() -> RecuperoZip {
        var voci: [VoceZip] = []
        var posizione: UInt64 = 0
        func fine(_ motivo: String) -> RecuperoZip { RecuperoZip(voci: voci, motivoFine: motivo) }
        while true {
            guard let testa = try? leggiByte(da: posizione, quanti: 30), testa.count == 30 else {
                return fine(posizione >= dimensioneFile ? "fine del file" : "il file si interrompe a metà di un'intestazione")
            }
            var h = CursoreByte(testa, da: 0)
            guard let firma = try? h.u32() else { return fine("intestazione illeggibile") }
            if firma == Self.firmaCentrale || firma == Self.firmaFine { return fine("elenco dei file raggiunto") }
            guard firma == Self.firmaLocale else { return fine("dati non riconosciuti") }
            guard let _ = try? h.u16(), let flag = try? h.u16(), let metodo = try? h.u16(),
                  let oraDOS = try? h.u16(), let dataDOS = try? h.u16(), let crc = try? h.u32(),
                  let compressa32 = try? h.u32(), let normale32 = try? h.u32(),
                  let lunghezzaNome = try? h.u16(), let lunghezzaExtra = try? h.u16()
            else { return fine("intestazione illeggibile") }
            let resto = Int(lunghezzaNome) + Int(lunghezzaExtra)
            guard let nomeEdExtra = try? leggiByte(da: posizione + 30, quanti: resto), nomeEdExtra.count == resto else {
                return fine("il file si interrompe a metà di un'intestazione")
            }
            let nomeGrezzo = Array(nomeEdExtra[0..<Int(lunghezzaNome)])
            let extra = Array(nomeEdExtra[Int(lunghezzaNome)...])
            var compressa = UInt64(compressa32)
            var normale = UInt64(normale32)
            var usaZip64 = false
            var nomeUnicode: String?
            var modificaUnix: Int64?
            try? Self.scorriExtra(extra) { id, dati in
                if id == 0x5455 { modificaUnix = Self.tempoEsteso(dati) }
                if id == 0x0001 {
                    usaZip64 = true
                    var z = CursoreByte(dati, da: 0)
                    if normale32 == 0xFFFF_FFFF { normale = try z.u64() }
                    if compressa32 == 0xFFFF_FFFF { compressa = try z.u64() }
                } else if id == 0x7075, dati.count > 5, dati[0] == 1 {
                    var z = CursoreByte(dati, da: 1)
                    if try z.u32() == CalcoloCRC.di(nomeGrezzo) { nomeUnicode = String(decoding: dati[5...], as: UTF8.self) }
                }
            }
            let conDescrittore = flag & 0x0008 != 0
            if conDescrittore && compressa == 0 {
                return fine("da qui in poi le dimensioni sono scritte dopo i dati: non riesco a proseguire")
            }
            let inizioDati = posizione + 30 + UInt64(resto)
            let fineDati = inizioDati + compressa
            guard fineDati <= dimensioneFile else { return fine("il file si interrompe a metà di un file") }
            let (nome, codifica) = DecodificaNomi.decodifica(nomeGrezzo, flag: flag, nomeUnicode: nomeUnicode)
            voci.append(VoceZip(nome: nome, codifica: codifica, flag: flag, metodo: metodo, crc: crc,
                                dimensioneCompressa: compressa, dimensione: normale,
                                offsetIntestazione: posizione, zip64: usaZip64,
                                dataDOS: dataDOS, oraDOS: oraDOS, modificaUnix: modificaUnix))
            posizione = fineDati
            if conDescrittore {
                // descrittore: [firma facoltativa] crc + dimensioni (4+4 oppure 8+8 con ZIP64)
                let lunghezza: UInt64 = usaZip64 ? 20 : 12
                let primi = (try? leggiByte(da: posizione, quanti: 4)) ?? []
                var p = CursoreByte(primi, da: 0)
                let conFirma = primi.count == 4 && (try? p.u32()) == Self.firmaDescrittore
                posizione += lunghezza + (conFirma ? 4 : 0)
            }
        }
    }

    // MARK: - contenuto di una voce

    /// Posizione del primo byte dei dati (dopo l'intestazione locale).
    func inizioDati(_ voce: VoceZip) throws -> UInt64 {
        let testa = try leggiByte(da: voce.offsetIntestazione, quanti: 30)
        var h = CursoreByte(testa, da: 0)
        guard testa.count == 30 else { throw ErroreZip.datiIncompleti }
        guard try h.u32() == Self.firmaLocale else {
            throw ErroreZip.datiRovinati("intestazione locale non trovata")
        }
        var l = CursoreByte(testa, da: 26)
        let n = UInt64(try l.u16())
        let e = UInt64(try l.u16())
        return voce.offsetIntestazione + 30 + n + e
    }

    /// Passa il contenuto della voce, a pezzi, a `ricevi` (che risponde `false` per fermarsi): mai il file intero
    /// in memoria. Se si arriva in fondo controlla dimensione e CRC (un errore arriva DOPO l'ultimo pezzo: chi
    /// scrive i pezzi da qualche parte deve buttarli se `scorri` lancia un errore).
    public func scorri(_ voce: VoceZip, pezzo: Int = 256 * 1024, _ ricevi: ([UInt8]) throws -> Bool) throws {
        guard !voce.cifrata else { throw ErroreZip.cifrato }
        guard voce.metodoGestito else { throw ErroreZip.metodoNonGestito(voce.metodo) }
        let inizio = try inizioDati(voce)
        guard inizio + voce.dimensioneCompressa <= dimensioneFile else { throw ErroreZip.datiIncompleti }
        var crc = CalcoloCRC()
        var prodotti: UInt64 = 0
        var letti: UInt64 = 0
        let decompressore = voce.metodo == 8 ? try Decompressore() : nil
        while letti < voce.dimensioneCompressa {
            let quanti = Int(min(UInt64(pezzo), voce.dimensioneCompressa - letti))
            let grezzo = try leggiByte(da: inizio + letti, quanti: quanti)
            guard grezzo.count == quanti else { throw ErroreZip.datiIncompleti }
            letti += UInt64(quanti)
            if let d = decompressore {
                // i byte decompressi arrivano a pezzi da 64 KB al massimo: la memoria resta piccola
                let continua = try d.aggiungi(grezzo) { dati in
                    crc.aggiungi(dati)
                    prodotti += UInt64(dati.count)
                    if prodotti > voce.dimensione { throw ErroreZip.datiRovinati("più dati di quelli dichiarati") }
                    return try ricevi(dati)
                }
                if !continua { return }
            } else {
                if grezzo.isEmpty { continue }
                crc.aggiungi(grezzo)
                prodotti += UInt64(grezzo.count)
                if prodotti > voce.dimensione { throw ErroreZip.datiRovinati("più dati di quelli dichiarati") }
                if try !ricevi(grezzo) { return }
            }
        }
        if let d = decompressore, !d.finito, voce.dimensione > 0 {
            throw ErroreZip.datiRovinati("flusso compresso interrotto")
        }
        guard prodotti == voce.dimensione else { throw ErroreZip.datiRovinati("dimensione diversa da quella dichiarata") }
        guard crc.valore == voce.crc else { throw ErroreZip.datiRovinati("CRC diverso") }
    }

    /// Restituisce il contenuto della voce, intero oppure solo i primi `massimo` byte.
    public func leggi(_ voce: VoceZip, massimo: Int? = nil) throws -> [UInt8] {
        var risultato: [UInt8] = []
        try scorri(voce, pezzo: min(256 * 1024, max(4096, massimo ?? Int.max))) { dati in
            risultato.append(contentsOf: dati)
            if let m = massimo, risultato.count >= m {
                risultato.removeLast(risultato.count - m)
                return false
            }
            return true
        }
        return risultato
    }
}

/// Lettura di numeri little-endian da un array di byte, con controllo dei limiti.
struct CursoreByte {
    private let dati: [UInt8]
    private(set) var posizione: Int

    init(_ dati: [UInt8], da posizione: Int) {
        self.dati = dati
        self.posizione = posizione
    }

    var restanti: Int { max(0, dati.count - posizione) }

    mutating func u16() throws -> UInt16 {
        guard restanti >= 2 else { throw ErroreZip.directoryCentraleRovinata("dati troppo corti") }
        defer { posizione += 2 }
        return UInt16(dati[posizione]) | UInt16(dati[posizione + 1]) << 8
    }

    mutating func u32() throws -> UInt32 {
        guard restanti >= 4 else { throw ErroreZip.directoryCentraleRovinata("dati troppo corti") }
        defer { posizione += 4 }
        var v: UInt32 = 0
        for i in 0..<4 { v |= UInt32(dati[posizione + i]) << (8 * UInt32(i)) }
        return v
    }

    mutating func u64() throws -> UInt64 {
        guard restanti >= 8 else { throw ErroreZip.directoryCentraleRovinata("dati troppo corti") }
        defer { posizione += 8 }
        var v: UInt64 = 0
        for i in 0..<8 { v |= UInt64(dati[posizione + i]) << (8 * UInt64(i)) }
        return v
    }

    mutating func byte(_ n: Int) throws -> [UInt8] {
        guard n >= 0, restanti >= n else { throw ErroreZip.directoryCentraleRovinata("dati troppo corti") }
        defer { posizione += n }
        return Array(dati[posizione..<(posizione + n)])
    }
}
