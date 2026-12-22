// Inventario.swift
// Elenca tutto quello che c'è nella cartella scelta: i file sciolti e, per ogni zip, l'elenco dei file
// letto dalla directory centrale (senza estrarre). Controlla la sequenza delle parti e riconosce gli
// zip troncati o illeggibili. SOLO LETTURA: niente viene scritto, spostato o cancellato.

import Foundation
#if canImport(Glibc)
import Glibc
#elseif canImport(Darwin)
import Darwin
#endif

/// Un file del backup: sciolto nella cartella oppure dentro uno zip.
public struct Elemento: Sendable {
    /// Percorso così come è scritto (nello zip, oppure relativo alla cartella scelta), con «/».
    public let percorso: String
    /// Lo stesso percorso in forma Unicode NFC: si usa per confrontare i nomi.
    public let percorsoNFC: String
    /// Il nome usa una forma Unicode diversa da NFC (di solito NFD, tipica dei Mac).
    public let nfd: Bool
    public let dimensione: UInt64
    /// CRC-32 del contenuto: per gli zip è già scritto nell'elenco, per i file sciolti si calcola se serve.
    public var crc: UInt32?
    /// Indice in `Inventario.archivi`; nil per un file sciolto.
    public let archivio: Int?
    public let voce: VoceZip?
    /// Recuperato leggendo uno zip troncato.
    public let recuperato: Bool
    /// Data di modifica: del file sciolto, oppure scritta nello zip (serve alla vista «Documenti per anno»).
    public var modifica: DataModifica? = nil

    public var nome: String { Percorsi.nome(percorsoNFC) }
    public var cartella: String { Percorsi.cartella(percorsoNFC) }
    public var estensione: String { Percorsi.estensione(nome) }
}

/// Data di modifica di un file, così come si conosce.
public enum DataModifica: Sendable, Equatable {
    /// Istante preciso in secondi Unix (file sciolto, oppure campo «tempo esteso» dello zip).
    case istante(Int64)
    /// Data MS-DOS dello zip: è l'ora locale di chi ha creato lo zip, senza fuso orario.
    case locale(anno: Int, mese: Int, giorno: Int)

    /// Dalla data MS-DOS (bit 15-9 anno dal 1980, 8-5 mese, 4-0 giorno); nil se non è una data valida.
    static func dos(_ data: UInt16) -> DataModifica? {
        let anno = 1980 + Int(data >> 9)
        let mese = Int((data >> 5) & 0x0F)
        let giorno = Int(data & 0x1F)
        guard data != 0, (1...12).contains(mese), (1...31).contains(giorno) else { return nil }
        return .locale(anno: anno, mese: mese, giorno: giorno)
    }

    static func di(_ v: VoceZip) -> DataModifica? {
        if let u = v.modificaUnix { return .istante(u) }
        return dos(v.dataDOS)
    }
}

public enum StatoArchivio: String, Codable, Sendable {
    case integro
    /// Manca la parte finale: si sono recuperati solo i file interi all'inizio.
    case troncato
    /// Non si legge affatto (non è uno zip, elenco rovinato, più dischi…).
    case illeggibile
}

/// Scheda di uno zip trovato nella cartella.
public struct SchedaArchivio: Codable, Sendable {
    /// Percorso relativo alla cartella scelta.
    public let nome: String
    public let dimensioneSuDisco: UInt64
    public var stato: StatoArchivio = .integro
    public var motivo: String?
    public var voci = 0
    public var file = 0
    public var cartelle = 0
    public var dimensioneEstratta: UInt64 = 0
    public var zip64 = false
    public var nomiASCII = 0
    public var nomiUTF8ConFlag = 0
    public var nomiUTF8SenzaFlag = 0
    public var nomiCampoUnicode = 0
    public var nomiCP437 = 0
    public var vociCifrate = 0
    public var vociMetodoNonGestito = 0
    /// Solo per gli zip troncati: quanti file si sono potuti recuperare.
    public var vociRecuperate: Int?
}

