// DecodifichePosta.swift
// Le DECODIFICHE della posta, tutte a pezzi (passo 7): un allegato di centinaia di MB non sta mai in memoria.
//  - DivisoreRighe: i pezzi letti dal disco diventati righe (fine riga LF o CRLF, come sono nel file), con la loro
//    posizione nel file. Una riga lunghissima (oltre 1 MB, per esempio un base64 scritto su una riga sola) arriva in
//    più pezzi: in memoria resta al massimo un pezzo;
//  - Base64 e quoted-printable a stato (un carattere codificato può stare a cavallo di due pezzi);
//  - la riga «>From » delle mbox (mboxrd/mboxo) che si riporta a «From ».
// Il risultato di una decodifica non dipende da come il file è diviso in pezzi: la scansione (che conta e calcola
// l'impronta) e l'estrazione (che rilegge solo il tratto dell'allegato) danno gli stessi byte.

import Foundation
#if canImport(Glibc)
import Glibc
#elseif canImport(Darwin)
import Darwin
#endif

/// Come finisce una riga nel file.
enum FineRiga: UInt8, Codable, Sendable {
    /// Ultima riga del file senza a capo, o pezzo di una riga lunghissima.
    case nessuna
    case lf
    case crlf

    var byte: [UInt8] {
        switch self {
        case .nessuna: return []
        case .lf: return [0x0A]
        case .crlf: return [0x0D, 0x0A]
        }
    }
}

/// Una riga (o un pezzo di una riga lunghissima).
struct Riga {
    /// I byte, senza la fine riga.
    let contenuto: ArraySlice<UInt8>
    let fine: FineRiga
    /// Posizione nel file del primo byte (di questo pezzo).
    let inizio: UInt64
    /// Primo pezzo della riga (una riga normale è primo e ultimo pezzo insieme).
    let primoPezzo: Bool
    /// Ultimo pezzo della riga: dopo viene la fine riga (o la fine del file).
    let ultimoPezzo: Bool

    /// Posizione nel file subito dopo la riga, fine riga compresa.
    var dopo: UInt64 { inizio + UInt64(contenuto.count) + UInt64(fine.byte.count) }
}

/// Divide in righe i byte che arrivano a pezzi.
final class DivisoreRighe {
    /// Oltre questa lunghezza una riga si consegna a pezzi.
    static let massimo = 1 << 20

    private var resto: [UInt8] = []
    private var restoInizio: UInt64 = 0
    private var restoPrimo = true
    /// Posizione nel file dopo l'ultimo byte ricevuto.
    private(set) var posizione: UInt64
    /// Il massimo di byte tenuti in memoria in attesa della fine riga (per le prove sulla memoria).
    private(set) var massimoTrattenuto = 0

    init(inizio: UInt64 = 0) {
        posizione = inizio
    }

    func aggiungi(_ pezzo: [UInt8], _ ricevi: (Riga) throws -> Void) throws {
        let base = posizione
        posizione += UInt64(pezzo.count)
        try pezzo.withUnsafeBufferPointer { p in
            guard let indirizzo = p.baseAddress else { return }
            var i = 0
            while i < p.count {
                let trovato = memchr(indirizzo + i, 0x0A, p.count - i)
                guard let t = trovato else {
                    if resto.isEmpty { restoInizio = base + UInt64(i) }
                    resto.append(contentsOf: pezzo[i...])
                    massimoTrattenuto = max(massimoTrattenuto, resto.count)
                    try consegnaLunghi(ricevi)
                    return
                }
                let j = UnsafeRawPointer(indirizzo).distance(to: UnsafeRawPointer(t))
                if resto.isEmpty {
                    var fine = j
                    var tipo = FineRiga.lf
                    if fine > i && pezzo[fine - 1] == 0x0D { fine -= 1; tipo = .crlf }
                    try ricevi(Riga(contenuto: pezzo[i..<fine], fine: tipo, inizio: base + UInt64(i),
                                    primoPezzo: restoPrimo, ultimoPezzo: true))
                } else {
                    resto.append(contentsOf: pezzo[i..<j])
                    massimoTrattenuto = max(massimoTrattenuto, resto.count)
                    var fine = resto.count
                    var tipo = FineRiga.lf
                    if fine > 0 && resto[fine - 1] == 0x0D { fine -= 1; tipo = .crlf }
                    try ricevi(Riga(contenuto: resto[0..<fine], fine: tipo, inizio: restoInizio,
                                    primoPezzo: restoPrimo, ultimoPezzo: true))
                    resto.removeAll(keepingCapacity: resto.capacity <= 2 * Self.massimo)
                }
                restoPrimo = true
                i = j + 1
            }
        }
    }

