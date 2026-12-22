// Analizzatore.swift
// Mette insieme Inventario, Riconoscitore e Abbinatore e prepara la scheda dell'analisi.
// SOLO LETTURA: si aprono i file in lettura, non si scrive, sposta o cancella nulla.

import Foundation

public enum Analizzatore {
    public static func analizza(cartella: URL, opzioni: OpzioniAnalisi = OpzioniAnalisi()) throws -> Analisi {
        let inventario = try Inventario.crea(cartella: cartella)
        var lavoro = Lavoro(inventario: inventario, opzioni: opzioni)
        return lavoro.esegui()
    }
}

/// Nomi usati da Google, solo come conferma (ricerca-google.md § 2.13). [DA VERIFICARE] su un export del 2026.
enum NomiGoogle {
    static let servizioFoto: Set<String> = ["Google Foto", "Google Photos"]
    static let servizioPosta: Set<String> = ["Posta", "Mail"]
    static let servizioDrive: Set<String> = ["Drive", "Il mio Drive", "My Drive", "Google Drive"]
    static let archivio: Set<String> = ["Archivio", "Archive"]
    static let cestino: Set<String> = ["Cestino", "Trash", "Bin"]
    static let bloccata: Set<String> = ["Bloccata", "Cartella bloccata", "Locked Folder"]

    /// «Takeout», «Takeout 2»… (il Mac numera così le cartelle estratte da più zip).
    static func eRadiceTakeout(_ s: String) -> Bool {
        guard s.hasPrefix("Takeout") else { return false }
        let resto = s.dropFirst("Takeout".count)
        if resto.isEmpty { return true }
        guard resto.first == " " else { return false }
        let numero = resto.dropFirst()
        return !numero.isEmpty && numero.allSatisfy { $0.isASCII && $0.isNumber }
    }

    /// Cartella per anno: nome che finisce con un anno 19xx/20xx («Photos from 2022», «Foto del 2023»).
    static func eAnno(_ s: String) -> Bool {
        let cifre = s.suffix(4)
        guard cifre.count == 4, cifre.allSatisfy({ $0.isASCII && $0.isNumber }),
              cifre.hasPrefix("19") || cifre.hasPrefix("20") else { return false }
        let prima = s.dropLast(4).last
        return prima == nil || !(prima!.isASCII && prima!.isNumber)
    }

    /// L'anno di una cartella per anno («Foto del 2023» → 2023).
    static func anno(_ s: String) -> Int? { eAnno(s) ? Int(s.suffix(4)) : nil }

    static func eNomeLocalizzato(servizio: String, sotto: String?) -> Bool {
        if servizioFoto.contains(servizio) || servizioPosta.contains(servizio) || servizioDrive.contains(servizio) { return true }
        guard let s = sotto else { return false }
        return archivio.contains(s) || cestino.contains(s) || s.hasPrefix("Photos from ") || s.hasPrefix("Foto del ")
            || s.hasPrefix("Foto da ")
    }
}

/// Tipo di una sottocartella del servizio Foto di Google.
enum TipoCartellaFoto { case anno, album, archivio, cestino, bloccata, radice }

/// Le cartelle dei servizi dentro «Takeout/» e i file che contengono (indici in `inventario.elementi`).
struct ServiziGoogle {
    var perServizio: [String: [Int]] = [:]
    /// File fuori da «Takeout/».
    var fuoriTakeout: [Int] = []
    /// File direttamente in «Takeout/» (per esempio archive_browser.html).
    var radiceTakeout: [Int] = []
    var foto: String?
    /// «contenuto» se le foto sono riconosciute dai file di dati, «nome» se solo dal nome della cartella.
    var fotoDa = "contenuto"
    var posta: String?
    var drive: String?
}

/// Le foto di Google: tipo delle sottocartelle, foto e video, file di dati, abbinamento.
struct ClassificazioneFoto {
    var tipoDi: [String: TipoCartellaFoto]
    /// Foto e video (indici in `inventario.elementi`), nello stesso ordine degli esiti dell'abbinamento.
    var media: [Int]
    /// File di dati delle foto (JSON «sidecar»), nello stesso ordine usato dall'abbinamento.
    var sidecar: [Int]
    var abbinamento: AbbinatoreGoogle.Risultato
}

/// Dove sta un elemento rispetto a «Takeout/».
struct Posto {
    /// Il file sta sotto una cartella «Takeout».
    var sottoTakeout = false
    /// Cartella del servizio (prima cartella dentro «Takeout»); nil per i file direttamente in «Takeout».
    var servizio: String?
    /// Componenti del percorso dentro la cartella del servizio (l'ultimo è il nome del file).
    var dentro: [String] = []
}

struct Lavoro {
    let inventario: Inventario
    let opzioni: OpzioniAnalisi
    let lettore: LettoreContenuti
    var posti: [Posto] = []
    var infoJSON: [Int: InfoJSON] = [:]
    var mboxGmail: [Int: Bool] = [:]
    var conteggiPosta: [Int: ContatorePosta] = [:]
    var contenutoServizio: [Int: String] = [:]   // .ics / .vcf
    var primiByte: [Int: [UInt8]] = [:]
    var letturaFallita: [String] = []
    var indizi = Indizi()
    /// La cartella «Takeout» non c'è: i posti vengono dalla disposizione dei file (vedi `posizionaSenzaTakeout`).
    var senzaTakeout = false

    init(inventario: Inventario, opzioni: OpzioniAnalisi) {
        self.inventario = inventario
        self.opzioni = opzioni
        self.lettore = LettoreContenuti(inventario)
    }

    var elementi: [Elemento] { inventario.elementi }

    mutating func esegui() -> Analisi {
        calcolaPosti()
        leggiContenuti()
        raccogliIndizi()
        if googleSenzaTakeout {
            posizionaSenzaTakeout()
            raccogliIndizi()
        }
        let riconoscimento = Riconoscitore.decidi(indizi, forzato: opzioni.tipoForzato)
        let tipo = riconoscimento.tipo
        let google = (tipo == .googleTakeout || tipo == .misto) ? riepilogoGoogle() : nil
        let icloud = (tipo == .iCloudFoto || tipo == .misto) && riconoscimento.formaICloud != .libreriaFoto
            ? riepilogoICloud() : nil
        let totale = calcolaTotale()
        let problemi = elencaProblemi(riconoscimento: riconoscimento, google: google, icloud: icloud)
        return Analisi(cartella: inventario.cartella.path, riconoscimento: riconoscimento, totale: totale,
                       archivi: inventario.archivi, parti: inventario.parti,
                       percorsiInPiuZip: inventario.percorsiDoppi, google: google, icloud: icloud, problemi: problemi)
    }

    // MARK: - posizione rispetto a Takeout

