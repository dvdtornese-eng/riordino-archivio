// LettoriTesto.swift
// Piccoli lettori per i file di testo che servono al riconoscimento:
// JSON di Google Foto, CSV di Apple, inizio e conteggio delle mbox di Gmail.

import Foundation

/// Quello che interessa di un JSON di Google Foto.
public struct InfoJSON: Sendable, Equatable {
    /// File di dati di una foto (ha la data di scatto, oppure titolo e visualizzazioni).
    public var sidecar = false
    /// File di dati di un album («metadati.json» / «metadata.json»).
    public var album = false
    public var titolo: String?
    public var annoScatto: Int?
    /// Istante di scatto (secondi Unix, UTC) dal campo «photoTakenTime».
    public var istanteScatto: Int64?
    public var archiviato = false
    public var cestinato = false
    /// Foto condivisa dal partner («googlePhotosOrigin.fromPartnerSharing»).
    public var partner = false

    /// Nomi noti del file di dati degli album (tabella lingue di immich-go).
    static let nomiDatiAlbum: Set<String> = ["metadata.json", "metadati.json", "métadonnées.json", "metadaten.json"]

    public static func leggi(_ byte: [UInt8], nomeFile: String) -> InfoJSON? {
        // prima i byte così come sono; se non vanno, di nuovo con i byte che non sono UTF-8 valido sostituiti da «�»
        // (succede con titoli scritti in un'altra codifica): un JSON rotto resta rotto e dà nil
        guard let d = oggetto(byte) ?? oggettoTollerante(byte) else { return nil }
        var info = InfoJSON()
        info.titolo = d["title"] as? String
        let scatto = d["photoTakenTime"] as? [String: Any]
        info.sidecar = scatto != nil || (d["title"] != nil && d["imageViews"] != nil)
        info.album = !info.sidecar && (d["albumData"] != nil
            || (d["title"] != nil && nomiDatiAlbum.contains(Percorsi.nfc(nomeFile).lowercased())))
        // limiti larghi (circa dall'anno -1200 al 5100): fuori da lì il numero non è una data e non si converte.
        // Lo 0 (1° gennaio 1970 a mezzanotte, UTC) è il segno di una data che manca, non una data di scatto: senza
        // data, così la foto non finisce nel 1970 (il Pianificatore scartava già l'istante 0).
        if let ts = scatto?["timestamp"], let secondi = Double("\(ts)"), secondi.isFinite, secondi != 0, abs(secondi) < 1e11 {
            info.annoScatto = anno(secondi)
            info.istanteScatto = Int64(secondi.rounded(.down))
        }
        if let origine = d["googlePhotosOrigin"] as? [String: Any], origine["fromPartnerSharing"] != nil {
            info.partner = true
        }
        info.archiviato = vero(d["archived"])
        info.cestinato = vero(d["trashed"])
        return info
    }

    /// L'oggetto JSON del file, se il file è un oggetto JSON valido.
    static func oggetto(_ byte: [UInt8]) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: Data(byte))) as? [String: Any]
    }

    /// Seconda prova: i byte che non sono UTF-8 valido diventano «�» e un BOM all'inizio si toglie.
    static func oggettoTollerante(_ byte: [UInt8]) -> [String: Any]? {
        var testo = String(decoding: byte, as: UTF8.self)
        if testo.hasPrefix("\u{FEFF}") { testo.removeFirst() }
        return oggetto(Array(testo.utf8))
    }

    static func vero(_ v: Any?) -> Bool {
        if let b = v as? Bool { return b }
        if let n = v as? NSNumber { return n.boolValue }
        return false
    }

    /// Anno (UTC) di un istante Unix.
    static func anno(_ secondi: Double) -> Int {
        var calendario = Calendar(identifier: .gregorian)
        calendario.timeZone = TimeZone(identifier: "UTC")!
        return calendario.component(.year, from: Date(timeIntervalSince1970: secondi))
    }
}