    /// Fine del file: quello che resta è l'ultima riga, senza a capo.
    func fine(_ ricevi: (Riga) throws -> Void) throws {
        guard !resto.isEmpty else { return }
        try ricevi(Riga(contenuto: resto[...], fine: .nessuna, inizio: restoInizio, primoPezzo: restoPrimo, ultimoPezzo: true))
        resto.removeAll()
        restoPrimo = true
    }

    /// Una riga troppo lunga si consegna a pezzi (un «a capo» CR in fondo resta per il pezzo dopo: può essere CRLF).
    private func consegnaLunghi(_ ricevi: (Riga) throws -> Void) throws {
        while resto.count > Self.massimo {
            var quanti = Self.massimo
            if resto[quanti - 1] == 0x0D { quanti -= 1 }
            try ricevi(Riga(contenuto: resto[0..<quanti], fine: .nessuna, inizio: restoInizio, primoPezzo: restoPrimo,
                            ultimoPezzo: false))
            resto.removeFirst(quanti)
            restoInizio += UInt64(quanti)
            restoPrimo = false
        }
    }
}

// MARK: - mbox: «>From »

enum RigheMbox {
    /// «>From », «>>From »…: nelle mbox una riga del testo che cominciava con «From » prende un «>» davanti (mboxo),
    /// e nelle mboxrd anche quelle che avevano già dei «>». Si toglie un «>» (lettura mboxrd).
    /// [DA VERIFICARE su un Takeout vero] quale variante usa Google: con la mboxo una riga che nel messaggio era
    /// davvero «>From » perde il suo «>». Succede solo nel testo e negli allegati non base64; la nota lo segnala.
    static func togliProtezione(_ r: ArraySlice<UInt8>) -> ArraySlice<UInt8>? {
        var i = r.startIndex
        while i < r.endIndex, r[i] == 0x3E { i += 1 }
        guard i > r.startIndex, r.endIndex - i >= 5,
              r[i] == 0x46, r[i + 1] == 0x72, r[i + 2] == 0x6F, r[i + 3] == 0x6D, r[i + 4] == 0x20 else { return nil }
        return r[(r.startIndex + 1)...]
    }
}

// MARK: - base64

/// Base64 (RFC 2045) a stato. Prudente: un carattere fuori dall'alfabeto, dati dopo il «=» finale o un ultimo gruppo
/// di un solo carattere vogliono dire allegato rotto (non si estrae: il messaggio va fra quelli da controllare).
/// L'ultimo gruppo senza «=» (2 o 3 caratteri) si accetta.
struct Base64 {
    /// 0…63 il valore; 0xFE spazio o a capo (si salta); 0xFD «=»; 0xFF non valido.
    static let tabella: [UInt8] = {
        var t = [UInt8](repeating: 0xFF, count: 256)
        let alfabeto = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/".utf8)
        for (i, c) in alfabeto.enumerated() { t[Int(c)] = UInt8(i) }
        for c in [0x20, 0x09, 0x0D, 0x0A] { t[c] = 0xFE }
        t[0x3D] = 0xFD
        return t
    }()

    private var accumulo: UInt32 = 0
    private var quanti = 0
    private var finito = false
    private var unUgualeAncora = false
    private(set) var errore: String?

