// RapportoAnnullamento.swift
// Il RAPPORTO dell'annullamento (spec § 9.5): per ogni file che il programma aveva scritto, cosa ne è stato
// (tolto, già tolto, non c'era, da togliere nell'anteprima, da controllare con il motivo), i conti in file e byte,
// i temporanei e le cartelle tolti, e quello che è rimasto nella destinazione.
// Con `--si` si scrive anche in `<destinazione>/.riordino/annullamento.json` e, in parole, in `annullamento.txt`.
// Per un riordino sul posto (modalità «sul-posto») ci sono in più i file rimessi nel backup e i doppioni rifatti.

import Foundation

public enum StatoAnnullamento: String, Codable, Sendable {
    /// Non si è cominciato: niente è stato toccato (nessuna copia qui, registro illeggibile, un'altra esecuzione…).
    case rifiutato
    /// Senza `--si`: si mostra cosa si toglierebbe, senza toccare nulla.
    case anteprima
    /// Tutto quello che il programma aveva scritto è stato tolto (o non c'era più).
    case completo
    /// Alcuni file scritti dal programma sono rimasti, ognuno con il suo motivo.
    case daControllare = "da-controllare"
}

/// Che cosa aveva scritto il programma.
public enum TipoScritto: String, Codable, Sendable {
    /// Un file del piano (estratto da uno zip o copiato).
    case file
    /// Una vista fatta come clone (solo Mac con APFS).
    case vista
    /// Un file prodotto dal programma (Viste.html).
    case prodotto
    /// Sul posto: un doppione di uno zip tolto, rifatto nel backup (non era nel risultato).
    case doppione
}

public enum EsitoAnnullamento: String, Codable, Sendable, CaseIterable {
    /// Tolto in questo giro.
    case tolto
    /// Tolto da un annullamento precedente (ripreso).
    case giaTolto = "gia-tolto"
    /// Al suo posto non c'è niente: non era stato scritto (copia interrotta) o l'ha già tolto qualcun altro.
    case assente
    /// Anteprima: si toglierebbe (se le impronte tornano).
    case daTogliere = "da-togliere"
    /// Non si toglie: il motivo è nella voce.
    case daControllare = "da-controllare"
    /// Sul posto: tornato nel backup in questo giro (al suo posto di prima, o in «Takeout ripristinato»).
    case rimesso
    /// Sul posto: doppione di uno zip tolto rifatto nel backup in questo giro (copia identica del file tenuto).
    case ricreato
    /// Sul posto: rimesso o rifatto da un annullamento precedente (ripreso).
    case giaFatto = "gia-fatto"
    /// Sul posto, anteprima: tornerebbe nel backup.
    case daRimettere = "da-rimettere"
    /// Sul posto, anteprima: si rifarebbe nel backup.
    case daRicreare = "da-ricreare"
}

public struct VoceAnnullamento: Codable, Sendable {
    public let tipo: TipoScritto
    /// Numero del file nel piano, o della vista.
    public let n: Int?
    /// Il percorso nel risultato.
    public let a: String
    /// Da dove veniva (nel backup per i file; il file vero per le viste).
    public let da: String?
    public let dim: UInt64
    public let esito: EsitoAnnullamento
    public let motivo: String?
    /// Sul posto: dove il file è tornato (o tornerebbe) nel backup.
    public let nelBackup: String?
}

public struct ContiAnnullamento: Codable, Sendable {
    /// File e byte per esito (chiavi: i valori di EsitoAnnullamento).
    public var perEsito: [String: ContoFileByte] = [:]
    /// Temporanei «.riordino-parte-…» tolti (o da togliere, nell'anteprima).
    public var temporanei = 0
    /// Anteprima: cartelle create dal programma che ci sono ancora (si tolgono quelle che restano vuote).
    public var cartelleDelProgramma = 0
    /// Cartelle vuote tolte.
    public var cartelleTolte = 0

    public init() {
        for e in EsitoAnnullamento.allCases { perEsito[e.rawValue] = ContoFileByte() }
    }

    mutating func aggiungi(_ e: EsitoAnnullamento, _ dim: UInt64) {
        perEsito[e.rawValue, default: ContoFileByte()].aggiungi(dim)
    }

    public func conto(_ e: EsitoAnnullamento) -> ContoFileByte { perEsito[e.rawValue] ?? ContoFileByte() }
}

public struct RapportoAnnullamento: Codable, Sendable {
    public var versione = 1
    public var modalita = "copia-nuova"
    public let destinazione: String
    /// Dove si sono cercati gli originali (il backup della copia, o quello indicato con --backup).
    public var backup: String?
    /// Sul posto: la cartella del backup dove tornano i file degli zip tolti (nil se nessuno zip era stato tolto).
    public var ripristino: String?
    /// Identità della copia annullata (`.riordino/esecuzione.json`).
    public var esecuzione: String?
    public var stato: StatoAnnullamento
    /// Codice di uscita del comando «riordino annulla».
    public var codice: Int32
    public var spiegazione: String
    /// Quanti annullamenti (giri) ci sono nel registro, compreso questo.
    public var giri = 0
    public var conti = ContiAnnullamento()
    /// Una voce per ogni file che il programma aveva scritto (o cominciato a scrivere), dal più recente.
    public var voci: [VoceAnnullamento] = []
    /// Temporanei del programma che non si sono potuti togliere, con il motivo.
    public var temporaneiRimasti: [String] = []
    /// Cartelle create dal programma che restano perché non sono vuote.
    public var cartelleRimaste: [String] = []
    /// File nella destinazione che il programma non ha scritto: non si toccano mai.
    public var fileEstranei: [String] = []
    public var problemi: [Problema] = []
    public var righeRegistro = 0
    /// Righe del registro che non si leggono (di solito l'ultima, tagliata da un'interruzione).
    public var righeIlleggibili = 0