/// CSV semplice (RFC 4180): virgole, virgolette, «""» dentro le virgolette, fine riga LF o CRLF.
public enum LettoreCSV {
    public static func righe(_ byte: [UInt8]) -> [[String]] {
        var testo = String(decoding: byte, as: UTF8.self)
        if testo.hasPrefix("\u{FEFF}") { testo.removeFirst() }
        var righe: [[String]] = []
        var riga: [String] = []
        var campo = String.UnicodeScalarView()
        var traVirgolette = false
        var dopoVirgoletta = false
        var scalari = testo.unicodeScalars.makeIterator()
        var prossimo = scalari.next()
        func chiudiCampo() { riga.append(String(campo)); campo = String.UnicodeScalarView() }
        func chiudiRiga() {
            chiudiCampo()
            if !(riga.count == 1 && riga[0].isEmpty) { righe.append(riga) }
            riga = []
        }
        while let c = prossimo {
            prossimo = scalari.next()
            if traVirgolette {
                if c == "\"" {
                    if prossimo == "\"" { campo.append("\""); prossimo = scalari.next() } else { traVirgolette = false; dopoVirgoletta = true }
                } else {
                    campo.append(c)
                }
                continue
            }
            switch c {
            case "\"" where campo.isEmpty && !dopoVirgoletta: traVirgolette = true
            case ",": chiudiCampo(); dopoVirgoletta = false
            case "\r": break
            case "\n": chiudiRiga(); dopoVirgoletta = false
            default: campo.append(c)
            }
        }
        if !campo.isEmpty || !riga.isEmpty { chiudiRiga() }
        return righe
    }

    /// Le 8 colonne di «Photo Details.csv» (ricerca-icloud-e-sicurezza.md § A1).
    public static let colonneDettagli = ["imgName", "fileChecksum", "favorite", "hidden", "deleted",
                                         "originalCreationDate", "viewCount", "importDate"]
    /// Intestazioni possibili degli elenchi degli album e dei ricordi.
    public static let colonneAlbum: Set<String> = ["imgName", "imageName", "Images"]

    /// Le colonne di «Photo Details.csv» per nome (nome → posizione), se l'intestazione ha esattamente le 8 colonne
    /// di Apple, ognuna una volta sola, IN QUALUNQUE ORDINE: l'ordine visto è quello di `colonneDettagli`, ma non
    /// ci si conta [DA VERIFICARE] (le righe si leggono sempre per nome di colonna). nil per ogni altra intestazione.
    public static func colonneDiDettagli(_ intestazione: [String]) -> [String: Int]? {
        let nomi = intestazione.map { $0.trimmingCharacters(in: .whitespaces) }
        guard nomi.count == colonneDettagli.count, Set(nomi) == Set(colonneDettagli) else { return nil }
        var r: [String: Int] = [:]
        for (i, n) in nomi.enumerated() { r[n] = i }
        return r
    }

    /// «yes» nelle colonne favorite, hidden e deleted (visto: «yes»/«no»; per prudenza anche «true» e «1»).
    public static func si(_ valore: String) -> Bool {
        ["yes", "true", "1"].contains(valore.trimmingCharacters(in: .whitespaces).lowercased())
    }

    /// Anno da una data di Apple come «Saturday June 4,2022 12:11 PM GMT» (prima `DataApple`, poi l'anno dopo la virgola).
    public static func annoApple(_ s: String) -> Int? {
        if let d = DataApple.leggi(s) { return d.giorno.anno }
        guard let virgola = s.firstIndex(of: ",") else { return nil }
        let dopo = s[s.index(after: virgola)...].drop(while: { $0 == " " })
        let cifre = dopo.prefix(while: { $0.isASCII && $0.isNumber })
        guard cifre.count == 4, let a = Int(cifre) else { return nil }
        return a
    }
}

/// Conta i messaggi di una mbox leggendola a pezzi (senza caricarla tutta in memoria).
/// Un messaggio comincia con una riga «From <mittente> <data … anno>».
/// [DA VERIFICARE] su un export vero: variante mboxo/mboxrd e righe «From » nei testi.
public struct ContatorePosta: Sendable {
    public private(set) var messaggi = 0
    public private(set) var annoDa: Int?
    public private(set) var annoA: Int?
    public private(set) var etichette = Set<String>()
    public private(set) var conIntestazioniGmail = false

