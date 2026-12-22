// SulPosto.swift
// Il RIORDINO SUL POSTO (spec § 9.2, § 9.3, § 9.4; modalità 2): il risultato nasce in una cartella nuova DENTRO il
// backup («<backup>/Riordinato», figlia diretta della cartella del backup: stesso disco per costruzione), e il backup
// stesso diventa il riordino. È il passo più delicato: tocca i file dell'utente. Per questo:
//  - niente si tocca senza il CONSENSO: la parola RIORDINA, scritta nel registro (riga «consenso», portata sul disco)
//    PRIMA di qualunque spostamento. Senza consenso è un'anteprima: si legge soltanto, non nasce nemmeno la cartella;
//  - i file sciolti si SPOSTANO con una rinomina esclusiva (Recinto.sposta: mai copia e cancella, mai sopra un altro
//    file). Prima si legge l'impronta (SHA-256) e la si scrive nell'«intento»; dopo si controlla che al nome nuovo ci
//    sia lo stesso file (stesso disco e numero, stessa dimensione e data): una rinomina non tocca i dati;
//  - gli zip si svuotano UNO ALLA VOLTA: ogni file si estrae come nella copia nuova (temporaneo, CRC dello zip,
//    SHA-256, rinomina esclusiva, rilettura). Uno zip si toglie (spec D3: davvero, non nel Cestino) solo dalla
//    RimozioneControllata, solo con il consenso registrato e solo se: l'elenco dello zip riletto adesso è esattamente
//    quello del piano; ogni suo file è nel registro come verificato e, riletto adesso nella destinazione, ha la sua
//    impronta; per i doppioni (spec D4: tenuti una volta) il file tenuto è nel risultato, verificato e uguale. I file
//    di dati (metadati) e quelli «lasciati com'è» si estraggono come gli altri. Se un controllo non torna lo zip
//    RESTA, con il motivo (riga «tenuto»): nel dubbio non si toglie nulla;
//  - restano sempre: gli zip incompleti o illeggibili, quelli con file che non si possono leggere (password,
//    compressione sconosciuta) e gli zip che non hanno il nome di una parte del backup (per Google Takeout
//    «takeout-…-001.zip», per iCloud Foto «iCloud Photos Part 1 of 3.zip»: per esempio uno zip dell'utente dentro
//    Drive: il suo contenuto si estrae, ma lo zip è un suo documento). I doppioni SCIOLTI restano
//    dove sono (non si cancella mai un file sciolto) [PROPOSTA]; le cartelle vecchie rimaste vuote restano [PROPOSTA];
//  - lo spazio (§ 9.4): non serve quanto tutto il backup, ma il massimo che si occupa in più durante il lavoro (picco),
//    più il 10 % e il margine di lavoro (2 GB). L'ORDINE degli zip è scelto per liberare spazio presto (vedi
//    `OrdineZip`). Se lo spazio non basta ci si ferma PRIMA di cominciare; durante il lavoro, prima di ogni zip, si
//    ricontrolla lo spazio libero;
//  - ripresa: rilanciando si riparte dal registro, con il piano salvato in `.riordino/piano.json` (il backup è già
//    cambiato: non si rifà il piano). Ogni giro chiede di nuovo il consenso;
//  - un riordino sul posto si annulla con `riordino annulla` (AnnullaSulPosto.swift).
// Il risultato ha `.riordino/esecuzione.json`: le analisi dopo lo escludono (Inventario.risultati), così il backup
// riordinato non viene riconosciuto due volte.

import Foundation
#if canImport(Glibc)
import Glibc
#elseif canImport(Darwin)
import Darwin
#endif

public struct OpzioniSulPosto: Sendable {
    /// Le opzioni del piano; `destinazione` è la cartella del risultato, figlia diretta della cartella del backup.
    public var piano: OpzioniPiano
    /// La parola di consenso (spec § 9.3): solo «RIORDINA» fa lavorare. Senza: anteprima, non si tocca nulla.
    public var consenso: String?
    /// Margine di spazio libero da lasciare sul disco (§ 9.4: 2 GB).
    public var margine: UInt64 = Pianificatore.margineDiLavoro
    /// Fermata di prova dopo N operazioni (spostamenti ed estrazioni) di questo giro, come se mancasse la corrente.
    public var interruzione: Interruzione?
    /// Solo per le prove: ferma il giro durante i file della posta (passo 7).
    public var interruzionePosta: Interruzione?
    /// La pausa chiesta dall'interfaccia (spec § 10): si guarda fra un file e l'altro (mai fra il «togli» e il
    /// «tolto» di uno zip); se è accesa il riordino si ferma con `PausaRichiesta`. Per riprendere si rilancia, e il
    /// consenso si registra di nuovo (vale per un giro).
    public var pausa: RichiestaPausa?
    /// Solo prove: si ferma subito prima di provare a togliere lo zip numero N+1 di questo giro.
    var fermaPrimaDelloZip: Int?
    /// Solo prove: si ferma subito dopo aver tolto lo zip numero N+1 di questo giro, prima della riga «tolto».
    var fermaDopoLoZip: Int?
    /// Solo prove: obbliga un modo di rinomina, e si ferma fra collegamento e rimozione del nome vecchio.
    var modoRinomina: ModoRinomina?
    var interrompiDopoCollegamento = false
    /// Solo prove: prova (o non prova) i cloni per le viste.
    var tentaCloni: Bool?

    public init(piano: OpzioniPiano) {
        self.piano = piano
    }
}

/// `.riordino/sulposto.json`: com'era il backup all'inizio (si scrive una volta sola). Serve ai conti dei giri dopo,
/// quando gli zip tolti e i file spostati non ci sono più.
struct InfoSulPosto: Codable, Sendable {
    static let nomeFile = "sulposto.json"
    var versione = 1
    /// Quanto occupava il backup sul disco (zip più file sciolti).
    let primaSuDisco: UInt64
    /// Gli zip all'inizio: nome → dimensione sul disco.
    let zip: [String: UInt64]
}

// MARK: - ordine degli zip (§ 9.4)

/// Uno zip da svuotare, per scegliere l'ordine: quanto spazio occupa estrarlo e quanto ne libera toglierlo.
public struct CompitoZip: Sendable, Equatable {
    public let nome: String
    /// Byte da estrarre (quelli che non sono ancora nel risultato).
    public let estrarre: UInt64
    /// Byte che si liberano togliendolo (0 se resta).
    public let libera: UInt64
    /// Gli altri zip che devono essere svuotati prima che questo si possa togliere (contengono il file tenuto di un
    /// suo doppione).
    public let dipende: Set<String>

    public init(nome: String, estrarre: UInt64, libera: UInt64, dipende: Set<String> = []) {
        self.nome = nome
        self.estrarre = estrarre
        self.libera = libera
        self.dipende = dipende
    }
}

/// L'ORDINE in cui svuotare gli zip, per liberare spazio presto. È il problema classico dei «compiti che chiedono
/// spazio e ne restituiscono»: ogni zip chiede `estrarre` byte mentre lo si svuota e ne restituisce `libera` quando si
/// toglie. La regola (ottima quando gli zip non dipendono l'uno dall'altro):
///  1. prima gli zip che restituiscono almeno quanto chiedono (libera ≥ estrarre), dal più piccolo da estrarre: ognuno
///     lascia più spazio di quello che ha trovato, e cominciare dal più piccolo chiede il minimo;
///  2. poi gli altri, da quello che libera di più: quello che resta occupato alla fine è lo stesso in ogni ordine, e
///     tenere per ultimi quelli che liberano poco abbassa il picco (dimostrazione per scambio di due vicini);
///  3. per ultimi quelli che restano (non liberano nulla), dal più piccolo.
/// Un doppione rimanda la rimozione del suo zip finché non è svuotato lo zip del file tenuto: il calcolo del picco ne
/// tiene conto. A parità, l'ordine del nome: lo stesso backup dà sempre lo stesso ordine.
public enum OrdineZip {
    public static func ordina(_ compiti: [CompitoZip]) -> [String] {
        let restituiscono = compiti.filter { $0.libera > 0 && $0.libera >= $0.estrarre }
            .sorted { ($0.estrarre, $0.nome) < ($1.estrarre, $1.nome) }
        let altri = compiti.filter { $0.libera > 0 && $0.libera < $0.estrarre }
            .sorted { a, b in a.libera != b.libera ? a.libera > b.libera : (a.estrarre, a.nome) < (b.estrarre, b.nome) }
        let restano = compiti.filter { $0.libera == 0 }.sorted { ($0.estrarre, $0.nome) < ($1.estrarre, $1.nome) }
        return (restituiscono + altri + restano).map(\.nome)
    }

