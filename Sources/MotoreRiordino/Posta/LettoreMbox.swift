// LettoreMbox.swift
// Il LETTORE delle caselle di posta (mbox) del passo 7, sempre a pezzi: una mbox di decine di GB non si carica mai.
// Riceve i byte del file come arrivano dal disco e consegna un messaggio alla volta (MessaggioLetto) con:
// intestazioni che servono all'indice, data, allegati trovati (dove stanno nel file, codifica, dimensione e impronta
// SHA-256 dei byte decodificati), e il perché se il messaggio non si legge.
//
// Separazione dei messaggi: una riga «From …» con la data (DatePosta.rigaFrom) SEGUITA da una riga che sembra
// un'intestazione. Il messaggio va dalla sua riga «From » alla riga «From » del successivo (o alla fine del file):
// `inizio` e `fine` sono posizioni in byte nel file, per l'indice e per copiare i messaggi illeggibili.
//
// MIME (RFC 2045/2046): le parti multipart si seguono anche annidate, con i loro confini; un confine di una parte più
// esterna chiude quelle interne rimaste aperte. Per ogni parte «foglia» si decide se è un allegato:
//   - con Content-Disposition «attachment», oppure con un nome (filename / name): sempre;
//   - un messaggio inoltrato (message/rfc822): sempre, come file .eml (non si entra dentro);
//   - testo senza nome (text/plain, text/html…): è il corpo del messaggio, non si estrae;
//   - [PROPOSTA] altre parti senza nome e non «attachment» (immagini nel testo, loghi delle firme): si estraggono solo
//     da 10 KB in su (`sogliaSenzaNome`); le più piccole si contano e si segnalano nella colonna «Note».
// Durante la lettura un allegato si decodifica solo per contarne i byte e calcolarne l'impronta: non resta in memoria.
// L'estrazione vera rilegge solo il suo tratto (EstrazioneAllegato), con le stesse regole: stessi byte.
//
// Un messaggio è ILLEGGIBILE (va copiato in «Da controllare.mbox», mai scartato) se le intestazioni non finiscono
// (manca la riga vuota prima del file successivo) o se un allegato non si decodifica (base64 rotto). I byte prima
// del primo messaggio (se non sono solo righe vuote) si trattano allo stesso modo.

import Foundation

/// Un allegato trovato leggendo un messaggio.
struct AllegatoTrovato: Codable, Sendable, Equatable {
    /// Numero della casella (mbox) nell'elenco della posta.
    let mbox: Int
    /// Tratto del file con il contenuto codificato: da `inizio` (compreso) a `fine` (escluso).
    let inizio: UInt64
    let fine: UInt64
    let codifica: CodificaParte
    /// Byte una volta decodificato e la sua impronta.
    let dim: UInt64
    let sha256: String
    /// Il nome scritto nel messaggio (decodificato), o uno dato dal programma («allegato.pdf»).
    let nome: String
    let nomeDato: Bool
    /// Il tipo MIME, minuscolo.
    let tipo: String
}

/// Un messaggio letto dalla mbox (solo quello che serve all'indice).
struct MessaggioLetto {
    let mbox: Int
    /// Posizione della sua riga «From » nel file, e fine (esclusa): inizio del messaggio dopo o fine del file.
    let inizio: UInt64
    var fine: UInt64 = 0
    var dataFrom: IstantePosta?
    var data: IstantePosta?
    var da = TestoLetto(testo: "")
    var a = TestoLetto(testo: "")
    var cc = TestoLetto(testo: "")
    var oggetto = TestoLetto(testo: "")
    var etichette: [String] = []
    var messaggioID = ""
    var conversazione = ""
    var allegati: [AllegatoTrovato] = []
    /// Allegati che non si decodificano: nome e motivo.
    var rotti: [String] = []
    /// Parti senza nome sotto la soglia, non estratte.
    var piccoli = 0
    /// Perché il messaggio non si legge (nil: si legge).
    var illeggibile: String?
    var note: [String] = []
}

