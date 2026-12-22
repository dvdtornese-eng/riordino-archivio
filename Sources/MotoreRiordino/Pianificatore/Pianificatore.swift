// Pianificatore.swift
// Dall'analisi (Inventario + Riconoscitore + Abbinatore) al PIANO del riordino (spec § 4.2, § 8).
// SOLO LETTURA: si leggono il backup (per le impronte dei possibili doppioni) e lo stato della destinazione;
// non si scrive, sposta o cancella nulla. Il piano è sempre lo stesso per lo stesso backup e le stesse opzioni:
// ogni elenco ha un ordine fisso, nessun dizionario decide l'ordine, nessuna data «di oggi» entra nel piano.
//
// Si pianificano Google Takeout (Foto, Posta, Drive, Documenti, Altro) e le copie di iCloud Foto (passo 8,
// PianificatoreICloud.swift): le due procedure passano dalle stesse fasi (destino di ogni file → doppioni per contenuto →
// dati accanto alla foto → nomi → viste → conti) e non si mescolano mai (una cartella mista si rifiuta).
// Una cartella di foto e video qualsiasi segue la stessa strada di iCloud Foto, con le sole date dei file.
// La libreria di Foto del Mac (.photoslibrary) non si apre: il piano dice come esportarla.

import Foundation

public enum Pianificatore {
    /// Margine di lavoro sulla destinazione (spec § 9.4: «+ 2 GB di lavoro»).
    public static let margineDiLavoro: UInt64 = 2_000_000_000

    public static func pianifica(cartella: URL, opzioni: OpzioniPiano = OpzioniPiano()) throws -> Piano {
        try pianificaConInventario(cartella: cartella, opzioni: opzioni).piano
    }

    /// Il piano e l'inventario da cui è nato: la voce `n` del piano è l'elemento `n - 1` dell'inventario
    /// (l'Esecutore legge da lì i byte di ogni file).
    static func pianificaConInventario(cartella: URL, opzioni: OpzioniPiano) throws -> (piano: Piano, inventario: Inventario) {
        // «Annulla» si guarda anche fra una fase e l'altra, non solo mentre si leggono i possibili doppioni: un backup
        // senza doppioni (o con i CRC già scritti negli zip) potrebbe non leggere nessun file e non fermarsi mai.
        func fermaSeChiesto() throws {
            if opzioni.controllo?.fermatoChiesto == true { throw PianoFermato() }
        }
        let inventario = try Inventario.crea(cartella: cartella)
        try fermaSeChiesto()
        var lavoro = Lavoro(inventario: inventario, opzioni: opzioni.analisi)
        let analisi = lavoro.esegui()
        try fermaSeChiesto()
        var p = Pianificazione(lavoro: lavoro, analisi: analisi, opzioni: opzioni)
        let piano = p.piano()
        if p.fermato { throw PianoFermato() }
        try fermaSeChiesto()
        return (piano, inventario)
    }

    /// Codice di uscita di «riordino anteprima» (coerente con «riordino analizza»):
    /// 0 piano pronto; 1 destinazione che non si può usare o conti che non tornano; 2 cartella mista;
    /// 3 vuota, non riconosciuta o non gestita (libreria di Foto del Mac); 5 spazio insufficiente.
    /// (Il 4 voleva dire «iCloud Foto, non ancora riordinabile»: dal passo 8 iCloud Foto si riordina e il 4 non c'è più.)
    public static func codiceDiUscita(_ piano: Piano) -> Int32 {
        if !Self.siRiordina(piano.riconoscimento) { return piano.riconoscimento.tipo == .misto ? 2 : 3 }
        if !piano.pronto || !piano.conti.tornano { return 1 }
        if let d = piano.destinazione, !d.usabile { return 1 }
        if piano.spazio.basta == false { return 5 }
        return 0
    }

    /// Il tipo di backup ha un piano? Google Takeout e le copie di iCloud Foto sì; la libreria di Foto del Mac,
    /// le cartelle miste, vuote o non riconosciute no.
    public static func siRiordina(_ r: Riconoscimento) -> Bool {
        switch r.tipo {
        case .googleTakeout: return true
        case .iCloudFoto: return r.formaICloud != .libreriaFoto
        case .misto, .sconosciuto, .vuoto: return false
        }
    }
}

/// In quale parte del risultato andrebbe un file: decide quale copia tenere fra i doppioni
/// e dove serve un collegamento al posto del doppione.
enum Area: Int, Comparable {
    /// Foto/AAAA/… e Foto/Senza data/: l'albero per data.
    case alberoFoto = 0
    /// Foto/Archivio, Cestino di Google, Bloccate, Condivise dal partner; per iCloud Nascosti, Eliminati di recente,
    /// Non più su iCloud.
    case fotoSeparate = 1
    case drive = 2
    case altro = 3

    static func < (a: Area, b: Area) -> Bool { a.rawValue < b.rawValue }
}

/// Il destino proposto per un file, prima dei doppioni e dei nomi doppi.
struct Proposta {
    var categoria: CategoriaFile
    var destino: TipoDestino
    /// Componenti del percorso nel risultato, già resi sicuri; nil se il file non si può scrivere (illeggibile).
    var percorso: [String]?
    var motivo: String
    var nomeCambiato: String?
    var data: DataFoto?
    var area: Area = .altro
    /// Dentro la stessa area: cartella per anno (0) prima della radice (1) e degli album (2).
    var rango = 3
    /// Foto, video e file di Drive: doppioni cercati per contenuto anche fra cartelle diverse (D4).
    var confrontaContenuto = false
    /// Nome della cartella dell'album (già reso sicuro), per la vista Foto/Album/.
    var album: String?
    /// iCloud: gli album di Apple (e le preferite) in cui compare: una vista Foto/Album/<album>/ per ognuno.
    var visteAlbum: [VistaAlbum] = []
    /// iCloud: il percorso d'origine per la precedenza fra copie, con il nome della parte davanti anche per i file
    /// negli zip («iCloud Photos Part 1 of 3/Photos/IMG_0104.JPG»): gli zip e le stesse parti già estratte danno lo
    /// stesso risultato. nil = il percorso del file così com'è.
    var origine: String?
    /// Solo Drive: percorso dentro Drive (per la vista per contesto).
    var dentroDrive: [String]?
}

/// Una vista d'album chiesta per un file (iCloud): il nome dell'album e perché.
struct VistaAlbum: Equatable {
    var album: String
    var motivo: String
}

struct Pianificazione {
    let lavoro: Lavoro
    let analisi: Analisi
    let opzioni: OpzioniPiano
    var elementi: [Elemento] { lavoro.elementi }
    var compatibili = false
    var destinazione: InfoDestinazione?

    var proposte: [Proposta] = []
    /// CRC calcolati per i file sciolti (solo dove serviva).
    var crcCalcolati: [Int: UInt32] = [:]
    var impronte: [Int: String] = [:]
    var doppioneDi: [Int: Int] = [:]
    /// File di dati JSON → la foto di cui è il JSON proprio.
    var fotoDelJSON: [Int: Int] = [:]
    /// Google: foto o video con un file di dati abbinato da cui non è venuta la data → true se quel file non si legge,
    /// false se si legge ma non ha la data di scatto. Serve a dire il motivo giusto quando la foto resta senza data.
    var jsonSenzaData: [Int: Bool] = [:]
    /// iCloud: istruzioni .AAE e .xmp → la foto (capo dello scatto) accanto a cui vanno in Foto/.metadati.
    var datiDelloScatto: [Int: Int] = [:]
    /// iCloud: i problemi trovati facendo il piano (date illeggibili, album ambigui, foto nascoste…).
    var problemiICloud: [Problema] = []
    var letturaFallita: [String] = []
    /// Byte che si potrebbero leggere per i doppioni (stima alta, calcolata una volta sola prima di leggere: così la
    /// barra non torna indietro) e byte letti finora, CRC dei file sciolti compresi: per la barra di avanzamento.
    var daLeggere: UInt64 = 0
    var letti: UInt64 = 0
    /// La persona ha chiesto di fermarsi: da qui in poi non si legge più nulla.
    var fermato = false

