// RapportoSulPosto.swift
// Il RAPPORTO del riordino sul posto (spec § 9, § 11): com'è andata, file per file, zip per zip. Ha la stessa forma
// del rapporto della copia nuova (EsitoVoce, ContiCopia) più quello che è solo del lavoro sul posto: il consenso, i
// file spostati e quelli estratti, gli zip (tolti, rimasti con il motivo), lo spazio (§ 9.4).
// Si scrive in `<risultato>/.riordino/rapporto.json` e, in parole, in `.riordino/rapporto.txt`.

import Foundation

public enum StatoSulPosto: String, Codable, Sendable {
    /// Non si è cominciato: niente è stato toccato (destinazione non adatta, parola sbagliata, spazio…).
    case rifiutato
    /// Senza la parola di consenso: solo l'anteprima, niente è stato toccato.
    case anteprima
    /// Ci si è fermati prima della fine (spazio finito): rilanciando si riprende.
    case fermato
    /// Tutti i file sono al loro posto e verificati, gli zip svuotati sono stati tolti, i conti tornano.
    case completo
    /// Finito, ma qualche file o zip è da controllare (elenco con il motivo).
    case daControllare = "da-controllare"
}

/// Che ne è di uno zip del backup.
public enum EsitoZip: String, Codable, Sendable, CaseIterable {
    /// Svuotato, controllato e tolto in questo giro.
    case tolto
    /// Era già stato tolto in un giro precedente.
    case giaTolto = "gia-tolto"
    /// Resta dov'è: il motivo lo spiega (incompleto, non di Takeout, un controllo non è tornato…).
    case resta
    /// Anteprima: si toglierebbe, una volta svuotato e controllato.
    case daTogliere = "da-togliere"
    /// Non ancora svuotato (il giro si è fermato prima): si continua rilanciando.
    case daFare = "da-fare"
}

public struct ZipSulPosto: Codable, Sendable {
    public let nome: String
    /// Quanto occupa sul disco (all'inizio).
    public let dimensione: UInt64
    /// Quanti file del piano contiene.
    public let file: Int
    /// Il suo posto nell'ordine scelto per liberare spazio presto (1 = il primo).
    public let ordine: Int?
    public let esito: EsitoZip
    public let motivo: String?
    /// Vero se si poteva togliere ma un controllo non è tornato (riga «tenuto» nel registro): è da guardare.
    public let controllato: Bool
}

/// Lo spazio (spec § 9.4): non serve quanto tutto il backup, ma il massimo che si occupa in più durante il lavoro.
public struct SpazioSulPosto: Codable, Sendable {
    /// Il massimo di byte in più, svuotando gli zip nell'ordine scelto.
    public let picco: UInt64
    /// Il margine di lavoro da lasciare libero.
    public let margine: UInt64
    /// Picco + 10 % + margine (nil: più di quanti byte esistano).
    public let necessario: UInt64?
    /// Lo spazio libero sul disco del backup (nil: non si sa).
    public let liberi: UInt64?
    public let basta: Bool?
    /// I byte che si liberano togliendo gli zip svuotati e verificati.
    public let liberabili: UInt64
    public var spiegazione: String
}

