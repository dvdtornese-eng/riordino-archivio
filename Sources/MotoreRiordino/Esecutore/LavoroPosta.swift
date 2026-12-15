// LavoroPosta.swift
// La POSTA (passo 7, spec § 8.2, D5): dopo i file e le viste, dalla mbox GIÀ COPIATA nel risultato (e verificata)
// nascono:
//   Posta/indice.csv                 un messaggio per riga (colonne in `IndiceCSV.colonne`, vedi LEGGIMI);
//   Posta/Allegati/AAAA/AAAA-MM-GG – mittente – nomefile     gli allegati estratti, per anno della data del messaggio
//                                    (nel fuso orario del riordino); senza data in «Posta/Allegati/Senza data/»;
//   Posta/Da controllare.mbox        solo se ci sono messaggi illeggibili: copiati qui così come sono, mai scartati.
// La mbox resta intatta al suo posto, accanto all'indice: il programma la legge soltanto.
//
// Come si lavora (la mbox può pesare decine di GB, mai in memoria):
//  1. una lettura intera della mbox (LettoreMbox) scrive l'indice riga per riga e annota dove sta ogni allegato
//     (tratto del file, codifica, dimensione, impronta SHA-256 dei byte decodificati);
//  2. ogni allegato DIVERSO (per impronta) si estrae rileggendo solo il suo tratto: gli allegati identici si scrivono
//     una volta sola e le righe dell'indice puntano tutte allo stesso file;
//  3. i messaggi illeggibili si copiano (sempre a tratti) in «Da controllare.mbox».
// Ogni file della posta è un file «prodotto»: passa dal Recinto (temporaneo, impronta, rinomina esclusiva), ha le sue
// righe nel registro (intento → fatto → verificato, chiave `produci` = il percorso) e l'annullamento lo toglie
// controllando l'impronta registrata. Per l'indice e per «Da controllare.mbox» l'impronta si conosce solo alla fine
// della scrittura: una seconda riga «intento», con la SHA-256, si porta sul disco PRIMA di dare il nome al file.
// L'elenco degli allegati si salva in `.riordino/posta.json`: alla ripresa non serve rileggere tutta la mbox.
// Nomi: regola « (n)» del Pianificatore (Riservatore) contro i nomi già presi dal piano, dalle viste e dagli altri
// allegati; caratteri vietati resi sicuri come per gli altri file (NomiSicuri), caratteri di controllo sempre tolti.

import Foundation

// MARK: - rapporto

/// Un file della posta che non è a posto.
public struct EsitoProdottoPosta: Codable, Sendable, Equatable {
    public let a: String
    public let motivo: String
}

/// La posta nel rapporto della copia (e del riordino sul posto).
public struct RapportoPosta: Codable, Sendable, Equatable {
    /// Le caselle (mbox) lette, nel risultato.
    public var caselle: [String] = []
    /// Caselle che non sono nel risultato (da controllare): l'indice non ha i loro messaggi.
    public var caselleSaltate: [String] = []
    public var messaggi = 0
    /// Messaggi che non si leggono: copiati in «Da controllare.mbox».
    public var illeggibili = 0
    /// Tratti della mbox fuori da ogni messaggio (prima del primo), copiati anch'essi.
    public var datiFuoriDaiMessaggi = 0
    /// Messaggi senza intestazione Date (o illeggibile): data presa dalla riga «From ».
    public var dataDallaRigaFrom = 0
    public var senzaData = 0
    /// Allegati trovati nei messaggi (anche quelli che non si decodificano).
    public var allegati = 0
    /// File di allegati diversi fra loro (uno per impronta SHA-256).
    public var allegatiDiversi = 0
    /// Allegati uguali a uno già trovato: la riga dell'indice punta al file già estratto.
    public var doppioni = 0
    /// Allegati che non si decodificano (base64 rotto): il loro messaggio è in «Da controllare.mbox».
    public var nonEstratti = 0
    /// [PROPOSTA] Parti senza nome sotto i 10 KB (immagini nel testo, loghi delle firme): non estratte.
    public var piccoliSenzaNome = 0
    /// Byte degli allegati diversi.
    public var byteAllegati: UInt64 = 0
    /// «Posta/indice.csv» se è scritto e verificato.
    public var indice: String?
    /// «Posta/Da controllare.mbox» se ci sono messaggi illeggibili.
    public var daControllare: String?
    /// File della posta scritti e verificati (indice, allegati, Da controllare.mbox), con i byte riletti.
    public var prodotti = ContoFileByte()
    public var prodottiDaControllare: [EsitoProdottoPosta] = []

