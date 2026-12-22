// Piano.swift
// Il PIANO del riordino (spec § 4.2, § 8, § 11): per ogni file del backup una sola riga con il suo
// destino, l'azione e il motivo. È solo un elenco in memoria, che si può scrivere in JSON
// (riordino anteprima --json): mentre si prepara il piano nessun file viene toccato.
//
// Destini (ogni file ne ha uno e uno solo, spec § 11.1):
//   sistemato         va nel nuovo ordine: Foto/AAAA/AAAA-MM/…, Posta/…, Drive/…
//   metadati          file di dati (JSON di Google Foto; CSV, .AAE e .xmp di Apple), in Foto/.metadati/ (D6: foto intatte)
//   doppione          stesso contenuto (SHA-256) di un altro file del piano: nessuna copia in più (D4)
//   lasciato-com-e    copiato senza modifiche (servizi non gestiti in Altro/, file accessori della posta)
//   non-riconosciuto  il programma non sa dove metterlo: va in «Da controllare/» con il motivo
// Le VISTE (album, Documenti per tipo e anno, Per contesto, posto di un doppione in Drive) sono
// voci a parte: collegamenti a un file del piano, mai copie (D4).

import Foundation

public enum TipoDestino: String, Codable, Sendable, CaseIterable {
    case sistemato
    case metadati
    case doppione
    case lasciatoComE = "lasciato-com-e"
    case nonRiconosciuto = "non-riconosciuto"
}

/// Cosa farà l'Esecutore in modalità «copia nuova» (§ 9.1).
public enum Azione: String, Codable, Sendable {
    /// Dallo zip: si estrae (si scrivono i byte pieni).
    case estrai
    /// File sciolto: si copia (o si clona, sullo stesso volume APFS).
    case copia
    /// Niente da scrivere (doppione, o file che non si può leggere).
    case nessuna
}

public enum CategoriaFile: String, Codable, Sendable, CaseIterable {
    case foto
    case video
    /// File di dati delle foto: JSON di Google Foto; per iCloud gli elenchi CSV, le istruzioni .AAE, i .xmp.
    case datiFoto = "dati-foto"
    /// Nel servizio Foto (o nella copia di iCloud Foto) ma né foto, né video, né file di dati.
    case altroFoto = "altro-foto"
    case posta
    /// Nel servizio Posta ma non è una mbox.
    case altroPosta = "altro-posta"
    case drive
    /// Servizi di Takeout non gestiti (Calendar, Contatti, …).
    case altroServizio = "altro-servizio"
    /// Direttamente in «Takeout/» (archive_browser.html).
    case takeout
    /// Fuori dalla cartella «Takeout».
    case fuoriTakeout = "fuori-takeout"
}

/// Da dove viene la data usata per mettere una foto nella sua cartella (spec § 8.1).
public enum FonteData: String, Codable, Sendable {
    /// «photoTakenTime» del suo file di dati JSON.
    case json
    /// JSON dell'originale (è una versione modificata: «-modificato», «-edited»…).
    case jsonOriginale = "json-originale"
    /// JSON della foto di cui è il video (Live Photo / Motion Photo).
    case jsonCompagna = "json-compagna"
    /// JSON di un'altra foto con lo stesso nome nella stessa cartella (RAW + JPEG, stesso scatto).
    case stessoNome = "stesso-nome"
    /// Data scritta dentro il file: EXIF della foto («DateTimeOriginal»), o data di ripresa di un video.
    case dentroIlFile = "dentro-il-file"
    /// Data scritta nel nome del file (IMG_20190714_…, Screenshot_2021-06-15…).
    case nomeFile = "nome-file"
    /// Si sa solo l'anno, quello della sua cartella («Foto del 2019», «Sardegna 2019»). `giorno` è solo «AAAA».
    case cartellaAnno = "cartella-anno"
    /// iCloud: colonna «originalCreationDate» della sua riga di «Photo Details.csv» (in UTC, portata al fuso del piano).
    case csvApple = "csv-apple"
    /// Le cartelle in cui sta: anno/mese/giorno di icloudpd, o una con il giorno nel nome («2019-07-14 Mare»).
    case cartellaGiorno = "cartella-giorno"
    /// iCloud: la data dell'altro file dello stesso scatto (Live Photo, versione modificata): restano insieme.
    case stessoScatto = "stesso-scatto"
}