/// Le intestazioni di un messaggio o di una parte: si tengono solo quelle che servono, ciascuna fino a 64 KB.
struct IntestazioniRaccolte {
    static let massimo = 64 * 1024
    static let delMessaggio: Set<String> = ["from", "to", "cc", "subject", "date", "message-id", "x-gmail-labels",
                                           "x-gm-thrid", "content-type", "content-transfer-encoding", "content-disposition"]
    static let dellaParte: Set<String> = ["content-type", "content-transfer-encoding", "content-disposition"]
    /// Quelle che, ripetute, si uniscono (più righe «To:»).
    static let ripetibili: Set<String> = ["to", "cc"]

    let utili: Set<String>
    var valori: [String: [UInt8]] = [:]
    private var corrente: String?
    var troncate = false
    var righe = 0

    init(_ utili: Set<String>) {
        self.utili = utili
    }

    mutating func riga(_ r: Riga) {
        righe += 1
        let c = r.contenuto
        if !r.primoPezzo || c.first == 0x20 || c.first == 0x09 {
            // continuazione (riga ripiegata, o pezzo di una riga lunghissima): si riattacca così com'è
            if let n = corrente { aggiungi(n, c) }
            return
        }
        corrente = nil
        guard let duePunti = c.firstIndex(of: 0x3A) else { return }
        let nome = String(decoding: c[c.startIndex..<duePunti], as: UTF8.self).trimmingCharacters(in: .whitespaces).lowercased()
        guard utili.contains(nome) else { return }
        if let vecchio = valori[nome] {
            guard Self.ripetibili.contains(nome) else { return }   // le altre: vale la prima
            if !vecchio.isEmpty { valori[nome] = vecchio + Array(", ".utf8) }
        } else {
            valori[nome] = []
        }
        corrente = nome
        aggiungi(nome, c[(duePunti + 1)...])
    }

    private mutating func aggiungi(_ nome: String, _ byte: ArraySlice<UInt8>) {
        let attuale = valori[nome]?.count ?? 0
        guard attuale < Self.massimo else { troncate = true; return }
        let presi = byte.prefix(Self.massimo - attuale)
        if presi.count < byte.count { troncate = true }
        valori[nome, default: []].append(contentsOf: presi)
    }

    /// Il valore senza spazi ai lati (byte grezzi).
    func grezzo(_ nome: String) -> [UInt8]? {
        guard let v = valori[nome] else { return nil }
        var a = v.startIndex, b = v.endIndex
        while a < b, v[a] == 0x20 || v[a] == 0x09 { a += 1 }
        while b > a, v[b - 1] == 0x20 || v[b - 1] == 0x09 { b -= 1 }
        return Array(v[a..<b])
    }

    /// Il valore decodificato (RFC 2047), con gli spazi ripetuti ridotti a uno.
    func testo(_ nome: String) -> TestoLetto? {
        guard let g = grezzo(nome) else { return nil }
        var t = ParoleCodificate.decodifica(g)
        t.testo = t.testo.split(whereSeparator: { $0 == " " || $0 == "\t" }).joined(separator: " ")
        return t
    }
}

enum SeparatoreMbox {
    /// La riga sembra un'intestazione: «Nome: …» (nome fatto di caratteri stampabili, senza spazi né «:»).
    static func sembraIntestazione(_ c: ArraySlice<UInt8>) -> Bool {
        var i = c.startIndex
        while i < c.endIndex, c[i] > 0x20, c[i] < 0x7F, c[i] != 0x3A { i += 1 }
        guard i > c.startIndex else { return false }
        while i < c.endIndex, c[i] == 0x20 || c[i] == 0x09 { i += 1 }   // forma vecchia: spazi prima dei due punti
        return i < c.endIndex && c[i] == 0x3A
    }
}