    init(lavoro: Lavoro, analisi: Analisi, opzioni: OpzioniPiano) {
        self.lavoro = lavoro
        self.analisi = analisi
        self.opzioni = opzioni
    }

    // MARK: - il piano

    mutating func piano() -> Piano {
        if let d = opzioni.destinazione {
            destinazione = EsameDestinazione.esamina(d, sorgente: lavoro.inventario.cartella)
        }
        compatibili = opzioni.nomiCompatibili ?? EsameDestinazione.vuoleNomiCompatibili(destinazione?.tipoVolume)
        let registrate = OpzioniRegistrate(schemaFoto: opzioni.schemaFoto, fusoOrario: opzioni.fusoOrario.identifier,
                                           nomiCompatibili: compatibili, regoleContesto: opzioni.regoleContesto,
                                           tipo: opzioni.analisi.tipoForzato)
        guard Pianificatore.siRiordina(analisi.riconoscimento) else { return pianoNonPronto(registrate) }

        // le stesse fasi per i due tipi: destino di ogni file → doppioni per contenuto → dati accanto alla foto →
        // doppioni nello stesso posto; poi (qui sotto, in comune) nomi, viste, voci e conti
        let produrre: [DaProdurre]
        let richiesteViste: [RichiestaVista]
        var conDrive = false
        if analisi.riconoscimento.tipo == .googleTakeout {
            let servizi = lavoro.serviziGoogle()
            let foto = servizi.foto.map { lavoro.classificaFoto(indici: servizi.perServizio[$0]!) }
            proponi(servizi: servizi, foto: foto)
            if !opzioni.soloStima {   // legge i contenuti: non nei conti veloci
                iniziaLettura()
                cercaDoppioniPerContenuto()
            }
            collocaMetadati()
            if !opzioni.soloStima { cercaDoppioniNelloStessoPosto() }
            // file che nasceranno nei passi successivi: i loro nomi si tengono liberi
            produrre = servizi.posta == nil ? daProdurre(posta: nil)
                : daProdurre(posta: analisi.google?.posta ?? RiepilogoPosta(cartella: servizi.posta!))
            conDrive = servizi.drive != nil
        } else {
            // iCloud Foto (procedura A, PianificatoreICloud.swift)
            proponiICloud()
            if !opzioni.soloStima {   // legge i contenuti: non nei conti veloci
                iniziaLettura()
                cercaDoppioniPerContenuto()
            }
            collocaMetadatiICloud()
            if !opzioni.soloStima { cercaDoppioniNelloStessoPosto() }
            produrre = daProdurre(posta: nil)
        }
        // viste richieste (album, documenti, contesto, posto dei doppioni)
        richiesteViste = richiesteDiViste()

        // nomi: prima i file del piano, poi le viste; chi viene prima nell'ordine tiene il nome
        let fisici = elementi.indices.filter { proposte[$0].percorso != nil && doppioneDi[$0] == nil }
            .sorted { chiaveOrdine($0) < chiaveOrdine($1) }
        var riservatore = Riservatore(cartelleDi: fisici.map { proposte[$0].percorso! } + richiesteViste.map(\.percorso)
                                      + produrre.map { Percorsi.componenti($0.a) })
        // anche il nome dell'indice delle viste resta libero (nasce solo se ci sono viste)
        _ = riservatore.assegna(produrre.map { Percorsi.componenti($0.a) } + [[NomiRisultato.indiceViste]])
        let assegnati = riservatore.assegna(fisici.map { proposte[$0].percorso! })
        var finale: [Int: [String]] = [:]
        for (i, k) in fisici.enumerated() { finale[k] = assegnati[i] }

        // una vista che cadrebbe proprio sul file che mostra non serve; due viste uguali sono una sola
        var visteBuone: [RichiestaVista] = []
        var giàViste = Set<String>()
        for v in richiesteViste.sorted(by: { $0.ordine < $1.ordine }) {
            let k = NomiSicuri.chiave(v.percorso)
            if let f = finale[v.di], NomiSicuri.chiave(f) == k { continue }
            if !giàViste.insert("\(k)|\(v.di)").inserted { continue }
            visteBuone.append(v)
        }
        let percorsiViste = riservatore.assegna(visteBuone.map(\.percorso))

        // voci del piano, nell'ordine dell'inventario
        var voci: [VocePiano] = []
        voci.reserveCapacity(elementi.count)
        for (k, e) in elementi.enumerated() {
            let p = proposte[k]
            let doppio = doppioneDi[k]
            var nomeCambiato = p.nomeCambiato
            var a: String?
            if doppio == nil, let f = finale[k] {
                a = f.joined(separator: "/")
                if f.last != p.percorso?.last {
                    nomeCambiato = Testo.unisci(nomeCambiato, "nome già usato nella stessa cartella: diventa «\(f.last!)»")
                }
            }
            let crc = e.crc ?? crcCalcolati[k]
            let azione: Azione = a == nil ? .nessuna : (e.archivio != nil ? .estrai : .copia)
            voci.append(VocePiano(
                n: k + 1, da: da(e), dim: e.dimensione, crc: crc.map { String(format: "%08x", $0) },
                categoria: p.categoria, destino: doppio != nil ? .doppione : p.destino, azione: azione, a: a,
                motivo: doppio.map { "stesso contenuto di «\(da(elementi[$0]))» (stessa impronta SHA-256): "
                    + "tengo un solo file, qui nessuna copia" } ?? p.motivo,
                data: p.data, doppioneDi: doppio.map { $0 + 1 }, sha256: impronte[k],
                nomeCambiato: doppio == nil ? nomeCambiato : nil))
        }
        var viste: [Vista] = []
        for (i, v) in visteBuone.enumerated() {
            let f = percorsiViste[i]
            var cambio = v.nomeCambiato
            if f.last != v.percorso.last { cambio = Testo.unisci(cambio, "nome già usato nella stessa cartella: diventa «\(f.last!)»") }
            viste.append(Vista(n: 0, tipo: v.tipo, a: f.joined(separator: "/"), di: v.di + 1, motivo: v.motivo, nomeCambiato: cambio))
        }
        viste.sort { ($0.a, $0.di) < ($1.a, $1.di) }
        viste = viste.enumerated().map { i, v in Vista(n: i + 1, tipo: v.tipo, a: v.a, di: v.di, motivo: v.motivo, nomeCambiato: v.nomeCambiato) }

        let conti = contiDel(voci: voci, viste: viste)
        let spazio = spazioPer(conti)
        let problemi = analisi.problemi + problemiICloud
            + problemiDel(voci: voci, viste: viste, conti: conti, spazio: spazio, drive: conDrive)
        let spiegazione = "Piano pronto: \(Testo.conta(conti.nelBackup.file, "file", "file")) del backup, "
            + (conti.tornano ? "ognuno con il suo posto." : "ma i conti NON tornano: c'è un errore nel programma.")
        return Piano(sorgente: lavoro.inventario.cartella.path, riconoscimento: analisi.riconoscimento, pronto: true,
                     spiegazione: spiegazione, opzioni: registrate, file: voci, viste: viste,
                     daProdurre: produrre + visteHTML(viste), conti: conti, destinazione: destinazione,
                     spazio: spazio, problemi: problemi)
    }