    mutating func calcolaPosti() {
        let nomeCartella = Percorsi.nfc(inventario.cartella.lastPathComponent)
        let cartellaETakeout = NomiGoogle.eRadiceTakeout(nomeCartella)
        // l'utente ha detto che non è di Google: una cartella «Takeout» vale come le altre
        if opzioni.tipoForzato == .iCloudFoto {
            posti = elementi.map { _ in Posto() }
            return
        }
        posti = elementi.map { e in
            var c = Percorsi.componenti(e.percorsoNFC)
            if e.archivio == nil && cartellaETakeout { c.insert(nomeCartella, at: 0) }
            guard let r = c.firstIndex(where: NomiGoogle.eRadiceTakeout), r < c.count - 1 else { return Posto() }
            if c.count == r + 2 { return Posto(sottoTakeout: true, servizio: nil, dentro: [c[r + 1]]) }
            return Posto(sottoTakeout: true, servizio: c[r + 1], dentro: Array(c[(r + 2)...]))
        }
    }

    /// Ci sono i file di Google ma non la cartella «Takeout»: l'utente ha scelto «Google Foto», o una sola cartella di
    /// foto, o ha cambiato nome a «Takeout». Se nella cartella c'è anche un backup di Apple non si indovina.
    var googleSenzaTakeout: Bool {
        guard indizi.fileSottoTakeout == 0, !elementi.isEmpty else { return false }
        if let f = opzioni.tipoForzato { return f == .googleTakeout }
        let apple = indizi.photoDetails + indizi.csvAlbum + indizi.zipConNomeICloud + indizi.mediaInAnnoMeseGiorno
            + indizi.mediaICloudWeb
        return apple == 0 && indizi.jsonFotoGoogle + indizi.mboxGmail > 0
    }

    /// I nomi dati ai servizi quando manca «Takeout»: sempre gli stessi, così le parti in zip diversi restano insieme.
    static let fotoSenzaTakeout = "Google Foto"
    static let postaSenzaTakeout = "Posta"
    static let driveSenzaTakeout = "Drive"

    /// I posti quando la cartella «Takeout» manca, contenitore per contenitore (la cartella scelta, o uno zip):
    ///  - la cartella del servizio Foto è quella sopra le cartelle con i file di dati delle foto. Se i file di dati stanno
    ///    proprio nella cartella scelta (o in cima allo zip), quella è la cartella di un album o di un anno;
    ///  - la cartella con una casella di Gmail è la Posta;
    ///  - la cartella che ha dentro più servizi riconosciuti fa da «Takeout» per tutti gli altri;
    ///  - le altre foto vanno con quelle di Google (la prima cartella fa da album); il resto è fuori dai servizi.
    mutating func posizionaSenzaTakeout() {
        senzaTakeout = true
        let scelta = Percorsi.nfc(inventario.cartella.lastPathComponent)
        // il percorso intero, con davanti il nome della cartella scelta o dello zip
        let interi: [[String]] = elementi.map { e in
            let contenitore = e.archivio.map { Percorsi.nfc(Percorsi.radice(Percorsi.nome(inventario.archivi[$0].nome))) } ?? scelta
            return [contenitore] + Percorsi.componenti(e.percorsoNFC)
        }
        var nuovi: [Posto] = elementi.map { _ in Posto() }
        let perContenitore = Dictionary(grouping: Array(elementi.indices), by: { elementi[$0].archivio ?? -1 })
        for indici in perContenitore.values {
            let struttura = strutturaSenzaTakeout(indici, interi)
            for k in indici { nuovi[k] = postoSenzaTakeout(k, interi[k], struttura) }
        }
        posti = nuovi
    }

    /// Le cartelle dei servizi di un contenitore senza «Takeout» (percorsi interi).
    struct StrutturaSenzaTakeout {
        /// Cartelle che contengono gli album e gli anni di Google Foto, dalla più lunga.
        var foto: [[String]] = []
        /// Cartelle con una casella di Gmail.
        var posta: [[String]] = []
        /// Cartelle che fanno da «Takeout», dalla più lunga.
        var radici: [[String]] = []
    }

    func strutturaSenzaTakeout(_ indici: [Int], _ interi: [[String]]) -> StrutturaSenzaTakeout {
        func inizia(_ percorso: [String], con prima: [String]) -> Bool {
            percorso.count >= prima.count && Array(percorso.prefix(prima.count)) == prima
        }
        func dallaPiuLunga(_ a: [String], _ b: [String]) -> Bool {
            a.count != b.count ? a.count > b.count : a.joined(separator: "/") < b.joined(separator: "/")
        }
        var s = StrutturaSenzaTakeout()
        guard let primo = indici.first else { return s }
        let contenitore: [String] = [interi[primo][0]]

        // Foto: sopra ogni cartella con file di dati di foto
        var figlie: [[String]: Set<String>] = [:]
        for k in indici where infoJSON[k]?.sidecar == true {
            let cartella = Array(interi[k].dropLast())
            figlie[Array(cartella.dropLast()), default: []].insert(cartella[cartella.count - 1])
        }
        // file di dati in cima al contenitore: è un album da solo, oppure è la cartella del servizio con altri album dentro
        if figlie[[]] != nil, figlie.count > 1 || NomiGoogle.servizioFoto.contains(contenitore[0]) {
            figlie[[]] = nil
            if figlie[contenitore] == nil { figlie[contenitore] = [] }
        }
        // una cartella dentro un'altra già trovata è un album diviso in sottocartelle, a meno che sia un altro «Google Foto»
        func certa(_ c: [String]) -> Bool {
            if let nome = c.last, NomiGoogle.servizioFoto.contains(nome) { return true }
            return (figlie[c] ?? []).contains(where: { NomiGoogle.eAnno($0) })
        }
        let trovate = Array(figlie.keys)
        s.foto = trovate.filter { c in
            certa(c) || !trovate.contains(where: { !$0.isEmpty && $0.count < c.count && inizia(c, con: $0) })
        }.sorted(by: dallaPiuLunga)

        // Posta: la cartella della casella
        var posta = Set<[String]>()
        for k in indici where mboxGmail[k] == true { posta.insert(Array(interi[k].dropLast())) }
        s.posta = posta.sorted(by: dallaPiuLunga)

        // «Takeout» con un altro nome: dentro ci sono almeno due servizi riconosciuti, o la pagina indice di Takeout
        var candidate = Set<[String]>([contenitore])
        for c in s.foto + s.posta where c.count > 1 { candidate.insert(Array(c.dropLast())) }
        s.radici = candidate.filter { r in
            var servizi = Set<String>()
            var indice = false
            for k in indici where inizia(interi[k], con: r) {
                let c = interi[k]
                if c.count == r.count + 1 {
                    if c[r.count] == "archive_browser.html" { indice = true }
                } else if c.count > r.count + 1 {
                    let nome = c[r.count]
                    let sotto = r + [nome]
                    if NomiGoogle.servizioFoto.contains(nome) || NomiGoogle.servizioPosta.contains(nome)
                        || NomiGoogle.servizioDrive.contains(nome) || s.foto.contains(sotto) || s.posta.contains(sotto) {
                        servizi.insert(nome)
                    }
                }
            }
            return indice || servizi.count >= 2
        }.sorted(by: dallaPiuLunga)
        return s
    }

