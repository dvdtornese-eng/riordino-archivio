// Registro.swift
// Il REGISTRO dell'esecuzione (spec § 9.5): `<destinazione>/.riordino/registro.jsonl`, solo aggiunte, una riga JSON
// per evento. Per ogni file: «intento» (scritto e portato sul disco PRIMA di toccare il file), «fatto» (il file ha
// il suo nome finale), «verificato» (riletto: l'impronta torna). Un errore è una riga «errore» con il motivo.
//
//   {"a":"Foto/2019/2019-07/IMG_1234.JPG","azione":"estrai","crc":"9a1f…","da":"takeout-…-003.zip!Takeout/…/IMG_1234.JPG",
//    "dim":2483112,"fase":"intento","n":1042,"parte":".riordino-parte-f1042","t":"2026-12-13T10:41:07Z"}
//   {"fase":"fatto","n":1042,"sha256":"…","t":"…"}
//   {"fase":"verificato","n":1042,"sha256":"…","t":"…"}
//
// `n` è il numero del file nel piano; le viste clonate usano `vista`, i file prodotti (Viste.html) `produci`.
// Le chiavi sono in ordine alfabetico (JSON sempre uguale a sé stesso). Il registro non si cancella mai da solo
// (§ 9.5 regola 5) e serve a riprendere e ad annullare.
//
// ANNULLAMENTO (passo 5, Annullatore.swift): le sue righe si aggiungono allo stesso registro, in fondo.
//   {"esecuzione":"…","fase":"annulla","t":"…"}                                   inizio (o ripresa) di un annullamento
//   {"a":"Foto/2019/2019-07/IMG_1234.JPG","dim":2483112,"fase":"togli","n":1042,"sha256":"…","t":"…"}
//   {"fase":"tolto","n":1042,"t":"…"}                                              intento di rimozione → rimosso
//   {"a":"…","fase":"tenuto","motivo":"…","n":1042,"t":"…"}                         non tolto, da controllare
//   {"a":"Foto/2019/.riordino-parte-f7","azione":"temporaneo","fase":"togli","t":"…"} (e «tolto»)
//   {"a":"Foto/2019/2019-07","azione":"cartella","fase":"tolto","t":"…"}            cartella vuota tolta
//   {"fase":"fine-annullamento","motivo":"completo","t":"…"}
// «togli» si porta sul disco PRIMA di togliere il file; «tolto» insieme alla riga dopo (se manca, alla ripresa si
// guarda il disco: il file non c'è più = tolto).
//
// RIORDINO SUL POSTO (passo 6, SulPosto.swift): stesse righe, più
//   {"esecuzione":"…","fase":"consenso","giro":"…","parola":"RIORDINA","t":"…"}  il consenso di questo giro (sul disco
//                                                                                 PRIMA di toccare qualunque file)
//   {"a":"Foto/…","azione":"sposta","da":"Takeout/…","dim":…,"fase":"intento","n":7,"sha256":"…","t":"…"}
//                                                                                 un file sciolto spostato (rinomina)
//   {"azione":"zip","da":"takeout-…-001.zip","dim":…,"fase":"togli","t":"…"}       uno zip svuotato e verificato che si
//   {"azione":"zip","da":"takeout-…-001.zip","fase":"tolto","t":"…"}               toglie (o «tenuto», con il motivo)
// e, per annullarlo (AnnullaSulPosto.swift):
//   {"a":"Takeout ripristinato","esecuzione":"…","fase":"annulla","t":"…"}       con la cartella dove tornano i file
//                                                                                 degli zip tolti
//   {"a":"Takeout/…/IMG.JPG","fase":"rimetti","n":7,"t":"…"} → {"fase":"rimesso","n":7,…}   un file che torna nel backup
//   {"a":"Takeout ripristinato/…","fase":"ricrea","n":28,"parte":"…","sha256":"…"} → «ricreato»   un doppione rifatto
// `a` delle righe «rimetti» e «ricrea» è un percorso NEL BACKUP (non nel risultato).
// Quando la persona ha controllato il risultato e l'ha accettato (Accettazione.swift):
//   {"esecuzione":"…","fase":"accettato","t":"…"}       vale finché non comincia un altro giro o un annullamento
//
// Portare sul disco: la riga «intento» subito (F_FULLFSYNC sul Mac), «fatto» insieme a «verificato» (una sola
// volta per file). Così: se c'è «verificato», il file era già intero sul disco; se c'è solo «intento», alla ripresa
// si guarda il disco (§ 9.5 regola 2). [DA VERIFICARE con la prova di carico, § 15.2 p. 5] se serve scaricare a
// gruppi (ogni N file) per la velocità sui dischi veri.

