// Annullatore.swift
// L'ANNULLATORE della copia nuova (spec § 4.2, § 9.5 regola 3): percorre il registro AL CONTRARIO e toglie dalla
// destinazione esattamente quello che il programma ci ha scritto, così la cartella torna com'era prima della copia.
// In modalità «copia nuova» il backup non è mai stato toccato: annullare vuol dire SOLO togliere dalla destinazione.
//
// Cosa si toglie (e solo questo), un'operazione alla volta, dalla più recente:
//  - i file che il registro dice scritti dal programma (righe «intento» con il loro percorso): i file del piano, le
//    viste clonate (Mac), Viste.html. Ognuno passa dalla RimozioneControllata del Recinto, che lo toglie solo se è
//    ancora quello scritto (dimensione e SHA-256 del registro) e se l'ORIGINALE è ancora nel backup, uguale
//    (riletto adesso, SHA-256). Altrimenti resta, «da controllare», con il motivo;
//  - i temporanei «.riordino-parte-…» rimasti, nominati dal registro;
//  - per ultime, le cartelle che stanno sopra i percorsi scritti, dalla più profonda, solo se sono vuote.
// Cosa non si tocca mai: il backup (si legge soltanto, per controllare gli originali), un file che il registro non
// nomina (per esempio messo dall'utente), un file cambiato o sostituito, `.riordino/` (registro e rapporti restano:
// la storia del lavoro non si cancella, § 9.5 regola 5), la cartella di destinazione stessa.
//
// Senza `esegui` (comando senza --si) è un'ANTEPRIMA: non si scrive nulla, nemmeno nel registro, e non si prende il
// blocco; i controlli sono quelli veloci (cosa c'è al posto di ogni file e la sua dimensione, l'originale presente
// nell'elenco del backup con la stessa dimensione). Le impronte SHA-256 si rileggono solo quando si toglie davvero.
//
// Ripresa: rilanciato, l'annullamento riparte dal registro (idempotente). I file già tolti si saltano; un «togli»
// senza «tolto» (interruzione) si guarda sul disco: se il file non c'è più era stato tolto, altrimenti si ricontrolla
// e si toglie. Un annullamento non parte mai mentre una copia lavora sulla stessa cartella (blocco `.riordino/blocco`),
// e una copia annullata non si riprende più (Esecutore).
//
// Il RIORDINO SUL POSTO si annulla qui anche lui (AnnullaSulPosto.swift): lì i file non sono copie ma gli originali
// spostati, e tornano nel backup invece di essere tolti.

import Foundation

public struct OpzioniAnnullamento: Sendable {
    /// Falso (predefinito): solo anteprima, non si tocca nulla. Vero: si toglie davvero (`riordino annulla --si`).
    public var esegui = false
    /// Dove sta il backup adesso, se non è più dove era durante la copia (`--backup`). Si legge soltanto.
    public var backup: URL?
    /// Solo per le prove: dopo quanti file tolti fermarsi, come se mancasse la corrente (il file è tolto, la riga
    /// «tolto» non è ancora scritta). Sul posto contano anche i file rimessi nel backup e i doppioni rifatti.
    public var interruzione: Int?
    /// Sul posto: lo spazio da lasciare libero sul disco quando si rifanno i doppioni degli zip tolti (sono copie).
    public var margine: UInt64 = Pianificatore.margineDiLavoro
    /// La pausa chiesta dall'interfaccia (spec § 9.5 regola 4, § 10): si guarda fra un file e l'altro; se è accesa
    /// l'annullamento si ferma con `PausaRichiesta` e si riprende rilanciandolo (come dopo un'interruzione).
    public var pausa: RichiestaPausa?
    /// Solo prove: obbliga un modo di rinomina, e si ferma fra collegamento e rimozione del nome vecchio.
    var modoRinomina: ModoRinomina?
    var interrompiDopoCollegamento = false

    public init() {}
}

public enum Annullatore {