    func pianoNonPronto(_ registrate: OpzioniRegistrate) -> Piano {
        let r = analisi.riconoscimento
        let spiegazione: String
        switch r.tipo {
        case .iCloudFoto where r.formaICloud == .libreriaFoto:
            spiegazione = r.spiegazione
        default:
            spiegazione = "Non preparo un piano: " + r.spiegazione
        }
        var conti = Conti()
        conti.nelBackup = ContoFileByte(file: elementi.count, byte: elementi.reduce(0) { $0 + $1.dimensione })
        conti.ignorati = lavoro.inventario.ignorati.count
        let spazio = Spazio(daScrivere: 0, margine: 0, necessario: 0, necessarioConCloni: nil, libero: destinazione?.liberi,
                            basta: nil, spiegazione: "Nessun piano, nessun conto dello spazio.")
        return Piano(sorgente: lavoro.inventario.cartella.path, riconoscimento: r, pronto: false, spiegazione: spiegazione,
                     opzioni: registrate, file: [], viste: [], daProdurre: [], conti: conti, destinazione: destinazione,
                     spazio: spazio, problemi: analisi.problemi)
    }

    /// «zip!percorso» oppure il percorso del file sciolto.
    func da(_ e: Elemento) -> String {
        if let a = e.archivio { return lavoro.inventario.archivi[a].nome + "!" + e.percorso }
        return e.percorso
    }

    // MARK: - destino proposto per ogni file

    mutating func proponi(servizi: ServiziGoogle, foto: ClassificazioneFoto?) {
        let fuso = opzioni.fusoOrario
        proposte = elementi.indices.map { _ in Proposta(categoria: .fuoriTakeout, destino: .nonRiconosciuto, percorso: nil, motivo: "") }

        // --- date di foto e video (spec § 8.1): JSON → JSON dell'originale / della foto → stessa foto con
        // lo stesso nome → data scritta dentro il file → data nel nome del file → di nuovo lo stesso nome →
        // solo l'anno, dalla cartella «Foto del 2019» → «Senza data»
        var date: [Int: DataFoto] = [:]
        var partner = Set<Int>()
        if let f = foto {
            for (posto, k) in f.media.enumerated() {
                let esito = f.abbinamento.esiti[posto]
                let (j, fonte): (Int?, FonteData) = {
                    switch esito {
                    case .proprio(let j, _): return (j, .json)
                    case .dallOriginale(let j): return (j, .jsonOriginale)
                    case .dallaCompagna(let j): return (j, .jsonCompagna)
                    case .nessuno: return (nil, .json)
                    }
                }()
                guard let j = j else { continue }
                let kj = f.sidecar[j]
                if case .proprio = esito { fotoDelJSON[kj] = k }
                // il file di dati c'è ma non si legge (rovinato o troppo grande): la data viene dalle altre fonti
                guard let info = lavoro.infoJSON[kj] else { jsonSenzaData[k] = true; continue }
                if info.partner { partner.insert(k) }
                if let ist = info.istanteScatto, ist != 0, let g = Giorno.di(istante: ist, fuso: fuso) {
                    date[k] = DataFoto(giorno: g.testo, fonte: fonte, istante: ist, da: kj + 1)
                } else {
                    jsonSenzaData[k] = false
                }
            }
            // stesso scatto, stesso nome nella stessa cartella (RAW + JPEG, Live Photo senza abbinamento); la cartella è
            // quella dentro il servizio, così «Takeout/…» e «Takeout 2/…» (zip estratti dal Mac) sono la stessa
            let perNome = Dictionary(grouping: f.media, by: { "\(lavoro.cartellaNelServizio($0))/\(Percorsi.radice(elementi[$0].nome))" })
            func prendiDalloStessoNome() {
                for k in f.media where date[k] == nil {
                    let chiave = "\(lavoro.cartellaNelServizio(k))/\(Percorsi.radice(elementi[k].nome))"
                    if let c = perNome[chiave]?.first(where: { $0 != k && date[$0] != nil && date[$0]!.fonte != .stessoNome }),
                       let d = date[c] {
                        date[k] = DataFoto(giorno: d.giorno, fonte: .stessoNome, istante: d.istante, da: c + 1)
                        if partner.contains(c) { partner.insert(k) }
                    }
                }
            }
            prendiDalloStessoNome()
            // l'anno della cartella («Foto del 2019»): Google la fa con la data di scatto che conosce. Il 1970 non vale:
            // è dove finisce chi una data non ce l'ha.
            func annoDellaCartella(_ k: Int) -> Int? {
                let sotto = lavoro.sottocartellaFoto(k)
                guard f.tipoDi[sotto] == .anno, let a = NomiGoogle.anno(sotto), a != 1970 else { return nil }
                return a
            }
            // data scritta dentro il file dopo il JSON e lo stesso nome, prima della data nel nome: si leggono solo le foto
            // rimaste senza data. Se il file dice solo quando è stato creato o modificato (non quando è stato scattato) e
            // non va d'accordo con l'anno della cartella, vale la cartella: è la data di un'esportazione.
            for k in f.media where date[k] == nil {
                guard let t = dataDentroIlFile(k) else { continue }
                if !t.sicura, let anno = annoDellaCartella(k), !Self.concorda(t.giorno, anno: anno) { continue }
                date[k] = DataFoto(giorno: t.giorno.testo, fonte: .dentroIlFile, istante: t.istante, da: nil)
            }
            for k in f.media where date[k] == nil {
                if let g = DataNelNome.giorno(elementi[k].nome) {
                    date[k] = DataFoto(giorno: g.testo, fonte: .nomeFile, istante: nil, da: nil)
                }
            }
            // il video di una Live Photo, o il RAW, accanto a una foto che ha appena avuto la sua data
            prendiDalloStessoNome()
            for k in f.media where date[k] == nil {
                if let anno = annoDellaCartella(k) {
                    date[k] = DataFoto(giorno: String(format: "%04d", anno), fonte: .cartellaAnno, istante: nil, da: nil)
                }
            }
        }

        for (k, e) in elementi.enumerated() {
            let posto = lavoro.posti[k]
            var p: Proposta
            if !posto.sottoTakeout {
                p = Proposta(categoria: .fuoriTakeout, destino: .nonRiconosciuto,
                             percorso: [NomiRisultato.daControllare] + Percorsi.componenti(e.percorsoNFC),
                             motivo: (lavoro.senzaTakeout ? "non sta con le foto, la posta o gli altri file di Google"
                                      : "è fuori dalla cartella «Takeout»") + ": non so a che servizio appartiene, lo metto da parte")
            } else if let s = posto.servizio {
                if s == servizi.foto, let f = foto {
                    p = propostaFoto(k, f: f, date: date, partner: partner)
                } else if s == servizi.posta {
                    if e.estensione == "mbox" {
                        p = Proposta(categoria: .posta, destino: .sistemato, percorso: [NomiRisultato.posta] + posto.dentro,
                                     motivo: "la posta resta un file unico, così come l'ha scaricata Google; "
                                        + "indice e allegati arriveranno al passo della posta")
                    } else {
                        p = Proposta(categoria: .altroPosta, destino: .lasciatoComE, percorso: [NomiRisultato.posta] + posto.dentro,
                                     motivo: "file del servizio di posta che non è una casella di posta (mbox): copiato senza modifiche")
                    }
                } else if s == servizi.drive {
                    p = Proposta(categoria: .drive, destino: .sistemato, percorso: [NomiRisultato.drive] + posto.dentro,
                                 motivo: "Google Drive: stessa cartella che aveva su Drive")
                    p.area = .drive
                    p.rango = 0
                    p.confrontaContenuto = true
                    p.dentroDrive = posto.dentro
                } else {
                    p = Proposta(categoria: .altroServizio, destino: .lasciatoComE, percorso: [NomiRisultato.altro, s] + posto.dentro,
                                 motivo: "servizio di Takeout «\(s)» che questa versione non riordina: copiato senza modifiche")
                }
            } else {
                p = Proposta(categoria: .takeout, destino: .lasciatoComE, percorso: [NomiRisultato.altro] + posto.dentro,
                             motivo: "file di Takeout fuori dai servizi (per esempio l'indice archive_browser.html): copiato senza modifiche")
            }
            rifinisci(&p, e)
            proposte[k] = p
        }
    }

