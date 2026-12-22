// Riassunti.swift
// Quello che la finestra mostra, già scritto in italiano semplice: la scheda «Cosa c'è nel tuo backup» (passo 2),
// le avvertenze del riordino sul posto (passo 3), l'albero del risultato (passo 5), i conti finali (passo 7) e
// l'annullamento. Solo lettura dei rapporti del motore: niente si calcola due volte in modo diverso.

import Foundation
import MotoreRiordino

// MARK: - la scheda del backup (passo 2)

public struct RigaScheda: Sendable, Equatable, Identifiable {
    public var id: String { titolo }
    /// Nome di un simbolo di sistema (SF Symbols) per la riga: solo un nome, l'immagine la disegna il Mac.
    public let simbolo: String
    public let titolo: String
    public let testo: String
}

public enum SchedaBackup {
    /// Le righe della scheda, nell'ordine: in totale, poi un servizio per riga.
    public static func righe(_ a: Analisi) -> [RigaScheda] {
        var r: [RigaScheda] = []
        let t = a.totale
        var totale: String
        if t.zip == 0 && t.file == 0 {
            totale = "Nessun file."
        } else {
            totale = Testo.conta(t.file, "file", "file")
            if t.zip > 0 {
                totale += " in " + Testo.conta(t.zip, "zip", "zip") + " (\(Testo.byte(t.byteZip)) compressi, circa "
                    + "\(Testo.byte(t.byteEstratti)) una volta estratti)"
                if t.fileSciolti > 0 { totale += "; \(Testo.conta(t.fileSciolti, "file sciolto", "file sciolti")) fuori dagli zip" }
            } else {
                totale += ", \(Testo.byte(t.byteEstratti))"
            }
            totale += "."
        }
        r.append(RigaScheda(simbolo: "shippingbox", titolo: "In totale", testo: totale))
        r.append(RigaScheda(simbolo: "questionmark.folder", titolo: "Che cos'è", testo: NomeTipo.frase(a.riconoscimento)))

        if let g = a.google {
            if let f = g.foto {
                var s = "\(Testo.numero(f.immagini)) foto e \(Testo.numero(f.video)) video"
                if let anni = anni(f.annoDa, f.annoA) { s += ", \(anni)" }
                s += ". " + Testo.conta(f.album, "album", "album")
                if f.copieInPiu > 0 { s += ", \(Testo.conta(f.copieInPiu, "foto in più copie", "foto in più copie"))" }
                s += "."
                r.append(RigaScheda(simbolo: "photo.on.rectangle", titolo: "Foto", testo: s))
            }
            if let p = g.posta {
                var s = Testo.conta(p.fileMbox, "casella di posta", "caselle di posta") + " (\(Testo.byte(p.byte)))"
                if let m = p.messaggi { s += ", \(Testo.conta(m, "messaggio", "messaggi"))" }
                if let anni = anni(p.annoDa, p.annoA) { s += ", \(anni)" }
                r.append(RigaScheda(simbolo: "envelope", titolo: "Posta", testo: s + "."))
            }
            if let d = g.drive {
                r.append(RigaScheda(simbolo: "doc", titolo: "Drive",
                                    testo: Testo.conta(d.file, "file", "file") + " (\(Testo.byte(d.byte)))."))
            }
            if !g.altriServizi.isEmpty {
                let nomi = g.altriServizi.map { $0.cartella }
                r.append(RigaScheda(simbolo: "square.grid.2x2", titolo: "Altri servizi",
                                    testo: Testo.elenco(nomi) + ": li copio così come sono, nella cartella «Altro»."))
            }
        }
        if let i = a.icloud {
            var s = "\(Testo.numero(i.immagini)) foto e \(Testo.numero(i.video)) video"
            if let anni = anni(i.annoDa, i.annoA) { s += ", \(anni)" }
            r.append(RigaScheda(simbolo: "photo.on.rectangle", titolo: "Foto e video", testo: s + "."))
            var altri: [String] = []
            if i.album > 0 { altri.append(Testo.conta(i.album, "album", "album")) }
            if i.livePhoto > 0 { altri.append(Testo.conta(i.livePhoto, "Live Photo", "Live Photo")) }
            if i.modificate > 0 { altri.append(Testo.conta(i.modificate, "foto modificata", "foto modificate")) }
            if i.nascoste > 0 { altri.append(Testo.conta(i.nascoste, "nascosta", "nascoste")) }
            if i.eliminate > 0 { altri.append(Testo.conta(i.eliminate, "eliminata di recente", "eliminate di recente")) }
            if !altri.isEmpty {
                r.append(RigaScheda(simbolo: "rectangle.stack", titolo: "Album e altro", testo: Testo.elenco(altri) + "."))
            }
        }
        return r
    }