    /// Il posto di un file (`c`: percorso intero) in un contenitore senza «Takeout».
    func postoSenzaTakeout(_ k: Int, _ c: [String], _ s: StrutturaSenzaTakeout) -> Posto {
        let cartella = Array(c.dropLast())
        func sta(in prima: [String]) -> Bool {
            cartella.count >= prima.count && Array(cartella.prefix(prima.count)) == prima
        }
        if mboxGmail[k] == true {
            return Posto(sottoTakeout: true, servizio: Self.postaSenzaTakeout, dentro: [c[c.count - 1]])
        }
        let foto: [String]? = s.foto.first(where: { sta(in: $0) })
        // la Posta e il Drive nella cartella che fa da «Takeout» (le foto possono stare in una cartella ancora più dentro)
        if let r = s.radici.first(where: { sta(in: $0) }) {
            let lunghezzaFoto = foto?.count ?? -1
            let servizio: String? = c.count > r.count + 1 ? c[r.count] : nil
            if let nome = servizio, lunghezzaFoto <= r.count {
                let dentro = Array(c[(r.count + 1)...])
                if s.posta.contains(r + [nome]) || NomiGoogle.servizioPosta.contains(nome) {
                    return Posto(sottoTakeout: true, servizio: Self.postaSenzaTakeout, dentro: dentro)
                }
                if NomiGoogle.servizioDrive.contains(nome) {
                    return Posto(sottoTakeout: true, servizio: Self.driveSenzaTakeout, dentro: dentro)
                }
            }
            // gli altri servizi (Calendario, Contatti…), e la pagina indice accanto a loro
            if foto == nil {
                guard let nome = servizio else { return Posto(sottoTakeout: true, servizio: nil, dentro: [c[r.count]]) }
                let nomeServizio = NomiGoogle.servizioFoto.contains(nome) ? Self.fotoSenzaTakeout : nome
                return Posto(sottoTakeout: true, servizio: nomeServizio, dentro: Array(c[(r.count + 1)...]))
            }
        }
        // accanto alla casella, nella sua cartella (mai la cartella scelta: lì c'è di tutto)
        if let p = s.posta.first(where: { $0.count > 1 && sta(in: $0) }), p.count > (foto?.count ?? 0) {
            return Posto(sottoTakeout: true, servizio: Self.postaSenzaTakeout, dentro: Array(c[p.count...]))
        }
        if let f = foto {
            return Posto(sottoTakeout: true, servizio: Self.fotoSenzaTakeout, dentro: Array(c[f.count...]))
        }
        if TipiFile.eMedia(elementi[k].estensione) {
            // dopo la cartella «Google Foto», se c'è; altrimenti dalla cartella scelta (o dallo zip) in giù
            let da = cartella.lastIndex(where: { NomiGoogle.servizioFoto.contains($0) }) ?? 0
            return Posto(sottoTakeout: true, servizio: Self.fotoSenzaTakeout, dentro: Array(c[(da + 1)...]))
        }
        return Posto()
    }

    // MARK: - lettura dei contenuti che servono

    mutating func leggiContenuti() {
        for (i, e) in elementi.enumerated() {
            let est = e.estensione
            let fuori = !posti[i].sottoTakeout
            switch est {
            case "json" where e.dimensione <= 1_000_000:
                if let b = leggi(e), let info = InfoJSON.leggi(b, nomeFile: e.nome) { infoJSON[i] = info }
            case "mbox":
                guard let inizio = leggi(e, massimo: 64 * 1024) else { continue }
                let gmail = ContatorePosta.eGmail(inizio)
                mboxGmail[i] = gmail
                if gmail && opzioni.contaPosta {
                    var c = ContatorePosta()
                    do {
                        try lettore.scorri(e) { c.aggiungi($0); return true }
                        c.fine()
                        conteggiPosta[i] = c
                    } catch {
                        letturaFallita.append(e.percorsoNFC)
                    }
                }
            case "ics", "vcf":
                if let b = leggi(e, massimo: 512) {
                    let s = String(decoding: b, as: UTF8.self)
                    if s.contains("BEGIN:VCALENDAR") { contenutoServizio[i] = "calendario" }
                    if s.contains("BEGIN:VCARD") { contenutoServizio[i] = "contatti" }
                }
            case "csv" where fuori && e.dimensione <= 64_000_000:
                if let b = leggi(e) { primiByte[i] = b }   // si tengono interi: sono gli elenchi di Apple
            case "aae" where fuori:
                if let b = leggi(e, massimo: 4096) { primiByte[i] = b }
            default:
                if opzioni.tipoVero && TipiFile.attesi(est) != nil, let b = leggi(e, massimo: 32) { primiByte[i] = b }
            }
        }
    }

    mutating func leggi(_ e: Elemento, massimo: Int? = nil) -> [UInt8]? {
        do {
            return try lettore.leggi(e, massimo: massimo)
        } catch {
            letturaFallita.append(e.percorsoNFC)
            return nil
        }
    }

    // MARK: - indizi per il riconoscimento

