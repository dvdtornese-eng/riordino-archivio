// Guida.swift
// La GUIDA del programma per il Mac (spec § 18 punto 9): i sette passi della finestra unica, cosa si è scelto e
// quando si può andare avanti. È solo logica, senza interfaccia: usa Foundation e il motore, compila e si prova
// anche su Linux. L'interfaccia SwiftUI (RiordinoBackupApp, solo macOS) la mostra e chiama i servizi qui accanto.
//
// I passi:
//   1 benvenuto      scegli Google Takeout oppure iCloud Foto (mai insieme)
//   2 cartella       scegli la cartella del backup; analisi e scheda «Cosa c'è nel tuo backup»
//   3 modo           «Copia nuova» (consigliata) oppure «Sul posto», con i conti dello spazio e le avvertenze;
//                    per «Sul posto» si scrive la parola RIORDINA
//   4 destinazione   dove va il risultato (sul posto: la cartella «Riordinato» dentro il backup, proposta da sola)
//   5 anteprima      l'albero del risultato e i conti, prima di cominciare
//   6 lavoro         l'esecuzione, con avanzamento, pausa e ripresa
//   7 fine           i conti prima/dopo, i file da controllare, «Apri la cartella», «Apri il rapporto», «Annulla tutto»
//
// Nessun passo cancella il backup: il motore scrive solo nella destinazione (copia nuova) o sposta dentro il backup
// con il consenso (sul posto), sempre attraverso il Recinto.

import Foundation
import MotoreRiordino

/// Che backup si vuole riordinare: si sceglie all'inizio e i due tipi non si mescolano mai.
public enum Procedura: String, Codable, CaseIterable, Sendable {
    case googleTakeout = "google-takeout"
    case iCloudFoto = "icloud-foto"

    public var nome: String {
        switch self {
        case .googleTakeout: return "Google Takeout"
        case .iCloudFoto: return "iCloud Foto"
        }
    }

    public var descrizione: String {
        switch self {
        case .googleTakeout:
            return "Gli zip scaricati da Google (takeout.google.com): foto, posta, Drive e gli altri servizi."
        case .iCloudFoto:
            return "Le foto e i video scaricati da iCloud: da privacy.apple.com, con icloudpd o esportati dall'app Foto."
        }
    }

    /// Il tipo di backup che il motore deve riconoscere nella cartella.
    public var tipo: TipoBackup {
        switch self {
        case .googleTakeout: return .googleTakeout
        case .iCloudFoto: return .iCloudFoto
        }
    }

    public static func da(_ tipo: TipoBackup) -> Procedura? {
        switch tipo {
        case .googleTakeout: return .googleTakeout
        case .iCloudFoto: return .iCloudFoto
        case .misto, .sconosciuto, .vuoto: return nil
        }
    }
}

/// Come si riordina: copia nuova (il backup si legge soltanto) o sul posto (dentro il backup, con il consenso).
public enum Modo: String, Codable, CaseIterable, Sendable {
    case copiaNuova = "copia-nuova"
    case sulPosto = "sul-posto"

    public var nome: String {
        switch self {
        case .copiaNuova: return "Copia nuova"
        case .sulPosto: return "Sul posto"
        }
    }
}

/// I sette passi della finestra.
public enum Passo: Int, CaseIterable, Comparable, Sendable {
    case benvenuto = 1, cartella, modo, destinazione, anteprima, lavoro, fine

    public static func < (a: Passo, b: Passo) -> Bool { a.rawValue < b.rawValue }

    public var titolo: String {
        switch self {
        case .benvenuto: return "Benvenuto"
        case .cartella: return "Il tuo backup"
        case .modo: return "Come riordinare"
        case .destinazione: return "Dove mettere il risultato"
        case .anteprima: return "Prima di cominciare"
        case .lavoro: return "Riordino in corso"
        case .fine: return "Fatto"
        }
    }

    /// «Passo 3 di 7», per chi usa VoiceOver e per la riga in cima.
    public var posizione: String { "Passo \(rawValue) di \(Passo.allCases.count)" }
}

/// La cartella scelta va bene per la procedura scelta?
public enum EsitoCartella: Equatable, Sendable {
    case va
    /// È un backup dell'altro tipo: si può cambiare procedura.
    case altraProcedura(Procedura)
    /// Google e Apple nella stessa cartella: non si riordina (mai insieme).
    case misto
    /// Vuota, non riconosciuta o non gestita (la libreria di Foto del Mac): la spiegazione del motore.
    case nonGestito(String)

    public static func di(_ analisi: Analisi, procedura: Procedura) -> EsitoCartella {
        let r = analisi.riconoscimento
        switch r.tipo {
        case .misto: return .misto
        case .vuoto, .sconosciuto: return .nonGestito(r.spiegazione)
        case .googleTakeout, .iCloudFoto:
            guard Pianificatore.siRiordina(r) else { return .nonGestito(r.spiegazione) }
            if let altra = Procedura.da(r.tipo), altra != procedura { return .altraProcedura(altra) }
            return .va
        }
    }

