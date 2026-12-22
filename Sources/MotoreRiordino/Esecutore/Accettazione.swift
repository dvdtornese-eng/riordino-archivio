// Accettazione.swift
// «Accetto il risultato» (spec § 12): la persona dice di aver controllato. Si scrive una riga «accettato» nel
// registro, con l'ora, e si rifà «RAPPORTO.html». Accettare non toglie nulla, non blocca l'annullamento e non
// cancella il backup. Un altro giro o un annullamento fanno decadere l'accettazione: il risultato non è più quello
// che la persona ha guardato.

import Foundation

/// Perché il risultato non si può accettare: il testo è per l'utente.
struct NonAccettabile: LocalizedError, CustomStringConvertible {
    let description: String
    var errorDescription: String? { description }
    init(_ testo: String) { description = testo }
}

public enum Accettazione {
    /// L'ora (ISO 8601, UTC) in cui il risultato è stato accettato; nil se non lo è, o se dopo c'è stato un altro giro
    /// o un annullamento.
    public static func stato(destinazione: URL) -> String? {
        let dest = EsameDestinazione.risolvi(destinazione)
        guard let lettura = LetturaRegistro.leggi(destinazione: dest) else { return nil }
        return ora(lettura)
    }

    private static func ora(_ lettura: LetturaRegistro) -> String? {
        var quando: String?
        for r in lettura.righe {
            switch r.fase {
            case .accettato: quando = r.t
            case .avvio, .ripresa, .annulla: quando = nil
            default: break
            }
        }
        return quando
    }

    /// Scrive l'accettazione nel registro e nel rapporto. Lancia un errore con un testo per l'utente se non si può
    /// (nessun risultato, lavoro in corso o interrotto, annullato). Se è già accettato restituisce l'ora di prima.
    /// Si può accettare anche un risultato con file da controllare: la pagina del rapporto li elenca.
    public static func registra(destinazione: URL) throws -> String {
        let dest = EsameDestinazione.risolvi(destinazione)
        var cartella: ObjCBool = false
        guard FileManager.default.fileExists(atPath: dest.path, isDirectory: &cartella), cartella.boolValue else {
            throw NonAccettabile("La cartella «\(dest.path)» non esiste.")
        }
        guard let info = Esecutore.esecuzioneIniziata(destinazione: dest) else {
            throw NonAccettabile("In «\(dest.path)» non c'è un risultato del programma: non c'è niente da accettare.")
        }
        let sulPosto = info.modalita == SulPosto.modalita
        guard sulPosto || info.modalita == Esecutore.modalita else {
            throw NonAccettabile("Il risultato in «\(dest.path)» è stato fatto in un modo che questo programma non conosce "
                + "(«\(info.modalita)»).")
        }
        let recinto: Recinto
        do {
            recinto = sulPosto
                ? try Recinto(sulPosto: dest.deletingLastPathComponent(), destinazione: dest, crea: false)
                : try Recinto(destinazione: dest, sorgente: URL(fileURLWithPath: info.sorgente), crea: false)
        } catch {
            throw NonAccettabile("Non posso lavorare su «\(dest.path)»: \(error).")
        }
        let blocco: BloccoDestinazione
        do {
            blocco = try recinto.blocca()
        } catch ErroreRecinto.occupato {
            throw NonAccettabile("Il programma sta lavorando su «\(dest.path)» adesso: aspetta che finisca, poi accetta.")
        } catch {
            throw NonAccettabile("Non riesco a bloccare «\(dest.path)» per lavorarci da solo: \(error).")
        }
        return try withExtendedLifetime(blocco) {
            try scrivi(recinto, sulPosto: sulPosto, esecuzione: info.esecuzione)
        }
    }

    /// Il lavoro con la cartella bloccata: si rilegge tutto attraverso il recinto (senza seguire collegamenti).
    private static func scrivi(_ recinto: Recinto, sulPosto: Bool, esecuzione: String) throws -> String {
        let lettura: LetturaRegistro
        do {
            lettura = LetturaRegistro(dati: Data(try Annullatore.leggiTutto(recinto, [Recinto.cartellaLavoro, Registro.nomeFile])))
        } catch {
            throw NonAccettabile("Non riesco a leggere il registro (\(error)): senza registro non posso segnare nulla.")
        }
        if lettura.annullamenti > 0 {
            throw NonAccettabile("Questo risultato è stato annullato (o l'annullamento è cominciato): non c'è niente da "
                + "accettare.")
        }
        // l'ultimo giro deve essere arrivato in fondo
        guard let inizio = lettura.righe.lastIndex(where: { $0.fase == .avvio || $0.fase == .ripresa }),
              let chiusura = lettura.righe[inizio...].last(where: { $0.fase == .fine }),
              chiusura.motivo != StatoCopia.fermata.rawValue, chiusura.motivo != StatoSulPosto.fermato.rawValue else {
            throw NonAccettabile("Il lavoro non è arrivato in fondo (interrotto o fermato): rilancialo, poi accetta il "
                + "risultato.")
        }

        let pagina: (String) -> [UInt8]
        let tornano: Bool
        do {
            let dati = Data(try Annullatore.leggiTutto(recinto, [Recinto.cartellaLavoro, "rapporto.json"]))
            if sulPosto {
                let r = try JSONDecoder().decode(RapportoSulPosto.self, from: dati)
                tornano = r.conti?.tornano == true
                pagina = { RapportoHTML.html(r, accettato: $0) }
            } else {
                let r = try JSONDecoder().decode(RapportoCopia.self, from: dati)
                tornano = r.conti?.tornano == true
                pagina = { RapportoHTML.html(r, accettato: $0) }
            }
        } catch {
            throw NonAccettabile("Non riesco a leggere il rapporto dell'ultimo giro (\(error)): rilancia il riordino, poi "
                + "accetta il risultato.")
        }
        guard tornano else {
            throw NonAccettabile("I conti di questo risultato non tornano: non si può accettare.")
        }

        let quando: String
        if let prima = ora(lettura) {
            quando = prima
        } else {
            do {
                let registro = try Registro(recinto: recinto, letto: lettura)
                quando = registro.adesso()
                try registro.scrivi(RigaRegistro(t: quando, fase: .accettato, esecuzione: esecuzione), scarica: true)
            } catch {
                throw NonAccettabile("Non riesco a scrivere nel registro: \(error).")
            }
        }
        // la pagina è un di più: l'accettazione vale per il registro anche se non si riesce a rifarla (o se l'utente
        // l'ha cambiata, e allora resta com'è)
        _ = RapportoHTML.salvaPagina(pagina(quando), recinto)
        return quando
    }
}