    mutating func raccogliIndizi() {
        var i = Indizi()
        i.elementi = elementi.count
        i.librerieFoto = inventario.librerieFoto.count
        for a in inventario.archivi {
            let nome = SequenzaParti.nomeCompleto(Percorsi.nome(a.nome))
            if SequenzaParti.eNomeTakeout(nome) { i.zipConNomeTakeout += 1 }
            if SequenzaParti.eNomeICloud(nome) { i.zipConNomeICloud += 1 }
        }
        let sceltaDaICloudWeb = SequenzaParti.eNomeICloudWeb(Percorsi.nfc(inventario.cartella.lastPathComponent))
        let mediaPerCartella = Dictionary(grouping: elementi.indices.filter { TipiFile.eMedia(elementi[$0].estensione) },
                                          by: { elementi[$0].cartella })
        for (k, e) in elementi.enumerated() {
            let p = posti[k]
            if TipiFile.eMedia(e.estensione) { i.media += 1 }
            if infoJSON[k]?.sidecar == true { i.jsonFotoGoogle += 1 }
            if mboxGmail[k] == true { i.mboxGmail += 1 }
            if p.sottoTakeout && senzaTakeout {
                i.senzaTakeout += 1
                continue
            }
            if p.sottoTakeout {
                i.fileSottoTakeout += 1
                if p.servizio == nil && e.nome == "archive_browser.html" { i.archiveBrowser += 1 }
                if let s = p.servizio, NomiGoogle.eNomeLocalizzato(servizio: s, sotto: p.dentro.count > 1 ? p.dentro[0] : nil) {
                    i.nomiLocalizzatiGoogle += 1
                }
                continue
            }
            // da qui: solo fuori da Takeout (segnali Apple)
            let componenti = Percorsi.componenti(e.percorsoNFC)
            if e.percorsoNFC.contains(".icloudpd-pruned/") || e.nome.hasSuffix("_HEVC.MOV") { i.indiziIcloudpd += 1 }
            switch e.estensione {
            case "csv":
                guard let b = primiByte[k], let intestazione = LettoreCSV.righe(b).first else { break }
                let cartella = componenti.dropLast().last
                if LettoreCSV.colonneDiDettagli(intestazione) != nil { i.photoDetails += 1 }
                else if cartella == NomiApple.album, let c = intestazione.first, LettoreCSV.colonneAlbum.contains(c) { i.csvAlbum += 1 }
                else if cartella == NomiApple.ricordi, let c = intestazione.first, LettoreCSV.colonneAlbum.contains(c) { i.csvRicordi += 1 }
            case "aae":
                if let b = primiByte[k], String(decoding: b, as: UTF8.self).contains("adjustmentFormatIdentifier") { i.aaeApple += 1 }
            case "xmp":
                let base = Percorsi.radice(e.nome)
                let vicini = mediaPerCartella[e.cartella] ?? []
                if vicini.contains(where: { elementi[$0].nome == base || Percorsi.radice(elementi[$0].nome) == base }) {
                    i.xmpAccanto += 1
                }
            default:
                guard TipiFile.eMedia(e.estensione) else { break }
                if Self.inAnnoMeseGiorno(componenti) { i.mediaInAnnoMeseGiorno += 1 }
                let zip = e.archivio.map { Percorsi.nome(inventario.archivi[$0].nome) }
                if (zip.map { SequenzaParti.eNomeICloudWeb($0) } ?? sceltaDaICloudWeb)
                    || componenti.dropLast().contains(where: { SequenzaParti.eNomeICloudWeb($0) }) {
                    i.mediaICloudWeb += 1
                }
            }
        }
        indizi = i
    }

    /// Le ultime tre cartelle sono anno/mese/giorno (struttura di icloudpd)?
    static func inAnnoMeseGiorno(_ componenti: [String]) -> Bool {
        guard componenti.count >= 4 else { return false }
        let c = componenti.dropLast().suffix(3).map { $0 }
        guard c[0].count == 4, c[1].count == 2, c[2].count == 2,
              let a = Int(c[0]), let m = Int(c[1]), let g = Int(c[2]) else { return false }
        return (1900...2100).contains(a) && (1...12).contains(m) && (1...31).contains(g)
    }

    // MARK: - Google

    /// Quali cartelle di Takeout sono Foto, Posta e Drive (dal contenuto; i nomi solo come conferma).
    /// Serve alla scheda e al Pianificatore.
    func serviziGoogle() -> ServiziGoogle {
        var g = ServiziGoogle()
        for (k, p) in posti.enumerated() {
            if !p.sottoTakeout { g.fuoriTakeout.append(k); continue }
            guard let s = p.servizio else { g.radiceTakeout.append(k); continue }
            g.perServizio[s, default: []].append(k)
        }
        let perServizio = g.perServizio
        // Foto: il servizio con più file di dati di Google Foto (dal contenuto); altrimenti dal nome.
        let conDati = perServizio.mapValues { $0.filter { infoJSON[$0]?.sidecar == true }.count }
        if let migliore = conDati.filter({ $0.value > 0 }).max(by: { ($0.value, $1.key) < ($1.value, $0.key) }) {
            g.foto = migliore.key
        } else if let s = perServizio.keys.sorted().first(where: { NomiGoogle.servizioFoto.contains($0) }) {
            g.foto = s
            g.fotoDa = "nome"
        }
        // Posta: il servizio con una mbox di Gmail (dal contenuto); altrimenti dal nome.
        g.posta = perServizio.keys.sorted().first { s in perServizio[s]!.contains { mboxGmail[$0] == true } }
            ?? perServizio.keys.sorted().first { s in
                NomiGoogle.servizioPosta.contains(s) && perServizio[s]!.contains { elementi[$0].estensione == "mbox" }
            }
        // Drive: non ha un contenuto riconoscibile, si usa il nome. [DA VERIFICARE] il nome italiano.
        g.drive = perServizio.keys.sorted().first { NomiGoogle.servizioDrive.contains($0) && $0 != g.foto && $0 != g.posta }
        return g
    }

    func riepilogoGoogle() -> RiepilogoGoogle {
        var r = RiepilogoGoogle()
        let g = serviziGoogle()
        r.senzaTakeout = senzaTakeout
        r.fileFuoriTakeout = g.fuoriTakeout.count
        r.fileTakeout = g.radiceTakeout.count
        if let s = g.foto { r.foto = riepilogoFoto(servizio: s, indici: g.perServizio[s]!, da: g.fotoDa) }
        if let s = g.posta { r.posta = riepilogoPosta(servizio: s, indici: g.perServizio[s]!) }
        if let s = g.drive { r.drive = riepilogoDrive(servizio: s, indici: g.perServizio[s]!) }
        for (s, indici) in g.perServizio.sorted(by: { $0.key < $1.key }) where s != g.foto && s != g.posta && s != g.drive {
            var a = ServizioAltro(cartella: s)
            a.file = indici.count
            a.byte = indici.reduce(0) { $0 + elementi[$1].dimensione }
            a.contenuto = indici.compactMap { contenutoServizio[$0] }.first
            r.altriServizi.append(a)
        }
        return r
    }

    /// Sottocartella di primo livello dentro il servizio delle foto ("" per i file nella radice del servizio).
    func sottocartellaFoto(_ k: Int) -> String { posti[k].dentro.count > 1 ? posti[k].dentro[0] : "" }

    /// La cartella di un file dentro il suo servizio, senza «Takeout/<servizio>/» davanti: è la stessa in tutte le parti,
    /// anche quando il Mac ha estratto gli zip in «Takeout», «Takeout 2»… Così una foto e il suo file di dati che stanno
    /// in parti diverse si abbinano.
    func cartellaNelServizio(_ k: Int) -> String { posti[k].dentro.dropLast().joined(separator: "/") }

    /// Un file di dati delle foto che non si legge: JSON rotto o più grande di 1 MB (non si legge), che dal nome non è il
    /// file di dati di un album. Lo si tiene come file di dati di una foto, ma la sua data non si conosce.
    func datiIlleggibili(_ k: Int) -> Bool {
        elementi[k].estensione == "json" && infoJSON[k] == nil
            && !InfoJSON.nomiDatiAlbum.contains(elementi[k].nome.lowercased())
    }

