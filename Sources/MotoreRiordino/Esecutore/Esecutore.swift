// Esecutore.swift
// L'ESECUTORE in modalità «copia nuova» (spec § 9.1, § 10): rifà il piano, controlla la destinazione e lo spazio,
// poi scrive ogni file del piano nella destinazione leggendo dal backup (zip o file sciolti, sempre a pezzi:
// mai un file intero in memoria). Il backup si legge soltanto: tutto quello che si scrive passa dal Recinto,
// che accetta solo percorsi DENTRO la destinazione.
//
// Per ogni file (spec § 9.5): riga «intento» nel registro (portata sul disco), temporaneo «.riordino-parte-f<n>»
// nella stessa cartella con SHA-256 calcolata mentre si scrive, controllo di dimensione, CRC dello zip e impronta
// prima di dargli il nome, data di modifica originale, scarico sul disco, rinomina esclusiva (mai sopra un altro
// file), riga «fatto», rilettura, riga «verificato». Un errore su un file finisce nel registro con il motivo e il
// lavoro continua con gli altri (§ 10); il disco pieno ferma tutto (si riprende rilanciando).
//
// CLONI: se il backup è sullo stesso volume APFS della destinazione, i file sciolti si clonano invece di copiarli
// (stessi passi, stesso registro: la riga «fatto» ha `azione` «clona») e non contano nello spazio che serve. Se un
// clone non si può fare si copia, ricontrollando prima lo spazio.
//
// RIPRESA: rilanciando la stessa copia sulla stessa destinazione si riparte dal registro. I file «verificati» non si
// riscrivono; un «intento» senza «fatto» si guarda sul disco: il temporaneo (nostro) si toglie e il file si rifà, a
// meno che il nome finale ci sia già con il contenuto giusto (interruzione dopo la rinomina), e allora si verifica.
// Un file che c'è già e non l'ha scritto il programma NON si tocca mai: va fra quelli da controllare.
//
// Ordine (§ 10): prima i file di dati delle foto (piccoli), poi gli altri, poi foto e video, per ultima la posta.
// Dopo i file: le viste (cloni sul Mac con APFS, altrimenti solo l'indice «Viste.html», che si scrive sempre),
// la verifica finale (si rilegge tutto, § 11) e il rapporto in `.riordino/`.

import Foundation
#if canImport(Glibc)
import Glibc
#elseif canImport(Darwin)
import Darwin
#endif

/// Solo per le prove (e per `riordino copia --prova`): ferma la copia come se mancasse la corrente.
public struct Interruzione: Sendable, Equatable {
    public enum Punto: Sendable, Equatable {
        /// A metà di un file: resta il temporaneo mezzo scritto e la riga «intento» senza «fatto».
        case aMetaFile
        /// Subito dopo aver dato al file il nome finale, prima della riga «fatto».
        case dopoIlNomeFinale
    }

    /// Quanti file scrivere per intero in questo giro prima di fermarsi sul successivo.
    public let dopoFile: Int
    public let punto: Punto

    public init(dopoFile: Int, punto: Punto = .aMetaFile) {
        self.dopoFile = dopoFile
        self.punto = punto
    }
}

public struct OpzioniEsecuzione: Sendable {
    /// Le opzioni del piano; `destinazione` è obbligatoria.
    public var piano: OpzioniPiano
    /// Spazio libero da lasciare sul disco oltre ai byte da scrivere (§ 9.4: 2 GB).
    public var margine: UInt64 = Pianificatore.margineDiLavoro
    public var interruzione: Interruzione?
    /// Solo per le prove: ferma la copia durante i file della posta (indice, allegati, Da controllare.mbox), contati
    /// in questo giro come i file del piano.
    public var interruzionePosta: Interruzione?
    /// La pausa chiesta dall'interfaccia (spec § 10): si guarda fra un file e l'altro; se è accesa il lavoro si ferma
    /// con `PausaRichiesta` e si riprende rilanciando la stessa copia.
    public var pausa: RichiestaPausa?
    /// Solo per le prove: obbliga un modo di rinomina.
    var modoRinomina: ModoRinomina?
    /// Solo per le prove: prova i cloni anche dove il piano dice che il disco non li sa fare (per provare il ripiego).
    var tentaCloni: Bool?
    /// Solo per le prove: lo spazio libero che si trova quando si copia un file che doveva essere un clone.
    var liberiDiProva: UInt64?

    public init(piano: OpzioniPiano) {
        self.piano = piano
    }
}

/// Che cosa sta facendo un lavoro lungo, per la scritta sotto la barra (spec § 10).
public enum FaseAvanzamento: String, Sendable, Equatable {
    /// I file del piano (estratti, copiati o spostati); sull'annullamento, i file tolti o rimessi.
    case file
    /// Le viste: album, documenti per tipo, Viste.html.
    case viste
    /// La posta: indice e allegati (passo 7). Una casella grande si legge tutta: può volerci un po'.
    case posta
    /// La verifica finale: si rilegge ogni file scritto (spec § 11).
    case verifica
}

/// A che punto è la copia (per la barra di avanzamento, § 10).
public struct Avanzamento: Sendable {
    public let fileFatti: Int
    public let fileTotali: Int
    public let byteFatti: UInt64
    public let byteTotali: UInt64
    /// Il file appena fatto (percorso nel risultato).
    public let ultimo: String?
    /// Che cosa si sta facendo: dopo i file vengono le viste, la posta e la verifica, che non hanno un conto per file.
    public var fase: FaseAvanzamento = .file

