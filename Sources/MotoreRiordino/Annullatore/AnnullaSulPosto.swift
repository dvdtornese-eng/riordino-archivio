// AnnullaSulPosto.swift
// L'ANNULLAMENTO di un riordino SUL POSTO (spec § 4.2, § 9.3, § 9.5). Nel riordino sul posto i file del risultato
// non sono copie: sono gli originali, spostati con una rinomina, o i file estratti dagli zip. Annullare vuol dire
// rimetterli nel backup, mai cancellarli. In ogni dubbio il file resta dov'è e va «da controllare».
//
// Si fa in quest'ordine (con --si; senza è un'anteprima che non tocca nulla):
//  1. le viste (cloni, solo Mac) e «Viste.html» si tolgono come nella copia nuova, ma ogni vista solo se il file vero
//     che mostra è ancora nel risultato, uguale (riletto adesso): così il file non resta mai senza nessuna copia;
//  2. i DOPPIONI degli zip tolti (spec D4: nel risultato c'era una copia sola) si rifanno nel backup, copiando il file
//     tenuto, che in questo momento è ancora nel risultato (o, se un giro di prima l'ha già rimesso nel backup, da
//     lì). Righe «ricrea» (sul disco PRIMA) → «ricreato». Sono copie: prima si controlla lo spazio libero; se non
//     basta i doppioni restano «da controllare» (il loro contenuto è comunque nel file tenuto), il resto
//     dell'annullamento va avanti e, liberato spazio, rilanciando si rifanno;
//  3. i FILE, dal più recente, tornano nel backup con una rinomina esclusiva (Recinto.rimetti: mai sopra un altro
//     file), solo se riletti adesso hanno l'impronta del registro. Righe «rimetti» (sul disco PRIMA) → «rimesso»:
//      - un file sciolto spostato torna al suo posto di prima (stesso nome, stessa cartella);
//      - un file estratto da uno zip ANCORA nel backup è una copia: si toglie come nella copia nuova (solo se
//        l'originale nello zip è ancora uguale);
//      - un file estratto da uno zip TOLTO torna in «Takeout ripristinato/<nome dello zip senza .zip>/<percorso che
//        aveva nello zip>» (per una copia di iCloud Foto in «iCloud ripristinato/…» [PROPOSTA]), con i nomi resi sicuri
//        come nel risultato. Gli zip NON tornano zip (spec § 9.3): tornano i loro file, identici. La cartella si sceglie
//        libera al primo annullamento («Takeout ripristinato», o con un numero) e si scrive nella riga «annulla»: i giri
//        dopo usano la stessa;
//  4. i temporanei del programma (nel risultato e nel backup, solo quelli che il registro nomina) e le cartelle del
//     risultato rimaste vuote. Restano la cartella del risultato e `.riordino/` (la storia del lavoro): dentro c'è
//     `esecuzione.json`, così le analisi dopo non la contano nel backup.
// Ripresa: rilanciato, riparte dal registro. Un «rimetti» senza «rimesso» si guarda sul disco: il file è già nel
// backup (con la sua impronta) → era tornato; ha ancora due nomi (rinomina con collegamento interrotta) → si toglie il
// nome nel risultato, se è lo stesso file; è ancora nel risultato → si rimette.

import Foundation
#if canImport(Glibc)
import Glibc
#elseif canImport(Darwin)
import Darwin
#endif

/// Quello che serve per annullare un riordino sul posto: il piano salvato, gli zip tolti e dove tornano i loro file.
struct ContestoSulPosto {
    /// Il nome della cartella del backup dove tornano i file degli zip tolti (con « (2)», « (3)»… se c'è già).
    static let nomeRipristino = "Takeout ripristinato"
    /// Lo stesso per una copia di iCloud Foto [PROPOSTA]: i file non si mescolano con quelli di un Takeout.
    static let nomeRipristinoICloud = "iCloud ripristinato"

    /// La cartella del ripristino per il tipo di backup (Google se non si sa).
    static func nomeRipristino(per tipo: TipoBackup?) -> String {
        tipo == .iCloudFoto ? nomeRipristinoICloud : nomeRipristino
    }

