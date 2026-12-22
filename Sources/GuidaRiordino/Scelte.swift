// Scelte.swift
// Quello che la persona può decidere oltre al modo e alla cartella: come dividere le foto, le parole della vista
// «Per contesto» dei documenti e, quando il riconoscimento non è giusto, il tipo di backup. Più i nomi dei tipi
// detti in parole semplici. Solo logica: la finestra mostra, qui si decide.

import Foundation
import MotoreRiordino

// MARK: - le opzioni della finestra

/// Come si dividono le foto, detto a chi usa il programma.
public enum TestiSchema {
    public static func nome(_ s: SchemaFoto) -> String {
        switch s {
        case .anno: return "Per anno"
        case .annoMese: return "Per anno e mese (consigliato)"
        case .annoMeseGiorno: return "Per anno e giorno"
        }
    }

    /// Un esempio della cartella dove finisce una foto del 14 luglio 2019.
    public static func esempio(_ s: SchemaFoto) -> String {
        switch s {
        case .anno: return "\(NomiRisultato.foto)/2019"
        case .annoMese: return "\(NomiRisultato.foto)/2019/2019-07"
        case .annoMeseGiorno: return "\(NomiRisultato.foto)/2019/2019-07-14"
        }
    }
}

/// Una regola di «Per contesto» come la scrive la persona: il nome della cartella e le parole separate da virgola.
/// Si tiene il testo com'è (così si scrive senza che cambi sotto le dita); lo pulisce `PuliziaRegole`.
public struct RegolaScritta: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID
    public var cartella: String
    public var parole: String

    public init(id: UUID = UUID(), cartella: String = "", parole: String = "") {
        self.id = id
        self.cartella = cartella
        self.parole = parole
    }

    /// Le regole di partenza del motore.
    public static let predefinite: [RegolaScritta] = RegolaContesto.predefinite.map {
        RegolaScritta(cartella: $0.cartella, parole: $0.parole.joined(separator: ", "))
    }
}

/// Le regole pronte per il motore e, in parole semplici, quello che non si è potuto usare.
public struct RegolePulite: Equatable, Sendable {
    public let regole: [RegolaContesto]
    public let avvisi: [String]
}

public enum PuliziaRegole {
    /// Toglie spazi, vuoti e doppioni; unisce le regole con la stessa cartella; lascia fuori, dicendolo, i nomi che non
    /// vanno bene per una cartella e le «parole» che il motore non può trovare (lui confronta parole intere, fatte di
    /// sole lettere e cifre).
    public static func pulisci(_ scritte: [RegolaScritta]) -> RegolePulite {
        var ordine: [String] = []
        var nomi: [String: String] = [:]
        var parole: [String: [String]] = [:]
        var avvisi: [String] = []
        for r in scritte {
            let cartella = r.cartella.trimmingCharacters(in: .whitespacesAndNewlines)
            let pezzi = r.parole.split(whereSeparator: { $0 == "," || $0 == ";" || $0.isNewline })
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            if cartella.isEmpty {
                if !pezzi.isEmpty {
                    avvisi.append("Alle parole «\(pezzi.joined(separator: ", "))» manca il nome della cartella: non le uso.")
                }
                continue
            }
            guard nomeValido(cartella) else {
                avvisi.append("«\(cartella)» non va bene come nome di una cartella (niente / \\ : * ? \" < > | e niente "
                              + "punto all'inizio o alla fine): la regola non si usa.")
                continue
            }
            var buone: [String] = []
            for p in pezzi {
                if p.allSatisfy({ $0.isLetter || $0.isNumber }) {
                    buone.append(p)
                } else {
                    avvisi.append("«\(p)» non è una parola sola (niente spazi né segni): separa le parole con la virgola.")
                }
            }
            if buone.isEmpty {
                avvisi.append("Alla cartella «\(cartella)» mancano le parole: non la uso.")
                continue
            }
            let chiave = cartella.precomposedStringWithCanonicalMapping.lowercased()
            if nomi[chiave] == nil {
                nomi[chiave] = cartella
                ordine.append(chiave)
            }
            var lista = parole[chiave] ?? []
            var viste = Set(lista.map { $0.precomposedStringWithCanonicalMapping.lowercased() })
            for p in buone where viste.insert(p.precomposedStringWithCanonicalMapping.lowercased()).inserted {
                lista.append(p)
            }
            parole[chiave] = lista
        }
        let regole = ordine.map { RegolaContesto(cartella: nomi[$0] ?? $0, parole: parole[$0] ?? []) }
        return RegolePulite(regole: regole, avvisi: avvisi)
    }