    /// Il massimo di byte occupati IN PIÙ, rispetto all'inizio, svuotando gli zip in questo ordine (uno zip si toglie
    /// appena è svuotato e lo sono anche quelli da cui dipende).
    public static func picco(_ ordine: [String], _ compiti: [CompitoZip]) -> UInt64 {
        var perNome: [String: CompitoZip] = [:]
        for c in compiti { perNome[c.nome] = c }
        var usato: Int64 = 0
        var picco: Int64 = 0
        var svuotati: Set<String> = []
        var tolti: Set<String> = []
        for nome in ordine {
            guard let c = perNome[nome] else { continue }
            usato += Int64(clamping: c.estrarre)
            picco = max(picco, usato)
            svuotati.insert(nome)
            var cambiato = true
            while cambiato {
                cambiato = false
                for s in svuotati.sorted() where !tolti.contains(s) {
                    guard let x = perNome[s], x.libera > 0 else { continue }
                    // le dipendenze fuori dall'elenco sono già a posto (file sciolti, zip già svuotati)
                    if x.dipende.allSatisfy({ svuotati.contains($0) || perNome[$0] == nil }) {
                        usato -= Int64(clamping: x.libera)
                        tolti.insert(s)
                        cambiato = true
                    }
                }
            }
        }
        return UInt64(max(0, picco))
    }

    /// Lo spazio libero necessario: il picco, più il 10 % (i file occupano sul disco un po' più dei loro byte), più il
    /// margine di lavoro. Nil se il conto supera il massimo (= non basta).
    public static func necessario(picco: UInt64, margine: UInt64) -> UInt64? {
        let (a, t1) = picco.addingReportingOverflow(picco / 10)
        let (b, t2) = a.addingReportingOverflow(margine)
        return t1 || t2 ? nil : b
    }
}

// MARK: - l'esecutore sul posto

public enum SulPosto {
    public static let modalita = "sul-posto"

    /// Le avvertenze da mostrare prima di lavorare su un backup di Google Takeout (spec § 9.3), in parole semplici.
    public static let avvertenze: [String] = avvertenze(per: .googleTakeout)

    /// Le avvertenze (spec § 9.3) per il tipo di backup: cambiano solo la cartella dove tornerebbero i file degli zip
    /// tolti e chi ha fatto gli zip. Prima di sapere il tipo (rifiuti della prima ora) si usano quelle di Google.
    public static func avvertenze(per tipo: TipoBackup?) -> [String] {
        let apple = tipo == .iCloudFoto
        return [
            "Stai per lavorare direttamente sul tuo backup.",
            "Se il programma si interrompe (corrente, disco staccato, Mac spento), riprende da dove era rimasto: ogni mossa "
                + "è scritta in un registro.",
            "Puoi annullare tutto e riavere i file nella disposizione di prima (riordino annulla).",
            "Ma gli zip, una volta svuotati e tolti, non tornano zip: tornano i file che contenevano, identici, nelle loro "
                + "cartelle originali (dentro «\(ContestoSulPosto.nomeRipristino(per: tipo))»). Se ti serve la copia esatta "
                + "degli zip scaricati da " + (apple ? "Apple (privacy.apple.com)" : "Google")
                + ", scegli «Copia nuova» (riordino copia) oppure tieni gli zip su un altro disco.",
            "Un difetto del disco durante il lavoro può danneggiare i file che si stanno spostando. Con la copia nuova "
                + "questo rischio non c'è.",
            "Per cominciare scrivi la parola RIORDINA (con --consenso RIORDINA).",
        ]
    }

    /// Il piano dell'anteprima «Sul posto» (passo 5 della finestra), fatto come lo fa `riordina` quando comincia un
    /// riordino nuovo: SENZA destinazione (il risultato sta dentro il backup apposta, non è un problema) e con i nomi
    /// compatibili se il disco del backup li vuole (exFAT, FAT, NTFS). Così l'anteprima non mostra gli avvisi della
    /// copia nuova («destinazione dentro il backup», «spazio insufficiente»): lo spazio sul posto lo dicono i conti.
    /// SOLO LETTURA. Con `opzioni.controllo` si può fermare: in quel caso lancia `PianoFermato`.
    public static func pianoAnteprima(backup: URL, opzioni: OpzioniPiano) throws -> Piano {
        let b = EsameDestinazione.risolvi(backup)
        var o = opzioni
        o.destinazione = nil
        let tipoVolume = EsameDestinazione.volume(di: b).tipo
        o.nomiCompatibili = o.nomiCompatibili ?? EsameDestinazione.vuoleNomiCompatibili(tipoVolume)
        return try Pianificatore.pianifica(cartella: b, opzioni: o)
    }