    public init() {}
}

/// Una casella di posta (mbox) nel risultato, come la legge il passo 7.
struct CasellaPosta: Codable, Equatable {
    /// Percorso nel risultato («Posta/Tutta la posta….mbox»).
    let a: String
    /// SHA-256 registrata quando la si è copiata e verificata.
    let sha256: String
}

/// Un allegato da estrarre: dove sta nella mbox e dove va.
struct AllegatoDaEstrarre: Codable, Equatable {
    let trovato: AllegatoTrovato
    let a: String
    /// La data del messaggio (secondi Unix): diventa la data di modifica del file estratto.
    let modifica: Int64?
}

/// Un tratto della mbox da copiare in «Da controllare.mbox».
struct TrattoIlleggibile: Codable, Equatable {
    let mbox: Int
    let inizio: UInt64
    let fine: UInt64
}

/// `.riordino/posta.json`: quello che serve a riprendere senza rileggere tutta la mbox.
struct DatiPosta: Codable {
    static let nomeFile = "posta.json"
    var versione = 1
    let caselle: [CasellaPosta]
    /// SHA-256 di «Posta/indice.csv».
    let indice: String
    let allegati: [AllegatoDaEstrarre]
    let illeggibili: [TrattoIlleggibile]
    let conti: RapportoPosta
}

// MARK: - l'indice CSV

/// `Posta/indice.csv`: UTF-8 con BOM (Excel lo apre con gli accenti giusti), separatore «;» (quello di Excel in
/// italiano), righe chiuse da CRLF, campi fra virgolette quando serve (RFC 4180, «"» raddoppiate). [PROPOSTA]
/// Nelle celle con più valori (etichette, file allegati) un valore per riga. [PROPOSTA] Una cella di testo che
/// comincia con = + - @ prende un apostrofo davanti: Excel non la tratta come formula.
enum IndiceCSV {
    static let colonne = ["Data", "Da", "A", "Cc", "Oggetto", "Etichette", "Allegati", "File allegati",
                          "Messaggio-ID", "Conversazione", "Dimensione", "Posizione", "File mbox", "Note"]
    static let bom: [UInt8] = [0xEF, 0xBB, 0xBF]
    /// Colonne con numeri (senza apostrofo).
    static let numeriche: Set<Int> = [6, 10, 11]

    static func intestazione() -> [UInt8] {
        bom + riga(colonne, numeriche: Set(colonne.indices))
    }

    static func riga(_ celle: [String], numeriche: Set<Int> = IndiceCSV.numeriche) -> [UInt8] {
        var r = ""
        for (i, c) in celle.enumerated() {
            if i > 0 { r += ";" }
            r += cella(c, numero: numeriche.contains(i))
        }
        return Array((r + "\r\n").utf8)
    }

    static func cella(_ valore: String, numero: Bool) -> String {
        // niente caratteri di controllo, tranne l'a capo che separa i valori di una cella
        var s = String(String.UnicodeScalarView(valore.unicodeScalars.map { c in
            (c.value < 0x20 && c != "\n") || c.value == 0x7F || (0x80...0x9F).contains(c.value) ? " " : c
        }))
        if !numero, let primo = s.unicodeScalars.first, "=+-@".unicodeScalars.contains(primo) { s = "'" + s }
        if s.contains(";") || s.contains("\"") || s.contains("\n") || s.hasPrefix(" ") || s.hasSuffix(" ") {
            s = "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        return s
    }
}

// MARK: - la raccolta: dai messaggi letti alle righe dell'indice

/// Raccoglie i messaggi letti: dà il nome agli allegati, tiene una volta sola quelli identici e scrive le righe.
final class RaccoltaPosta {
    let caselle: [CasellaPosta]
    let fuso: TimeZone
    let compatibili: Bool
    private var riservatore: Riservatore
    /// Impronta → percorso del primo allegato con quel contenuto.
    private var perImpronta: [String: String] = [:]
    private(set) var daEstrarre: [AllegatoDaEstrarre] = []
    var conti = RapportoPosta()
    /// Dove vanno le righe dell'indice: si lascia andare a fine lettura (`chiudi`), perché la raccolta vive più a
    /// lungo della scrittura del file.
    private var scrivi: (([UInt8]) throws -> Void)?
    private var buffer: [UInt8] = []