    /// Annulla (o, senza `opzioni.esegui`, mostra in anteprima) la copia nuova fatta in `destinazione`.
    /// Se l'annullamento non può cominciare restituisce un rapporto «rifiutato» senza aver toccato nulla.
    /// Lancia `InterruzioneSimulata` solo se le opzioni lo chiedono (prove).
    /// `avanzamento` (facoltativo) riceve, durante il lavoro, i file controllati (tolti, rimessi o lasciati) sul totale.
    public static func annulla(destinazione: URL, opzioni: OpzioniAnnullamento = OpzioniAnnullamento(),
                               avanzamento: ((Avanzamento) -> Void)? = nil) throws -> RapportoAnnullamento {
        let dest = EsameDestinazione.risolvi(destinazione)
        func rifiuta(_ spiegazione: String) -> RapportoAnnullamento {
            RapportoAnnullamento(destinazione: dest.path, stato: .rifiutato, codice: 1,
                                 spiegazione: spiegazione + " Non ho toccato nulla.")
        }

        // 1. c'è una copia del programma da annullare? (solo lettura)
        var cartella: ObjCBool = false
        guard FileManager.default.fileExists(atPath: dest.path, isDirectory: &cartella), cartella.boolValue else {
            return rifiuta("La cartella «\(dest.path)» non esiste.")
        }
        guard let info = Esecutore.esecuzioneIniziata(destinazione: dest) else {
            return rifiuta("In «\(dest.path)» non c'è una copia fatta dal programma (manca o non si legge "
                + ".riordino/\(InfoEsecuzione.nomeFile)): non c'è niente da annullare.")
        }
        let sulPosto = info.modalita == SulPosto.modalita
        guard info.modalita == Esecutore.modalita || sulPosto else {
            return rifiuta("La copia in «\(dest.path)» è stata fatta in un modo che questo programma non sa annullare "
                + "(«\(info.modalita)»).")
        }
        // sul posto il backup è la cartella che contiene il risultato (si spostano insieme)
        let backup = sulPosto ? dest.deletingLastPathComponent()
                              : EsameDestinazione.risolvi(opzioni.backup ?? URL(fileURLWithPath: info.sorgente))
        if sulPosto, let b = opzioni.backup,
           Percorsi.nfc(EsameDestinazione.risolvi(b).path).lowercased() != Percorsi.nfc(backup.path).lowercased() {
            return rifiuta("Nel riordino sul posto il backup è la cartella che contiene il risultato («\(backup.path)»): "
                + "non serve --backup.")
        }

        // 2. il recinto: si lavora solo dentro la destinazione (sul posto anche nel backup che la contiene), senza
        //    creare nulla
        let recinto: Recinto
        do {
            recinto = sulPosto ? try Recinto(sulPosto: backup, destinazione: dest, crea: false)
                               : try Recinto(destinazione: dest, sorgente: backup, crea: false)
        } catch {
            return rifiuta("Non posso lavorare su «\(dest.path)»: \(error).")
        }
        recinto.modoForzato = opzioni.modoRinomina
        recinto.interrompiDopoCollegamento = opzioni.interrompiDopoCollegamento

        // 3. nessun'altra esecuzione su questa cartella (con --si si prende il blocco; l'anteprima guarda soltanto)
        let occupata = "Una copia (o un altro annullamento) sta lavorando su «\(dest.path)» adesso: aspetta che finisca, "
            + "poi rilancia."
        var blocco: BloccoDestinazione?
        if opzioni.esegui {
            do {
                blocco = try recinto.blocca()
            } catch ErroreRecinto.occupato {
                return rifiuta(occupata)
            } catch {
                return rifiuta("Non riesco a bloccare «\(dest.path)» per lavorarci da solo: \(error).")
            }
        } else if recinto.occupato() {
            return rifiuta(occupata)
        }

        return try withExtendedLifetime(blocco) {
            // 4. esecuzione e registro, riletti attraverso il recinto (senza seguire collegamenti)
            let ie: InfoEsecuzione
            let lettura: LetturaRegistro
            do {
                ie = try JSONDecoder().decode(InfoEsecuzione.self,
                                              from: Data(try leggiTutto(recinto, [Recinto.cartellaLavoro, InfoEsecuzione.nomeFile])))
                lettura = LetturaRegistro(dati: Data(try leggiTutto(recinto, [Recinto.cartellaLavoro, Registro.nomeFile])))
            } catch {
                return rifiuta("Non riesco a leggere il registro della copia in «\(dest.path)/\(Recinto.cartellaLavoro)» "
                    + "(\(error)): senza registro non so cosa ha scritto il programma, e non tolgo nulla.")
            }
            guard ie.esecuzione == info.esecuzione else {
                return rifiuta("La cartella «\(dest.path)» è cambiata mentre partivo: rilancia il comando.")
            }
            let lavoro = LavoroAnnullamento(recinto: recinto, lettura: lettura, backup: backup, opzioni: opzioni)
            lavoro.avanzamento = avanzamento
            if sulPosto {
                do {
                    lavoro.sulPosto = try ContestoSulPosto.prepara(recinto: recinto, lettura: lettura)
                } catch {
                    return rifiuta("Non riesco a leggere il piano del riordino in «\(dest.path)/\(Recinto.cartellaLavoro)» "
                        + "(\(error)): senza il piano non so dove rimettere i file, e non tocco nulla.")
                }
            }
            if blocco?.attivo == false {
                // disco che non sa bloccare: si va avanti, con un avviso (come la copia)
                lavoro.problemi.append(Problema(gravita: .avviso, codice: "blocco-non-attivo", messaggio:
                    "Questo disco non sa bloccare la cartella: non lanciare una copia mentre annulli.", quanti: 1))
            }
            if opzioni.esegui {
                let registro = try Registro(recinto: recinto, letto: lettura)
                // sul posto la riga nomina la cartella dove tornano i file degli zip tolti: resta la stessa nei giri dopo
                try registro.scrivi(RigaRegistro(t: registro.adesso(), fase: .annulla, a: lavoro.sulPosto?.ripristino,
                                                 esecuzione: ie.esecuzione), scarica: true)
                lavoro.registro = registro
            }
            try lavoro.esegui()
            var r = lavoro.rapporto(esecuzione: ie.esecuzione)
            if opzioni.esegui { lavoro.salva(&r) }
            return r
        }
    }