    let piano: Piano
    /// Gli zip tolti dal riordino (percorsi nel backup), in ordine.
    let zipTolti: [String]
    /// La cartella del backup dove tornano i file degli zip tolti (nil se nessuno zip è stato tolto).
    let ripristino: String?
    /// Numero del file del piano → dove torna nel backup (solo i file degli zip tolti, doppioni compresi).
    let posti: [Int: String]

    /// Legge il piano salvato e il registro; sceglie (o ritrova) la cartella del ripristino. Non scrive nulla.
    static func prepara(recinto: Recinto, lettura: LetturaRegistro) throws -> ContestoSulPosto {
        let piano = try JSONDecoder().decode(Piano.self,
                                             from: Data(try Annullatore.leggiTutto(recinto, [Recinto.cartellaLavoro, "piano.json"])))
        var tolti: [String] = []
        for (nome, z) in lettura.zip.sorted(by: { $0.key < $1.key }) {
            if z.tolto {
                tolti.append(nome)
            } else if z.togliInSospeso, let c = try? Recinto.componenti(nome),
                      (try? recinto.tipo(c, lato: .backup)) == TipoVoceDisco.nessuna {
                tolti.append(nome)   // tolto, ma il giro si è fermato prima della riga «tolto»
            }
        }
        var ripristino = lettura.ripristino
        if ripristino == nil, !tolti.isEmpty {
            ripristino = try nomeLibero(recinto, base: nomeRipristino(per: piano.riconoscimento.tipo))
        }
        var posti: [Int: String] = [:]
        if let r = ripristino, !tolti.isEmpty {
            let insieme = Set(tolti)
            let compatibili = piano.opzioni.nomiCompatibili
            func sicuro(_ nome: String) -> String { NomiSicuri.nome(nome, compatibili: compatibili).nome }
            var numeri: [Int] = []
            var richieste: [[String]] = []
            for v in piano.file {
                guard let i = v.da.range(of: ".zip!", options: [.caseInsensitive]) else { continue }
                let nomeZip = String(v.da[..<v.da.index(i.lowerBound, offsetBy: 4)])
                guard insieme.contains(nomeZip) else { continue }
                var c = [r]
                c += Percorsi.componenti(Percorsi.cartella(nomeZip)).map(sicuro)
                c.append(sicuro(Percorsi.radice(Percorsi.nome(nomeZip))))
                c += Percorsi.componenti(String(v.da[i.upperBound...])).map(sicuro)
                numeri.append(v.n)
                richieste.append(c)
            }
            // nomi doppi (maiuscole, nomi resi sicuri): « (2)», come nel risultato; sempre lo stesso esito
            var riservatore = Riservatore(cartelleDi: richieste)
            for (n, p) in zip(numeri, riservatore.assegna(richieste)) { posti[n] = p.joined(separator: "/") }
        }
        return ContestoSulPosto(piano: piano, zipTolti: tolti, ripristino: ripristino, posti: posti)
    }

    /// La prima cartella «Takeout ripristinato», «Takeout ripristinato (2)»… (o «iCloud ripristinato»…) che non c'è
    /// nel backup.
    static func nomeLibero(_ recinto: Recinto, base: String = nomeRipristino) throws -> String {
        for i in 1...1000 {
            let nome = i == 1 ? base : NomiSicuri.conNumero(base, i)
            if let r = recinto.nomeNelBackup, NomiSicuri.chiave([nome]) == NomiSicuri.chiave([r]) { continue }
            if try recinto.tipo([nome], lato: .backup) == .nessuna { return nome }
        }
        throw NonTolto("non trovo un nome libero per la cartella «\(base)» nel backup")
    }
}

extension LavoroAnnullamento {

