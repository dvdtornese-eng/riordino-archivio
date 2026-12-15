// RimozioneControllata.swift
// La RIMOZIONE CONTROLLATA (spec § 18: «ogni funzione che rimuove file passa da un solo punto del codice»).
// Qui, e solo qui, c'è la chiamata del motore che toglie un nome dal disco (`togliNome`, cioè unlinkat). Ci si
// arriva da quattro strade, tutte dentro il Recinto (quindi solo dentro la destinazione, aprendo le cartelle un nome
// alla volta dalla radice, senza seguire i collegamenti simbolici):
//  1. il Recinto stesso, per i suoi temporanei appena creati (scrittura fallita, rinomina con collegamento fisico,
//     dati di lavoro): file che la stessa funzione ha appena creato con O_EXCL;
//  2. `togliTemporaneo`: un temporaneo del programma («.riordino-parte-…»), solo file normali; con il registro
//     (annullamento) solo se il registro lo nomina, con le righe «togli» → «tolto»;
//  3. `togliScritto`: un file che il registro dice SCRITTO dal programma (annullamento della copia nuova), con
//     tutti i controlli scritti sopra la funzione e le righe «togli» (portata sul disco PRIMA) → «tolto»;
//  4. `togliCartellaVuota`: una cartella sopra un percorso scritto dal programma, solo se è vuota.
// Mai il backup (il Recinto rifiuta una destinazione dentro il backup o che lo contiene), mai `.riordino/` (la
// storia), mai un file che il registro non nomina, mai un file cambiato dopo la copia. Nessun'altra parte del
// motore toglie qualcosa: lo controlla la prova RecintoTests.testSoloIlRecintoScrive.
//
// Si toglie davvero (unlink), non nel Cestino: sul Mac il Cestino di un disco esterno non libera spazio finché non
// si svuota (spec § 3.3), su Linux non c'è, e quello che si toglie è una COPIA il cui originale è ancora nel backup,
// controllato byte per byte (SHA-256) un attimo prima. Vedi LEGGIMI.md, «Passo 5».

import Foundation
#if canImport(Glibc)
import Glibc
#elseif canImport(Darwin)
import Darwin
#endif

/// Perché un file non si è tolto: resta dov'è e va fra quelli «da controllare».
public struct NonTolto: Error, Sendable, Equatable, CustomStringConvertible {
    public let description: String
    public init(_ motivo: String) { description = motivo }
}

/// Quello che il registro sa di un file scritto dal programma: la dimensione e, quando si conoscono, l'impronta
/// SHA-256 e il CRC-32. Il file si toglie solo se è ancora così.
public struct AttesaRimozione: Sendable, Equatable {
    public let dim: UInt64
    public let sha256: String?
    public let crc: String?

    public init(dim: UInt64, sha256: String?, crc: String?) {
        self.dim = dim
        self.sha256 = sha256
        self.crc = crc
    }
}

/// Com'è andata con una cartella vuota.
public enum EsitoCartella: Sendable, Equatable {
    case tolta
    /// Dentro c'è ancora qualcosa (un file dell'utente, un file non tolto): resta.
    case nonVuota
    case assente
    /// Al suo posto c'è un file o un collegamento: non si tocca.
    case nonCartella
}

extension Recinto {

    /// L'UNICA chiamata del motore che toglie un nome dal disco. Restituisce 0, oppure il codice errno.
    /// Con `cartellaVuota` toglie una cartella, e il sistema rifiuta da solo se dentro c'è qualcosa.
    static func togliNome(_ cartella: Int32, _ nome: String, cartellaVuota: Bool) -> Int32 {
        unlinkat(cartella, nome, cartellaVuota ? AT_REMOVEDIR : 0) == 0 ? 0 : errno
    }

    // MARK: - temporanei