    /// Riordina sul posto il backup in `cartella`, con il risultato in `opzioni.piano.destinazione` (o riprende il
    /// riordino cominciato lì). Senza la parola di consenso è un'ANTEPRIMA: non si tocca nulla.
    /// Lancia `InterruzioneSimulata` solo se le opzioni lo chiedono (prove).
    public static func riordina(cartella: URL, opzioni: OpzioniSulPosto,
                                avanzamento: ((Avanzamento) -> Void)? = nil) throws -> RapportoSulPosto {
        let backup = EsameDestinazione.risolvi(cartella)
        // le avvertenze del tipo di backup, appena il piano lo dice
        var tipo: TipoBackup?
        func rifiuta(_ codice: Int32, _ spiegazione: String, _ destinazione: String = "") -> RapportoSulPosto {
            var r = RapportoSulPosto(backup: backup.path, destinazione: destinazione, stato: .rifiutato, codice: codice,
                                     spiegazione: spiegazione + " Non ho toccato nulla.")
            r.avvertenze = avvertenze(per: tipo)
            r.ripristino = tipo.map { ContestoSulPosto.nomeRipristino(per: $0) }
            return r
        }
        guard let destinazione = opzioni.piano.destinazione else {
            return rifiuta(1, "Indica la cartella del risultato, dentro il backup: --destinazione «\(backup.path)/Riordinato».")
        }
        let dest = EsameDestinazione.risolvi(destinazione)
        let fm = FileManager.default
        var eCartella: ObjCBool = false
        guard fm.fileExists(atPath: backup.path, isDirectory: &eCartella), eCartella.boolValue else {
            return rifiuta(1, "La cartella del backup «\(backup.path)» non esiste.", dest.path)
        }

        // 1. dov'è il risultato (solo lettura)
        let nome = dest.lastPathComponent
        func chiave(_ u: URL) -> String { Percorsi.nfc(u.path).lowercased() }
        guard chiave(dest.deletingLastPathComponent()) == chiave(backup) else {
            return rifiuta(1, "Nel riordino sul posto il risultato va in una cartella nuova DENTRO il backup, accanto agli zip "
                + "(per esempio «\(backup.path)/Riordinato»): così sta sullo stesso disco e i file si spostano senza copiarli. "
                + "Per mettere il risultato da un'altra parte usa «riordino copia».", dest.path)
        }
        guard Recinto.nomeSemplice(nome), !nome.hasPrefix(".") else {
            return rifiuta(1, "Il nome «\(nome)» non va bene per la cartella del risultato: scegline uno semplice, che non "
                + "cominci con il punto (per esempio «Riordinato»).", dest.path)
        }
        let volume = EsameDestinazione.volume(di: backup)
        if volume.locale == false {
            return rifiuta(1, "Il backup è su un disco di rete: sul posto lavoro solo su un disco collegato al computer. "
                + "Usa «riordino copia».", dest.path)
        }
        let p = backup.path + "/"
        if p.contains("/Library/Mobile Documents/") || p.contains("/Library/CloudStorage/") {
            return rifiuta(1, "Il backup è in iCloud Drive o in un'altra cartella sincronizzata con internet: lì i file "
                + "possono essere solo online e il riordino sul posto non è ancora previsto. Usa «riordino copia» verso un "
                + "disco collegato al computer.", dest.path)
        }
        var ripresa: InfoEsecuzione?
        var esisteDest = false
        var destCartella: ObjCBool = false
        if fm.fileExists(atPath: dest.path, isDirectory: &destCartella) {
            esisteDest = true
            guard destCartella.boolValue else { return rifiuta(1, "«\(dest.path)» è un file, non una cartella.", dest.path) }
            switch Esecutore.esamina(dest, esiste: true) {
            case .nuova: break
            case .altro(let perche): return rifiuta(1, perche, dest.path)
            case .ripresa(let ie):
                guard ie.modalita == modalita else {
                    return rifiuta(1, "In «\(dest.path)» c'è una copia nuova, non un riordino sul posto: scegli un'altra cartella.",
                                   dest.path)
                }
                if (LetturaRegistro.leggi(destinazione: dest)?.annullamenti ?? 0) > 0 {
                    return rifiuta(1, "Il riordino in «\(dest.path)» è stato annullato (riordino annulla): non lo riprendo. "
                        + "Per rifarlo scegli un'altra cartella.", dest.path)
                }
                ripresa = ie
            }
            if let d = EsameDestinazione.volume(di: dest).dispositivo, let b = volume.dispositivo, d != b {
                return rifiuta(1, "La cartella «\(dest.path)» è su un altro disco (un disco montato lì dentro): usa «riordino copia».",
                               dest.path)
            }
        }

        // 2. il piano: nuovo, oppure quello salvato (sul posto il backup è già cambiato, non si rifà)
        let piano: Piano
        var inventario: Inventario
        var mancanti: Set<Int> = []
        if let ie = ripresa {
            let lavoro = dest.appendingPathComponent(Recinto.cartellaLavoro)
            guard let dati = try? Data(contentsOf: lavoro.appendingPathComponent("piano.json")),
                  let salvato = try? JSONDecoder().decode(Piano.self, from: dati),
                  (try? ImprontaPiano.di(salvato)) == ie.impronta else {
                return rifiuta(1, "Non riesco a leggere il piano salvato in «\(dest.path)/\(Recinto.cartellaLavoro)», o non è "
                    + "quello cominciato: non riprendo.", dest.path)
            }
            if salvato.opzioni.schemaFoto != opzioni.piano.schemaFoto
                || salvato.opzioni.fusoOrario != opzioni.piano.fusoOrario.identifier
                || (opzioni.piano.nomiCompatibili.map { $0 != salvato.opzioni.nomiCompatibili } ?? false) {
                return rifiuta(1, "Il riordino in «\(dest.path)» è cominciato con altre opzioni (schema delle foto, fuso orario, "
                    + "nomi compatibili): per riprenderlo rilancia senza indicarle (uso quelle registrate).", dest.path)
            }
            piano = salvato
            do {
                inventario = try Inventario.crea(cartella: backup)
            } catch {
                return rifiuta(1, "Non riesco a leggere il backup: \(error).", dest.path)
            }
            (inventario, mancanti) = allinea(piano, inventario)
        } else {
            var o = opzioni.piano
            o.destinazione = nil
            o.nomiCompatibili = o.nomiCompatibili ?? EsameDestinazione.vuoleNomiCompatibili(volume.tipo)
            do {
                (piano, inventario) = try Pianificatore.pianificaConInventario(cartella: backup, opzioni: o)
            } catch {
                return rifiuta(1, "Non riesco a leggere il backup: \(error).", dest.path)
            }
        }
        tipo = piano.riconoscimento.tipo
        func rifiutaConProblemi(_ codice: Int32, _ spiegazione: String) -> RapportoSulPosto {
            var r = rifiuta(codice, spiegazione, dest.path)
            r.problemi = Esecutore.problemiDelBackup(piano)
            return r
        }
        // Google Takeout e le copie di iCloud Foto (passo 8) sì; mista 2; vuota, sconosciuta o libreria di Foto 3
        if !Pianificatore.siRiordina(piano.riconoscimento) {
            return rifiutaConProblemi(piano.riconoscimento.tipo == .misto ? 2 : 3, piano.spiegazione)
        }
        guard piano.pronto, piano.conti.tornano else {
            return rifiutaConProblemi(1, "I conti del piano non tornano: qualche file non ha un destino. È un errore del programma.")
        }
        // un altro risultato del programma nel backup: si rifiuta, a meno che dentro ci sia solo la storia
        // (`.riordino/` di un riordino annullato): quella non conta, e i file sono tornati nel backup
        let altri = inventario.risultati.filter { r in
            guard NomiSicuri.chiave([r]) != NomiSicuri.chiave([nome]) else { return false }
            let dentro = (try? fm.contentsOfDirectory(atPath: backup.appendingPathComponent(r).path)) ?? []
            return dentro != [Recinto.cartellaLavoro]
        }
        if !altri.isEmpty {
            return rifiutaConProblemi(1, "Nel backup c'è già il risultato di un altro riordino («\(altri[0])»): un backup si "
                + "riordina una volta sola. Riprendi quello (stessa --destinazione) o annullalo (riordino annulla).")
        }
        if !inventario.segnapostoICloud.isEmpty {
            return rifiutaConProblemi(1, "Nel backup ci sono \(Testo.conta(inventario.segnapostoICloud.count, "file", "file")) "
                + "solo online (iCloud Drive): scaricali prima, oppure usa «riordino copia».")
        }
        // tutto sullo stesso disco: un file su un altro disco non si sposta con una rinomina
        if let b = volume.dispositivo {
            var fuori: [String] = []
            for e in inventario.elementi where e.archivio == nil && !e.percorso.isEmpty {
                var st = stat()
                if lstat(backup.appendingPathComponent(e.percorso).path, &st) == 0, UInt64(st.st_dev) != b { fuori.append(e.percorso) }
            }
            for a in inventario.archivi {
                var st = stat()
                if lstat(backup.appendingPathComponent(a.nome).path, &st) == 0, UInt64(st.st_dev) != b { fuori.append(a.nome) }
            }
            if !fuori.isEmpty {
                return rifiutaConProblemi(1, "«\(fuori[0])» è su un altro disco (montato dentro il backup): sul posto si sposta "
                    + "solo sullo stesso disco. Usa «riordino copia».")
            }
        }

        // 3. gli zip, il loro ordine e lo spazio
        let letto = ripresa == nil ? LetturaRegistro() : (LetturaRegistro.leggi(destinazione: dest) ?? LetturaRegistro())
        let info: InfoSulPosto
        if ripresa != nil {
            guard let dati = try? Data(contentsOf: dest.appendingPathComponent(Recinto.cartellaLavoro)
                    .appendingPathComponent(InfoSulPosto.nomeFile)),
                  let i = try? JSONDecoder().decode(InfoSulPosto.self, from: dati) else {
                return rifiutaConProblemi(1, "Non riesco a leggere «\(Recinto.cartellaLavoro)/\(InfoSulPosto.nomeFile)»: non riprendo.")
            }
            info = i
        } else {
            var zip: [String: UInt64] = [:]
            for a in inventario.archivi { zip[a.nome] = a.dimensioneSuDisco }
            info = InfoSulPosto(primaSuDisco: inventario.archivi.reduce(UInt64(0)) { $0 + $1.dimensioneSuDisco }
                + inventario.elementi.filter { $0.archivio == nil }.reduce(UInt64(0)) { $0 + $1.dimensione }, zip: zip)
        }
        var zips = ZipDelPiano.trova(piano: piano, inventario: inventario, info: info, lettura: letto, backup: backup)
        let compiti = zips.filter { !$0.tolto }.map { $0.compito(letto, piano) }
        let ordine = OrdineZip.ordina(compiti)
        for (i, n) in ordine.enumerated() { if let j = zips.firstIndex(where: { $0.nome == n }) { zips[j].ordine = i + 1 } }
        let picco = OrdineZip.picco(ordine, compiti)
        let necessario = OrdineZip.necessario(picco: picco, margine: opzioni.margine)
        let liberi = volume.liberi
        let basta: Bool? = liberi.map { l in necessario.map { l >= $0 } ?? false }
        let liberabili = zips.filter { !$0.tolto && $0.togliibile }.reduce(UInt64(0)) { $0 + $1.dimensione }
        var spazio = SpazioSulPosto(picco: picco, margine: opzioni.margine, necessario: necessario, liberi: liberi,
                                    basta: basta, liberabili: liberabili, spiegazione: "")
        spazio.spiegazione = "Svuotando gli zip uno alla volta, nell'ordine scelto per liberare spazio presto, al massimo "
            + "occupo \(Testo.byte(picco)) in più; con il 10 % e \(Testo.byte(opzioni.margine)) di margine servono "
            + (necessario.map { Testo.byte($0) } ?? "più byte di quanti ne esistano") + " liberi"
            + (liberi.map { ", sul disco ce ne sono \(Testo.byte($0))." } ?? ": non so quanti ce ne sono sul disco.")
            + (liberabili > 0 ? " Alla fine tolgo \(Testo.byte(liberabili)) di zip svuotati e verificati." : "")

        // 4. senza consenso: anteprima, non si tocca nulla
        guard let parola = opzioni.consenso else {
            return anteprima(piano: piano, backup: backup, dest: dest, zips: zips, spazio: spazio, letto: letto,
                             ripresa: ripresa != nil)
        }
        guard parola == Registro.parolaConsenso else {
            return rifiutaConProblemi(1, "Per lavorare sul backup serve la parola «\(Registro.parolaConsenso)», scritta così "
                + "(maiuscole comprese).")
        }
        guard liberi != nil else {
            return rifiutaConProblemi(1, "Non so quanto spazio libero c'è sul disco del backup: sul posto non comincio senza saperlo.")
        }
        guard basta == true else {
            var r = rifiutaConProblemi(5, "Lo spazio non basta. " + spazio.spiegazione)
            r.spazio = spazio
            r.zip = zips.map { $0.rapporto(anteprima: true) }.sorted { ($0.ordine ?? Int.max, $0.nome) < ($1.ordine ?? Int.max, $1.nome) }
            return r
        }

        // 5. da qui si tocca il backup, solo attraverso il Recinto
        let recinto: Recinto
        do {
            recinto = try Recinto(sulPosto: backup, destinazione: dest, crea: true)
        } catch {
            return rifiutaConProblemi(1, "Non posso lavorare in «\(dest.path)»: \(error).")
        }
        recinto.modoForzato = opzioni.modoRinomina
        recinto.interrompiDopoCollegamento = opzioni.interrompiDopoCollegamento
        let blocco: BloccoDestinazione
        do {
            blocco = try recinto.blocca()
        } catch ErroreRecinto.occupato {
            return rifiutaConProblemi(1, "Un altro riordino (o un annullamento) sta già lavorando su «\(dest.path)»: aspetta che finisca.")
        }
        return try withExtendedLifetime(blocco) {
            let ora = Esecutore.esecuzioneIniziata(destinazione: dest)
            if ripresa?.esecuzione != ora?.esecuzione {
                return rifiutaConProblemi(1, "La cartella «\(dest.path)» è cambiata mentre partivo: rilancia il comando.")
            }
            let giro = UUID().uuidString.lowercased()
            let registro: Registro
            let id: String
            let codificatore = JSONEncoder()
            codificatore.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
            if let ie = ripresa {
                id = ie.esecuzione
                let riletto = LetturaRegistro.leggi(destinazione: recinto.radice) ?? LetturaRegistro()
                if riletto.annullamenti > 0 { return rifiutaConProblemi(1, "Il riordino è stato annullato: non lo riprendo.") }
                registro = try Registro(recinto: recinto, letto: riletto)
                try registro.scrivi(RigaRegistro(t: registro.adesso(), fase: .ripresa, esecuzione: id, giro: giro), scarica: true)
            } else {
                id = UUID().uuidString.lowercased()
                try recinto.scriviDatoDiLavoro("piano.json", [UInt8](try codificatore.encode(piano)), sostituisci: true)
                try recinto.scriviDatoDiLavoro(InfoSulPosto.nomeFile, [UInt8](try codificatore.encode(info)), sostituisci: true)
                registro = try Registro(recinto: recinto, letto: LetturaRegistro())
                let ie = InfoEsecuzione(esecuzione: id, modalita: modalita, impronta: try ImprontaPiano.di(piano),
                                        sorgente: backup.path, opzioni: piano.opzioni, inizio: registro.adesso(),
                                        file: piano.file.count, viste: piano.viste.count)
                codificatore.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
                try recinto.scriviDatoDiLavoro(InfoEsecuzione.nomeFile, [UInt8](try codificatore.encode(ie)), sostituisci: false)
                try registro.scrivi(RigaRegistro(t: registro.adesso(), fase: .avvio, esecuzione: id, giro: giro), scarica: true)
            }
            // il consenso, sul disco PRIMA di toccare qualunque file del backup
            let consenso = try registro.registraConsenso(parola: parola, esecuzione: id, giro: giro)

            var oe = OpzioniEsecuzione(piano: opzioni.piano)
            oe.margine = opzioni.margine
            oe.interruzione = opzioni.interruzione
            oe.interruzionePosta = opzioni.interruzionePosta
            oe.pausa = opzioni.pausa
            oe.modoRinomina = opzioni.modoRinomina
            oe.tentaCloni = opzioni.tentaCloni ?? (volume.cloni == true)
            let lavoro = LavoroCopia(piano: piano, inventario: inventario, recinto: recinto, registro: registro,
                                     opzioni: oe, avanzamento: avanzamento)
            lavoro.confrontaOriginali = false
            lavoro.primaSuDisco = info.primaSuDisco
            lavoro.problemi = Esecutore.problemiDelBackup(piano)
            if !blocco.attivo {
                lavoro.problemi.append(Problema(gravita: .avviso, codice: "blocco-non-attivo", messaggio:
                    "Questo disco non sa bloccare la cartella: non lanciare due riordini insieme.", quanti: 1))
            }
            let sp = LavoroSulPosto(lavoro: lavoro, backup: backup, zips: zips, ordine: ordine, mancanti: mancanti,
                                    consenso: consenso, opzioni: opzioni)
            try sp.esegui()
            if !lavoro.fermataPerSpazio { lavoro.segnalaFase(.verifica) }
            let verifica = try lavoro.verifica()
            var r = sp.rapporto(verifica, esecuzione: id, ripresa: ripresa != nil, spazio: spazio, destinazioneNuova: !esisteDest)
            sp.salva(&r)
            return r
        }
    }