    /// In parole semplici, per la finestra; nil se va bene.
    public var messaggio: String? {
        switch self {
        case .va: return nil
        case .altraProcedura(let p):
            return "Questa cartella sembra un backup di \(p.nome), non quello che hai scelto all'inizio. "
                + "Puoi passare a \(p.nome) oppure scegliere un'altra cartella."
        case .misto:
            return "In questa cartella ci sono insieme file di Google e file di Apple. Il programma non li mescola: "
                + "metti il backup di Google e quello di iCloud in due cartelle diverse e riordinali uno alla volta."
        case .nonGestito(let spiegazione):
            return spiegazione
        }
    }
}

/// La parola che fa lavorare sul posto (spec § 9.3). Si scrive a mano: niente la scrive al posto della persona.
public enum Consenso {
    public static var parola: String { Registro.parolaConsenso }

    /// Vero solo per la parola esatta (maiuscole comprese), al più con spazi prima o dopo: è la stessa regola del motore.
    public static func valido(_ scritto: String) -> Bool {
        scritto.trimmingCharacters(in: .whitespacesAndNewlines) == parola
    }
}

/// I conti per scegliere il modo (passo 3): il piano della copia nuova e l'anteprima del riordino sul posto.
/// Si calcolano leggendo soltanto: nessun file si tocca.
public struct ContiModi: Sendable {
    /// Il piano con la destinazione proposta per la copia nuova (se c'è).
    public let pianoCopia: Piano
    /// L'anteprima sul posto (senza consenso): spazio, zip che si toglierebbero, avvertenze; oppure il rifiuto spiegato.
    public let sulPosto: RapportoSulPosto

    public init(pianoCopia: Piano, sulPosto: RapportoSulPosto) {
        self.pianoCopia = pianoCopia
        self.sulPosto = sulPosto
    }

    /// Sul posto si può scegliere: l'anteprima è pronta e lo spazio basta.
    public var sulPostoPossibile: Bool { sulPosto.stato == .anteprima && sulPosto.spazio?.basta == true }

    /// Lo spazio per la copia nuova potrebbe non bastare sul disco proposto (la persona può ancora sceglierne un altro).
    /// È una stima alta: i conti veloci non cercano i doppioni, che poi non si copiano.
    public var copiaNonBastaSulDiscoProposto: Bool { pianoCopia.spazio.basta == false }

    /// Perché sul posto non si può, in parole semplici; nil se si può.
    public var sulPostoNonPossibilePerche: String? {
        if sulPostoPossibile { return nil }
        if sulPosto.stato == .anteprima, let s = sulPosto.spazio {
            return "Sul disco del backup lo spazio non basta. " + s.spiegazione
        }
        return sulPosto.spiegazione
    }

    /// Lo spazio della copia nuova, in una frase.
    public var spazioCopia: String {
        let s = pianoCopia.spazio
        var t = "Serve circa \(Testo.byte(s.necessario)) di spazio libero sul disco dove metti la copia "
            + "(i file da scrivere più \(Testo.byte(s.margine)) di margine)."
        if let libero = s.libero {
            t += " Sul disco proposto ce ne sono \(Testo.byte(libero))"
            t += s.basta == false
                ? ": potrebbero non bastare (la stima conta anche i doppioni). Puoi scegliere un altro disco al passo dopo."
                : "."
        }
        return t
    }

    /// Lo spazio del riordino sul posto, in una frase; nil se sul posto non si sa calcolare.
    public var spazioSulPosto: String? {
        guard let s = sulPosto.spazio else { return nil }
        var t = ""
        if let n = s.necessario {
            t = "Mentre lavoro servono circa \(Testo.byte(n)) liberi sul disco del backup"
            if let l = s.liberi { t += " (ce ne sono \(Testo.byte(l)))" }
            t += "."
        }
        if s.liberabili > 0 {
            t += (t.isEmpty ? "" : " ") + "Alla fine si liberano \(Testo.byte(s.liberabili)): gli zip svuotati e controllati."
        }
        return t.isEmpty ? s.spiegazione : t
    }
}