public struct RapportoSulPosto: Codable, Sendable {
    public var versione = 1
    public var modalita = SulPosto.modalita
    public let backup: String
    public let destinazione: String
    /// Identità dell'esecuzione (`.riordino/esecuzione.json`).
    public var esecuzione: String?
    public var stato: StatoSulPosto
    /// Codice di uscita del comando «riordino sulposto».
    public var codice: Int32
    public var spiegazione: String
    /// Le avvertenze della spec § 9.3, da mostrare prima di cominciare.
    public var avvertenze: [String] = []
    /// La cartella del backup dove tornerebbero, annullando, i file degli zip tolti («Takeout ripristinato» o
    /// «iCloud ripristinato»); nil se il tipo di backup non si sa ancora.
    public var ripristino: String?
    /// Vero se in questo giro la parola di consenso è stata scritta nel registro.
    public var consenso = false
    /// Vero se questo giro ha ripreso un riordino cominciato prima.
    public var ripresa = false
    /// Quanti giri (avvii e riprese) ci sono nel registro.
    public var giri = 0
    /// Come si è rinominato senza sovrascrivere (vedi Recinto): rename-excl, link-unlink, controllo-e-rinomina.
    public var rinomina: String?
    /// «Viste.html» se l'indice delle viste è stato scritto.
    public var indiceViste: String?
    /// La posta (passo 7): indice, allegati estratti, messaggi da controllare.
    public var posta: RapportoPosta?
    /// File spostati o estratti in questo giro (gli altri erano già fatti).
    public var fattiInQuestoGiro = ContoFileByte()
    /// File sciolti spostati nel risultato (in tutto, verificati).
    public var spostati = ContoFileByte()
    /// File estratti dagli zip nel risultato (in tutto, verificati).
    public var estratti = ContoFileByte()
    /// Zip tolti (in tutto) e i byte liberati.
    public var zipTolti = ContoFileByte()
    /// Doppioni sciolti: restano dove sono, nel backup (non si cancella mai un file sciolto).
    public var doppioniSciolti = ContoFileByte()
    /// Anteprima: file sciolti da spostare e file da estrarre.
    public var daSpostare: ContoFileByte?
    public var daEstrarre: ContoFileByte?
    public var file: [EsitoVoce] = []
    public var viste: [EsitoVistaCopia] = []
    public var conti: ContiCopia?
    public var zip: [ZipSulPosto] = []
    public var spazio: SpazioSulPosto?
    public var problemi: [Problema] = []
    /// File trovati nel risultato che non sono del piano (né viste, né file del programma).
    public var fileEstranei: [String] = []
    /// Temporanei «.riordino-parte-…» rimasti nel risultato.
    public var temporaneiRimasti: [String] = []
    /// Nomi cambiati e file messi in «Da controllare», con il perché (per «RAPPORTO.html»).
    public var nomiCambiati: [VoceSpiegata]?
    public var messiDaParte: [VoceSpiegata]?
    public var righeRegistro = 0
    public var righeIlleggibili = 0

    public init(backup: String, destinazione: String, stato: StatoSulPosto, codice: Int32, spiegazione: String) {
        self.backup = backup
        self.destinazione = destinazione
        self.stato = stato
        self.codice = codice
        self.spiegazione = spiegazione
    }
}