    public init(destinazione: String, stato: StatoAnnullamento, codice: Int32, spiegazione: String) {
        self.destinazione = destinazione
        self.stato = stato
        self.codice = codice
        self.spiegazione = spiegazione
    }
}

/// Il rapporto in parole semplici (`riordino annulla` senza --json, e `.riordino/annullamento.txt`).
public enum TestoAnnullamento {
    public static func testo(_ r: RapportoAnnullamento) -> String {
        var t: [String] = []
        let titolo: String
        switch r.stato {
        case .rifiutato: titolo = "Annullamento: non cominciato"
        case .anteprima: titolo = "Annullamento: anteprima (non ho toccato nulla)"
        case .completo: titolo = "Annullamento: finito"
        case .daControllare: titolo = "Annullamento: finito, con file da controllare"
        }
        t.append(titolo)
        t.append(String(repeating: "=", count: titolo.count))
        t.append("")
        t.append(r.spiegazione)
        t.append("")
        let sulPosto = r.modalita == SulPosto.modalita
        t.append((sulPosto ? "Risultato del riordino: " : "Risultato della copia: ") + r.destinazione)
        if let b = r.backup { t.append((sulPosto ? "Backup: " : "Backup (mai toccato): ") + b) }
        if let p = r.ripristino {
            t.append("I file degli zip tolti tornano in: \(r.backup.map { $0 + "/" } ?? "")\(p)")
        }
        if r.stato != .rifiutato {
            let c = r.conti
            func riga(_ e: EsitoAnnullamento, _ parole: String) {
                let n = c.conto(e)
                if n.file > 0 { t.append("  \(parole): \(Testo.conta(n.file, "file", "file")), \(Testo.byte(n.byte))") }
            }
            t.append("")
            t.append("Conti")
            t.append("-----")
            riga(.daRimettere, "Da rimettere nel backup")
            riga(.daRicreare, "Doppioni da rifare nel backup")
            riga(.daTogliere, "Da togliere")
            riga(.rimesso, "Rimessi nel backup adesso")
            riga(.ricreato, "Doppioni rifatti nel backup adesso")
            riga(.giaFatto, "Rimessi o rifatti in un giro precedente")
            riga(.tolto, "Tolti adesso")
            riga(.giaTolto, "Tolti in un giro precedente")
            riga(.assente, "Non c'erano (copia interrotta prima, o già tolti da altri)")
            riga(.daControllare, "Da controllare, restano dove sono")
            if c.temporanei > 0 {
                t.append("  Temporanei del programma \(r.stato == .anteprima ? "da togliere" : "tolti"): \(Testo.numero(c.temporanei))")
            }
            if r.stato == .anteprima, c.cartelleDelProgramma > 0 {
                t.append("  Cartelle create dal programma: \(Testo.numero(c.cartelleDelProgramma)) (si tolgono quelle che restano vuote)")
            }
            if c.cartelleTolte > 0 { t.append("  Cartelle vuote tolte: \(Testo.numero(c.cartelleTolte))") }
        }
        let daControllare = r.voci.filter { $0.esito == .daControllare }
        if !daControllare.isEmpty {
            t.append("")
            t.append("Da controllare (\(Testo.numero(daControllare.count)))")
            for v in daControllare.prefix(50) {
                t.append("  \(v.a.isEmpty ? (v.nelBackup ?? v.da ?? "?") : v.a): \(v.motivo ?? "non tolto")")
            }
            if daControllare.count > 50 {
                t.append("  … e altri \(Testo.numero(daControllare.count - 50)) (elenco completo in annullamento.json)")
            }
        }
        if !r.temporaneiRimasti.isEmpty {
            t.append("")
            t.append("Temporanei rimasti (\(Testo.numero(r.temporaneiRimasti.count)))")
            for p in r.temporaneiRimasti.prefix(20) { t.append("  \(p)") }
        }
        if !r.cartelleRimaste.isEmpty {
            t.append("")
            t.append("Cartelle rimaste perché non sono vuote (\(Testo.numero(r.cartelleRimaste.count)))")
            for p in r.cartelleRimaste.prefix(20) { t.append("  \(p)") }
        }
        if !r.fileEstranei.isEmpty {
            t.append("")
            t.append("File che non ha scritto il programma: restano dove sono (\(Testo.numero(r.fileEstranei.count)))")
            for p in r.fileEstranei.prefix(20) { t.append("  \(p)") }
        }
        let avvisi = r.problemi.filter { $0.gravita != .info }
        if !avvisi.isEmpty {
            t.append("")
            t.append("Avvisi")
            for p in avvisi { t.append("  - \(p.messaggio)") }
        }
        if r.stato != .rifiutato {
            t.append("")
            t.append("Registro: \(Testo.conta(r.righeRegistro, "riga", "righe")) in .riordino/\(Registro.nomeFile)"
                     + (r.righeIlleggibili > 0 ? " (\(r.righeIlleggibili) illeggibili, tagliate da un'interruzione)" : ""))
        }
        t.append("")
        if sulPosto && r.stato != .rifiutato && r.stato != .anteprima {
            t.append("Dal backup non è stato cancellato nulla: ci sono tornati i file del riordino (e i doppioni rifatti).")
        } else {
            t.append("Nel backup non è stato scritto, spostato o cancellato nulla.")
        }
        return t.joined(separator: "\n") + "\n"
    }
}
