// Lavoratore.swift
// Fa lavorare il motore FUORI dal filo principale: la finestra resta libera mentre si copia, si sposta o si annulla.
// Manda l'avanzamento al massimo dieci volte al secondo (sempre il primo, l'ultimo e ogni cambio di fase) e alla fine
// l'esito. La pausa è quella del motore: si ferma fra un file e l'altro, mai a metà; per riprendere si rifà lo stesso
// compito con un lavoratore nuovo (il registro sa cosa è già fatto).

import Foundation
import Dispatch
import MotoreRiordino

/// Cosa chiedere al motore.
public enum CompitoLavoro: Sendable, Equatable {
    /// Copia nuova: il backup si legge soltanto.
    case copia(backup: URL, destinazione: URL)
    /// Sul posto: serve la parola di consenso, scritta dalla persona in questa sessione.
    case sulPosto(backup: URL, destinazione: URL, consenso: String)
    /// Annulla quello che il programma ha scritto in `destinazione`; con `esegui` falso è solo l'anteprima.
    case annulla(destinazione: URL, esegui: Bool)

    public var destinazione: URL {
        switch self {
        case .copia(_, let d), .sulPosto(_, let d, _), .annulla(let d, _): return d
        }
    }
}

/// Com'è finito un lavoro.
public enum EsitoLavoro: Sendable {
    case copia(RapportoCopia)
    case sulPosto(RapportoSulPosto)
    case annullamento(RapportoAnnullamento)
    /// Fermato fra un file e l'altro su richiesta: si riprende rifacendo lo stesso compito.
    case inPausa
    /// Un errore imprevisto (disco staccato…): il registro tiene il punto, si riprende rifacendo lo stesso compito.
    case errore(String)
}

public final class Lavoratore: @unchecked Sendable {
    public let compito: CompitoLavoro
    public let opzioniPiano: OpzioniPiano
    /// Ogni quanto, al più, si manda l'avanzamento (secondi).
    public let intervallo: TimeInterval

    private let richiesta = RichiestaPausa()
    private let lucchetto = NSLock()
    private var ultimoInvio = Date.distantPast
    private var ultimaFase: FaseAvanzamento?

    public init(_ compito: CompitoLavoro, opzioniPiano: OpzioniPiano = OpzioniPiano(), intervallo: TimeInterval = 0.1) {
        self.compito = compito
        self.opzioniPiano = opzioniPiano
        self.intervallo = intervallo
    }

    /// Chiede la pausa: il motore si ferma alla fine del file in corso.
    public func pausa() { richiesta.chiedi() }

    public var pausaChiesta: Bool { richiesta.chiesta }

    /// Un lavoratore nuovo per lo stesso compito (la pausa vale una volta sola).
    public func perRiprendere() -> Lavoratore {
        Lavoratore(compito, opzioniPiano: opzioniPiano, intervallo: intervallo)
    }

    /// Avvia il lavoro su un filo di fondo; avanzamento ed esito arrivano sulla coda `consegna` (la principale, nella finestra).
    public func avvia(consegna: DispatchQueue = .main,
                      avanzamento: @escaping @Sendable (Avanzamento) -> Void,
                      fine: @escaping @Sendable (EsitoLavoro) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let esito = self.esegui { a in consegna.async { avanzamento(a) } }
            consegna.async { fine(esito) }
        }
    }

    /// Fa il lavoro qui, sul filo che chiama (le prove e `avvia`). L'avanzamento è già diradato.
    public func esegui(avanzamento: ((Avanzamento) -> Void)? = nil) -> EsitoLavoro {
        let manda: (Avanzamento) -> Void = { [self] a in
            if self.daMandare(a) { avanzamento?(a) }
        }
        do {
            switch compito {
            case .copia(let backup, let destinazione):
                var piano = opzioniPiano.riprendendo(in: destinazione)
                piano.destinazione = destinazione
                var o = OpzioniEsecuzione(piano: piano)
                o.pausa = richiesta
                return .copia(try Esecutore.copia(cartella: backup, opzioni: o, avanzamento: manda))
            case .sulPosto(let backup, let destinazione, let consenso):
                var piano = opzioniPiano.riprendendo(in: destinazione)
                piano.destinazione = destinazione
                var o = OpzioniSulPosto(piano: piano)
                o.consenso = consenso
                o.pausa = richiesta
                return .sulPosto(try SulPosto.riordina(cartella: backup, opzioni: o, avanzamento: manda))
            case .annulla(let destinazione, let esegui):
                var o = OpzioniAnnullamento()
                o.esegui = esegui
                o.pausa = richiesta
                return .annullamento(try Annullatore.annulla(destinazione: destinazione, opzioni: o, avanzamento: manda))
            }
        } catch is PausaRichiesta {
            return .inPausa
        } catch {
            return .errore("\(error)")
        }
    }

    /// Diradamento: il primo, l'ultimo, ogni cambio di fase e poi al più uno ogni `intervallo`.
    private func daMandare(_ a: Avanzamento) -> Bool {
        lucchetto.lock()
        defer { lucchetto.unlock() }
        let ora = Date()
        let ultimo = a.fileTotali > 0 && a.fileFatti >= a.fileTotali
        if ultimaFase != a.fase || ultimo || ora.timeIntervalSince(ultimoInvio) >= intervallo {
            ultimaFase = a.fase
            ultimoInvio = ora
            return true
        }
        return false
    }
}

extension OpzioniPiano {
    /// Se in `destinazione` c'è un lavoro cominciato, valgono le sue opzioni: con altre il piano verrebbe diverso e il
    /// motore non lo riprenderebbe.
    public func riprendendo(in destinazione: URL) -> OpzioniPiano {
        guard let r = Ripresa.opzioniRegistrate(destinazione: destinazione) else { return self }
        var o = self
        o.usa(r)
        return o
    }
}

/// Le parole dell'avanzamento.
public enum TestiLavoro {
    /// Cosa sta facendo il motore, in poche parole.
    public static func fase(_ f: FaseAvanzamento, compito: CompitoLavoro) -> String {
        switch f {
        case .file:
            switch compito {
            case .copia: return "Copio i file"
            case .sulPosto: return "Sposto ed estraggo i file"
            case .annulla(_, let esegui): return esegui ? "Annullo il riordino" : "Guardo cosa togliere"
            }
        case .viste: return "Preparo album e viste"
        case .posta: return "Divido la posta in messaggi"
        case .verifica: return "Controllo che i conti tornino"
        }
    }

    /// «1.234 di 5.678 file · 1,2 GB di 4,5 GB».
    public static func conti(_ a: Avanzamento) -> String {
        var t = "\(Testo.numero(a.fileFatti)) di \(Testo.conta(a.fileTotali, "file", "file"))"
        if a.byteTotali > 0 { t += " · \(Testo.byte(a.byteFatti)) di \(Testo.byte(a.byteTotali))" }
        return t
    }

    /// Da 0 a 1: sui byte se ci sono, altrimenti sui file.
    public static func frazione(_ a: Avanzamento) -> Double {
        if a.byteTotali > 0 { return min(1, Double(a.byteFatti) / Double(a.byteTotali)) }
        if a.fileTotali > 0 { return min(1, Double(a.fileFatti) / Double(a.fileTotali)) }
        return 0
    }
}