    init(caselle: [CasellaPosta], fuso: TimeZone, compatibili: Bool, presi: [String],
         scrivi: @escaping ([UInt8]) throws -> Void) {
        self.caselle = caselle
        self.fuso = fuso
        self.compatibili = compatibili
        self.scrivi = scrivi
        let percorsi = presi.map(Percorsi.componenti)
        riservatore = Riservatore(cartelleDi: percorsi)
        _ = riservatore.assegna(percorsi)
        conti.caselle = caselle.map(\.a)
    }

    func comincia() throws {
        buffer = IndiceCSV.intestazione()
    }

    func messaggio(_ m: MessaggioLetto) throws {
        conti.messaggi += 1
        if m.illeggibile != nil { conti.illeggibili += 1 }
        let data = m.data.map { DatePosta.nelFuso($0, fuso) }
        if m.data == nil {
            conti.senzaData += 1
        } else if m.data != nil && m.data == m.dataFrom && m.note.contains(where: { $0.contains("riga «From »") }) {
            conti.dataDallaRigaFrom += 1
        }
        var file: [String] = []
        for a in m.allegati {
            conti.allegati += 1
            if let p = perImpronta[a.sha256] {
                conti.doppioni += 1
                file.append(p)
                continue
            }
            let p = percorso(a, data: data, mittente: m.da.testo)
            perImpronta[a.sha256] = p
            daEstrarre.append(AllegatoDaEstrarre(trovato: a, a: p, modifica: m.data?.secondi))
            conti.allegatiDiversi += 1
            conti.byteAllegati += a.dim
            file.append(p)
        }
        conti.allegati += m.rotti.count
        conti.nonEstratti += m.rotti.count
        conti.piccoliSenzaNome += m.piccoli

        var note = m.note
        if let i = m.illeggibile { note.insert("illeggibile: \(i); copiato in \(NomiPosta.daControllare)", at: 0) }
        // il primo allegato rotto è già nel motivo «illeggibile»: si nominano gli altri
        for r in m.rotti.dropFirst(m.illeggibile?.hasPrefix("allegato") == true ? 1 : 0) {
            note.append("allegato non estratto \(r)")
        }
        if m.piccoli > 0 {
            note.append(Testo.conta(m.piccoli, "parte piccola senza nome non estratta", "parti piccole senza nome non estratte")
                        + " (immagini nel testo o nelle firme)")
        }
        let prefisso = NomiRisultato.posta + "/"
        let casella = caselle[safe: m.mbox]?.a ?? ""
        let celle = [
            data?.testo ?? "",
            m.da.testo, m.a.testo, m.cc.testo, m.oggetto.testo,
            m.etichette.joined(separator: "\n"),
            String(m.allegati.count + m.rotti.count),
            file.map { $0.hasPrefix(prefisso) ? String($0.dropFirst(prefisso.count)) : $0 }.joined(separator: "\n"),
            m.messaggioID, m.conversazione,
            String(m.fine - m.inizio), String(m.inizio),
            casella.hasPrefix(prefisso) ? String(casella.dropFirst(prefisso.count)) : casella,
            note.joined(separator: "; "),
        ]
        buffer.append(contentsOf: IndiceCSV.riga(celle))
        if buffer.count >= 256 * 1024 { try svuota() }
    }

    func svuota() throws {
        guard !buffer.isEmpty else { return }
        try scrivi?(buffer)
        buffer.removeAll(keepingCapacity: true)
    }

