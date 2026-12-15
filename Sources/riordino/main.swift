// main.swift — comando di riga «riordino».
//
//   riordino analizza <cartella> [--json]
//   riordino anteprima <cartella> [--destinazione <cartella>] [--json]
//                      [--schema anno|anno-mese|anno-mese-giorno] [--fuso <fuso orario>] [--nomi-compatibili]
//   riordino copia <cartella> --destinazione <cartella> [--json]
//                  [--schema …] [--fuso …] [--nomi-compatibili] [--prova <N>]
//   riordino annulla --destinazione <cartella> [--si] [--backup <cartella>] [--json] [--prova <N>]
//
// «analizza» stampa la scheda «Cosa c'è nel tuo backup»; «anteprima» stampa il piano del riordino
// (dove andrebbe ogni file), in parole o in JSON. Nessuno dei due scrive qualcosa: né nel backup,
// né nella destinazione (che si legge soltanto, per lo spazio libero e per sapere se è vuota).
// «copia» esegue il piano in modalità «copia nuova» (spec § 9.1): scrive il risultato SOLO nella destinazione
// (vuota o nuova), con il registro e il rapporto in <destinazione>/.riordino/. Il backup si legge soltanto.
// Rilanciato sulla stessa destinazione riprende da dove era rimasto (senza opzioni usa quelle registrate).
// --prova <N> (solo per le prove, non è nell'aiuto): scrive N file e si ferma a metà del successivo, come se
// mancasse la corrente; esce con 6 e lascia il registro e il temporaneo come li lascerebbe un'interruzione vera.
// «annulla» toglie dalla destinazione quello che ci ha scritto la copia nuova (spec § 4.2), leggendo il registro:
// senza --si è un'anteprima (dice cosa toglierebbe, in file e byte, e non tocca nulla, nemmeno il registro); con
// --si toglie davvero, un file alla volta, solo se è ancora quello scritto e se l'originale è ancora nel backup,
// uguale. Il backup si legge soltanto; --backup serve se nel frattempo è stato spostato. Rilanciato, riprende.
// Con --prova <N> si ferma dopo N file tolti (esce con 6), come se mancasse la corrente.
//
// Codici di uscita (gli stessi per tutti i comandi, dove hanno senso):
//   0  tutto bene: backup riconosciuto (analizza); piano pronto (anteprima); copia finita e verificata (copia)
//   1  errore: cartella che non esiste, comando sbagliato; per anteprima e copia anche destinazione che non
//      si può usare (è un file, è dentro il backup, contiene il backup, è in sola lettura, non è vuota,
//      contiene una copia di un altro piano o una copia annullata, un'altra copia ci sta lavorando) o conti che
//      non tornano. Il piano, se c'è, viene stampato lo stesso. Per annulla: nella cartella non c'è una copia del
//      programma, il registro non si legge, una copia ci sta lavorando adesso, errore durante il lavoro.
//   2  cartella mista Google + Apple (rifiutata)
//   3  cartella vuota o backup non riconosciuto
//   4  anteprima e copia: copia di iCloud Foto, riconosciuta ma non ancora riordinabile (passo 8 della spec)
//   5  anteprima e copia: lo spazio libero sulla destinazione non basta (1 vince su 5); per copia anche
//      disco pieno durante il lavoro (si riprende rilanciando)
//   6  copia e annulla: fermata di prova (--prova), come se mancasse la corrente; si riprende rilanciando
//   7  copia: finita, ma alcuni file sono da controllare (elenco con il motivo nel rapporto). annulla: alcuni
//      file scritti dal programma restano (cambiati dopo la copia, o il loro originale non è più nel backup);
//      senza --si: resterebbero. 0 per annulla: tutto tolto (o, senza --si, tutto si potrebbe togliere)

import Foundation
import MotoreRiordino