    /// Un file di `.riordino/` letto tutto, attraverso il recinto.
    static func leggiTutto(_ recinto: Recinto, _ componenti: [String]) throws -> [UInt8] {
        var dati: [UInt8] = []
        try recinto.leggi(componenti) { dati.append(contentsOf: $0) }
        return dati
    }
}

// MARK: - il lavoro di un annullamento

final class LavoroAnnullamento {
    let recinto: Recinto
    let lettura: LetturaRegistro
    let backup: URL
    let opzioni: OpzioniAnnullamento
    /// Il registro (solo con --si): ogni rimozione ci scrive le sue righe.
    var registro: Registro?
    var problemi: [Problema] = []
    /// Solo per l'annullamento di un riordino sul posto (AnnullaSulPosto.swift).
    var sulPosto: ContestoSulPosto?
    /// Chi segue il lavoro (l'interfaccia): file controllati sul totale.
    var avanzamento: ((Avanzamento) -> Void)?
    private var operazioniTotali = 0
    private var operazioniFatte = 0
    private var byteTotali: UInt64 = 0
    private var byteFatti: UInt64 = 0

    /// L'elenco del backup, per ritrovare gli originali (nil se il backup non si trova o non si legge).
    private var inventario: Inventario?
    private var lettore: LettoreContenuti?
    /// `da` del piano («zip!percorso» o percorso) → elementi dell'inventario con quel nome.
    private var indice: [String: [Int]] = [:]
    private var motivoSenzaBackup: String?
    /// SHA-256 di Viste.html rifatto dal piano salvato (solo se serve).
    private var shaIndice: String??

    var voci: [VoceAnnullamento] = []
    var conti = ContiAnnullamento()
    /// File tolti (sul posto anche rimessi nel backup e doppioni rifatti) in questo giro: per le fermate di prova.
    var toltiInQuestoGiro = 0
    var temporaneiRimasti: [String] = []
    var cartelleRimaste: [String] = []
    var fileEstranei: [String] = []

    init(recinto: Recinto, lettura: LetturaRegistro, backup: URL, opzioni: OpzioniAnnullamento) {
        self.recinto = recinto
        self.lettura = lettura
        self.backup = backup
        self.opzioni = opzioni
    }

    func esegui() throws {
        apriBackup()
        // le operazioni che hanno scritto (o cominciato a scrivere), dalla più recente: il registro al contrario
        let operazioni = lettura.stati.filter { $0.value.tentativi > 0 && $0.value.a != nil }
            .sorted { $0.value.ultimoIntento > $1.value.ultimoIntento }
        operazioniTotali = operazioni.count
        byteTotali = operazioni.reduce(UInt64(0)) { $0 + ($1.value.dim ?? 0) }
        segnala(nil)
        if let sp = sulPosto {
            try eseguiSulPosto(operazioni, sp)
        } else {
            for (k, s) in operazioni {
                try opzioni.pausa.controlla()   // fra un file e l'altro, mai a metà
                try annulla(k, s)
                fatta(s)
            }
        }
        try cartelle()
        togliPagina()
        guarda()
    }