/// La lettura di UNA mbox, a pezzi.
final class LettoreMbox {
    /// [PROPOSTA] Parti senza nome e non «attachment» più piccole di così non si estraggono (immagini delle firme).
    static let sogliaSenzaNome: UInt64 = 10 * 1024

    let mbox: Int
    private let consegna: (MessaggioLetto) throws -> Void
    private let divisore = DivisoreRighe()
    /// Una riga «From » con la data: apre un messaggio solo se la riga dopo è un'intestazione.
    private var sospesa: (byte: [UInt8], fine: FineRiga, inizio: UInt64, data: IstantePosta)?
    private var messaggio: MessaggioInCorso?
    /// Byte prima del primo messaggio che non sono righe vuote: da `inizioPreambolo` al primo messaggio.
    private var preambolo = false
    private(set) var tratti: [(inizio: UInt64, fine: UInt64, motivo: String)] = []
    private var impronta = SHA256()
    private(set) var messaggi = 0
    /// Il massimo di byte tenuti in memoria per una riga (prove sulla memoria).
    var massimoTrattenuto: Int { divisore.massimoTrattenuto }

    init(mbox: Int, consegna: @escaping (MessaggioLetto) throws -> Void) {
        self.mbox = mbox
        self.consegna = consegna
    }

    func aggiungi(_ pezzo: [UInt8]) throws {
        impronta.aggiungi(pezzo)
        try divisore.aggiungi(pezzo) { try riga($0) }
    }

    /// Fine del file: chiude l'ultimo messaggio. Restituisce l'impronta SHA-256 di tutti i byte letti.
    func fine() throws -> String {
        try divisore.fine { try riga($0) }
        if let s = sospesa {
            sospesa = nil
            try normale(Riga(contenuto: s.byte[...], fine: s.fine, inizio: s.inizio, primoPezzo: true, ultimoPezzo: true))
        }
        try chiudi(a: divisore.posizione)
        if preambolo && messaggi == 0 {
            tratti.append((0, divisore.posizione, "il file non contiene messaggi riconoscibili"))
        }
        return SHA256.esadecimale(impronta: impronta.fine())
    }

    private func riga(_ r: Riga) throws {
        if let s = sospesa {
            sospesa = nil
            if r.primoPezzo && SeparatoreMbox.sembraIntestazione(r.contenuto) {
                try chiudi(a: s.inizio)
                if preambolo && messaggi == 0 {
                    tratti.append((0, s.inizio, "dati prima del primo messaggio"))
                }
                messaggi += 1
                messaggio = MessaggioInCorso(mbox: mbox, inizio: s.inizio, dataFrom: s.data)
            } else {
                try normale(Riga(contenuto: s.byte[...], fine: s.fine, inizio: s.inizio, primoPezzo: true, ultimoPezzo: true))
            }
        }
        if r.primoPezzo && r.ultimoPezzo, let d = DatePosta.rigaFrom(r.contenuto) {
            sospesa = (Array(r.contenuto), r.fine, r.inizio, d)
            return
        }
        try normale(r)
    }

    private func normale(_ r: Riga) throws {
        guard let m = messaggio else {
            if !r.contenuto.allSatisfy({ $0 == 0x20 || $0 == 0x09 || $0 == 0x0D }) { preambolo = true }
            return
        }
        m.riga(r)
    }

    private func chiudi(a fine: UInt64) throws {
        guard let m = messaggio else { return }
        messaggio = nil
        let letto = m.chiudi(a: fine)
        if let motivo = letto.illeggibile { tratti.append((letto.inizio, fine, motivo)) }
        try consegna(letto)
    }
}

/// Un messaggio mentre lo si legge: la macchina MIME.
final class MessaggioInCorso {
    private enum Fase {
        case intestazioni
        case intestazioniParte
        /// Prima del primo confine (preambolo) o dopo la chiusura (epilogo) di un multipart: si salta.
        case fuori
        case corpo
    }

