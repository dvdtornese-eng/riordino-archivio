// Regole.swift
// Le regole del Pianificatore che non dipendono dai file: opzioni, nomi delle cartelle del risultato,
// date scritte nei nomi dei file, nomi sicuri sul disco e nomi doppi.

import Foundation

// MARK: - opzioni

/// Come si dividono le foto per data (spec § 8.1).
public enum SchemaFoto: String, Codable, Sendable, CaseIterable {
    /// Foto/AAAA/
    case anno
    /// Foto/AAAA/AAAA-MM/ (predefinito)
    case annoMese = "anno-mese"
    /// Foto/AAAA/AAAA-MM-GG/
    case annoMeseGiorno = "anno-mese-giorno"

    /// Le cartelle per un giorno.
    func cartelle(_ g: Giorno) -> [String] {
        let anno = String(format: "%04d", g.anno)
        let mese = String(format: "%04d-%02d", g.anno, g.mese)
        switch self {
        case .anno: return [anno]
        case .annoMese: return [anno, mese]
        case .annoMeseGiorno: return [anno, g.testo]
        }
    }

    /// Le cartelle per una foto di cui si sa solo l'anno: Foto/2019/Senza mese/ (Foto/2019/ se si divide solo per anno).
    func cartelle(soloAnno a: Int) -> [String] {
        let anno = String(format: "%04d", a)
        return self == .anno ? [anno] : [anno, NomiRisultato.senzaMese]
    }
}

/// Una regola della vista «Documenti/Per contesto/»: se il nome del file o di una sua cartella contiene
/// una delle parole (intere), il documento compare anche in quella cartella (spec § 8.4).
public struct RegolaContesto: Codable, Sendable, Equatable {
    public let cartella: String
    public let parole: [String]

    public init(cartella: String, parole: [String]) {
        self.cartella = cartella
        self.parole = parole
    }

    /// [PROPOSTA] parole di partenza (spec § 8.4: «fattura, 730, contratto, bolletta…»), modificabili.
    public static let predefinite: [RegolaContesto] = [
        RegolaContesto(cartella: "Fatture", parole: ["fattura", "fatture"]),
        RegolaContesto(cartella: "Contratti", parole: ["contratto", "contratti"]),
        RegolaContesto(cartella: "Bollette", parole: ["bolletta", "bollette"]),
        RegolaContesto(cartella: "730", parole: ["730"]),
    ]
}

public struct OpzioniPiano: Sendable {
    public var schemaFoto: SchemaFoto = .annoMese
    /// Fuso orario delle cartelle per data. La spec propone l'ora locale del Mac (§ 8.1 [PROPOSTA]);
    /// le date dei JSON di Google e quelle di «Photo Details.csv» di Apple sono in UTC e si convertono in questo fuso.
    public var fusoOrario: TimeZone = .current
    /// Sostituisce i caratteri vietati su exFAT, FAT e NTFS. nil = lo decide il tipo del volume di destinazione.
    public var nomiCompatibili: Bool?
    /// Cartella dove andrà il risultato: si legge soltanto (spazio libero, se è vuota, stesso volume).
    public var destinazione: URL?
    public var regoleContesto: [RegolaContesto] = RegolaContesto.predefinite
    public var analisi = OpzioniAnalisi()
    /// Solo per i conti dello spazio (passo 3): non si leggono i contenuti, né per cercare i doppioni né per la data
    /// scritta dentro le foto, così il calcolo resta veloce anche con decine di GB. Lo spazio stimato è più alto del
    /// vero (i doppioni contano due volte): il piano finale, quello che si esegue, legge tutto quello che serve.
    public var soloStima = false
    /// Solo per la finestra (passo 5): avanzamento della lettura dei doppioni e richiesta di fermarsi.
    public var controllo: ControlloPiano?

    public init() {}
}

extension OpzioniPiano {
    /// Prende le opzioni con cui un riordino è cominciato (`.riordino/esecuzione.json`): per riprenderlo il piano deve
    /// venire uguale, qualunque cosa sia scelta in quel momento nella finestra o al terminale.
    public mutating func usa(_ r: OpzioniRegistrate) {
        schemaFoto = r.schemaFoto
        if let f = TimeZone(identifier: r.fusoOrario) { fusoOrario = f }
        nomiCompatibili = r.nomiCompatibili
        regoleContesto = r.regoleContesto
        analisi.tipoForzato = r.tipo
    }
}

