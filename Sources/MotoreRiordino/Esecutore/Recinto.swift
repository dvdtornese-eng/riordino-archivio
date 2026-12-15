// Recinto.swift
// Il RECINTO: l'unico punto del motore che scrive sul disco (spec § 9.1, § 15.3: «nessun percorso di codice
// cancella un file della sorgente»). Tutto quello che il programma crea, scrive, rinomina, clona o toglie passa
// da qui, e qui si controlla che resti DENTRO la cartella di destinazione:
//  - la destinazione non può stare dentro il backup né contenerlo (anche con «..» o collegamenti simbolici:
//    i percorsi si risolvono prima del confronto);
//  - ogni percorso è fatto di nomi semplici: mai «..», «.», «/», nomi vuoti o il carattere nullo;
//  - ogni cartella si apre partendo dalla radice della destinazione, un nome alla volta, senza mai seguire un
//    collegamento simbolico (O_NOFOLLOW): un collegamento che porterebbe fuori viene rifiutato;
//  - un file non si sovrascrive mai: si scrive un temporaneo nuovo (O_EXCL) e lo si rinomina in modo esclusivo;
//  - si riscrivono soltanto i dati di lavoro dentro «.riordino/» che il programma rifà a ogni giro (il rapporto);
//  - togliere qualcosa passa SEMPRE da RimozioneControllata.swift (un'estensione del Recinto): lì c'è l'unica
//    chiamata che toglie un nome dal disco, con i suoi controlli (temporanei del programma; file scritti dal
//    programma e nominati nel registro, con la loro impronta; cartelle vuote create dal programma).
// Una prova (RecintoTests.testSoloIlRecintoScrive) controlla che nessun altro file del motore usi funzioni che
// scrivono, rinominano o cancellano, e che le rimozioni stiano solo in RimozioneControllata.swift.
//
// Rinomina esclusiva (il nome finale non deve esistere, e se esiste non si tocca):
//  - sul Mac renameatx_np con RENAME_EXCL (atomica, fallisce con EEXIST);
//  - altrove (Linux, dove girano le prove) e sui dischi che non conoscono RENAME_EXCL: collegamento fisico
//    (linkat, atomico, fallisce con EEXIST) e poi si toglie il nome temporaneo (unlinkat). Se la corrente manca
//    fra i due passi restano due nomi dello stesso file: alla ripresa il temporaneo si toglie;
//  - solo se il disco non ha nemmeno i collegamenti fisici (exFAT, FAT): controllo che il nome sia libero e
//    rinomino. Non è atomico (un altro programma potrebbe creare lo stesso nome nell'istante in mezzo), ma la
//    cartella del risultato è nostra e bloccata (`blocca`). Il modo usato finisce nel rapporto.
// [DA VERIFICARE su un Mac vero] quale modo funziona su exFAT e sui dischi di rete.

import Foundation
#if canImport(Glibc)
import Glibc
#elseif canImport(Darwin)
import Darwin
#endif

public enum ErroreRecinto: Error, Equatable, Sendable, CustomStringConvertible {
    /// Percorso con «..», «.», nomi vuoti, «/» all'inizio o il carattere nullo.
    case percorsoNonValido(String)
    /// Un collegamento simbolico (o qualcosa che non è una cartella) dove serve una cartella: porterebbe fuori.
    case fuoriDallaDestinazione(String)
    /// La destinazione è dentro il backup, o il backup è dentro la destinazione.
    case destinazioneNelBackup(String)
    /// C'è già un file con questo nome: non si sovrascrive.
    case esisteGia(String)
    /// Si è chiesto di togliere un file che non è un temporaneo del programma: rifiutato.
    case nonUnTemporaneo(String)
    /// Un'altra esecuzione sta lavorando sulla stessa destinazione.
    case occupato
    /// Il disco non sa fare questa operazione (per esempio i cloni fuori da APFS).
    case nonSupportato(String)
    /// Errore del sistema: cosa si stava facendo, codice errno.
    case sistema(String, Int32)

