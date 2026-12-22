// main.swift — comando di riga «riordino».
//
//   riordino analizza <cartella> [--tipo google|icloud] [--json]
//   riordino anteprima <cartella> [--destinazione <cartella>] [--json] [--tipo google|icloud]
//                      [--schema anno|anno-mese|anno-mese-giorno] [--fuso <fuso orario>] [--nomi-compatibili]
//   riordino copia <cartella> --destinazione <cartella> [--json]
//                  [--tipo …] [--schema …] [--fuso …] [--nomi-compatibili] [--prova <N>]
//   riordino sulposto <cartella> --destinazione <cartella>/Riordinato [--consenso RIORDINA] [--json]
//                     [--tipo …] [--schema …] [--fuso …] [--nomi-compatibili] [--prova <N>]
//   riordino annulla --destinazione <cartella> [--si] [--backup <cartella>] [--json] [--prova <N>]
//   riordino accetta --destinazione <cartella> [--json]
//
// «analizza» stampa la scheda «Cosa c'è nel tuo backup»; «anteprima» stampa il piano del riordino
// (dove andrebbe ogni file), in parole o in JSON. Nessuno dei due scrive qualcosa: né nel backup,
// né nella destinazione (che si legge soltanto, per lo spazio libero e per sapere se è vuota).
// «copia» esegue il piano in modalità «copia nuova» (spec § 9.1): scrive il risultato SOLO nella destinazione
// (vuota o nuova), con il registro e il rapporto in <destinazione>/.riordino/. Il backup si legge soltanto.
// Rilanciato sulla stessa destinazione riprende da dove era rimasto (senza opzioni usa quelle registrate).
// --tipo dice che backup è, quando il riconoscimento non è giusto o non riesce («icloud» vale anche per una cartella di
// foto qualsiasi): la scelta si registra con le altre opzioni.
// --prova <N> (solo per le prove, non è nell'aiuto): scrive N file e si ferma a metà del successivo, come se
// mancasse la corrente; esce con 6 e lascia il registro e il temporaneo come li lascerebbe un'interruzione vera.
// «annulla» toglie dalla destinazione quello che ci ha scritto la copia nuova (spec § 4.2), leggendo il registro:
// senza --si è un'anteprima (dice cosa toglierebbe, in file e byte, e non tocca nulla, nemmeno il registro); con
// --si toglie davvero, un file alla volta, solo se è ancora quello scritto e se l'originale è ancora nel backup,
// uguale. Il backup si legge soltanto; --backup serve se nel frattempo è stato spostato. Rilanciato, riprende.
// Con --prova <N> si ferma dopo N file tolti (esce con 6), come se mancasse la corrente.
// «accetta» segna che la persona ha controllato il risultato (spec § 12): scrive l'ora nel registro e in
// «RAPPORTO.html». Non toglie nulla, non impedisce di annullare e non cancella il backup. Esce con 0, o con 1 se non
// c'è niente da accettare o il lavoro non è finito.
// «sulposto» riordina DENTRO il backup (spec § 9.2-9.4, passo 6): il risultato va in una cartella figlia diretta
// della cartella del backup, sullo stesso disco. I file sciolti si spostano (rinomina esclusiva, mai copia e
// cancella), gli zip si svuotano uno alla volta (ogni file scritto e verificato) e uno zip si toglie solo se tutto
// il suo contenuto è nel risultato e riletto, e solo con la parola di consenso registrata. Senza --consenso è
// un'anteprima con le avvertenze e non tocca nulla (al terminale chiede la parola); con una parola diversa da
// RIORDINA non tocca nulla ed esce con 1. «annulla» sulla stessa destinazione rimette nel backup i file spostati
// e quelli degli zip tolti (in «Takeout ripristinato», o «iCloud ripristinato» per una copia di iCloud Foto, come
// cartelle: gli zip tolti non tornano zip).
// Dal passo 8 tutti i comandi valgono anche per le copie di iCloud Foto (privacy.apple.com, icloudpd, iCloud.com,
// esportazione dall'app Foto) e per una cartella di foto e video qualsiasi: stesse fasi, stesso registro, stessa
// verifica, stesso annullamento.
//
// Codici di uscita (gli stessi per tutti i comandi, dove hanno senso):
//   0  tutto bene: backup riconosciuto (analizza); piano pronto (anteprima); copia finita e verificata (copia);
//      sulposto: anteprima pronta (senza --consenso) o riordino finito, verificato, zip togliibili tolti
//   1  errore: cartella che non esiste, comando sbagliato; per anteprima e copia anche destinazione che non
//      si può usare (è un file, è dentro il backup, contiene il backup, è in sola lettura, non è vuota,
//      contiene una copia di un altro piano o una copia annullata, un'altra copia ci sta lavorando) o conti che
//      non tornano. Il piano, se c'è, viene stampato lo stesso. Per annulla: nella cartella non c'è una copia del
//      programma, il registro non si legge, una copia ci sta lavorando adesso, errore durante il lavoro.
//      Per sulposto: parola di consenso sbagliata, destinazione che non è una cartella figlia del backup o è su
//      un altro disco (lì si usa copia), su un disco di rete o di iCloud, non vuota, con il risultato di un altro
//      riordino; spazio libero che non si sa leggere; un altro risultato del programma dentro il backup.
//   2  cartella mista Google + Apple (rifiutata)
//   3  cartella vuota o backup non riconosciuto; per anteprima, copia e sulposto anche la libreria di Foto del Mac
//      (.photoslibrary), che questa versione non apre
//   (4 non si usa più: era «iCloud Foto non ancora riordinabile», fino al passo 8)
//   5  anteprima e copia: lo spazio libero sulla destinazione non basta (1 vince su 5); per copia anche
//      disco pieno durante il lavoro (si riprende rilanciando). sulposto: lo spazio per svuotare lo zip più
//      grande (più il margine) non c'è, detto PRIMA di cominciare; o disco pieno durante il lavoro
//   6  copia, sulposto e annulla: fermata di prova (--prova), come se mancasse la corrente; si riprende rilanciando
//   7  copia: finita, ma alcuni file sono da controllare (elenco con il motivo nel rapporto). sulposto: finito,
//      ma qualche file è da controllare o qualche zip resta (non torna con il piano, un suo file non si è
//      verificato); nessun file è perso. annulla: alcuni file scritti dal programma restano (cambiati dopo la
//      copia, o il loro originale non è più nel backup); sul posto: qualche file non è tornato nel backup e
//      resta nel risultato, da controllare. Senza --si: resterebbero. 0 per annulla: tutto fatto (o, senza --si,
//      tutto si potrebbe fare)