    /// «Tutti i dettagli»: la scheda del motore, con il nome del tipo che usa la finestra (una cartella di foto
    /// qualsiasi non è «iCloud Foto»).
    public static func dettagli(_ a: Analisi) -> String {
        var testo = Scheda.testo(a)
        let r = a.riconoscimento
        guard r.tipo == .iCloudFoto, r.formaICloud == .cartellaFoto || r.formaICloud == .iCloudWeb else { return testo }
        testo = testo.replacingOccurrences(of: "\nTipo: iCloud Foto. ", with: "\nTipo: \(NomeTipo.di(r)). ")
        if r.formaICloud == .cartellaFoto {
            testo = testo.replacingOccurrences(of: "\nFoto di iCloud\n", with: "\nFoto e video\n")
        }
        return testo
    }

    /// I problemi da far vedere subito (gravi e avvisi), in parole semplici.
    public static func avvisi(_ a: Analisi) -> [String] {
        a.problemi.filter { $0.gravita != .info }
            .sorted { ($0.gravita == .grave ? 0 : 1) < ($1.gravita == .grave ? 0 : 1) }
            .map { $0.messaggio }
    }

    static func anni(_ da: Int?, _ a: Int?) -> String? {
        guard let da = da, let a = a else { return nil }
        return da == a ? "del \(da)" : "dal \(da) al \(a)"
    }
}

// MARK: - avvertenze del riordino sul posto (passo 3, spec § 9.3)

public enum Avvertenze {
    /// Le avvertenze da leggere prima di scrivere la parola. `ripristino` è la cartella dove tornerebbero i file degli
    /// zip tolti (la dice l'anteprima del motore).
    public static func sulPosto(procedura: Procedura, ripristino: String?, forma: FormaICloud? = nil) -> [String] {
        let cartella = ripristino ?? (procedura == .iCloudFoto ? "iCloud ripristinato" : "Takeout ripristinato")
        // gli zip di una cartella di foto qualsiasi non vengono da Apple né da Google
        let da = forma == .cartellaFoto ? "" : " scaricati da " + (procedura == .iCloudFoto ? "Apple" : "Google")
        return [
            "Lavoro direttamente sul tuo backup: i file vengono spostati nella cartella «\(Proposte.nomeSulPosto)», dentro il backup.",
            "Se il lavoro si interrompe (corrente, disco staccato, Mac spento), riprende da dove era rimasto.",
            "Con «Annulla tutto» i file tornano nella disposizione di prima.",
            "Ma gli zip svuotati e tolti non tornano zip: tornano i file che contenevano, identici, nella cartella "
                + "«\(cartella)». Se ti serve la copia esatta degli zip\(da), scegli «Copia nuova» "
                + "oppure tieni gli zip anche su un altro disco.",
            "Un difetto del disco durante il lavoro può rovinare i file che si stanno spostando. Con la copia nuova "
                + "questo rischio non c'è.",
        ]
    }
}

// MARK: - l'albero del risultato (passo 5)