    /// «RAPPORTO.html» parla di un risultato che non c'è più: se è ancora quello scritto dal programma si toglie, se
    /// l'utente l'ha cambiato resta (e si dice). Non entra nei conti. In anteprima non si fa nulla.
    private func togliPagina() {
        guard let r = registro else { return }
        do {
            if try recinto.togliRapportoHTML(registro: r) { return }
            if recinto.improntePagina() != nil, try recinto.statoRapportoHTML() == .altrui {
                problemi.append(Problema(gravita: .avviso, codice: "rapporto-html-cambiato", messaggio:
                    "«\(RapportoHTML.nomeFile)» è stato cambiato dopo che il programma l'ha scritto: resta dov'è.",
                    quanti: 1))
            }
        } catch {
            problemi.append(Problema(gravita: .avviso, codice: "rapporto-html-rimasto", messaggio:
                "Non sono riuscito a togliere «\(RapportoHTML.nomeFile)»: \(Self.motivo(error))", quanti: 1))
        }
    }

    /// Un'operazione del registro è stata controllata (tolta, rimessa o lasciata con il motivo): avanti di uno.
    func fatta(_ s: StatoOperazione) {
        operazioniFatte += 1
        byteFatti += s.dim ?? 0
        segnala(s.a)
    }

    private func segnala(_ ultimo: String?) {
        avanzamento?(Avanzamento(fileFatti: operazioniFatte, fileTotali: operazioniTotali, byteFatti: byteFatti,
                                 byteTotali: byteTotali, ultimo: ultimo))
    }

    // MARK: il backup (solo lettura)

    private func apriBackup() {
        var cartella: ObjCBool = false
        guard FileManager.default.fileExists(atPath: backup.path, isDirectory: &cartella), cartella.boolValue else {
            motivoSenzaBackup = "non trovo il backup in «\(backup.path)»: senza l'originale non tolgo la copia"
            problemi.append(Problema(gravita: .avviso, codice: "backup-non-trovato", messaggio:
                "Non trovo il backup in «\(backup.path)»: senza gli originali non tolgo nessuna copia. Se l'hai spostato, "
                + "indica dov'è adesso con --backup.", quanti: 1))
            return
        }
        do {
            let inv = try Inventario.crea(cartella: backup)
            for (i, e) in inv.elementi.enumerated() {
                let da = e.archivio.map { inv.archivi[$0].nome + "!" + e.percorso } ?? e.percorso
                indice[da, default: []].append(i)
            }
            inventario = inv
            lettore = LettoreContenuti(inv)
        } catch {
            motivoSenzaBackup = "non riesco a leggere il backup in «\(backup.path)» (\(error)): senza l'originale non tolgo la copia"
            problemi.append(Problema(gravita: .avviso, codice: "backup-illeggibile", messaggio:
                "Non riesco a leggere il backup in «\(backup.path)»: \(error). Senza gli originali non tolgo nessuna copia.",
                quanti: 1))
        }
    }

    /// Il nome nel backup dell'originale di un'operazione: il file stesso, o per una vista il suo file vero.
    private func originaleDi(_ k: ChiaveOperazione, _ s: StatoOperazione) throws -> String? {
        switch k {
        case .prodotto:
            return nil
        case .file:
            guard let da = s.da else { throw NonTolto("il registro non dice da dove veniva questo file: non lo tolgo") }
            return da
        case .vista:
            guard let vero = s.da, let f = lettura.scritti[vero], case .file = f, let da = lettura.stato(f)?.da else {
                throw NonTolto("non trovo nel registro il file vero di questa vista: non la tolgo")
            }
            return da
        }
    }