    /// Per ogni proposta, Google o iCloud: nomi sicuri sul disco di destinazione (anche quelli degli album), e nessuna
    /// azione per i file che non si possono estrarre (si dice perché).
    func rifinisci(_ p: inout Proposta, _ e: Elemento) {
        if let percorso = p.percorso {
            var sicuro: [String] = []
            for c in percorso {
                let (n, motivo) = NomiSicuri.nome(c, compatibili: compatibili)
                sicuro.append(n)
                if let m = motivo { p.nomeCambiato = Testo.unisci(p.nomeCambiato, "«\(Percorsi.nfc(c))»: \(m)") }
            }
            p.percorso = sicuro
            if let a = p.album { p.album = NomiSicuri.nome(a, compatibili: compatibili).nome }
            p.visteAlbum = p.visteAlbum.map {
                VistaAlbum(album: NomiSicuri.nome($0.album, compatibili: compatibili).nome, motivo: $0.motivo)
            }
        }
        if let v = e.voce, v.cifrata || !v.metodoGestito {
            p.destino = .nonRiconosciuto
            p.percorso = nil
            p.confrontaContenuto = false
            p.album = nil
            p.visteAlbum = []
            p.dentroDrive = nil
            p.motivo = v.cifrata ? "è protetto da password: non posso estrarlo" : "è compresso in un modo che non so leggere: non posso estrarlo"
        }
    }

    func propostaFoto(_ k: Int, f: ClassificazioneFoto, date: [Int: DataFoto], partner: Set<Int>) -> Proposta {
        let e = elementi[k]
        let dentro = lavoro.posti[k].dentro
        let sotto = lavoro.sottocartellaFoto(k)
        let tipo = f.tipoDi[sotto] ?? .radice
        if TipiFile.eMedia(e.estensione) {
            let video = TipiFile.eVideo(e.estensione)
            var percorso = [NomiRisultato.foto]
            var separata: String?
            switch tipo {
            case .archivio: percorso.append(NomiRisultato.archivio); separata = "era nell'Archivio di Google Foto"
            case .cestino: percorso.append(NomiRisultato.cestino); separata = "era nel Cestino di Google Foto"
            case .bloccata: percorso.append(NomiRisultato.bloccate); separata = "era nella cartella bloccata"
            default:
                if partner.contains(k) { percorso.append(NomiRisultato.partner); separata = "è condivisa dal partner" }
            }
            let data = date[k]
            // perché manca il giorno: il file di dati manca, non si legge, oppure si legge ma non ha la data
            let mancante = (jsonSenzaData[k].map {
                "il file di dati (JSON) abbinato " + ($0 ? "non si legge" : "non ha la data di scatto")
            } ?? "niente file di dati con la data di scatto") + ", e non c'è una data né dentro il file né nel nome"
            var motivo: String
            if let d = data, let g = Giorno(testo: d.giorno) {
                percorso += opzioni.schemaFoto.cartelle(g)
                motivo = "\(video ? "video" : "foto") con data \(g.esteso), " + Self.descrizione(d.fonte)
            } else if let anno = data?.soloAnno {
                percorso += opzioni.schemaFoto.cartelle(soloAnno: anno)
                motivo = "\(video ? "video" : "foto") di cui si sa solo l'anno, il \(anno), "
                    + Self.descrizione(.cartellaAnno) + ": " + mancante
            } else {
                percorso.append(NomiRisultato.senzaData)
                motivo = "\(video ? "video" : "foto") senza data: " + mancante
            }
            if let s = separata { motivo += "; \(s): la tengo separata dalle altre" }
            percorso.append(e.nome)
            var p = Proposta(categoria: video ? .video : .foto, destino: .sistemato, percorso: percorso, motivo: motivo, data: data)
            p.area = separata == nil ? .alberoFoto : .fotoSeparate
            switch tipo {
            case .anno: p.rango = 0
            case .radice: p.rango = 1
            case .album: p.rango = 2
            default: p.rango = 3
            }
            p.confrontaContenuto = true
            if tipo == .album { p.album = sotto }
            return p
        }
        if e.estensione == "json" {
            // D6 e § 8.1: in Foto/.metadati con lo stesso percorso relativo della foto. Qui il posto provvisorio
            // (il percorso che aveva dentro Google Foto); quello della foto si sa dopo i doppioni (collocaMetadati).
            let info = lavoro.infoJSON[k]
            let motivo: String
            var percorso = [NomiRisultato.foto, NomiRisultato.metadati] + dentro
            if let m = fotoDelJSON[k] {
                motivo = "file di dati della foto «\(elementi[m].nome)» (data, luogo, descrizione): conservato in "
                    + "Foto/.metadati, nella stessa cartella della foto; la foto resta intatta"
            } else if info?.album == true && tipo == .album {
                motivo = "dati dell'album «\(sotto)»: conservati in Foto/.metadati/Album, come la vista dell'album"
                percorso = [NomiRisultato.foto, NomiRisultato.metadati, NomiRisultato.album, sotto, e.nome]
            } else if info?.sidecar == true || info == nil {
                motivo = "file di dati senza la sua foto (forse in una parte mancante): conservato in Foto/.metadati "
                    + "con il percorso che aveva nel backup"
            } else {
                motivo = "file di dati di Google Foto: conservato in Foto/.metadati con il percorso che aveva nel backup"
            }
            return Proposta(categoria: .datiFoto, destino: .metadati, percorso: percorso, motivo: motivo)
        }
        return Proposta(categoria: .altroFoto, destino: .nonRiconosciuto,
                        percorso: [NomiRisultato.daControllare] + Percorsi.componenti(e.percorsoNFC),
                        motivo: "è nella cartella delle foto ma non è né una foto, né un video, né un file di dati: lo metto da parte")
    }

    static func descrizione(_ f: FonteData) -> String {
        switch f {
        case .json: return "presa dal suo file di dati (JSON)"
        case .jsonOriginale: return "presa dal file di dati dell'originale: è una versione modificata"
        case .jsonCompagna: return "presa dal file di dati della foto: è il video di una Live Photo"
        case .stessoNome: return "presa dalla foto con lo stesso nome nella stessa cartella (stesso scatto, per esempio RAW + JPEG)"
        case .dentroIlFile: return "scritta dentro il file (l'EXIF di una foto, la data di ripresa di un video)"
        case .nomeFile: return "scritta nel nome del file"
        case .cartellaAnno: return "preso dal nome della cartella in cui stava"
        case .csvApple: return "presa dalla sua riga di «Photo Details.csv» (originalCreationDate, in UTC)"
        case .cartellaGiorno: return "presa dai nomi delle cartelle in cui stava"
        case .stessoScatto: return "presa dall'altro file dello stesso scatto (Live Photo o versione modificata): restano insieme"
        }
    }

    // MARK: - doppioni (D4: un solo file fisico)

    /// Ordine di precedenza: decide quale copia si tiene fra i doppioni e chi tiene il nome fra i nomi uguali.
    func chiaveOrdine(_ k: Int) -> ChiaveOrdine {
        let p = proposte[k]
        let e = elementi[k]
        var senzaData = 0   // 0 giorno conosciuto, 1 solo l'anno, 2 nessuna data
        if p.categoria == .foto || p.categoria == .video {
            if let d = p.data { senzaData = d.soloAnno == nil ? 0 : 1 } else { senzaData = 2 }
        }
        return ChiaveOrdine(percorso: p.percorso.map(NomiSicuri.chiave) ?? "", area: p.area.rawValue,
                            senzaData: senzaData,
                            rango: p.rango, origine: p.origine ?? e.percorsoNFC, archivio: e.archivio ?? -1, indice: k)
    }

