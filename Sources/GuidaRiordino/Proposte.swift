// Proposte.swift
// Dove proporre il risultato (passo 4) e come ricordare un lavoro lasciato a metà (anche a programma chiuso).
// Si legge soltanto: qui non si crea nessuna cartella (la crea il motore, quando comincia).

import Foundation
import MotoreRiordino

public enum Proposte {
    /// Il nome della cartella del risultato dentro il backup, per il riordino sul posto.
    public static let nomeSulPosto = "Riordinato"

    /// Copia nuova: una cartella accanto al backup, «<nome del backup> riordinato». Se c'è già una copia cominciata
    /// da questo backup si propone quella (si riprende); se il nome è preso da altro si aggiunge « 2», « 3»…
    /// nil se accanto al backup non si può scrivere (per esempio il backup è un disco intero): la persona sceglie.
    public static func copiaNuova(backup: URL) -> URL? {
        let fm = FileManager.default
        let padre = backup.deletingLastPathComponent()
        guard fm.isWritableFile(atPath: padre.path) else { return nil }
        let base = backup.lastPathComponent + " riordinato"
        return libera(in: padre, base: base, modalita: Esecutore.modalita, backup: backup)
    }

    /// Copia nuova in un posto scelto dalla persona (un disco, una cartella): se la cartella scelta è vuota si usa lei,
    /// altrimenti dentro si propone «<nome del backup> riordinato» (o il nome libero dopo). nil se non va: la cartella
    /// scelta è il backup stesso o ci sta dentro (la copia nuova va fuori dal backup).
    public static func copiaNuova(in luogo: URL, backup: URL) -> URL? {
        let l = luogo.resolvingSymlinksInPath().standardizedFileURL.path
        let b = backup.resolvingSymlinksInPath().standardizedFileURL.path
        if l == b || l.hasPrefix(b + "/") { return nil }
        if vuotaOAssente(luogo) && Ripresa.stato(destinazione: luogo) == .assente { return luogo }
        return libera(in: luogo, base: backup.lastPathComponent + " riordinato", modalita: Esecutore.modalita, backup: backup)
    }

    /// Sul posto: la cartella «Riordinato» dentro il backup (o quella già cominciata; se il nome è preso, « 2»…).
    public static func sulPosto(backup: URL) -> URL {
        libera(in: backup, base: nomeSulPosto, modalita: SulPosto.modalita, backup: backup)
            ?? backup.appendingPathComponent(nomeSulPosto)
    }

    /// Il primo nome che non c'è, che è una cartella vuota o che contiene un lavoro da riprendere dello stesso backup
    /// (stesso modo). Un lavoro finito o annullato resta com'è: si passa al nome dopo.
    static func libera(in padre: URL, base: String, modalita: String, backup: URL) -> URL? {
        for i in 1...99 {
            let u = padre.appendingPathComponent(i == 1 ? base : "\(base) \(i)")
            switch Ripresa.stato(destinazione: u) {
            case .assente:
                if vuotaOAssente(u) { return u }
            case .daRiprendere:
                if let ie = Esecutore.esecuzioneIniziata(destinazione: u), ie.modalita == modalita,
                   stessoPercorso(ie.sorgente, backup) {
                    return u
                }
            case .finito, .annullato:
                break   // un lavoro finito o annullato non si tocca: si prende il nome dopo
            }
        }
        return nil
    }

    static func vuotaOAssente(_ u: URL) -> Bool {
        let fm = FileManager.default
        var cartella: ObjCBool = false
        guard fm.fileExists(atPath: u.path, isDirectory: &cartella) else { return true }
        guard cartella.boolValue, let dentro = try? fm.contentsOfDirectory(atPath: u.path) else { return false }
        return dentro.allSatisfy { $0 == ".DS_Store" }
    }

    static func stessoPercorso(_ a: String, _ b: URL) -> Bool {
        URL(fileURLWithPath: a).resolvingSymlinksInPath().standardizedFileURL.path
            == b.resolvingSymlinksInPath().standardizedFileURL.path
    }
}

