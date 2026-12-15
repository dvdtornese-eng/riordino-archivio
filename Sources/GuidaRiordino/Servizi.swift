// Servizi.swift
// Le domande al motore che si fanno prima di cominciare: tutte in SOLA LETTURA (analisi, piano, anteprima sul posto).
// Possono durare (si leggono gli zip e le impronte dei possibili doppioni): la finestra le chiama su un filo di fondo.

import Foundation
import MotoreRiordino

public enum Servizi {
    /// Passo 2: cosa c'è nel backup.
    public static func analizza(_ backup: URL) throws -> Analisi {
        try Analizzatore.analizza(cartella: backup)
    }

    /// Passo 3: i conti dei due modi. Copia nuova con la cartella proposta accanto al backup (se c'è), sul posto con
    /// la cartella «Riordinato» dentro il backup, SENZA consenso (anteprima: non si tocca nulla).
    public static func conti(backup: URL, opzioni: OpzioniPiano = OpzioniPiano()) throws -> ContiModi {
        // Solo stima: niente lettura dei contenuti per i doppioni, altrimenti il Mac resta fermo per ore con 80 GB.
        var copia = opzioni
        copia.destinazione = Proposte.copiaNuova(backup: backup)
        copia.soloStima = true
        let piano = try Pianificatore.pianifica(cartella: backup, opzioni: copia)
        var sulPosto = OpzioniSulPosto(piano: opzioni)
        sulPosto.piano.destinazione = Proposte.sulPosto(backup: backup)
        sulPosto.piano.soloStima = true
        sulPosto.consenso = nil
        let anteprima = try SulPosto.riordina(cartella: backup, opzioni: sulPosto)
        return ContiModi(pianoCopia: piano, sulPosto: anteprima)
    }

    /// Passo 5: il piano con la destinazione scelta. Si rifà solo se la cartella non è quella dei conti del passo 3
    /// (sul posto la cartella è sempre quella: l'albero è lo stesso).
    /// Con `controllo` la finestra vede l'avanzamento della lettura e può fermare il calcolo («Annulla»): in quel caso
    /// il calcolo lancia `PianoFermato` e non resta niente di scritto.
    public static func pianoFinale(stato: StatoGuida, opzioni: OpzioniPiano = OpzioniPiano(),
                                   controllo: ControlloPiano? = nil) throws -> Piano? {
        guard let backup = stato.backup, let destinazione = stato.destinazione else { return nil }
        // Il piano dei conti (passo 3) è «solo stima» e non si riusa: qui si rifà il piano vero, con i doppioni.
        var o = opzioni
        o.destinazione = destinazione
        o.controllo = controllo
        return try Pianificatore.pianifica(cartella: backup, opzioni: o)
    }
}

extension Piano {
    /// La destinazione con cui è stato fatto il piano (percorso), se c'era.
    var opzioniDestinazione: String? { destinazione.map { URL(fileURLWithPath: $0.percorso).standardizedFileURL.path } }
}