public struct NodoAlbero: Sendable, Equatable, Identifiable {
    public var id: String { percorso }
    public let percorso: String
    public let nome: String
    /// File che verranno scritti qui dentro (a ogni livello sotto).
    public let file: Int
    public let byte: UInt64
    /// Collegamenti (album, viste per tipo e per contesto): non sono copie, non occupano spazio.
    public let collegamenti: Int
    public let figli: [NodoAlbero]
    /// Cartelle che non si mostrano per non allungare l'elenco.
    public let altre: Int

    /// «1.234 file, 2,3 GB» (più i collegamenti, se ci sono). Una cartella con soli collegamenti (gli album, le
    /// viste) dice solo «3 collegamenti», non «0 file».
    public var descrizione: String {
        var parti: [String] = []
        if file > 0 || collegamenti == 0 {
            var t = Testo.conta(file, "file", "file")
            if byte > 0 { t += ", \(Testo.byte(byte))" }
            parti.append(t)
        }
        if collegamenti > 0 { parti.append(Testo.conta(collegamenti, "collegamento", "collegamenti")) }
        return parti.joined(separator: "; ")
    }
}

public enum Albero {
    /// L'ordine delle prime cartelle del risultato (le altre dopo, in ordine di nome).
    static let ordine = [NomiRisultato.foto, NomiRisultato.posta, NomiRisultato.drive, NomiRisultato.documenti,
                         NomiRisultato.altro, NomiRisultato.daControllare]

    /// L'albero dei primi `livelli` del risultato, con i conti. Le cartelle nascoste (che cominciano con il punto,
    /// come i dati delle foto) si contano nella cartella che le contiene ma non si mostrano.
    public static func da(_ piano: Piano, livelli: Int = 2, figliMassimi: Int = 8) -> [NodoAlbero] {
        final class Grezzo {
            var file = 0
            var byte: UInt64 = 0
            var collegamenti = 0
            var figli: [String: Grezzo] = [:]
        }
        let radice = Grezzo()
        func aggiungi(_ percorso: String, file: Bool, byte: UInt64) {
            var nodo = radice
            let parti = percorso.split(separator: "/").map(String.init).dropLast()   // le cartelle, non il nome del file
            for parte in parti.prefix(livelli) {
                if parte.hasPrefix(".") { break }
                let figlio = nodo.figli[parte] ?? Grezzo()
                nodo.figli[parte] = figlio
                if file { figlio.file += 1; figlio.byte += byte } else { figlio.collegamenti += 1 }
                nodo = figlio
            }
        }
        for v in piano.file where v.a != nil && v.azione != .nessuna {
            aggiungi(v.a!, file: true, byte: v.dim)
        }
        for v in piano.viste { aggiungi(v.a, file: false, byte: 0) }

        func ordina(_ nomi: [String], primo: Bool) -> [String] {
            guard primo else { return nomi.sorted() }
            return nomi.sorted { a, b in
                let ia = ordine.firstIndex(of: a) ?? Int.max, ib = ordine.firstIndex(of: b) ?? Int.max
                return ia != ib ? ia < ib : a < b
            }
        }
        func nodi(_ g: Grezzo, percorso: String, primo: Bool) -> [NodoAlbero] {
            let nomi = ordina(Array(g.figli.keys), primo: primo)
            let mostrati = primo ? nomi : Array(nomi.prefix(figliMassimi))
            return mostrati.map { nome in
                let f = g.figli[nome]!
                let p = percorso.isEmpty ? nome : percorso + "/" + nome
                let sotto = nodi(f, percorso: p, primo: false)
                return NodoAlbero(percorso: p, nome: nome, file: f.file, byte: f.byte, collegamenti: f.collegamenti,
                                  figli: sotto, altre: max(0, f.figli.count - sotto.count))
            }
        }
        return nodi(radice, percorso: "", primo: true)
    }