public struct Inventario: Sendable {
    public let cartella: URL
    public var archivi: [SchedaArchivio] = []
    public var elementi: [Elemento] = []
    public var cartelleSciolte = 0
    /// File di sistema ignorati (.DS_Store, ._*), collegamenti simbolici.
    public var ignorati: [String] = []
    /// Segnaposto di iCloud Drive (file «solo online», non scaricati sul disco).
    public var segnapostoICloud: [String] = []
    /// Nomi degli zip che esistono solo su iCloud Drive (segnaposto «.nome.zip.icloud»). Non sono sul disco, ma
    /// l'esportazione c'è: contano come parti presenti, altrimenti il programma dice «manca la parte» per errore.
    public var zipSegnaposto: [String] = []
    /// Librerie di Foto (.photoslibrary) trovate: non si aprono nella versione 1.
    public var librerieFoto: [String] = []
    public var parti: [SequenzaParti] = []
    public var percorsiDoppi = PercorsiDoppi()
    /// Cartelle con un RISULTATO del programma (dentro c'è «.riordino/esecuzione.json»: una copia nuova o un riordino
    /// sul posto). Non si contano nel backup: un backup riordinato non deve essere riconosciuto due volte.
    public var risultati: [String] = []

    /// Lo stesso percorso compare in più zip.
    public struct PercorsiDoppi: Codable, Sendable {
        /// Stesso contenuto (stessa dimensione e CRC): copie innocue.
        public var uguali = 0
        /// Contenuto diverso: estraendo tutto nella stessa cartella uno coprirebbe l'altro.
        public var diversi = 0
        public var esempi: [String] = []
    }