    /// Fine della lettura: le ultime righe, poi la raccolta non scrive più.
    func chiudi() throws {
        try svuota()
        scrivi = nil
    }

    /// «Posta/Allegati/2019/2019-05-04 – Mario Rossi – fattura.pdf» (nome libero, mai uno già preso).
    private func percorso(_ a: AllegatoTrovato, data: (testo: String, giorno: String, anno: Int)?, mittente: String) -> String {
        var breve = Indirizzi.nomeBreve(mittente)
        if breve.isEmpty { breve = "senza mittente" }
        if breve.count > 40 { breve = String(breve.prefix(40)).trimmingCharacters(in: .whitespaces) + "…" }
        let cartella = data.map { String(format: "%04d", $0.anno) } ?? NomiRisultato.senzaData
        var nome = (data.map { "\($0.giorno) – " } ?? "") + "\(breve) – \(a.nome)"
        // caratteri di controllo (anche dentro un nome scritto con RFC 2231) mai nei nomi dei file
        nome = String(String.UnicodeScalarView(nome.unicodeScalars.map { c in
            c.value < 0x20 || c.value == 0x7F || (0x80...0x9F).contains(c.value) ? "_" : c
        }))
        nome = NomiSicuri.nome(nome, compatibili: compatibili).nome
        let richiesta = [NomiRisultato.posta, NomiRisultato.allegati, cartella, nome]
        return riservatore.assegna([richiesta])[0].joined(separator: "/")
    }
}

/// I nomi dei file della posta nel risultato.
enum NomiPosta {
    static let indice = NomiRisultato.posta + "/indice.csv"
    static let daControllare = NomiRisultato.posta + "/Da controllare.mbox"
}

// MARK: - il lavoro della posta nella copia (e nel riordino sul posto)

extension LavoroCopia {
    /// Indice, allegati e messaggi illeggibili di tutte le caselle di posta del piano (passo 7).
    func produciPosta() throws {
        let voci = piano.file.filter { $0.categoria == .posta && $0.a != nil && $0.azione != .nessuna }.sorted { $0.n < $1.n }
        guard !voci.isEmpty else { return }
        segnalaFase(.posta)
        var r = RapportoPosta()
        var caselle: [CasellaPosta] = []
        for v in voci {
            if let s = registro.lettura.stato(.file(v.n)), let sha = s.verificato, s.errore == nil {
                caselle.append(CasellaPosta(a: v.a!, sha256: sha))
            } else {
                r.caselleSaltate.append(v.a!)
            }
        }
        r.caselle = caselle.map(\.a)
        posta = r
        guard !caselle.isEmpty else { return }
        prodottiPosta = [NomiPosta.indice]
        // l'indice e «Da controllare.mbox» prendono la data di modifica della casella (la più recente): due riordini
        // dello stesso backup danno file identici, date comprese
        let dataCaselle = caselle.compactMap { Esecutore.istanteFile(recinto.radice.appendingPathComponent($0.a).path) }
            .max { ($0.secondi, $0.nano) < ($1.secondi, $1.nano) }

        // 1. l'indice (e, se lo si scrive adesso, l'elenco degli allegati)
        var raccolta: (RaccoltaPosta, [TrattoIlleggibile])?
        let shaIndice = try scriviProdotto(NomiPosta.indice, atteso: nil, da: caselle.map(\.a).joined(separator: " + "),
                                           modifica: dataCaselle) { scrivi in
            raccolta = try scansiona(caselle, scrivi)
        }
        guard let sha = shaIndice else { return }   // errore già nel registro: la verifica lo segnala
        var dati: DatiPosta
        if let (racc, tratti) = raccolta {
            dati = DatiPosta(caselle: caselle, indice: sha, allegati: racc.daEstrarre, illeggibili: tratti, conti: racc.conti)
            try salvaDatiPosta(dati)
        } else if let d = leggiDatiPosta(), d.indice == sha, d.caselle == caselle, d.versione == 1 {
            dati = d
        } else {
            // indice già scritto in un giro di prima, senza l'elenco salvato: si rilegge la mbox senza scrivere nulla
            var impronta = SHA256()
            let (racc, tratti) = try scansiona(caselle) { impronta.aggiungi($0) }
            guard SHA256.esadecimale(impronta: impronta.fine()) == sha else {
                try errore(.prodotto(NomiPosta.indice), "l'indice della posta non corrisponde più alla casella rilegga adesso: "
                    + "non estraggo gli allegati")
                return
            }
            dati = DatiPosta(caselle: caselle, indice: sha, allegati: racc.daEstrarre, illeggibili: tratti, conti: racc.conti)
            try salvaDatiPosta(dati)
        }
        var conti = dati.conti
        conti.caselleSaltate = r.caselleSaltate
        conti.indice = NomiPosta.indice
        posta = conti
        prodottiPosta += dati.allegati.map(\.a)
        if fermataPerSpazio { return }

        // 2. gli allegati, ognuno una volta sola (rileggendo solo il suo tratto della mbox)
        for x in dati.allegati {
            try opzioni.pausa.controlla()   // fra un allegato e l'altro, mai a metà
            guard let casella = caselle[safe: x.trovato.mbox] else { continue }
            let componenti = try Recinto.componenti(casella.a)
            let t = x.trovato
            _ = try scriviProdotto(x.a, atteso: (t.dim, t.sha256), da: "\(casella.a) (byte \(t.inizio)–\(t.fine))",
                                   modifica: x.modifica.map { Istante(secondi: $0) } ?? dataCaselle) { scrivi in
                var e = EstrazioneAllegato(t)
                try recinto.leggiTratto(componenti, da: t.inizio, a: t.fine) { pezzo in
                    try senzaAccumulo { try e.aggiungi(pezzo, scrivi) }
                }
                try e.fine(scrivi)
                if let errore = e.errore { throw NonCorrisponde(description: "l'allegato non si decodifica più: \(errore)") }
            }
            if fermataPerSpazio { return }
        }

        // 3. i messaggi illeggibili, copiati così come sono
        if !dati.illeggibili.isEmpty {
            prodottiPosta.append(NomiPosta.daControllare)
            posta?.daControllare = NomiPosta.daControllare
            _ = try scriviProdotto(NomiPosta.daControllare, atteso: nil, da: caselle.map(\.a).joined(separator: " + "),
                                   modifica: dataCaselle) { scrivi in
                for t in dati.illeggibili {
                    guard let casella = caselle[safe: t.mbox] else { continue }
                    var ultimo: UInt8?
                    try recinto.leggiTratto(try Recinto.componenti(casella.a), da: t.inizio, a: t.fine) { pezzo in
                        if let u = pezzo.last { ultimo = u }
                        try scrivi(pezzo)
                    }
                    // il messaggio dopo deve cominciare su una riga nuova
                    if let u = ultimo, u != 0x0A { try scrivi([0x0A]) }
                }
            }
        }
    }

