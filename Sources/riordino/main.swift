// main.swift — comando di riga «riordino».
//
//   riordino analizza <cartella> [--json]
//   riordino anteprima <cartella> [--destinazione <cartella>] [--json]
//                      [--schema anno|anno-mese|anno-mese-giorno] [--fuso <fuso orario>] [--nomi-compatibili]
//
// «analizza» stampa la scheda «Cosa c'è nel tuo backup»; «anteprima» stampa il piano del riordino
// (dove andrebbe ogni file), in parole o in JSON. Nessuno dei due scrive qualcosa: né nel backup,
// né nella destinazione (che si legge soltanto, per lo spazio libero e per sapere se è vuota).
//
// Codici di uscita (gli stessi per i due comandi, dove hanno senso):
//   0  tutto bene: backup riconosciuto (analizza); piano pronto (anteprima)
//   1  errore: cartella che non esiste, comando sbagliato; per anteprima anche destinazione che non
//      si può usare (è un file, è dentro il backup, contiene il backup, è in sola lettura) o conti
//      del piano che non tornano. Il piano, se c'è, viene stampato lo stesso.
//   2  cartella mista Google + Apple (rifiutata)
//   3  cartella vuota o backup non riconosciuto
//   4  solo anteprima: copia di iCloud Foto, riconosciuta ma non ancora riordinabile (passo 8 della spec)
//   5  solo anteprima: lo spazio libero sulla destinazione non basta (1 vince su 5)

import Foundation
import MotoreRiordino

let aiuto = """
Riordino Backup — analisi e anteprima, in sola lettura.

Uso:
  riordino analizza <cartella> [--json]
  riordino anteprima <cartella> [--destinazione <cartella>] [--json]

  <cartella>        la cartella con il backup (zip di Google Takeout o copia di iCloud Foto)
  --json            scrive il risultato in JSON invece che in parole
  --destinazione    dove andrebbe il risultato: la leggo soltanto, per lo spazio libero
                    e per sapere se è vuota (può anche non esistere ancora)

Opzioni dell'anteprima:
  --schema anno | anno-mese | anno-mese-giorno
                    come dividere le foto per data (predefinito: anno-mese)
  --fuso <nome>     fuso orario delle date, per esempio Europe/Rome (predefinito: quello del computer)
  --nomi-compatibili
                    sostituisce nei nomi i caratteri che exFAT e i dischi Windows non accettano

Codici di uscita: 0 tutto bene, 1 errore, 2 cartella mista Google + Apple, 3 cartella vuota o non
riconosciuta, 4 iCloud Foto non ancora riordinabile, 5 spazio insufficiente sulla destinazione.

Nel backup e nella destinazione non viene scritto, spostato o cancellato nulla.
"""

func esci(_ messaggio: String, codice: Int32) -> Never {
    FileHandle.standardError.write(Data((messaggio + "\n").utf8))
    exit(codice)
}

func percorso(_ testo: String) -> URL {
    URL(fileURLWithPath: (testo as NSString).expandingTildeInPath).standardizedFileURL
}

func scriviJSON<T: Encodable>(_ valore: T) {
    let codificatore = JSONEncoder()
    codificatore.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    do {
        let dati = try codificatore.encode(valore)
        FileHandle.standardOutput.write(dati)
        FileHandle.standardOutput.write(Data("\n".utf8))
    } catch {
        esci("Non riesco a scrivere il JSON: \(error)", codice: 1)
    }
}

/// Toglie dagli argomenti «--nome valore» e restituisce il valore.
func valore(di nome: String, in argomenti: inout [String]) -> String? {
    guard let i = argomenti.firstIndex(of: nome) else { return nil }
    guard i + 1 < argomenti.count, !argomenti[i + 1].hasPrefix("--") else {
        esci("Dopo \(nome) serve un valore. Scrivi «riordino --help» per l'aiuto.", codice: 1)
    }
    let v = argomenti[i + 1]
    argomenti.removeSubrange(i...(i + 1))
    if argomenti.contains(nome) { esci("\(nome) va indicato una volta sola.", codice: 1) }
    return v
}

var argomenti = Array(CommandLine.arguments.dropFirst())
if argomenti.isEmpty || argomenti.contains("-h") || argomenti.contains("--help") || argomenti.first == "aiuto" {
    print(aiuto)
    exit(argomenti.isEmpty ? 1 : 0)
}
let comando = argomenti.removeFirst()
guard comando == "analizza" || comando == "anteprima" else {
    esci("Comando sconosciuto. Scrivi «riordino --help» per l'aiuto.", codice: 1)
}
let inJSON = argomenti.contains("--json")
argomenti.removeAll { $0 == "--json" }

// MARK: - analizza

if comando == "analizza" {
    guard argomenti.count == 1, !argomenti[0].hasPrefix("--") else {
        esci("Indica una sola cartella. Esempio: riordino analizza ~/Downloads/Takeout", codice: 1)
    }
    let analisi: Analisi
    do {
        analisi = try Analizzatore.analizza(cartella: percorso(argomenti[0]))
    } catch {
        esci("\(error)", codice: 1)
    }
    if inJSON { scriviJSON(analisi) } else { print(Scheda.testo(analisi), terminator: "") }
    switch analisi.riconoscimento.tipo {
    case .googleTakeout, .iCloudFoto: exit(0)
    case .misto: exit(2)
    case .sconosciuto, .vuoto: exit(3)
    }
}

// MARK: - anteprima

var opzioni = OpzioniPiano()
if let d = valore(di: "--destinazione", in: &argomenti) { opzioni.destinazione = percorso(d) }
if let s = valore(di: "--schema", in: &argomenti) {
    guard let schema = SchemaFoto(rawValue: s) else {
        esci("Schema sconosciuto «\(s)»: scegli fra anno, anno-mese, anno-mese-giorno.", codice: 1)
    }
    opzioni.schemaFoto = schema
}
if let f = valore(di: "--fuso", in: &argomenti) {
    guard let fuso = TimeZone(identifier: f) else {
        esci("Fuso orario sconosciuto «\(f)». Esempio: Europe/Rome.", codice: 1)
    }
    opzioni.fusoOrario = fuso
}
if argomenti.contains("--nomi-compatibili") {
    opzioni.nomiCompatibili = true
    argomenti.removeAll { $0 == "--nomi-compatibili" }
}
guard argomenti.count == 1, !argomenti[0].hasPrefix("--") else {
    esci("Indica una sola cartella. Esempio: riordino anteprima ~/Downloads/Takeout --destinazione /Volumes/Disco/Riordino",
         codice: 1)
}

let piano: Piano
do {
    piano = try Pianificatore.pianifica(cartella: percorso(argomenti[0]), opzioni: opzioni)
} catch {
    esci("\(error)", codice: 1)
}
if inJSON { scriviJSON(piano) } else { print(Anteprima.testo(piano), terminator: "") }
exit(Pianificatore.codiceDiUscita(piano))