/// Tutto quello che la persona ha scelto e quello che il motore ha risposto, passo per passo.
/// Le scelte di un passo cancellano i risultati dei passi dopo: non resta mai un conto vecchio sullo schermo.
public struct StatoGuida: Sendable {
    public private(set) var passo: Passo = .benvenuto
    public private(set) var procedura: Procedura?
    public private(set) var backup: URL?
    public private(set) var analisi: Analisi?
    public private(set) var conti: ContiModi?
    public private(set) var modo: Modo = .copiaNuova
    /// La parola scritta dalla persona (solo per «Sul posto»).
    public var parola = ""
    public private(set) var destinazione: URL?
    /// Il piano con la destinazione scelta (passo 5): l'albero e i conti dell'anteprima.
    public private(set) var pianoFinale: Piano?
    /// L'esito dell'ultimo lavoro (passo 6 e 7).
    public private(set) var esito: EsitoLavoro?
    /// Un messaggio da mostrare nel passo corrente (rifiuto del motore, errore).
    public var avviso: String?

    public init() {}

    // MARK: scelte

    public mutating func scegliProcedura(_ p: Procedura) {
        guard p != procedura else { return }
        procedura = p
        conti = nil
        // si riparte dalla copia nuova: i conti nuovi diranno se proporre il sul posto
        modo = .copiaNuova
        destinazione = nil
        pianoFinale = nil
        parola = ""
        avviso = nil
    }

    public mutating func scegliBackup(_ url: URL) {
        backup = url
        analisi = nil
        conti = nil
        // si riparte dalla copia nuova: i conti nuovi diranno se proporre il sul posto
        modo = .copiaNuova
        destinazione = nil
        pianoFinale = nil
        parola = ""
        avviso = nil
    }

    public mutating func registraAnalisi(_ a: Analisi) {
        analisi = a
        avviso = nil
    }

    public mutating func registraConti(_ c: ContiModi) {
        conti = c
        if modo == .sulPosto && !c.sulPostoPossibile { impostaModo(.copiaNuova) }
        // Lo spazio della copia potrebbe non bastare e il sul posto si può fare: si propone subito il sul posto
        // (si può cambiare).
        if c.copiaNonBastaSulDiscoProposto && c.sulPostoPossibile {
            impostaModo(.sulPosto)
            avviso = "Sul disco proposto lo spazio per la copia nuova potrebbe non bastare (la stima conta anche i "
                + "doppioni). Ti propongo «Sul posto»: non serve un altro disco. Se preferisci la copia nuova, "
                + "sceglila e al passo dopo scegli un altro disco."
        }
    }

    public mutating func scegliModo(_ m: Modo) {
        guard m != modo else { return }
        impostaModo(m)
        avviso = nil
    }

    /// Cambia il modo e cancella quello che dipendeva dal modo di prima (cartella del risultato, anteprima, parola):
    /// non resta mai la cartella o la parola di un modo con l'altro.
    private mutating func impostaModo(_ m: Modo) {
        guard m != modo else { return }
        modo = m
        destinazione = nil
        pianoFinale = nil
        parola = ""
    }

    public mutating func scegliDestinazione(_ url: URL?) {
        destinazione = url
        pianoFinale = nil
        avviso = nil
    }

    public mutating func registraPianoFinale(_ p: Piano) {
        pianoFinale = p
    }

    /// Com'è andata la cartella scelta rispetto alla procedura.
    public var esitoCartella: EsitoCartella? {
        guard let a = analisi, let p = procedura else { return nil }
        return EsitoCartella.di(a, procedura: p)
    }

    /// Il problema della destinazione scelta, dal piano (nil se va bene o se il piano non c'è ancora).
    /// Per «Sul posto» decide l'anteprima del motore (la cartella è dentro il backup apposta).
    public var problemaDestinazione: String? {
        guard modo == .copiaNuova, let p = pianoFinale else { return nil }
        guard let d = p.destinazione else { return "Scegli la cartella dove mettere la copia." }
        if d.usabile && p.spazio.basta != false { return nil }
        if d.dentroIlBackup { return "La copia nuova non può stare dentro la cartella del backup: scegli una cartella fuori." }
        if d.contieneIlBackup { return "La cartella scelta contiene il backup: scegli una cartella nuova, fuori dal backup." }
        if d.esiste && !d.eCartella { return "Quello che hai scelto è un file, non una cartella." }
        if d.esiste && d.vuota == false {
            return "La cartella scelta non è vuota: scegli una cartella vuota o creane una nuova."
        }
        if d.scrivibile == false { return "In questa cartella non si può scrivere: scegline un'altra." }
        if p.spazio.basta == false { return "Lo spazio non basta. " + p.spazio.spiegazione }
        return "Questa cartella non si può usare: scegline un'altra."
    }

    // MARK: andare avanti e indietro

    /// Si può premere «Continua»?
    public var puoAndareAvanti: Bool { perCheFermo == nil }