    mutating func aggiungi(_ s: ArraySlice<UInt8>, _ uscita: inout [UInt8]) {
        guard errore == nil else { return }
        s.withUnsafeBufferPointer { p in
            for c in p {
                let v = Base64.tabella[Int(c)]
                if v < 64 {
                    if finito { errore = "base64 con dati dopo la fine"; return }
                    accumulo = accumulo << 6 | UInt32(v)
                    quanti += 1
                    if quanti == 4 {
                        uscita.append(UInt8(truncatingIfNeeded: accumulo >> 16))
                        uscita.append(UInt8(truncatingIfNeeded: accumulo >> 8))
                        uscita.append(UInt8(truncatingIfNeeded: accumulo))
                        quanti = 0
                        accumulo = 0
                    }
                } else if v == 0xFE {
                    continue
                } else if v == 0xFD {
                    if quanti == 3 {
                        uscita.append(UInt8(truncatingIfNeeded: accumulo >> 10))
                        uscita.append(UInt8(truncatingIfNeeded: accumulo >> 2))
                        quanti = 0
                        finito = true
                    } else if quanti == 2 {
                        uscita.append(UInt8(truncatingIfNeeded: accumulo >> 4))
                        quanti = 0
                        finito = true
                        unUgualeAncora = true
                    } else if finito && unUgualeAncora {
                        unUgualeAncora = false
                    } else {
                        errore = "base64 non valido (un «=» fuori posto)"
                        return
                    }
                } else {
                    errore = "base64 non valido (carattere 0x\(String(c, radix: 16, uppercase: true)))"
                    return
                }
            }
        }
    }

    mutating func fine(_ uscita: inout [UInt8]) {
        guard errore == nil else { return }
        switch quanti {
        case 1: errore = "base64 troncato"
        case 2: uscita.append(UInt8(truncatingIfNeeded: accumulo >> 4))
        case 3:
            uscita.append(UInt8(truncatingIfNeeded: accumulo >> 10))
            uscita.append(UInt8(truncatingIfNeeded: accumulo >> 2))
        default: break
        }
        quanti = 0
    }

    /// Un testo base64 corto (le parole codificate di RFC 2047), tutto insieme. nil se non è valido.
    static func decodificaTutto(_ s: ArraySlice<UInt8>) -> [UInt8]? {
        var b = Base64()
        var r: [UInt8] = []
        b.aggiungi(s, &r)
        b.fine(&r)
        return b.errore == nil ? r : nil
    }
}

// MARK: - decodifica di una parte MIME

/// Content-Transfer-Encoding di una parte.
enum CodificaParte: String, Codable, Sendable {
    case base64
    case quotedPrintable = "quoted-printable"
    /// 7bit, 8bit, binary (e le codifiche che non si conoscono: i byte così come sono, con la nota).
    case nessuna

    static func di(_ valore: String?) -> (CodificaParte, sconosciuta: Bool) {
        guard let v = valore?.trimmingCharacters(in: .whitespaces).lowercased(), !v.isEmpty else { return (.nessuna, false) }
        switch v {
        case "base64": return (.base64, false)
        case "quoted-printable": return (.quotedPrintable, false)
        case "7bit", "8bit", "binary": return (.nessuna, false)
        default: return (.nessuna, true)
        }
    }
}

/// Decodifica le righe del corpo di una parte. Le righe arrivano senza fine riga; la fine riga di una riga si dà
/// solo quando arriva la riga dopo (`terminatore`): quella prima del confine della parte non è del contenuto.
struct DecodificaParte {
    let codifica: CodificaParte
    private var base64 = Base64()
    private var restoQP: [UInt8] = []
    private var morbida = false
    /// Righe «>From » riportate a «From » (fuori dal base64).
    private(set) var protezioniTolte = 0

    init(_ codifica: CodificaParte) {
        self.codifica = codifica
    }

    var errore: String? { base64.errore }

    /// Il contenuto di una riga (o di un suo pezzo). `primo`: primo pezzo della riga; `ultimo`: ultimo pezzo.
    mutating func contenuto(_ riga: ArraySlice<UInt8>, primo: Bool, ultimo: Bool, _ uscita: inout [UInt8]) {
        var r = riga
        if primo, codifica != .base64, let senza = RigheMbox.togliProtezione(r) {
            r = senza
            protezioniTolte += 1
        }
        switch codifica {
        case .base64:
            base64.aggiungi(r, &uscita)
        case .nessuna:
            uscita.append(contentsOf: r)
        case .quotedPrintable:
            quotedPrintable(r, ultimo: ultimo, &uscita)
        }
    }