    /// Sul posto, alla ripresa: l'inventario di adesso, messo nell'ordine del piano salvato (voce `n` = elemento
    /// `n - 1`). Gli elementi che non ci sono più (file già spostati, zip già tolti) restano segnaposto, e i loro numeri
    /// tornano in `mancanti`: quei file non si leggono più dal backup.
    static func allinea(_ piano: Piano, _ inv: Inventario) -> (Inventario, Set<Int>) {
        var indice: [String: [Int]] = [:]
        for (i, e) in inv.elementi.enumerated() {
            let da = e.archivio.map { inv.archivi[$0].nome + "!" + e.percorso } ?? e.percorso
            indice[da, default: []].append(i)
        }
        var usati = Set<Int>()
        var elementi: [Elemento] = []
        var mancanti = Set<Int>()
        for v in piano.file {
            let trovato = indice[v.da]?.first { i in
                let e = inv.elementi[i]
                return !usati.contains(i) && e.dimensione == v.dim
                    && (e.crc == nil || v.crc == nil || String(format: "%08x", e.crc!) == v.crc)
            }
            if let i = trovato {
                usati.insert(i)
                elementi.append(inv.elementi[i])
            } else {
                mancanti.insert(v.n)
                elementi.append(Elemento(percorso: "", percorsoNFC: "", nfd: false, dimensione: UInt64.max, crc: nil,
                                         archivio: nil, voce: nil, recuperato: false))
            }
        }
        var a = inv
        a.elementi = elementi
        return (a, mancanti)
    }