    /// Precedenza fra copie identiche: prima l'albero delle foto, poi le foto separate, poi Drive;
    /// prima chi ha il giorno, poi chi ha solo l'anno; poi le cartelle per anno, la radice, gli album; poi il percorso
    /// originale.
    func precede(_ a: Int, _ b: Int) -> Bool {
        let x = chiaveOrdine(a), y = chiaveOrdine(b)
        return (x.area, x.senzaData, x.rango, x.origine, x.archivio, x.indice)
            < (y.area, y.senzaData, y.rango, y.origine, y.archivio, y.indice)
    }

    /// I file che si confrontano per contenuto: foto, video e file di Drive con un posto (mai i file vuoti).
    func candidatiPerContenuto() -> [Int] {
        elementi.indices.filter {
            proposte[$0].confrontaContenuto && proposte[$0].percorso != nil && elementi[$0].dimensione > 0
        }
    }

    /// Tutti gli altri file con un posto: sono doppioni solo se vanno nello stesso posto del risultato.
    /// (L'elenco non cambia dopo i doppioni per contenuto: si sposta solo il posto dei file di dati.)
    func candidatiNelloStessoPosto() -> [Int] {
        elementi.indices.filter { !proposte[$0].confrontaContenuto && proposte[$0].percorso != nil }
    }

    /// Foto, video e file di Drive: doppioni per contenuto, anche fra cartelle diverse (mai i file vuoti).
    mutating func cercaDoppioniPerContenuto() {
        segnaUguali(candidatiPerContenuto())
    }

    /// Prima di leggere il primo byte: il totale della barra (poi non cambia più) e un primo avanzamento a zero.
    mutating func iniziaLettura() {
        daLeggere = stimaDaLeggere()
        if daLeggere > 0 { opzioni.controllo?.progresso(letti: 0, daLeggere: daLeggere) }
    }

    /// Stima alta dei byte che la ricerca dei doppioni può leggere, calcolata PRIMA di cominciare: così il totale della
    /// barra resta fermo e la barra non torna mai indietro. Si legge solo un file che ha almeno un altro file della
    /// stessa dimensione: un file sciolto si legge due volte (CRC e impronta), quello di uno zip una (il CRC è già
    /// nell'elenco dello zip). Per gli altri file (fase «nello stesso posto») il posto dei file di dati delle foto si
    /// decide solo dopo i doppioni per contenuto: qui basta un file della stessa dimensione, ovunque vada (stima alta).
    func stimaDaLeggere() -> UInt64 {
        // somme che si fermano al massimo: uno zip rovinato può dichiarare dimensioni enormi
        func somma(_ a: UInt64, _ b: UInt64) -> UInt64 {
            let (r, oltre) = a.addingReportingOverflow(b)
            return oltre ? UInt64.max : r
        }
        func costo(_ k: Int) -> UInt64 {
            let e = elementi[k]
            return e.crc == nil ? somma(e.dimensione, e.dimensione) : e.dimensione
        }
        func stima(_ indici: [Int]) -> UInt64 {
            var totale: UInt64 = 0
            for gruppo in Dictionary(grouping: indici, by: { elementi[$0].dimensione }).values where gruppo.count > 1 {
                for k in gruppo { totale = somma(totale, costo(k)) }
            }
            return totale
        }
        return somma(stima(candidatiPerContenuto()), stima(candidatiNelloStessoPosto()))
    }

    /// Il file di dati di una foto va in Foto/.metadati con lo stesso percorso relativo della foto
    /// (spec § 8.1): Foto/2019/2019-07/IMG.JPG → Foto/.metadati/2019/2019-07/IMG.JPG.supplemental-metadata.json.
    /// Se la foto è un doppione che sta in un album, il suo JSON va accanto alla vista dell'album
    /// (Foto/.metadati/Album/<album>/): i dati dell'album non si mescolano con quelli della foto dell'anno.
    /// Il JSON tiene il suo nome; se la foto non ha un posto (illeggibile), resta il percorso che aveva nel backup.
    mutating func collocaMetadati() {
        for (j, m) in fotoDelJSON.sorted(by: { $0.key < $1.key }) {
            guard let pj = proposte[j].percorso, proposte[j].destino == .metadati,
                  let pf = proposte[m].percorso, pf.count >= 2 else { continue }
            let cartella: [String]
            if doppioneDi[m] != nil, let album = proposte[m].album {
                cartella = [NomiRisultato.album, album]
            } else {
                cartella = Array(pf.dropFirst().dropLast())
            }
            proposte[j].percorso = [NomiRisultato.foto, NomiRisultato.metadati] + cartella + [pj.last!]
        }
    }

    /// Tutti gli altri file: doppioni solo se vanno nello stesso posto del risultato con lo stesso contenuto
    /// (per esempio lo stesso file in due zip).
    mutating func cercaDoppioniNelloStessoPosto() {
        let perPosto = Dictionary(grouping: candidatiNelloStessoPosto(), by: { NomiSicuri.chiave(proposte[$0].percorso!) })
        for chiave in perPosto.keys.sorted() where perPosto[chiave]!.count > 1 {
            segnaUguali(perPosto[chiave]!)
        }
    }

    /// Fra questi file trova quelli identici (dimensione → CRC-32 → SHA-256) e segna i doppioni.
    mutating func segnaUguali(_ indici: [Int]) {
        // il totale da leggere per la barra è già calcolato (stimaDaLeggere), prima di cominciare
        let perDimensione = Dictionary(grouping: indici, by: { elementi[$0].dimensione })
        for dimensione in perDimensione.keys.sorted() {
            let stessi = perDimensione[dimensione]!
            guard stessi.count > 1 else { continue }
            var perCRC: [UInt32: [Int]] = [:]
            for k in stessi {
                guard let c = crc(k) else { continue }
                perCRC[c, default: []].append(k)
            }
            for c in perCRC.keys.sorted() {
                let candidati = perCRC[c]!
                guard candidati.count > 1 else { continue }
                var perImpronta: [String: [Int]] = [:]
                for k in candidati {
                    guard let h = impronta(k) else { continue }
                    perImpronta[h, default: []].append(k)
                }
                for h in perImpronta.keys.sorted() {
                    let uguali = perImpronta[h]!
                    guard uguali.count > 1 else { continue }
                    let tenuto = uguali.min(by: precede)!
                    for k in uguali where k != tenuto { doppioneDi[k] = tenuto }
                }
            }
        }
    }

    /// Se la persona ha chiesto di fermarsi, il piano non legge più niente (chi chiama riceve nil senza errori).
    mutating func fermaSeRichiesto() -> Bool {
        if !fermato, opzioni.controllo?.fermatoChiesto == true { fermato = true }
        return fermato
    }

    /// CRC-32 del file `k`: per i file degli zip è già nell'elenco; per i file sciolti si legge il file (e si conta
    /// nella barra). Nil se la lettura fallisce o se la persona chiede di fermarsi (anche a metà del file).
    mutating func crc(_ k: Int) -> UInt32? {
        if let c = elementi[k].crc ?? crcCalcolati[k] { return c }
        if fermaSeRichiesto() { return nil }
        var calcolo = CalcoloCRC()
        guard leggiFermabile(k, { calcolo.aggiungi($0) }) else { return nil }
        let c = calcolo.valore
        crcCalcolati[k] = c
        contaLetti(k)
        return c
    }

    /// Impronta SHA-256 del file `k`. Nil se la lettura fallisce o se la persona chiede di fermarsi: un'impronta letta
    /// a metà non si salva mai (non è l'impronta del file).
    mutating func impronta(_ k: Int) -> String? {
        if let h = impronte[k] { return h }
        if fermaSeRichiesto() { return nil }
        var sha = SHA256()
        guard leggiFermabile(k, { sha.aggiungi($0) }) else { return nil }
        let h = SHA256.esadecimale(impronta: sha.fine())
        impronte[k] = h
        contaLetti(k)
        return h
    }