    /// Toglie un temporaneo del programma: solo nomi «.riordino-parte-…», solo file normali (mai cartelle o
    /// collegamenti). Se non c'è, non fa nulla e restituisce falso. Con il `registro` (annullamento) il temporaneo
    /// deve essere nominato da una riga «intento», e la rimozione si scrive: «togli» (sul disco) → «tolto».
    @discardableResult
    public func togliTemporaneo(cartella componenti: [String], nome: String, registro: Registro? = nil) throws -> Bool {
        let percorso = (componenti + [nome]).joined(separator: "/")
        guard Recinto.nomeSemplice(nome), nome.hasPrefix(Recinto.prefissoTemporaneo) else {
            throw ErroreRecinto.nonUnTemporaneo(percorso)
        }
        if let r = registro {
            guard componenti.first != Recinto.cartellaLavoro, r.lettura.temporanei.contains(percorso) else {
                throw NonTolto("il registro non nomina il temporaneo «\(percorso)»: non lo tolgo")
            }
        }
        let cartella: CartellaAperta
        do {
            cartella = try apriCartella(componenti, crea: false)
        } catch ErroreRecinto.sistema(_, let e) where e == ENOENT {
            return false
        }
        switch try Recinto.tipo(in: cartella.fd, nome) {
        case .nessuna: return false
        case .file: break
        case .cartella, .altro: throw ErroreRecinto.nonUnTemporaneo(percorso)
        }
        if let r = registro {
            try r.scrivi(RigaRegistro(t: r.adesso(), fase: .togli, azione: "temporaneo", a: percorso), scarica: true)
        }
        let e = Recinto.togliNome(cartella.fd, nome, cartellaVuota: false)
        if e != 0 && e != ENOENT { throw ErroreRecinto.sistema("tolgo il temporaneo «\(nome)»", e) }
        try Recinto.scaricaCartella(cartella.fd)
        if let r = registro {
            try r.scrivi(RigaRegistro(t: r.adesso(), fase: .tolto, azione: "temporaneo", a: percorso), scarica: false)
        }
        return e == 0
    }

    // MARK: - file scritti dal programma (annullamento)