    /// Controllo completo (con --si): l'originale c'è ancora nel backup ed è uguale, riletto adesso (SHA-256).
    private func controllaOriginale(_ da: String, _ copia: ImprontaFile) throws {
        guard let inv = inventario, let lettore = lettore else {
            throw NonTolto(motivoSenzaBackup ?? "non trovo il backup: non tolgo la copia")
        }
        guard let candidati = indice[da], !candidati.isEmpty else {
            throw NonTolto("l'originale «\(da)» non è più nel backup: non tolgo la copia")
        }
        var stessaDimensione = false
        for i in candidati where inv.elementi[i].dimensione == copia.dim {
            stessaDimensione = true
            var calcolo = CalcoloImpronta()
            try lettore.scorri(inv.elementi[i]) { calcolo.aggiungi($0); return true }
            let originale = calcolo.fine()
            if originale.dim == copia.dim && originale.sha256 == copia.sha256 { return }
        }
        // non si sa chi dei due è cambiato (l'originale, o la copia per un difetto del disco): la copia resta
        throw NonTolto("l'originale «\(da)» nel backup non è più uguale a questa copia ("
            + (stessaDimensione ? "impronta SHA-256 diversa" : "dimensione diversa") + "): non tolgo la copia")
    }

    /// Controllo veloce (anteprima): l'originale è nell'elenco del backup con la stessa dimensione.
    private func controlloVeloce(_ da: String, dim: UInt64) -> String? {
        guard let inv = inventario else { return motivoSenzaBackup ?? "non trovo il backup" }
        guard let candidati = indice[da], !candidati.isEmpty else {
            return "l'originale «\(da)» non è più nel backup: la copia resterebbe"
        }
        guard candidati.contains(where: { inv.elementi[$0].dimensione == dim }) else {
            return "l'originale «\(da)» nel backup non è più uguale a questa copia (dimensione diversa): la copia resterebbe"
        }
        return nil
    }

    // MARK: un'operazione del registro

    /// Quello che il registro sa del file scritto: dimensione, SHA-256 (dell'ultimo tentativo) e CRC.
    private func attesa(_ k: ChiaveOperazione, _ s: StatoOperazione) throws -> AttesaRimozione {
        let dim = s.dim ?? 0
        var sha = s.fatto ?? s.verificato
        switch k {
        case .file:
            // senza «fatto» (copia fermata subito dopo aver dato il nome): dimensione e CRC del registro, e la
            // SHA-256 la dà l'originale nel backup (controllaOriginale)
            return AttesaRimozione(dim: dim, sha256: sha, crc: s.crc)
        case .vista:
            if sha == nil, let vero = s.da, let f = lettura.scritti[vero], let sf = lettura.stato(f) {
                sha = sf.fatto ?? sf.verificato
            }
            return AttesaRimozione(dim: dim, sha256: sha, crc: nil)
        case .prodotto(let p):
            // i file della posta hanno l'impronta nell'«intento» (gli allegati prima di scrivere, l'indice e
            // «Da controllare.mbox» in una seconda riga «intento» prima di dare il nome al file); Viste.html si rifà
            // dal piano
            if sha == nil { sha = s.impronta }
            if sha == nil, p == NomiRisultato.indiceViste { sha = try shaIndiceDalPiano() }
            guard let s = sha else {
                throw NonTolto("la copia si è fermata mentre scriveva questo file e non so com'era: non lo tolgo")
            }
            return AttesaRimozione(dim: dim, sha256: s, crc: nil)
        }
    }

    /// Viste.html rifatto dal piano salvato in `.riordino/piano.json` (dipende solo dal piano).
    private func shaIndiceDalPiano() throws -> String? {
        if let s = shaIndice { return s }
        var risultato: String?
        if let dati = try? Annullatore.leggiTutto(recinto, [Recinto.cartellaLavoro, "piano.json"]),
           let piano = try? JSONDecoder().decode(Piano.self, from: Data(dati)) {
            var sha = SHA256()
            sha.aggiungi(IndiceViste.html(piano: piano))
            risultato = SHA256.esadecimale(impronta: sha.fine())
        }
        shaIndice = .some(risultato)
        return risultato
    }

    /// Una voce del rapporto. Sul posto `nelBackup` dice dove il file è tornato (o tornerebbe) nel backup; per i
    /// doppioni rifatti (che non erano nel risultato) tipo, percorso, origine e dimensione si danno a parte.
    func voce(_ k: ChiaveOperazione, _ s: StatoOperazione, _ esito: EsitoAnnullamento, _ motivo: String? = nil,
              nelBackup: String? = nil, tipo tipoDato: TipoScritto? = nil, a aDato: String? = nil, da daDato: String? = nil,
              dim dimData: UInt64? = nil) {
        let tipo: TipoScritto
        let n: Int?
        switch k {
        case .file(let x): tipo = .file; n = x
        case .vista(let x): tipo = .vista; n = x
        case .prodotto: tipo = .prodotto; n = nil
        }
        let dim = dimData ?? s.dim ?? 0
        voci.append(VoceAnnullamento(tipo: tipoDato ?? tipo, n: n, a: aDato ?? s.a ?? "", da: daDato ?? s.da, dim: dim,
                                     esito: esito, motivo: motivo, nelBackup: nelBackup))
        conti.aggiungi(esito, dim)
    }