import Foundation

public enum FaseRegistro: String, Codable, Sendable {
    /// Inizio di un'esecuzione nuova.
    case avvio
    /// Ripresa di un'esecuzione interrotta.
    case ripresa
    case intento
    case fatto
    case verificato
    case errore
    /// Fine di un giro (anche con file da controllare).
    case fine
    /// Inizio (o ripresa) di un annullamento.
    case annulla
    /// Intento di rimozione: scritto e portato sul disco PRIMA di togliere il file.
    case togli
    /// Il file (o il temporaneo, o la cartella vuota) è stato tolto.
    case tolto
    /// Il file NON si è tolto (cambiato, sostituito, originale sparito…): il motivo è nella riga.
    case tenuto
    /// Fine di un giro di annullamento.
    case fineAnnullamento = "fine-annullamento"
    /// Sul posto: la parola di consenso di questo giro (spec § 9.3), scritta prima di toccare qualunque file.
    case consenso
    /// Annullamento sul posto: un file sta per tornare nel backup (portata sul disco PRIMA di spostarlo).
    case rimetti
    /// Il file è tornato nel backup.
    case rimesso
    /// Annullamento sul posto: un doppione di uno zip tolto sta per essere rifatto nel backup (copia del file tenuto).
    case ricrea
    /// Il doppione è stato rifatto e verificato.
    case ricreato
    /// La persona ha controllato il risultato e l'ha accettato: non cambia nulla nei file.
    case accettato
}

public struct RigaRegistro: Codable, Sendable, Equatable {
    /// Numero del file nel piano.
    public var n: Int?
    /// Numero della vista (viste fatte come cloni).
    public var vista: Int?
    /// Nome del file prodotto dal programma (Viste.html).
    public var produci: String?
    /// Ora, UTC.
    public var t: String
    public var fase: FaseRegistro
    /// estrai, copia, clona, produci.
    public var azione: String?
    public var da: String?
    public var a: String?
    public var dim: UInt64?
    public var crc: String?
    public var sha256: String?
    /// Nome del file temporaneo (nella stessa cartella di `a`).
    public var parte: String?
    public var motivo: String?
    /// Identità dell'esecuzione (righe avvio e ripresa).
    public var esecuzione: String?
    /// Identità del giro (sul posto: righe avvio, ripresa e consenso).
    public var giro: String?
    /// La parola di consenso scritta dall'utente (riga «consenso»).
    public var parola: String?

    public init(n: Int? = nil, vista: Int? = nil, produci: String? = nil, t: String, fase: FaseRegistro,
                azione: String? = nil, da: String? = nil, a: String? = nil, dim: UInt64? = nil, crc: String? = nil,
                sha256: String? = nil, parte: String? = nil, motivo: String? = nil, esecuzione: String? = nil,
                giro: String? = nil, parola: String? = nil) {
        self.n = n
        self.vista = vista
        self.produci = produci
        self.t = t
        self.fase = fase
        self.azione = azione
        self.da = da
        self.a = a
        self.dim = dim
        self.crc = crc
        self.sha256 = sha256
        self.parte = parte
        self.motivo = motivo
        self.esecuzione = esecuzione
        self.giro = giro
        self.parola = parola
    }

    /// Di quale operazione parla la riga (nil per avvio, ripresa, fine).
    public var chiave: ChiaveOperazione? {
        if let n = n { return .file(n) }
        if let v = vista { return .vista(v) }
        if let p = produci { return .prodotto(p) }
        return nil
    }

