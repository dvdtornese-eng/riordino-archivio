// Modello.swift
// Il modello della finestra: tiene lo stato della guida (GuidaRiordino.StatoGuida) e chiama il motore SEMPRE su un
// filo di fondo, così la finestra non si blocca mai; i risultati tornano sul filo principale. Qui ci sono anche le
// cose che esistono solo sul Mac: i pannelli per scegliere le cartelle, il Finder, il Mac che non va in stop mentre
// si lavora, il ricordo di un lavoro lasciato a metà e le opzioni scelte (nelle preferenze del programma).

import AppKit
import SwiftUI
import GuidaRiordino
import MotoreRiordino

/// «Annulla tutto», nel passo 7: prima l'anteprima, poi la conferma.
enum StatoAnnulla {
    case nessuno
    case preparo
    case anteprima(RiassuntoAnnullamento)
    case inCorso
    case fatto(RiassuntoAnnullamento)
}

/// A che punto è la lettura dei contenuti per i doppioni, mentre si prepara l'anteprima (byte).
struct LetturaDoppioni: Equatable {
    let fatti: UInt64
    let totali: UInt64
}

final class ModelloGuida: ObservableObject {
    static let condiviso = ModelloGuida()

    @Published private(set) var stato = StatoGuida()
    /// Cosa sta facendo il motore prima di cominciare (analisi, conti, anteprima); nil se niente.
    @Published private(set) var occupato: String?
    /// Solo mentre si prepara l'anteprima: quanto si è letto per cercare i doppioni (per la barra).
    @Published private(set) var lettura: LetturaDoppioni?
    /// Il controllo della preparazione in corso, per il tasto «Annulla».
    private var controlloAnteprima: ControlloPiano?
    @Published private(set) var avanzamento: Avanzamento?
    /// La pausa è chiesta: il motore si ferma alla fine del file in corso.
    @Published private(set) var pausaChiesta = false
    @Published private(set) var annulla = StatoAnnulla.nessuno
    /// Un lavoro lasciato a metà l'ultima volta (si propone di riprenderlo nel passo 1).
    @Published private(set) var ricordato: LavoroRicordato?
    /// Al passo 7: si sta chiedendo conferma per «Accetto il risultato».
    @Published private(set) var chiedeAccettazione = false
    /// I riquadri chiusi in partenza: il modello ricorda se sono aperti (anche per le istantanee).
    @Published var opzioniAperte = false
    @Published var sceltaTipoAperta = false

    private let preferenze: UserDefaults
    private static let chiaveRicordo = "lavoroLasciatoAMeta"
    private static let chiaveScelte = "opzioniDelRiordino"
    private var lavoratore: Lavoratore?
    private var attivita: NSObjectProtocol?
    private var allaFine: [() -> Void] = []

    init(preferenze: UserDefaults = .standard) {
        self.preferenze = preferenze
        stato.cambiaScelte(Scelte.da(preferenze.data(forKey: Self.chiaveScelte)))
        if let r = LavoroRicordato.da(preferenze.data(forKey: Self.chiaveRicordo)), r.stato == .daRiprendere {
            ricordato = r
        } else {
            preferenze.removeObject(forKey: Self.chiaveRicordo)
        }
    }

    /// Il motore sta lavorando (copia, sul posto o annullamento).
    var lavoroInCorso: Bool { lavoratore != nil }

    // MARK: - passi 1-5

    func scegliProcedura(_ p: Procedura) { stato.scegliProcedura(p) }

    func scegliModo(_ m: Modo) { stato.scegliModo(m) }

    func impostaParola(_ s: String) { stato.parola = s }

    /// Cambia le opzioni (e le tiene per la prossima volta); se l'anteprima è già a schermo, si rifà.
    func cambiaScelte(_ s: Scelte) {
        guard occupato == nil, stato.opzioniBloccate == nil, s != stato.scelte else { return }
        stato.cambiaScelte(s)
        preferenze.set(s.dati(), forKey: Self.chiaveScelte)
        if stato.passo == .anteprima { preparaAnteprima() }
    }

    /// «Non è giusto? Scegli tu il tipo»: la cartella si riguarda con il tipo scelto.
    func scegliTipo(_ t: SceltaTipo) {
        guard occupato == nil, t.tipo != stato.tipoForzato else { return }
        stato.scegliTipo(t)
        analizza()
    }

    func avanti() {
        guard occupato == nil, stato.avanti() else { return }
        switch stato.passo {
        // cambiando procedura dopo aver scelto il tipo a mano, la cartella va riguardata
        case .cartella: if stato.analisi == nil { analizza() }
        case .modo: if stato.conti == nil { calcolaConti() }
        case .destinazione: if stato.destinazione == nil { proponiDestinazione() }
        case .anteprima: preparaAnteprima()
        default: break
        }
    }