// MARK: - nomi delle cartelle del risultato

/// Nomi delle cartelle che il programma crea nel risultato (spec § 1 e § 8). Sono scelte nostre, non nomi
/// di Google o di Apple: stanno tutti qui, così si cambiano in un posto solo.
public enum NomiRisultato {
    public static let foto = "Foto"
    public static let posta = "Posta"
    public static let drive = "Drive"
    public static let documenti = "Documenti"
    public static let altro = "Altro"
    /// File che il programma non sa dove mettere (spec § 11.1, destino «da controllare»).
    public static let daControllare = "Da controllare"
    /// Foto e video senza nessuna data (spec § 7.3: «le metto in Foto/Senza data»); anche i documenti senza data.
    public static let senzaData = "Senza data"
    /// Dentro la cartella di un anno: le foto di cui si conosce solo l'anno (scelta di Davide: Foto/2019/Senza mese/).
    public static let senzaMese = "Senza mese"
    public static let metadati = ".metadati"
    public static let album = "Album"
    public static let archivio = "Archivio"
    public static let cestino = "Cestino di Google"
    public static let bloccate = "Bloccate"
    public static let partner = "Condivise dal partner"
    /// iCloud [PROPOSTA]: le foto nascoste in Foto di Apple (colonna «hidden»), separate dalle altre, senza viste.
    public static let nascosti = "Nascosti"
    /// iCloud [PROPOSTA]: le foto che erano in «Eliminati di recente» (colonna «deleted», o la loro cartella).
    public static let eliminatiDiRecente = "Eliminati di recente"
    /// iCloud [PROPOSTA]: i file che icloudpd ha messo da parte perché non sono più su iCloud (.icloudpd-pruned).
    public static let nonPiuSuICloud = "Non più su iCloud"
    /// iCloud [PROPOSTA]: la vista delle preferite (colonna «favorite»), Foto/Album/Preferiti/.
    public static let preferiti = "Preferiti"
    public static let perContesto = "Per contesto"
    public static let allegati = "Allegati"
    /// Indice cliccabile delle viste, dove il disco non sa fare i cloni (D4).
    public static let indiceViste = "Viste.html"
}

// MARK: - giorni e date nei nomi

/// Un giorno del calendario (senza ora).
public struct Giorno: Sendable, Equatable, Comparable {
    public let anno: Int
    public let mese: Int
    public let giorno: Int

    public init?(anno: Int, mese: Int, giorno: Int) {
        guard (1...12).contains(mese), giorno >= 1, giorno <= Giorno.giorniNelMese(mese, anno: anno) else { return nil }
        self.anno = anno
        self.mese = mese
        self.giorno = giorno
    }

    /// «2019-07-14»
    public var testo: String { String(format: "%04d-%02d-%02d", anno, mese, giorno) }

    static let nomiMesi = ["gennaio", "febbraio", "marzo", "aprile", "maggio", "giugno", "luglio", "agosto",
                           "settembre", "ottobre", "novembre", "dicembre"]
    /// «14 luglio 2019»
    public var esteso: String { "\(giorno) \(Giorno.nomiMesi[mese - 1]) \(anno)" }

    public static func < (a: Giorno, b: Giorno) -> Bool { (a.anno, a.mese, a.giorno) < (b.anno, b.mese, b.giorno) }

    static func giorniNelMese(_ mese: Int, anno: Int) -> Int {
        switch mese {
        case 2: return (anno % 4 == 0 && anno % 100 != 0) || anno % 400 == 0 ? 29 : 28
        case 4, 6, 9, 11: return 30
        default: return 31
        }
    }

    /// Il giorno di un istante (secondi Unix) in un fuso orario.
    public static func di(istante: Int64, fuso: TimeZone) -> Giorno? {
        var calendario = Calendar(identifier: .gregorian)
        calendario.timeZone = fuso
        let c = calendario.dateComponents([.year, .month, .day], from: Date(timeIntervalSince1970: TimeInterval(istante)))
        guard let a = c.year, let m = c.month, let g = c.day else { return nil }
        return Giorno(anno: a, mese: m, giorno: g)
    }