    public init(fileFatti: Int, fileTotali: Int, byteFatti: UInt64, byteTotali: UInt64, ultimo: String?,
                fase: FaseAvanzamento = .file) {
        self.fileFatti = fileFatti
        self.fileTotali = fileTotali
        self.byteFatti = byteFatti
        self.byteTotali = byteTotali
        self.ultimo = ultimo
        self.fase = fase
    }
}

/// `.riordino/esecuzione.json`: chi ha cominciato questa copia e con quale piano. Si scrive una volta sola.
public struct InfoEsecuzione: Codable, Sendable {
    public static let nomeFile = "esecuzione.json"

    public var versione = 1
    /// Identità dell'esecuzione (UUID).
    public let esecuzione: String
    public let modalita: String
    /// Impronta del piano (vedi `ImprontaPiano`): per riprendere, il piano rifatto deve avere la stessa.
    public let impronta: String
    public let sorgente: String
    public let opzioni: OpzioniRegistrate
    /// Ora di inizio, UTC.
    public let inizio: String
    public let file: Int
    public let viste: Int
}

/// L'impronta di un piano: SHA-256 del JSON (chiavi in ordine) di opzioni, file e viste. Due piani con la stessa
/// impronta scrivono gli stessi file negli stessi posti. Non entrano il percorso assoluto del backup, la destinazione
/// e lo spazio libero (cambiano senza cambiare il lavoro).
enum ImprontaPiano {
    private struct Contenuto: Encodable {
        let versione: Int
        let opzioni: OpzioniRegistrate
        let file: [VocePiano]
        let viste: [Vista]
    }

    static func di(_ p: Piano) throws -> String {
        let c = JSONEncoder()
        c.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let dati = try c.encode(Contenuto(versione: p.versione, opzioni: p.opzioni, file: p.file, viste: p.viste))
        var sha = SHA256()
        sha.aggiungi([UInt8](dati))
        return SHA256.esadecimale(impronta: sha.fine())
    }
}

/// Un controllo che non torna (dimensione, CRC, impronta).
struct NonCorrisponde: Error, CustomStringConvertible {
    let description: String
}

public enum Esecutore {
    public static let modalita = "copia-nuova"

    /// La copia cominciata in questa destinazione, se c'è (`.riordino/esecuzione.json`). Solo lettura.
    public static func esecuzioneIniziata(destinazione: URL) -> InfoEsecuzione? {
        let url = EsameDestinazione.risolvi(destinazione).appendingPathComponent(Recinto.cartellaLavoro)
            .appendingPathComponent(InfoEsecuzione.nomeFile)
        guard let dati = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(InfoEsecuzione.self, from: dati)
    }

    /// Perché una copia annullata non si riprende.
    static func annullata(_ dest: URL) -> String {
        "La copia in «\(dest.path)» è stata annullata (riordino annulla): non la riprendo. Per rifarla scegli un'altra "
            + "cartella; in questa restano solo il registro e i rapporti, in \(Recinto.cartellaLavoro)/."
    }

