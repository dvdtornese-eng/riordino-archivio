// Servizi.swift
// Le domande al motore che si fanno prima di cominciare: tutte in SOLA LETTURA (analisi, piano, anteprima sul posto).
// Possono durare (si leggono gli zip e le impronte dei possibili doppioni): la finestra le chiama su un filo di fondo.

import Foundation
import MotoreRiordino

public enum Servizi {
    /// Passo 2: cosa c'è nel backup.
    public static func analizza(_ backup: URL, tipoForzato: TipoBackup? = nil) throws -> Analisi {
        var o = OpzioniAnalisi()
        o.tipoForzato = tipoForzato
        return try Analizzatore.analizza(cartella: backup, opzioni: o)
    }

    /// Passo 3: i conti dei due modi. Copia nuova con la cartella proposta accanto al backup (se c'è), sul posto con
    /// la cartella «Riordinato» dentro il backup, SENZA consenso (anteprima: non si tocca nulla).
    public static func conti(backup: URL, opzioni: OpzioniPiano = OpzioniPiano()) throws -> ContiModi {
        // Solo stima: niente lettura dei contenuti per i doppioni, altrimenti il Mac resta fermo per ore con 80 GB.
        var copia = opzioni
        if let d = Proposte.copiaNuova(backup: backup) {
            copia = opzioni.riprendendo(in: d)
            copia.destinazione = d
        }
        copia.soloStima = true
        let piano = try Pianificatore.pianifica(cartella: backup, opzioni: copia)
        let dentro = Proposte.sulPosto(backup: backup)
        var sulPosto = OpzioniSulPosto(piano: opzioni.riprendendo(in: dentro))
        sulPosto.piano.destinazione = dentro
        sulPosto.piano.soloStima = true
        sulPosto.consenso = nil
        let anteprima = try SulPosto.riordina(cartella: backup, opzioni: sulPosto)
        return ContiModi(pianoCopia: piano, sulPosto: anteprima)
    }

    /// Passo 5: il piano dell'anteprima. Si rifà sempre, anche sul posto: il piano dei conti (passo 3) è «solo stima»
    /// (senza la lettura dei doppioni) e non si riusa.
    /// Copia nuova: il piano con la destinazione scelta (così l'anteprima dice se la cartella va bene e se lo spazio basta).
    /// Sul posto: il piano come lo fa il riordino sul posto, senza destinazione e con i nomi compatibili del disco del
    /// backup; la cartella «Riordinato» sta dentro il backup apposta e lo spazio lo dicono i conti del passo 3.
    /// Con `controllo` la finestra vede l'avanzamento della lettura e può fermare il calcolo («Annulla»): in quel caso
    /// il calcolo lancia `PianoFermato` e non resta niente di scritto.
    public static func pianoFinale(stato: StatoGuida, opzioni: OpzioniPiano = OpzioniPiano(),
                                   controllo: ControlloPiano? = nil) throws -> Piano? {
        guard let backup = stato.backup, let destinazione = stato.destinazione else { return nil }
        var o = opzioni.riprendendo(in: destinazione)
        o.controllo = controllo
        switch stato.modo {
        case .copiaNuova:
            o.destinazione = destinazione
            return try Pianificatore.pianifica(cartella: backup, opzioni: o)
        case .sulPosto:
            return try SulPosto.pianoAnteprima(backup: backup, opzioni: o)
        }
    }
}

extension Piano {
    /// La destinazione con cui è stato fatto il piano (percorso), se c'era.
    var opzioniDestinazione: String? { destinazione.map { URL(fileURLWithPath: $0.percorso).standardizedFileURL.path } }
}
