// AbbinatoreGoogle.swift
// Abbina ogni foto o video di Google Foto al suo file di dati (JSON «sidecar»).
// Versione minima del passo 1: serve a CONTARE le foto con e senza JSON.
//
// Regole note (vedi ricerca-google.md § 2; la conoscenza viene da GooglePhotosTakeoutHelper Neo,
// Apache-2.0, e dalla documentazione di immich-go: qui non c'è codice copiato, solo le regole):
//  1. formato nuovo «foto.jpg.supplemental-metadata.json», formato vecchio «foto.jpg.json»;
//  2. nome del JSON tagliato a 46 caratteri più «.json» (51 in tutto): così nascono
//     «.suppl.json», «.supplemental-met.json» e i nomi vecchi tagliati;
//  3. il «(1)» cambia posto: «IMG(1).JPG» ↔ «IMG.JPG(1).json» o «IMG.JPG.supplemental-metadata(1).json»;
//  4. nome della foto tagliato (circa 47 caratteri): il nome intero sta nel campo «title» del JSON;
//  5. versione modificata («-modificato», «-edited»…) senza JSON: usa quello dell'originale;
//  6. Live Photo / Motion Photo: il video senza JSON usa quello della foto con lo stesso nome.
// Tutti i confronti si fanno sui nomi in forma Unicode NFC, nella stessa cartella logica
// (la stessa cartella può essere divisa fra più zip: l'indice è globale).
// [DA VERIFICARE] se Google conta i 46 caratteri come caratteri, byte o unità UTF-16 (qui: caratteri).

import Foundation

public enum AbbinatoreGoogle {
    public struct Media: Sendable {
        public let cartella: String
        public let nome: String
        public init(cartella: String, nome: String) {
            self.cartella = Percorsi.nfc(cartella)
            self.nome = Percorsi.nfc(nome)
        }
    }

    public struct DatiJSON: Sendable {
        public let cartella: String
        public let nome: String
        /// Campo «title» del JSON (il nome originale della foto), se letto.
        public let titolo: String?
        public init(cartella: String, nome: String, titolo: String?) {
            self.cartella = Percorsi.nfc(cartella)
            self.nome = Percorsi.nfc(nome)
            self.titolo = titolo.map(Percorsi.nfc)
        }
    }

    public enum Regola: String, Codable, Sendable {
        case esatto
        case numeroSpostato = "numero-spostato"
        case troncato
        case titolo
    }

    public enum Esito: Equatable, Sendable {
        /// Il JSON è proprio di questa foto.
        case proprio(json: Int, regola: Regola)
        /// Versione modificata senza JSON: usa quello dell'originale.
        case dallOriginale(json: Int)
        /// Video di una Live Photo / Motion Photo: usa il JSON della foto.
        case dallaCompagna(json: Int)
        case nessuno
    }

    public struct Risultato: Sendable {
        public let esiti: [Esito]
        /// JSON che appartengono a una foto (esito «proprio»).
        public let jsonUsati: Set<Int>
        public let totaleJSON: Int

        public var conDatiPropri: Int { esiti.filter { if case .proprio = $0 { return true } else { return false } }.count }
        public var datiDellOriginale: Int { esiti.filter { if case .dallOriginale = $0 { return true } else { return false } }.count }
        public var datiDellaCompagna: Int { esiti.filter { if case .dallaCompagna = $0 { return true } else { return false } }.count }
        public var senzaDati: Int { esiti.filter { $0 == .nessuno }.count }
        public var datiSenzaFoto: Int { totaleJSON - jsonUsati.count }
        public var perRegola: [String: Int] {
            var conta: [String: Int] = [:]
            for e in esiti { if case .proprio(_, let r) = e { conta[r.rawValue, default: 0] += 1 } }
            return conta
        }
    }