    public var description: String {
        switch self {
        case .percorsoNonValido(let p): return "percorso non valido «\(p)»: niente «..», «.», nomi vuoti o percorsi assoluti"
        case .fuoriDallaDestinazione(let p): return "«\(p)» non è una cartella vera (forse un collegamento): non la seguo, porterebbe fuori dalla destinazione"
        case .destinazioneNelBackup(let p): return "la destinazione «\(p)» è dentro il backup o lo contiene: rifiutata"
        case .esisteGia(let p): return "c'è già un file «\(p)»: non lo sovrascrivo"
        case .nonUnTemporaneo(let p): return "«\(p)» non è un file temporaneo del programma: non lo tolgo"
        case .occupato: return "un'altra copia sta già lavorando su questa destinazione"
        case .nonSupportato(let m): return m
        case .sistema(let cosa, let e): return "\(cosa): \(String(cString: strerror(e))) (errno \(e))"
        }
    }
}

/// Lanciata SOLO dalle prove per simulare un'interruzione (corrente che manca): chi la riceve non pulisce nulla,
/// così sul disco resta esattamente quello che resterebbe davvero.
public struct InterruzioneSimulata: Error, Sendable {}

/// Impronte di un file mentre lo si scrive o lo si rilegge.
public struct ImprontaFile: Sendable, Equatable {
    public let dim: UInt64
    /// SHA-256 in 64 cifre esadecimali.
    public let sha256: String
    /// CRC-32 in 8 cifre esadecimali (come nel piano).
    public let crc: String
}

/// Calcola dimensione, SHA-256 e CRC-32 mentre si leggono i byte a pezzi.
struct CalcoloImpronta {
    private var sha = SHA256()
    private var crc = CalcoloCRC()
    private var dim: UInt64 = 0

    mutating func aggiungi(_ pezzo: [UInt8]) {
        sha.aggiungi(pezzo)
        crc.aggiungi(pezzo)
        dim += UInt64(pezzo.count)
    }

    mutating func fine() -> ImprontaFile {
        ImprontaFile(dim: dim, sha256: SHA256.esadecimale(impronta: sha.fine()), crc: String(format: "%08x", crc.valore))
    }
}

/// Cosa c'è a un certo nome (senza seguire i collegamenti).
public enum TipoVoceDisco: Equatable, Sendable {
    case nessuna
    case file(dim: UInt64, collegamenti: UInt64)
    case cartella
    /// Collegamento simbolico o file speciale.
    case altro
}

/// Data di modifica da dare a un file (secondi Unix e nanosecondi).
public struct Istante: Sendable, Equatable {
    public let secondi: Int64
    public let nano: Int
    public init(secondi: Int64, nano: Int = 0) {
        self.secondi = secondi
        self.nano = nano
    }
}

public enum ModoRinomina: String, Codable, Sendable {
    /// renameatx_np con RENAME_EXCL (Mac).
    case renameExcl = "rename-excl"
    /// collegamento fisico e poi via il nome temporaneo.
    case collegamento = "link-unlink"
    /// controllo che il nome sia libero, poi rinomina (dischi senza le altre due).
    case controllo = "controllo-e-rinomina"
}

/// Una cartella aperta dentro la destinazione (si chiude da sola).
final class CartellaAperta {
    let fd: Int32
    init(fd: Int32) { self.fd = fd }
    deinit { close(fd) }
}

/// Un file aperto solo per aggiungere righe in fondo (il registro).
public final class FileInAggiunta {
    private let fd: Int32

    fileprivate init(fd: Int32) { self.fd = fd }
    deinit { close(fd) }

    /// Aggiunge i byte in fondo; con `scarica` li porta sul disco prima di tornare (F_FULLFSYNC sul Mac).
    public func aggiungi(_ byte: [UInt8], scarica: Bool) throws {
        try Recinto.scriviTutto(fd, byte)
        if scarica { try Recinto.scarica(fd) }
    }
}

/// Il blocco della destinazione: finché esiste, un'altra esecuzione non può partire sulla stessa cartella.
public final class BloccoDestinazione {
    private let fd: Int32
    /// Falso se il disco non sa bloccare (dischi di rete): si lavora lo stesso, ma senza protezione.
    public let attivo: Bool