    /// L'anteprima (senza consenso): cosa farei, quanto spazio serve e quanto se ne libera. Non tocca nulla.
    static func anteprima(piano: Piano, backup: URL, dest: URL, zips: [ZipDelPiano], spazio: SpazioSulPosto,
                          letto: LetturaRegistro, ripresa: Bool) -> RapportoSulPosto {
        func fatto(_ v: VocePiano) -> Bool {
            if let s = letto.stato(.file(v.n)), s.verificato != nil, s.errore == nil { return true }
            return false
        }
        var daSpostare = ContoFileByte()
        var daEstrarre = ContoFileByte()
        var doppioniSciolti = ContoFileByte()
        for v in piano.file {
            if v.azione == .copia, v.a != nil, !fatto(v) { daSpostare.aggiungi(v.dim) }
            if v.azione == .estrai, v.a != nil, !fatto(v) { daEstrarre.aggiungi(v.dim) }
            if v.destino == .doppione, !v.da.contains("!") { doppioniSciolti.aggiungi(v.dim) }
        }
        let basta = spazio.basta == true
        var r = RapportoSulPosto(backup: backup.path, destinazione: dest.path, stato: .anteprima, codice: basta ? 0 : 5,
                                 spiegazione: "")
        r.avvertenze = avvertenze(per: piano.riconoscimento.tipo)
        r.ripristino = ContestoSulPosto.nomeRipristino(per: piano.riconoscimento.tipo)
        r.ripresa = ripresa
        r.daSpostare = daSpostare
        r.daEstrarre = daEstrarre
        r.doppioniSciolti = doppioniSciolti
        r.zip = zips.map { $0.rapporto(anteprima: true) }.sorted { ($0.ordine ?? Int.max, $0.nome) < ($1.ordine ?? Int.max, $1.nome) }
        r.spazio = spazio
        r.problemi = Esecutore.problemiDelBackup(piano)
        let togliere = r.zip.filter { $0.esito == .daTogliere }
        r.spiegazione = "Anteprima: non ho toccato nulla. Con «--consenso \(Registro.parolaConsenso)» "
            + (ripresa ? "riprenderei il riordino: " : "")
            + "sposterei \(Testo.conta(daSpostare.file, "file sciolto", "file sciolti")) ed estrarrei "
            + "\(Testo.conta(daEstrarre.file, "file", "file")) dagli zip in «\(dest.path)»; poi toglierei "
            + "\(Testo.conta(togliere.count, "zip svuotato e verificato", "zip svuotati e verificati")), liberando "
            + "\(Testo.byte(spazio.liberabili)). Gli zip che restano sono elencati con il motivo."
            + (basta ? "" : " MA LO SPAZIO NON BASTA: " + spazio.spiegazione)
        return r
    }
}

// MARK: - gli zip del piano

/// Uno zip del backup, con i file del piano che contiene e quello che il registro ne sa.
struct ZipDelPiano {
    let nome: String
    /// Dimensione sul disco (all'inizio).
    let dimensione: UInt64
    /// I file del piano dentro lo zip (numeri), in ordine.
    var voci: [Int] = []
    /// Si può togliere quando è svuotato (nome di una parte del backup, integro, tutti i file leggibili); altrimenti il motivo.
    var togliibile = false
    var motivoResta: String?
    /// Gli altri zip che contengono il file tenuto di un suo doppione.
    var dipende: Set<String> = []
    /// Già tolto (in un giro precedente).
    var tolto = false
    var ordine: Int?
    /// In questo giro: tutti i suoi file sono stati fatti (o riprovati).
    var svuotato = false
    /// In questo giro: tolto, oppure tenuto con il motivo.
    var toltoOra = false
    var tenuto: String?

    /// Gli zip del backup (quelli di adesso più quelli già tolti), con i file del piano.
    static func trova(piano: Piano, inventario: Inventario, info: InfoSulPosto, lettura: LetturaRegistro,
                      backup: URL) -> [ZipDelPiano] {
        var perNome: [String: ZipDelPiano] = [:]
        for (nome, dimensione) in info.zip { perNome[nome] = ZipDelPiano(nome: nome, dimensione: dimensione) }
        var zipDi: [Int: String] = [:]
        // gli zip senza «.zip» in fondo (scaricamenti interrotti) si riconoscono dal loro nome intero
        let senzaZip = info.zip.keys.filter { Percorsi.estensione($0) != "zip" }.sorted()
        for v in piano.file {
            guard let nome = archivio(di: v.da, senzaZip: senzaZip) else { continue }
            perNome[nome, default: ZipDelPiano(nome: nome, dimensione: 0)].voci.append(v.n)
            zipDi[v.n] = nome
        }
        let schede = Dictionary(inventario.archivi.map { ($0.nome, $0) }, uniquingKeysWith: { a, _ in a })
        // uno zip si toglie solo se ha il nome di una parte del backup di questo tipo (gli altri sono documenti dell'utente)
        let apple = piano.riconoscimento.tipo == .iCloudFoto
        func eParte(_ nome: String) -> Bool {
            apple ? SequenzaParti.eNomeICloud(nome) || SequenzaParti.eNomeICloudWeb(nome) : SequenzaParti.eNomeTakeout(nome)
        }
        let fonte = apple ? "da Apple" : "da Google"
        var risultato: [ZipDelPiano] = []
        for (nome, var z) in perNome.sorted(by: { $0.key < $1.key }) {
            let stato = lettura.zip[nome]
            var c = stat()
            let presente = lstat(backup.appendingPathComponent(nome).path, &c) == 0
            if stato?.tolto == true || (stato?.togliInSospeso == true && !presente) { z.tolto = true }
            for n in z.voci {
                let v = piano.file[n - 1]
                if v.destino == .doppione, let k = v.doppioneDi, let altro = zipDi[k], altro != nome { z.dipende.insert(altro) }
            }
            if z.tolto {
                z.togliibile = true
            } else if Percorsi.estensione(nome) != "zip" {
                z.motivoResta = "il suo nome non finisce con «.zip» (di solito è uno scaricamento interrotto): i file che si leggono "
                    + "sono nel risultato, lui resta dov'è. Scaricalo di nuovo \(fonte)"
            } else if !eParte(Percorsi.nome(nome)) {
                z.motivoResta = "non ha il nome di una parte "
                    + (apple ? "di iCloud Foto («iCloud Photos Part 1 of 3.zip» o «iCloud Photos.zip»)" : "di Google Takeout")
                    + " (forse è un tuo documento): il suo contenuto è nel risultato, lo zip resta dov'è"
            } else if let s = schede[nome], s.stato != .integro {
                z.motivoResta = s.stato == .troncato
                    ? "è incompleto (si è interrotto durante lo scaricamento): i file recuperati sono nel risultato, lo zip "
                      + "resta. Scaricalo di nuovo \(fonte)"
                    : "non si legge: resta dov'è. Scaricalo di nuovo \(fonte)"
            } else if let s = schede[nome], s.vociCifrate > 0 || s.vociMetodoNonGestito > 0 {
                z.motivoResta = "contiene file che non posso leggere (password o compressione sconosciuta): resta dov'è"
            } else if schede[nome] == nil {
                z.motivoResta = "non lo trovo più nel backup"
            } else if z.voci.contains(where: { n in
                let v = piano.file[n - 1]
                return !(v.azione == .estrai && v.a != nil) && v.destino != .doppione
            }) {
                z.motivoResta = "contiene file che non vanno nel risultato: resta dov'è"
            } else {
                z.togliibile = true
            }
            risultato.append(z)
        }
        return risultato
    }

    /// Lo zip di un file del piano («<zip>!<percorso nello zip>»); nil per i file sciolti.
    static func archivio(di da: String, senzaZip: [String]) -> String? {
        if let nome = senzaZip.first(where: { da.hasPrefix($0 + "!") }) { return nome }
        guard let i = da.range(of: ".zip!", options: [.caseInsensitive]) else { return nil }
        return String(da[..<da.index(i.lowerBound, offsetBy: 4)])
    }