    /// Suffissi delle versioni modificate o create da Google, in varie lingue (lista di Neo).
    public static let suffissiModifica: [String] = [
        "-modificato", "-edited", "-effects", "-motion", "-animation", "-smile", "-collage", "-mix",
        "-edytowane", "-bearbeitet", "-bewerkt", "-編集済み", "-编辑", "-modifié", "-ha editado",
        "-editada", "-editado", "-editat",
    ]

    static let supplementare = ".supplemental-metadata"
    static let limiteNome = 46

    public static func abbina(media: [Media], json: [DatiJSON]) -> Risultato {
        // per cartella: nome del JSON -> indice
        var perCartella: [String: [String: Int]] = [:]
        for (i, j) in json.enumerated() where perCartella[j.cartella]?[j.nome] == nil {
            perCartella[j.cartella, default: [:]][j.nome] = i
        }
        var esiti = [Esito](repeating: .nessuno, count: media.count)
        var presi = Set<Int>()

        // 1a. nome esatto o tagliato a 46 caratteri; 1b. «(n)» spostato
        for passo in 0..<2 {
            for (i, m) in media.enumerated() where esiti[i] == .nessuno {
                guard let nomi = perCartella[m.cartella] else { continue }
                let candidati = passo == 0 ? candidatiEsatti(m.nome) : candidatiNumerati(m.nome)
                for (nome, regola) in candidati {
                    if let j = nomi[nome], !presi.contains(j) {
                        esiti[i] = .proprio(json: j, regola: regola)
                        presi.insert(j)
                        break
                    }
                }
            }
        }

        // 2. nome della foto tagliato: si confronta con il «title» dei JSON rimasti liberi
        for (i, m) in media.enumerated() where esiti[i] == .nessuno {
            guard let nomi = perCartella[m.cartella] else { continue }
            let radice = Percorsi.radice(m.nome)
            var trovati: [(Int, Regola)] = []
            for j in nomi.values.sorted() where !presi.contains(j) {
                let dati = json[j]
                if let t = dati.titolo {
                    if t == m.nome || (radice.count >= 40 && Percorsi.radice(t).hasPrefix(radice)) {
                        trovati.append((j, .titolo))
                    }
                } else {
                    let base = nomeMediaDelJSON(dati.nome)
                    if radice.count >= 40 && base.hasPrefix(radice) { trovati.append((j, .troncato)) }
                }
            }
            if trovati.count == 1 {
                esiti[i] = .proprio(json: trovati[0].0, regola: trovati[0].1)
                presi.insert(trovati[0].0)
            }
        }

        // 3. versioni modificate e video delle Live Photo: usano il JSON di un'altra foto
        for (i, m) in media.enumerated() where esiti[i] == .nessuno {
            guard let nomi = perCartella[m.cartella] else { continue }
            if let originale = nomeOriginale(m.nome) {
                if let j = jsonPer(originale, in: nomi) ?? jsonPerRadice(Percorsi.radice(originale), in: nomi, soloImmagini: false) {
                    esiti[i] = .dallOriginale(json: j)
                    continue
                }
            }
            let estensione = Percorsi.estensione(m.nome)
            if TipiFile.eVideo(estensione) {
                // «IMG_1234.MP4» usa il JSON di «IMG_1234.HEIC»; «PXL….MP» quello di «PXL….MP.jpg»
                if let j = jsonPerRadice(Percorsi.radice(m.nome), in: nomi, soloImmagini: true)
                    ?? jsonPerRadice(m.nome, in: nomi, soloImmagini: true) {
                    esiti[i] = .dallaCompagna(json: j)
                }
            }
        }
        return Risultato(esiti: esiti, jsonUsati: presi, totaleJSON: json.count)
    }

    // MARK: - nomi candidati

    static func taglia(_ s: String) -> String { String(s.prefix(limiteNome)) }