    /// Un nome che va bene su qualunque disco (anche exFAT e NTFS) e che non diventa nascosto.
    static func nomeValido(_ nome: String) -> Bool {
        !nome.hasPrefix(".") && !nome.hasSuffix(".") && NomiSicuri.nome(nome, compatibili: true).motivo == nil
    }
}

/// Le opzioni scelte nella finestra, che il programma tiene fra un avvio e l'altro.
public struct Scelte: Codable, Equatable, Sendable {
    public var schemaFoto: SchemaFoto
    public var regole: [RegolaScritta]

    public init(schemaFoto: SchemaFoto = .annoMese, regole: [RegolaScritta] = RegolaScritta.predefinite) {
        self.schemaFoto = schemaFoto
        self.regole = regole
    }

    public var pulite: RegolePulite { PuliziaRegole.pulisci(regole) }

    /// Le cartelle e le parole sono quelle di partenza (le righe salvate hanno altri identificativi: non contano).
    public var regoleDiPartenza: Bool {
        regole.map { [$0.cartella, $0.parole] } == RegolaScritta.predefinite.map { [$0.cartella, $0.parole] }
    }

    /// Le opzioni del piano con queste scelte dentro.
    public func applicate(a base: OpzioniPiano) -> OpzioniPiano {
        var o = base
        o.schemaFoto = schemaFoto
        o.regoleContesto = pulite.regole
        return o
    }

    public func dati() -> Data? { try? JSONEncoder().encode(self) }

    /// Quelle salvate; se non ci sono o non si leggono, quelle di partenza.
    public static func da(_ dati: Data?) -> Scelte {
        guard let d = dati, let s = try? JSONDecoder().decode(Scelte.self, from: d) else { return Scelte() }
        return s
    }

    /// Le opzioni con cui è cominciato un lavoro, in righe da leggere (quando si riprende non si cambiano).
    public static func descrizione(_ r: OpzioniRegistrate, conDocumenti: Bool) -> [String] {
        var righe = ["Foto: \(TestiSchema.nome(r.schemaFoto)), per esempio «\(TestiSchema.esempio(r.schemaFoto))»."]
        if conDocumenti {
            if r.regoleContesto.isEmpty {
                righe.append("Nessuna cartella «\(NomiRisultato.perContesto)».")
            }
            for regola in r.regoleContesto {
                righe.append("\(NomiRisultato.perContesto): «\(regola.cartella)» con \(regola.parole.joined(separator: ", ")).")
            }
        }
        return righe
    }
}

// MARK: - il tipo scelto a mano

/// «Non è giusto? Scegli tu il tipo».
public enum SceltaTipo: String, CaseIterable, Identifiable, Sendable {
    case automatico
    case googleTakeout
    case iCloudFoto

    public var id: String { rawValue }

    public var nome: String {
        switch self {
        case .automatico: return "Lascia decidere al programma"
        case .googleTakeout: return Procedura.googleTakeout.nomeScelta
        case .iCloudFoto: return Procedura.iCloudFoto.nomeScelta
        }
    }

    /// Il tipo da imporre al motore; nil se decide il programma.
    public var tipo: TipoBackup? {
        switch self {
        case .automatico: return nil
        case .googleTakeout: return .googleTakeout
        case .iCloudFoto: return .iCloudFoto
        }
    }