public struct DataFoto: Codable, Sendable, Equatable {
    /// Giorno «AAAA-MM-GG» nel fuso orario del piano (per le date del JSON) o così com'è nel nome. Solo «AAAA» quando si
    /// conosce soltanto l'anno (fonte «cartella-anno»).
    public let giorno: String
    public let fonte: FonteData
    /// Istante in secondi Unix (UTC), se la data viene da un JSON o da una data di Apple con il fuso orario.
    public let istante: Int64?
    /// Numero (`n`) del file da cui viene la data (il JSON, il CSV di Apple, o la foto compagna); nil se viene dal nome
    /// del file o delle cartelle.
    public let da: Int?

    /// L'anno, se si conosce solo quello.
    var soloAnno: Int? { fonte == .cartellaAnno ? Int(giorno) : nil }
}

/// Un file del backup e il suo destino.
public struct VocePiano: Codable, Sendable {
    /// Numero progressivo (da 1), nell'ordine fisso dell'inventario: lo stesso backup dà sempre gli stessi numeri.
    public let n: Int
    /// Dove sta il file: «zip!percorso nello zip» oppure il percorso del file sciolto (come nel registro, § 9.5).
    public let da: String
    public let dim: UInt64
    /// CRC-32 in 8 cifre esadecimali: dallo zip, o calcolato per i file sciolti confrontati come doppioni.
    public let crc: String?
    public let categoria: CategoriaFile
    public let destino: TipoDestino
    public let azione: Azione
    /// Percorso nel risultato, relativo alla cartella di destinazione; nil per i doppioni e per i file illeggibili.
    public let a: String?
    /// Perché: in parole semplici.
    public let motivo: String
    /// Solo per foto e video.
    public let data: DataFoto?
    /// Per i doppioni: il numero del file tenuto.
    public let doppioneDi: Int?
    /// SHA-256 (64 cifre esadecimali), calcolata solo per i file con un possibile doppione.
    public let sha256: String?
    /// Se il nome nel risultato è diverso da quello originale: perché (nome doppio, carattere non valido, troppo lungo).
    public let nomeCambiato: String?
}

public enum TipoVista: String, Codable, Sendable, CaseIterable {
    /// La foto è in un album: Foto/Album/<album>/.
    case album
    /// Vista dei documenti di Drive per tipo e anno: Documenti/<Tipo>/<AAAA>/.
    case documenti
    /// Vista per parole chiave: Documenti/Per contesto/<contesto>/.
    case contesto
    /// Il posto di un doppione (per esempio in Drive) che mostra il file tenuto.
    case doppione
}

/// Un collegamento a un file del piano: su APFS un clone, altrove una riga dell'indice «Viste.html» (D4).
public struct Vista: Codable, Sendable {
    public let n: Int
    public let tipo: TipoVista
    /// Percorso della vista nel risultato.
    public let a: String
    /// Numero (`n`) del file del piano che la vista mostra (sempre un file che verrà scritto).
    public let di: Int
    public let motivo: String
    public let nomeCambiato: String?
}

/// Un file che non viene dal backup ma nascerà in un passo successivo (posta, rapporto).
public struct DaProdurre: Codable, Sendable {
    public let a: String
    /// Il passo della spec (§ 18) che lo produrrà: 4 esecuzione e verifica, 7 posta.
    public let passo: Int
    public let descrizione: String
}

public struct ContoFileByte: Codable, Sendable, Equatable {
    public var file = 0
    public var byte: UInt64 = 0

    public init(file: Int = 0, byte: UInt64 = 0) {
        self.file = file
        self.byte = byte
    }

    mutating func aggiungi(_ dimensione: UInt64) {
        file += 1
        byte += dimensione
    }
}