    func indietro() {
        guard occupato == nil else { return }
        stato.indietro()
    }

    @MainActor
    func scegliCartellaBackup() {
        let pannello = NSOpenPanel()
        pannello.canChooseDirectories = true
        pannello.canChooseFiles = false
        pannello.allowsMultipleSelection = false
        pannello.canCreateDirectories = false
        pannello.prompt = "Scegli"
        pannello.message = stato.procedura == .iCloudFoto
            ? "Scegli la cartella con le tue foto e i tuoi video (scaricati da iCloud, anche zip, o una cartella qualsiasi)."
            : "Scegli la cartella con gli zip scaricati da Google Takeout."
        if pannello.runModal() == .OK, let url = pannello.url { usaBackup(url) }
    }

    /// Usa questa cartella come backup e la analizza (anche dalle prove automatiche).
    func usaBackup(_ url: URL) {
        stato.scegliBackup(url)
        sceltaTipoAperta = false
        analizza()
    }

    private func analizza() {
        guard let url = stato.backup else { return }
        let tipo = stato.tipoForzato
        inFondo("Guardo cosa c'è nel backup…", { try Servizi.analizza(url, tipoForzato: tipo) }) { [weak self] esito in
            guard let self = self, self.stato.backup == url, self.stato.tipoForzato == tipo else { return }
            switch esito {
            case .success(let a):
                self.stato.registraAnalisi(a)
                // se la cartella non va, la scelta del tipo si vede subito
                if self.stato.esitoCartella != .va { self.sceltaTipoAperta = true }
            case .failure(let e): self.stato.avviso = "Non riesco a leggere questa cartella: \(e)"
            }
        }
    }

    private func calcolaConti() {
        guard let backup = stato.backup else { return }
        let opzioni = stato.opzioniPiano()
        inFondo("Calcolo lo spazio che serve…", { try Servizi.conti(backup: backup, opzioni: opzioni) }) { [weak self] esito in
            guard let self = self, self.stato.backup == backup else { return }
            switch esito {
            case .success(let c): self.stato.registraConti(c)
            case .failure(let e): self.stato.avviso = "Non riesco a calcolare lo spazio: \(e)"
            }
        }
    }

    private func proponiDestinazione() {
        guard let backup = stato.backup else { return }
        switch stato.modo {
        case .copiaNuova: stato.scegliDestinazione(Proposte.copiaNuova(backup: backup))
        case .sulPosto: stato.scegliDestinazione(Proposte.sulPosto(backup: backup))
        }
    }

    /// Copia nuova: la persona sceglie un posto (un disco, una cartella); dentro si propone una cartella nuova.
    @MainActor
    func scegliPostoCopia() {
        guard let backup = stato.backup else { return }
        let pannello = NSOpenPanel()
        pannello.canChooseDirectories = true
        pannello.canChooseFiles = false
        pannello.allowsMultipleSelection = false
        pannello.canCreateDirectories = true
        pannello.prompt = "Metti qui"
        pannello.message = "Scegli dove mettere la copia nuova: un disco o una cartella fuori dal backup."
        guard pannello.runModal() == .OK, let url = pannello.url else { return }
        usaPostoCopia(url, backup: backup)
    }

    func usaPostoCopia(_ luogo: URL, backup: URL) {
        if let d = Proposte.copiaNuova(in: luogo, backup: backup) {
            stato.scegliDestinazione(d)
        } else {
            stato.scegliDestinazione(nil)
            stato.avviso = "La copia nuova va fuori dalla cartella del backup: scegli un altro posto."
        }
    }