    /// Esegue la copia nuova del backup in `opzioni.piano.destinazione` (o riprende quella cominciata lì).
    /// Se la copia non può cominciare restituisce un rapporto «rifiutata» senza aver scritto nulla.
    /// Lancia `InterruzioneSimulata` solo se le opzioni lo chiedono (prove).
    public static func copia(cartella: URL, opzioni: OpzioniEsecuzione,
                             avanzamento: ((Avanzamento) -> Void)? = nil) throws -> RapportoCopia {
        guard let destinazione = opzioni.piano.destinazione else {
            return RapportoCopia(sorgente: cartella.path, destinazione: "", stato: .rifiutata, codice: 1,
                                 spiegazione: "Indica la cartella dove mettere il risultato (--destinazione).")
        }
        let (piano, inventario) = try Pianificatore.pianificaConInventario(cartella: cartella, opzioni: opzioni.piano)
        let dest = EsameDestinazione.risolvi(destinazione)
        func rifiuta(_ codice: Int32, _ spiegazione: String) -> RapportoCopia {
            var r = RapportoCopia(sorgente: piano.sorgente, destinazione: dest.path, stato: .rifiutata, codice: codice,
                                  spiegazione: spiegazione + " Non ho scritto nulla.")
            r.problemi = problemiDelBackup(piano)
            return r
        }

        // 1. il backup si può riordinare?
        // Google Takeout e le copie di iCloud Foto (passo 8) sì; mista 2; vuota, sconosciuta o libreria di Foto 3
        if !Pianificatore.siRiordina(piano.riconoscimento) {
            return rifiuta(piano.riconoscimento.tipo == .misto ? 2 : 3, piano.spiegazione)
        }
        guard piano.pronto, piano.conti.tornano else {
            return rifiuta(1, "I conti del piano non tornano: qualche file non ha un destino. È un errore del programma.")
        }

        // 2. la destinazione va bene? (solo lettura)
        guard let info = piano.destinazione else { return rifiuta(1, "Non riesco a esaminare la destinazione.") }
        if info.dentroIlBackup || info.contieneIlBackup {
            return rifiuta(1, "La destinazione «\(dest.path)» è dentro il backup, o lo contiene: scegli una cartella fuori dal backup.")
        }
        if info.esiste && !info.eCartella { return rifiuta(1, "«\(dest.path)» è un file, non una cartella.") }
        if info.scrivibile == false { return rifiuta(1, "Nella cartella «\(dest.path)» non si può scrivere.") }
        let impronta = try ImprontaPiano.di(piano)
        let prima = esamina(dest, esiste: info.esiste)
        var ripresa: InfoEsecuzione?
        switch prima {
        case .nuova: break
        case .altro(let perche): return rifiuta(1, perche)
        case .ripresa(let ie):
            guard ie.impronta == impronta, ie.modalita == modalita else {
                return rifiuta(1, "In «\(dest.path)» c'è già una copia cominciata con un piano diverso: il backup è cambiato, "
                    + "oppure le opzioni (schema delle foto, fuso orario, nomi compatibili) non sono le stesse. Per riprenderla "
                    + "rilancia senza indicare le opzioni (uso quelle registrate); altrimenti scegli un'altra cartella.")
            }
            // una copia annullata (`riordino annulla`) non si riprende: si rifà in un'altra cartella
            if (LetturaRegistro.leggi(destinazione: dest)?.annullamenti ?? 0) > 0 { return rifiuta(1, annullata(dest)) }
            ripresa = ie
        }

        // 3. lo spazio basta per quello che resta da scrivere? (§ 9.4)
        let letto = ripresa == nil ? LetturaRegistro() : (LetturaRegistro.leggi(destinazione: dest) ?? LetturaRegistro())
        let conCloni = clonaFileSciolti(info, tentaCloni: opzioni.tentaCloni)
        let restanti = byteDaScrivere(piano.file, letto: letto, conCloni: conCloni)
        if let liberi = info.liberi, !spazioBasta(liberi: liberi, daScrivere: restanti, margine: opzioni.margine) {
            return rifiuta(5, "Lo spazio non basta: servono \(Testo.byte(restanti)) da scrivere più \(Testo.byte(opzioni.margine)) "
                + "di margine, sul disco ce ne sono liberi \(Testo.byte(liberi)).")
        }

        // 4. da qui si scrive, solo attraverso il Recinto
        let recinto = try Recinto(destinazione: dest, sorgente: inventario.cartella, crea: true)
        recinto.modoForzato = opzioni.modoRinomina
        let blocco: BloccoDestinazione
        do {
            blocco = try recinto.blocca()
        } catch ErroreRecinto.occupato {
            return rifiuta(1, "Un'altra copia (o un annullamento) sta già lavorando su «\(dest.path)»: aspetta che finisca.")
        }
        return try withExtendedLifetime(blocco) {
            // ricontrollo con il blocco preso: nessun altro può aver cominciato nel frattempo
            let ora = esecuzioneIniziata(destinazione: dest)
            if ripresa?.esecuzione != ora?.esecuzione {
                return rifiuta(1, "La cartella «\(dest.path)» è cambiata mentre partivo: rilancia il comando.")
            }
            var problemi: [Problema] = []
            if !blocco.attivo {
                problemi.append(Problema(gravita: .avviso, codice: "blocco-non-attivo", messaggio:
                    "Questo disco non sa bloccare la cartella: non lanciare due copie insieme sulla stessa destinazione.", quanti: 1))
            }
            if info.liberi == nil {
                problemi.append(Problema(gravita: .avviso, codice: "spazio-sconosciuto", messaggio:
                    "Non so quanto spazio libero c'è sulla destinazione: se il disco si riempie mi fermo, e si riprende rilanciando.",
                    quanti: 1))
            }
            let registro: Registro
            let id: String
            if let ie = ripresa {
                id = ie.esecuzione
                let riletto = LetturaRegistro.leggi(destinazione: recinto.radice) ?? LetturaRegistro()
                // ricontrollo con il blocco preso: un annullamento può essere finito nel frattempo
                if riletto.annullamenti > 0 { return rifiuta(1, annullata(dest)) }
                registro = try Registro(recinto: recinto, letto: riletto)
                try registro.scrivi(RigaRegistro(t: registro.adesso(), fase: .ripresa, esecuzione: id), scarica: true)
            } else {
                id = UUID().uuidString.lowercased()
                let codificatore = JSONEncoder()
                codificatore.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
                try recinto.scriviDatoDiLavoro("piano.json", [UInt8](try codificatore.encode(piano)), sostituisci: true)
                registro = try Registro(recinto: recinto, letto: LetturaRegistro())
                let ie = InfoEsecuzione(esecuzione: id, modalita: modalita, impronta: impronta, sorgente: piano.sorgente,
                                        opzioni: piano.opzioni, inizio: registro.adesso(), file: piano.file.count,
                                        viste: piano.viste.count)
                codificatore.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
                try recinto.scriviDatoDiLavoro(InfoEsecuzione.nomeFile, [UInt8](try codificatore.encode(ie)), sostituisci: false)
                try registro.scrivi(RigaRegistro(t: registro.adesso(), fase: .avvio, esecuzione: id), scarica: true)
            }

            let lavoro = LavoroCopia(piano: piano, inventario: inventario, recinto: recinto, registro: registro,
                                     opzioni: opzioni, avanzamento: avanzamento)
            lavoro.problemi = problemiDelBackup(piano) + problemi
            try lavoro.esegui()
            if !lavoro.fermataPerSpazio { lavoro.segnalaFase(.verifica) }
            let verifica = try lavoro.verifica()
            var r = lavoro.rapporto(verifica, esecuzione: id, ripresa: ripresa != nil)
            lavoro.salva(&r)
            return r
        }
    }