    /// Tipo di ogni sottocartella del servizio Foto, foto e file di dati, abbinamento foto ↔ JSON.
    /// Serve alla scheda e al Pianificatore.
    func classificaFoto(indici: [Int]) -> ClassificazioneFoto {
        let perSotto = Dictionary(grouping: indici, by: sottocartellaFoto)
        var tipoDi: [String: TipoCartellaFoto] = [:]
        for (nome, membri) in perSotto {
            if nome.isEmpty { tipoDi[nome] = .radice; continue }
            let dati = membri.compactMap { infoJSON[$0] }.filter(\.sidecar)
            let conAlbum = membri.contains { infoJSON[$0]?.album == true }
            let metà = max(1, dati.count / 2 + 1)
            if dati.filter(\.cestinato).count >= metà || NomiGoogle.cestino.contains(nome) { tipoDi[nome] = .cestino }
            else if dati.filter(\.archiviato).count >= metà || NomiGoogle.archivio.contains(nome) { tipoDi[nome] = .archivio }
            else if NomiGoogle.bloccata.contains(nome) { tipoDi[nome] = .bloccata }
            else if NomiGoogle.eAnno(nome) && !conAlbum { tipoDi[nome] = .anno }
            else { tipoDi[nome] = .album }
        }
        var media: [Int] = []
        var sidecar: [Int] = []
        for k in indici {
            let e = elementi[k]
            if TipiFile.eMedia(e.estensione) {
                media.append(k)
            } else if e.estensione == "json" {
                if let info = infoJSON[k] {
                    if info.sidecar { sidecar.append(k) }
                } else if datiIlleggibili(k) {
                    sidecar.append(k)   // illeggibile: dal nome sembra un file di dati
                }
            }
        }
        // la cartella dentro il servizio, non quella intera: «Takeout/…» e «Takeout 2/…» sono la stessa cartella
        let risultato = AbbinatoreGoogle.abbina(
            media: media.map { AbbinatoreGoogle.Media(cartella: cartellaNelServizio($0), nome: elementi[$0].nome) },
            json: sidecar.map { AbbinatoreGoogle.DatiJSON(cartella: cartellaNelServizio($0), nome: elementi[$0].nome,
                                                           titolo: infoJSON[$0]?.titolo) })
        return ClassificazioneFoto(tipoDi: tipoDi, media: media, sidecar: sidecar, abbinamento: risultato)
    }

    func riepilogoFoto(servizio: String, indici: [Int], da: String) -> RiepilogoFotoGoogle {
        var f = RiepilogoFotoGoogle(cartella: servizio, riconosciutaDa: da)
        let sotto = sottocartellaFoto
        let perSotto = Dictionary(grouping: indici, by: sotto)
        let classificazione = classificaFoto(indici: indici)
        let tipoDi = classificazione.tipoDi

        let media = classificazione.media
        let sidecar = classificazione.sidecar
        for k in indici {
            let e = elementi[k]
            if e.nfd { f.nomiNFD += 1 }
            if TipiFile.eMedia(e.estensione) {
                if TipiFile.eVideo(e.estensione) { f.video += 1 } else { f.immagini += 1 }
                if let b = primiByte[k], TipiFile.estensioneSbagliata(e.estensione, primiByte: b) {
                    f.estensioneSbagliata += 1
                    if f.esempiEstensioneSbagliata.count < 5 { f.esempiEstensioneSbagliata.append(e.percorsoNFC) }
                }
                switch tipoDi[sotto(k)] {
                case .archivio?: f.inArchivio += 1
                case .cestino?: f.nelCestino += 1
                case .bloccata?: f.bloccate += 1
                default: break
                }
            } else if e.estensione == "json", let info = infoJSON[k], !info.sidecar {
                if info.album { f.datiAlbum += 1 } else { f.altriJSON += 1 }
            }
        }
        f.fileDiDati = sidecar.count
        f.cartelleAnno = tipoDi.values.filter { $0 == .anno }.count
        f.album = perSotto.filter { tipoDi[$0.key] == .album && $0.value.contains { k in
            TipiFile.eMedia(elementi[k].estensione) || infoJSON[k]?.album == true } }.count
        let anni = sidecar.compactMap { infoJSON[$0]?.annoScatto }
        f.annoDa = anni.min()
        f.annoA = anni.max()

        // abbinamento foto ↔ JSON
        let risultato = classificazione.abbinamento
        f.abbinamento.conDatiPropri = risultato.conDatiPropri
        f.abbinamento.datiDellOriginale = risultato.datiDellOriginale
        f.abbinamento.datiDellaFotoCompagna = risultato.datiDellaCompagna
        f.abbinamento.senzaDati = risultato.senzaDati
        f.abbinamento.datiSenzaFoto = risultato.datiSenzaFoto
        f.abbinamento.perRegola = risultato.perRegola
        f.abbinamento.esempiSenzaDati = Array(zip(media, risultato.esiti).filter { $0.1 == .nessuno }
            .map { elementi[$0.0].percorsoNFC }.prefix(5))
        f.abbinamento.esempiDatiSenzaFoto = Array(sidecar.indices.filter { !risultato.jsonUsati.contains($0) }
            .map { elementi[sidecar[$0]].percorsoNFC }.prefix(5))

        // copie della stessa foto in più cartelle (stessa dimensione e stesso CRC; SHA-256 nei passi successivi)
        let gruppi = gruppiUguali(media)
        f.copieInPiu = gruppi.reduce(0) { $0 + $1.count - 1 }
        var inAnno = Set<Int>()
        for g in gruppi where g.contains(where: { tipoDi[sotto($0)] == .anno }) { inAnno.formUnion(g) }
        f.soloInAlbum = media.filter { tipoDi[sotto($0)] == .album && !inAnno.contains($0) }.count
        return f
    }

    /// Gruppi di file con la stessa dimensione e lo stesso CRC-32 (almeno due).
    /// Per i file sciolti il CRC si calcola solo dove la dimensione è uguale.
    func gruppiUguali(_ indici: [Int]) -> [[Int]] {
        let perDimensione = Dictionary(grouping: indici, by: { elementi[$0].dimensione })
        var gruppi: [[Int]] = []
        for (dimensione, stessi) in perDimensione where stessi.count > 1 && dimensione > 0 {
            var perCRC: [UInt32: [Int]] = [:]
            for k in stessi {
                guard let c = try? lettore.crc(elementi[k]) else { continue }
                perCRC[c, default: []].append(k)
            }
            gruppi.append(contentsOf: perCRC.values.filter { $0.count > 1 }.map { $0.sorted() })
        }
        return gruppi.sorted { $0[0] < $1[0] }
    }