    private func preparaAnteprima() {
        let istantanea = stato
        let opzioni = stato.opzioniPiano()
        // La lettura dei doppioni può durare: si vede a che punto è e si può fermare («Annulla»), senza scrivere nulla.
        let controllo = ControlloPiano(intervallo: 0.2) { [weak self] fatti, totali in
            DispatchQueue.main.async {
                // un avanzamento arrivato dopo la fine del calcolo non riaccende la barra
                guard let self = self, self.controlloAnteprima != nil else { return }
                self.lettura = LetturaDoppioni(fatti: fatti, totali: totali)
            }
        }
        controlloAnteprima = controllo
        lettura = LetturaDoppioni(fatti: 0, totali: 0)
        inFondo("Preparo l'anteprima…", { try Servizi.pianoFinale(stato: istantanea, opzioni: opzioni, controllo: controllo) }) { [weak self] esito in
            guard let self = self else { return }
            // Solo il calcolo più recente decide: la risposta di un calcolo vecchio non tocca quello in corso.
            guard self.controlloAnteprima === controllo else { return }
            self.controlloAnteprima = nil
            self.lettura = nil
            if case .failure(let e) = esito, e is PianoFermato {
                // Fermata con «Annulla»: si torna al passo prima (la cartella del risultato), senza messaggi di errore.
                // Solo se la finestra è ancora all'anteprima: altrimenti si tornerebbe indietro di un passo di troppo.
                guard self.stato.passo == .anteprima else { return }
                _ = self.stato.indietro()
                return
            }
            guard self.stato.destinazione == istantanea.destinazione else { return }
            switch esito {
            case .success(let p?): self.stato.registraPianoFinale(p)
            case .success(nil): self.stato.avviso = "Manca qualcosa: torna indietro e scegli di nuovo."
            case .failure(let e): self.stato.avviso = "Non riesco a preparare l'anteprima: \(e)"
            }
        }
    }

    /// «Annulla» mentre si preparano i conti del piano: si ferma al file che sta leggendo, senza scrivere nulla.
    func fermaAnteprima() {
        controlloAnteprima?.ferma()
    }

    /// Una domanda al motore su un filo di fondo; la risposta torna sul filo principale.
    private func inFondo<T>(_ messaggio: String, _ lavoro: @escaping () throws -> T,
                            fine: @escaping (Result<T, Error>) -> Void) {
        occupato = messaggio
        DispatchQueue.global(qos: .userInitiated).async {
            let r = Result { try lavoro() }
            DispatchQueue.main.async {
                self.occupato = nil
                fine(r)
            }
        }
    }

    // MARK: - passo 6: il lavoro

    func comincia() {
        guard occupato == nil, stato.comincia() else { return }
        avvia()
    }

    func riprendi() {
        guard stato.daRiprendere, !lavoroInCorso else { return }
        avvia()
    }

    /// «Riprova questi»: stesso lavoro, stessa cartella. La copia riparte subito; sul posto aspetta la parola.
    func riprova() {
        guard occupato == nil, !lavoroInCorso, stato.riprova() else { return }
        chiedeAccettazione = false
        annulla = .nessuno
        avanzamento = nil
        if stato.modo == .copiaNuova { avvia() }
    }

    func lasciaStareRiprova() {
        guard !lavoroInCorso else { return }
        stato.lasciaStareRiprova()
    }

    func pausa() {
        guard let l = lavoratore else { return }
        l.pausa()
        pausaChiesta = true
    }

    private func avvia() {
        guard let compito = stato.compito, lavoratore == nil else { return }
        if let r = stato.daRicordare, let dati = r.dati() { preferenze.set(dati, forKey: Self.chiaveRicordo) }
        ricordato = nil
        avanzamento = nil
        stato.avviso = nil
        lancia(Lavoratore(compito, opzioniPiano: stato.opzioniPiano())) { [weak self] esito in
            guard let self = self else { return }
            self.stato.registraEsito(esito)
            if self.stato.passo == .fine { self.preferenze.removeObject(forKey: Self.chiaveRicordo) }
        }
    }