    /// Il file resta: con --si la riga «tenuto» nel registro, con il motivo.
    func tieni(_ k: ChiaveOperazione, _ s: StatoOperazione, _ motivo: String) throws {
        if let r = registro {
            try r.scrivi(RigaRegistro(k, t: r.adesso(), fase: .tenuto, a: s.a, motivo: motivo), scarica: false)
        }
        voce(k, s, .daControllare, motivo)
    }

    static func motivo(_ e: Error) -> String {
        if let n = e as? NonTolto { return n.description }
        if case ErroreRecinto.fuoriDallaDestinazione(let p)? = e as? ErroreRecinto {
            return "«\(p)» non è più una cartella vera (forse un collegamento che porta fuori): non la seguo e non tolgo nulla lì dentro"
        }
        return "errore: \(e)"
    }

    func annulla(_ k: ChiaveOperazione, _ s: StatoOperazione) throws {
        guard let a = s.a, let componenti = try? Recinto.componenti(a), componenti.first != Recinto.cartellaLavoro else {
            try tieni(k, s, "percorso non valido nel registro: non tocco nulla")
            return
        }
        defer { temporanei(s, Array(componenti.dropLast())) }
        if s.tolto {
            voce(k, s, .giaTolto)
            return
        }
        let adesso: TipoVoceDisco
        do {
            adesso = try recinto.tipo(componenti)
        } catch {
            try tieni(k, s, Self.motivo(error))
            return
        }
        switch adesso {
        case .nessuna:
            if s.togliInSospeso {
                // interrotto dopo aver tolto il file, prima della riga «tolto»
                if let r = registro {
                    try r.scrivi(RigaRegistro(k, t: r.adesso(), fase: .tolto,
                                              motivo: "ripreso: il file era già stato tolto prima dell'interruzione"), scarica: false)
                    voce(k, s, .tolto, "ripreso: era già stato tolto prima dell'interruzione")
                } else {
                    voce(k, s, .giaTolto)
                }
            } else {
                voce(k, s, .assente, s.fatto == nil ? "non c'è: la copia non l'aveva scritto (si era fermata prima, o non ci era riuscita)"
                                                    : "non c'è più: tolto da qualcun altro dopo la copia")
            }
            return
        case .cartella, .altro:
            try tieni(k, s, "al posto di «\(a)» c'è una cartella o un collegamento: non lo tocco")
            return
        case .file(let dimensione, _):
            do {
                let attesa = try attesa(k, s)
                // sul posto una vista mostra un file che è nel risultato (non nel backup): si confronta con quello
                let veroNelRisultato: [String]? = sulPosto != nil ? try fileVeroDellaVista(k, s) : nil
                let da = veroNelRisultato == nil ? try originaleDi(k, s) : nil
                guard let registro = registro else {
                    // anteprima: controlli veloci, senza leggere i file
                    if dimensione != attesa.dim {
                        throw NonTolto("«\(a)» ha una dimensione diversa da quella scritta dal programma "
                            + "(\(dimensione) byte invece di \(attesa.dim)): è stato cambiato dopo la copia, resterebbe")
                    }
                    if let da = da, let m = controlloVeloce(da, dim: attesa.dim) { throw NonTolto(m) }
                    if let vero = veroNelRisultato {
                        guard case .file(let d, _) = try recinto.tipo(vero), d == attesa.dim else {
                            throw NonTolto("il file che questa vista mostra non è nel risultato, uguale: la vista resterebbe")
                        }
                    }
                    voce(k, s, .daTogliere)
                    return
                }
                let interrompi = opzioni.interruzione == toltiInQuestoGiro
                var originale: ((ImprontaFile) throws -> Void)? = da.map { d in { try self.controllaOriginale(d, $0) } }
                if let vero = veroNelRisultato {
                    originale = { copia in
                        let i = try self.recinto.impronta(vero)
                        guard i.dim == copia.dim, i.sha256 == copia.sha256 else {
                            throw NonTolto("il file che questa vista mostra («\(vero.joined(separator: "/"))») non è più uguale "
                                + "alla vista: non la tolgo")
                        }
                    }
                }
                if try recinto.togliScritto(componenti, chiave: k, attesa: attesa, registro: registro,
                                            originale: originale, interrompi: interrompi) != nil {
                    toltiInQuestoGiro += 1
                    voce(k, s, .tolto)
                } else {
                    voce(k, s, .assente, "non c'è più: tolto da qualcun altro mentre annullavo")
                }
            } catch let i as InterruzioneSimulata {
                throw i
            } catch {
                try tieni(k, s, Self.motivo(error))
            }
        }
    }