    /// Legge tutte le caselle e consegna le righe dell'indice a `scrivi`. Ogni casella deve essere quella copiata e
    /// verificata (stessa SHA-256 del registro): altrimenti errore, e l'indice non nasce.
    func scansiona(_ caselle: [CasellaPosta], _ scrivi: @escaping ([UInt8]) throws -> Void)
        throws -> (RaccoltaPosta, [TrattoIlleggibile]) {
        var presi = piano.file.compactMap(\.a) + piano.viste.map(\.a)
        presi += [NomiRisultato.indiceViste, NomiPosta.indice, NomiPosta.daControllare]
        let raccolta = RaccoltaPosta(caselle: caselle, fuso: fuso, compatibili: piano.opzioni.nomiCompatibili,
                                     presi: presi, scrivi: scrivi)
        try raccolta.comincia()
        var tratti: [TrattoIlleggibile] = []
        for (i, c) in caselle.enumerated() {
            let lettore = LettoreMbox(mbox: i) { try raccolta.messaggio($0) }
            // a ogni pezzo, sul Mac, via le stringhe temporanee di Foundation (vedi `senzaAccumulo`)
            try recinto.leggi(try Recinto.componenti(c.a)) { pezzo in try senzaAccumulo { try lettore.aggiungi(pezzo) } }
            let sha = try lettore.fine()
            guard sha == c.sha256 else {
                throw NonCorrisponde(description: "la casella «\(c.a)» nel risultato non è più quella copiata e verificata")
            }
            for t in lettore.tratti {
                tratti.append(TrattoIlleggibile(mbox: i, inizio: t.inizio, fine: t.fine))
                if !t.motivo.hasPrefix("allegato"), !t.motivo.hasPrefix("le intestazioni") { raccolta.conti.datiFuoriDaiMessaggi += 1 }
            }
        }
        try raccolta.chiudi()
        return (raccolta, tratti)
    }

