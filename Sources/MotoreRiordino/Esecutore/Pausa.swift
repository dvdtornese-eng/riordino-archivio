// Pausa.swift
// La PAUSA chiesta da chi lancia un lavoro lungo (il programma con le finestre, spec § 10: «Pausa», «Riprendi»,
// «La chiusura del programma equivale a Pausa»).
//
// Come funziona: l'interfaccia tiene una `RichiestaPausa` e la passa nelle opzioni della copia nuova, del riordino
// sul posto o dell'annullamento. Il motore la guarda SOLO fra un file e l'altro (mai a metà di un file, mai fra il
// «togli» e il «tolto» di uno zip): quando la trova accesa smette di lavorare e lancia `PausaRichiesta`. Non resta
// nessun file a metà e nessun temporaneo. Per riprendere si rilancia lo stesso lavoro sulla stessa destinazione: è
// la ripresa dal registro che c'è già (spec § 9.5), la stessa di un'interruzione vera, solo più pulita.
//
// La pausa non cambia nessuna guardia: il Recinto resta l'unico punto che scrive, la RimozioneControllata l'unico
// che toglie, e il consenso del riordino sul posto vale ancora per un giro solo.

import Foundation

/// La richiesta di pausa: un interruttore che l'interfaccia accende e il motore legge fra un file e l'altro.
/// Si può accendere da qualunque thread.
public final class RichiestaPausa: @unchecked Sendable {
    private let lucchetto = NSLock()
    private var accesa = false

    public init() {}

    /// Chiede al lavoro di fermarsi al prossimo file. Non aspetta: il lavoro si ferma da solo, poco dopo.
    public func chiedi() {
        lucchetto.lock()
        accesa = true
        lucchetto.unlock()
    }

    /// Vero se qualcuno ha chiesto la pausa.
    public var chiesta: Bool {
        lucchetto.lock()
        defer { lucchetto.unlock() }
        return accesa
    }
}

/// Il lavoro si è fermato perché è stata chiesta la pausa, fra un file e l'altro. Niente è a metà: per riprendere si
/// rilancia lo stesso lavoro sulla stessa destinazione.
public struct PausaRichiesta: Error, Sendable, CustomStringConvertible {
    public init() {}
    public var description: String {
        "Messo in pausa fra un file e l'altro: niente è rimasto a metà. Per riprendere rilancia lo stesso lavoro."
    }
}

extension RichiestaPausa? {
    /// Lancia `PausaRichiesta` se la pausa è stata chiesta. Da chiamare SOLO fra un file e l'altro.
    func controlla() throws {
        if let r = self, r.chiesta { throw PausaRichiesta() }
    }
}
