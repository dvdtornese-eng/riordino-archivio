// RimozioneControllata.swift
// La RIMOZIONE CONTROLLATA (spec § 18: «ogni funzione che rimuove file passa da un solo punto del codice»).
// Qui, e solo qui, c'è la chiamata del motore che toglie un nome dal disco (`togliNome`, cioè unlinkat). Ci si
// arriva da queste strade, tutte dentro il Recinto (quindi solo dentro la destinazione, aprendo le cartelle un nome
// alla volta dalla radice, senza seguire i collegamenti simbolici):
//  1. il Recinto stesso, per i suoi temporanei appena creati (scrittura fallita, rinomina con collegamento fisico,
//     dati di lavoro): file che la stessa funzione ha appena creato con O_EXCL;
//  2. `togliTemporaneo`: un temporaneo del programma («.riordino-parte-…»), solo file normali; con il registro
//     (annullamento) solo se il registro lo nomina, con le righe «togli» → «tolto»;
//  3. `togliScritto`: un file che il registro dice SCRITTO dal programma (annullamento della copia nuova), con
//     tutti i controlli scritti sopra la funzione e le righe «togli» (portata sul disco PRIMA) → «tolto»;
//  4. `togliCartellaVuota`: una cartella sopra un percorso scritto dal programma, solo se è vuota;
//  e `togliRapportoHTML`: «RAPPORTO.html» all'annullamento, solo se è identico all'ultimo scritto dal programma,
//     con le righe «togli» → «tolto» (azione «rapporto»).
// Nella copia nuova mai il backup (il Recinto rifiuta una destinazione dentro il backup o che lo contiene), mai
// `.riordino/` (la storia), mai un file che il registro non nomina, mai un file cambiato dopo la copia.
//
// RIORDINO SUL POSTO (passo 6): due strade in più, le sole che toccano il backup:
//  5. `togliZipSvuotato`: uno zip del backup il cui contenuto è TUTTO nella destinazione, verificato. Solo con il
//     consenso registrato (`ConsensoRegistrato`, che nasce solo dalla riga «consenso» del registro), solo se i
//     controlli passati da chi chiama tornano (elenco dello zip riletto adesso = file del piano, ogni file riletto
//     nella destinazione con la sua impronta), solo se lo zip non è cambiato mentre lo si controllava, con le righe
//     «togli» (sul disco PRIMA) → «tolto». Si toglie davvero (spec D3): lo spazio serve subito;
//  6. `togliDoppioNome`: un file che ha DUE nomi (collegamento fisico fatto, nome vecchio non ancora tolto: uno
//     spostamento interrotto) perde quello vecchio, solo se i due nomi portano allo stesso file (stesso disco e
//     numero). Non si perde nessun byte: il file resta con l'altro nome.
// Nessun'altra parte del motore toglie qualcosa: lo controlla la prova RecintoTests.testSoloIlRecintoScrive.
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
    /// Con `lato: .backup` (solo annullamento sul posto) il temporaneo è nel backup e il registro deve nominarlo in
    /// una riga «ricrea».
    @discardableResult
    public func togliTemporaneo(cartella componenti: [String], nome: String, registro: Registro? = nil,
                                lato: Lato = .destinazione) throws -> Bool {
        let percorso = (componenti + [nome]).joined(separator: "/")
        guard Recinto.nomeSemplice(nome), nome.hasPrefix(Recinto.prefissoTemporaneo) else {
            throw ErroreRecinto.nonUnTemporaneo(percorso)
        }
        if lato == .backup {
            guard let r = registro, r.lettura.temporaneiNelBackup.contains(percorso) else {
                throw NonTolto("il registro non nomina il temporaneo «\(percorso)» nel backup: non lo tolgo")
            }
        } else if let r = registro {
            guard componenti.first != Recinto.cartellaLavoro, r.lettura.temporanei.contains(percorso) else {
                throw NonTolto("il registro non nomina il temporaneo «\(percorso)»: non lo tolgo")
            }
        }
        let cartella: CartellaAperta
        do {
            cartella = try apriCartella(componenti, crea: false, lato: lato)
        } catch ErroreRecinto.sistema(_, let e) where e == ENOENT {
            return false
        }
        switch try Recinto.tipo(in: cartella.fd, nome) {
        case .nessuna: return false
        case .file: break
        case .cartella, .altro: throw ErroreRecinto.nonUnTemporaneo(percorso)
        }
        let azione = lato == .backup ? "temporaneo-nel-backup" : "temporaneo"
        if let r = registro {
            try r.scrivi(RigaRegistro(t: r.adesso(), fase: .togli, azione: azione, a: percorso), scarica: true)
        }
        let e = Recinto.togliNome(cartella.fd, nome, cartellaVuota: false)
        if e != 0 && e != ENOENT { throw ErroreRecinto.sistema("tolgo il temporaneo «\(nome)»", e) }
        try Recinto.scaricaCartella(cartella.fd)
        if let r = registro {
            try r.scrivi(RigaRegistro(t: r.adesso(), fase: .tolto, azione: azione, a: percorso), scarica: false)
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

    // MARK: - la pagina del rapporto (annullamento)

    /// Toglie «RAPPORTO.html», SOLO se è ancora esattamente la pagina scritta dal programma. Righe «togli» (sul disco
    /// PRIMA) → «tolto», con `azione` «rapporto». Restituisce falso se non c'è o non è del programma.
    func togliRapportoHTML(registro: Registro) throws -> Bool {
        let nome = RapportoHTML.nomeFile
        guard let prima = try stato([nome]), try statoRapportoHTML() == .nostra,
              let dopo = try stato([nome]), Recinto.stessoFile(prima, dopo) else {
            return false
        }
        let cartella = try apriCartella([], crea: false)
        try registro.scrivi(RigaRegistro(t: registro.adesso(), fase: .togli, azione: "rapporto", a: nome), scarica: true)
        let e = Recinto.togliNome(cartella.fd, nome, cartellaVuota: false)
        if e != 0 && e != ENOENT { throw ErroreRecinto.sistema("tolgo «\(nome)»", e) }
        try Recinto.scaricaCartella(cartella.fd)
        try registro.scrivi(RigaRegistro(t: registro.adesso(), fase: .tolto, azione: "rapporto", a: nome), scarica: false)
        return true
    }

    // MARK: - zip svuotati (riordino sul posto)

    /// Toglie uno zip del BACKUP che il riordino sul posto ha svuotato (spec § 9.2, D3), SOLO se:
    ///  1. il percorso è del backup (mai nella cartella del risultato né in «.riordino») e finisce in «.zip»;
    ///  2. c'è il consenso di questo giro, scritto nel registro (`consenso` nasce solo da lì);
    ///  3. è un file normale (non un collegamento), aperto senza seguire collegamenti;
    ///  4. `controlla` non lancia errori: chi chiama ci rilegge l'elenco dello zip e, nella destinazione, ogni file che
    ///     ne è uscito (o il file tenuto, per i doppioni), con le impronte del registro;
    ///  5. lo zip non è cambiato né è stato sostituito mentre lo si controllava (stesso file, stesse date);
    ///  6. riga «togli» (azione «zip») portata sul disco PRIMA di toglierlo; poi lo zip; poi lo scarico della
    ///     cartella; poi la riga «tolto».
    /// Se un controllo non torna: `NonTolto` con il motivo, e lo zip resta dov'è.
    /// `interrompi` (solo prove): si ferma subito dopo aver tolto lo zip, prima della riga «tolto».
    func togliZipSvuotato(_ componenti: [String], consenso: ConsensoRegistrato, registro: Registro,
                          controlla: () throws -> Void, interrompi: Bool = false) throws {
        try Recinto.controlla(componenti)
        try controllaNelBackup(componenti)
        let percorso = componenti.joined(separator: "/")
        guard Percorsi.estensione(componenti.last!) == "zip" else {
            throw NonTolto("«\(percorso)» non è uno zip: non lo tolgo")
        }
        guard consenso.parola == Registro.parolaConsenso, registro.lettura.consensi.contains(consenso.giro) else {
            throw NonTolto("nel registro non c'è il consenso di questo giro: non tolgo «\(percorso)»")
        }
        let cartella: CartellaAperta
        do {
            cartella = try apriCartella(Array(componenti.dropLast()), crea: false, lato: .backup)
        } catch ErroreRecinto.fuoriDallaDestinazione(let p) {
            throw NonTolto("«\(p)» non è una cartella vera (forse un collegamento): non tolgo «\(percorso)»")
        }
        let nome = componenti.last!
        let fd = openat(cartella.fd, nome, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard fd >= 0 else {
            let e = errno
            if e == ELOOP { throw NonTolto("«\(percorso)» è un collegamento: non lo tocco") }
            throw ErroreRecinto.sistema("apro «\(percorso)»", e)
        }
        defer { close(fd) }
        var prima = stat()
        guard fstat(fd, &prima) == 0 else { throw ErroreRecinto.sistema("guardo «\(percorso)»", errno) }
        guard prima.st_mode & S_IFMT == S_IFREG else { throw NonTolto("«\(percorso)» non è un file normale: non lo tocco") }
        try controlla()
        var ora = stat()
        guard fstatat(cartella.fd, nome, &ora, AT_SYMLINK_NOFOLLOW) == 0, Recinto.stessoFile(prima, ora) else {
            throw NonTolto("«\(percorso)» è cambiato mentre lo controllavo: non lo tolgo")
        }
        try registro.scrivi(RigaRegistro(t: registro.adesso(), fase: .togli, azione: "zip", da: percorso,
                                         dim: UInt64(ora.st_size)), scarica: true)
        let e = Recinto.togliNome(cartella.fd, nome, cartellaVuota: false)
        if e != 0 && e != ENOENT { throw ErroreRecinto.sistema("tolgo «\(percorso)»", e) }
        try Recinto.scaricaCartella(cartella.fd)
        if interrompi { throw InterruzioneSimulata() }
        try registro.scrivi(RigaRegistro(t: registro.adesso(), fase: .tolto, azione: "zip", da: percorso), scarica: true)
    }

    // MARK: - due nomi dello stesso file (spostamento interrotto)

    /// Uno spostamento fatto con il collegamento fisico si è fermato fra il collegamento e la rimozione del nome
    /// vecchio: lo stesso file ha un nome nel backup e uno nella destinazione. Toglie il nome dalla parte `togli`,
    /// SOLO se tutti e due sono file normali e portano allo stesso file (stesso disco, stesso numero): il file resta,
    /// con l'altro nome. Restituisce falso (e non tocca nulla) se non sono lo stesso file.
    func togliDoppioNome(nelBackup b: [String], nellaDestinazione d: [String], togli: Lato) throws -> Bool {
        try Recinto.controlla(b)
        try Recinto.controlla(d)
        try controllaNelBackup(b)
        guard d.first != Recinto.cartellaLavoro else { throw ErroreRecinto.percorsoNonValido(d.joined(separator: "/")) }
        let cb = try apriCartella(Array(b.dropLast()), crea: false, lato: .backup)
        let cd = try apriCartella(Array(d.dropLast()), crea: false, lato: .destinazione)
        var sb = stat(), sd = stat()
        guard fstatat(cb.fd, b.last!, &sb, AT_SYMLINK_NOFOLLOW) == 0, fstatat(cd.fd, d.last!, &sd, AT_SYMLINK_NOFOLLOW) == 0,
              sb.st_mode & S_IFMT == S_IFREG, sd.st_mode & S_IFMT == S_IFREG,
              sb.st_dev == sd.st_dev, sb.st_ino == sd.st_ino, sb.st_nlink >= 2 else {
            return false
        }
        let (cartella, nome) = togli == .backup ? (cb, b.last!) : (cd, d.last!)
        let e = Recinto.togliNome(cartella.fd, nome, cartellaVuota: false)
        if e != 0 { throw ErroreRecinto.sistema("tolgo il nome doppio «\(nome)»", e) }
        try Recinto.scaricaCartella(cartella.fd)
        return true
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

    /// Stesso file con gli stessi dati dopo una rinomina (che cambia solo la data di stato): stesso disco, stesso
    /// numero, stessa dimensione, stessa data di modifica.
    static func stessiDati(_ a: stat, _ b: stat) -> Bool {
        #if canImport(Darwin)
        let ma = (a.st_mtimespec.tv_sec, a.st_mtimespec.tv_nsec), mb = (b.st_mtimespec.tv_sec, b.st_mtimespec.tv_nsec)
        #else
        let ma = (a.st_mtim.tv_sec, a.st_mtim.tv_nsec), mb = (b.st_mtim.tv_sec, b.st_mtim.tv_nsec)
        #endif
        return a.st_dev == b.st_dev && a.st_ino == b.st_ino && a.st_size == b.st_size && ma == mb
    }
}