    private var resto: [UInt8] = []
    /// L'anno di una riga «From » con la data, in attesa della riga dopo: apre un messaggio solo se quella sembra
    /// un'intestazione (la stessa regola del LettoreMbox del passo 7, così l'analisi e la copia contano uguale).
    private var sospesa: Int?
    private var inIntestazioni = false
    private var inEtichette = false
    private var valoreEtichette = ""

    public init() {}

    public mutating func aggiungi(_ pezzo: [UInt8]) {
        var inizio = 0
        for i in pezzo.indices where pezzo[i] == 0x0A {
            if resto.isEmpty {
                riga(pezzo[inizio..<i])
            } else {
                resto.append(contentsOf: pezzo[inizio..<i])
                riga(resto[...])
                resto.removeAll(keepingCapacity: true)
            }
            inizio = i + 1
        }
        if inizio < pezzo.count {
            resto.append(contentsOf: pezzo[inizio...])
            if resto.count > 1_000_000 { resto.removeAll() }   // riga enorme: non è un'intestazione
        }
    }

    public mutating func fine() {
        if !resto.isEmpty { riga(resto[...]); resto.removeAll() }
        chiudiEtichette()
    }

    /// Le prime righe sono quelle di una mbox di Gmail?
    public static func eGmail(_ inizio: [UInt8]) -> Bool {
        var c = ContatorePosta()
        c.aggiungi(inizio)
        c.fine()
        return c.messaggi > 0 && c.conIntestazioniGmail
    }

    private mutating func riga(_ r: ArraySlice<UInt8>) {
        var r = r
        if r.last == 0x0D { r = r.dropLast() }
        if let anno = sospesa {
            sospesa = nil
            if SeparatoreMbox.sembraIntestazione(r) {
                chiudiEtichette()
                messaggi += 1
                annoDa = min(annoDa ?? anno, anno)
                annoA = max(annoA ?? anno, anno)
                inIntestazioni = true
            }
        }
        if let anno = Self.annoRigaFrom(r) {
            sospesa = anno
            return
        }
        guard inIntestazioni else { return }
        if r.isEmpty {
            chiudiEtichette()
            inIntestazioni = false
            return
        }
        if r.first == 0x20 || r.first == 0x09 {   // continuazione dell'intestazione precedente
            // la riga ripiegata si riattacca così com'è (RFC 5322: lo spazio iniziale resta)
            if inEtichette { valoreEtichette += String(decoding: r, as: UTF8.self) }
            return
        }
        chiudiEtichette()
        guard let duePunti = r.firstIndex(of: 0x3A) else { return }
        let nome = String(decoding: r[r.startIndex..<duePunti], as: UTF8.self).lowercased()
        if nome == "x-gmail-labels" {
            conIntestazioniGmail = true
            inEtichette = true
            valoreEtichette = String(decoding: r[(duePunti + 1)...], as: UTF8.self)
        } else if nome == "x-gm-thrid" {
            conIntestazioniGmail = true
        }
    }

    private mutating func chiudiEtichette() {
        guard inEtichette else { return }
        inEtichette = false
        for e in Self.dividiEtichette(valoreEtichette) { etichette.insert(e) }
        valoreEtichette = ""
    }

    /// «Posta in arrivo,Importante, "Lavoro, 2019"» → le tre etichette.
    /// Le virgole tra virgolette fanno parte del nome; gli spazi ai lati si tolgono.
    static func dividiEtichette(_ valore: String) -> [String] {
        var risultato: [String] = []
        var campo = ""
        var traVirgolette = false
        for c in valore {
            if c == "\"" { traVirgolette.toggle(); continue }
            if c == "," && !traVirgolette { risultato.append(campo); campo = ""; continue }
            campo.append(c)
        }
        risultato.append(campo)
        return risultato.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    /// «From 123@xxx Sat May 04 10:00:00 +0000 2019» → 2019. nil se la riga non apre un messaggio.
    /// L'anno di una riga «From mittente data» (DatePosta.rigaFrom: la data alla maniera di asctime), nel tempo
    /// universale; nil se la riga non è un separatore possibile.
    static func annoRigaFrom(_ r: ArraySlice<UInt8>) -> Int? {
        guard let i = DatePosta.rigaFrom(r) else { return nil }
        return DatePosta.civile(i.secondi).anno
    }
}
