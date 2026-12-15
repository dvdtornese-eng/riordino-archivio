// Registro.swift
// Il REGISTRO dell'esecuzione (spec § 9.5): `<destinazione>/.riordino/registro.jsonl`, solo aggiunte, una riga JSON
// per evento. Per ogni file: «intento» (scritto e portato sul disco PRIMA di toccare il file), «fatto» (il file ha
// il suo nome finale), «verificato» (riletto: l'impronta torna). Un errore è una riga «errore» con il motivo.
//
//   {"a":"Foto/2019/2019-07/IMG_1234.JPG","azione":"estrai","crc":"9a1f…","da":"takeout-…-003.zip!Takeout/…/IMG_1234.JPG",
//    "dim":2483112,"fase":"intento","n":1042,"parte":".riordino-parte-f1042","t":"2026-12-13T10:41:07Z"}
//   {"fase":"fatto","n":1042,"sha256":"…","t":"…"}
//   {"fase":"verificato","n":1042,"sha256":"…","t":"…"}
//
// `n` è il numero del file nel piano; le viste clonate usano `vista`, i file prodotti (Viste.html) `produci`.
// Le chiavi sono in ordine alfabetico (JSON sempre uguale a sé stesso). Il registro non si cancella mai da solo
// (§ 9.5 regola 5) e serve a riprendere (questo passo) e ad annullare (passo 5).
//
// Portare sul disco: la riga «intento» subito (F_FULLFSYNC sul Mac), «fatto» insieme a «verificato» (una sola
// volta per file). Così: se c'è «verificato», il file era già intero sul disco; se c'è solo «intento», alla ripresa
// si guarda il disco (§ 9.5 regola 2). [DA VERIFICARE con la prova di carico, § 15.2 p. 5] se serve scaricare a
// gruppi (ogni N file) per la velocità sui dischi veri.

import Foundation

public enum FaseRegistro: String, Codable, Sendable {
    /// Inizio di un'esecuzione nuova.
    case avvio
    /// Ripresa di un'esecuzione interrotta.
    case ripresa
    case intento
    case fatto
    case verificato
    case errore
    /// Fine di un giro (anche con file da controllare).
    case fine
}

public struct RigaRegistro: Codable, Sendable, Equatable {
    /// Numero del file nel piano.
    public var n: Int?
    /// Numero della vista (viste fatte come cloni).
    public var vista: Int?
    /// Nome del file prodotto dal programma (Viste.html).
    public var produci: String?
    /// Ora, UTC.
    public var t: String
    public var fase: FaseRegistro
    /// estrai, copia, clona, produci.
    public var azione: String?
    public var da: String?
    public var a: String?
    public var dim: UInt64?
    public var crc: String?
    public var sha256: String?
    /// Nome del file temporaneo (nella stessa cartella di `a`).
    public var parte: String?
    public var motivo: String?
    /// Identità dell'esecuzione (righe avvio e ripresa).
    public var esecuzione: String?

    public init(n: Int? = nil, vista: Int? = nil, produci: String? = nil, t: String, fase: FaseRegistro,
                azione: String? = nil, da: String? = nil, a: String? = nil, dim: UInt64? = nil, crc: String? = nil,
                sha256: String? = nil, parte: String? = nil, motivo: String? = nil, esecuzione: String? = nil) {
        self.n = n
        self.vista = vista
        self.produci = produci
        self.t = t
        self.fase = fase
        self.azione = azione
        self.da = da
        self.a = a
        self.dim = dim
        self.crc = crc
        self.sha256 = sha256
        self.parte = parte
        self.motivo = motivo
        self.esecuzione = esecuzione
    }

    /// Di quale operazione parla la riga (nil per avvio, ripresa, fine).
    public var chiave: ChiaveOperazione? {
        if let n = n { return .file(n) }
        if let v = vista { return .vista(v) }
        if let p = produci { return .prodotto(p) }
        return nil
    }
}

/// Un'operazione del registro: un file del piano, una vista clonata, un file prodotto.
public enum ChiaveOperazione: Hashable, Sendable {
    case file(Int)
    case vista(Int)
    case prodotto(String)