    /// Le fasi dell'annullamento sul posto (vedi in cima al file).
    func eseguiSulPosto(_ operazioni: [(key: ChiaveOperazione, value: StatoOperazione)], _ sp: ContestoSulPosto) throws {
        // 1. viste e Viste.html
        for (k, s) in operazioni {
            if case .file = k { continue }
            try opzioni.pausa.controlla()   // la pausa si guarda solo fra un file e l'altro
            try annulla(k, s)
            fatta(s)
        }
        // 2. i doppioni degli zip tolti (dal file tenuto, ancora nel risultato o già tornato nel backup)
        try opzioni.pausa.controlla()
        try ricreaDoppioni(sp)
        // 3. i file
        for (k, s) in operazioni {
            guard case .file(let n) = k else { continue }
            try opzioni.pausa.controlla()
            defer { fatta(s) }
            if s.azione == "sposta" {
                try rimettiNelBackup(k, s, verso: s.da)
            } else if let posto = sp.posti[n] {
                try rimettiNelBackup(k, s, verso: posto)
            } else {
                try annulla(k, s)   // lo zip è ancora nel backup: questo file è una copia, si toglie
            }
        }
        // 4. i temporanei nel backup (doppioni rifatti a metà)
        temporaneiNelBackup()
    }

    /// Sul posto una vista mostra un file del risultato: il suo percorso (nil se l'operazione non è una vista).
    func fileVeroDellaVista(_ k: ChiaveOperazione, _ s: StatoOperazione) throws -> [String]? {
        guard case .vista = k else { return nil }
        guard let vero = s.da, let f = lettura.scritti[vero], case .file = f else {
            throw NonTolto("non trovo nel registro il file vero di questa vista: non la tolgo")
        }
        return try Recinto.componenti(vero)
    }

    // MARK: un file torna nel backup

    /// Rimette nel backup, in `verso` (il posto di prima, o quello in «Takeout ripristinato»), il file che il riordino
    /// ha messo nel risultato. Solo se riletto adesso ha l'impronta del registro; mai sopra un altro file.
    func rimettiNelBackup(_ k: ChiaveOperazione, _ s: StatoOperazione, verso: String?) throws {
        guard let a = s.a, let qui = try? Recinto.componenti(a), qui.first != Recinto.cartellaLavoro,
              let destino = s.rimettiA ?? verso, let la = try? Recinto.componenti(destino) else {
            try tieni(k, s, "percorso non valido nel registro: non tocco nulla")
            return
        }
        defer { temporanei(s, Array(qui.dropLast())) }
        if s.rimesso {
            voce(k, s, .giaFatto, nelBackup: destino)
            return
        }
        let attesa = s.verificato ?? s.fatto ?? s.impronta
        do {
            let tipoQui = try recinto.tipo(qui)
            switch (tipoQui, try recinto.tipo(la, lato: .backup)) {
            case (.file, .nessuna):
                break
            case (.nessuna, .file):
                try giaNelBackup(k, s, la, destino, attesa)
                return
            case (.file, .file):
                try dueNomi(k, s, qui, la, destino, attesa)
                return
            case (.nessuna, .nessuna):
                throw NonTolto("«\(a)» non è nel risultato e «\(destino)» non è nel backup: non so dov'è finito, da controllare")
            default:
                throw NonTolto("al posto di «\(a)» o di «\(destino)» c'è una cartella o un collegamento: non tocco nulla")
            }
            guard let attesa = attesa else {
                throw NonTolto("il registro non ha l'impronta di «\(a)»: non so se è il file del riordino, resta dov'è")
            }
            guard let registro = registro else {
                // anteprima: controllo veloce, senza leggere il file
                if case .file(let d, _) = tipoQui, let dim = s.dim, d != dim {
                    throw NonTolto("«\(a)» ha una dimensione diversa da quella del riordino (\(d) byte invece di \(dim)): "
                        + "è stato cambiato, resterebbe nel risultato")
                }
                voce(k, s, .daRimettere, nelBackup: destino)
                return
            }
            let (impronta, identita) = try recinto.improntaEStato(qui, lato: .destinazione)
            guard impronta.sha256 == attesa, s.dim.map({ $0 == impronta.dim }) ?? true else {
                throw NonTolto("«\(a)» è cambiato dopo il riordino (impronta SHA-256 diversa): resta nel risultato, da controllare")
            }
            try registro.scrivi(RigaRegistro(k, t: registro.adesso(), fase: .rimetti, a: destino, dim: impronta.dim,
                                             sha256: impronta.sha256), scarica: true)
            try recinto.rimetti(da: qui, aBackup: la, identita: identita)
            if opzioni.interruzione == toltiInQuestoGiro { throw InterruzioneSimulata() }   // prove
            try registro.scrivi(RigaRegistro(k, t: registro.adesso(), fase: .rimesso, sha256: impronta.sha256), scarica: false)
            toltiInQuestoGiro += 1
            voce(k, s, .rimesso, nelBackup: destino)
        } catch let i as InterruzioneSimulata {
            throw i
        } catch {
            try tieni(k, s, Self.motivo(error))
        }
    }