    /// Le righe dei conti dell'anteprima (passo 5), in parole semplici.
    public static func conti(_ piano: Piano) -> [String] {
        let c = piano.conti
        var r: [String] = []
        r.append("Nel backup: \(Testo.conta(c.nelBackup.file, "file", "file")), \(Testo.byte(c.nelBackup.byte)) una volta estratti.")
        r.append("Da scrivere nel risultato: \(Testo.conta(c.daScrivere.file, "file", "file")), \(Testo.byte(c.daScrivere.byte)).")
        if c.risparmiatiDoppioni.file > 0 {
            r.append("Doppioni tenuti una volta sola: \(Testo.conta(c.risparmiatiDoppioni.file, "file", "file")), "
                     + "\(Testo.byte(c.risparmiatiDoppioni.byte)) risparmiati.")
        }
        let viste = c.viste.values.reduce(0, +)
        if viste > 0 {
            r.append("Collegamenti per album e viste: \(Testo.numero(viste)) (non sono copie e non occupano spazio).")
        }
        let daControllare = c.perDestino[TipoDestino.nonRiconosciuto.rawValue]?.file ?? 0
        if daControllare > 0 {
            r.append("Da controllare: \(Testo.conta(daControllare, "file", "file")) che il programma non sa dove mettere, "
                     + "nella cartella «\(NomiRisultato.daControllare)», con il motivo.")
        }
        if c.illeggibili > 0 {
            r.append("Non si possono leggere: \(Testo.conta(c.illeggibili, "file", "file")) (sono nell'elenco dei problemi).")
        }
        if !c.tornano { r.append("Attenzione: i conti del piano non tornano. Non cominciare e segnala il problema.") }
        return r
    }
}

// MARK: - i conti finali (passo 7)

public struct FileDaControllare: Sendable, Equatable, Identifiable {
    public var id: String { percorso }
    public let percorso: String
    public let motivo: String
}

public struct ContiFinali: Sendable {
    public let titolo: String
    /// Vero se tutto è al suo posto e i conti tornano.
    public let completo: Bool
    public let prima: ContoFileByte
    public let dopo: ContoFileByte
    public let doppioni: ContoFileByte
    public let viste: Int
    public let tornano: Bool
    /// Altre righe in parole semplici (zip tolti, posta, spazio liberato…).
    public let righe: [String]
    public let daControllare: [FileDaControllare]
    public let destinazione: URL

    /// Il rapporto in parole, scritto dal motore.
    public var rapporto: URL {
        destinazione.appendingPathComponent(Recinto.cartellaLavoro).appendingPathComponent("rapporto.txt")
    }

    /// Quello che apre «Apri il rapporto»: la pagina nella cartella del risultato, se c'è; altrimenti il testo.
    public var rapportoDaAprire: URL {
        let pagina = destinazione.appendingPathComponent(RapportoHTML.nomeFile)
        return FileManager.default.fileExists(atPath: pagina.path) ? pagina : rapporto
    }

    public var righePrimaDopo: [String] {
        ["Prima: \(Testo.conta(prima.file, "file", "file")), \(Testo.byte(prima.byte)).",
         "Dopo: \(Testo.conta(dopo.file, "file", "file")), \(Testo.byte(dopo.byte))."]
    }

    public static func da(_ r: RapportoCopia) -> ContiFinali {
        let c = r.conti
        var righe: [String] = []
        if let p = r.posta, p.messaggi > 0 {
            righe.append("Posta: \(Testo.conta(p.messaggi, "messaggio", "messaggi")) divisi per anno, "
                         + "\(Testo.conta(p.allegati, "allegato", "allegati")) messi da parte.")
        }
        righe += r.problemi.filter { $0.gravita != .info }.map { $0.messaggio }
        return costruisci(c, completo: r.stato == .completa, righe: righe, voci: r.file, destinazione: r.destinazione)
    }