    fileprivate init(fd: Int32, attivo: Bool) {
        self.fd = fd
        self.attivo = attivo
    }

    deinit {
        if attivo { _ = flock(fd, LOCK_UN) }
        close(fd)
    }
}

public final class Recinto {
    /// Inizio del nome dei file temporanei del programma (spec § 9.1: «nome.riordino-parte»). Qui il nome è corto e
    /// numerato («.riordino-parte-f42»): non supera mai i 255 byte e non si scontra con i nomi dei file del piano.
    public static let prefissoTemporaneo = ".riordino-parte-"
    /// Cartella dei dati di lavoro, accanto al risultato (spec § 4.3).
    public static let cartellaLavoro = ".riordino"

    /// La cartella di destinazione, con i collegamenti già risolti.
    public let radice: URL
    private let fdRadice: Int32
    /// Solo per le prove: obbliga a usare un modo di rinomina.
    var modoForzato: ModoRinomina?
    /// Il modo di rinomina usato l'ultima volta (per il rapporto).
    public private(set) var modoUsato: ModoRinomina?

    /// Apre la destinazione. Con `crea` la cartella nasce se non c'è (solo l'ultima: quella che la contiene deve
    /// esistere). Rifiuta una destinazione dentro il backup o che lo contiene.
    public init(destinazione: URL, sorgente: URL, crea: Bool) throws {
        let dest = EsameDestinazione.risolvi(destinazione)
        let sorg = EsameDestinazione.risolvi(sorgente)
        if Recinto.dentro(dest, sorg) || Recinto.dentro(sorg, dest) {
            throw ErroreRecinto.destinazioneNelBackup(dest.path)
        }
        let nome = dest.lastPathComponent
        guard Recinto.nomeSemplice(nome) else { throw ErroreRecinto.percorsoNonValido(dest.path) }
        let genitore = dest.deletingLastPathComponent().path
        let fdGenitore = open(genitore, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard fdGenitore >= 0 else {
            throw ErroreRecinto.sistema("apro la cartella che contiene la destinazione «\(genitore)»", errno)
        }
        defer { close(fdGenitore) }
        if crea {
            if mkdirat(fdGenitore, nome, 0o755) == 0 {
                try Recinto.scaricaCartella(fdGenitore)
            } else if errno != EEXIST {
                throw ErroreRecinto.sistema("creo la cartella di destinazione «\(dest.path)»", errno)
            }
        }
        let fd = openat(fdGenitore, nome, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else {
            let e = errno
            if e == ELOOP || e == ENOTDIR { throw ErroreRecinto.fuoriDallaDestinazione(dest.path) }
            throw ErroreRecinto.sistema("apro la destinazione «\(dest.path)»", e)
        }
        fdRadice = fd
        radice = dest
    }

    deinit { close(fdRadice) }

    // MARK: - controlli sui percorsi

    /// `a` è `b` o sta dentro `b`. Senza maiuscole e con gli accenti in un modo solo (come li confronta il disco del
    /// Mac): nel dubbio è meglio rifiutare una cartella in più che scrivere dentro il backup.
    static func dentro(_ a: URL, _ b: URL) -> Bool {
        func chiave(_ p: String) -> String { Percorsi.nfc(p.hasSuffix("/") ? p : p + "/").lowercased() }
        return chiave(a.path).hasPrefix(chiave(b.path))
    }

    /// Un nome semplice: niente «/», niente carattere nullo, non vuoto, non «.» o «..», al massimo 255 byte.
    public static func nomeSemplice(_ s: String) -> Bool {
        !s.isEmpty && s != "." && s != ".." && !s.contains("/") && !s.unicodeScalars.contains("\u{0}")
            && s.utf8.count <= NomiSicuri.massimoByte
    }

    /// I nomi di un percorso relativo alla destinazione («Foto/2019/IMG.JPG»), controllati uno per uno.
    public static func componenti(_ relativo: String) throws -> [String] {
        guard !relativo.hasPrefix("/") else { throw ErroreRecinto.percorsoNonValido(relativo) }
        let c = relativo.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard !c.isEmpty, c.allSatisfy(nomeSemplice) else { throw ErroreRecinto.percorsoNonValido(relativo) }
        return c
    }

    static func controlla(_ componenti: [String]) throws {
        guard !componenti.isEmpty, componenti.allSatisfy(nomeSemplice) else {
            throw ErroreRecinto.percorsoNonValido(componenti.joined(separator: "/"))
        }
    }

    // MARK: - cartelle

    /// Apre (e con `crea` crea) una cartella dentro la destinazione, un nome alla volta, senza seguire collegamenti.
    func apriCartella(_ componenti: [String], crea: Bool) throws -> CartellaAperta {
        if !componenti.isEmpty { try Recinto.controlla(componenti) }
        var fd = dup(fdRadice)
        guard fd >= 0 else { throw ErroreRecinto.sistema("apro la destinazione", errno) }
        for (i, c) in componenti.enumerated() {
            var nuovo = openat(fd, c, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            if nuovo < 0 && errno == ENOENT && crea {
                if mkdirat(fd, c, 0o755) == 0 {
                    do { try Recinto.scaricaCartella(fd) } catch { close(fd); throw error }
                } else if errno != EEXIST {
                    let e = errno
                    close(fd)
                    throw ErroreRecinto.sistema("creo la cartella «\(componenti[0...i].joined(separator: "/"))»", e)
                }
                nuovo = openat(fd, c, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            }
            if nuovo < 0 {
                let e = errno
                close(fd)
                let percorso = componenti[0...i].joined(separator: "/")
                if e == ELOOP || e == ENOTDIR { throw ErroreRecinto.fuoriDallaDestinazione(percorso) }
                throw ErroreRecinto.sistema("apro la cartella «\(percorso)»", e)
            }
            close(fd)
            fd = nuovo
        }
        return CartellaAperta(fd: fd)
    }

    /// Cosa c'è a questo percorso, senza seguire i collegamenti. Una cartella che manca lungo la strada = `nessuna`.
    public func tipo(_ componenti: [String]) throws -> TipoVoceDisco {
        try Recinto.controlla(componenti)
        let cartella: CartellaAperta
        do {
            cartella = try apriCartella(Array(componenti.dropLast()), crea: false)
        } catch ErroreRecinto.sistema(_, let e) where e == ENOENT {
            return .nessuna
        }
        return try Recinto.tipo(in: cartella.fd, componenti.last!)
    }

    static func tipo(in cartella: Int32, _ nome: String) throws -> TipoVoceDisco {
        var st = stat()
        if fstatat(cartella, nome, &st, AT_SYMLINK_NOFOLLOW) != 0 {
            let e = errno
            if e == ENOENT { return .nessuna }
            throw ErroreRecinto.sistema("guardo «\(nome)»", e)
        }
        switch st.st_mode & S_IFMT {
        case S_IFREG: return .file(dim: UInt64(st.st_size), collegamenti: UInt64(st.st_nlink))
        case S_IFDIR: return .cartella
        default: return .altro
        }
    }

    // MARK: - scrittura di un file nuovo

    /// Scrive un file NUOVO, mai sopra un altro (spec § 9.1):
    ///  1. temporaneo `parte` nella stessa cartella, creato con O_EXCL (se c'è già, errore);
    ///  2. i byte che dà `produci`, contando dimensione, SHA-256 e CRC-32 di quello che si scrive;
    ///  3. la data di modifica originale (se c'è), poi lo scarico sul disco (F_FULLFSYNC sul Mac, fsync altrove);
    ///  4. rinomina esclusiva al nome finale (vedi in cima al file), poi lo scarico della cartella.
    /// Se qualcosa va storto prima della rinomina il temporaneo si toglie (è nostro) e il nome finale non nasce.
    /// `produci` riceve la funzione che scrive un pezzo; se lancia un errore (per esempio il CRC dello zip non
    /// torna, e lo si sa solo dopo l'ultimo pezzo), il file non nasce. `controlla` riceve le impronte di quello che
    /// si è scritto PRIMA della rinomina: se lancia un errore (dimensione o impronta diverse da quelle attese), il
    /// file non nasce.
    @discardableResult
    public func scriviNuovo(_ componenti: [String], parte: String, modifica: Istante?,
                            controlla: ((ImprontaFile) throws -> Void)? = nil,
                            produci: (_ scrivi: ([UInt8]) throws -> Void) throws -> Void) throws -> ImprontaFile {
        try Recinto.controlla(componenti)
        guard Recinto.nomeSemplice(parte), parte.hasPrefix(Recinto.prefissoTemporaneo) else {
            throw ErroreRecinto.percorsoNonValido(parte)
        }
        let cartella = try apriCartella(Array(componenti.dropLast()), crea: true)
        let nome = componenti.last!
        if try Recinto.tipo(in: cartella.fd, nome) != .nessuna {
            throw ErroreRecinto.esisteGia(componenti.joined(separator: "/"))
        }
        let fd = openat(cartella.fd, parte, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o644)
        guard fd >= 0 else {
            let e = errno
            if e == EEXIST { throw ErroreRecinto.esisteGia((Array(componenti.dropLast()) + [parte]).joined(separator: "/")) }
            throw ErroreRecinto.sistema("creo il file temporaneo per «\(componenti.joined(separator: "/"))»", e)
        }
        var aperto = true
        var rinominato = false
        do {
            var sha = SHA256()
            var crc = CalcoloCRC()
            var dim: UInt64 = 0
            try produci { pezzo in
                try Recinto.scriviTutto(fd, pezzo)
                sha.aggiungi(pezzo)
                crc.aggiungi(pezzo)
                dim += UInt64(pezzo.count)
            }
            if let m = modifica {
                var tempi = [timespec(tv_sec: Int(m.secondi), tv_nsec: m.nano), timespec(tv_sec: Int(m.secondi), tv_nsec: m.nano)]
                if futimens(fd, &tempi) != 0 { throw ErroreRecinto.sistema("imposto la data di modifica", errno) }
            }
            let impronta = ImprontaFile(dim: dim, sha256: SHA256.esadecimale(impronta: sha.fine()),
                                        crc: String(format: "%08x", crc.valore))
            try controlla?(impronta)
            try Recinto.scarica(fd)
            close(fd)
            aperto = false
            try rinominaEsclusiva(cartella.fd, parte, nome)
            rinominato = true
            try Recinto.scaricaCartella(cartella.fd)
            return impronta
        } catch let e as InterruzioneSimulata {
            // prova: come se la corrente mancasse qui, il temporaneo resta com'è
            if aperto { close(fd) }
            throw e
        } catch {
            if aperto { close(fd) }
            if !rinominato { _ = Recinto.togliNome(cartella.fd, parte, cartellaVuota: false) }   // il temporaneo è nostro
            throw error
        }
    }

    /// Rinomina `da` in `a` nella stessa cartella senza mai sovrascrivere (vedi in cima al file).
    func rinominaEsclusiva(_ cartella: Int32, _ da: String, _ a: String) throws {
        var modi: [ModoRinomina]
        if let f = modoForzato {
            modi = [f]
        } else {
            #if os(macOS)
            modi = [.renameExcl, .collegamento, .controllo]
            #else
            modi = [.collegamento, .controllo]
            #endif
        }
        for modo in modi {
            switch modo {
            case .renameExcl:
                #if os(macOS)
                if renameatx_np(cartella, da, cartella, a, UInt32(RENAME_EXCL)) == 0 {
                    modoUsato = modo
                    return
                }
                let e = errno
                if e == EEXIST { throw ErroreRecinto.esisteGia(a) }
                if e == ENOTSUP || e == EINVAL { continue }   // il disco non conosce RENAME_EXCL: provo il modo dopo
                throw ErroreRecinto.sistema("rinomino «\(da)» in «\(a)»", e)
                #else
                continue
                #endif
            case .collegamento:
                if linkat(cartella, da, cartella, a, 0) == 0 {
                    modoUsato = modo
                    let e = Recinto.togliNome(cartella, da, cartellaVuota: false)   // il nome temporaneo, nostro
                    if e != 0 { throw ErroreRecinto.sistema("tolgo il nome temporaneo «\(da)»", e) }
                    return
                }
                let e = errno
                if e == EEXIST { throw ErroreRecinto.esisteGia(a) }
                if e == EPERM || e == ENOTSUP || e == EOPNOTSUPP || e == ENOSYS || e == EMLINK { continue }
                throw ErroreRecinto.sistema("collego «\(da)» a «\(a)»", e)
            case .controllo:
                if try Recinto.tipo(in: cartella, a) != .nessuna { throw ErroreRecinto.esisteGia(a) }
                if renameat(cartella, da, cartella, a) == 0 {
                    modoUsato = modo
                    return
                }
                throw ErroreRecinto.sistema("rinomino «\(da)» in «\(a)»", errno)
            }
        }
        throw ErroreRecinto.nonSupportato("questo disco non sa rinominare un file senza rischiare di sovrascriverne un altro")
    }

    // MARK: - rilettura

    /// Rilegge un file della destinazione (senza seguire collegamenti) e ne passa i byte a pezzi.
    /// Sul Mac senza la cache del sistema (F_NOCACHE): si legge davvero quello che c'è sul disco.
    public func leggi(_ componenti: [String], _ ricevi: ([UInt8]) throws -> Void) throws {
        try Recinto.controlla(componenti)
        let cartella = try apriCartella(Array(componenti.dropLast()), crea: false)
        let fd = openat(cartella.fd, componenti.last!, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else {
            let e = errno
            if e == ELOOP { throw ErroreRecinto.fuoriDallaDestinazione(componenti.joined(separator: "/")) }
            throw ErroreRecinto.sistema("apro «\(componenti.joined(separator: "/"))»", e)
        }
        defer { close(fd) }
        var st = stat()
        guard fstat(fd, &st) == 0, st.st_mode & S_IFMT == S_IFREG else {
            throw ErroreRecinto.fuoriDallaDestinazione(componenti.joined(separator: "/"))
        }
        try Recinto.scorri(fd: fd, componenti.joined(separator: "/"), ricevi)
    }

    /// Legge un file già aperto dall'inizio alla fine, a pezzi (sul Mac senza la cache del sistema).
    static func scorri(fd: Int32, _ descrizione: String, _ ricevi: ([UInt8]) throws -> Void) throws {
        #if os(macOS)
        _ = fcntl(fd, F_NOCACHE, 1)
        #endif
        var buffer = [UInt8](repeating: 0, count: 256 * 1024)
        var posizione: off_t = 0
        while true {
            let n = buffer.withUnsafeMutableBytes { pread(fd, $0.baseAddress, $0.count, posizione) }
            if n < 0 {
                if errno == EINTR { continue }
                throw ErroreRecinto.sistema("leggo «\(descrizione)»", errno)
            }
            if n == 0 { return }
            posizione += off_t(n)
            try ricevi(Array(buffer[0..<n]))
        }
    }

    /// Rilegge un file e ne calcola dimensione, SHA-256 e CRC-32.
    public func impronta(_ componenti: [String]) throws -> ImprontaFile {
        var calcolo = CalcoloImpronta()
        try leggi(componenti) { calcolo.aggiungi($0) }
        return calcolo.fine()
    }

    /// Dimensione, SHA-256 e CRC-32 di un file già aperto.
    static func impronta(fd: Int32, _ descrizione: String) throws -> ImprontaFile {
        var calcolo = CalcoloImpronta()
        try scorri(fd: fd, descrizione) { calcolo.aggiungi($0) }
        return calcolo.fine()
    }

    // MARK: - temporanei e dati di lavoro

    /// Scrive un file dei dati di lavoro in «.riordino/». Senza `sostituisci` nasce una volta sola (come i file del
    /// risultato); con `sostituisci` (il rapporto, rifatto a ogni giro) prende il posto della versione vecchia.
    public func scriviDatoDiLavoro(_ nome: String, _ byte: [UInt8], sostituisci: Bool) throws {
        guard Recinto.nomeSemplice(nome), !nome.hasPrefix(Recinto.prefissoTemporaneo), nome.utf8.count <= 64 else {
            throw ErroreRecinto.percorsoNonValido(nome)
        }
        let parte = Recinto.prefissoTemporaneo + "lavoro-" + nome
        try togliTemporaneo(cartella: [Recinto.cartellaLavoro], nome: parte)   // resto di un giro interrotto
        if !sostituisci {
            try scriviNuovo([Recinto.cartellaLavoro, nome], parte: parte, modifica: nil) { try $0(byte) }
            return
        }
        let cartella = try apriCartella([Recinto.cartellaLavoro], crea: true)
        let fd = openat(cartella.fd, parte, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o644)
        guard fd >= 0 else { throw ErroreRecinto.sistema("creo «\(Recinto.cartellaLavoro)/\(parte)»", errno) }
        do {
            try Recinto.scriviTutto(fd, byte)
            try Recinto.scarica(fd)
        } catch {
            close(fd)
            _ = Recinto.togliNome(cartella.fd, parte, cartellaVuota: false)   // il temporaneo è nostro
            throw error
        }
        close(fd)
        if renameat(cartella.fd, parte, cartella.fd, nome) != 0 {
            let e = errno
            _ = Recinto.togliNome(cartella.fd, parte, cartellaVuota: false)
            throw ErroreRecinto.sistema("salvo «\(Recinto.cartellaLavoro)/\(nome)»", e)
        }
        try Recinto.scaricaCartella(cartella.fd)
    }

    /// Apre un file di «.riordino/» per aggiungere righe in fondo (il registro). Rifiuta un file con più nomi sul disco
    /// (collegamento fisico: potrebbe essere un file di qualcun altro). Se l'ultima riga è stata tagliata da
    /// un'interruzione, la chiude con un a capo: le righe nuove restano intere.
    public func apriInAggiunta(_ nome: String) throws -> FileInAggiunta {
        guard Recinto.nomeSemplice(nome), !nome.hasPrefix(Recinto.prefissoTemporaneo) else {
            throw ErroreRecinto.percorsoNonValido(nome)
        }
        let cartella = try apriCartella([Recinto.cartellaLavoro], crea: true)
        let fd = openat(cartella.fd, nome, O_WRONLY | O_APPEND | O_CREAT | O_NOFOLLOW | O_CLOEXEC, 0o644)
        guard fd >= 0 else {
            let e = errno
            if e == ELOOP { throw ErroreRecinto.fuoriDallaDestinazione("\(Recinto.cartellaLavoro)/\(nome)") }
            throw ErroreRecinto.sistema("apro «\(Recinto.cartellaLavoro)/\(nome)»", e)
        }
        let file = FileInAggiunta(fd: fd)
        var st = stat()
        guard fstat(fd, &st) == 0, st.st_mode & S_IFMT == S_IFREG, st.st_nlink == 1 else {
            throw ErroreRecinto.fuoriDallaDestinazione("\(Recinto.cartellaLavoro)/\(nome)")
        }
        if st.st_size == 0 {
            try Recinto.scaricaCartella(cartella.fd)
        } else {
            // l'ultimo byte: se non è un a capo, la riga è stata tagliata
            let lettura = openat(cartella.fd, nome, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
            if lettura >= 0 {
                defer { close(lettura) }
                var ultimo: UInt8 = 0
                if pread(lettura, &ultimo, 1, off_t(st.st_size - 1)) == 1, ultimo != 0x0A {
                    try file.aggiungi([0x0A], scarica: true)
                }
            }
        }
        return file
    }

    /// Blocca la destinazione per questa esecuzione (`.riordino/blocco`, flock). Se un'altra esecuzione la tiene:
    /// `ErroreRecinto.occupato`. Sui dischi che non sanno bloccare si va avanti senza blocco (`attivo` falso).
    public func blocca() throws -> BloccoDestinazione {
        let cartella = try apriCartella([Recinto.cartellaLavoro], crea: true)
        let fd = openat(cartella.fd, "blocco", O_RDWR | O_CREAT | O_NOFOLLOW | O_CLOEXEC, 0o644)
        guard fd >= 0 else { throw ErroreRecinto.sistema("apro «\(Recinto.cartellaLavoro)/blocco»", errno) }
        if flock(fd, LOCK_EX | LOCK_NB) != 0 {
            let e = errno
            if e == EWOULDBLOCK || e == EAGAIN {
                close(fd)
                throw ErroreRecinto.occupato
            }
            return BloccoDestinazione(fd: fd, attivo: false)
        }
        return BloccoDestinazione(fd: fd, attivo: true)
    }

    /// Un'altra esecuzione tiene il blocco della destinazione adesso? Solo lettura: non crea «blocco» se non c'è
    /// (serve all'anteprima dell'annullamento, che non deve toccare nulla).
    public func occupato() -> Bool {
        guard let cartella = try? apriCartella([Recinto.cartellaLavoro], crea: false) else { return false }
        let fd = openat(cartella.fd, "blocco", O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        if flock(fd, LOCK_SH | LOCK_NB) != 0 {
            let e = errno
            return e == EWOULDBLOCK || e == EAGAIN
        }
        _ = flock(fd, LOCK_UN)
        return false
    }

    // MARK: - cloni (solo Mac, APFS)

    /// Clona il file `da` (già nella destinazione) in `a`, che non deve esistere (spec D4: le viste su APFS sono
    /// cloni, che non occupano spazio). Solo sul Mac; altrove, o se il disco non sa clonare, `nonSupportato`.
    public func clona(da: [String], a: [String]) throws {
        try Recinto.controlla(da)
        try Recinto.controlla(a)
        #if os(macOS)
        let origine = try apriCartella(Array(da.dropLast()), crea: false)
        let arrivo = try apriCartella(Array(a.dropLast()), crea: true)
        if clonefileat(origine.fd, da.last!, arrivo.fd, a.last!, UInt32(CLONE_NOFOLLOW)) != 0 {
            let e = errno
            if e == EEXIST { throw ErroreRecinto.esisteGia(a.joined(separator: "/")) }
            if e == ENOTSUP || e == EXDEV || e == EOPNOTSUPP {
                throw ErroreRecinto.nonSupportato("questo disco non sa fare i cloni")
            }
            throw ErroreRecinto.sistema("clono «\(da.joined(separator: "/"))»", e)
        }
        try Recinto.scaricaCartella(arrivo.fd)
        #else
        throw ErroreRecinto.nonSupportato("i cloni ci sono solo sul Mac (APFS)")
        #endif
    }

    // MARK: - aiuti di basso livello

    /// Scrive tutti i byte (anche se il sistema ne accetta meno per volta).
    static func scriviTutto(_ fd: Int32, _ byte: [UInt8]) throws {
        guard !byte.isEmpty else { return }
        try byte.withUnsafeBytes { p in
            var fatti = 0
            while fatti < p.count {
                let n = write(fd, p.baseAddress! + fatti, p.count - fatti)
                if n < 0 {
                    if errno == EINTR { continue }
                    throw ErroreRecinto.sistema("scrivo sul disco", errno)
                }
                fatti += n
            }
        }
    }

    /// Porta i dati sul disco. Sul Mac F_FULLFSYNC, che chiede anche al disco di svuotare la sua memoria interna
    /// (fsync da solo non basta se manca la corrente); se il disco non lo conosce (rete, exFAT…), fsync.
    static func scarica(_ fd: Int32) throws {
        #if os(macOS)
        if fcntl(fd, F_FULLFSYNC) == 0 { return }
        #endif
        while fsync(fd) != 0 {
            if errno == EINTR { continue }
            throw ErroreRecinto.sistema("porto i dati sul disco", errno)
        }
    }

    /// Porta sul disco i nomi di una cartella (un file appena rinominato, una cartella appena creata).
    static func scaricaCartella(_ fd: Int32) throws {
        while fsync(fd) != 0 {
            let e = errno
            if e == EINTR { continue }
            // alcuni file system non permettono fsync su una cartella: i dati del file sono già al sicuro
            if e == EINVAL || e == ENOTSUP || e == EOPNOTSUPP || e == EBADF { return }
            throw ErroreRecinto.sistema("porto sul disco i nomi della cartella", e)
        }
    }
}