let aiuto = """
Riordino Backup — analisi, anteprima e copia nuova.

Uso:
  riordino analizza <cartella> [--json]
  riordino anteprima <cartella> [--destinazione <cartella>] [--json]
  riordino copia <cartella> --destinazione <cartella> [--json]
  riordino annulla --destinazione <cartella> [--si] [--backup <cartella>] [--json]

  <cartella>        la cartella con il backup (zip di Google Takeout o copia di iCloud Foto)
  --json            scrive il risultato in JSON invece che in parole
  --destinazione    dove va il risultato. Con anteprima la leggo soltanto (spazio libero, se è
                    vuota; può anche non esistere ancora). Con copia ci scrivo il risultato:
                    deve essere vuota, o non esistere ancora, o contenere la copia da riprendere

Opzioni dell'anteprima e della copia:
  --schema anno | anno-mese | anno-mese-giorno
                    come dividere le foto per data (predefinito: anno-mese)
  --fuso <nome>     fuso orario delle date, per esempio Europe/Rome (predefinito: quello del computer)
  --nomi-compatibili
                    sostituisce nei nomi i caratteri che exFAT e i dischi Windows non accettano

La copia nuova scrive il risultato solo nella destinazione, che deve essere vuota (o non esistere
ancora): ogni file si scrive, si verifica e prende il suo nome senza mai sovrascriverne un altro.
Il registro e il rapporto stanno in <destinazione>/.riordino/. Se la copia si interrompe, rilancia
lo stesso comando: riprende da dove era rimasta (senza opzioni usa quelle della prima volta).

Annullare una copia nuova: «riordino annulla --destinazione <cartella>» mostra cosa toglierei
(solo i file che ha scritto il programma, contati in file e byte) e non tocca nulla. Con --si li
tolgo davvero, uno alla volta, solo se sono ancora quelli scritti e se l'originale è ancora nel
backup, uguale; i file che non ha scritto il programma restano. Il registro e i rapporti restano
in <destinazione>/.riordino/. Se il backup è stato spostato: --backup <cartella>.

Codici di uscita: 0 tutto bene, 1 errore, 2 cartella mista Google + Apple, 3 cartella vuota o non
riconosciuta, 4 iCloud Foto non ancora riordinabile, 5 spazio insufficiente sulla destinazione,
6 fermata per prova, 7 copia finita con file da controllare / annullamento con file rimasti.

Nel backup non viene mai scritto, spostato o cancellato nulla; analizza, anteprima e annulla
senza --si non scrivono nemmeno nella destinazione.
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
guard ["analizza", "anteprima", "copia", "annulla"].contains(comando) else {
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

// MARK: - annulla

if comando == "annulla" {
    var annullamento = OpzioniAnnullamento()
    guard let d = valore(di: "--destinazione", in: &argomenti) else {
        esci("Indica la cartella della copia da annullare: riordino annulla --destinazione <cartella>", codice: 1)
    }
    if let b = valore(di: "--backup", in: &argomenti) { annullamento.backup = percorso(b) }
    // solo per le prove: si ferma dopo N file tolti, come se mancasse la corrente
    let provaAnnulla = valore(di: "--prova", in: &argomenti)
    if let p = provaAnnulla {
        guard let n = Int(p), n >= 0 else { esci("Dopo --prova serve un numero di file (0 o più).", codice: 1) }
        annullamento.interruzione = n
    }
    if argomenti.contains("--si") {
        annullamento.esegui = true
        argomenti.removeAll { $0 == "--si" }
    }
    guard argomenti.isEmpty else {
        esci("Non capisco «\(argomenti.joined(separator: " "))». Esempio: riordino annulla --destinazione "
             + "/Volumes/Disco/Riordino (aggiungi --si per togliere davvero).", codice: 1)
    }
    let r: RapportoAnnullamento
    do {
        r = try Annullatore.annulla(destinazione: percorso(d), opzioni: annullamento)
    } catch is InterruzioneSimulata {
        esci("Fermata di prova dopo \(provaAnnulla ?? "?") file tolti, come se mancasse la corrente. Rilancia lo stesso "
             + "comando senza --prova: l'annullamento riprende da dove era rimasto.", codice: 6)
    } catch {
        esci("L'annullamento si è fermato per un errore: \(error). Rilancia lo stesso comando per riprendere.", codice: 1)
    }
    if inJSON { scriviJSON(r) } else { print(TestoAnnullamento.testo(r), terminator: "") }
    exit(r.codice)
}

// MARK: - anteprima e copia

var opzioni = OpzioniPiano()
if let d = valore(di: "--destinazione", in: &argomenti) { opzioni.destinazione = percorso(d) }
let schemaIndicato = valore(di: "--schema", in: &argomenti)
if let s = schemaIndicato {
    guard let schema = SchemaFoto(rawValue: s) else {
        esci("Schema sconosciuto «\(s)»: scegli fra anno, anno-mese, anno-mese-giorno.", codice: 1)
    }
    opzioni.schemaFoto = schema
}
let fusoIndicato = valore(di: "--fuso", in: &argomenti)
if let f = fusoIndicato {
    guard let fuso = TimeZone(identifier: f) else {
        esci("Fuso orario sconosciuto «\(f)». Esempio: Europe/Rome.", codice: 1)
    }
    opzioni.fusoOrario = fuso
}
if argomenti.contains("--nomi-compatibili") {
    opzioni.nomiCompatibili = true
    argomenti.removeAll { $0 == "--nomi-compatibili" }
}
// solo per le prove: ferma la copia dopo N file, come se mancasse la corrente
let prova = comando == "copia" ? valore(di: "--prova", in: &argomenti) : nil
guard argomenti.count == 1, !argomenti[0].hasPrefix("--") else {
    esci("Indica una sola cartella. Esempio: riordino \(comando) ~/Downloads/Takeout --destinazione /Volumes/Disco/Riordino",
         codice: 1)
}

if comando == "anteprima" {
    let piano: Piano
    do {
        piano = try Pianificatore.pianifica(cartella: percorso(argomenti[0]), opzioni: opzioni)
    } catch {
        esci("\(error)", codice: 1)
    }
    if inJSON { scriviJSON(piano) } else { print(Anteprima.testo(piano), terminator: "") }
    exit(Pianificatore.codiceDiUscita(piano))
}

// MARK: - copia

guard let destinazione = opzioni.destinazione else {
    esci("Per la copia serve la cartella del risultato: --destinazione <cartella> (vuota o nuova).", codice: 1)
}
// ripresa: le opzioni non indicate sono quelle registrate la prima volta (il piano deve essere lo stesso)
if let iniziata = Esecutore.esecuzioneIniziata(destinazione: destinazione) {
    if schemaIndicato == nil { opzioni.schemaFoto = iniziata.opzioni.schemaFoto }
    if fusoIndicato == nil, let f = TimeZone(identifier: iniziata.opzioni.fusoOrario) { opzioni.fusoOrario = f }
    if opzioni.nomiCompatibili == nil { opzioni.nomiCompatibili = iniziata.opzioni.nomiCompatibili }
    opzioni.regoleContesto = iniziata.opzioni.regoleContesto
    if (LetturaRegistro.leggi(destinazione: destinazione)?.annullamenti ?? 0) == 0 {
        FileHandle.standardError.write(Data("Riprendo la copia cominciata il \(iniziata.inizio) (UTC).\n".utf8))
    }
}
var esecuzione = OpzioniEsecuzione(piano: opzioni)
if let p = prova {
    guard let n = Int(p), n >= 0 else { esci("Dopo --prova serve un numero di file (0 o più).", codice: 1) }
    esecuzione.interruzione = Interruzione(dopoFile: n, punto: .aMetaFile)
}

// avanzamento su stderr, al massimo una riga al secondo
var ultimaRiga = Date.distantPast
func mostra(_ a: Avanzamento) {
    let adesso = Date()
    guard adesso.timeIntervalSince(ultimaRiga) >= 1 || a.fileFatti == a.fileTotali else { return }
    ultimaRiga = adesso
    let riga = "  \(Testo.numero(a.fileFatti)) / \(Testo.numero(a.fileTotali)) file, "
        + "\(Testo.byte(a.byteFatti)) / \(Testo.byte(a.byteTotali))\n"
    FileHandle.standardError.write(Data(riga.utf8))
}

let rapporto: RapportoCopia
do {
    rapporto = try Esecutore.copia(cartella: percorso(argomenti[0]), opzioni: esecuzione, avanzamento: mostra)
} catch is InterruzioneSimulata {
    esci("Fermata di prova dopo \(prova ?? "?") file, come se mancasse la corrente. Rilancia lo stesso comando "
         + "senza --prova: la copia riprende da dove era rimasta.", codice: 6)
} catch {
    esci("La copia si è fermata per un errore: \(error). Rilancia lo stesso comando per riprendere.", codice: 1)
}
if inJSON { scriviJSON(rapporto) } else { print(TestoCopia.testo(rapporto), terminator: "") }
exit(rapporto.codice)
