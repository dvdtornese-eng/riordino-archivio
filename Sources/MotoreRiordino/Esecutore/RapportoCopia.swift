// RapportoCopia.swift
// Il RAPPORTO della copia nuova (spec § 11): per ogni file del piano il destino compiuto o l'errore spiegato,
// i conti prima e dopo (file e byte) con il perché di ogni differenza, le viste, i file trovati in più.
// Si scrive in `<destinazione>/.riordino/rapporto.json` e, in parole, in `.riordino/rapporto.txt`.
// La pagina `RAPPORTO.html` alla radice del risultato, con l'accettazione (§ 12), sta in RapportoHTML.swift.

import Foundation

public enum StatoCopia: String, Codable, Sendable {
    /// Non si è cominciato: niente è stato scritto (destinazione non adatta, spazio, backup non riordinabile…).
    case rifiutata
    /// Ci si è fermati prima della fine (disco pieno): rilanciando lo stesso comando si riprende.
    case fermata
    /// Tutti i file sono scritti e verificati, i conti tornano.
    case completa
    /// Finita, ma alcuni file sono da controllare (elenco con il motivo).
    case daControllare = "da-controllare"
}

/// Il destino compiuto di un file del piano (spec § 11.1).
public enum EsitoFile: String, Codable, Sendable, CaseIterable {
    /// Scritto nel risultato e verificato (dimensione e impronta giuste).
    case scritto
    /// Stesso contenuto di un altro file, tenuto una volta sola.
    case doppione
    /// Il file non si può leggere nel backup (zip con password, compressione sconosciuta): non c'era niente da scrivere.
    case nonEstraibile = "non-estraibile"
    /// Errore spiegato nel motivo: il file non è nel risultato, o non è quello giusto.
    case daControllare = "da-controllare"
    /// Non ancora fatto (copia fermata prima): si fa rilanciando lo stesso comando.
    case nonFatto = "non-fatto"
}

public struct EsitoVoce: Codable, Sendable {
    public let n: Int
    public let da: String
    public let destino: TipoDestino
    public let a: String?
    public let esito: EsitoFile
    public let dim: UInt64
    /// SHA-256 del file nel risultato, riletto.
    public let sha256: String?
    /// Per i doppioni: il numero del file tenuto.
    public let doppioneDi: Int?
    public let motivo: String?
    /// Il file era già arrivato intero prima di un'interruzione: riconosciuto e verificato alla ripresa.
    public let ripreso: Bool?
}

public enum ModoVista: String, Codable, Sendable {
    /// Clone nella sua cartella (APFS, sul Mac): non occupa spazio.
    case clone
    /// Solo una riga dell'indice «Viste.html» che porta al file vero.
    case indice
}

public struct EsitoVistaCopia: Codable, Sendable {
    public let n: Int
    public let tipo: TipoVista
    public let a: String
    /// Il file del piano che la vista mostra.
    public let di: Int
    public let modo: ModoVista
    /// Il clone c'è ed è uguale al file vero, oppure la riga dell'indice porta a un file scritto.
    public let aPosto: Bool
    public let motivo: String?
}

/// Una riga del «perché i byte non sono identici» (spec § 11.2).
public struct DifferenzaByte: Codable, Sendable, Equatable {
    public let motivo: String
    public let file: Int
    /// Byte IN MENO nel risultato rispetto a prima (negativo: byte in più, per esempio gli zip estratti).
    public let byte: Int64
}

/// Un file che il rapporto mostra con il suo perché: un nome cambiato, o un file messo in «Da controllare».
public struct VoceSpiegata: Codable, Sendable, Equatable {
    public let da: String
    public let a: String
    public let perche: String

    /// I file che nel risultato hanno un nome (o una cartella) diverso da quello di prima.
    static func nomiCambiati(_ piano: Piano) -> [VoceSpiegata] {
        piano.file.compactMap { v -> VoceSpiegata? in
            guard let a = v.a, let perche = v.nomeCambiato else { return nil }
            return VoceSpiegata(da: v.da, a: a, perche: perche)
        }
    }

    /// I file che il programma non sa dove mettere.
    static func messiDaParte(_ piano: Piano) -> [VoceSpiegata] {
        piano.file.compactMap { v -> VoceSpiegata? in
            guard v.destino == .nonRiconosciuto, let a = v.a else { return nil }
            return VoceSpiegata(da: v.da, a: a, perche: v.motivo)
        }
    }
}

