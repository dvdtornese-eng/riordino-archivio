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
//  5. versione modificata («-modificato», «-edited»…) senza JSON: usa quello dell'originale
//     («IMG-edited(1).jpg» usa quello di «IMG(1).jpg»: il «(n)» resta);
//  6. Live Photo / Motion Photo: il video senza JSON usa quello della foto con lo stesso nome e lo stesso «(n)»;
//  7. JSON senza l'estensione della foto: «IMG.json» per «IMG.jpg» (regola «_noExtension» di
//     GooglePhotosTakeoutHelper).
// Ordine dei passi: prima i nomi esatti, poi i «(n)» spostati, poi i nomi tagliati e senza estensione. Un nome tagliato
// (o senza estensione) può essere quello di un'altra foto: vale solo se il JSON lo conferma, cioè se ha lo stesso
// «(n)» della foto e il suo «title», quando si legge, è il nome della foto (con o senza «(n)»).
// Tutti i confronti si fanno sui nomi in forma Unicode NFC, nella stessa cartella logica: la cartella dentro il servizio
// delle foto, senza «Takeout/» davanti. La stessa cartella può essere divisa fra più zip, o fra «Takeout» e «Takeout 2»
// quando il Mac ha estratto gli zip: l'indice è globale.
// [DA VERIFICARE] se Google conta i 46 caratteri come caratteri, byte o unità UTF-16 (qui: caratteri).

import Foundation

public enum AbbinatoreGoogle {
    public struct Media: Sendable {
        /// Cartella logica: uguale per tutte le parti del Takeout (vedi in cima).
        public let cartella: String
        public let nome: String
        public init(cartella: String, nome: String) {
            self.cartella = Percorsi.nfc(cartella)
            self.nome = Percorsi.nfc(nome)
        }
    }

    public struct DatiJSON: Sendable {
        /// Cartella logica: uguale per tutte le parti del Takeout (vedi in cima).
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
        /// «IMG.json» per «IMG.jpg».
        case senzaEstensione = "senza-estensione"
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

    /// Un nome di JSON possibile per una foto.
    struct Candidato: Equatable {
        let nome: String
        let regola: Regola
        /// Nome tagliato o senza estensione: il JSON vale solo se lo conferma (vedi `confermato`).
        let daConfermare: Bool
    }

    /// Radice del nome della foto descritta da un JSON, con il suo «(n)»: per i video delle Live Photo e le versioni
    /// modificate, che cercano il JSON di un'altra foto.
    struct Radice: Hashable {
        let radice: String
        let numero: Int?
    }