    func salvaDatiPosta(_ d: DatiPosta) throws {
        let c = JSONEncoder()
        c.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        try recinto.scriviDatoDiLavoro(DatiPosta.nomeFile, [UInt8](try c.encode(d)), sostituisci: true)
    }

    func leggiDatiPosta() -> DatiPosta? {
        var byte: [UInt8] = []
        guard (try? recinto.leggi([Recinto.cartellaLavoro, DatiPosta.nomeFile]) { byte.append(contentsOf: $0) }) != nil else {
            return nil
        }
        return try? JSONDecoder().decode(DatiPosta.self, from: Data(byte))
    }

    /// Scrive un file prodotto dal programma (intento → temporaneo → impronta → nome finale → fatto → riletto →
    /// verificato). Con `atteso` l'impronta si conosce prima e va nell'«intento»; senza, si conosce solo alla fine e
    /// una seconda riga «intento» con la SHA-256 va sul disco prima di dare il nome al file. Restituisce la SHA-256
    /// verificata, o nil se c'è stato un errore (scritto nel registro: la verifica finale lo segnala).
    @discardableResult
    func scriviProdotto(_ nome: String, atteso: (dim: UInt64, sha: String)?, da: String?, modifica: Istante?,
                        produci: (_ scrivi: @escaping ([UInt8]) throws -> Void) throws -> Void) throws -> String? {
        let k = ChiaveOperazione.prodotto(nome)
        let s = registro.lettura.stato(k)
        if let s = s, let v = s.verificato, s.errore == nil, atteso == nil || atteso!.sha == v { return v }
        do {
            let percorso = try Recinto.componenti(nome)
            let cartella = Array(percorso.dropLast())
            let parte = k.nomeTemporaneo
            // resti di un tentativo interrotto: il temporaneo, che è nostro
            if let p = s?.parte, p != parte { try recinto.togliTemporaneo(cartella: cartella, nome: p) }
            try recinto.togliTemporaneo(cartella: cartella, nome: parte)
            switch try recinto.tipo(percorso) {
            case .nessuna:
                break
            case .file:
                // il programma l'aveva già scritto (interruzione dopo il nome finale): si verifica, mai si riscrive
                if let s = s, s.tentativi > 0, let previsto = atteso?.sha ?? s.fatto ?? s.impronta,
                   try recinto.impronta(percorso).sha256 == previsto {
                    if s.fatto == nil {
                        try scrivi(k, .fatto, sha256: previsto, motivo: "ripreso: il file era già scritto", scarica: false)
                    }
                    try scrivi(k, .verificato, sha256: previsto, scarica: true)
                    return previsto
                }
                try errore(k, "c'è già un file «\(nome)» che non ha scritto il programma: non lo sovrascrivo")
                return nil
            case .cartella, .altro:
                try errore(k, "al posto di «\(nome)» c'è una cartella o un collegamento: non lo tocco")
                return nil
            }
            try scrivi(k, .intento, azione: "produci", da: da, a: nome, dim: atteso?.dim, sha256: atteso?.sha, parte: parte,
                       scarica: true)
            let interrompi = opzioni.interruzionePosta.flatMap { $0.dopoFile == prodottiInQuestoGiro ? $0.punto : nil }
            let scritto = try recinto.scriviNuovo(percorso, parte: parte, modifica: modifica, controlla: { i in
                if let a = atteso {
                    guard i.dim == a.dim, i.sha256 == a.sha else {
                        throw NonCorrisponde(description: "i byte scritti non sono quelli letti prima (dimensione o impronta diverse)")
                    }
                } else {
                    try self.scrivi(k, .intento, azione: "produci", da: da, a: nome, dim: i.dim, sha256: i.sha256,
                                    parte: parte, scarica: true)
                }
            }) { scriviPezzo in
                // `produci` vuole una funzione che può conservare (la raccolta dell'indice la tiene finché legge):
                // la si usa solo dentro questa chiamata
                try withoutActuallyEscaping(scriviPezzo) { scriviPezzo in
                    if interrompi == .aMetaFile {
                        try produci { pezzo in
                            try scriviPezzo(Array(pezzo.prefix(max(1, pezzo.count / 2))))
                            throw InterruzioneSimulata()
                        }
                        throw InterruzioneSimulata()
                    }
                    try produci(scriviPezzo)
                }
            }
            if interrompi == .dopoIlNomeFinale { throw InterruzioneSimulata() }
            prodottiInQuestoGiro += 1
            try scrivi(k, .fatto, sha256: scritto.sha256, scarica: false)
            let riletto = try recinto.impronta(percorso)
            guard riletto.sha256 == scritto.sha256, riletto.dim == scritto.dim else {
                try errore(k, "riletto, «\(nome)» non è uguale a quello scritto: il disco potrebbe avere un difetto")
                return nil
            }
            try scrivi(k, .verificato, sha256: riletto.sha256, scarica: true)
            return riletto.sha256
        } catch let i as InterruzioneSimulata {
            throw i
        } catch {
            try self.errore(k, error)
            return nil
        }
    }