    static func di(_ d: DataModifica, fuso: TimeZone) -> Giorno? {
        switch d {
        case .istante(let s): return di(istante: s, fuso: fuso)
        case .locale(let a, let m, let g): return Giorno(anno: a, mese: m, giorno: g)
        }
    }
}

/// La data scritta nel nome di un file di foto o video (spec § 8.1: «IMG_20190714_…», «Screenshot_2021-…»).
public enum DataNelNome {
    /// Il primo giorno valido nel nome, da sinistra:
    ///  - otto cifre di fila AAAAMMGG (anni 1970-2099), non attaccate ad altre cifre: IMG_20190714_123456, PXL_20230101…;
    ///  - AAAA-MM-GG con «-», «_» o «.» come separatore (anni 1900-2099): «2019-07-14 12.34.56», «Screenshot_2021-06-15…».
    /// Il nome si legge senza estensione. Mai un numero qualunque: mese e giorno devono esistere.
    public static func giorno(_ nome: String) -> Giorno? {
        let s = Array(Percorsi.radice(nome).unicodeScalars)
        func cifra(_ i: Int) -> Int? {
            guard i >= 0, i < s.count, s[i].isASCII, let v = Int(String(s[i])) else { return nil }
            return v
        }
        func numero(_ da: Int, _ quante: Int) -> Int? {
            var v = 0
            for i in da..<(da + quante) {
                guard let c = cifra(i) else { return nil }
                v = v * 10 + c
            }
            return v
        }
        func separatore(_ i: Int) -> Bool { i < s.count && (s[i] == "-" || s[i] == "_" || s[i] == ".") }
        var i = 0
        while i < s.count {
            guard cifra(i) != nil, cifra(i - 1) == nil else { i += 1; continue }
            // forma con i separatori: AAAA?MM?GG
            if let a = numero(i, 4), separatore(i + 4), let m = numero(i + 5, 2), separatore(i + 7),
               let g = numero(i + 8, 2), cifra(i + 10) == nil, (1900...2099).contains(a),
               let giorno = Giorno(anno: a, mese: m, giorno: g) {
                return giorno
            }
            // forma compatta: AAAAMMGG
            if let a = numero(i, 4), let m = numero(i + 4, 2), let g = numero(i + 6, 2), cifra(i + 8) == nil,
               (1970...2099).contains(a), let giorno = Giorno(anno: a, mese: m, giorno: g) {
                return giorno
            }
            // salta tutta la fila di cifre
            while cifra(i) != nil { i += 1 }
        }
        return nil
    }
}

// MARK: - nomi sicuri e nomi doppi

/// Nomi che si possono scrivere sul disco di destinazione (spec § 8.3) senza uscire dalla cartella del risultato.
public enum NomiSicuri {
    /// Massimo di APFS (byte UTF-8 per un nome).
    public static let massimoByte = 255
    /// Caratteri vietati su exFAT, FAT e NTFS (oltre ai caratteri di controllo).
    static let vietatiCompatibili: Set<Unicode.Scalar> = ["\"", "*", ":", "<", ">", "?", "\\", "|"]

    /// Rende sicuro un nome (una sola parte del percorso). Restituisce il nome e, se è cambiato, il perché.
    /// Sempre: forma NFC; «.» e «..» non sono nomi (porterebbero fuori dalla cartella: diventano «_» e «__»);
    /// «/» e il carattere nullo diventano «_»; nome vuoto → «_»; oltre 255 byte si accorcia tenendo l'estensione.
    /// Con `compatibili`: anche " * : < > ? \ | e i caratteri di controllo diventano «_».
    public static func nome(_ originale: String, compatibili: Bool) -> (nome: String, motivo: String?) {
        var s = Percorsi.nfc(originale)
        var motivi: [String] = []
        if s.isEmpty { return ("_", "nome vuoto") }
        if s == "." || s == ".." {
            return (String(repeating: "_", count: s.count), "nome riservato «\(s)»")
        }
        var scalari = String.UnicodeScalarView()
        var sostituiti = false
        for c in s.unicodeScalars {
            let vietato = c == "/" || c == "\u{0}"
                || (compatibili && (vietatiCompatibili.contains(c) || c.value < 0x20 || c.value == 0x7F))
            if vietato { scalari.append("_"); sostituiti = true } else { scalari.append(c) }
        }
        if sostituiti {
            s = String(scalari)
            motivi.append("caratteri non validi sul disco di destinazione sostituiti con «_»")
        }
        if s.utf8.count > massimoByte {
            s = accorcia(s, massimo: massimoByte)
            motivi.append("nome troppo lungo (oltre \(massimoByte) byte), accorciato")
        }
        return (s, motivi.isEmpty ? nil : motivi.joined(separator: "; "))
    }