    // MARK: - spazio e cloni

    /// I file sciolti si possono clonare? Sì se il backup è sullo stesso volume e il disco sa fare i cloni (le stesse
    /// condizioni di `Spazio.necessarioConCloni` nel piano).
    static func clonaFileSciolti(_ d: InfoDestinazione?, tentaCloni: Bool?) -> Bool {
        tentaCloni ?? (d?.stessoVolume == true && d?.cloni == true)
    }

    /// I byte ancora da scrivere: quelli dei file non già verificati. Un clone non occupa spazio, quindi con i cloni
    /// contano solo i file da estrarre dagli zip.
    static func byteDaScrivere(_ file: [VocePiano], letto: LetturaRegistro, conCloni: Bool) -> UInt64 {
        file.reduce(UInt64(0)) { somma, v in
            guard v.a != nil, v.azione != .nessuna, !(conCloni && v.azione == .copia) else { return somma }
            if let s = letto.stato(.file(v.n)), s.verificato != nil, s.errore == nil { return somma }
            return somma + v.dim
        }
    }

    /// Ci stanno i byte da scrivere più il margine?
    static func spazioBasta(liberi: UInt64, daScrivere: UInt64, margine: UInt64) -> Bool {
        let (necessario, troppo) = daScrivere.addingReportingOverflow(margine)
        return !troppo && liberi >= necessario
    }

    /// Gli avvisi del piano che riguardano il backup (parti mancanti, zip incompleti, file illeggibili…), da ripetere
    /// nel rapporto. Quelli sulla destinazione e sullo spazio li rifà l'Esecutore, con i conti di questo giro.
    static func problemiDelBackup(_ piano: Piano) -> [Problema] {
        piano.problemi.filter { p in
            p.gravita != .info && !p.codice.hasPrefix("destinazione-") && p.codice != "backup-nella-destinazione"
                && p.codice != "spazio-insufficiente"
        }
    }

    // MARK: - stato della destinazione

    enum StatoDestinazione {
        /// Non c'è, è vuota, o ha solo i resti di un avvio interrotto prima di cominciare.
        case nuova
        case ripresa(InfoEsecuzione)
        /// Non si può usare: il perché.
        case altro(String)
    }

    /// Guarda la destinazione SOLO LEGGENDO: vuota? una copia nostra da riprendere? altro?
    static func esamina(_ dest: URL, esiste: Bool) -> StatoDestinazione {
        guard esiste else { return .nuova }
        let fm = FileManager.default
        guard let voci = try? fm.contentsOfDirectory(atPath: dest.path) else {
            return .altro("Non riesco a leggere la cartella «\(dest.path)».")
        }
        if let ie = esecuzioneIniziata(destinazione: dest) { return .ripresa(ie) }
        let lavoro = dest.appendingPathComponent(Recinto.cartellaLavoro)
        if fm.fileExists(atPath: lavoro.appendingPathComponent(InfoEsecuzione.nomeFile).path) {
            return .altro("In «\(dest.path)» c'è una copia cominciata che non riesco a leggere (.riordino/\(InfoEsecuzione.nomeFile)).")
        }
        let visibili = voci.filter { !($0 == ".DS_Store" || $0.hasPrefix("._")) }
        if visibili.isEmpty { return .nuova }
        if visibili == [Recinto.cartellaLavoro] {
            let dentro = (try? fm.contentsOfDirectory(atPath: lavoro.path)) ?? ["?"]
            if dentro.allSatisfy({ $0 == "blocco" || $0 == "piano.json" || $0.hasPrefix(Recinto.prefissoTemporaneo) }) {
                return .nuova
            }
        }
        return .altro("La cartella «\(dest.path)» non è vuota: la copia nuova va in una cartella vuota (o che non esiste "
            + "ancora), così non si mescola con altri file. Scegli un'altra cartella.")
    }

    // MARK: - date di modifica

    /// La data MS-DOS di una voce dello zip come istante. Lo zip non dice il fuso orario: si usa quello del piano.
    /// [DA VERIFICARE con un Takeout vero] in quale fuso Google scrive l'ora e se mette il campo 0x5455 (che vince).
    static func istanteDOS(data: UInt16, ora: UInt16, fuso: TimeZone) -> Istante? {
        guard case .locale(let a, let m, let g)? = DataModifica.dos(data), Giorno(anno: a, mese: m, giorno: g) != nil else {
            return nil
        }
        let h = Int(ora >> 11), mi = Int((ora >> 5) & 0x3F), s = Int(ora & 0x1F) * 2
        guard h < 24, mi < 60, s < 60 else { return nil }
        var calendario = Calendar(identifier: .gregorian)
        calendario.timeZone = fuso
        guard let d = calendario.date(from: DateComponents(year: a, month: m, day: g, hour: h, minute: mi, second: s)) else {
            return nil
        }
        return Istante(secondi: Int64(d.timeIntervalSince1970.rounded(.down)))
    }