    public static func abbina(media: [Media], json: [DatiJSON]) -> Risultato {
        // per cartella: nome del JSON -> indici (di solito uno; di più se lo stesso file sta in più parti)
        var perCartella: [String: [String: [Int]]] = [:]
        for (i, j) in json.enumerated() {
            perCartella[j.cartella, default: [:]][j.nome, default: []].append(i)
        }
        var esiti = [Esito](repeating: .nessuno, count: media.count)
        var presi = Set<Int>()

        // 1. nome esatto; 2. «(n)» spostato; 3. nome tagliato a 46 caratteri o senza estensione, solo se confermato.
        // Un passo finisce per tutte le foto prima del successivo: così «X(1).jpg» non prende con un nome tagliato
        // il JSON che spetta a «X.jpg».
        let candidatiDi = media.map { candidati($0.nome) }
        for passo in 0..<3 {
            for (i, m) in media.enumerated() where esiti[i] == .nessuno {
                guard let nomi = perCartella[m.cartella] else { continue }
                for c in candidatiDi[i] where passoDi(c) == passo {
                    let libero = nomi[c.nome]?.first(where: { j in
                        !presi.contains(j) && (!c.daConfermare || confermato(json[j], per: m.nome))
                    })
                    if let j = libero {
                        esiti[i] = .proprio(json: j, regola: c.regola)
                        presi.insert(j)
                        break
                    }
                }
            }
        }

        // 4. nome della foto tagliato: si confronta con il «title» dei JSON rimasti liberi, con lo stesso «(n)».
        //    Vale solo se un JSON soltanto va bene.
        var liberiPerCartella: [String: [Int]] = [:]
        for (cartella, nomi) in perCartella {
            let liberi = nomi.values.joined().filter { !presi.contains($0) }.sorted()
            if !liberi.isEmpty { liberiPerCartella[cartella] = liberi }
        }
        for (i, m) in media.enumerated() where esiti[i] == .nessuno {
            guard let liberi = liberiPerCartella[m.cartella] else { continue }
            let foto = separaNumero(m.nome)
            let base = foto?.0 ?? m.nome
            let radice = Percorsi.radice(base)
            var trovati: [(Int, Regola)] = []
            for j in liberi where !presi.contains(j) {
                let dati = json[j]
                let delJSON = fotoDelJSON(dati.nome)
                guard delJSON.numero == foto?.1 else { continue }
                if let t = dati.titolo {
                    if t == m.nome || t == base || (radice.count >= 40 && Percorsi.radice(t).hasPrefix(radice)) {
                        trovati.append((j, .titolo))
                    }
                } else if radice.count >= 40 && delJSON.nome.hasPrefix(radice) {
                    trovati.append((j, .troncato))
                }
            }
            if trovati.count == 1 {
                esiti[i] = .proprio(json: trovati[0].0, regola: trovati[0].1)
                presi.insert(trovati[0].0)
            }
        }

        // 5. versioni modificate e video delle Live Photo: usano il JSON di un'altra foto (anche se già usato da lei)
        var radiciPerCartella: [String: [Radice: [(estensione: String, json: Int)]]] = [:]
        /// Per una cartella: radice e «(n)» della foto descritta → i JSON, in ordine di nome (sempre lo stesso risultato).
        func radici(_ cartella: String) -> [Radice: [(estensione: String, json: Int)]] {
            if let r = radiciPerCartella[cartella] { return r }
            var r: [Radice: [(estensione: String, json: Int)]] = [:]
            for (nome, indici) in (perCartella[cartella] ?? [:]).sorted(by: { $0.key < $1.key }) {
                let foto = fotoDelJSON(nome)
                for j in indici {
                    // «IMG.json» non dice l'estensione della foto: la dice il «title», se si legge
                    var estensione = Percorsi.estensione(foto.nome)
                    if estensione.isEmpty, let t = json[j].titolo { estensione = Percorsi.estensione(t) }
                    r[Radice(radice: Percorsi.radice(foto.nome), numero: foto.numero), default: []]
                        .append((estensione: estensione, json: j))
                }
            }
            radiciPerCartella[cartella] = r
            return r
        }
        /// Un JSON della cartella che descrive un file con questa radice e questo «(n)» (qualunque estensione):
        /// il file senza «(n)» prende solo un JSON senza «(n)».
        func jsonPerRadice(_ radice: String, _ numero: Int?, in cartella: String, soloImmagini: Bool) -> Int? {
            let stessi = radici(cartella)[Radice(radice: radice, numero: numero)] ?? []
            return stessi.first(where: { !soloImmagini || TipiFile.eImmagine($0.estensione) })?.json
        }
        /// Il JSON della foto «nome», con le regole dei passi 1-3 (qui si può usare un JSON già preso).
        func jsonPer(_ nome: String, in nomi: [String: [Int]]) -> Int? {
            for c in candidati(nome) {
                if let j = nomi[c.nome]?.first(where: { !c.daConfermare || confermato(json[$0], per: nome) }) { return j }
            }
            return nil
        }
        for (i, m) in media.enumerated() where esiti[i] == .nessuno {
            guard let nomi = perCartella[m.cartella] else { continue }
            if let originale = nomeOriginale(m.nome) {
                let foto = separaNumero(originale)
                let radice = Percorsi.radice(foto?.0 ?? originale)
                if let j = jsonPer(originale, in: nomi)
                    ?? jsonPerRadice(radice, foto?.1, in: m.cartella, soloImmagini: false) {
                    esiti[i] = .dallOriginale(json: j)
                    continue
                }
            }
            let estensione = Percorsi.estensione(m.nome)
            if TipiFile.eVideo(estensione) {
                // «IMG_1234.MP4» usa il JSON di «IMG_1234.HEIC»; «PXL….MP» quello di «PXL….MP.jpg»;
                // «IMG_1234(1).MP4» quello di «IMG_1234(1).HEIC» (il JSON con «(1)»), mai quello senza numero
                let foto = separaNumero(m.nome)
                let base = foto?.0 ?? m.nome
                if let j = jsonPerRadice(Percorsi.radice(base), foto?.1, in: m.cartella, soloImmagini: true)
                    ?? jsonPerRadice(base, foto?.1, in: m.cartella, soloImmagini: true) {
                    esiti[i] = .dallaCompagna(json: j)
                }
            }
        }
        return Risultato(esiti: esiti, jsonUsati: presi, totaleJSON: json.count)
    }

    // MARK: - nomi candidati

    static func taglia(_ s: String) -> String { String(s.prefix(limiteNome)) }

    /// In quale dei primi tre passi si prova un candidato: 0 esatto, 1 «(n)» spostato, 2 da confermare.
    static func passoDi(_ c: Candidato) -> Int {
        if c.daConfermare { return 2 }
        return c.regola == .numeroSpostato ? 1 : 0
    }

    /// Aggiunge un nome, se non c'è già (vale il primo: è il più probabile).
    private static func aggiungi(_ c: inout [Candidato], _ nome: String, _ regola: Regola, daConfermare: Bool) {
        if !c.contains(where: { $0.nome == nome }) { c.append(Candidato(nome: nome, regola: regola, daConfermare: daConfermare)) }
    }

    /// Tutti i JSON possibili per una foto, dal più probabile: esatti, «(n)» spostato, poi tagliati e senza estensione.
    static func candidati(_ nome: String) -> [Candidato] {
        var c = candidatiEsatti(nome)
        for x in candidatiNumerati(nome) { aggiungi(&c, x.nome, x.regola, daConfermare: x.daConfermare) }
        let radice = Percorsi.radice(nome)
        if radice != nome { aggiungi(&c, radice + ".json", .senzaEstensione, daConfermare: true) }
        return c
    }

