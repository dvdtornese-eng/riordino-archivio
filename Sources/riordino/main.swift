// main.swift — comando di riga «riordino».
//
//   riordino analizza <cartella> [--json]
//
// Stampa la scheda «Cosa c'è nel tuo backup», oppure la stessa in JSON.
// Non scrive mai nella cartella analizzata.
//
// Codici di uscita: 0 backup riconosciuto (Google o iCloud), 1 errore (cartella che non esiste,
// comando sbagliato), 2 cartella mista Google + Apple (rifiutata), 3 cartella vuota o backup non riconosciuto.

import Foundation
import MotoreRiordino

let aiuto = """
Riordino Backup — passo 1: analisi in sola lettura.

Uso:
  riordino analizza <cartella> [--json]

  <cartella>  la cartella con il backup (zip di Google Takeout o copia di iCloud Foto)
  --json      scrive il risultato in JSON invece che in parole

Nella cartella non viene scritto, spostato o cancellato nulla.
"""

func esci(_ messaggio: String, codice: Int32) -> Never {
    FileHandle.standardError.write(Data((messaggio + "\n").utf8))
    exit(codice)
}

var argomenti = Array(CommandLine.arguments.dropFirst())
if argomenti.isEmpty || argomenti.contains("-h") || argomenti.contains("--help") || argomenti.first == "aiuto" {
    print(aiuto)
    exit(argomenti.isEmpty ? 1 : 0)
}
guard argomenti.removeFirst() == "analizza" else {
    esci("Comando sconosciuto. Scrivi «riordino --help» per l'aiuto.", codice: 1)
}
let inJSON = argomenti.contains("--json")
argomenti.removeAll { $0 == "--json" }
guard argomenti.count == 1 else {
    esci("Indica una sola cartella. Esempio: riordino analizza ~/Downloads/Takeout", codice: 1)
}
let cartella = URL(fileURLWithPath: (argomenti[0] as NSString).expandingTildeInPath).standardizedFileURL

let analisi: Analisi
do {
    analisi = try Analizzatore.analizza(cartella: cartella)
} catch {
    esci("\(error)", codice: 1)
}

if inJSON {
    let codificatore = JSONEncoder()
    codificatore.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    do {
        let dati = try codificatore.encode(analisi)
        FileHandle.standardOutput.write(dati)
        FileHandle.standardOutput.write(Data("\n".utf8))
    } catch {
        esci("Non riesco a scrivere il JSON: \(error)", codice: 1)
    }
} else {
    print(Scheda.testo(analisi), terminator: "")
}

switch analisi.riconoscimento.tipo {
case .googleTakeout, .iCloudFoto: exit(0)
case .misto: exit(2)
case .sconosciuto, .vuoto: exit(3)
}