    /// Data di modifica di un file sciolto, al nanosecondo (senza seguire i collegamenti). Solo lettura.
    static func istanteFile(_ percorso: String) -> Istante? {
        var st = stat()
        guard lstat(percorso, &st) == 0 else { return nil }
        #if canImport(Darwin)
        return Istante(secondi: Int64(st.st_mtimespec.tv_sec), nano: Int(st.st_mtimespec.tv_nsec))
        #else
        return Istante(secondi: Int64(st.st_mtim.tv_sec), nano: Int(st.st_mtim.tv_nsec))
        #endif
    }
}

// MARK: - il lavoro di una copia

final class LavoroCopia {
    let piano: Piano
    let inventario: Inventario
    let recinto: Recinto
    let registro: Registro
    let lettore: LettoreContenuti
    let opzioni: OpzioniEsecuzione
    let avanzamento: ((Avanzamento) -> Void)?
    /// L'ultimo avanzamento mandato: le fasi dopo i file (viste, posta, verifica) ripetono i suoi numeri.
    var ultimoAvanzamento: Avanzamento?
    let fuso: TimeZone
    /// Si provano i cloni per le viste (Mac con APFS); diventa falso al primo «il disco non li sa fare».
    var clonare: Bool
    /// I file sciolti si clonano (stesso volume APFS); quello che non si può clonare si copia.
    let clonaSciolti: Bool
    /// Byte ancora da estrarre dagli zip: una copia fatta al posto di un clone non deve prenderne lo spazio.
    var ancoraDaEstrarre: UInt64
    var scrittiInQuestoGiro = ContoFileByte()
    /// Il disco si è riempito: ci si ferma (si riprende rilanciando).
    var fermataPerSpazio = false
    var problemi: [Problema] = []
    var modiViste: [Int: ModoVista] = [:]
    var indiceScritto = false
    /// Copia nuova: nella verifica finale le copie dei file sciolti si confrontano con l'originale nel backup. Sul
    /// posto l'originale È il file spostato (stesso file, nessuna copia): si confronta con l'impronta letta prima di
    /// spostarlo, scritta nel registro.
    var confrontaOriginali = true
    /// Sul posto: quanto occupava il backup sul disco all'inizio (gli zip tolti e i file spostati non ci sono più).
    var primaSuDisco: UInt64?
    /// Passo 7: il riassunto della posta di questo giro (nil se il backup non ha caselle di posta).
    var posta: RapportoPosta?
    /// Passo 7: i file della posta che il programma deve aver scritto (indice, allegati, Da controllare.mbox).
    var prodottiPosta: [String] = []
    /// File della posta scritti in questo giro (per le fermate di prova).
    var prodottiInQuestoGiro = 0

    init(piano: Piano, inventario: Inventario, recinto: Recinto, registro: Registro, opzioni: OpzioniEsecuzione,
         avanzamento: ((Avanzamento) -> Void)?) {
        self.piano = piano
        self.inventario = inventario
        self.recinto = recinto
        self.registro = registro
        self.lettore = LettoreContenuti(inventario)
        self.opzioni = opzioni
        self.avanzamento = avanzamento
        self.fuso = TimeZone(identifier: piano.opzioni.fusoOrario) ?? opzioni.piano.fusoOrario
        self.clonare = opzioni.tentaCloni ?? (piano.destinazione?.cloni == true)
        self.clonaSciolti = Esecutore.clonaFileSciolti(piano.destinazione, tentaCloni: opzioni.tentaCloni)
        self.ancoraDaEstrarre = Esecutore.byteDaScrivere(piano.file, letto: registro.lettura, conCloni: true)
    }

    /// Ordine di lavoro (§ 10): dati delle foto, poi gli altri file piccoli, poi foto e video, per ultima la posta.
    static func rango(_ v: VocePiano) -> Int {
        switch v.categoria {
        case .datiFoto: return 0
        case .foto, .video: return 2
        case .posta: return 3
        default: return 1
        }
    }

    func esegui() throws {
        let daFare = piano.file.filter { $0.a != nil && $0.azione != .nessuna }
            .sorted { (Self.rango($0), $0.n) < (Self.rango($1), $1.n) }
        let byteTotali = daFare.reduce(UInt64(0)) { $0 + $1.dim }
        var fatti = 0
        var byteFatti: UInt64 = 0
        segnala(Avanzamento(fileFatti: 0, fileTotali: daFare.count, byteFatti: 0, byteTotali: byteTotali, ultimo: nil))
        for v in daFare {
            try opzioni.pausa.controlla()   // la pausa si guarda solo qui, fra un file e l'altro
            try eseguiFile(v)
            if fermataPerSpazio { return }
            fatti += 1
            byteFatti += v.dim
            segnala(Avanzamento(fileFatti: fatti, fileTotali: daFare.count, byteFatti: byteFatti,
                                byteTotali: byteTotali, ultimo: v.a))
        }
        if !piano.viste.isEmpty { segnalaFase(.viste) }
        for vista in piano.viste {
            try opzioni.pausa.controlla()
            modiViste[vista.n] = try eseguiVista(vista)
            if fermataPerSpazio { return }
        }
        if !piano.viste.isEmpty { try produciIndice() }
        if fermataPerSpazio { return }
        try opzioni.pausa.controlla()
        try produciPosta()
    }

    /// Manda l'avanzamento all'interfaccia (se c'è) e lo ricorda per le fasi dopo i file.
    func segnala(_ a: Avanzamento) {
        ultimoAvanzamento = a
        avanzamento?(a)
    }