    /// Legge tutto il file `k` a pezzi, guardando fra un pezzo e l'altro se la persona ha chiesto di fermarsi.
    /// Vero solo se il file è stato letto tutto; falso se la lettura è fallita (il file va fra le letture fallite) o se
    /// ci si è fermati a metà (da qui in poi il piano non legge più nulla).
    mutating func leggiFermabile(_ k: Int, _ ricevi: ([UInt8]) -> Void) -> Bool {
        let controllo = opzioni.controllo
        var interrotto = false
        do {
            try lavoro.lettore.scorri(elementi[k]) { pezzo in
                if controllo?.fermatoChiesto == true {
                    interrotto = true
                    return false
                }
                ricevi(pezzo)
                return true
            }
        } catch {
            letturaFallita.append(elementi[k].percorsoNFC)
            return false
        }
        if interrotto {
            fermato = true
            return false
        }
        return true
    }

    /// La data scritta dentro il file. Nil se non c'è, se non si legge o se la persona chiede di fermarsi. Non passa dalla
    /// barra: di ogni file si leggono pochi KB, prima dei doppioni. Nella stima dei conti non si legge niente.
    mutating func dataDentroIlFile(_ k: Int) -> DataNelFile.Trovata? {
        let e = elementi[k]
        let fuso = opzioni.fusoOrario
        guard !opzioni.soloStima, DataNelFile.estensioni.contains(e.estensione), !fermaSeRichiesto() else { return nil }
        let lettore = lavoro.lettore
        if lettore.siLeggeASalti(e) {
            return try? lettore.conSalti(e) { DataNelFile.trova($0, fuso: fuso) }
        }
        // compresso in uno zip: si legge solo in avanti. Prima l'inizio, che di solito basta
        guard let inizio = try? lettore.leggi(e, massimo: DataNelFile.byteDaLeggere),
              let formato = DataNelFile.formato(inizio) else { return nil }
        switch formato {
        case .jpeg:
            return DataNelFile.exifJPEG(inizio)
        case .video:
            var cercatore = CercatoreMoov()
            let controllo = opzioni.controllo
            try? lettore.scorri(e) { pezzo in
                if controllo?.fermatoChiesto == true { return false }
                return cercatore.aggiungi(pezzo)
            }
            return DataNelFile.dataVideo(moov: SorgenteByte(cercatore.moov), fuso: fuso)
        case .heif, .png, .webp, .tiff:
            if let t = DataNelFile.trova(SorgenteByte(inizio), fuso: fuso) { return t }
            guard e.dimensione > UInt64(inizio.count), e.dimensione <= DataNelFile.massimoImmagine,
                  let tutto = try? lettore.leggi(e) else { return nil }
            return DataNelFile.trova(SorgenteByte(tutto), fuso: fuso)
        }
    }

    /// Un giorno va d'accordo con l'anno di una cartella? Google conta gli anni delle sue in UTC: la notte di capodanno il
    /// giorno può essere dell'anno accanto.
    static func concorda(_ g: Giorno, anno: Int) -> Bool {
        g.anno == anno || (g.anno == anno - 1 && g.mese == 12 && g.giorno == 31)
            || (g.anno == anno + 1 && g.mese == 1 && g.giorno == 1)
    }

    /// Un file letto tutto (CRC o impronta): avanti la barra.
    mutating func contaLetti(_ k: Int) {
        letti += elementi[k].dimensione
        opzioni.controllo?.progresso(letti: letti, daLeggere: daLeggere)
    }

    // MARK: - viste (D4: collegamenti, mai copie)

    struct RichiestaVista {
        let tipo: TipoVista
        let percorso: [String]
        /// Indice (in `elementi`) del file che verrà scritto e che la vista mostra.
        let di: Int
        let motivo: String
        let nomeCambiato: String?
        let ordine: ChiaveVista
    }

    struct ChiaveVista: Comparable {
        let percorso: String
        let tipo: Int
        let di: Int
        static func < (a: ChiaveVista, b: ChiaveVista) -> Bool { (a.percorso, a.tipo, a.di) < (b.percorso, b.tipo, b.di) }
    }

    func richiesteDiViste() -> [RichiestaVista] {
        var r: [RichiestaVista] = []
        func aggiungi(_ tipo: TipoVista, _ percorso: [String], di: Int, _ motivo: String, _ cambio: String?) {
            let ordineTipo = TipoVista.allCases.firstIndex(of: tipo)!
            r.append(RichiestaVista(tipo: tipo, percorso: percorso, di: di, motivo: motivo, nomeCambiato: cambio,
                                    ordine: ChiaveVista(percorso: NomiSicuri.chiave(percorso), tipo: ordineTipo, di: di)))
        }
        for (k, p) in proposte.enumerated() {
            guard let percorso = p.percorso else { continue }
            let fisico = doppioneDi[k] ?? k
            let nome = percorso.last!
            // album: Foto/Album/<album>/<nome>
            if let album = p.album {
                aggiungi(.album, [NomiRisultato.foto, NomiRisultato.album, album, nome], di: fisico,
                         "è nell'album «\(album)»", p.nomeCambiato)
            }
            // iCloud: gli album di Apple e le preferite (Foto/Album/<album>/<nome>)
            for v in p.visteAlbum {
                aggiungi(.album, [NomiRisultato.foto, NomiRisultato.album, v.album, nome], di: fisico, v.motivo, p.nomeCambiato)
            }
            // Drive: Documenti/<Tipo>/<AAAA>/<nome> e Documenti/Per contesto/<contesto>/<nome>
            if let dentro = p.dentroDrive {
                let e = elementi[k]
                let tipo = TipiFile.tipoDocumento(e.estensione)
                let anno = e.modifica.flatMap { Giorno.di($0, fuso: opzioni.fusoOrario) }.map { String(format: "%04d", $0.anno) }
                aggiungi(.documenti, [NomiRisultato.documenti, tipo, anno ?? NomiRisultato.senzaData, nome], di: fisico,
                         anno.map { "vista dei documenti per tipo e anno: \(tipo), \($0)" }
                            ?? "vista dei documenti per tipo: \(tipo), senza data di modifica", p.nomeCambiato)
                let parole = Self.parole(dentro)
                for regola in opzioni.regoleContesto {
                    guard let parola = regola.parole.first(where: { parole.contains(Percorsi.nfc($0).lowercased()) }) else { continue }
                    let cartella = NomiSicuri.nome(regola.cartella, compatibili: compatibili).nome
                    aggiungi(.contesto, [NomiRisultato.documenti, NomiRisultato.perContesto, cartella, nome], di: fisico,
                             "nel nome o nella cartella c'è la parola «\(parola)»", p.nomeCambiato)
                }
            }
            // il posto di un doppione fuori dall'albero delle foto (Drive, foto separate) diventa un collegamento
            if doppioneDi[k] != nil && p.area != .alberoFoto {
                aggiungi(.doppione, percorso, di: fisico,
                         "qui c'era una copia identica di un file già nel piano: un collegamento, non una seconda copia",
                         p.nomeCambiato)
            }
        }
        return r
    }