/// Un lavoro da ricordare quando il programma si chiude a metà (si salva nelle preferenze del programma).
public struct LavoroRicordato: Codable, Equatable, Sendable {
    public var procedura: Procedura
    public var modo: Modo
    public var backup: String
    public var destinazione: String
    /// Vero se il lavoro interrotto stava riprovando i file da controllare di un riordino già finito.
    public var riprova: Bool?
    /// Vero se si è interrotto un «Annulla tutto» già confermato, e non un riordino.
    public var annullamento: Bool?

    public init(procedura: Procedura, modo: Modo, backup: String, destinazione: String, riprova: Bool? = nil,
                annullamento: Bool? = nil) {
        self.procedura = procedura
        self.modo = modo
        self.backup = backup
        self.destinazione = destinazione
        self.riprova = riprova
        self.annullamento = annullamento
    }

    public func dati() -> Data? { try? JSONEncoder().encode(self) }

    public static func da(_ dati: Data?) -> LavoroRicordato? {
        guard let d = dati else { return nil }
        return try? JSONDecoder().decode(LavoroRicordato.self, from: d)
    }

    /// Che ne è adesso di quel lavoro, letto dal registro della destinazione.
    public var stato: StatoRipresa {
        let d = URL(fileURLWithPath: destinazione)
        if annullamento == true { return Ripresa.statoAnnullamento(destinazione: d) }
        let s = Ripresa.stato(destinazione: d)
        // riprovando, il rapporto del giro di prima dice «finito» anche se il nuovo giro non è arrivato in fondo
        return s == .finito && riprova == true ? .daRiprendere : s
    }
}

public enum StatoRipresa: Equatable, Sendable {
    /// Cominciato e non finito (pausa, programma chiuso, corrente mancata): si riprende.
    case daRiprendere
    /// Finito (completo o con file da controllare).
    case finito
    /// Annullato con «Annulla tutto».
    case annullato
    /// Lì non c'è nessun lavoro del programma.
    case assente
}

public enum Ripresa {
    /// Le opzioni con cui è cominciato il lavoro in `destinazione` (nil se non ce n'è uno o è stato annullato).
    public static func opzioniRegistrate(destinazione: URL) -> OpzioniRegistrate? {
        guard stato(destinazione: destinazione) != .annullato else { return nil }
        return Esecutore.esecuzioneIniziata(destinazione: destinazione)?.opzioni
    }

    /// Che ne è di un «Annulla tutto» confermato: annullato se è arrivato in fondo, da riprendere se si è interrotto
    /// (anche prima di togliere qualcosa). Legge soltanto `.riordino/` della destinazione.
    public static func statoAnnullamento(destinazione: URL) -> StatoRipresa {
        guard Esecutore.esecuzioneIniziata(destinazione: destinazione) != nil,
              let lettura = LetturaRegistro.leggi(destinazione: destinazione) else { return .assente }
        let ultima = lettura.righe.last(where: { $0.fase == .annulla || $0.fase == .fineAnnullamento })
        return ultima?.fase == .fineAnnullamento ? .annullato : .daRiprendere
    }

    /// Legge soltanto `.riordino/` della destinazione.
    public static func stato(destinazione: URL) -> StatoRipresa {
        guard Esecutore.esecuzioneIniziata(destinazione: destinazione) != nil else { return .assente }
        if (LetturaRegistro.leggi(destinazione: destinazione)?.annullamenti ?? 0) > 0 { return .annullato }
        let rapporto = destinazione.appendingPathComponent(Recinto.cartellaLavoro).appendingPathComponent("rapporto.json")
        guard let dati = try? Data(contentsOf: rapporto),
              let campi = try? JSONSerialization.jsonObject(with: dati) as? [String: Any],
              let stato = campi["stato"] as? String else { return .daRiprendere }
        let finiti: Set<String> = [StatoCopia.completa.rawValue, StatoCopia.daControllare.rawValue,
                                   StatoSulPosto.completo.rawValue, StatoSulPosto.daControllare.rawValue]
        return finiti.contains(stato) ? .finito : .daRiprendere
    }
}
