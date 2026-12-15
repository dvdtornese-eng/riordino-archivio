// ControlloPiano.swift
// Il controllo del piano mentre cerca i doppioni leggendo i contenuti (passo 5 della finestra): quanti byte sono
// stati letti, su quanti in tutto (una stima alta), e se la persona ha chiesto di fermarsi. Il piano si ferma fra
// un file e l'altro, mai a metà: il piano non scrive nulla, quindi fermarsi non lascia niente a metà.

import Foundation
import Dispatch

/// Il piano è stato fermato su richiesta: non c'è né piano né conto.
public struct PianoFermato: Error, Sendable, CustomStringConvertible {
    public init() {}
    public var description: String { "Preparazione fermata su richiesta: non è stato scritto niente." }
}

public final class ControlloPiano: @unchecked Sendable {
    /// Chiamato sul filo di lavoro, al più ogni `intervallo` secondi: byte letti e byte da leggere (stima alta).
    public typealias Avanzamento = (_ letti: UInt64, _ daLeggere: UInt64) -> Void

    private let lucchetto = NSLock()
    private var chiesto = false
    private var ultimoInvio = Date.distantPast
    private let intervallo: TimeInterval
    private let avanzamento: Avanzamento?

    public init(intervallo: TimeInterval = 0.2, avanzamento: Avanzamento? = nil) {
        self.intervallo = intervallo
        self.avanzamento = avanzamento
    }

    /// Chiede di fermarsi: il piano si ferma al file che sta leggendo (o al prossimo).
    public func ferma() {
        lucchetto.lock()
        defer { lucchetto.unlock() }
        chiesto = true
    }

    /// È stato chiesto di fermarsi?
    public var fermatoChiesto: Bool {
        lucchetto.lock()
        defer { lucchetto.unlock() }
        return chiesto
    }

    /// Manda l'avanzamento, diradato: al più uno ogni `intervallo` secondi.
    func progresso(letti: UInt64, daLeggere: UInt64) {
        guard let avanzamento = avanzamento else { return }
        lucchetto.lock()
        let ora = Date()
        let manda = ora.timeIntervalSince(ultimoInvio) >= intervallo
        if manda { ultimoInvio = ora }
        lucchetto.unlock()
        if manda { avanzamento(letti, daLeggere) }
    }
}