    func riepilogoPosta(servizio: String, indici: [Int]) -> RiepilogoPosta {
        var p = RiepilogoPosta(cartella: servizio)
        var contati = false
        var messaggi = 0
        var etichette = Set<String>()
        for k in indici where elementi[k].estensione == "mbox" {
            p.fileMbox += 1
            p.byte += elementi[k].dimensione
            if mboxGmail[k] == true { p.conIntestazioniGmail += 1 }
            if let c = conteggiPosta[k] {
                contati = true
                messaggi += c.messaggi
                etichette.formUnion(c.etichette)
                if let a = c.annoDa { p.annoDa = min(p.annoDa ?? a, a) }
                if let a = c.annoA { p.annoA = max(p.annoA ?? a, a) }
            }
        }
        if contati {
            p.messaggi = messaggi
            p.etichette = etichette.count
        }
        return p
    }

    func riepilogoDrive(servizio: String, indici: [Int]) -> RiepilogoDrive {
        var d = RiepilogoDrive(cartella: servizio)
        var cartelle = Set<String>()
        var nomiPerCartella: [String: Set<String>] = [:]
        for k in indici {
            let e = elementi[k]
            let dentro = posti[k].dentro
            d.file += 1
            d.byte += e.dimensione
            d.perTipo[TipiFile.categoria(e.estensione), default: 0] += 1
            if dentro.count > 1 {
                for n in 1..<dentro.count { cartelle.insert(dentro[0..<n].joined(separator: "/")) }
            }
            nomiPerCartella[e.cartella, default: []].insert(e.nome)
        }
        d.cartelle = cartelle.count
        for (_, nomi) in nomiPerCartella {
            for n in nomi {
                if let (base, _) = AbbinatoreGoogle.separaNumero(n), nomi.contains(base) { d.nomiNumerati += 1 }
            }
        }
        return d
    }

    // MARK: - iCloud

    func riepilogoICloud() -> RiepilogoICloud {
        var r = RiepilogoICloud()
        let fuori = elementi.indices.filter { !posti[$0].sottoTakeout }
        // gruppo = (zip, cartella): ogni «Photo Details.csv» vale solo per la sua parte (ricerca § A1)
        struct Gruppo: Hashable { let archivio: Int?; let cartella: String }
        var mediaPerGruppo: [Gruppo: [Int]] = [:]
        var righePerGruppo: [Gruppo: [String]] = [:]
        var anni: [Int] = []
        for k in fuori {
            let e = elementi[k]
            if e.nfd { r.nomiNFD += 1 }
            let est = e.estensione
            if TipiFile.eMedia(est) {
                if TipiFile.eVideo(est) { r.video += 1 } else { r.immagini += 1 }
                mediaPerGruppo[Gruppo(archivio: e.archivio, cartella: e.cartella), default: []].append(k)
                if Self.inAnnoMeseGiorno(Percorsi.componenti(e.percorsoNFC)) { r.inCartelleAnnoMeseGiorno += 1 }
                if let b = primiByte[k], TipiFile.estensioneSbagliata(est, primiByte: b) { r.estensioneSbagliata += 1 }
                continue
            }
            if est == "aae" { r.aae += 1; continue }
            guard est == "csv", let b = primiByte[k] else { continue }
            let righe = LettoreCSV.righe(b)
            guard let intestazione = righe.first else { continue }
            let cartella = Percorsi.componenti(e.percorsoNFC).dropLast().last
            let colonne = LettoreCSV.colonneDiDettagli(intestazione)
            if e.nome.hasPrefix("Photo Details") || colonne != nil {
                r.fileDettagli += 1
                // le righe si leggono per nome di colonna: l'ordine delle colonne può cambiare
                guard let c = colonne else { continue }
                r.fileDettagliConColonneGiuste += 1
                for riga in righe.dropFirst() where riga.count == intestazione.count {
                    r.righeDettagli += 1
                    let nome = Percorsi.nfc(riga[c["imgName"]!].trimmingCharacters(in: .whitespaces))
                    righePerGruppo[Gruppo(archivio: e.archivio, cartella: e.cartella), default: []].append(nome)
                    if LettoreCSV.si(riga[c["favorite"]!]) { r.preferite += 1 }
                    if LettoreCSV.si(riga[c["hidden"]!]) { r.nascoste += 1 }
                    if LettoreCSV.si(riga[c["deleted"]!]) { r.eliminate += 1 }
                    if let a = LettoreCSV.annoApple(riga[c["originalCreationDate"]!]) { anni.append(a) }
                }
            } else if let c = intestazione.first, LettoreCSV.colonneAlbum.contains(c) {
                if cartella == NomiApple.album {
                    r.album += 1
                    r.vociAlbum += righe.count - 1
                } else if cartella == NomiApple.ricordi {
                    r.ricordi += 1
                }
            }
        }
        r.annoDa = anni.min()
        r.annoA = anni.max()
        if r.fileDettagliConColonneGiuste > 0 {
            var con = 0, senza = 0, righeOrfane = 0
            for (g, media) in mediaPerGruppo {
                let nomi = Set(righePerGruppo[g] ?? [])
                for k in media { if nomi.contains(elementi[k].nome) { con += 1 } else { senza += 1 } }
            }
            for (g, nomi) in righePerGruppo {
                let presenti = Set((mediaPerGruppo[g] ?? []).map { elementi[$0].nome })
                righeOrfane += nomi.filter { !presenti.contains($0) }.count
            }
            r.conRiga = con
            r.senzaRiga = senza
            r.righeSenzaFile = righeOrfane
        }
        // modificate (IMG_E1234 con IMG_1234 accanto) e Live Photo (foto + video con lo stesso nome)
        for (_, media) in mediaPerGruppo {
            let radici = Dictionary(grouping: media, by: { Percorsi.radice(elementi[$0].nome) })
            for (radice, membri) in radici {
                if radice.hasPrefix("IMG_E"), radici["IMG_" + radice.dropFirst(5)] != nil { r.modificate += 1 }
                let immagini = membri.filter { TipiFile.eImmagine(elementi[$0].estensione) }.count
                var video = membri.filter { TipiFile.eVideo(elementi[$0].estensione) }.count
                video += (radici[radice + "_HEVC"] ?? []).count   // icloudpd: IMG_1234_HEVC.MOV
                if immagini > 0 && video > 0 { r.livePhoto += 1 }
            }
        }
        // stesso nome in parti diverse con contenuto diverso
        var perNome: [String: [Int]] = [:]
        for (g, media) in mediaPerGruppo where g.archivio != nil {
            for k in media { perNome[elementi[k].percorsoNFC, default: []].append(k) }
        }
        for (_, stessi) in perNome where Set(stessi.map { elementi[$0].archivio }).count > 1 {
            let primo = elementi[stessi[0]]
            if !stessi.allSatisfy({ elementi[$0].dimensione == primo.dimensione && elementi[$0].crc == primo.crc }) {
                r.nomiUgualiTraParti += 1
            }
        }
        return r
    }

    // MARK: - totali e problemi