    /// Il file non è nel risultato ed è già nel backup, al suo posto: tornato in un giro interrotto, oppure mai
    /// partito (il riordino si era fermato prima di spostarlo). Si controlla l'impronta: un file diverso è da guardare.
    private func giaNelBackup(_ k: ChiaveOperazione, _ s: StatoOperazione, _ la: [String], _ destino: String,
                              _ attesa: String?) throws {
        let i = try recinto.impronta(la, lato: .backup)
        guard let e = attesa, i.sha256 == e else {
            throw NonTolto("«\(s.a ?? "?")» non è nel risultato, e al suo posto nel backup («\(destino)») c'è un file diverso: "
                + "da controllare")
        }
        if s.rimettiInSospeso {
            if let r = registro {
                try r.scrivi(RigaRegistro(k, t: r.adesso(), fase: .rimesso, sha256: i.sha256,
                                          motivo: "ripreso: il file era già tornato nel backup prima dell'interruzione"),
                             scarica: false)
                voce(k, s, .rimesso, "ripreso: era già tornato nel backup prima dell'interruzione", nelBackup: destino)
            } else {
                voce(k, s, .giaFatto, "già tornato nel backup (un annullamento interrotto)", nelBackup: destino)
            }
        } else if s.fatto == nil && s.verificato == nil {
            voce(k, s, .assente, "non era stato spostato (il riordino si era fermato prima): è al suo posto nel backup",
                 nelBackup: destino)
        } else {
            voce(k, s, .assente, "è già al suo posto nel backup", nelBackup: destino)
        }
    }

    /// Il file è nel risultato E nel backup. Se sono lo stesso file con due nomi (una rinomina con collegamento
    /// interrotta) si toglie il nome nel risultato: il file resta, al suo posto nel backup. Altrimenti resta tutto.
    private func dueNomi(_ k: ChiaveOperazione, _ s: StatoOperazione, _ qui: [String], _ la: [String], _ destino: String,
                         _ attesa: String?) throws {
        guard let sq = try recinto.stato(qui), let sl = try recinto.stato(la, lato: .backup),
              sq.st_dev == sl.st_dev, sq.st_ino == sl.st_ino else {
            throw NonTolto("nel backup al posto di «\(destino)» c'è già un altro file: «\(s.a ?? "?")» resta nel risultato, "
                + "da controllare")
        }
        guard let registro = registro else {
            voce(k, s, .daRimettere, "ha due nomi (uno spostamento interrotto): tolgo quello nel risultato", nelBackup: destino)
            return
        }
        let i = try recinto.impronta(la, lato: .backup)
        guard let e = attesa, i.sha256 == e else {
            throw NonTolto("«\(destino)» non ha l'impronta del registro: non tocco nulla, da controllare")
        }
        try registro.scrivi(RigaRegistro(k, t: registro.adesso(), fase: .rimetti, a: destino, dim: i.dim, sha256: i.sha256),
                            scarica: true)
        guard try recinto.togliDoppioNome(nelBackup: la, nellaDestinazione: qui, togli: .destinazione) else {
            throw NonTolto("«\(destino)» e «\(s.a ?? "?")» non sono più lo stesso file: non tocco nulla, da controllare")
        }
        try registro.scrivi(RigaRegistro(k, t: registro.adesso(), fase: .rimesso, sha256: i.sha256,
                                         motivo: "ripreso: il file aveva due nomi, tolto quello nel risultato"), scarica: false)
        toltiInQuestoGiro += 1
        voce(k, s, .rimesso, "ripreso: aveva due nomi (spostamento interrotto)", nelBackup: destino)
    }

    // MARK: i doppioni degli zip tolti