    /// Accorcia un nome a `massimo` byte UTF-8 tenendo l'estensione (se è corta) e senza spezzare i caratteri.
    static func accorcia(_ nome: String, massimo: Int) -> String {
        guard nome.utf8.count > massimo else { return nome }
        let radice = Percorsi.radice(nome)
        var estensione = String(nome.dropFirst(radice.count))
        if estensione.utf8.count > 32 { estensione = "" }
        var corta = ""
        for c in radice {
            if corta.utf8.count + String(c).utf8.count + estensione.utf8.count > massimo { break }
            corta.append(c)
        }
        if corta.isEmpty { corta = "_" }
        return corta + estensione
    }

    /// «IMG_0001.JPG», 2 → «IMG_0001 (2).JPG» (spec § 8.3: «il secondo diventa nome (2).ext»).
    /// Il numero va prima dell'ultima estensione; i nomi che cominciano con il punto lo prendono in fondo.
    public static func conNumero(_ nome: String, _ n: Int) -> String {
        let radice = Percorsi.radice(nome)
        let estensione = String(nome.dropFirst(radice.count))
        let aggiunta = " (\(n))"
        var base = radice
        if (base + aggiunta + estensione).utf8.count > massimoByte {
            base = accorcia(base, massimo: massimoByte - aggiunta.utf8.count - estensione.utf8.count)
        }
        return base + aggiunta + estensione
    }

    /// Chiave per confrontare due percorsi come li confronta il disco: APFS di solito non distingue
    /// maiuscole e minuscole né le forme Unicode (NFC/NFD), exFAT non distingue le maiuscole.
    public static func chiave(_ componenti: [String]) -> String {
        componenti.map { Percorsi.nfc($0).lowercased() }.joined(separator: "/")
    }
}

/// Assegna i percorsi del risultato senza che due file abbiano lo stesso nome (spec § 8.3).
/// Regola, sempre uguale a sé stessa:
///  1. si passano le richieste nell'ordine dato (chi viene prima tiene il nome);
///  2. prima giro: ognuno prende il suo nome, se è libero;
///  3. secondo giro: chi l'ha trovato preso riceve « (2)», « (3)»… il primo numero libero.
/// Così un file che si chiama già «IMG (2).JPG» nel backup non perde mai il suo nome per colpa di un numero
/// aggiunto dal programma. Un file non prende mai il nome di una cartella del risultato.
struct Riservatore {
    /// Chiavi delle cartelle del risultato (tutte le cartelle di tutti i percorsi richiesti).
    private(set) var cartelle: Set<String> = []
    private(set) var presi: Set<String> = []

    init(cartelleDi percorsi: [[String]]) {
        for p in percorsi where p.count > 1 {
            for fine in 1..<p.count { cartelle.insert(NomiSicuri.chiave(Array(p[0..<fine]))) }
        }
    }

    /// `richieste`: percorsi già resi sicuri, nell'ordine di precedenza. Restituisce il percorso finale di ognuno.
    mutating func assegna(_ richieste: [[String]]) -> [[String]] {
        var risultato = richieste
        var perdenti: [Int] = []
        for (i, p) in richieste.enumerated() {
            let k = NomiSicuri.chiave(p)
            if presi.contains(k) || cartelle.contains(k) { perdenti.append(i) } else { presi.insert(k) }
        }
        for i in perdenti {
            let p = richieste[i]
            var n = 2
            while true {
                var candidato = p
                candidato[candidato.count - 1] = NomiSicuri.conNumero(p[p.count - 1], n)
                let k = NomiSicuri.chiave(candidato)
                if !presi.contains(k) && !cartelle.contains(k) {
                    presi.insert(k)
                    risultato[i] = candidato
                    break
                }
                n += 1
            }
        }
        return risultato
    }
}