    /// Per l'ordine: byte ancora da estrarre e byte che si liberano.
    func compito(_ lettura: LetturaRegistro, _ piano: Piano) -> CompitoZip {
        let estrarre = voci.reduce(UInt64(0)) { somma, n in
            let v = piano.file[n - 1]
            guard v.azione == .estrai, v.a != nil else { return somma }
            if let s = lettura.stato(.file(n)), s.verificato != nil, s.errore == nil { return somma }
            return somma + v.dim
        }
        return CompitoZip(nome: nome, estrarre: estrarre, libera: togliibile && !tolto ? dimensione : 0, dipende: dipende)
    }

    func rapporto(anteprima: Bool) -> ZipSulPosto {
        let esito: EsitoZip
        var motivo: String? = nil
        if tolto && !toltoOra {
            esito = .giaTolto
        } else if toltoOra {
            esito = .tolto
        } else if let t = tenuto {
            esito = .resta
            motivo = t
        } else if !togliibile {
            esito = .resta
            motivo = motivoResta
        } else if anteprima {
            esito = .daTogliere
        } else {
            esito = .daFare
            motivo = "non ancora svuotato: si continua rilanciando"
        }
        return ZipSulPosto(nome: nome, dimensione: dimensione, file: voci.count, ordine: ordine, esito: esito,
                           motivo: motivo, controllato: tenuto != nil)
    }
}

// MARK: - il lavoro di un giro sul posto

final class LavoroSulPosto {
    let lavoro: LavoroCopia
    let backup: URL
    var zips: [ZipDelPiano]
    let ordine: [String]
    let mancanti: Set<Int>
    let consenso: ConsensoRegistrato
    let opzioni: OpzioniSulPosto
    var piano: Piano { lavoro.piano }
    var recinto: Recinto { lavoro.recinto }
    var registro: Registro { lavoro.registro }
    /// Zip che si è provato a togliere in questo giro (per le fermate di prova).
    private var zipProvati = 0
    /// Impronte rilette in questo giro nella destinazione (numero del file → SHA-256), per i controlli degli zip.
    private var riletti: [Int: String] = [:]
    private var fatti = 0
    private var byteFatti: UInt64 = 0
    private var totali = 0
    private var byteTotali: UInt64 = 0

    init(lavoro: LavoroCopia, backup: URL, zips: [ZipDelPiano], ordine: [String], mancanti: Set<Int>,
         consenso: ConsensoRegistrato, opzioni: OpzioniSulPosto) {
        self.lavoro = lavoro
        self.backup = backup
        self.zips = zips
        self.ordine = ordine
        self.mancanti = mancanti
        self.consenso = consenso
        self.opzioni = opzioni
    }

    func esegui() throws {
        let sciolti = piano.file.filter { $0.a != nil && $0.azione == .copia }
            .sorted { (LavoroCopia.rango($0), $0.n) < (LavoroCopia.rango($1), $1.n) }
        totali = sciolti.count + piano.file.filter { $0.a != nil && $0.azione == .estrai }.count
        byteTotali = piano.file.filter { $0.a != nil && $0.azione != .nessuna }.reduce(UInt64(0)) { $0 + $1.dim }

        // gli zip tolti in un giro interrotto subito dopo la rimozione (manca la riga «tolto»)
        for z in zips where z.tolto && registro.lettura.zip[z.nome]?.tolto != true {
            try registro.scrivi(RigaRegistro(t: registro.adesso(), fase: .tolto, azione: "zip", da: z.nome,
                                             motivo: "ripreso: lo zip era già stato tolto prima dell'interruzione"), scarica: true)
        }

        lavoro.segnala(Avanzamento(fileFatti: 0, fileTotali: totali, byteFatti: 0, byteTotali: byteTotali, ultimo: nil))
        // 1. i file sciolti: spostati con una rinomina esclusiva
        for v in sciolti {
            try opzioni.pausa.controlla()   // la pausa si guarda solo fra un file e l'altro
            try eseguiSposta(v)
            if lavoro.fermataPerSpazio { return }
            avanza(v)
        }

        // 2. gli zip, uno alla volta, nell'ordine scelto
        for nome in ordine {
            guard let i = zips.firstIndex(where: { $0.nome == nome }), !zips[i].tolto else { continue }
            let voci = zips[i].voci.map { piano.file[$0 - 1] }.filter { $0.azione == .estrai && $0.a != nil }
                .sorted { (LavoroCopia.rango($0), $0.n) < (LavoroCopia.rango($1), $1.n) }
            // lo spazio, ricontrollato prima di ogni zip (un altro programma può averlo occupato)
            let restanti = voci.reduce(UInt64(0)) { s, v in verificato(v.n) ? s : s + v.dim }
            if restanti > 0, let liberi = EsameDestinazione.volume(di: recinto.radice).liberi,
               liberi < restanti &+ opzioni.margine {
                lavoro.fermataPerSpazio = true
                lavoro.problemi.append(Problema(gravita: .grave, codice: "spazio-finito", messaggio:
                    "Prima di svuotare «\(nome)» lo spazio libero non bastava più (\(Testo.byte(liberi)) liberi, ne servono "
                    + "\(Testo.byte(restanti)) più il margine): mi sono fermato. Libera spazio e rilancia.", quanti: 1))
                return
            }
            for v in voci {
                try opzioni.pausa.controlla()   // a metà di uno zip va bene: lo zip resta finché non è tutto fatto
                if mancanti.contains(v.n) {
                    if !verificato(v.n) {
                        try lavoro.errore(.file(v.n), "il file non è più nello zip «\(nome)» (lo zip è cambiato o non c'è): "
                            + "non posso estrarlo")
                    }
                    continue
                }
                try lavoro.eseguiFile(v)
                if lavoro.fermataPerSpazio { return }
                avanza(v)
            }
            zips[i].svuotato = true
            try togliZip(definitivo: false)
        }
        try togliZip(definitivo: true)

        // 3. le viste (cloni sul Mac con APFS, sempre l'indice Viste.html)
        if !piano.viste.isEmpty { lavoro.segnalaFase(.viste) }
        for vista in piano.viste {
            try opzioni.pausa.controlla()
            lavoro.modiViste[vista.n] = try lavoro.eseguiVista(vista)
            if lavoro.fermataPerSpazio { return }
        }
        if !piano.viste.isEmpty { try lavoro.produciIndice() }
        if lavoro.fermataPerSpazio { return }
        try opzioni.pausa.controlla()
        // 4. la posta: indice, allegati e messaggi illeggibili, letti dalla mbox già nel risultato (passo 7)
        try lavoro.produciPosta()
    }

    private func avanza(_ v: VocePiano) {
        fatti += 1
        byteFatti += v.dim
        lavoro.segnala(Avanzamento(fileFatti: fatti, fileTotali: totali, byteFatti: byteFatti, byteTotali: byteTotali,
                                   ultimo: v.a))
    }

    private func verificato(_ n: Int) -> Bool {
        if let s = registro.lettura.stato(.file(n)), s.verificato != nil, s.errore == nil { return true }
        return false
    }

    // MARK: un file sciolto