    private struct Parte {
        var corpo: CorpoParte?
        var inizio: UInt64?
        var nome: String
        var nomeDato: Bool
        var conNome: Bool
        var allegatoDichiarato: Bool
        var messaggio: Bool
        var tipo: String
        var impronta = SHA256()
        var dim: UInt64 = 0
        var uscita: [UInt8] = []
    }

    private var letto: MessaggioLetto
    private var fase = Fase.intestazioni
    private var intestazioni = IntestazioniRaccolte(IntestazioniRaccolte.delMessaggio)
    private var intestazioniParte = IntestazioniRaccolte(IntestazioniRaccolte.dellaParte)
    /// I confini dei multipart aperti, già con «--» davanti.
    private var confini: [[UInt8]] = []
    private var parte: Parte?
    private var strutturaIncompleta = false

    init(mbox: Int, inizio: UInt64, dataFrom: IstantePosta) {
        letto = MessaggioLetto(mbox: mbox, inizio: inizio, dataFrom: dataFrom)
    }

    func riga(_ r: Riga) {
        switch fase {
        case .intestazioni:
            if r.primoPezzo && r.ultimoPezzo && r.contenuto.isEmpty {
                apriCorpo(intestazioni, primo: true)
            } else {
                intestazioni.riga(r)
            }
        case .intestazioniParte:
            if let (d, chiusura) = confine(r) {
                // una parte con le intestazioni e niente corpo
                passaConfine(d, chiusura, r.inizio)
            } else if r.primoPezzo && r.ultimoPezzo && r.contenuto.isEmpty {
                apriCorpo(intestazioniParte, primo: false)
            } else {
                intestazioniParte.riga(r)
            }
        case .fuori:
            if let (d, chiusura) = confine(r) { passaConfine(d, chiusura, r.inizio) }
        case .corpo:
            if let (d, chiusura) = confine(r) {
                passaConfine(d, chiusura, r.inizio)
            } else if parte?.corpo != nil {
                aggiungiAllaParte(r)
            }
        }
    }

    /// La riga è un confine di uno dei multipart aperti? (livello, chiusura «--confine--»)
    private func confine(_ r: Riga) -> (Int, Bool)? {
        guard !confini.isEmpty, r.primoPezzo, r.contenuto.count >= 3, r.contenuto.first == 0x2D,
              r.contenuto[r.contenuto.startIndex + 1] == 0x2D else { return nil }
        for d in stride(from: confini.count - 1, through: 0, by: -1) {
            let b = confini[d]
            guard r.contenuto.count >= b.count, r.contenuto.prefix(b.count).elementsEqual(b) else { continue }
            var resto = r.contenuto.dropFirst(b.count)
            var chiusura = false
            if resto.count >= 2, resto[resto.startIndex] == 0x2D, resto[resto.startIndex + 1] == 0x2D {
                chiusura = true
                resto = resto.dropFirst(2)
            }
            // dopo il confine solo spazi (RFC 2046: «transport padding»)
            if resto.allSatisfy({ $0 == 0x20 || $0 == 0x09 }) { return (d, chiusura) }
        }
        return nil
    }

    private func passaConfine(_ d: Int, _ chiusura: Bool, _ posizione: UInt64) {
        chiudiParte(a: posizione)
        if confini.count - 1 > d {
            confini.removeLast(confini.count - 1 - d)
            strutturaIncompleta = true
        }
        if chiusura {
            confini.removeLast()
            fase = .fuori
        } else {
            fase = .intestazioniParte
            intestazioniParte = IntestazioniRaccolte(IntestazioniRaccolte.dellaParte)
        }
    }