    /// Crea l'inventario della cartella. Non scrive nulla.
    public static func crea(cartella: URL) throws -> Inventario {
        var inv = Inventario(cartella: cartella)
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: cartella.path, isDirectory: &isDir), isDir.boolValue else {
            throw ErroreAnalisi.cartellaInesistente(cartella.path)
        }
        guard let giro = FileManager.default.enumerator(atPath: cartella.path) else {
            throw ErroreAnalisi.cartellaIlleggibile(cartella.path)
        }
        var sciolti: [(String, UInt64, Date?)] = []
        var zip: [(String, UInt64)] = []
        while let relativo = giro.nextObject() as? String {
            let attributi = giro.fileAttributes ?? [:]
            let tipo = attributi[.type] as? FileAttributeType
            let nome = Percorsi.nome(relativo)
            if tipo == .typeDirectory {
                if nome.lowercased().hasSuffix(".photoslibrary") {
                    inv.librerieFoto.append(relativo)
                    giro.skipDescendants()
                } else if nome == ".riordino" {
                    giro.skipDescendants()   // dati di lavoro del programma
                } else if Inventario.eRisultato(cartella.appendingPathComponent(relativo)) {
                    inv.risultati.append(relativo)   // risultato del programma: non è backup
                    giro.skipDescendants()
                } else {
                    inv.cartelleSciolte += 1
                }
                continue
            }
            guard tipo == .typeRegular else {
                inv.ignorati.append(relativo)   // collegamenti simbolici e file speciali: non si seguono
                continue
            }
            if nome == ".DS_Store" || nome.hasPrefix("._") {
                inv.ignorati.append(relativo)
                continue
            }
            if nome.hasPrefix("."), nome.lowercased().hasSuffix(".icloud") {
                inv.segnapostoICloud.append(relativo)
                // «.takeout-…-018.zip.icloud» è lo zip 018 non ancora scaricato: la parte c'è
                if let vero = Inventario.zipDelSegnaposto(nome) { inv.zipSegnaposto.append(vero) }
                continue
            }
            let dimensione = (attributi[.size] as? NSNumber)?.uint64Value ?? 0
            if Percorsi.estensione(nome) == "zip"
                ? !Inventario.eZipDellUtente(relativo, cartella: cartella)
                : SequenzaParti.forseZipInterrotto(nome) && Inventario.cominciaComeZip(cartella.appendingPathComponent(relativo)) {
                zip.append((relativo, dimensione))
            } else {
                sciolti.append((relativo, dimensione, attributi[.modificationDate] as? Date))
            }
        }
        // ordine fisso, qualunque sia il disco
        for (relativo, dimensione, data) in sciolti.sorted(by: { $0.0 < $1.0 }) {
            let nfc = Percorsi.nfc(relativo)
            inv.elementi.append(Elemento(percorso: relativo, percorsoNFC: nfc, nfd: !Percorsi.stessiScalari(relativo, nfc),
                                         dimensione: dimensione, crc: nil, archivio: nil, voce: nil, recuperato: false,
                                         modifica: data.map { .istante(Int64($0.timeIntervalSince1970.rounded(.down))) }))
        }
        for (relativo, dimensione) in zip.sorted(by: { $0.0 < $1.0 }) {
            inv.aggiungiArchivio(relativo: relativo, dimensione: dimensione)
        }
        // le parti da contare: gli zip sul disco e quelli solo su iCloud Drive (segnaposto). Un segnaposto rimasto
        // accanto allo zip già scaricato non è uno zip in più: non conta due volte (niente «parte doppia» per errore).
        let scaricati = inv.archivi.map { Percorsi.nome($0.nome) }
        inv.zipSegnaposto = Inventario.nonScaricati(inv.zipSegnaposto, scaricati: scaricati)
        inv.parti = SequenzaParti.trova(nomiZip: scaricati + inv.zipSegnaposto.map { Percorsi.nome($0) })
        inv.contaPercorsiDoppi()
        return inv
    }

    /// Il nome dello zip di un segnaposto di iCloud Drive («.takeout-…-018.zip.icloud» → «takeout-…-018.zip»);
    /// nil se il segnaposto non è di uno zip.
    static func zipDelSegnaposto(_ nome: String) -> String? {
        guard nome.hasPrefix("."), nome.lowercased().hasSuffix(".icloud") else { return nil }
        let vero = String(nome.dropFirst().dropLast(".icloud".count))
        return Percorsi.estensione(vero) == "zip" ? vero : nil
    }

    /// Gli zip solo su iCloud Drive che non sono già sul disco. Il segnaposto di uno zip che c'è già (stesso nome, o la
    /// stessa parte della stessa esportazione scaricata con un altro nome, per esempio «… (1).zip») non manca: se
    /// contasse, il programma direbbe «parte doppia» o «zip solo su iCloud Drive» per errore.
    static func nonScaricati(_ segnaposto: [String], scaricati: [String]) -> [String] {
        /// La parte di un'esportazione (tipo, nome comune, totale, numero); nil se il nome non segue uno schema noto.
        func parte(_ nome: String) -> String? {
            guard let s = SequenzaParti.trova(nomiZip: [nome]).first, let n = s.trovate.first else { return nil }
            return "\(s.tipo.rawValue)|\(s.prefisso.lowercased())|\(s.totaleDichiarato ?? 0)|\(n)"
        }
        let nomi = Set(scaricati.map { Percorsi.nfc($0).lowercased() })
        let parti = Set(scaricati.compactMap { parte($0) })
        return segnaposto.filter { z in
            let nome = Percorsi.nome(z)
            if nomi.contains(Percorsi.nfc(nome).lowercased()) { return false }
            if let k = parte(nome), parti.contains(k) { return false }
            return true
        }
    }

    /// Uno zip che è un documento dell'utente e non un pezzo del backup: sta già dentro la cartella di un servizio di un
    /// Takeout estratto (di solito Drive) e non ha il nome di una parte. Si tratta come ogni altro file: non si apre e si
    /// tiene intero. Gli zip accanto alle cartelle si aprono, qualunque nome abbiano.
    static func eZipDellUtente(_ relativo: String, cartella: URL) -> Bool {
        var c = Percorsi.componenti(Percorsi.nfc(relativo))
        let nome = c.removeLast()
        guard !SequenzaParti.eNomeTakeout(nome), !SequenzaParti.eNomeICloud(nome) else { return false }
        if c.contains(where: { NomiGoogle.servizioDrive.contains($0) }) { return true }
        c.insert(Percorsi.nfc(cartella.lastPathComponent), at: 0)
        guard let r = c.firstIndex(where: NomiGoogle.eRadiceTakeout) else { return false }
        return c.count > r + 1
    }

    /// Il file comincia come uno zip (firma del primo file)? Solo lettura.
    static func cominciaComeZip(_ url: URL) -> Bool {
        guard let f = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? f.close() }
        return (try? f.read(upToCount: 4)) == Data([0x50, 0x4B, 0x03, 0x04])
    }

    /// Vero se la cartella è un risultato del programma (copia nuova o riordino sul posto). Solo lettura.
    public static func eRisultato(_ cartella: URL) -> Bool {
        var st = stat()
        let segno = cartella.appendingPathComponent(".riordino").appendingPathComponent("esecuzione.json").path
        return lstat(segno, &st) == 0 && (st.st_mode & S_IFMT) == S_IFREG
    }

    private mutating func aggiungiArchivio(relativo: String, dimensione: UInt64) {
        let indice = archivi.count
        var scheda = SchedaArchivio(nome: relativo, dimensioneSuDisco: dimensione)
        let url = cartella.appendingPathComponent(relativo)
        var voci: [VoceZip] = []
        do {
            let lettore = try LettoreZip(url: url)
            do {
                let indiceZip = try lettore.leggiIndice()
                voci = indiceZip.voci
                scheda.zip64 = indiceZip.zip64
            } catch ErroreZip.troncato {
                let recupero = lettore.recuperaVoci()
                voci = recupero.voci
                scheda.stato = .troncato
                scheda.motivo = "il file è incompleto: manca la parte finale (\(recupero.motivoFine))"
                scheda.vociRecuperate = recupero.voci.filter { !$0.eCartella }.count
            }
        } catch let e as ErroreZip {
            scheda.stato = .illeggibile
            scheda.motivo = e.description
        } catch {
            scheda.stato = .illeggibile
            scheda.motivo = error.localizedDescription
        }
        for v in voci {
            scheda.voci += 1
            switch v.codifica {
            case .ascii: scheda.nomiASCII += 1
            case .utf8ConFlag: scheda.nomiUTF8ConFlag += 1
            case .utf8SenzaFlag: scheda.nomiUTF8SenzaFlag += 1
            case .campoUnicode: scheda.nomiCampoUnicode += 1
            case .cp437: scheda.nomiCP437 += 1
            }
            if v.eCartella { scheda.cartelle += 1; continue }
            scheda.file += 1
            scheda.dimensioneEstratta += v.dimensione
            if v.cifrata { scheda.vociCifrate += 1 }
            if !v.metodoGestito { scheda.vociMetodoNonGestito += 1 }
            let nfc = Percorsi.nfc(v.nome)
            elementi.append(Elemento(percorso: v.nome, percorsoNFC: nfc, nfd: !Percorsi.stessiScalari(v.nome, nfc),
                                     dimensione: v.dimensione, crc: v.crc, archivio: indice, voce: v,
                                     recuperato: scheda.stato == .troncato, modifica: DataModifica.di(v)))
        }
        archivi.append(scheda)
    }

    /// Conta i percorsi che compaiono in più di uno zip.
    private mutating func contaPercorsiDoppi() {
        var perPercorso: [String: [Int]] = [:]
        for (i, e) in elementi.enumerated() where e.archivio != nil {
            perPercorso[e.percorsoNFC, default: []].append(i)
        }
        for (percorso, indici) in perPercorso.sorted(by: { $0.key < $1.key }) where indici.count > 1 {
            let primo = elementi[indici[0]]
            let tuttiUguali = indici.allSatisfy { elementi[$0].dimensione == primo.dimensione && elementi[$0].crc == primo.crc }
            if tuttiUguali { percorsiDoppi.uguali += 1 } else { percorsiDoppi.diversi += 1 }
            if percorsiDoppi.esempi.count < 5 { percorsiDoppi.esempi.append(percorso) }
        }
    }
}