    /// Dice all'interfaccia che comincia un'altra fase (viste, posta, verifica), con i numeri dell'ultimo avanzamento.
    func segnalaFase(_ f: FaseAvanzamento) {
        let u = ultimoAvanzamento
        segnala(Avanzamento(fileFatti: u?.fileFatti ?? 0, fileTotali: u?.fileTotali ?? 0, byteFatti: u?.byteFatti ?? 0,
                            byteTotali: u?.byteTotali ?? 0, ultimo: nil, fase: f))
    }

    // MARK: registro

    func scrivi(_ k: ChiaveOperazione, _ fase: FaseRegistro, azione: String? = nil, da: String? = nil, a: String? = nil,
                dim: UInt64? = nil, crc: String? = nil, sha256: String? = nil, parte: String? = nil, motivo: String? = nil,
                scarica: Bool) throws {
        var r = RigaRegistro(t: registro.adesso(), fase: fase, azione: azione, da: da, a: a, dim: dim, crc: crc,
                             sha256: sha256, parte: parte, motivo: motivo)
        switch k {
        case .file(let n): r.n = n
        case .vista(let n): r.vista = n
        case .prodotto(let p): r.produci = p
        }
        try registro.scrivi(r, scarica: scarica)
    }

    /// Segna l'errore nel registro; se il disco è pieno, ferma la copia.
    func errore(_ k: ChiaveOperazione, _ e: Error) throws {
        if case ErroreRecinto.sistema(_, let codice) = e, codice == ENOSPC || codice == EDQUOT {
            fermataPerSpazio = true
            try? scrivi(k, .errore, motivo: "il disco della destinazione è pieno: \(e)", scarica: true)
            return
        }
        try scrivi(k, .errore, motivo: String(describing: e), scarica: true)
    }

    func errore(_ k: ChiaveOperazione, _ motivo: String) throws {
        try scrivi(k, .errore, motivo: motivo, scarica: true)
    }

    // MARK: un file del piano

    func eseguiFile(_ v: VocePiano) throws {
        guard let a = v.a else { return }
        let k = ChiaveOperazione.file(v.n)
        let stato = registro.lettura.stato(k)
        if let s = stato, s.verificato != nil, s.errore == nil { return }   // già fatto e verificato
        if v.azione == .estrai { ancoraDaEstrarre -= min(ancoraDaEstrarre, v.dim) }
        let e = inventario.elementi[v.n - 1]
        do {
            guard e.dimensione == v.dim else { throw NonCorrisponde(description: "il piano non corrisponde al backup") }
            let percorso = try Recinto.componenti(a)
            let cartella = Array(percorso.dropLast())
            let parte = k.nomeTemporaneo
            // resti di un tentativo interrotto: il temporaneo, che è nostro
            if let p = stato?.parte, p != parte { try recinto.togliTemporaneo(cartella: cartella, nome: p) }
            try recinto.togliTemporaneo(cartella: cartella, nome: parte)
            switch try recinto.tipo(percorso) {
            case .nessuna:
                break
            case .file:
                if let s = stato, s.tentativi > 0 {
                    try completaRipresa(v, e, percorso, s)
                } else {
                    try errore(k, "nella destinazione c'è già un file «\(a)» che non ha scritto il programma: non lo sovrascrivo")
                }
                return
            case .cartella:
                try errore(k, "al posto del file «\(a)» c'è una cartella: non la tocco")
                return
            case .altro:
                try errore(k, "al posto del file «\(a)» c'è un collegamento o un file speciale: non lo tocco")
                return
            }
            try scrivi(k, .intento, azione: v.azione.rawValue, da: v.da, a: a, dim: v.dim, crc: v.crc, parte: parte, scarica: true)
            let interrompi = opzioni.interruzione.flatMap { $0.dopoFile == scrittiInQuestoGiro.file ? $0.punto : nil }
            var clone: ImprontaFile?
            if v.azione == .copia && clonaSciolti {
                clone = try clonaOriginale(v, e, percorso, parte: parte, interrompi: interrompi)
                if clone == nil && !spazioPerCopiare(v) { return }
            }
            let impronta: ImprontaFile
            if let c = clone {
                impronta = c
            } else {
                impronta = try recinto.scriviNuovo(percorso, parte: parte, modifica: modifica(e),
                                                   controlla: { try Self.controllaAttese($0, v) }) { scriviPezzo in
                    try lettore.scorri(e) { pezzo in
                        if interrompi == .aMetaFile {
                            try scriviPezzo(Array(pezzo.prefix(max(1, pezzo.count / 2))))
                            throw InterruzioneSimulata()
                        }
                        try scriviPezzo(pezzo)
                        return true
                    }
                    if interrompi == .aMetaFile { throw InterruzioneSimulata() }   // file vuoto
                }
            }
            if interrompi == .dopoIlNomeFinale { throw InterruzioneSimulata() }
            try scrivi(k, .fatto, azione: clone == nil ? nil : "clona", sha256: impronta.sha256, scarica: false)
            try verificaERegistra(k, v, percorso, attesa: impronta.sha256)
            scrittiInQuestoGiro.aggiungi(v.dim)
        } catch let i as InterruzioneSimulata {
            throw i
        } catch {
            try self.errore(k, error)
        }
    }