    func calcolaTotale() -> Totale {
        var t = Totale()
        t.zip = inventario.archivi.count
        t.byteZip = inventario.archivi.reduce(0) { $0 + $1.dimensioneSuDisco }
        t.file = elementi.count
        t.fileNegliZip = elementi.filter { $0.archivio != nil }.count
        t.fileSciolti = t.file - t.fileNegliZip
        t.byteEstratti = elementi.reduce(0) { $0 + $1.dimensione }
        t.ignorati = inventario.ignorati.count
        return t
    }

    func elencaProblemi(riconoscimento: Riconoscimento, google: RiepilogoGoogle?, icloud: RiepilogoICloud?) -> [Problema] {
        var p: [Problema] = []
        func aggiungi(_ g: Problema.Gravita, _ codice: String, _ quanti: Int, _ messaggio: String, _ esempi: [String] = []) {
            p.append(Problema(gravita: g, codice: codice, messaggio: messaggio, quanti: quanti, esempi: Array(esempi.prefix(5))))
        }
        switch riconoscimento.tipo {
        case .misto: aggiungi(.grave, "misto", 1, riconoscimento.spiegazione)
        case .vuoto: aggiungi(.grave, "vuoto", 1, riconoscimento.spiegazione)
        case .sconosciuto: aggiungi(.grave, "sconosciuto", 1, riconoscimento.spiegazione)
        case .iCloudFoto where riconoscimento.formaICloud == .libreriaFoto:
            aggiungi(.grave, "libreria-foto", inventario.librerieFoto.count, riconoscimento.spiegazione, inventario.librerieFoto)
        default: break
        }

        if !inventario.librerieFoto.isEmpty && riconoscimento.formaICloud != .libreriaFoto {
            aggiungi(.avviso, "libreria-foto-accanto", inventario.librerieFoto.count,
                     "C'è anche una libreria di Foto del Mac (.photoslibrary): non la apro e non la tocco. Per riordinare anche "
                     + "quelle foto esportale dall'app Foto (File → Esporta) in una cartella e scegli quella.",
                     inventario.librerieFoto)
        }
        let compressi = elementi.filter {
            $0.archivio == nil && $0.nome.lowercased().hasPrefix("takeout-") && ["tgz", "gz", "tar"].contains($0.estensione)
        }
        if !compressi.isEmpty {
            aggiungi(.avviso, "takeout-non-zip", compressi.count,
                     "\(Testo.conta(compressi.count, "file di Takeout è", "file di Takeout sono")) in formato .tgz, che non apro. "
                     + "Aprili con un doppio clic (diventano cartelle) e analizza di nuovo.", compressi.map(\.percorsoNFC))
        }

        // parti
        let takeout = inventario.parti.filter { $0.tipo == .takeout }
        if takeout.count > 1 {
            aggiungi(.avviso, "esportazioni-diverse", takeout.count,
                     "Ci sono zip di \(takeout.count) esportazioni di Takeout diverse (date diverse nel nome). "
                     + "Di solito conviene tenere solo l'esportazione più recente.", takeout.map(\.prefisso))
        }
        for s in inventario.parti {
            if !s.mancanti.isEmpty {
                let quante = s.totaleDichiarato.map { " di \($0)" } ?? ""
                let trovate = Testo.elenco(s.trovate.map(String.init))
                let mancanti = Testo.elenco(s.mancanti.map(String.init))
                let parola = s.mancanti.count == 1 ? "Manca la parte \(mancanti)\(quante)" : "Mancano le parti \(mancanti)\(quante)"
                aggiungi(.avviso, "parte-mancante", s.mancanti.count,
                         "\(parola) (ho trovato le parti \(trovate)). Puoi continuare, ma i file di "
                         + (s.mancanti.count == 1 ? "quella parte" : "quelle parti") + " non ci saranno.")
            }
            if !s.doppie.isEmpty {
                aggiungi(.avviso, "parte-doppia", s.doppie.count,
                         "La parte \(Testo.elenco(s.doppie.map(String.init))) c'è due volte (forse è stata scaricata due volte). "
                         + "Tienine una sola copia.")
            }
        }
        if takeout.count == 1, let s = takeout.first, s.mancanti.isEmpty {
            aggiungi(.info, "parti-in-fondo", 0,
                     "Il nome degli zip di Takeout non dice quante parti sono in tutto: controlla che l'ultima (-"
                     + String(format: "%03d", s.trovate.last ?? 0) + ") sia davvero l'ultima che Google ti ha dato.")
        }
        // zip
        for a in inventario.archivi {
            switch a.stato {
            case .troncato:
                let n = a.vociRecuperate ?? 0
                aggiungi(.grave, "zip-troncato", 1,
                         "Il file «\(Percorsi.nome(a.nome))» è incompleto: si è interrotto durante lo scaricamento. "
                         + "Ne ho recuperato \(Testo.conta(n, "file", "file")). Ti consiglio di scaricarlo di nuovo"
                         + (SequenzaParti.eNomeTakeout(SequenzaParti.nomeCompleto(Percorsi.nome(a.nome))) ? " (gli archivi di Takeout scadono dopo circa 7 giorni)." : "."),
                         [a.nome])
            case .illeggibile:
                aggiungi(.grave, "zip-illeggibile", 1,
                         "Non riesco a leggere «\(Percorsi.nome(a.nome))»: \(a.motivo ?? "motivo sconosciuto"). Ti consiglio di scaricarlo di nuovo.",
                         [a.nome])
            case .integro: break
            }
            if a.vociCifrate > 0 {
                aggiungi(.grave, "zip-con-password", a.vociCifrate,
                         "«\(Percorsi.nome(a.nome))» è protetto da password: non posso leggerlo. Scaricalo di nuovo senza password.", [a.nome])
            }
            if a.vociMetodoNonGestito > 0 {
                aggiungi(.avviso, "metodo-non-gestito", a.vociMetodoNonGestito,
                         "In «\(Percorsi.nome(a.nome))» \(Testo.conta(a.vociMetodoNonGestito, "file usa", "file usano")) "
                         + "una compressione che non so leggere.", [a.nome])
            }
        }
        let cp437 = inventario.archivi.reduce(0) { $0 + $1.nomiCP437 }
        if cp437 > 0 {
            aggiungi(.info, "nomi-cp437", cp437,
                     "\(Testo.conta(cp437, "nome è scritto", "nomi sono scritti")) in una codifica vecchia: li ho convertiti, controlla gli accenti.")
        }
        if google != nil && inventario.percorsiDoppi.diversi > 0 {
            aggiungi(.avviso, "percorso-in-piu-zip", inventario.percorsiDoppi.diversi,
                     "\(Testo.conta(inventario.percorsiDoppi.diversi, "file compare", "file compaiono")) in più zip con lo stesso nome "
                     + "ma contenuto diverso: li terrò tutti, senza che uno copra l'altro.", inventario.percorsiDoppi.esempi)
        }
        if !letturaFallita.isEmpty {
            aggiungi(.avviso, "file-illeggibili", letturaFallita.count,
                     "\(Testo.conta(letturaFallita.count, "file non si legge", "file non si leggono")) (dati rovinati o zip incompleto).",
                     letturaFallita)
        }
        if !inventario.risultati.isEmpty {
            aggiungi(.info, "risultato-del-programma", inventario.risultati.count,
                     "\(Testo.conta(inventario.risultati.count, "cartella è", "cartelle sono")) il risultato di un riordino già "
                     + "fatto da questo programma (dentro c'è .riordino/): non le conto nel backup, così niente viene "
                     + "riordinato due volte.", inventario.risultati)
        }
        // Gli zip solo su iCloud Drive contano come parti presenti (niente «manca la parte»), ma non si possono leggere:
        // lo si dice con il loro nome, perché i file di quelle parti mancheranno nel risultato.
        let zipOnline = inventario.zipSegnaposto
        if !zipOnline.isEmpty {
            let nomi = zipOnline.map { "«\(Percorsi.nome($0))»" }
            let elenco: String = nomi.count <= 5
                ? Testo.elenco(nomi)
                : nomi.prefix(5).joined(separator: ", ") + " e altri \(nomi.count - 5)"
            var testo: String
            if zipOnline.count == 1 {
                testo = "Lo zip \(elenco) è solo su iCloud Drive, non sul disco: non lo posso leggere. "
                testo += "Se continui, i file di quella parte mancheranno nel risultato. "
                testo += "Scaricalo prima (clic destro → Scarica ora)."
            } else {
                testo = "Gli zip \(elenco) sono solo su iCloud Drive, non sul disco: non li posso leggere. "
                testo += "Se continui, i file di quelle parti mancheranno nel risultato. "
                testo += "Scaricali prima (clic destro → Scarica ora)."
            }
            aggiungi(.avviso, "zip-solo-online", zipOnline.count, testo, zipOnline)
        }
        // gli altri file solo su iCloud Drive (i segnaposto degli zip sono detti sopra, o lo zip è già sul disco)
        let altriOnline = inventario.segnapostoICloud.filter { Inventario.zipDelSegnaposto(Percorsi.nome($0)) == nil }
        if !altriOnline.isEmpty {
            aggiungi(.avviso, "solo-online", altriOnline.count,
                     "\(Testo.conta(altriOnline.count, "file è", "file sono")) solo su iCloud Drive e non sul disco: "
                     + "li salto. Scaricali prima (clic destro → Scarica ora) se ti servono.", altriOnline)
        }

        // foto di Google
        if let f = google?.foto {
            if f.abbinamento.senzaDati > 0 {
                aggiungi(.info, "foto-senza-dati", f.abbinamento.senzaDati,
                         "\(Testo.conta(f.abbinamento.senzaDati, "foto o video non ha", "foto o video non hanno")) il file di dati (JSON): "
                         + "per la data userò le altre fonti (la foto con lo stesso nome, la data dentro il file o nel suo nome, "
                         + "l'anno della cartella); senza nessuna data va in «Senza data».", f.abbinamento.esempiSenzaDati)
            }
            // file di dati che non si leggono: la foto c'è e il suo file di dati pure, ma la data non si conosce
            let illeggibili = elementi.indices.filter { posti[$0].servizio == f.cartella && datiIlleggibili($0) }
            if !illeggibili.isEmpty {
                let uno = illeggibili.count == 1
                aggiungi(.avviso, "dati-illeggibili", illeggibili.count,
                         "\(Testo.conta(illeggibili.count, "file di dati (JSON) delle foto non si legge", "file di dati (JSON) delle foto non si leggono")) "
                         + "(per esempio contenuto rovinato o file troppo grande): per la data di quelle foto userò le altre fonti "
                         + "(la foto con lo stesso nome, la data dentro il file o nel suo nome, l'anno della cartella); "
                         + "senza nessuna data vanno in «Senza data». "
                         + (uno ? "Il file di dati lo conservo comunque." : "I file di dati li conservo comunque."),
                         illeggibili.map { elementi[$0].percorsoNFC })
            }
            if f.abbinamento.datiSenzaFoto > 0 {
                aggiungi(.info, "dati-senza-foto", f.abbinamento.datiSenzaFoto,
                         "\(Testo.conta(f.abbinamento.datiSenzaFoto, "file di dati (JSON) non ha la sua foto", "file di dati (JSON) non hanno la loro foto")): "
                         + "la foto può stare in una parte mancante o in un'altra cartella.", f.abbinamento.esempiDatiSenzaFoto)
            }
            if f.estensioneSbagliata > 0 {
                aggiungi(.info, "estensione-sbagliata", f.estensioneSbagliata,
                         "\(Testo.conta(f.estensioneSbagliata, "foto ha", "foto hanno")) l'estensione sbagliata (per esempio un JPEG chiamato .heic): "
                         + "la lascio così com'è.", f.esempiEstensioneSbagliata)
            }
            if f.nomiNFD > 0 {
                aggiungi(.info, "nomi-nfd", f.nomiNFD,
                         "\(Testo.conta(f.nomiNFD, "nome ha", "nomi hanno")) gli accenti scritti in un altro modo (NFD, tipico dei Mac): "
                         + "li tratto come uguali agli altri.")
            }
        }
        // iCloud
        if let i = icloud {
            if i.fileDettagli > i.fileDettagliConColonneGiuste {
                aggiungi(.avviso, "csv-colonne", i.fileDettagli - i.fileDettagliConColonneGiuste,
                         "Un elenco «Photo Details.csv» non ha le 8 colonne attese: non lo uso per le date "
                         + "(lo conservo comunque in Foto/.metadati).")
            }
            if let s = i.senzaRiga, s > 0 {
                aggiungi(.info, "foto-senza-riga", s,
                         "\(Testo.conta(s, "foto o video non è", "foto o video non sono")) in «Photo Details.csv»: per la data userò "
                         + "le cartelle anno/mese/giorno, la data dentro il file o il nome; senza nessuna data va in «Senza data».")
            }
            if let s = i.righeSenzaFile, s > 0 {
                aggiungi(.info, "righe-senza-file", s,
                         "«Photo Details.csv» cita \(Testo.conta(s, "file che non c'è", "file che non ci sono")) (forse in una parte mancante).")
            }
            if i.nomiUgualiTraParti > 0 {
                aggiungi(.info, "nomi-uguali-tra-parti", i.nomiUgualiTraParti,
                         "\(Testo.conta(i.nomiUgualiTraParti, "nome compare", "nomi compaiono")) in parti diverse con contenuto diverso: "
                         + "sono foto diverse, le terrò tutte.")
            }
            if i.estensioneSbagliata > 0 {
                aggiungi(.info, "estensione-sbagliata", i.estensioneSbagliata,
                         "\(Testo.conta(i.estensioneSbagliata, "foto ha", "foto hanno")) l'estensione sbagliata: la lascio così com'è.")
            }
        }
        return p
    }
}