    public static func da(_ r: RapportoSulPosto) -> ContiFinali {
        let c = r.conti
        var righe: [String] = []
        righe.append("Spostati: \(Testo.conta(r.spostati.file, "file", "file")); estratti dagli zip: "
                     + "\(Testo.conta(r.estratti.file, "file", "file")).")
        if r.zipTolti.file > 0 {
            righe.append("Zip svuotati, controllati e tolti: \(Testo.numero(r.zipTolti.file)) "
                         + "(\(Testo.byte(r.zipTolti.byte)) liberati).")
        }
        let restano = r.zip.filter { $0.esito == .resta }
        for z in restano.prefix(10) {
            righe.append("Lo zip «\(z.nome)» resta dov'è: \(z.motivo ?? "il motivo è nel rapporto").")
        }
        if restano.count > 10 { righe.append("E altri \(restano.count - 10) zip restano: l'elenco è nel rapporto.") }
        if let p = r.posta, p.messaggi > 0 {
            righe.append("Posta: \(Testo.conta(p.messaggi, "messaggio", "messaggi")) divisi per anno.")
        }
        righe += r.problemi.filter { $0.gravita != .info }.map { $0.messaggio }
        return costruisci(c, completo: r.stato == .completo, righe: righe, voci: r.file, destinazione: r.destinazione)
    }

    /// I conti vengono dal rapporto del motore; senza conti (non dovrebbe succedere a lavoro finito) si mostra zero
    /// e «i conti non tornano».
    static func costruisci(_ c: ContiCopia?, completo: Bool, righe: [String], voci: [EsitoVoce],
                           destinazione: String) -> ContiFinali {
        let tornano = c?.tornano ?? false
        let daGuardare = daControllare(voci)
        return ContiFinali(titolo: titolo(completo: completo, tornano: tornano, daGuardare: daGuardare.count),
                           completo: completo && tornano,
                           prima: c?.prima ?? ContoFileByte(), dopo: c?.dopo ?? ContoFileByte(),
                           doppioni: c?.perEsito[EsitoFile.doppione.rawValue] ?? ContoFileByte(),
                           viste: c?.viste ?? 0, tornano: tornano, righe: righe, daControllare: daGuardare,
                           destinazione: URL(fileURLWithPath: destinazione))
    }

    /// Il titolo della schermata finale. Anche quando tutto è andato bene, se qualche file è finito in «Da
    /// controllare» (il programma non sapeva dove metterlo) lo dice subito, non solo in fondo all'elenco.
    static func titolo(completo: Bool, tornano: Bool, daGuardare: Int = 0) -> String {
        if completo && tornano {
            if daGuardare > 0 {
                return "Fatto: il backup è riordinato e i conti tornano. "
                    + "\(Testo.conta(daGuardare, "file è", "file sono")) da guardare in «\(NomiRisultato.daControllare)»."
            }
            return "Fatto: il backup è riordinato e i conti tornano."
        }
        return "Fatto, ma alcuni file sono da controllare."
    }

    static func daControllare(_ voci: [EsitoVoce]) -> [FileDaControllare] {
        voci.filter { $0.esito == .daControllare || $0.destino == .nonRiconosciuto }
            .map { FileDaControllare(percorso: $0.a ?? $0.da, motivo: $0.motivo ?? "") }
    }
}

// MARK: - riprova questi

public enum Riprova {
    /// Quante cose non riuscite il motore rifà rilanciando lo stesso lavoro: i file con un errore o non ancora fatti,
    /// i file della posta e, sul posto, gli zip rimasti per un controllo non tornato o non ancora svuotati. I doppioni
    /// seguono il file tenuto e i file che il programma non sa dove mettere sono già al loro posto: non si contano.
    /// 0 se il lavoro non è «da controllare».
    public static func quanti(_ e: EsitoLavoro) -> Int {
        switch e {
        case .copia(let r):
            guard r.stato == .daControllare else { return 0 }
            return file(r.file) + (r.posta?.prodottiDaControllare.count ?? 0)
        case .sulPosto(let r):
            guard r.stato == .daControllare else { return 0 }
            let zip = r.zip.filter { ($0.esito == .resta && $0.controllato) || $0.esito == .daFare }.count
            return file(r.file) + (r.posta?.prodottiDaControllare.count ?? 0) + zip
        case .annullamento, .inPausa, .errore:
            return 0
        }
    }