    /// Fa partire il lavoratore; il Mac non va in stop finché lavora.
    private func lancia(_ l: Lavoratore, fine: @escaping (EsitoLavoro) -> Void) {
        lavoratore = l
        pausaChiesta = false
        attivita = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled],
                                                         reason: "Riordino del backup in corso")
        l.avvia(consegna: .main, avanzamento: { [weak self] a in
            self?.avanzamento = a
        }, fine: { [weak self] esito in
            guard let self = self else { return }
            if let a = self.attivita { ProcessInfo.processInfo.endActivity(a) }
            self.attivita = nil
            self.lavoratore = nil
            self.pausaChiesta = false
            fine(esito)
            let dopo = self.allaFine
            self.allaFine = []
            dopo.forEach { $0() }
        })
    }

    /// Si chiude il programma mentre lavora: il riordino va in pausa (al più 10 secondi di attesa: anche se si chiude
    /// a metà di un file, il registro permette di riprendere); «Annulla tutto» invece si lascia finire.
    func fermaPerChiudere(_ poi: @escaping () -> Void) {
        guard let l = lavoratore else { return poi() }
        var fatto = false
        let unaVolta = {
            guard !fatto else { return }
            fatto = true
            poi()
        }
        allaFine.append(unaVolta)
        if case .annulla = l.compito { return }
        pausa()
        DispatchQueue.main.asyncAfter(deadline: .now() + 10, execute: unaVolta)
    }

    // MARK: - ripresa di un lavoro lasciato a metà

    func riprendiRicordato() {
        guard let r = ricordato else { return }
        stato.riprendi(r)
        ricordato = nil
        if r.annullamento == true { chiediAnnullamento() }
    }

    /// «Non ora». Un riordino a metà si ritrova scegliendo la stessa cartella; un annullamento a metà no, quindi si
    /// ripropone alla prossima apertura.
    func dimenticaRicordato() {
        if ricordato?.annullamento != true { preferenze.removeObject(forKey: Self.chiaveRicordo) }
        ricordato = nil
    }

    // MARK: - passo 7

    func chiediAccettazione() {
        guard stato.puoAccettare, !lavoroInCorso else { return }
        stato.avviso = nil
        chiedeAccettazione = true
    }

    func lasciaStareAccettazione() { chiedeAccettazione = false }

    func confermaAccettazione() {
        guard chiedeAccettazione, occupato == nil, !lavoroInCorso, let d = stato.destinazione else { return }
        chiedeAccettazione = false
        inFondo("Registro che hai accettato il risultato…", { try Accettazione.registra(destinazione: d) }) { [weak self] esito in
            guard let self = self, self.stato.destinazione == d, self.stato.passo == .fine else { return }
            switch esito {
            case .success(let ora): self.stato.registraAccettazione(ora)
            case .failure(let e): self.stato.avviso = "Non ho potuto registrare l'accettazione. \(e)"
            }
        }
    }

    func chiediAnnullamento() {
        guard let d = stato.destinazione, occupato == nil, !lavoroInCorso else { return }
        chiedeAccettazione = false
        annulla = .preparo
        inFondo("Guardo cosa togliere…", { Lavoratore(.annulla(destinazione: d, esegui: false)).esegui() }) { [weak self] e in
            guard let self = self else { return }
            switch e {
            case .success(.annullamento(let r)): self.annulla = .anteprima(RiassuntoAnnullamento.anteprima(r))
            case .success(.errore(let m)): self.annulla = .anteprima(RiassuntoAnnullamento(titolo: "Non si può annullare",
                                                                                            righe: [m], va: false))
            default: self.annulla = .nessuno
            }
        }
    }

    /// Senza conti da mostrare (si riprendeva un annullamento a metà) si torna all'inizio.
    func lasciaStareAnnullamento() {
        annulla = .nessuno
        if stato.contiFinali == nil { ricomincia() }
    }

    func confermaAnnullamento() {
        guard case .anteprima(let a) = annulla, a.va, let d = stato.destinazione, !lavoroInCorso else { return }
        annulla = .inCorso
        avanzamento = nil
        if let dati = stato.daRicordareAnnullando?.dati() { preferenze.set(dati, forKey: Self.chiaveRicordo) }
        lancia(Lavoratore(.annulla(destinazione: d, esegui: true))) { [weak self] esito in
            guard let self = self else { return }
            switch esito {
            case .annullamento(let r):
                self.annulla = .fatto(RiassuntoAnnullamento.fine(r))
                self.stato.registraEsito(esito)
                if r.stato != .rifiutato { self.preferenze.removeObject(forKey: Self.chiaveRicordo) }
            case .errore(let m):
                self.annulla = .fatto(RiassuntoAnnullamento(titolo: "L'annullamento si è fermato", righe: [m,
                    "Premi «Continua ad annullare»: riprende da dove era rimasto."], va: false))
            default:
                self.annulla = .nessuno
            }
        }
    }

    @MainActor
    func apriCartella() {
        guard let d = stato.destinazione else { return }
        NSWorkspace.shared.open(d)
    }

    @MainActor
    func apriDaControllare() {
        guard let d = stato.destinazione else { return }
        let c = d.appendingPathComponent(NomiRisultato.daControllare)
        NSWorkspace.shared.open(FileManager.default.fileExists(atPath: c.path) ? c : d)
    }

    /// La pagina del rapporto se c'è, altrimenti il testo.
    @MainActor
    func apriRapporto(_ url: URL) {
        NSWorkspace.shared.open(url)
    }

    func ricomincia() {
        guard !lavoroInCorso else { return }
        stato.ricomincia()
        annulla = .nessuno
        chiedeAccettazione = false
        sceltaTipoAperta = false
        avanzamento = nil
    }

    /// Solo per le prove automatiche (istantanee): il motore ha finito tutto?
    var fermo: Bool { occupato == nil && lavoratore == nil }
}