    /// Le parole (intere, in minuscolo) del percorso: «Casa/Bolletta luce.pdf» → casa, bolletta, luce, pdf.
    static func parole(_ componenti: [String]) -> Set<String> {
        var r = Set<String>()
        for c in componenti {
            for p in Percorsi.nfc(c).lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }) { r.insert(String(p)) }
        }
        return r
    }

    // MARK: - file che nasceranno dopo

    /// I file che il programma scriverà oltre a quelli del backup. Per la posta i messaggi sono quelli contati
    /// dall'analisi; gli allegati no: per contarli bisogna leggere ogni messaggio, e lo si fa durante la copia.
    func daProdurre(posta: RiepilogoPosta?) -> [DaProdurre] {
        var r: [DaProdurre] = []
        if let posta = posta {
            let messaggi = posta.messaggi.map { Testo.conta($0, "messaggio", "messaggi") + ": " } ?? ""
            r.append(DaProdurre(a: "\(NomiRisultato.posta)/indice.csv", passo: 7,
                                descrizione: "elenco dei messaggi (\(messaggi)data, mittente, destinatari, oggetto, etichette, "
                                    + "allegati), da aprire con Excel o Numbers; la casella resta intatta accanto"))
            r.append(DaProdurre(a: "\(NomiRisultato.posta)/\(NomiRisultato.allegati)", passo: 7,
                                descrizione: "allegati estratti, per anno: \(NomiRisultato.allegati)/AAAA/AAAA-MM-GG – mittente – nomefile; "
                                    + "gli allegati identici una volta sola (si contano durante la copia)"))
            r.append(DaProdurre(a: NomiRisultato.posta + "/Da controllare.mbox", passo: 7,
                                descrizione: "solo se ci sono messaggi illeggibili: copiati qui così come sono, mai scartati"))
        }
        r.append(DaProdurre(a: "RAPPORTO.html", passo: 4,
                            descrizione: "cosa è stato fatto, conti prima e dopo, accettazione"))
        r.append(DaProdurre(a: "rapporto.json", passo: 4,
                            descrizione: "lo stesso rapporto per i programmi, con l'elenco dei nomi cambiati"))
        r.append(DaProdurre(a: ".riordino", passo: 4,
                            descrizione: "dati di lavoro: indice, piano e registro per riprendere e annullare"))
        return r
    }

    func visteHTML(_ viste: [Vista]) -> [DaProdurre] {
        guard !viste.isEmpty else { return [] }
        return [DaProdurre(a: NomiRisultato.indiceViste, passo: 4,
                           descrizione: "indice cliccabile di tutte le viste, che portano ai file veri; sui dischi che sanno "
                               + "fare i cloni (APFS) le viste sono anche nelle loro cartelle, altrove solo qui")]
    }

    // MARK: - conti, spazio, problemi

    func contiDel(voci: [VocePiano], viste: [Vista]) -> Conti {
        var c = Conti()
        c.nelBackup = ContoFileByte(file: elementi.count, byte: elementi.reduce(0) { $0 + $1.dimensione })
        c.ignorati = lavoro.inventario.ignorati.count
        for t in TipoDestino.allCases { c.perDestino[t.rawValue] = ContoFileByte() }
        for v in voci {
            c.conDestino.aggiungi(v.dim)
            c.perDestino[v.destino.rawValue, default: ContoFileByte()].aggiungi(v.dim)
            c.perCategoria[v.categoria.rawValue, default: ContoFileByte()].aggiungi(v.dim)
            if v.destino == .doppione { c.risparmiatiDoppioni.aggiungi(v.dim) }
            if v.nomeCambiato != nil { c.nomiCambiati += 1 }
            if (v.categoria == .foto || v.categoria == .video) && v.data == nil && v.a != nil { c.fotoSenzaData += 1 }
            guard let a = v.a else {
                if v.destino != .doppione { c.illeggibili += 1 }
                continue
            }
            c.daScrivere.aggiungi(v.dim)
            if v.azione == .estrai { c.daEstrarre.aggiungi(v.dim) } else { c.daCopiare.aggiungi(v.dim) }
            c.perCartella[Percorsi.componenti(a).first ?? "", default: ContoFileByte()].aggiungi(v.dim)
        }
        for t in TipoVista.allCases { c.viste[t.rawValue] = 0 }
        for v in viste {
            c.viste[v.tipo.rawValue, default: 0] += 1
            if v.nomeCambiato != nil { c.nomiCambiati += 1 }
        }
        c.tornano = Self.verifica(voci: voci, viste: viste, elementi: elementi)
        return c
    }

    /// L'invariante dei conti (spec § 11.1): ogni file del backup ha uno e un solo destino, le somme tornano,
    /// due file non finiscono mai nello stesso posto, ogni doppione e ogni vista rimandano a un file che verrà scritto.
    static func verifica(voci: [VocePiano], viste: [Vista], elementi: [Elemento]) -> Bool {
        guard voci.count == elementi.count else { return false }
        guard voci.enumerated().allSatisfy({ $0.offset + 1 == $0.element.n }) else { return false }
        let byte = elementi.reduce(UInt64(0)) { $0 + $1.dimensione }
        guard voci.reduce(UInt64(0), { $0 + $1.dim }) == byte else { return false }
        var perDestino: [TipoDestino: Int] = [:]
        for v in voci { perDestino[v.destino, default: 0] += 1 }
        guard perDestino.values.reduce(0, +) == elementi.count else { return false }
        var posti = Set<String>()
        var scritti = Set<Int>()
        for v in voci {
            if v.destino == .doppione {
                guard v.a == nil, v.doppioneDi != nil else { return false }
                continue
            }
            if let a = v.a {
                guard posti.insert(NomiSicuri.chiave(Percorsi.componenti(a))).inserted else { return false }
                scritti.insert(v.n)
            } else {
                guard v.azione == .nessuna else { return false }
            }
        }
        for v in voci where v.destino == .doppione {
            guard let d = v.doppioneDi, scritti.contains(d) else { return false }
        }
        for v in viste {
            guard scritti.contains(v.di), posti.insert(NomiSicuri.chiave(Percorsi.componenti(v.a))).inserted else { return false }
        }
        return true
    }

    func spazioPer(_ c: Conti) -> Spazio {
        let margine = Pianificatore.margineDiLavoro
        let necessario = c.daScrivere.byte + margine
        var conCloni: UInt64?
        if destinazione?.stessoVolume == true && destinazione?.cloni == true { conCloni = c.daEstrarre.byte + margine }
        let libero = destinazione?.liberi
        let basta = libero.map { $0 >= (conCloni ?? necessario) }
        var s = "Per la copia nuova servono \(Testo.byte(c.daScrivere.byte)) da scrivere"
        if c.daEstrarre.file > 0 { s += " (\(Testo.byte(c.daEstrarre.byte)) da estrarre dagli zip)" }
        s += " più \(Testo.byte(margine)) di margine per lavorare: \(Testo.byte(necessario))."
        if let cc = conCloni {
            s += " Il backup già estratto è sullo stesso disco, che sa fare i cloni: ne bastano \(Testo.byte(cc))."
        }
        s += " Le viste sono collegamenti e non occupano spazio."
        if let l = libero, let b = basta {
            s += " Spazio libero: \(Testo.byte(l)). " + (b ? "Basta." : "NON basta.")
        } else {
            s += " Indica la cartella di destinazione per sapere se lo spazio basta."
        }
        return Spazio(daScrivere: c.daScrivere.byte, margine: margine, necessario: necessario, necessarioConCloni: conCloni,
                      libero: libero, basta: basta, spiegazione: s)
    }

    func problemiDel(voci: [VocePiano], viste: [Vista], conti c: Conti, spazio: Spazio, drive: Bool) -> [Problema] {
        var p: [Problema] = []
        func aggiungi(_ g: Problema.Gravita, _ codice: String, _ quanti: Int, _ messaggio: String, _ esempi: [String] = []) {
            p.append(Problema(gravita: g, codice: codice, messaggio: messaggio, quanti: quanti, esempi: Array(esempi.prefix(5))))
        }
        if !c.tornano {
            aggiungi(.grave, "conti-non-tornano", 1, "I conti del piano non tornano: qualche file non ha un destino. "
                     + "È un errore del programma: non si può andare avanti.")
        }
        if let d = destinazione {
            if d.esiste && !d.eCartella {
                aggiungi(.grave, "destinazione-non-cartella", 1, "La destinazione «\(d.percorso)» è un file, non una cartella.")
            }
            if d.dentroIlBackup {
                aggiungi(.grave, "destinazione-nel-backup", 1, "La destinazione è dentro la cartella del backup (o è la stessa): "
                         + "scegli una cartella fuori dal backup, così il backup resta intatto.")
            } else if d.contieneIlBackup {
                aggiungi(.grave, "backup-nella-destinazione", 1, "Il backup sta dentro la cartella di destinazione: "
                         + "scegli una cartella nuova, fuori dal backup.")
            }
            if d.scrivibile == false {
                aggiungi(.grave, "destinazione-sola-lettura", 1, "Sulla destinazione non si può scrivere (disco in sola lettura o permessi).")
            }
            if d.vuota == false {
                aggiungi(.avviso, "destinazione-non-vuota", 1, "La cartella di destinazione non è vuota: per il riordino scegline una vuota o nuova, "
                         + "così il risultato non si mescola con altri file.")
            }
            if d.stessoVolume == true {
                aggiungi(.info, "stesso-disco", 1, "La destinazione è sullo stesso disco del backup: va bene, ma un guasto di quel disco "
                         + "colpirebbe sia il backup sia il risultato.")
            }
            if spazio.basta == false {
                aggiungi(.grave, "spazio-insufficiente", 1, "Lo spazio sulla destinazione non basta: servono \(Testo.byte(spazio.necessarioConCloni ?? spazio.necessario)), "
                         + "liberi \(Testo.byte(spazio.libero ?? 0)). Libera spazio o scegli un altro disco.")
            }
        } else {
            aggiungi(.info, "spazio-non-controllato", 1, "Non hai indicato la destinazione: non ho controllato lo spazio libero "
                     + "(servono circa \(Testo.byte(spazio.necessario))).")
        }
        if compatibili {
            aggiungi(.info, "nomi-compatibili", 1, "Uso nomi che vanno bene anche su exFAT e sui dischi Windows: i caratteri \" * : < > ? \\ | "
                     + "diventano «_» (il piano dice quali nomi cambiano).")
        }
        if c.illeggibili > 0 {
            aggiungi(.grave, "non-estraibili", c.illeggibili, "\(Testo.conta(c.illeggibili, "file non si può", "file non si possono")) estrarre "
                     + "(password o compressione sconosciuta): nel piano non hanno un posto. Scarica di nuovo quegli zip.",
                     voci.filter { $0.a == nil && $0.destino != .doppione }.map(\.da))
        }
        let daControllare = voci.filter { $0.destino == .nonRiconosciuto && $0.a != nil }
        if !daControllare.isEmpty {
            let uno = daControllare.count == 1
            aggiungi(.avviso, "da-controllare", daControllare.count, "Non so dove mettere \(Testo.conta(daControllare.count, "file", "file")): "
                     + (uno ? "lo copio" : "li copio") + " in «\(NomiRisultato.daControllare)» con "
                     + (uno ? "il suo percorso" : "il loro percorso") + ", così non si perde nulla.", daControllare.map(\.da))
        }
        if c.fotoSenzaData > 0 {
            let senza = voci.filter { ($0.categoria == .foto || $0.categoria == .video) && $0.data == nil && $0.a != nil }
            aggiungi(.info, "foto-senza-data", c.fotoSenzaData, "\(Testo.conta(c.fotoSenzaData, "foto o video è", "foto o video sono")) senza data: "
                     + "\(c.fotoSenzaData == 1 ? "lo metto" : "li metto") in \(NomiRisultato.foto)/\(NomiRisultato.senzaData).", senza.map(\.da))
        }
        let soloAnno = voci.filter { $0.data?.soloAnno != nil && $0.a != nil }
        if !soloAnno.isEmpty {
            let dove = opzioni.schemaFoto == .anno ? "nella cartella dell'anno"
                : "in «\(NomiRisultato.senzaMese)», dentro la cartella dell'anno"
            aggiungi(.info, "foto-solo-anno", soloAnno.count,
                     "Di \(Testo.conta(soloAnno.count, "foto o video si sa", "foto o video si sa")) solo l'anno, dal nome della cartella: "
                     + (soloAnno.count == 1 ? "lo metto " : "li metto ") + dove + ".", soloAnno.map(\.da))
        }
        let doppioni = c.perDestino[TipoDestino.doppione.rawValue]?.file ?? 0
        if doppioni > 0 {
            aggiungi(.info, "doppioni", doppioni, "\(Testo.conta(doppioni, "file è identico", "file sono identici")) a un altro (stessa impronta SHA-256): "
                     + "tengo un file solo; dove serve, al loro posto c'è un collegamento (\(Testo.byte(c.risparmiatiDoppioni.byte)) in meno da scrivere).",
                     voci.filter { $0.destino == .doppione }.map(\.da))
        }
        if c.nomiCambiati > 0 {
            aggiungi(.info, "nomi-cambiati", c.nomiCambiati, "\(Testo.conta(c.nomiCambiati, "nome cambia", "nomi cambiano")) perché nella stessa cartella "
                     + "c'era già un file con lo stesso nome (anche solo con maiuscole diverse) o perché non è valido sul disco: "
                     + "il piano dice per ognuno il nome originale e quello nuovo.",
                     voci.filter { $0.nomeCambiato != nil }.compactMap(\.a) + viste.filter { $0.nomeCambiato != nil }.map(\.a))
        }
        if !letturaFallita.isEmpty {
            aggiungi(.avviso, "letture-fallite", letturaFallita.count, "\(Testo.conta(letturaFallita.count, "file non si legge", "file non si leggono")) "
                     + "per confrontarli con gli altri: li tengo comunque, senza cercare doppioni.", letturaFallita)
        }
        if drive {
            aggiungi(.info, "drive-solo-mio-drive", 0, "Takeout esporta solo «Il mio Drive»: i file «Condivisi con me» e i Drive condivisi "
                     + "non ci sono, ma non è una perdita.")
        }
        return p
    }
}