/// Il rapporto in parole semplici (`riordino sulposto` senza --json, e `.riordino/rapporto.txt`).
public enum TestoSulPosto {
    public static func testo(_ r: RapportoSulPosto) -> String {
        var t: [String] = []
        let titolo: String
        switch r.stato {
        case .rifiutato: titolo = "Riordino sul posto: non cominciato"
        case .anteprima: titolo = "Riordino sul posto: anteprima (non ho toccato nulla)"
        case .fermato: titolo = "Riordino sul posto: fermato prima della fine"
        case .completo: titolo = "Riordino sul posto: finito"
        case .daControllare: titolo = "Riordino sul posto: finito, con cose da controllare"
        }
        t.append(titolo)
        t.append(String(repeating: "=", count: titolo.count))
        t.append("")
        if r.stato == .anteprima || r.stato == .rifiutato, !r.avvertenze.isEmpty {
            t.append("Prima di cominciare")
            t.append("------------------")
            for a in r.avvertenze { t.append("  - \(a)") }
            t.append("")
        }
        t.append(r.spiegazione)
        t.append("")
        t.append("Backup: \(r.backup)")
        if !r.destinazione.isEmpty { t.append("Risultato: \(r.destinazione)") }
        if r.ripresa { t.append("Questo giro ha ripreso un riordino cominciato prima (giri in tutto: \(max(r.giri, 1))).") }
        if r.consenso { t.append("Consenso: la parola \(Registro.parolaConsenso) è scritta nel registro per questo giro.") }

        if r.stato == .anteprima {
            t.append("")
            t.append("Cosa farei")
            t.append("----------")
            if let s = r.daSpostare {
                t.append("  Sposterei \(Testo.conta(s.file, "file sciolto", "file sciolti")) (\(Testo.byte(s.byte))): "
                         + "una rinomina, niente copie.")
            }
            if let e = r.daEstrarre {
                t.append("  Estrarrei \(Testo.conta(e.file, "file", "file")) dagli zip (\(Testo.byte(e.byte))), uno zip alla volta.")
            }
            if r.doppioniSciolti.file > 0 {
                t.append("  \(Testo.conta(r.doppioniSciolti.file, "doppione sciolto resta", "doppioni sciolti restano")) "
                         + "dov'è nel backup: non cancello mai un file sciolto.")
            }
        } else if r.stato != .rifiutato {
            t.append("")
            t.append("Fatto")
            t.append("-----")
            t.append("  Spostati: \(Testo.conta(r.spostati.file, "file", "file")) (\(Testo.byte(r.spostati.byte)))")
            t.append("  Estratti dagli zip: \(Testo.conta(r.estratti.file, "file", "file")) (\(Testo.byte(r.estratti.byte)))")
            t.append("  Zip tolti: \(Testo.numero(r.zipTolti.file)) (\(Testo.byte(r.zipTolti.byte)) liberati)")
            if r.doppioniSciolti.file > 0 {
                t.append("  Doppioni sciolti rimasti nel backup: \(Testo.numero(r.doppioniSciolti.file))")
            }
            if let c = r.conti {
                t.append("")
                let doppioni = c.perEsito[EsitoFile.doppione.rawValue] ?? ContoFileByte()
                t.append("  Prima: \(Testo.conta(c.prima.file, "file", "file")), \(Testo.byte(c.primaSuDisco)) sul disco "
                         + "(\(Testo.byte(c.prima.byte)) una volta estratti)")
                t.append("  Dopo:  \(Testo.conta(c.dopo.file, "file al suo posto e verificato", "file al loro posto e verificati")), "
                         + "\(Testo.byte(c.dopo.byte))"
                         + (doppioni.file > 0 ? " (più \(Testo.conta(doppioni.file, "doppione identico tenuto", "doppioni identici tenuti")) una volta)" : ""))
                if c.viste > 0 {
                    t.append("  Viste: \(Testo.numero(c.viste)) collegamenti, nessuna copia in più"
                             + (c.visteDaControllare > 0 ? " (\(Testo.numero(c.visteDaControllare)) da controllare)" : ""))
                }
                t.append(c.tornano ? "  I conti tornano: ogni file del backup ha il suo destino."
                                   : "  I CONTI NON TORNANO: qualche file non ha un destino o non è quello giusto.")
            }
            t += TestoPosta.righe(r.posta)
        }

        if !r.zip.isEmpty {
            t.append("")
            t.append("Zip (\(Testo.numero(r.zip.count)), nell'ordine in cui li svuoto)")
            for z in r.zip {
                let esito: String
                switch z.esito {
                case .tolto: esito = "svuotato, controllato e tolto"
                case .giaTolto: esito = "già tolto in un giro precedente"
                case .resta: esito = z.controllato ? "RESTA (un controllo non è tornato)" : "resta"
                case .daTogliere: esito = "da svuotare e togliere"
                case .daFare: esito = "ancora da svuotare"
                }
                let ordine = z.ordine.map { "\($0). " } ?? "   "
                t.append("  \(ordine)\(z.nome) (\(Testo.byte(z.dimensione)), \(Testo.conta(z.file, "file", "file"))): \(esito)"
                         + (z.motivo.map { ": \($0)" } ?? ""))
            }
        }
        if let s = r.spazio {
            t.append("")
            t.append("Spazio")
            t.append("------")
            t.append("  \(s.spiegazione)")
            if r.stato == .anteprima, s.liberabili > 0 {
                t.append("  Senza la parola \(Registro.parolaConsenso) gli zip restano tutti: togliendoli si libererebbero "
                         + "\(Testo.byte(s.liberabili)).")
            }
        }

        let daControllare = r.file.filter { $0.esito == .daControllare }
        if !daControllare.isEmpty {
            t.append("")
            t.append("Da controllare (\(Testo.numero(daControllare.count)))")
            for e in daControllare.prefix(50) { t.append("  \(e.a ?? e.da): \(e.motivo ?? "errore")") }
            if daControllare.count > 50 { t.append("  … e altri \(Testo.numero(daControllare.count - 50)) (elenco completo in rapporto.json)") }
            t.append("  Questi file non sono persi: sono ancora nel backup, nel loro zip o al loro posto.")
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
        t.append("")
        switch r.stato {
        case .rifiutato, .anteprima:
            t.append("Nel backup non è stato scritto, spostato o cancellato nulla.")
        case .fermato, .completo, .daControllare:
            t.append("Registro: \(Testo.conta(r.righeRegistro, "riga", "righe")) in .riordino/\(Registro.nomeFile)"
                     + (r.righeIlleggibili > 0 ? " (\(r.righeIlleggibili) illeggibili, tagliate da un'interruzione)" : ""))
            if let m = r.rinomina { t.append("Nomi dati senza mai sovrascrivere (modo: \(m)).") }
            t.append("Per tornare a com'era prima: riordino annulla --destinazione «\(r.destinazione)». "
                     + "Gli zip tolti non tornano zip: tornano i loro file, identici, in "
                     + "«\(r.ripristino ?? ContestoSulPosto.nomeRipristino)».")
        }
        return t.joined(separator: "\n") + "\n"
    }
}