public struct ContiCopia: Codable, Sendable {
    /// Prima: i file del backup e i loro byte una volta estratti.
    public var prima = ContoFileByte()
    /// Prima: quanto occupa il backup sul disco (zip compressi più file sciolti).
    public var primaSuDisco: UInt64 = 0
    /// File e byte (del piano) per esito: la somma dei file è `prima.file`.
    public var perEsito: [String: ContoFileByte] = [:]
    /// Dopo: i file scritti e verificati nel risultato, con i byte MISURATI rileggendoli.
    public var dopo = ContoFileByte()
    /// Ogni differenza fra prima (su disco) e dopo, con il suo numero: la somma spiega tutto.
    public var differenze: [DifferenzaByte] = []
    public var viste = 0
    public var visteClonate = 0
    public var visteNellIndice = 0
    public var visteDaControllare = 0
    /// Byte dei file del programma nel risultato (Viste.html e i file della posta), fuori dai conti dei file.
    public var byteDelProgramma: UInt64 = 0
    /// File della posta scritti e verificati (indice, allegati estratti, Da controllare.mbox): non sono file del
    /// backup, quindi stanno fuori dai conti «prima/dopo».
    public var fileDellaPosta = 0
    /// Vero se ogni file ha uno e un solo esito, i file scritti hanno i byte del piano e le differenze spiegano tutto.
    public var tornano = false
}

public struct RapportoCopia: Codable, Sendable {
    public var versione = 1
    public var modalita = "copia-nuova"
    public let sorgente: String
    public let destinazione: String
    /// Identità dell'esecuzione (`.riordino/esecuzione.json`).
    public var esecuzione: String?
    public var stato: StatoCopia
    /// Codice di uscita del comando «riordino copia».
    public var codice: Int32
    public var spiegazione: String
    /// Vero se questo giro ha ripreso una copia cominciata prima.
    public var ripresa = false
    /// Quanti giri (avvii e riprese) ci sono nel registro.
    public var giri = 0
    /// Come si è rinominato senza sovrascrivere (vedi Recinto): rename-excl, link-unlink, controllo-e-rinomina.
    public var rinomina: String?
    /// «Viste.html» se l'indice delle viste è stato scritto.
    public var indiceViste: String?
    /// La posta (passo 7): indice, allegati estratti, messaggi da controllare.
    public var posta: RapportoPosta?
    /// File scritti in questo giro (gli altri erano già fatti).
    public var scrittiInQuestoGiro = ContoFileByte()
    public var file: [EsitoVoce] = []
    public var viste: [EsitoVistaCopia] = []
    public var conti: ContiCopia?
    public var problemi: [Problema] = []
    /// File trovati nel risultato che non sono del piano (né viste, né file del programma).
    public var fileEstranei: [String] = []
    /// Temporanei «.riordino-parte-…» rimasti (dopo una copia finita non ce ne devono essere).
    public var temporaneiRimasti: [String] = []
    /// Nomi cambiati e file messi in «Da controllare», con il perché (per «RAPPORTO.html»).
    public var nomiCambiati: [VoceSpiegata]?
    public var messiDaParte: [VoceSpiegata]?
    public var righeRegistro = 0
    /// Righe del registro che non si leggono (di solito l'ultima, tagliata da un'interruzione).
    public var righeIlleggibili = 0

    public init(sorgente: String, destinazione: String, stato: StatoCopia, codice: Int32, spiegazione: String) {
        self.sorgente = sorgente
        self.destinazione = destinazione
        self.stato = stato
        self.codice = codice
        self.spiegazione = spiegazione
    }
}