/// I conti del piano (spec § 11): ogni file del backup ha uno e un solo destino.
public struct Conti: Codable, Sendable {
    /// File e byte (una volta estratti) del backup: quelli dell'inventario.
    public var nelBackup = ContoFileByte()
    /// File con un destino nel piano: devono essere tutti.
    public var conDestino = ContoFileByte()
    public var perDestino: [String: ContoFileByte] = [:]
    public var perCategoria: [String: ContoFileByte] = [:]
    /// Per prima cartella del risultato (Foto, Posta, Drive, Altro, Da controllare), solo i file che verranno scritti.
    public var perCartella: [String: ContoFileByte] = [:]
    public var viste: [String: Int] = [:]
    /// File che verranno scritti nella copia nuova.
    public var daScrivere = ContoFileByte()
    /// Di cui estratti dagli zip (§ 9.4: i byte pieni).
    public var daEstrarre = ContoFileByte()
    /// Di cui copiati da file sciolti (sullo stesso volume APFS: cloni, quasi nessuno spazio).
    public var daCopiare = ContoFileByte()
    /// Doppioni tenuti una volta: spazio che non si scrive.
    public var risparmiatiDoppioni = ContoFileByte()
    /// File che non si possono leggere (zip con password, compressione sconosciuta): nessuna azione.
    public var illeggibili = 0
    /// Foto e video senza nessuna data (quelli di cui si sa l'anno non contano).
    public var fotoSenzaData = 0
    public var nomiCambiati = 0
    /// File ignorati dall'inventario (.DS_Store, collegamenti simbolici): non fanno parte del backup.
    public var ignorati = 0
    /// Vero se ogni file ha uno e un solo destino, le somme tornano e ogni vista mostra un file che verrà scritto.
    public var tornano = false
}

/// Lo stato della cartella di destinazione, solo letto (§ 7.1, § 9.4).
public struct InfoDestinazione: Codable, Sendable {
    public let percorso: String
    public let esiste: Bool
    public let eCartella: Bool
    /// nil se non esiste.
    public let vuota: Bool?
    public let dentroIlBackup: Bool
    public let contieneIlBackup: Bool
    /// Stesso volume del backup (i cloni e gli spostamenti istantanei funzionano solo così); nil se non si sa.
    public let stessoVolume: Bool?
    public let scrivibile: Bool?
    /// Tipo del volume (apfs, exfat, msdos…), solo sul Mac.
    public let tipoVolume: String?
    /// Il volume sa fare i cloni (APFS), solo sul Mac.
    public let cloni: Bool?
    public let liberi: UInt64?
    /// La cartella si può usare per il riordino.
    public let usabile: Bool
}

/// Il conto dello spazio per la copia nuova (§ 9.4).
public struct Spazio: Codable, Sendable {
    public let daScrivere: UInt64
    /// Margine di lavoro (§ 9.4: 2 GB).
    public let margine: UInt64
    /// Byte da scrivere più il margine, senza contare sui cloni.
    public let necessario: UInt64
    /// Se il backup è già estratto sullo stesso volume APFS: solo i byte degli zip più il margine.
    public let necessarioConCloni: UInt64?
    public let libero: UInt64?
    /// nil se lo spazio libero non si conosce (destinazione non indicata).
    public let basta: Bool?
    public let spiegazione: String
}

/// Le opzioni con cui è stato fatto il piano (per rifarlo uguale).
public struct OpzioniRegistrate: Codable, Sendable {
    public let schemaFoto: SchemaFoto
    public let fusoOrario: String
    public let nomiCompatibili: Bool
    public let regoleContesto: [RegolaContesto]
    /// Il tipo di backup scelto dall'utente al posto di quello riconosciuto; nil (e la voce manca nel JSON) se l'ha deciso
    /// il programma.
    public var tipo: TipoBackup?
}

public struct Piano: Codable, Sendable {
    public var versione = 1
    /// Cartella del backup.
    public let sorgente: String
    public let riconoscimento: Riconoscimento
    /// Vero se il piano è stato fatto (in questo passo: solo per Google Takeout).
    public let pronto: Bool
    public let spiegazione: String
    public let opzioni: OpzioniRegistrate
    /// Un file del backup per riga, nell'ordine dell'inventario.
    public let file: [VocePiano]
    public let viste: [Vista]
    public let daProdurre: [DaProdurre]
    public let conti: Conti
    public let destinazione: InfoDestinazione?
    public let spazio: Spazio
    public let problemi: [Problema]
    /// Promessa: per fare il piano non si è scritto nulla, né nel backup né nella destinazione.
    public var soloLettura = true
}