    static func file(_ voci: [EsitoVoce]) -> Int {
        voci.filter { ($0.esito == .daControllare || $0.esito == .nonFatto) && $0.destino != .doppione }.count
    }
}

// MARK: - annulla tutto

public struct RiassuntoAnnullamento: Sendable {
    public let titolo: String
    public let righe: [String]
    /// Vero se si può andare avanti (anteprima pronta) o se tutto è stato annullato.
    public let va: Bool

    public init(titolo: String, righe: [String], va: Bool) {
        self.titolo = titolo
        self.righe = righe
        self.va = va
    }

    /// L'anteprima: cosa toglierebbe «Annulla tutto», prima di confermare. Il backup non si tocca mai (copia nuova);
    /// sul posto i file tornano nel backup.
    public static func anteprima(_ r: RapportoAnnullamento) -> RiassuntoAnnullamento {
        guard r.stato == .anteprima else {
            return RiassuntoAnnullamento(titolo: "Non si può annullare", righe: [r.spiegazione], va: false)
        }
        let c = r.conti
        var righe: [String] = []
        if r.modalita == SulPosto.modalita {
            let rimettere = c.conto(.daRimettere), ricreare = c.conto(.daRicreare)
            righe.append("Rimetto nel backup, dove erano, \(Testo.conta(rimettere.file, "file", "file")) "
                         + "(\(Testo.byte(rimettere.byte))).")
            if ricreare.file > 0 { righe.append("Rifaccio \(Testo.conta(ricreare.file, "doppione", "doppioni")) che erano negli zip.") }
            if let cartella = r.ripristino {
                righe.append("I file degli zip già tolti tornano come file sciolti, nella cartella «\(cartella)».")
            }
        } else {
            let togliere = c.conto(.daTogliere)
            righe.append("Tolgo \(Testo.conta(togliere.file, "file", "file")) (\(Testo.byte(togliere.byte))) che il "
                         + "programma ha scritto nella copia.")
            righe.append("Il backup non si tocca: resta com'era.")
        }
        let daControllare = c.conto(.daControllare)
        if daControllare.file > 0 {
            righe.append("\(Testo.conta(daControllare.file, "file è cambiato", "file sono cambiati")) dopo il riordino: "
                         + "non li tocco, restano dove sono.")
        }
        righe.append("Quello che hai aggiunto tu nella cartella del risultato non si tocca.")
        return RiassuntoAnnullamento(titolo: "Cosa fa «Annulla tutto»", righe: righe, va: true)
    }

    /// Com'è andato l'annullamento.
    public static func fine(_ r: RapportoAnnullamento) -> RiassuntoAnnullamento {
        guard r.stato == .completo || r.stato == .daControllare else {
            return RiassuntoAnnullamento(titolo: "L'annullamento non è cominciato", righe: [r.spiegazione], va: false)
        }
        let c = r.conti
        var righe: [String] = []
        if r.modalita == SulPosto.modalita {
            righe.append("Rimessi nel backup: \(Testo.conta(c.conto(.rimesso).file, "file", "file")).")
        } else {
            righe.append("Tolti: \(Testo.conta(c.conto(.tolto).file, "file", "file")) (\(Testo.byte(c.conto(.tolto).byte))).")
        }
        let restati = c.conto(.daControllare).file
        if restati > 0 { righe.append("\(Testo.conta(restati, "file è rimasto", "file sono rimasti")): il perché è nel rapporto.") }
        let completo = r.stato == .completo
        return RiassuntoAnnullamento(titolo: completo ? "Annullato: tutto è come prima." : "Annullato, ma qualcosa è rimasto.",
                                     righe: righe, va: completo)
    }
}