    /// Toglie un file che il programma ha scritto, SOLO se tutti questi controlli vanno bene (altrimenti `NonTolto`
    /// con il motivo, e il file resta com'è):
    ///  1. il percorso è fatto di nomi semplici, non è in `.riordino/`, e si apre dalla radice della destinazione
    ///     senza seguire collegamenti (una cartella sostituita da un collegamento che porta fuori: rifiutato);
    ///  2. il registro lo nomina come scritto da questa operazione (riga «intento» con lo stesso percorso);
    ///  3. è un file normale (non un collegamento, non una cartella), e non cambia mentre lo si rilegge;
    ///  4. dimensione, SHA-256 e CRC-32 sono quelli che il registro dice scritti (`attesa`);
    ///  5. `originale` (se c'è) controlla che l'originale sia ancora nel backup, uguale: riceve l'impronta appena
    ///     letta e lancia un errore se non va;
    ///  6. il nome porta ancora allo stesso file (nessuno l'ha sostituito nel frattempo);
    ///  7. riga «togli» nel registro, portata sul disco PRIMA di togliere; poi il file; poi lo scarico della
    ///     cartella; poi la riga «tolto».
    /// Restituisce l'impronta del file tolto, o nil se il file non c'era (niente da fare, niente scritto).
    /// `interrompi` (solo prove): si ferma subito dopo aver tolto il file, prima della riga «tolto».
    func togliScritto(_ componenti: [String], chiave: ChiaveOperazione, attesa: AttesaRimozione, registro: Registro,
                      originale: ((ImprontaFile) throws -> Void)?, interrompi: Bool = false) throws -> ImprontaFile? {
        try Recinto.controlla(componenti)
        let percorso = componenti.joined(separator: "/")
        guard componenti.first != Recinto.cartellaLavoro else {
            throw NonTolto("«\(percorso)» è nei dati di lavoro del programma: non lo tolgo")
        }
        guard registro.lettura.scritti[percorso] == chiave else {
            throw NonTolto("il registro non dice che «\(percorso)» l'ha scritto il programma: non lo tolgo")
        }
        let cartella: CartellaAperta
        do {
            cartella = try apriCartella(Array(componenti.dropLast()), crea: false)
        } catch ErroreRecinto.sistema(_, let e) where e == ENOENT {
            return nil
        } catch ErroreRecinto.fuoriDallaDestinazione(let p) {
            throw NonTolto("«\(p)» non è più una cartella vera (forse un collegamento che porta fuori): non la seguo e "
                + "non tolgo «\(percorso)»")
        }
        let nome = componenti.last!
        let fd = openat(cartella.fd, nome, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard fd >= 0 else {
            let e = errno
            if e == ENOENT { return nil }
            if e == ELOOP { throw NonTolto("al posto di «\(percorso)» c'è un collegamento: non lo tocco") }
            throw ErroreRecinto.sistema("apro «\(percorso)»", e)
        }
        defer { close(fd) }
        var prima = stat()
        guard fstat(fd, &prima) == 0 else { throw ErroreRecinto.sistema("guardo «\(percorso)»", errno) }
        guard prima.st_mode & S_IFMT == S_IFREG else {
            throw NonTolto("al posto di «\(percorso)» c'è una cartella o un file speciale: non lo tocco")
        }
        let impronta = try Recinto.impronta(fd: fd, percorso)
        var dopo = stat()
        guard fstat(fd, &dopo) == 0, Recinto.stessoFile(prima, dopo), UInt64(dopo.st_size) == impronta.dim else {
            throw NonTolto("«\(percorso)» è cambiato mentre lo rileggevo: non lo tolgo")
        }
        if impronta.dim != attesa.dim {
            throw NonTolto("«\(percorso)» ha una dimensione diversa da quella scritta dal programma "
                + "(\(impronta.dim) byte invece di \(attesa.dim)): è stato cambiato dopo la copia, non lo tolgo")
        }
        if let s = attesa.sha256, s != impronta.sha256 {
            throw NonTolto("«\(percorso)» non è più quello scritto dal programma (impronta SHA-256 diversa): "
                + "è stato cambiato o sostituito dopo la copia, non lo tolgo")
        }
        if let c = attesa.crc, c != impronta.crc {
            throw NonTolto("«\(percorso)» non è quello che il programma doveva scrivere (CRC diverso): non lo tolgo")
        }
        try originale?(impronta)
        var ora = stat()
        guard fstatat(cartella.fd, nome, &ora, AT_SYMLINK_NOFOLLOW) == 0, ora.st_dev == dopo.st_dev,
              ora.st_ino == dopo.st_ino, Recinto.stessoFile(ora, dopo) else {
            throw NonTolto("«\(percorso)» è stato sostituito mentre lo controllavo: non lo tolgo")
        }
        try registro.scrivi(RigaRegistro(chiave, t: registro.adesso(), fase: .togli, a: percorso, dim: impronta.dim,
                                         sha256: impronta.sha256), scarica: true)
        let e = Recinto.togliNome(cartella.fd, nome, cartellaVuota: false)
        if e != 0 && e != ENOENT { throw ErroreRecinto.sistema("tolgo «\(percorso)»", e) }
        try Recinto.scaricaCartella(cartella.fd)
        if interrompi { throw InterruzioneSimulata() }
        try registro.scrivi(RigaRegistro(chiave, t: registro.adesso(), fase: .tolto), scarica: false)
        return impronta
    }

    // MARK: - cartelle vuote (annullamento)

    /// Toglie una cartella che sta sopra un percorso scritto dal programma (il registro la nomina così), solo se è
    /// vuota: il sistema rifiuta da solo una cartella con dentro qualcosa, e allora resta. Mai la radice, mai
    /// `.riordino/`, mai un collegamento. Dopo: riga «tolto» con `azione` «cartella».
    func togliCartellaVuota(_ componenti: [String], registro: Registro) throws -> EsitoCartella {
        try Recinto.controlla(componenti)
        let percorso = componenti.joined(separator: "/")
        guard componenti.first != Recinto.cartellaLavoro, registro.lettura.cartelle.contains(percorso) else {
            throw NonTolto("il registro non nomina la cartella «\(percorso)»: non la tolgo")
        }
        let genitore: CartellaAperta
        do {
            genitore = try apriCartella(Array(componenti.dropLast()), crea: false)
        } catch ErroreRecinto.sistema(_, let e) where e == ENOENT {
            return .assente
        }
        let nome = componenti.last!
        switch try Recinto.tipo(in: genitore.fd, nome) {
        case .nessuna: return .assente
        case .cartella: break
        case .file, .altro: return .nonCartella
        }
        let e = Recinto.togliNome(genitore.fd, nome, cartellaVuota: true)
        if e == ENOTEMPTY || e == EEXIST { return .nonVuota }
        if e == ENOENT { return .assente }
        if e == ENOTDIR { return .nonCartella }
        if e != 0 { throw ErroreRecinto.sistema("tolgo la cartella vuota «\(percorso)»", e) }
        try Recinto.scaricaCartella(genitore.fd)
        try registro.scrivi(RigaRegistro(t: registro.adesso(), fase: .tolto, azione: "cartella", a: percorso), scarica: false)
        return .tolta
    }

    // MARK: - aiuti

    /// Stesso file, non toccato: stesso disco, stesso numero, stessa dimensione, stesse date di modifica e di stato.
    static func stessoFile(_ a: stat, _ b: stat) -> Bool {
        #if canImport(Darwin)
        let ma = (a.st_mtimespec.tv_sec, a.st_mtimespec.tv_nsec), mb = (b.st_mtimespec.tv_sec, b.st_mtimespec.tv_nsec)
        let ca = (a.st_ctimespec.tv_sec, a.st_ctimespec.tv_nsec), cb = (b.st_ctimespec.tv_sec, b.st_ctimespec.tv_nsec)
        #else
        let ma = (a.st_mtim.tv_sec, a.st_mtim.tv_nsec), mb = (b.st_mtim.tv_sec, b.st_mtim.tv_nsec)
        let ca = (a.st_ctim.tv_sec, a.st_ctim.tv_nsec), cb = (b.st_ctim.tv_sec, b.st_ctim.tv_nsec)
        #endif
        return a.st_dev == b.st_dev && a.st_ino == b.st_ino && a.st_size == b.st_size && ma == mb && ca == cb
    }
}