    /// La fine riga della riga precedente (che non era l'ultima della parte).
    mutating func terminatore(_ f: FineRiga, _ uscita: inout [UInt8]) {
        switch codifica {
        case .base64:
            return
        case .nessuna:
            uscita.append(contentsOf: f.byte)
        case .quotedPrintable:
            if morbida { morbida = false } else { uscita.append(contentsOf: f.byte) }
        }
    }

    mutating func fine(_ uscita: inout [UInt8]) {
        switch codifica {
        case .base64:
            base64.fine(&uscita)
        case .quotedPrintable:
            if !restoQP.isEmpty { decodificaQP(restoQP[...], &uscita); restoQP.removeAll() }
            morbida = false
        case .nessuna:
            return
        }
    }

    /// Quoted-printable (RFC 2045 § 6.7): gli spazi in fondo alla riga si tolgono, «=» in fondo unisce la riga alla
    /// successiva, «=XX» è un byte; un «=» che non è seguito da due cifre esadecimali resta com'è.
    private mutating func quotedPrintable(_ pezzo: ArraySlice<UInt8>, ultimo: Bool, _ uscita: inout [UInt8]) {
        var dati: ArraySlice<UInt8> = pezzo
        if !restoQP.isEmpty {
            restoQP.append(contentsOf: pezzo)
            dati = restoQP[...]
        }
        var fine = dati.endIndex
        while fine > dati.startIndex, dati[fine - 1] == 0x20 || dati[fine - 1] == 0x09 { fine -= 1 }
        if ultimo {
            if fine > dati.startIndex, dati[fine - 1] == 0x3D {
                morbida = true
                fine -= 1
            } else {
                morbida = false
            }
            decodificaQP(dati[dati.startIndex..<fine], &uscita)
            restoQP.removeAll(keepingCapacity: true)
            return
        }
        // pezzo di una riga lunga: gli spazi in fondo e un «=XX» spezzato aspettano il pezzo dopo
        var taglio = fine
        if taglio > dati.startIndex, dati[taglio - 1] == 0x3D {
            taglio -= 1
        } else if taglio - dati.startIndex >= 2, dati[taglio - 2] == 0x3D {
            taglio -= 2
        }
        let tenuti = Array(dati[taglio...])
        decodificaQP(dati[dati.startIndex..<taglio], &uscita)
        restoQP = tenuti
    }

    private func decodificaQP(_ s: ArraySlice<UInt8>, _ uscita: inout [UInt8]) {
        var i = s.startIndex
        while i < s.endIndex {
            let c = s[i]
            if c == 0x3D, i + 2 < s.endIndex, let a = Esadecimale.valore(s[i + 1]), let b = Esadecimale.valore(s[i + 2]) {
                uscita.append(a << 4 | b)
                i += 3
            } else {
                uscita.append(c)
                i += 1
            }
        }
    }
}

/// Le righe del corpo di una parte, con la fine riga «in sospeso»: si scrive solo se arriva un'altra riga della
/// stessa parte. Così la fine riga prima del confine (che appartiene al confine) non entra nell'allegato.
struct CorpoParte {
    var decodifica: DecodificaParte
    private var sospesa: FineRiga?

    init(_ codifica: CodificaParte) {
        decodifica = DecodificaParte(codifica)
    }

    mutating func riga(_ r: Riga, _ uscita: inout [UInt8]) {
        if r.primoPezzo, let f = sospesa {
            decodifica.terminatore(f, &uscita)
            sospesa = nil
        }
        decodifica.contenuto(r.contenuto, primo: r.primoPezzo, ultimo: r.ultimoPezzo, &uscita)
        if r.ultimoPezzo { sospesa = r.fine }
    }

    mutating func fine(_ uscita: inout [UInt8]) {
        sospesa = nil
        decodifica.fine(&uscita)
    }
}