    /// Un file sciolto come clone dell'originale, con gli stessi controlli della copia; nil se il clone non si può
    /// fare (si copia).
    func clonaOriginale(_ v: VocePiano, _ e: Elemento, _ percorso: [String], parte: String,
                        interrompi: Interruzione.Punto?) throws -> ImprontaFile? {
        // un nome che il Recinto non accetta (troppo lungo in byte) si può ancora leggere e copiare
        guard let origine = try? Recinto.componenti(e.percorso) else { return nil }
        return try recinto.clonaDalBackup(origine, in: percorso, parte: parte, modifica: modifica(e), controlla: { i in
            // prova: la corrente manca con il clone fatto e non ancora rinominato
            if interrompi == .aMetaFile { throw InterruzioneSimulata() }
            try Self.controllaAttese(i, v)
        })
    }

    /// Un file che doveva essere un clone si copia: il conto iniziale dello spazio non lo prevedeva, quindi lo si
    /// controlla prima di scrivere. Se non basta, il lavoro si ferma (si riprende rilanciando).
    func spazioPerCopiare(_ v: VocePiano) -> Bool {
        guard let liberi = opzioni.liberiDiProva ?? EsameDestinazione.volume(di: recinto.radice).liberi else { return true }
        let (serve, troppo) = v.dim.addingReportingOverflow(ancoraDaEstrarre)
        if !troppo && Esecutore.spazioBasta(liberi: liberi, daScrivere: serve, margine: opzioni.margine) { return true }
        fermataPerSpazio = true
        problemi.append(Problema(gravita: .grave, codice: "spazio-finito", messaggio:
            "Non riesco a clonare i file, quindi vanno copiati, e lo spazio libero non basta (\(Testo.byte(liberi)) "
            + "liberi): mi sono fermato. Libera spazio e rilancia.", quanti: 1))
        return false
    }

    /// Il file c'è già con il suo nome e l'ha scritto il programma in un giro interrotto: si verifica, mai si riscrive.
    func completaRipresa(_ v: VocePiano, _ e: Elemento, _ percorso: [String], _ s: StatoOperazione) throws {
        let k = ChiaveOperazione.file(v.n)
        let nelRisultato = try recinto.impronta(percorso)
        if let fatto = s.fatto {
            // aveva già il nome finale: manca solo la verifica
            if nelRisultato.sha256 == fatto, (try? Self.controllaAttese(nelRisultato, v)) != nil {
                try scrivi(k, .verificato, sha256: nelRisultato.sha256, scarica: true)
            } else {
                try errore(k, "il file «\(v.a!)» nel risultato non è quello scritto dal programma: non lo tocco")
            }
            return
        }
        // «intento» senza «fatto», ma il nome finale c'è: il file era arrivato intero prima dell'interruzione?
        let originale = try improntaOriginale(e)
        if nelRisultato == originale, (try? Self.controllaAttese(nelRisultato, v)) != nil {
            try scrivi(k, .fatto, sha256: nelRisultato.sha256,
                       motivo: "ripreso: il file era già arrivato intero prima dell'interruzione", scarica: false)
            try scrivi(k, .verificato, sha256: nelRisultato.sha256, scarica: true)
        } else {
            try errore(k, "c'è un file «\(v.a!)» diverso dall'originale (forse interrotto a metà da un altro programma): non lo sovrascrivo")
        }
    }

    /// Rilegge il file appena scritto e lo confronta con quello che si è scritto.
    func verificaERegistra(_ k: ChiaveOperazione, _ v: VocePiano, _ percorso: [String], attesa: String) throws {
        let riletto = try recinto.impronta(percorso)
        guard riletto.sha256 == attesa, riletto.dim == v.dim else {
            try errore(k, "riletto, il file «\(v.a!)» non è uguale a quello scritto: il disco potrebbe avere un difetto")
            return
        }
        try scrivi(k, .verificato, sha256: riletto.sha256, scarica: true)
    }

    /// Dimensione, CRC (dello zip, o calcolato) e SHA-256 (se il piano la conosce) devono essere quelli del piano.
    static func controllaAttese(_ i: ImprontaFile, _ v: VocePiano) throws {
        if i.dim != v.dim {
            throw NonCorrisponde(description: "dimensione diversa da quella del piano (\(i.dim) byte invece di \(v.dim)): "
                + "il file nel backup è cambiato?")
        }
        if let c = v.crc, c != i.crc {
            throw NonCorrisponde(description: "CRC diverso da quello dello zip: i dati letti non sono quelli giusti")
        }
        if let s = v.sha256, s != i.sha256 {
            throw NonCorrisponde(description: "impronta SHA-256 diversa da quella del piano: il file nel backup è cambiato?")
        }
    }

    /// Dimensione, SHA-256 e CRC dell'originale nel backup (lo si legge tutto, a pezzi).
    func improntaOriginale(_ e: Elemento) throws -> ImprontaFile {
        var sha = SHA256()
        var crc = CalcoloCRC()
        var dim: UInt64 = 0
        try lettore.scorri(e) { pezzo in
            sha.aggiungi(pezzo)
            crc.aggiungi(pezzo)
            dim += UInt64(pezzo.count)
            return true
        }
        return ImprontaFile(dim: dim, sha256: SHA256.esadecimale(impronta: sha.fine()), crc: String(format: "%08x", crc.valore))
    }