public enum ErroreAnalisi: Error, CustomStringConvertible {
    case cartellaInesistente(String)
    case cartellaIlleggibile(String)

    public var description: String {
        switch self {
        case .cartellaInesistente(let p): return "La cartella «\(p)» non esiste o non è una cartella."
        case .cartellaIlleggibile(let p): return "Non riesco a leggere la cartella «\(p)»."
        }
    }
}

/// Piccoli aiuti per i percorsi scritti con «/».
public enum Percorsi {
    public static func nome(_ p: String) -> String {
        var s = Substring(p)
        while s.hasSuffix("/") { s = s.dropLast() }
        if let i = s.lastIndex(of: "/") { return String(s[s.index(after: i)...]) }
        return String(s)
    }

    public static func cartella(_ p: String) -> String {
        var s = Substring(p)
        while s.hasSuffix("/") { s = s.dropLast() }
        if let i = s.lastIndex(of: "/") { return String(s[..<i]) }
        return ""
    }

    public static func componenti(_ p: String) -> [String] {
        p.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
    }

    /// Estensione in minuscolo, senza punto («jpg»); vuota se non c'è.
    public static func estensione(_ nome: String) -> String {
        guard let i = nome.lastIndex(of: "."), i != nome.startIndex else { return "" }
        return String(nome[nome.index(after: i)...]).lowercased()
    }

    /// Nome senza l'ultima estensione.
    public static func radice(_ nome: String) -> String {
        guard let i = nome.lastIndex(of: "."), i != nome.startIndex else { return nome }
        return String(nome[..<i])
    }

    public static func nfc(_ s: String) -> String { s.precomposedStringWithCanonicalMapping }

    /// Swift considera uguali NFC e NFD: qui si confrontano i singoli caratteri Unicode.
    public static func stessiScalari(_ a: String, _ b: String) -> Bool {
        a.unicodeScalars.elementsEqual(b.unicodeScalars)
    }
}