    /// Una riga che parla di un'operazione (file del piano, vista, file prodotto).
    init(_ k: ChiaveOperazione, t: String, fase: FaseRegistro, a: String? = nil, dim: UInt64? = nil,
         sha256: String? = nil, motivo: String? = nil) {
        self.init(t: t, fase: fase, a: a, dim: dim, sha256: sha256, motivo: motivo)
        switch k {
        case .file(let n): self.n = n
        case .vista(let v): self.vista = v
        case .prodotto(let p): self.produci = p
        }
    }
}

/// Un'operazione del registro: un file del piano, una vista clonata, un file prodotto.
public enum ChiaveOperazione: Hashable, Sendable {
    case file(Int)
    case vista(Int)
    case prodotto(String)

    /// Nome del temporaneo dell'operazione: corto, unico, sempre lo stesso per la stessa operazione.
    var nomeTemporaneo: String {
        switch self {
        case .file(let n): return Recinto.prefissoTemporaneo + "f\(n)"
        case .vista(let n): return Recinto.prefissoTemporaneo + "v\(n)"
        case .prodotto(let nome):
            let sha = SHA256.esadecimale(impronta: { var s = SHA256(); s.aggiungi(Array(nome.utf8)); return s.fine() }())
            return Recinto.prefissoTemporaneo + "p" + sha.prefix(12)
        }
    }
}

/// Lo stato di un'operazione secondo il registro (l'ultimo tentativo conta).
public struct StatoOperazione: Sendable, Equatable {
    /// Quante righe «intento» ci sono state: almeno una vuol dire che il programma ha toccato quel nome.
    public var tentativi = 0
    /// Il temporaneo dell'ultimo tentativo.
    public var parte: String?
    /// SHA-256 dell'ultimo «fatto» (dell'ultimo tentativo).
    public var fatto: String?
    /// SHA-256 dell'ultimo «verificato» (dell'ultimo tentativo).
    public var verificato: String?
    /// Motivo dell'ultimo errore (dell'ultimo tentativo).
    public var errore: String?
    /// Il file era già arrivato intero prima di un'interruzione (riconosciuto alla ripresa).
    public var ripreso = false

    // Dall'ultima riga «intento» (servono ad annullare):
    /// Dove si scriveva, nel risultato.
    public var a: String?
    /// Da dove (nel backup per i file; nel risultato per le viste clonate).
    public var da: String?
    public var dim: UInt64?
    public var crc: String?
    /// Tutti i temporanei usati, uno per nome (di solito è sempre lo stesso).
    public var parti: [String] = []
    /// Numero di riga (da 0) dell'ultimo «intento»: per percorrere il registro al contrario.
    public var ultimoIntento = 0
    /// L'azione dell'ultimo «intento» (estrai, copia, sposta, clona, produci).
    public var azione: String?
    /// SHA-256 scritta nell'«intento» (sul posto: l'impronta del file sciolto letta prima di spostarlo).
    public var impronta: String?

    // Annullamento:
    /// C'è un «togli» senza «tolto» (interruzione): alla ripresa si guarda il disco.
    public var togliInSospeso = false
    /// Il file scritto è stato tolto da un annullamento.
    public var tolto = false
    /// L'ultimo annullamento non l'ha tolto: il motivo.
    public var tenuto: String?

    // Annullamento sul posto:
    /// Dove torna il file, NEL BACKUP (riga «rimetti»).
    public var rimettiA: String?
    /// C'è un «rimetti» senza «rimesso» (interruzione): alla ripresa si guarda il disco.
    public var rimettiInSospeso = false
    /// Il file è tornato nel backup.
    public var rimesso = false
    /// Dove si rifà il doppione, NEL BACKUP (riga «ricrea»), e il suo temporaneo.
    public var ricreaA: String?
    public var ricreaParte: String?
    public var ricreaInSospeso = false
    /// Il doppione è stato rifatto e verificato.
    public var ricreato = false
}

/// Lo stato di uno zip del backup nel riordino sul posto (righe con `azione` «zip», per il nome `da`).
public struct StatoZip: Sendable, Equatable {
    /// C'è un «togli» senza «tolto» (interruzione): alla ripresa si guarda il disco.
    public var togliInSospeso = false
    public var tolto = false
    /// L'ultimo tentativo non l'ha tolto: il motivo.
    public var tenuto: String?
}