/// Ordine fisso per i nomi: prima il posto nel risultato, poi la precedenza fra copie.
struct ChiaveOrdine: Comparable {
    let percorso: String
    let area: Int
    let senzaData: Int
    let rango: Int
    let origine: String
    let archivio: Int
    let indice: Int

    static func < (a: ChiaveOrdine, b: ChiaveOrdine) -> Bool {
        if a.percorso != b.percorso { return a.percorso < b.percorso }
        return (a.area, a.senzaData, a.rango, a.origine, a.archivio, a.indice)
            < (b.area, b.senzaData, b.rango, b.origine, b.archivio, b.indice)
    }
}

extension Giorno {
    /// Da «AAAA-MM-GG».
    init?(testo: String) {
        let p = testo.split(separator: "-")
        guard p.count == 3, let a = Int(p[0]), let m = Int(p[1]), let g = Int(p[2]) else { return nil }
        self.init(anno: a, mese: m, giorno: g)
    }
}

extension Testo {
    /// Unisce due motivi con «; ».
    static func unisci(_ a: String?, _ b: String) -> String { a.map { $0 + "; " + b } ?? b }
}

extension TipiFile {
    /// Il tipo per la vista «Documenti/<Tipo>/» (spec § 8.4).
    public static func tipoDocumento(_ estensione: String) -> String {
        switch estensione {
        case "pdf": return "PDF"
        case "doc", "docx", "odt", "rtf", "txt", "md", "pages": return "Testi"
        case "xls", "xlsx", "ods", "csv", "numbers": return "Fogli"
        case "ppt", "pptx", "odp", "key": return "Presentazioni"
        case "zip", "rar", "7z", "tar", "gz", "tgz", "bz2", "xz": return "Archivi"
        case "mp3", "m4a", "wav", "aac", "flac", "ogg", "aiff", "aif": return "Audio"
        default:
            if eImmagine(estensione) { return "Immagini" }
            if eVideo(estensione) { return "Video" }
            return "Altro"
        }
    }
}