    /// «foto.jpg» → JSON possibili, dal più probabile: i due nomi interi, poi quelli tagliati a 46 caratteri.
    static func candidatiEsatti(_ nome: String) -> [Candidato] {
        var c: [Candidato] = []
        aggiungi(&c, nome + supplementare + ".json", .esatto, daConfermare: false)
        aggiungi(&c, nome + ".json", .esatto, daConfermare: false)
        aggiungi(&c, taglia(nome + supplementare) + ".json", .troncato, daConfermare: true)
        aggiungi(&c, taglia(nome) + ".json", .troncato, daConfermare: true)
        return c
    }

    /// «IMG(1).JPG» → «IMG.JPG(1).json», «IMG.JPG.supplemental-metadata(1).json», … (anche tagliati, da confermare).
    static func candidatiNumerati(_ nome: String) -> [Candidato] {
        guard let (base, numero) = separaNumero(nome) else { return [] }
        let n = "(\(numero))"
        var c: [Candidato] = []
        aggiungi(&c, base + n + ".json", .numeroSpostato, daConfermare: false)
        aggiungi(&c, base + supplementare + n + ".json", .numeroSpostato, daConfermare: false)
        aggiungi(&c, base + n + supplementare + ".json", .numeroSpostato, daConfermare: false)
        aggiungi(&c, taglia(base + supplementare) + n + ".json", .numeroSpostato, daConfermare: true)
        aggiungi(&c, taglia(base) + n + ".json", .numeroSpostato, daConfermare: true)
        return c
    }

    /// Un JSON trovato con un nome tagliato o senza estensione vale per la foto «nome» solo se non la smentisce:
    /// il suo «(n)» è quello della foto e il suo «title», se letto, è il nome della foto (con o senza «(n)»: le copie
    /// che Google numera hanno il nome originale nel «title»). Senza «title» non si può controllare: vale.
    static func confermato(_ dati: DatiJSON, per nome: String) -> Bool {
        let foto = separaNumero(nome)
        guard fotoDelJSON(dati.nome).numero == foto?.1 else { return false }
        guard let titolo = dati.titolo else { return true }
        return titolo == nome || titolo == foto?.0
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

    /// «IMG_0004-modificato.JPG» → «IMG_0004.JPG»; «IMG-edited(1).jpg» → «IMG(1).jpg» (il «(n)» è quello
    /// dell'originale: si tiene); nil se non è una versione modificata.
    static func nomeOriginale(_ nome: String) -> String? {
        var radice = Percorsi.radice(nome)
        let estensione = String(nome.dropFirst(radice.count))
        var numero = ""
        if let (senzaNumero, n) = separaNumero(radice + ".x") {
            radice = Percorsi.radice(senzaNumero)
            numero = "(\(n))"
        }
        let minuscola = radice.lowercased()
        for s in suffissiModifica where minuscola.hasSuffix(s) && radice.count > s.count {
            return String(radice.dropLast(s.count)) + numero + estensione
        }
        return nil
    }

    /// Dal nome di un JSON al nome della foto che descrive (senza «.json», «(n)», «.supplemental-metadata» tagliato).
    static func nomeMediaDelJSON(_ nomeJSON: String) -> String { fotoDelJSON(nomeJSON).nome }

    /// Dal nome di un JSON: il nome della foto che descrive, senza «(n)», e il numero «(n)» (nil se non c'è).
    /// «IMG.JPG.supplemental-metadata(1).json», «IMG.JPG(1).json», «IMG.JPG(1).supplemental-metadata.json» e
    /// «IMG(1).JPG.supplemental-metadata.json» → («IMG.JPG», 1); «IMG.JPG.suppl.json» → («IMG.JPG», nil).
    static func fotoDelJSON(_ nomeJSON: String) -> (nome: String, numero: Int?) {
        var s = nomeJSON
        if s.lowercased().hasSuffix(".json") { s = String(s.dropLast(5)) }
        var numero = togliNumeroInFondo(&s)
        if let punto = s.lastIndex(of: ".") {
            let coda = s[s.index(after: punto)...]
            if !coda.isEmpty, "supplemental-metadata".hasPrefix(coda) { s = String(s[..<punto]) }
        }
        if numero == nil { numero = togliNumeroInFondo(&s) }
        if numero == nil, let (senza, n) = separaNumero(s) {
            s = senza
            numero = n
        }
        return (s, numero)
    }

    /// Toglie un «(n)» in fondo al nome e ne dà il numero; nil (e il nome resta com'è) se non c'è.
    static func togliNumeroInFondo(_ s: inout String) -> Int? {
        guard s.hasSuffix(")"), let aperta = s.lastIndex(of: "(") else { return nil }
        let cifre = s[s.index(after: aperta)..<s.index(before: s.endIndex)]
        guard !cifre.isEmpty, cifre.allSatisfy({ $0.isASCII && $0.isNumber }), let n = Int(cifre) else { return nil }
        s = String(s[..<aperta])
        return n
    }
}