/// Lettura del registro (solo lettura: si legge il file, non si scrive nulla).
public struct LetturaRegistro: Sendable {
    public var righe: [RigaRegistro] = []
    /// Righe che non si leggono (di solito l'ultima, tagliata da un'interruzione).
    public var illeggibili = 0
    public var stati: [ChiaveOperazione: StatoOperazione] = [:]
    /// Quanti annullamenti sono cominciati (righe «annulla»).
    public var annullamenti = 0
    /// Percorso nel risultato → l'operazione che l'ha scritto (righe «intento»).
    public var scritti: [String: ChiaveOperazione] = [:]
    /// Le cartelle che stanno sopra un percorso scritto (la radice esclusa): le ha create il programma, perché la
    /// copia nuova parte da una cartella vuota.
    public var cartelle: Set<String> = []
    /// I temporanei nominati dalle righe «intento» («cartella/.riordino-parte-…»).
    public var temporanei: Set<String> = []
    /// Sul posto: i giri che hanno la riga «consenso».
    public var consensi: Set<String> = []
    /// Sul posto: zip del backup (percorso relativo al backup) → il suo stato.
    public var zip: [String: StatoZip] = [:]
    /// Annullamento sul posto: la cartella del backup dove tornano i file degli zip tolti (dalla prima riga «annulla»
    /// che la nomina).
    public var ripristino: String?
    /// Annullamento sul posto: i temporanei NEL BACKUP nominati dalle righe «ricrea».
    public var temporaneiNelBackup: Set<String> = []

    public init() {}

    public init(dati: Data) {
        let decodificatore = JSONDecoder()
        for riga in dati.split(separator: 0x0A, omittingEmptySubsequences: true) {
            guard let r = try? decodificatore.decode(RigaRegistro.self, from: Data(riga)) else {
                illeggibili += 1
                continue
            }
            aggiungi(r)
        }
    }

    /// Legge `<destinazione>/.riordino/registro.jsonl`, se c'è.
    public static func leggi(destinazione: URL) -> LetturaRegistro? {
        let url = destinazione.appendingPathComponent(Recinto.cartellaLavoro).appendingPathComponent(Registro.nomeFile)
        guard let dati = try? Data(contentsOf: url) else { return nil }
        return LetturaRegistro(dati: dati)
    }

    mutating func aggiungi(_ r: RigaRegistro) {
        let posizione = righe.count
        righe.append(r)
        if r.fase == .annulla {
            annullamenti += 1
            if ripristino == nil, let a = r.a { ripristino = a }
        }
        if r.fase == .consenso, let g = r.giro, r.parola == Registro.parolaConsenso { consensi.insert(g) }
        if r.azione == "zip", let z = r.da {
            var sz = zip[z] ?? StatoZip()
            switch r.fase {
            case .togli: sz.togliInSospeso = true; sz.tenuto = nil
            case .tolto: sz.togliInSospeso = false; sz.tolto = true; sz.tenuto = nil
            case .tenuto: sz.togliInSospeso = false; sz.tenuto = r.motivo ?? "non tolto"
            default: break
            }
            zip[z] = sz
            return
        }
        // le righe dei temporanei e delle cartelle tolti (annullamento) non hanno `n`, `vista` o `produci`
        guard let k = r.chiave else { return }
        var s = stati[k] ?? StatoOperazione()
        switch r.fase {
        case .intento:
            s.tentativi += 1
            s.parte = r.parte
            s.fatto = nil
            s.verificato = nil
            s.errore = nil
            s.ripreso = false
            s.a = r.a
            s.da = r.da
            s.dim = r.dim
            s.crc = r.crc
            s.ultimoIntento = posizione
            s.azione = r.azione
            s.impronta = r.sha256
            s.togliInSospeso = false
            s.tolto = false
            s.tenuto = nil
            if let a = r.a {
                scritti[a] = k
                let cartella = Percorsi.cartella(a)
                var c = cartella
                while !c.isEmpty, cartelle.insert(c).inserted { c = Percorsi.cartella(c) }
                if let p = r.parte {
                    if !s.parti.contains(p) { s.parti.append(p) }
                    temporanei.insert(cartella.isEmpty ? p : cartella + "/" + p)
                }
            }
        case .togli:
            s.togliInSospeso = true
            s.tenuto = nil
        case .tolto:
            s.togliInSospeso = false
            s.tolto = true
            s.tenuto = nil
        case .tenuto:
            s.togliInSospeso = false
            s.tenuto = r.motivo ?? "non tolto"
        case .fatto:
            s.fatto = r.sha256
            if r.motivo != nil { s.ripreso = true }
        case .verificato:
            s.verificato = r.sha256
            s.errore = nil
        case .errore:
            s.errore = r.motivo ?? "errore"
            s.verificato = nil
        case .rimetti:
            s.rimettiA = r.a
            s.rimettiInSospeso = true
            s.tenuto = nil
        case .rimesso:
            s.rimettiInSospeso = false
            s.rimesso = true
            s.tenuto = nil
        case .ricrea:
            s.ricreaA = r.a
            s.ricreaParte = r.parte
            s.ricreaInSospeso = true
            s.tenuto = nil
            if let a = r.a, let p = r.parte {
                let cartella = Percorsi.cartella(a)
                temporaneiNelBackup.insert(cartella.isEmpty ? p : cartella + "/" + p)
            }
        case .ricreato:
            s.ricreaInSospeso = false
            s.ricreato = true
            s.tenuto = nil
        case .avvio, .ripresa, .fine, .annulla, .fineAnnullamento, .consenso, .accettato:
            break
        }
        stati[k] = s
    }