    /// «foto.jpg» → JSON possibili, dal più probabile.
    static func candidatiEsatti(_ nome: String) -> [(String, Regola)] {
        var c: [(String, Regola)] = [
            (nome + supplementare + ".json", .esatto),
            (nome + ".json", .esatto),
        ]
        let t1 = taglia(nome + supplementare) + ".json"
        let t2 = taglia(nome) + ".json"
        for t in [t1, t2] where !c.contains(where: { $0.0 == t }) { c.append((t, .troncato)) }
        return c
    }

    /// «IMG(1).JPG» → «IMG.JPG(1).json», «IMG.JPG.supplemental-metadata(1).json», …
    static func candidatiNumerati(_ nome: String) -> [(String, Regola)] {
        guard let (base, numero) = separaNumero(nome) else { return [] }
        let n = "(\(numero))"
        var c: [(String, Regola)] = []
        for s in [
            base + n + ".json",
            base + supplementare + n + ".json",
            base + n + supplementare + ".json",
            taglia(base + supplementare) + n + ".json",
            taglia(base) + n + ".json",
        ] where !c.contains(where: { $0.0 == s }) {
            c.append((s, .numeroSpostato))
        }
        return c
    }

    /// «IMG_0003(1).JPG» → («IMG_0003.JPG», 1)
    static func separaNumero(_ nome: String) -> (String, Int)? {
        let radice = Percorsi.radice(nome)
        let estensione = String(nome.dropFirst(radice.count))   // «.JPG» oppure vuota
        guard radice.hasSuffix(")"), let aperta = radice.lastIndex(of: "(") else { return nil }
        let cifre = radice[radice.index(after: aperta)..<radice.index(before: radice.endIndex)]
        guard !cifre.isEmpty, cifre.allSatisfy({ $0.isASCII && $0.isNumber }), let n = Int(cifre) else { return nil }
        return (String(radice[..<aperta]) + estensione, n)
    }

    /// «IMG_0004-modificato.JPG» → «IMG_0004.JPG»; nil se non è una versione modificata.
    static func nomeOriginale(_ nome: String) -> String? {
        var radice = Percorsi.radice(nome)
        let estensione = String(nome.dropFirst(radice.count))
        if let (senzaNumero, _) = separaNumero(radice + ".x") { radice = Percorsi.radice(senzaNumero) }
        let minuscola = radice.lowercased()
        for s in suffissiModifica where minuscola.hasSuffix(s) && radice.count > s.count {
            return String(radice.dropLast(s.count)) + estensione
        }
        return nil
    }

    /// Dal nome di un JSON al nome della foto che descrive (senza «.json», «(n)», «.supplemental-metadata» tagliato).
    static func nomeMediaDelJSON(_ nomeJSON: String) -> String {
        var s = nomeJSON
        if s.lowercased().hasSuffix(".json") { s = String(s.dropLast(5)) }
        if s.hasSuffix(")"), let aperta = s.lastIndex(of: "("),
           s[s.index(after: aperta)..<s.index(before: s.endIndex)].allSatisfy({ $0.isASCII && $0.isNumber }) {
            s = String(s[..<aperta])
        }
        if let punto = s.lastIndex(of: ".") {
            let coda = s[s.index(after: punto)...]
            if !coda.isEmpty, "supplemental-metadata".hasPrefix(coda) { s = String(s[..<punto]) }
        }
        return s
    }

    private static func jsonPer(_ nome: String, in nomi: [String: Int]) -> Int? {
        for (c, _) in candidatiEsatti(nome) + candidatiNumerati(nome) { if let j = nomi[c] { return j } }
        return nil
    }

    /// Un JSON della stessa cartella che descrive un file con questa radice (qualunque estensione).
    private static func jsonPerRadice(_ radice: String, in nomi: [String: Int], soloImmagini: Bool) -> Int? {
        for (nome, j) in nomi.sorted(by: { $0.key < $1.key }) {
            let media = nomeMediaDelJSON(nome)
            guard Percorsi.radice(media) == radice else { continue }
            if soloImmagini && !TipiFile.eImmagine(Percorsi.estensione(media)) { continue }
            return j
        }
        return nil
    }
}