    /// Rifà nel backup i doppioni degli zip tolti: nel risultato c'era una copia sola (il file tenuto), ma nello zip
    /// c'erano tutti e due. Sono copie nuove: prima lo spazio.
    func ricreaDoppioni(_ sp: ContestoSulPosto) throws {
        let doppioni = sp.piano.file.filter { $0.destino == .doppione && sp.posti[$0.n] != nil }
        guard !doppioni.isEmpty else { return }
        let servono = doppioni.filter { lettura.stato(.file($0.n))?.ricreato != true }.reduce(UInt64(0)) { $0 + $1.dim }
        var senzaSpazio: String?
        if servono > 0 {
            let liberi = EsameDestinazione.volume(di: backup).liberi
            let (necessario, oltre) = servono.addingReportingOverflow(opzioni.margine)
            if oltre || liberi.map({ $0 < necessario }) ?? true {
                senzaSpazio = "non c'è abbastanza spazio libero per rifare i doppioni degli zip tolti (servono "
                    + "\(Testo.byte(servono)) più \(Testo.byte(opzioni.margine)) di margine"
                    + (liberi.map { ", ce ne sono \(Testo.byte($0))" } ?? ", e non so quanti ce ne sono") + "): libera spazio e rilancia"
                problemi.append(Problema(gravita: .avviso, codice: "spazio-doppioni", messaggio: "Non ho rifatto "
                    + "\(Testo.conta(doppioni.count, "doppione", "doppioni")) degli zip tolti: \(senzaSpazio!). Il loro "
                    + "contenuto non è perso: è identico al file tenuto, che torna nel backup.", quanti: doppioni.count))
            }
        }
        for v in doppioni {
            try opzioni.pausa.controlla()
            try ricrea(v, sp, senzaSpazio)
        }
    }