    /// I temporanei dell'operazione (uno per tentativo, nella cartella del file).
    func temporanei(_ s: StatoOperazione, _ cartella: [String]) {
        for p in s.parti {
            let percorso = (cartella + [p]).joined(separator: "/")
            if let r = registro {
                do {
                    if try recinto.togliTemporaneo(cartella: cartella, nome: p, registro: r) { conti.temporanei += 1 }
                } catch {
                    temporaneiRimasti.append("\(percorso): \(Self.motivo(error))")
                }
            } else if case .file? = try? recinto.tipo(cartella + [p]) {
                conti.temporanei += 1
            }
        }
    }

    // MARK: cartelle

    /// Le cartelle create dal programma (sopra i percorsi scritti), dalla più profonda: si tolgono solo se vuote.
    private func cartelle() throws {
        let ordinate = lettura.cartelle.sorted {
            let (pa, pb) = (Percorsi.componenti($0).count, Percorsi.componenti($1).count)
            return pa != pb ? pa > pb : $0 > $1
        }
        for c in ordinate {
            guard let componenti = try? Recinto.componenti(c), componenti.first != Recinto.cartellaLavoro else { continue }
            guard let r = registro else {
                if case .cartella? = try? recinto.tipo(componenti) { conti.cartelleDelProgramma += 1 }
                continue
            }
            do {
                switch try recinto.togliCartellaVuota(componenti, registro: r) {
                case .tolta: conti.cartelleTolte += 1
                case .nonVuota: cartelleRimaste.append(c)
                case .assente: break
                case .nonCartella: cartelleRimaste.append("\(c): al suo posto c'è un file o un collegamento, non lo tocco")
                }
            } catch {
                cartelleRimaste.append("\(c): \(Self.motivo(error))")
            }
        }
    }

    // MARK: cosa resta (solo lettura)

    /// Guarda la destinazione (fuori da `.riordino/`): i file che il programma non ha scritto restano e si elencano.
    private func guarda() {
        var nostri = Set(lettura.scritti.keys.map(Percorsi.nfc)).union(lettura.temporanei.map(Percorsi.nfc))
        // la pagina del rapporto del programma (in anteprima c'è ancora) non è un file dell'utente
        if case .nostra? = try? recinto.statoRapportoHTML() { nostri.insert(RapportoHTML.nomeFile) }
        guard let giro = FileManager.default.enumerator(atPath: recinto.radice.path) else { return }
        while let relativo = giro.nextObject() as? String {
            if relativo == Recinto.cartellaLavoro { giro.skipDescendants(); continue }
            if (giro.fileAttributes?[.type] as? FileAttributeType) == .typeDirectory { continue }
            if !nostri.contains(Percorsi.nfc(relativo)) { fileEstranei.append(relativo) }
        }
        fileEstranei.sort()
    }

    // MARK: rapporto