    /// Verifica finale dei file della posta: ognuno si rilegge e deve avere l'impronta registrata.
    func verificaPosta() -> (scritti: ContoFileByte, daControllare: [EsitoProdottoPosta]) {
        var ok = ContoFileByte()
        var male: [EsitoProdottoPosta] = []
        let lettura = registro.lettura
        for p in prodottiPosta {
            let s = lettura.stato(.prodotto(p))
            if let e = s?.errore {
                male.append(EsitoProdottoPosta(a: p, motivo: e))
                continue
            }
            guard let v = s?.verificato else {
                male.append(EsitoProdottoPosta(a: p, motivo: (s?.tentativi ?? 0) > 0 ? "interrotto a metà: si completa rilanciando"
                                                                                     : "non ancora fatto"))
                continue
            }
            do {
                let i = try recinto.impronta(try Recinto.componenti(p))
                guard i.sha256 == v else {
                    throw NonCorrisponde(description: "riletto, il file non è quello scritto e verificato prima")
                }
                ok.aggiungi(i.dim)
            } catch {
                let motivo = "verifica finale: \(error)"
                try? errore(.prodotto(p), motivo)
                male.append(EsitoProdottoPosta(a: p, motivo: motivo))
            }
        }
        return (ok, male)
    }
}

// MARK: - in parole

/// La posta nei rapporti in parole (copia nuova e riordino sul posto).
public enum TestoPosta {
    public static func righe(_ p: RapportoPosta?) -> [String] {
        guard let p = p else { return [] }
        var t = ["", "Posta", "-----"]
        if p.caselle.isEmpty {
            t.append("  Nessuna casella di posta nel risultato: indice e allegati non sono stati fatti.")
            for c in p.caselleSaltate { t.append("  Da controllare, non letta: \(c)") }
            return t
        }
        t.append("  Caselle lette (lasciate intatte): " + p.caselle.map { "«\($0)»" }.joined(separator: ", "))
        for c in p.caselleSaltate { t.append("  Casella da controllare, non letta: «\(c)»") }
        var m = "  Messaggi: \(Testo.numero(p.messaggi))" + (p.indice.map { " nell'indice «\($0)»" } ?? "")
        var dettagli: [String] = []
        if p.dataDallaRigaFrom > 0 {
            dettagli.append(Testo.conta(p.dataDallaRigaFrom, "con la data presa dalla riga «From »", "con la data presa dalla riga «From »"))
        }
        if p.senzaData > 0 { dettagli.append(Testo.conta(p.senzaData, "senza data", "senza data")) }
        if !dettagli.isEmpty { m += " (" + Testo.elenco(dettagli) + ")" }
        t.append(m)
        if p.allegati > 0 {
            var a = "  Allegati: \(Testo.numero(p.allegati)) nei messaggi, \(Testo.conta(p.allegatiDiversi, "file", "file")) "
                + "in «\(NomiRisultato.posta)/\(NomiRisultato.allegati)» (\(Testo.byte(p.byteAllegati)))"
            if p.doppioni > 0 {
                a += "; \(Testo.conta(p.doppioni, "allegato identico a un altro scritto", "allegati identici ad altri scritti")) una volta sola"
            }
            t.append(a)
        } else {
            t.append("  Allegati: nessuno")
        }
        if p.nonEstratti > 0 {
            t.append("  Allegati che non si decodificano: \(Testo.numero(p.nonEstratti)) (i loro messaggi sono in «\(NomiPosta.daControllare)»)")
        }
        if p.piccoliSenzaNome > 0 {
            t.append("  Parti piccole senza nome non estratte: \(Testo.numero(p.piccoliSenzaNome)) "
                     + "(immagini nel testo o nelle firme, sotto i \(LettoreMbox.sogliaSenzaNome / 1024) KB; restano nella casella)")
        }
        if p.illeggibili > 0 || p.datiFuoriDaiMessaggi > 0 {
            t.append("  Messaggi illeggibili: \(Testo.numero(p.illeggibili))"
                     + (p.datiFuoriDaiMessaggi > 0 ? " (più \(Testo.conta(p.datiFuoriDaiMessaggi, "tratto", "tratti")) fuori dai messaggi)" : "")
                     + ", copiati così come sono in «\(NomiPosta.daControllare)»")
        }
        t.append("  File della posta scritti e verificati: \(Testo.conta(p.prodotti.file, "file", "file")) (\(Testo.byte(p.prodotti.byte)))")
        if !p.prodottiDaControllare.isEmpty {
            t.append("  File della posta da controllare (\(Testo.numero(p.prodottiDaControllare.count))):")
            for e in p.prodottiDaControllare.prefix(20) { t.append("    \(e.a): \(e.motivo)") }
            if p.prodottiDaControllare.count > 20 {
                t.append("    … e altri \(Testo.numero(p.prodottiDaControllare.count - 20)) (elenco completo in rapporto.json)")
            }
        }
        return t
    }