import Foundation
import MotoreRiordino

let aiuto = """
Riordino Backup — analisi, anteprima, copia nuova e riordino sul posto.

Uso:
  riordino analizza <cartella> [--tipo google | icloud] [--json]
  riordino anteprima <cartella> [--destinazione <cartella>] [--json]
  riordino copia <cartella> --destinazione <cartella> [--json]
  riordino sulposto <cartella> --destinazione <cartella>/Riordinato [--consenso RIORDINA] [--json]
  riordino annulla --destinazione <cartella> [--si] [--backup <cartella>] [--json]
  riordino accetta --destinazione <cartella> [--json]

  <cartella>        la cartella con il backup (zip di Google Takeout, copia di iCloud Foto, o una cartella
                    di foto e video)
  --json            scrive il risultato in JSON invece che in parole
  --tipo google | icloud
                    dici tu che backup è, se il tipo riconosciuto non è giusto (per tutti i comandi tranne
                    annulla); icloud vale anche per una cartella di foto e video qualsiasi
  --destinazione    dove va il risultato. Con anteprima la leggo soltanto (spazio libero, se è
                    vuota; può anche non esistere ancora). Con copia ci scrivo il risultato:
                    deve essere vuota, o non esistere ancora, o contenere la copia da riprendere

Opzioni dell'anteprima, della copia e del riordino sul posto:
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

Alla fine della copia e del riordino sul posto nel risultato c'è RAPPORTO.html: si apre con il
browser e dice cosa è stato fatto, cosa controllare e cosa fare adesso. Dopo aver controllato,
«riordino accetta --destinazione <cartella>» segna «Accetto il risultato» con l'ora: non toglie
nulla, non impedisce di annullare e non cancella il backup.

Riordino sul posto (lavora DENTRO il backup, sullo stesso disco, senza fare una seconda copia):
il risultato va in una cartella nuova dentro la cartella del backup, per esempio
<cartella>/Riordinato. I file sciolti si spostano; gli zip si svuotano uno alla volta e ogni file
si verifica. Uno zip svuotato e verificato si toglie (definitivo) solo con il consenso: senza
--consenso RIORDINA mostro le avvertenze e cosa farei, e non tocco nulla (al terminale chiedo di
scrivere la parola). Serve lo spazio per lo zip più grande, non per tutto il backup: se non c'è,
lo dico prima di cominciare. Per un disco diverso da quello del backup si usa copia.
«riordino annulla --destinazione <cartella>/Riordinato --si» rimette i file nel backup: gli zip
tolti non tornano zip, i loro file tornano identici in <cartella>/Takeout ripristinato
(per una copia di iCloud Foto in <cartella>/iCloud ripristinato).

Codici di uscita: 0 tutto bene, 1 errore (anche parola di consenso sbagliata), 2 cartella mista
Google + Apple, 3 cartella vuota o non riconosciuta (anche la libreria di Foto del Mac, che non
apro: esporta le foto dall'app Foto), 5 spazio insufficiente, 6 fermata per prova, 7 finito con
file da controllare (o, sul posto, con qualche zip che resta) / annullamento con file rimasti.

analizza, anteprima, copia e sulposto senza --consenso non scrivono, spostano o cancellano nulla
nel backup; analizza, anteprima e annulla senza --si non scrivono nemmeno nella destinazione.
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

/// Toglie dagli argomenti «--tipo google|icloud»: il tipo di backup scelto dall'utente.
func tipoIndicato(in argomenti: inout [String]) -> TipoBackup? {
    guard let t = valore(di: "--tipo", in: &argomenti) else { return nil }
    switch t.lowercased() {
    case "google": return .googleTakeout
    case "icloud": return .iCloudFoto
    default: esci("Tipo sconosciuto «\(t)»: scegli fra google e icloud.", codice: 1)
    }
}

var argomenti = Array(CommandLine.arguments.dropFirst())
if argomenti.isEmpty || argomenti.contains("-h") || argomenti.contains("--help") || argomenti.first == "aiuto" {
    print(aiuto)
    exit(argomenti.isEmpty ? 1 : 0)
}
let comando = argomenti.removeFirst()
guard ["analizza", "anteprima", "copia", "sulposto", "annulla", "accetta"].contains(comando) else {
    esci("Comando sconosciuto. Scrivi «riordino --help» per l'aiuto.", codice: 1)
}
let inJSON = argomenti.contains("--json")
argomenti.removeAll { $0 == "--json" }

// MARK: - analizza

if comando == "analizza" {
    var opzioniAnalisi = OpzioniAnalisi()
    opzioniAnalisi.tipoForzato = tipoIndicato(in: &argomenti)
    guard argomenti.count == 1, !argomenti[0].hasPrefix("--") else {
        esci("Indica una sola cartella. Esempio: riordino analizza ~/Downloads/Takeout", codice: 1)
    }
    let analisi: Analisi
    do {
        analisi = try Analizzatore.analizza(cartella: percorso(argomenti[0]), opzioni: opzioniAnalisi)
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

// MARK: - accetta

if comando == "accetta" {
    guard let d = valore(di: "--destinazione", in: &argomenti), argomenti.isEmpty else {
        esci("Indica la cartella del risultato: riordino accetta --destinazione <cartella>", codice: 1)
    }
    let dest = percorso(d)
    let ora: String
    do {
        ora = try Accettazione.registra(destinazione: dest)
    } catch {
        esci("\(error)", codice: 1)
    }
    let pagina = dest.appendingPathComponent(RapportoHTML.nomeFile)
    // la pagina può non riportarla: l'utente l'ha cambiata, o il disco è pieno
    let nellaPagina = (try? String(contentsOf: pagina, encoding: .utf8))?.contains(ora) ?? false
    struct Accettato: Encodable {
        let accettato: String
        let nelRapporto: Bool
    }
    if inJSON {
        scriviJSON(Accettato(accettato: ora, nelRapporto: nellaPagina))
    } else {
        print("Risultato accettato (\(ora)). Ho solo segnato che hai controllato: non ho tolto nulla, si può ancora "
              + "annullare e il backup non è stato cancellato.")
        if !nellaPagina {
            print("«\(RapportoHTML.nomeFile)» è rimasto com'era: l'accettazione è scritta nel registro.")
        }
    }
    exit(0)
}

// MARK: - anteprima e copia

var opzioni = OpzioniPiano()
let tipoScelto = tipoIndicato(in: &argomenti)
opzioni.analisi.tipoForzato = tipoScelto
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
/// Le opzioni della prima volta, tranne quelle indicate in questo comando.
func riprendi(_ registrate: OpzioniRegistrate) {
    let indicate = opzioni
    opzioni.usa(registrate)
    if schemaIndicato != nil { opzioni.schemaFoto = indicate.schemaFoto }
    if fusoIndicato != nil { opzioni.fusoOrario = indicate.fusoOrario }
    if indicate.nomiCompatibili != nil { opzioni.nomiCompatibili = indicate.nomiCompatibili }
    if tipoScelto != nil { opzioni.analisi.tipoForzato = tipoScelto }
}
if argomenti.contains("--nomi-compatibili") {
    opzioni.nomiCompatibili = true
    argomenti.removeAll { $0 == "--nomi-compatibili" }
}
// la parola di consenso del riordino sul posto (spec § 9.3): senza, è un'anteprima
let consensoIndicato = comando == "sulposto" ? valore(di: "--consenso", in: &argomenti) : nil
// solo per le prove: ferma la copia (o il riordino sul posto) dopo N file, come se mancasse la corrente
let prova = comando == "copia" || comando == "sulposto" ? valore(di: "--prova", in: &argomenti) : nil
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

// MARK: - sul posto

if comando == "sulposto" {
    guard let destinazione = opzioni.destinazione else {
        esci("Per il riordino sul posto serve la cartella del risultato, dentro il backup: "
             + "--destinazione <cartella del backup>/Riordinato", codice: 1)
    }
    // ripresa: le opzioni non indicate sono quelle registrate la prima volta (il piano è quello salvato)
    if let iniziata = Esecutore.esecuzioneIniziata(destinazione: destinazione), iniziata.modalita == SulPosto.modalita {
        riprendi(iniziata.opzioni)
        if (LetturaRegistro.leggi(destinazione: destinazione)?.annullamenti ?? 0) == 0 {
            FileHandle.standardError.write(Data("Riprendo il riordino sul posto cominciato il \(iniziata.inizio) (UTC).\n".utf8))
        }
    }
    var sulPosto = OpzioniSulPosto(piano: opzioni)
    sulPosto.consenso = consensoIndicato
    if let p = prova {
        guard let n = Int(p), n >= 0 else { esci("Dopo --prova serve un numero di file (0 o più).", codice: 1) }
        sulPosto.interruzione = Interruzione(dopoFile: n, punto: .aMetaFile)
    }
    func lancia(_ o: OpzioniSulPosto) -> RapportoSulPosto {
        do {
            return try SulPosto.riordina(cartella: percorso(argomenti[0]), opzioni: o, avanzamento: mostra)
        } catch is InterruzioneSimulata {
            esci("Fermata di prova dopo \(prova ?? "?") file, come se mancasse la corrente. Rilancia lo stesso comando "
                 + "senza --prova: il riordino riprende da dove era rimasto.", codice: 6)
        } catch {
            esci("Il riordino si è fermato per un errore: \(error). Rilancia lo stesso comando per riprendere.", codice: 1)
        }
    }
    var r = lancia(sulPosto)
    // al terminale, senza --consenso: le avvertenze e l'anteprima, poi la domanda (spec § 9.3)
    if consensoIndicato == nil, !inJSON, isatty(0) == 1, isatty(1) == 1, r.stato == .anteprima, r.codice == 0 {
        print(TestoSulPosto.testo(r))
        print("Per cominciare scrivi \(Registro.parolaConsenso) e premi invio (solo invio per uscire senza toccare nulla): ",
              terminator: "")
        fflush(stdout)
        let risposta = readLine()?.trimmingCharacters(in: .whitespaces) ?? ""
        guard risposta == Registro.parolaConsenso else {
            print(risposta.isEmpty ? "Non ho toccato nulla." : "La parola non è \(Registro.parolaConsenso): non ho toccato nulla.")
            exit(risposta.isEmpty ? 0 : 1)
        }
        sulPosto.consenso = risposta
        r = lancia(sulPosto)
    }
    if inJSON { scriviJSON(r) } else { print(TestoSulPosto.testo(r), terminator: "") }
    exit(r.codice)
}

// MARK: - copia

guard let destinazione = opzioni.destinazione else {
    esci("Per la copia serve la cartella del risultato: --destinazione <cartella> (vuota o nuova).", codice: 1)
}
// ripresa: le opzioni non indicate sono quelle registrate la prima volta (il piano deve essere lo stesso)
if let iniziata = Esecutore.esecuzioneIniziata(destinazione: destinazione) {
    riprendi(iniziata.opzioni)
    if (LetturaRegistro.leggi(destinazione: destinazione)?.annullamenti ?? 0) == 0 {
        FileHandle.standardError.write(Data("Riprendo la copia cominciata il \(iniziata.inizio) (UTC).\n".utf8))
    }
}
var esecuzione = OpzioniEsecuzione(piano: opzioni)
if let p = prova {
    guard let n = Int(p), n >= 0 else { esci("Dopo --prova serve un numero di file (0 o più).", codice: 1) }
    esecuzione.interruzione = Interruzione(dopoFile: n, punto: .aMetaFile)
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