    func rapporto(esecuzione: String) -> RapportoAnnullamento {
        if let sp = sulPosto { return rapportoSulPosto(esecuzione: esecuzione, sp) }
        let destinazione = recinto.radice.path
        let daControllare = conti.conto(.daControllare)
        let tolti = conti.conto(.tolto)
        let restanoNostri = daControllare.file + temporaneiRimasti.count
        let stato: StatoAnnullamento
        let codice: Int32
        var spiegazione: String
        let estranei = fileEstranei.isEmpty ? ""
            : ", a parte \(Testo.conta(fileEstranei.count, "file che non ha scritto il programma", "file che non ha scritto il programma")) "
              + "(\(fileEstranei.count == 1 ? "resta" : "restano") dove \(fileEstranei.count == 1 ? "è" : "sono"))"
        if registro == nil {
            stato = .anteprima
            codice = daControllare.file > 0 ? 7 : 0
            let daTogliere = conti.conto(.daTogliere)
            if daTogliere.file == 0 && conti.temporanei == 0 && conti.cartelleDelProgramma == 0 && daControllare.file == 0 {
                spiegazione = "Anteprima: non c'è niente da togliere in «\(destinazione)»"
                    + (conti.conto(.giaTolto).file > 0 ? " (la copia è già stata annullata)." : ".")
            } else if daTogliere.file == 0 && conti.temporanei == 0 {
                spiegazione = "Anteprima: non ho toccato nulla. Con «--si» non toglierei nessun file da «\(destinazione)»"
                    + (conti.cartelleDelProgramma > 0 ? ", solo le cartelle create dal programma che restano vuote." : ".")
            } else {
                spiegazione = "Anteprima: non ho toccato nulla. Con «--si» toglierei da «\(destinazione)» "
                    + "\(Testo.conta(daTogliere.file, "file scritto", "file scritti")) dal programma (\(Testo.byte(daTogliere.byte)))"
                    + (conti.temporanei > 0 ? ", \(Testo.conta(conti.temporanei, "temporaneo", "temporanei"))" : "")
                    + " e le cartelle che ha creato, se restano vuote. Prima di togliere ogni file ne rileggo l'impronta e "
                    + "quella dell'originale nel backup: un file cambiato, o il cui originale non c'è più, resta dov'è."
            }
            if daControllare.file > 0 {
                spiegazione += " \(Testo.conta(daControllare.file, "file resterebbe", "file resterebbero")) comunque: "
                    + "guarda l'elenco con il motivo."
            }
        } else if restanoNostri == 0 {
            stato = .completo
            codice = 0
            spiegazione = "Annullamento finito: "
                + (tolti.file > 0 ? "ho tolto \(Testo.conta(tolti.file, "file scritto", "file scritti")) dal programma "
                                    + "(\(Testo.byte(tolti.byte)))" : "non c'era più niente da togliere")
                + (conti.cartelleTolte > 0 ? " e \(Testo.conta(conti.cartelleTolte, "cartella vuota", "cartelle vuote"))" : "")
                + ". «\(destinazione)» è tornata com'era prima della copia\(estranei). Restano il registro e i rapporti "
                + "in \(Recinto.cartellaLavoro)/ (la storia del lavoro). Il backup non è stato toccato."
        } else {
            stato = .daControllare
            codice = 7
            spiegazione = "Annullamento finito, ma \(Testo.conta(restanoNostri, "file scritto dal programma è rimasto", "file scritti dal programma sono rimasti")): "
                + "guarda l'elenco con il motivo. Rilanciando lo stesso comando riprovo solo quelli, controllandoli di nuovo."
        }
        var r = RapportoAnnullamento(destinazione: destinazione, stato: stato, codice: codice, spiegazione: spiegazione)
        r.backup = backup.path
        r.esecuzione = esecuzione
        r.giri = lettura.annullamenti + (registro == nil ? 0 : 1)
        r.conti = conti
        r.voci = voci
        r.temporaneiRimasti = temporaneiRimasti
        r.cartelleRimaste = cartelleRimaste.sorted()
        r.fileEstranei = fileEstranei
        r.problemi = problemi
        r.righeRegistro = (registro?.lettura ?? lettura).righe.count
        r.righeIlleggibili = lettura.illeggibili
        return r
    }

    /// Scrive il rapporto in `.riordino/` (JSON e parole) e la riga «fine-annullamento» nel registro.
    func salva(_ r: inout RapportoAnnullamento) {
        guard let registro = registro else { return }
        do {
            let c = JSONEncoder()
            c.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            try recinto.scriviDatoDiLavoro("annullamento.json", [UInt8](try c.encode(r)), sostituisci: true)
            try recinto.scriviDatoDiLavoro("annullamento.txt", Array(TestoAnnullamento.testo(r).utf8), sostituisci: true)
            try registro.scrivi(RigaRegistro(t: registro.adesso(), fase: .fineAnnullamento, motivo: r.stato.rawValue),
                                scarica: true)
        } catch {
            r.problemi.append(Problema(gravita: .avviso, codice: "rapporto-non-salvato", messaggio:
                "Non sono riuscito a salvare il rapporto dell'annullamento in \(Recinto.cartellaLavoro): \(error)", quanti: 1))
        }
    }
}