    /// Gli avvisi della posta (nessuno blocca: i messaggi illeggibili non si perdono, sono in «Da controllare.mbox»).
    public static func problemi(_ p: RapportoPosta?) -> [Problema] {
        guard let p = p else { return [] }
        var r: [Problema] = []
        if !p.caselleSaltate.isEmpty {
            r.append(Problema(gravita: .avviso, codice: "posta-casella-saltata", messaggio:
                "\(Testo.conta(p.caselleSaltate.count, "casella di posta non è", "caselle di posta non sono")) nel risultato "
                + "(da controllare): i loro messaggi non sono nell'indice.", quanti: p.caselleSaltate.count, esempi: p.caselleSaltate))
        }
        if p.illeggibili + p.datiFuoriDaiMessaggi > 0 {
            r.append(Problema(gravita: .avviso, codice: "posta-illeggibili", messaggio:
                "\(Testo.conta(p.illeggibili + p.datiFuoriDaiMessaggi, "messaggio (o pezzo di casella) non si legge", "messaggi (o pezzi di casella) non si leggono")) "
                + "del tutto: li ho copiati così come sono in «\(NomiPosta.daControllare)». Nella casella originale ci sono ancora.",
                quanti: p.illeggibili + p.datiFuoriDaiMessaggi))
        }
        if p.nonEstratti > 0 {
            r.append(Problema(gravita: .avviso, codice: "posta-allegati-non-estratti", messaggio:
                (p.nonEstratti == 1 ? "1 allegato non si decodifica: non l'ho estratto; il suo messaggio è"
                    : "\(Testo.numero(p.nonEstratti)) allegati non si decodificano: non li ho estratti; i loro messaggi sono")
                + " in «\(NomiPosta.daControllare)».", quanti: p.nonEstratti))
        }
        return r
    }
}