    private func apriCorpo(_ i: IntestazioniRaccolte, primo: Bool) {
        if i.troncate { nota("intestazioni molto lunghe, accorciate nell'indice") }
        let ct = ValoreConParametri(i.grezzo("content-type") ?? [])
        var tipo = ct.valore.isEmpty || !ct.valore.contains("/") ? "text/plain" : ct.valore
        if tipo.hasPrefix("multipart/") {
            if let b = ct.parametri["boundary"], !b.isEmpty {
                confini.append([0x2D, 0x2D] + b)
                fase = .fuori
                return
            }
            nota("una parte «multipart» non dice il suo confine: letta come testo")
            tipo = "text/plain"
        }
        let cd = i.grezzo("content-disposition").map(ValoreConParametri.init)
        var nomeLetto = cd?.testo("filename")
        if nomeLetto?.testo.isEmpty ?? true { nomeLetto = ct.testo("name") }
        if let n = nomeLetto { for x in n.note { nota(x) } }
        let nome = (nomeLetto?.testo ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let dichiarato = cd?.valore == "attachment"
        let eMessaggio = tipo == "message/rfc822" || tipo == "message/global"
        let eTesto = tipo.hasPrefix("text/")
        let candidato = dichiarato || !nome.isEmpty || eMessaggio || !eTesto
        let (codifica, sconosciuta) = CodificaParte.di(i.testo("content-transfer-encoding")?.testo)
        if candidato && sconosciuta {
            nota("codifica «\(i.testo("content-transfer-encoding")?.testo ?? "")» sconosciuta: allegato salvato così com'è")
        }
        let dato = nome.isEmpty ? Self.nomeDato(tipo) : nome
        parte = Parte(corpo: candidato ? CorpoParte(codifica) : nil, inizio: nil, nome: dato, nomeDato: nome.isEmpty,
                      conNome: !nome.isEmpty, allegatoDichiarato: dichiarato, messaggio: eMessaggio, tipo: tipo)
        fase = .corpo
        _ = primo
    }

    /// Il nome di un allegato che non ne ha uno: «allegato» con l'estensione del tipo.
    static func nomeDato(_ tipo: String) -> String {
        let estensioni: [String: String] = [
            "image/jpeg": "jpg", "image/jpg": "jpg", "image/png": "png", "image/gif": "gif", "image/heic": "heic",
            "image/webp": "webp", "image/bmp": "bmp", "image/tiff": "tif", "application/pdf": "pdf", "text/plain": "txt",
            "text/html": "html", "text/calendar": "ics", "text/csv": "csv", "application/zip": "zip",
            "message/rfc822": "eml", "message/global": "eml", "audio/mpeg": "mp3", "video/mp4": "mp4",
            "application/msword": "doc", "application/vnd.ms-excel": "xls",
            "application/vnd.openxmlformats-officedocument.wordprocessingml.document": "docx",
            "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet": "xlsx",
        ]
        let base = tipo.hasPrefix("message/") ? "messaggio inoltrato" : "allegato"
        return base + "." + (estensioni[tipo] ?? "bin")
    }

    private func aggiungiAllaParte(_ r: Riga) {
        guard var p = parte, p.corpo != nil else { return }
        parte = nil   // niente copie del buffer mentre lo si riempie
        if p.inizio == nil { p.inizio = r.inizio }
        p.corpo!.riga(r, &p.uscita)
        if p.uscita.count >= 256 * 1024 {
            p.impronta.aggiungi(p.uscita)
            p.dim += UInt64(p.uscita.count)
            p.uscita.removeAll(keepingCapacity: true)
        }
        parte = p
    }

    private func chiudiParte(a fine: UInt64) {
        guard fase == .corpo, var p = parte else { parte = nil; return }
        parte = nil
        guard var corpo = p.corpo else { return }
        corpo.fine(&p.uscita)
        p.impronta.aggiungi(p.uscita)
        p.dim += UInt64(p.uscita.count)
        p.uscita = []
        if corpo.decodifica.protezioniTolte > 0 {
            nota("righe «>From » riportate a «From » in un allegato (variante della mbox da verificare)")
        }
        if let e = corpo.decodifica.errore {
            letto.rotti.append("«\(p.nome)»: \(e)")
            if letto.illeggibile == nil { letto.illeggibile = "allegato «\(p.nome)» non decodificabile: \(e)" }
            return
        }
        if !p.conNome && !p.allegatoDichiarato && !p.messaggio && p.dim < LettoreMbox.sogliaSenzaNome {
            letto.piccoli += 1
            return
        }
        let inizio = p.inizio ?? fine
        letto.allegati.append(AllegatoTrovato(mbox: letto.mbox, inizio: inizio, fine: max(inizio, fine),
                                              codifica: corpo.decodifica.codifica, dim: p.dim,
                                              sha256: SHA256.esadecimale(impronta: p.impronta.fine()), nome: p.nome,
                                              nomeDato: p.nomeDato, tipo: p.tipo))
    }

    private func nota(_ s: String) {
        if !letto.note.contains(s) { letto.note.append(s) }
    }

    /// Fine del messaggio (inizio del successivo o fine del file).
    func chiudi(a fine: UInt64) -> MessaggioLetto {
        switch fase {
        case .intestazioni:
            letto.illeggibile = "le intestazioni non finiscono (manca la riga vuota prima del messaggio dopo)"
        case .intestazioniParte:
            strutturaIncompleta = true
        case .corpo:
            chiudiParte(a: fine)
        case .fuori:
            break
        }
        if !confini.isEmpty || strutturaIncompleta { nota("struttura MIME incompleta (manca un confine)") }
        letto.fine = fine
        let i = intestazioni
        letto.da = i.testo("from") ?? TestoLetto(testo: "")
        letto.a = i.testo("to") ?? TestoLetto(testo: "")
        letto.cc = i.testo("cc") ?? TestoLetto(testo: "")
        letto.oggetto = i.testo("subject") ?? TestoLetto(testo: "")
        letto.messaggioID = i.testo("message-id")?.testo ?? ""
        letto.conversazione = i.testo("x-gm-thrid")?.testo ?? ""
        if let e = i.testo("x-gmail-labels") {
            letto.etichette = ContatorePosta.dividiEtichette(e.testo)
            for x in e.note { nota(x) }
        }
        for t in [letto.da, letto.a, letto.cc, letto.oggetto] { for x in t.note { nota(x) } }
        if let d = i.testo("date") {
            if let istante = DatePosta.intestazione(d.testo) {
                letto.data = istante
                if istante.senzaFuso { nota("la data non dice il fuso orario: letta come UTC") }
            } else {
                letto.data = letto.dataFrom
                nota("data «\(d.testo.prefix(60))» non leggibile: presa dalla riga «From »")
            }
        } else {
            letto.data = letto.dataFrom
            if letto.data != nil { nota("manca l'intestazione Date: data presa dalla riga «From »") }
        }
        return letto
    }
}

/// L'estrazione di UN allegato: rilegge solo il suo tratto della mbox e lo decodifica come nella lettura.
struct EstrazioneAllegato {
    private let divisore: DivisoreRighe
    private var corpo: CorpoParte
    private var uscita: [UInt8] = []

    init(_ a: AllegatoTrovato) {
        divisore = DivisoreRighe(inizio: a.inizio)
        corpo = CorpoParte(a.codifica)
    }

    var errore: String? { corpo.decodifica.errore }

    /// Un pezzo del tratto: i byte decodificati vanno a `scrivi`.
    mutating func aggiungi(_ pezzo: [UInt8], _ scrivi: ([UInt8]) throws -> Void) throws {
        var c = corpo
        var u = uscita
        try divisore.aggiungi(pezzo) { r in c.riga(r, &u) }
        corpo = c
        uscita = []
        if !u.isEmpty { try scrivi(u) }
    }

    mutating func fine(_ scrivi: ([UInt8]) throws -> Void) throws {
        var c = corpo
        var u: [UInt8] = []
        try divisore.fine { r in c.riga(r, &u) }
        c.fine(&u)
        corpo = c
        if !u.isEmpty { try scrivi(u) }
    }
}