    public func stato(_ k: ChiaveOperazione) -> StatoOperazione? { stati[k] }
}

/// Chi scrive il registro (sempre attraverso il Recinto).
public final class Registro {
    public static let nomeFile = "registro.jsonl"

    private let file: FileInAggiunta
    private let codificatore: JSONEncoder
    private let ore: ISO8601DateFormatter
    /// Quello che si è scritto in questo giro, aggiunto a quello letto all'inizio.
    public private(set) var lettura: LetturaRegistro

    init(recinto: Recinto, letto: LetturaRegistro) throws {
        file = try recinto.apriInAggiunta(Registro.nomeFile)
        codificatore = JSONEncoder()
        codificatore.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        ore = ISO8601DateFormatter()
        ore.formatOptions = [.withInternetDateTime]
        ore.timeZone = TimeZone(identifier: "UTC")
        lettura = letto
    }

    public func adesso() -> String { ore.string(from: Date()) }

    /// Aggiunge una riga; con `scarica` la porta sul disco prima di tornare.
    public func scrivi(_ riga: RigaRegistro, scarica: Bool) throws {
        var byte = [UInt8](try codificatore.encode(riga))
        byte.append(0x0A)
        try file.aggiungi(byte, scarica: scarica)
        lettura.aggiungi(riga)
    }
}

// MARK: - consenso (riordino sul posto)

/// Il consenso dell'utente a lavorare sul backup, GIÀ SCRITTO nel registro (riga «consenso», portata sul disco).
/// Si ottiene solo da `Registro.registraConsenso` (l'inizializzatore è visibile solo in questo file): chi toglie uno
/// zip (RimozioneControllata.togliZipSvuotato) lo chiede, così nessuno zip si toglie senza il consenso registrato.
public struct ConsensoRegistrato: Sendable {
    /// Il giro (l'invocazione del comando) a cui vale il consenso.
    public let giro: String
    let parola: String

    fileprivate init(giro: String, parola: String) {
        self.giro = giro
        self.parola = parola
    }
}

extension Registro {
    /// La parola che l'utente deve scrivere (spec § 9.3).
    public static let parolaConsenso = "RIORDINA"

    /// Scrive la riga «consenso» del giro e la porta sul disco. Solo con la parola esatta (maiuscole comprese).
    func registraConsenso(parola: String, esecuzione: String, giro: String) throws -> ConsensoRegistrato {
        guard parola == Registro.parolaConsenso else {
            throw NonTolto("la parola di consenso non è «\(Registro.parolaConsenso)»: non tocco nulla")
        }
        try scrivi(RigaRegistro(t: adesso(), fase: .consenso, esecuzione: esecuzione, giro: giro, parola: parola),
                   scarica: true)
        return ConsensoRegistrato(giro: giro, parola: parola)
    }
}