/// Il rapporto in parole semplici (`riordino copia` senza --json, e `.riordino/rapporto.txt`).
public enum TestoCopia {
    public static func testo(_ r: RapportoCopia) -> String {
        var t: [String] = []
        let titolo: String
        switch r.stato {
        case .rifiutata: titolo = "Copia nuova: non cominciata"
        case .fermata: titolo = "Copia nuova: fermata prima della fine"
        case .completa: titolo = "Copia nuova: finita"
        case .daControllare: titolo = "Copia nuova: finita, con file da controllare"
        }
        t.append(titolo)
        t.append(String(repeating: "=", count: titolo.count))
        t.append("")
        t.append(r.spiegazione)
        t.append("")
        t.append("Backup (mai toccato): \(r.sorgente)")
        t.append("Risultato: \(r.destinazione)")
        if r.ripresa { t.append("Questo giro ha ripreso una copia cominciata prima (giri in tutto: \(r.giri)).") }
        if let c = r.conti {
            t.append("")
            t.append("Conti")
            t.append("-----")
            let doppioni = c.perEsito[EsitoFile.doppione.rawValue] ?? ContoFileByte()
            t.append("  Prima: \(Testo.conta(c.prima.file, "file", "file")), \(Testo.byte(c.primaSuDisco)) sul disco "
                     + "(\(Testo.byte(c.prima.byte)) una volta estratti)")
            t.append("  Dopo:  \(Testo.conta(c.dopo.file, "file scritto e verificato", "file scritti e verificati")), "
                     + "\(Testo.byte(c.dopo.byte))"
                     + (doppioni.file > 0 ? " (più \(Testo.conta(doppioni.file, "doppione identico tenuto", "doppioni identici tenuti")) una volta)" : ""))
            t.append("")
            t.append("  Perché i byte non sono identici:")
            for d in c.differenze {
                let segno = d.byte >= 0 ? "-" : "+"
                t.append("    \(segno) \(Testo.byte(UInt64(abs(d.byte))))  \(d.motivo)"
                         + (d.file > 0 ? " (\(Testo.conta(d.file, "file", "file")))" : ""))
            }
            t.append("    = \(Testo.byte(c.dopo.byte)) nel risultato")
            if c.viste > 0 {
                var v = "  Viste: \(Testo.numero(c.viste)) collegamenti, nessuna copia in più"
                var parti: [String] = []
                if c.visteClonate > 0 { parti.append("\(Testo.numero(c.visteClonate)) come cloni") }
                if c.visteNellIndice > 0 { parti.append("\(Testo.numero(c.visteNellIndice)) solo nell'indice \(NomiRisultato.indiceViste)") }
                if !parti.isEmpty { v += " (" + Testo.elenco(parti) + ")" }
                t.append(v)
                if c.visteDaControllare > 0 { t.append("  Viste da controllare: \(Testo.numero(c.visteDaControllare))") }
            }
            t.append("")
            t.append(c.tornano ? "  I conti tornano: ogni file del backup ha il suo destino."
                               : "  I CONTI NON TORNANO: qualche file non ha un destino o non è quello giusto. Non accettare il risultato.")
        }
        t += TestoPosta.righe(r.posta)
        let daControllare = r.file.filter { $0.esito == .daControllare }
        if !daControllare.isEmpty {
            t.append("")
            t.append("Da controllare (\(Testo.numero(daControllare.count)))")
            for e in daControllare.prefix(50) {
                t.append("  \(e.a ?? e.da): \(e.motivo ?? "errore")")
            }
            if daControllare.count > 50 { t.append("  … e altri \(Testo.numero(daControllare.count - 50)) (elenco completo in rapporto.json)") }
            t.append("  Rilanciando lo stesso comando il programma riprova questi file (mai sopra un file che c'è già).")
        }
        let nonFatti = r.file.filter { $0.esito == .nonFatto }.count
        if nonFatti > 0 {
            t.append("")
            t.append("Ancora da fare: \(Testo.conta(nonFatti, "file", "file")). Rilancia lo stesso comando per riprendere.")
        }
        let visteMale = r.viste.filter { !$0.aPosto }
        if !visteMale.isEmpty {
            t.append("")
            t.append("Viste da controllare (\(Testo.numero(visteMale.count)))")
            for v in visteMale.prefix(20) { t.append("  \(v.a): \(v.motivo ?? "il file che mostra non è nel risultato")") }
        }
        if !r.fileEstranei.isEmpty {
            t.append("")
            t.append("File nel risultato che non vengono dal piano (\(Testo.numero(r.fileEstranei.count))):")
            for f in r.fileEstranei.prefix(20) { t.append("  \(f)") }
        }
        if !r.temporaneiRimasti.isEmpty {
            t.append("")
            t.append("File temporanei rimasti (\(Testo.numero(r.temporaneiRimasti.count))): si tolgono al prossimo giro.")
        }
        let avvisi = r.problemi.filter { $0.gravita != .info }
        if !avvisi.isEmpty {
            t.append("")
            t.append("Avvisi")
            for p in avvisi { t.append("  - \(p.messaggio)") }
        }
        if r.stato != .rifiutata {
            t.append("")
            t.append("Registro: \(Testo.conta(r.righeRegistro, "riga", "righe")) in .riordino/\(Registro.nomeFile)"
                     + (r.righeIlleggibili > 0 ? " (\(r.righeIlleggibili) illeggibili, tagliate da un'interruzione)" : ""))
            if let m = r.rinomina { t.append("Nomi finali dati senza mai sovrascrivere (modo: \(m)).") }
        }
        t.append("")
        t.append("Nel backup non è stato scritto, spostato o cancellato nulla.")
        return t.joined(separator: "\n") + "\n"
    }
}