    /// Perché «Continua» è spento, in parole semplici (nil se si può andare avanti).
    public var perCheFermo: String? {
        switch passo {
        case .benvenuto:
            return procedura == nil ? "Scegli che backup vuoi riordinare." : nil
        case .cartella:
            guard backup != nil else { return "Scegli la cartella del backup." }
            guard analisi != nil else { return "Sto guardando cosa c'è nel backup…" }
            return esitoCartella?.messaggio
        case .modo:
            guard let c = conti else { return "Sto calcolando lo spazio che serve…" }
            if modo == .sulPosto {
                if let perche = c.sulPostoNonPossibilePerche { return perche }
                if !Consenso.valido(parola) { return "Per lavorare sul posto scrivi la parola \(Consenso.parola)." }
            }
            return nil
        case .destinazione:
            return destinazione == nil ? "Scegli dove mettere il risultato." : nil
        case .anteprima:
            guard pianoFinale != nil else { return "Sto preparando l'anteprima…" }
            return problemaDestinazione
        case .lavoro:
            return "Il lavoro non è finito."
        case .fine:
            return "Hai finito."
        }
    }

    /// Passa al passo dopo, se si può. Il passo 6 lo apre `comincia()`, il 7 `registraEsito(_:)`.
    @discardableResult
    public mutating func avanti() -> Bool {
        guard puoAndareAvanti, passo < .lavoro else { return false }
        if passo == .anteprima { return false }
        passo = Passo(rawValue: passo.rawValue + 1) ?? passo
        avviso = nil
        return true
    }

    /// Si può tornare indietro solo prima di cominciare (dopo, il lavoro è scritto nel registro).
    public var puoTornareIndietro: Bool { passo > .benvenuto && passo <= .anteprima }

    @discardableResult
    public mutating func indietro() -> Bool {
        guard puoTornareIndietro else { return false }
        passo = Passo(rawValue: passo.rawValue - 1) ?? passo
        avviso = nil
        return true
    }

    /// Il compito da dare al motore con le scelte fatte (nil se manca qualcosa).
    public var compito: CompitoLavoro? {
        guard let b = backup, let d = destinazione else { return nil }
        switch modo {
        case .copiaNuova: return .copia(backup: b, destinazione: d)
        case .sulPosto:
            guard Consenso.valido(parola) else { return nil }
            return .sulPosto(backup: b, destinazione: d, consenso: Consenso.parola)
        }
    }

    /// Dal passo 5 al passo 6: si comincia.
    @discardableResult
    public mutating func comincia() -> Bool {
        guard passo == .anteprima, puoAndareAvanti, compito != nil else { return false }
        passo = .lavoro
        esito = nil
        avviso = nil
        return true
    }

    /// Si riprende un lavoro lasciato a metà (anche dopo aver chiuso il programma): si va diretti al passo 6.
    public mutating func riprendi(_ r: LavoroRicordato) {
        self = StatoGuida()
        procedura = r.procedura
        backup = URL(fileURLWithPath: r.backup)
        modo = r.modo
        destinazione = URL(fileURLWithPath: r.destinazione)
        passo = .lavoro
        esito = .inPausa   // si riparte da «Riprendi»: niente comincia da solo
    }

    /// Com'è andato il lavoro: pausa e «fermato» restano al passo 6, un rifiuto torna al passo 5 con il motivo,
    /// la fine porta al passo 7.
    public mutating func registraEsito(_ e: EsitoLavoro) {
        esito = e
        switch e {
        case .inPausa:
            avviso = nil
        case .errore(let messaggio):
            avviso = "Il lavoro si è fermato per un errore: \(messaggio) Premi «Riprendi» per continuare da dove era rimasto."
        case .copia(let r):
            switch r.stato {
            case .rifiutata: passo = .anteprima; avviso = r.spiegazione
            case .fermata: avviso = r.spiegazione
            case .completa, .daControllare: passo = .fine; avviso = nil
            }
        case .sulPosto(let r):
            switch r.stato {
            case .rifiutato, .anteprima: passo = .anteprima; avviso = r.spiegazione
            case .fermato: avviso = r.spiegazione
            case .completo, .daControllare: passo = .fine; avviso = nil
            }
        case .annullamento:
            passo = .fine
        }
    }

    /// Il lavoro è in pausa (o fermo per un errore o per lo spazio): si può riprendere.
    public var daRiprendere: Bool {
        guard passo == .lavoro, let e = esito else { return false }
        switch e {
        case .inPausa, .errore: return true
        case .copia(let r): return r.stato == .fermata
        case .sulPosto(let r): return r.stato == .fermato
        case .annullamento: return false
        }
    }

    /// Ricomincia da capo (dopo la fine o dopo un annullamento).
    public mutating func ricomincia() {
        self = StatoGuida()
    }

    /// Il lavoro da ricordare se il programma si chiude a metà.
    public var daRicordare: LavoroRicordato? {
        guard let p = procedura, let b = backup, let d = destinazione else { return nil }
        return LavoroRicordato(procedura: p, modo: modo, backup: b.path, destinazione: d.path)
    }
}