    private func ricrea(_ v: VocePiano, _ sp: ContestoSulPosto, _ senzaSpazio: String?) throws {
        let k = ChiaveOperazione.file(v.n)
        let s = (registro?.lettura ?? lettura).stato(k) ?? StatoOperazione()
        guard let posto = s.ricreaA ?? sp.posti[v.n] else { return }
        func registra(_ esito: EsitoAnnullamento, _ motivo: String? = nil) {
            voce(k, s, esito, motivo, nelBackup: posto, tipo: .doppione, a: "", da: v.da, dim: v.dim)
        }
        if s.ricreato {
            registra(.giaFatto)
            return
        }
        do {
            let la = try Recinto.componenti(posto)
            guard let kk = v.doppioneDi, kk >= 1, kk <= sp.piano.file.count, let aTenuto = sp.piano.file[kk - 1].a else {
                throw NonTolto("non so quale file del risultato ha il contenuto di questo doppione: non lo rifaccio")
            }
            let qui = try Recinto.componenti(aTenuto)
            guard let attesa = v.sha256 ?? lettura.stato(.file(kk))?.verificato else {
                throw NonTolto("non conosco l'impronta di questo doppione: non lo rifaccio")
            }
            switch try recinto.tipo(la, lato: .backup) {
            case .nessuna:
                break
            case .file:
                // rifatto in un giro interrotto prima della riga «ricreato»?
                let i = try recinto.impronta(la, lato: .backup)
                guard s.ricreaInSospeso, i.sha256 == attesa, i.dim == v.dim else {
                    throw NonTolto("nel backup al posto di «\(posto)» c'è già un altro file: il doppione non si rifà")
                }
                if let r = registro {
                    try r.scrivi(RigaRegistro(k, t: r.adesso(), fase: .ricreato, sha256: i.sha256,
                                              motivo: "ripreso: il doppione era già stato rifatto prima dell'interruzione"),
                                 scarica: false)
                    registra(.ricreato, "ripreso: era già stato rifatto prima dell'interruzione")
                } else {
                    registra(.giaFatto, "già rifatto (un annullamento interrotto)")
                }
                return
            case .cartella, .altro:
                throw NonTolto("nel backup al posto di «\(posto)» c'è una cartella o un collegamento: il doppione non si rifà")
            }
            if let m = senzaSpazio { throw NonTolto(m + ". Il suo contenuto è identico a «\(aTenuto)»") }
            // Dove sta adesso il file tenuto: di solito ancora nel risultato; se un giro precedente l'ha già rimesso
            // nel backup (per esempio un giro fermato dallo spazio), lo si rilegge da lì.
            var fonte = (componenti: qui, lato: Lato.destinazione, nome: aTenuto)
            if case .nessuna = try recinto.tipo(qui), let st = (registro?.lettura ?? lettura).stato(.file(kk)), st.rimesso,
               let dove = st.rimettiA ?? (st.azione == "sposta" ? st.da : sp.posti[kk]) {
                fonte = (try Recinto.componenti(dove), .backup, dove)
            }
            guard case .file(let d, _) = try recinto.tipo(fonte.componenti, lato: fonte.lato), d == v.dim else {
                throw NonTolto("il file tenuto «\(fonte.nome)» non c'è più con la dimensione giusta: il doppione non si "
                    + "può rifare")
            }
            guard let registro = registro else {
                registra(.daRicreare)
                return
            }
            let parte = Recinto.prefissoTemporaneo + "d\(v.n)-" + UUID().uuidString.prefix(8).lowercased()
            var riga = RigaRegistro(k, t: registro.adesso(), fase: .ricrea, a: posto, dim: v.dim, sha256: attesa)
            riga.parte = parte
            try registro.scrivi(riga, scarica: true)
            let modifica = try recinto.stato(fonte.componenti, lato: fonte.lato).map(Self.istante)
            let i = try recinto.scriviNuovo(la, parte: parte, modifica: modifica, lato: .backup, controlla: { i in
                guard i.dim == v.dim, i.sha256 == attesa else {
                    throw NonTolto("il file tenuto «\(fonte.nome)» non è più uguale al doppione: il doppione non si rifà")
                }
            }) { scrivi in
                try self.recinto.leggi(fonte.componenti, lato: fonte.lato) { try scrivi($0) }
            }
            if opzioni.interruzione == toltiInQuestoGiro { throw InterruzioneSimulata() }   // prove
            try registro.scrivi(RigaRegistro(k, t: registro.adesso(), fase: .ricreato, sha256: i.sha256), scarica: false)
            toltiInQuestoGiro += 1
            registra(.ricreato)
        } catch let e as InterruzioneSimulata {
            throw e
        } catch {
            let motivo = Self.motivo(error)
            if let r = registro {
                try r.scrivi(RigaRegistro(k, t: r.adesso(), fase: .tenuto, a: posto, motivo: motivo), scarica: false)
            }
            registra(.daControllare, motivo)
        }
    }

    /// La data di modifica di un file (per dare al doppione rifatto quella del file tenuto).
    static func istante(_ st: stat) -> Istante {
        #if canImport(Darwin)
        return Istante(secondi: Int64(st.st_mtimespec.tv_sec), nano: Int(st.st_mtimespec.tv_nsec))
        #else
        return Istante(secondi: Int64(st.st_mtim.tv_sec), nano: Int(st.st_mtim.tv_nsec))
        #endif
    }

    /// I temporanei che l'annullamento ha lasciato nel backup (doppioni rifatti a metà): solo quelli che il registro
    /// nomina nelle righe «ricrea».
    func temporaneiNelBackup() {
        for p in (registro?.lettura ?? lettura).temporaneiNelBackup.sorted() {
            let c = Percorsi.componenti(p)
            guard let nome = c.last else { continue }
            if let r = registro {
                do {
                    if try recinto.togliTemporaneo(cartella: Array(c.dropLast()), nome: nome, registro: r, lato: .backup) {
                        conti.temporanei += 1
                    }
                } catch {
                    temporaneiRimasti.append("\(p) (nel backup): \(Self.motivo(error))")
                }
            } else if case .file? = try? recinto.tipo(c, lato: .backup) {
                conti.temporanei += 1
            }
        }
    }

    // MARK: rapporto