    /// Sposta un file sciolto al suo posto nel risultato (rinomina esclusiva). Alla ripresa guarda il disco: il file
    /// può essere già arrivato (manca solo la verifica), avere due nomi (collegamento fatto, nome vecchio no), o non
    /// essere partito.
    func eseguiSposta(_ v: VocePiano) throws {
        guard let a = v.a else { return }
        let k = ChiaveOperazione.file(v.n)
        let s = registro.lettura.stato(k)
        if let s = s, s.verificato != nil, s.errore == nil { return }
        do {
            let arrivo = try Recinto.componenti(a)
            let partenza = try Recinto.componenti(v.da)
            let qui = try recinto.tipo(arrivo)
            let la = try recinto.tipo(partenza, lato: .backup)
            if let s = s, s.tentativi > 0 {
                switch (qui, la) {
                case (.file, .file):
                    // collegamento fatto, nome vecchio non ancora tolto: se sono lo stesso file, via il nome vecchio
                    guard try recinto.togliDoppioNome(nelBackup: partenza, nellaDestinazione: arrivo, togli: .backup) else {
                        try lavoro.errore(k, "nel risultato c'è già un file «\(a)» diverso da quello da spostare: non lo tocco")
                        return
                    }
                    try completaSposta(v, arrivo, s)
                    return
                case (.file, .nessuna):
                    try completaSposta(v, arrivo, s)
                    return
                case (.nessuna, .file):
                    break   // non era ancora partito: si rifà da capo
                case (.nessuna, .nessuna):
                    try lavoro.errore(k, "«\(v.da)» non è più nel backup e non è nel risultato: qualcuno l'ha spostato? Da controllare")
                    return
                default:
                    try lavoro.errore(k, "al posto di «\(a)» o di «\(v.da)» c'è una cartella o un collegamento: non lo tocco")
                    return
                }
            } else {
                guard qui == .nessuna else {
                    try lavoro.errore(k, "nel risultato c'è già qualcosa al posto di «\(a)»: non lo sovrascrivo")
                    return
                }
                guard case .file = la else {
                    try lavoro.errore(k, "«\(v.da)» non è più nel backup (o non è un file normale): non lo sposto")
                    return
                }
            }
            // l'impronta prima di spostarlo (e il file non deve cambiare mentre la si legge)
            let (impronta, identita) = try recinto.improntaEStato(partenza, lato: .backup)
            try LavoroCopia.controllaAttese(impronta, v)
            try lavoro.scrivi(k, .intento, azione: "sposta", da: v.da, a: a, dim: v.dim, crc: v.crc, sha256: impronta.sha256,
                              scarica: true)
            let interrompi = opzioni.interruzione.flatMap { $0.dopoFile == lavoro.scrittiInQuestoGiro.file ? $0.punto : nil }
            if interrompi == .aMetaFile { throw InterruzioneSimulata() }
            try recinto.sposta(daBackup: partenza, a: arrivo, identita: identita)
            if interrompi == .dopoIlNomeFinale { throw InterruzioneSimulata() }
            // una rinomina non tocca i dati: stesso file (disco, numero, dimensione, data) = stessa impronta
            try lavoro.scrivi(k, .fatto, sha256: impronta.sha256, scarica: false)
            try lavoro.scrivi(k, .verificato, sha256: impronta.sha256, scarica: true)
            lavoro.scrittiInQuestoGiro.aggiungi(v.dim)
        } catch let i as InterruzioneSimulata {
            throw i
        } catch {
            try lavoro.errore(k, error)
        }
    }

    /// Il file è già al suo posto nel risultato (giro interrotto): si rilegge e si confronta con l'impronta scritta
    /// nell'«intento» prima di spostarlo.
    private func completaSposta(_ v: VocePiano, _ arrivo: [String], _ s: StatoOperazione) throws {
        let k = ChiaveOperazione.file(v.n)
        guard let attesa = s.fatto ?? s.impronta else {
            try lavoro.errore(k, "il registro non ha l'impronta di «\(v.da)»: non so se il file nel risultato è il suo")
            return
        }
        let riletto = try recinto.impronta(arrivo)
        guard riletto.sha256 == attesa, (try? LavoroCopia.controllaAttese(riletto, v)) != nil else {
            try lavoro.errore(k, "il file «\(v.a!)» nel risultato non è quello spostato dal programma: non lo tocco")
            return
        }
        if s.fatto == nil {
            try lavoro.scrivi(k, .fatto, sha256: riletto.sha256,
                              motivo: "ripreso: il file era già stato spostato prima dell'interruzione", scarica: false)
        }
        try lavoro.scrivi(k, .verificato, sha256: riletto.sha256, scarica: true)
        lavoro.scrittiInQuestoGiro.aggiungi(v.dim)
    }

    // MARK: gli zip svuotati

    /// Prova a togliere gli zip svuotati. Uno zip aspetta finché lo zip del file tenuto per un suo doppione non è
    /// svuotato; con `definitivo` (alla fine) non si aspetta più: se non si può togliere resta, con il motivo.
    func togliZip(definitivo: Bool) throws {
        for i in zips.indices where zips[i].togliibile && !zips[i].tolto && !zips[i].toltoOra && zips[i].tenuto == nil {
            let z = zips[i]
            if !z.svuotato { continue }
            if !definitivo {
                let aspetta = z.dipende.contains { d in zips.first { $0.nome == d }.map { !$0.tolto && !$0.svuotato } ?? false }
                if aspetta { continue }
            }
            if opzioni.fermaPrimaDelloZip == zipProvati { throw InterruzioneSimulata() }
            let interrompi = opzioni.fermaDopoLoZip == zipProvati
            zipProvati += 1
            do {
                try recinto.togliZipSvuotato(try Recinto.componenti(z.nome), consenso: consenso, registro: registro,
                                             controlla: { try self.controllaZip(z) }, interrompi: interrompi)
                zips[i].toltoOra = true
                zips[i].tolto = true
            } catch let e as InterruzioneSimulata {
                throw e
            } catch {
                let motivo = (error as? NonTolto)?.description ?? "errore: \(error)"
                try registro.scrivi(RigaRegistro(t: registro.adesso(), fase: .tenuto, azione: "zip", da: z.nome,
                                                 motivo: motivo), scarica: true)
                zips[i].tenuto = motivo
            }
        }
    }

    /// I controlli prima di togliere uno zip (lanciano `NonTolto` con il motivo):
    ///  1. l'elenco dello zip, riletto adesso dal disco, è esattamente quello del piano (stessi nomi, dimensioni, CRC);
    ///  2. ogni file estratto è nel registro come verificato e, riletto adesso nella destinazione, ha la stessa
    ///     impronta SHA-256, la dimensione e il CRC dello zip;
    ///  3. ogni doppione: il file tenuto è nel risultato, verificato, e riletto adesso ha la stessa impronta del doppione.
    func controllaZip(_ z: ZipDelPiano) throws {
        let voci = z.voci.map { piano.file[$0 - 1] }
        // 1. l'elenco, riletto adesso
        let indice: IndiceZip
        do {
            indice = try LettoreZip(url: backup.appendingPathComponent(z.nome)).leggiIndice()
        } catch {
            throw NonTolto("non riesco a rileggere l'elenco di «\(z.nome)» (\(error)): non lo tolgo")
        }
        func chiave(_ nome: String, _ dim: UInt64, _ crc: String?) -> String { "\(nome)\u{0}\(dim)\u{0}\(crc ?? "-")" }
        var nelloZip: [String: Int] = [:]
        for v in indice.voci where !v.eCartella { nelloZip[chiave(v.nome, v.dimensione, String(format: "%08x", v.crc)), default: 0] += 1 }
        var nelPiano: [String: Int] = [:]
        for v in voci { nelPiano[chiave(String(v.da.dropFirst(z.nome.count + 1)), v.dim, v.crc), default: 0] += 1 }
        guard nelloZip == nelPiano else {
            throw NonTolto("l'elenco di «\(z.nome)», riletto adesso, non è quello del piano (\(indice.voci.filter { !$0.eCartella }.count) "
                + "file nello zip, \(voci.count) nel piano): non lo tolgo")
        }
        // 2. e 3. ogni file, riletto nella destinazione
        for v in voci {
            if v.azione == .estrai, v.a != nil {
                let sha = try riletto(v)
                guard sha == registro.lettura.stato(.file(v.n))?.verificato else {
                    throw NonTolto("«\(v.a!)» nel risultato non è quello estratto e verificato: «\(z.nome)» resta")
                }
            } else if v.destino == .doppione, let k = v.doppioneDi, k >= 1, k <= piano.file.count {
                let tenuto = piano.file[k - 1]
                guard tenuto.a != nil else {
                    throw NonTolto("il file tenuto per il doppione «\(v.da)» non ha un posto nel risultato: «\(z.nome)» resta")
                }
                let sha = try riletto(tenuto)
                guard sha == registro.lettura.stato(.file(k))?.verificato, tenuto.dim == v.dim,
                      v.sha256 == nil || v.sha256 == sha else {
                    throw NonTolto("il file tenuto per il doppione «\(v.da)» non è nel risultato uguale al doppione: «\(z.nome)» resta")
                }
            } else {
                throw NonTolto("«\(v.da)» non è nel risultato: «\(z.nome)» resta")
            }
        }
    }