    /// La data di modifica originale: quella precisa dello zip (campo 0x5455) o la data MS-DOS; del file sciolto.
    func modifica(_ e: Elemento) -> Istante? {
        if let voce = e.voce {
            if let u = voce.modificaUnix { return Istante(secondi: u) }
            return Esecutore.istanteDOS(data: voce.dataDOS, ora: voce.oraDOS, fuso: fuso)
        }
        return Esecutore.istanteFile(inventario.cartella.appendingPathComponent(e.percorso).path)
    }

    // MARK: viste

    /// Una vista come clone (solo Mac con APFS). Se il disco non sa clonare, la vista resta solo nell'indice.
    func eseguiVista(_ vista: Vista) throws -> ModoVista {
        let k = ChiaveOperazione.vista(vista.n)
        let s = registro.lettura.stato(k)
        if let s = s, s.verificato != nil, s.errore == nil { return .clone }
        guard clonare, vista.di >= 1, vista.di <= piano.file.count else { return .indice }
        let fonte = piano.file[vista.di - 1]
        guard let da = fonte.a, let sf = registro.lettura.stato(.file(fonte.n)), let shaFonte = sf.verificato, sf.errore == nil else {
            return .indice   // il file vero non c'è: la verifica lo segnala
        }
        do {
            let percorso = try Recinto.componenti(vista.a)
            switch try recinto.tipo(percorso) {
            case .nessuna:
                break
            case .file:
                if let s = s, s.tentativi > 0, try recinto.impronta(percorso).sha256 == shaFonte {
                    if s.fatto == nil {
                        try scrivi(k, .fatto, sha256: shaFonte, motivo: "ripreso: il clone era già fatto", scarica: false)
                    }
                    try scrivi(k, .verificato, sha256: shaFonte, scarica: true)
                    return .clone
                }
                try errore(k, "c'è già un file al posto della vista «\(vista.a)»: non lo sovrascrivo, la vista resta nell'indice")
                return .indice
            case .cartella, .altro:
                try errore(k, "al posto della vista «\(vista.a)» c'è una cartella o un collegamento: la vista resta nell'indice")
                return .indice
            }
            try scrivi(k, .intento, azione: "clona", da: da, a: vista.a, dim: fonte.dim, scarica: true)
            do {
                try recinto.clona(da: try Recinto.componenti(da), a: percorso)
            } catch ErroreRecinto.nonSupportato(let m) {
                clonare = false
                try errore(k, "\(m): la vista resta solo nell'indice \(NomiRisultato.indiceViste)")
                return .indice
            }
            let clone = try recinto.impronta(percorso)
            try scrivi(k, .fatto, sha256: clone.sha256, scarica: false)
            guard clone.sha256 == shaFonte else {
                try errore(k, "il clone «\(vista.a)» non è uguale al file vero")
                return .indice
            }
            try scrivi(k, .verificato, sha256: clone.sha256, scarica: true)
            return .clone
        } catch {
            try self.errore(k, error)
            return .indice
        }
    }

    /// «Viste.html» alla radice del risultato: l'indice di tutte le viste, che si scrive sempre (anche con i cloni).
    func produciIndice() throws {
        let nome = NomiRisultato.indiceViste
        let k = ChiaveOperazione.prodotto(nome)
        let contenuto = IndiceViste.html(piano: piano)
        var sha = SHA256()
        sha.aggiungi(contenuto)
        let atteso = SHA256.esadecimale(impronta: sha.fine())
        let s = registro.lettura.stato(k)
        if let s = s, s.verificato == atteso, s.errore == nil {
            indiceScritto = true
            return
        }
        do {
            let parte = k.nomeTemporaneo
            if let p = s?.parte, p != parte { try recinto.togliTemporaneo(cartella: [], nome: p) }
            try recinto.togliTemporaneo(cartella: [], nome: parte)
            switch try recinto.tipo([nome]) {
            case .nessuna:
                break
            case .file:
                if let s = s, s.tentativi > 0, try recinto.impronta([nome]).sha256 == atteso {
                    if s.fatto == nil {
                        try scrivi(k, .fatto, sha256: atteso, motivo: "ripreso: l'indice era già scritto", scarica: false)
                    }
                    try scrivi(k, .verificato, sha256: atteso, scarica: true)
                    indiceScritto = true
                } else {
                    try errore(k, "c'è già un file «\(nome)» diverso: non lo sovrascrivo")
                }
                return
            case .cartella, .altro:
                try errore(k, "al posto di «\(nome)» c'è una cartella o un collegamento: non lo tocco")
                return
            }
            try scrivi(k, .intento, azione: "produci", a: nome, dim: UInt64(contenuto.count), parte: parte, scarica: true)
            let scritto = try recinto.scriviNuovo([nome], parte: parte, modifica: nil, controlla: { i in
                if i.sha256 != atteso { throw NonCorrisponde(description: "l'indice scritto non è quello preparato") }
            }) { try $0(contenuto) }
            try scrivi(k, .fatto, sha256: scritto.sha256, scarica: false)
            let riletto = try recinto.impronta([nome])
            guard riletto.sha256 == atteso else {
                try errore(k, "riletto, «\(nome)» non è uguale a quello scritto")
                return
            }
            try scrivi(k, .verificato, sha256: atteso, scarica: true)
            indiceScritto = true
        } catch {
            try self.errore(k, error)
        }
    }
}