    public static func di(_ tipo: TipoBackup?) -> SceltaTipo {
        SceltaTipo.allCases.first { $0.tipo == tipo } ?? .automatico
    }
}

// MARK: - il nome del tipo di backup

/// Che cos'è la cartella scelta, in parole semplici: «iCloud» si dice solo dove c'entra.
public enum NomeTipo {
    public static func di(_ r: Riconoscimento) -> String {
        switch r.tipo {
        case .googleTakeout: return "Google Takeout"
        case .iCloudFoto:
            switch r.formaICloud {
            case .cartellaFoto?: return "cartella di foto e video"
            case .iCloudWeb?: return "foto scaricate da iCloud.com"
            case .libreriaFoto?: return "libreria di Foto del Mac"
            case .privacyApple?, .icloudpd?, .esportazioneFoto?, nil: return "iCloud Foto"
            }
        case .misto: return "Google e Apple insieme"
        case .sconosciuto: return "non riconosciuto"
        case .vuoto: return "cartella vuota"
        }
    }

    /// La frase della scheda «Cosa c'è nel tuo backup».
    public static func frase(_ r: Riconoscimento) -> String {
        switch r.tipo {
        case .googleTakeout, .iCloudFoto: return "Lo tratto come: \(di(r))."
        case .misto: return "Dentro ci sono insieme file di Google e file di Apple."
        case .sconosciuto: return "Non lo riconosco."
        case .vuoto: return "La cartella è vuota."
        }
    }

    /// La cartella è dell'altro tipo, ma i nomi delle procedure non bastano: per una cartella di foto qualsiasi e per le
    /// foto di iCloud.com si dice che cosa sono. nil per gli altri casi (vale il messaggio di sempre).
    static func altraProcedura(_ p: Procedura, _ r: Riconoscimento) -> String? {
        guard p == .iCloudFoto else { return nil }
        switch r.formaICloud {
        case .cartellaFoto?:
            return "Questa sembra una cartella di foto e video, senza i dati di Google: non è quello che hai scelto "
                + "all'inizio. Puoi riordinarla come cartella di foto oppure scegliere un'altra cartella."
        case .iCloudWeb?:
            return "Queste sembrano foto scaricate da iCloud.com, non quello che hai scelto all'inizio. Puoi passare a "
                + "\(p.nome) oppure scegliere un'altra cartella."
        case .libreriaFoto?, .privacyApple?, .icloudpd?, .esportazioneFoto?, nil:
            return nil
        }
    }

    /// Il bottone che cambia procedura al passo 2.
    public static func testoPassa(_ p: Procedura, _ r: Riconoscimento?) -> String {
        if p == .iCloudFoto && r?.formaICloud == .cartellaFoto { return "Riordina come cartella di foto" }
        return "Passa a \(p.nome)"
    }
}

// MARK: - quando è stato accettato

public enum TestiAccettazione {
    /// «Accettato il 14 luglio 2019 alle 12:30.», dall'ora UTC in ISO 8601 scritta dal motore.
    public static func accettato(_ ora: String, fuso: TimeZone = .current) -> String {
        let lettore = ISO8601DateFormatter()
        lettore.formatOptions = [.withInternetDateTime]
        guard let data = lettore.date(from: ora),
              let giorno = Giorno.di(istante: Int64(data.timeIntervalSince1970.rounded(.down)), fuso: fuso) else {
            return "Accettato il \(ora)."
        }
        var calendario = Calendar(identifier: .gregorian)
        calendario.timeZone = fuso
        let c = calendario.dateComponents([.hour, .minute], from: data)
        let ore = String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0)
        return "Accettato il \(giorno.esteso) alle \(ore)."
    }

    /// Che cosa vuol dire accettare, prima di confermare.
    public static let spiegazione = "Accettando dici che hai controllato il risultato. Il programma non cancella il backup, "
        + "né ora né dopo, e puoi ancora annullare tutto."
}