    /// Rilegge (una volta per giro) un file del risultato e ne controlla dimensione, CRC e impronta del piano.
    private func riletto(_ v: VocePiano) throws -> String {
        if let s = riletti[v.n] { return s }
        guard let s = registro.lettura.stato(.file(v.n)), s.verificato != nil, s.errore == nil else {
            throw NonTolto("«\(v.a ?? v.da)» non è ancora nel risultato, verificato")
        }
        let i: ImprontaFile
        do {
            i = try recinto.impronta(try Recinto.componenti(v.a!))
            try LavoroCopia.controllaAttese(i, v)
        } catch {
            throw NonTolto("«\(v.a!)», riletto adesso nel risultato, non torna (\(error))")
        }
        riletti[v.n] = i.sha256
        return i.sha256
    }

    // MARK: rapporto

    func rapporto(_ v: Verifica, esecuzione: String, ripresa: Bool, spazio: SpazioSulPosto,
                  destinazioneNuova: Bool) -> RapportoSulPosto {
        let c = v.conti
        let daControllare = c.perEsito[EsitoFile.daControllare.rawValue]?.file ?? 0
        let nonFatti = c.perEsito[EsitoFile.nonFatto.rawValue]?.file ?? 0
        let zipRapporto = zips.map { $0.rapporto(anteprima: false) }
            .sorted { ($0.ordine ?? Int.max, $0.nome) < ($1.ordine ?? Int.max, $1.nome) }
        let tenuti = zipRapporto.filter { $0.controllato }.count
        let daFare = zipRapporto.filter { $0.esito == .daFare }.count
        let postaMale = v.posta?.prodottiDaControllare.count ?? 0
        var spostati = ContoFileByte()
        var estratti = ContoFileByte()
        for e in v.file where e.esito == .scritto {
            if registro.lettura.stato(.file(e.n))?.azione == "sposta" { spostati.aggiungi(e.dim) } else { estratti.aggiungi(e.dim) }
        }
        var zipTolti = ContoFileByte()
        for z in zipRapporto where z.esito == .tolto || z.esito == .giaTolto { zipTolti.aggiungi(z.dimensione) }
        let stato: StatoSulPosto
        let codice: Int32
        var spiegazione: String
        if lavoro.fermataPerSpazio {
            stato = .fermato
            codice = 5
            spiegazione = "Mi sono fermato: lo spazio sul disco è finito (o non bastava più per lo zip successivo). Libera "
                + "spazio e rilancia lo stesso comando con --consenso \(Registro.parolaConsenso): riprendo da dove ero rimasto."
        } else if !c.tornano {
            stato = .daControllare
            codice = 1
            spiegazione = "I conti NON tornano: qualche file non ha un destino o non è quello giusto. È un errore del programma: "
                + "non accettare il risultato. Nessuno zip con file non verificati è stato tolto."
        } else if daControllare > 0 || nonFatti > 0 || c.visteDaControllare > 0 || tenuti > 0 || daFare > 0 || postaMale > 0 {
            stato = .daControllare
            codice = 7
            var parti: [String] = []
            if daControllare + nonFatti > 0 { parti.append(Testo.conta(daControllare + nonFatti, "file è", "file sono") + " da controllare") }
            if tenuti > 0 { parti.append(Testo.conta(tenuti, "zip non si è potuto togliere", "zip non si sono potuti togliere")) }
            if c.visteDaControllare > 0 { parti.append(Testo.conta(c.visteDaControllare, "vista è", "viste sono") + " da controllare") }
            if daFare > 0 { parti.append(Testo.conta(daFare, "zip è", "zip sono") + " ancora da svuotare") }
            if postaMale > 0 {
                parti.append(Testo.conta(postaMale, "file della posta (indice o allegati) è", "file della posta (indice o allegati) sono")
                             + " da controllare")
            }
            spiegazione = "Riordino finito, ma " + Testo.elenco(parti) + ": guarda l'elenco con il motivo. Nessun file è "
                + "andato perso: ogni zip che contiene un file da controllare è ancora al suo posto. Rilanciando lo stesso "
                + "comando (con --consenso \(Registro.parolaConsenso)) riprovo solo quelli."
        } else {
            stato = .completo
            codice = 0
            spiegazione = "Riordino finito: \(Testo.conta(spostati.file, "file spostato", "file spostati")) e "
                + "\(Testo.conta(estratti.file, "file estratto", "file estratti")) dagli zip, tutti verificati, in «\(recinto.radice.path)»"
                + ((v.posta?.prodotti.file ?? 0) > 0
                    ? " (più " + Testo.conta(v.posta!.prodotti.file, "file della posta", "file della posta") + ": indice e allegati)" : "")
                + (zipTolti.file > 0 ? "; \(Testo.conta(zipTolti.file, "zip svuotato è stato tolto", "zip svuotati sono stati tolti")) "
                    + "(\(Testo.byte(zipTolti.byte)) liberati)" : "") + "."
                + (zipRapporto.contains { $0.esito == .resta } ? " Gli zip rimasti sono elencati con il motivo." : "")
                + " Per tornare a com'era prima: riordino annulla --destinazione «\(recinto.radice.path)»."
        }
        var r = RapportoSulPosto(backup: backup.path, destinazione: recinto.radice.path, stato: stato, codice: codice,
                                 spiegazione: spiegazione)
        r.avvertenze = SulPosto.avvertenze(per: piano.riconoscimento.tipo)
        r.ripristino = ContestoSulPosto.nomeRipristino(per: piano.riconoscimento.tipo)
        r.esecuzione = esecuzione
        r.consenso = true
        r.ripresa = ripresa
        r.giri = registro.lettura.righe.filter { $0.fase == .avvio || $0.fase == .ripresa }.count
        r.rinomina = recinto.modoUsato?.rawValue
        r.indiceViste = lavoro.indiceScritto ? NomiRisultato.indiceViste : nil
        r.posta = v.posta
        r.fattiInQuestoGiro = lavoro.scrittiInQuestoGiro
        r.spostati = spostati
        r.estratti = estratti
        r.zipTolti = zipTolti
        r.doppioniSciolti = piano.file.filter { $0.destino == .doppione && !$0.da.contains("!") }
            .reduce(into: ContoFileByte()) { $0.aggiungi($1.dim) }
        r.file = v.file
        r.viste = v.viste
        r.conti = c
        r.zip = zipRapporto
        r.spazio = spazio
        r.fileEstranei = v.estranei
        r.temporaneiRimasti = v.temporanei
        r.nomiCambiati = VoceSpiegata.nomiCambiati(piano)
        r.messiDaParte = VoceSpiegata.messiDaParte(piano)
        r.problemi = lavoro.problemi + TestoPosta.problemi(v.posta)
        if !v.estranei.isEmpty {
            r.problemi.append(Problema(gravita: .avviso, codice: "file-estranei", messaggio:
                "Nel risultato ci sono \(Testo.conta(v.estranei.count, "file", "file")) che non vengono dal piano: non li ho toccati.",
                quanti: v.estranei.count, esempi: Array(v.estranei.prefix(5))))
        }
        r.righeRegistro = registro.lettura.righe.count
        r.righeIlleggibili = registro.lettura.illeggibili
        _ = destinazioneNuova
        return r
    }

    /// Scrive la pagina «RAPPORTO.html», il rapporto in `.riordino/` (JSON e parole) e la riga «fine» nel registro.
    func salva(_ r: inout RapportoSulPosto) {
        // la pagina per prima: se non si scrive, il perché finisce anche nel rapporto salvato
        if let problema = RapportoHTML.salvaPagina(RapportoHTML.html(r, accettato: nil), recinto) {
            r.problemi.append(problema)
        }
        do {
            let c = JSONEncoder()
            c.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            try recinto.scriviDatoDiLavoro("rapporto.json", [UInt8](try c.encode(r)), sostituisci: true)
            try recinto.scriviDatoDiLavoro("rapporto.txt", Array(TestoSulPosto.testo(r).utf8), sostituisci: true)
            try registro.scrivi(RigaRegistro(t: registro.adesso(), fase: .fine, motivo: r.stato.rawValue), scarica: true)
        } catch {
            r.problemi.append(Problema(gravita: .avviso, codice: "rapporto-non-salvato", messaggio:
                "Non sono riuscito a salvare il rapporto in .riordino: \(error)", quanti: 1))
        }
    }
}