    /// Nome del temporaneo dell'operazione: corto, unico, sempre lo stesso per la stessa operazione.
    var nomeTemporaneo: String {
        switch self {
        case .file(let n): return Recinto.prefissoTemporaneo + "f\(n)"
        case .vista(let n): return Recinto.prefissoTemporaneo + "v\(n)"
        case .prodotto(let nome):
            let sha = SHA256.esadecimale(impronta: { var s = SHA256(); s.aggiungi(Array(nome.utf8)); return s.fine() }())
            return Recinto.prefissoTemporaneo + "p" + sha.prefix(12)
        }
    }
}

/// Lo stato di un'operazione secondo il registro (l'ultimo tentativo conta).
public struct StatoOperazione: Sendable, Equatable {
    /// Quante righe «intento» ci sono state: almeno una vuol dire che il programma ha toccato quel nome.
    public var tentativi = 0
    /// Il temporaneo dell'ultimo tentativo.
    public var parte: String?
    /// SHA-256 dell'ultimo «fatto» (dell'ultimo tentativo).
    public var fatto: String?
    /// SHA-256 dell'ultimo «verificato» (dell'ultimo tentativo).
    public var verificato: String?
    /// Motivo dell'ultimo errore (dell'ultimo tentativo).
    public var errore: String?
    /// Il file era già arrivato intero prima di un'interruzione (riconosciuto alla ripresa).
    public var ripreso = false
}

/// Lettura del registro (solo lettura: si legge il file, non si scrive nulla).
public struct LetturaRegistro: Sendable {
    public var righe: [RigaRegistro] = []
    /// Righe che non si leggono (di solito l'ultima, tagliata da un'interruzione).
    public var illeggibili = 0
    public var stati: [ChiaveOperazione: StatoOperazione] = [:]

    public init() {}

    public init(dati: Data) {
        let decodificatore = JSONDecoder()
        for riga in dati.split(separator: 0x0A, omittingEmptySubsequences: true) {
            guard let r = try? decodificatore.decode(RigaRegistro.self, from: Data(riga)) else {
                illeggibili += 1
                continue
            }
            aggiungi(r)
        }
    }

    /// Legge `<destinazione>/.riordino/registro.jsonl`, se c'è.
    public static func leggi(destinazione: URL) -> LetturaRegistro? {
        let url = destinazione.appendingPathComponent(Recinto.cartellaLavoro).appendingPathComponent(Registro.nomeFile)
        guard let dati = try? Data(contentsOf: url) else { return nil }
        return LetturaRegistro(dati: dati)
    }

    mutating func aggiungi(_ r: RigaRegistro) {
        righe.append(r)
        guard let k = r.chiave else { return }
        var s = stati[k] ?? StatoOperazione()
        switch r.fase {
        case .intento:
            s.tentativi += 1
            s.parte = r.parte
            s.fatto = nil
            s.verificato = nil
            s.errore = nil
            s.ripreso = false
        case .fatto:
            s.fatto = r.sha256
            if r.motivo != nil { s.ripreso = true }
        case .verificato:
            s.verificato = r.sha256
            s.errore = nil
        case .errore:
            s.errore = r.motivo ?? "errore"
            s.verificato = nil
        case .avvio, .ripresa, .fine:
            break
        }
        stati[k] = s
    }

    public func stato(_ k: ChiaveOperazione) -> StatoOperazione? { stati[k] }
}

/// Chi scrive il registro (sempre attraverso il Recinto).
public final class Registro {
    public static let nomeFile = "registro.jsonl"

    private let file: FileInAggiunta
    private let codificatore: JSONEncoder
    private let ore: ISO8601DateFormatter
    /// Quello che si è scritto in questo giro, aggiunto a quello letto all'inizio.
    public private(set) var lettura: LetturaRegistro

    init(recinto: Recinto, letto: LetturaRegistro) throws {
        file = try recinto.apriInAggiunta(Registro.nomeFile)
        codificatore = JSONEncoder()
        codificatore.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        ore = ISO8601DateFormatter()
        ore.formatOptions = [.withInternetDateTime]
        ore.timeZone = TimeZone(identifier: "UTC")
        lettura = letto
    }

    public func adesso() -> String { ore.string(from: Date()) }

    /// Aggiunge una riga; con `scarica` la porta sul disco prima di tornare.
    public func scrivi(_ riga: RigaRegistro, scarica: Bool) throws {
        var byte = [UInt8](try codificatore.encode(riga))
        byte.append(0x0A)
        try file.aggiungi(byte, scarica: scarica)
        lettura.aggiungi(riga)
    }
}