    func rapportoSulPosto(esecuzione: String, _ sp: ContestoSulPosto) -> RapportoAnnullamento {
        let destinazione = recinto.radice.path
        let daControllare = conti.conto(.daControllare)
        let restano = daControllare.file + temporaneiRimasti.count
        let stato: StatoAnnullamento
        let codice: Int32
        var spiegazione: String
        let zipFrase = sp.ripristino.map { r in
            " Gli zip tolti dal riordino (\(Testo.numero(sp.zipTolti.count))) non tornano zip: i loro file tornano, identici, "
                + "in «\(backup.appendingPathComponent(r).path)», nelle cartelle che avevano dentro lo zip."
        } ?? ""
        if registro == nil {
            stato = .anteprima
            codice = daControllare.file > 0 ? 7 : 0
            let r = conti.conto(.daRimettere), d = conti.conto(.daRicreare), t = conti.conto(.daTogliere)
            if r.file + d.file + t.file + daControllare.file + conti.temporanei + conti.cartelleDelProgramma == 0 {
                spiegazione = "Anteprima: non c'è niente da annullare in «\(destinazione)»"
                    + (conti.conto(.giaFatto).file + conti.conto(.giaTolto).file > 0 ? " (il riordino è già stato annullato)." : ".")
            } else {
                var parti: [String] = []
                if r.file > 0 { parti.append("rimetterei nel backup \(Testo.conta(r.file, "file", "file")) (\(Testo.byte(r.byte)))") }
                if d.file > 0 {
                    parti.append("rifarei \(Testo.conta(d.file, "doppione", "doppioni")) degli zip tolti, copie identiche del "
                        + "file tenuto (\(Testo.byte(d.byte)))")
                }
                if t.file > 0 {
                    parti.append("toglierei dal risultato \(Testo.conta(t.file, "copia", "copie")) di file che sono ancora nel "
                        + "backup (dentro gli zip rimasti, o viste e indice: \(Testo.byte(t.byte)))")
                }
                spiegazione = "Anteprima: non ho toccato nulla. Con «--si» "
                    + (parti.isEmpty ? "toglierei solo le cartelle vuote del risultato" : Testo.elenco(parti))
                    + ". I file sciolti tornano al loro posto di prima, con lo stesso nome. Prima di spostare ogni file ne "
                    + "rileggo l'impronta: un file cambiato dopo il riordino resta dov'è." + zipFrase
            }
            if daControllare.file > 0 {
                spiegazione += " \(Testo.conta(daControllare.file, "file resterebbe", "file resterebbero")) dov'è: guarda "
                    + "l'elenco con il motivo."
            }
        } else if restano == 0 {
            stato = .completo
            codice = 0
            let r = conti.conto(.rimesso), d = conti.conto(.ricreato), t = conti.conto(.tolto)
            var parti: [String] = []
            if r.file > 0 { parti.append("\(Testo.conta(r.file, "file è tornato", "file sono tornati")) nel backup (\(Testo.byte(r.byte)))") }
            if d.file > 0 { parti.append("\(Testo.conta(d.file, "doppione rifatto", "doppioni rifatti"))") }
            if t.file > 0 { parti.append("\(Testo.conta(t.file, "copia tolta", "copie tolte")) dal risultato") }
            spiegazione = "Annullamento finito: " + (parti.isEmpty ? "non c'era più niente da rimettere" : Testo.elenco(parti))
                + (sp.zipTolti.isEmpty ? ". Il backup è tornato com'era prima del riordino." : ". Ogni file è tornato nel backup.")
                + zipFrase + " Restano il registro e i rapporti in "
                + "«\(destinazione)/\(Recinto.cartellaLavoro)» (la storia del lavoro)."
        } else {
            stato = .daControllare
            codice = 7
            spiegazione = "Annullamento finito, ma \(Testo.conta(restano, "file è rimasto", "file sono rimasti")) da "
                + "controllare: guarda l'elenco con il motivo. Nessun file è stato cancellato: ognuno è nel risultato o nel "
                + "backup. Rilanciando lo stesso comando riprovo solo quelli." + zipFrase
        }
        var r = RapportoAnnullamento(destinazione: destinazione, stato: stato, codice: codice, spiegazione: spiegazione)
        r.modalita = SulPosto.modalita
        r.backup = backup.path
        r.ripristino = sp.ripristino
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
}
