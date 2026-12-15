// Anteprima.swift
// Il piano in italiano semplice (riordino anteprima): l'albero proposto in riassunto, con qualche
// esempio per cartella (non migliaia di righe), i file che nasceranno dopo, i conti, lo spazio e i problemi.
// Per l'elenco completo, file per file, c'è il JSON (riordino anteprima --json).

import Foundation

public enum Anteprima {
    /// Quante cartelle sotto la radice del risultato si aprono (Foto/2019/2019-07 = 3 livelli).
    public static let livelli = 3
    /// Quante sottocartelle con un nome qualsiasi (album, Archivio, Senza data…) si mostrano per cartella;
    /// le altre si riassumono in una riga.
    public static let sottocartelle = 10
    /// Le cartelle per data (2019, 2019-07…) possono essere tante: oltre questo numero si mostrano
    /// le prime due e le ultime due, e quelle in mezzo si riassumono in una riga.
    public static let cartelleData = 6
    /// Quanti nomi di file d'esempio per cartella.
    public static let esempi = 3

    public static func testo(_ p: Piano) -> String {
        var r: [String] = []
        r.append("Anteprima del riordino")
        r.append(String(repeating: "=", count: 22))
        r.append("Backup: \(p.sorgente)")
        r.append("Tipo: \(Scheda.nomeTipo(p.riconoscimento)).")
        if let d = p.destinazione { r.append("Destinazione: \(d.percorso)" + (d.esiste ? "" : " (non esiste ancora: verrà creata al riordino)")) }
        r.append("")

        guard p.pronto else {
            r.append(p.spiegazione)
            r.append("")
            r += sezioneProblemi(p.problemi)
            r.append(chiusura)
            return r.joined(separator: "\n") + "\n"
        }

        r.append("Le foto vanno in cartelle per " + descrizioneSchema(p.opzioni.schemaFoto)
                 + ", con le date nel fuso orario \(p.opzioni.fusoOrario).")
        r.append("")
        r.append("Come diventerebbe")
        r += albero(p).map { "  " + $0 }
        r.append("")

        if !p.daProdurre.isEmpty {
            r.append("Nasceranno nei passi successivi")
            for d in p.daProdurre { r.append("  \(d.a) — \(d.descrizione) (passo \(d.passo))") }
            r.append("")
        }

        r += sezioneConti(p.conti)
        r.append("Spazio")
        r.append("  " + p.spazio.spiegazione)
        r.append("")
        r += sezioneProblemi(p.problemi)
        r.append(chiusura)
        return r.joined(separator: "\n") + "\n"
    }

    static let chiusura = "Questa è solo un'anteprima: non ho scritto, spostato o cancellato nulla, né nel backup né nella destinazione."

    static func descrizioneSchema(_ s: SchemaFoto) -> String {
        switch s {
        case .anno: return "anno (Foto/AAAA)"
        case .annoMese: return "anno e mese (Foto/AAAA/AAAA-MM)"
        case .annoMeseGiorno: return "anno e giorno (Foto/AAAA/AAAA-MM-GG)"
        }
    }

    // MARK: - albero

    /// Una cartella del risultato: file che verranno scritti e collegamenti (viste), qui e sotto.
    final class Nodo {
        let nome: String
        var figli: [String: Nodo] = [:]
        /// Nomi dei file scritti direttamente qui, nell'ordine del piano.
        var nomiFile: [String] = []
        var nomiViste: [String] = []
        var file = 0
        var byte: UInt64 = 0
        var viste = 0

        init(nome: String) { self.nome = nome }

        func figlio(_ n: String) -> Nodo {
            if let f = figli[n] { return f }
            let f = Nodo(nome: n)
            figli[n] = f
            return f
        }
    }

    static func costruisci(_ p: Piano) -> Nodo {
        let radice = Nodo(nome: "")
        for v in p.file {
            guard let a = v.a else { continue }
            let c = Percorsi.componenti(a)
            var nodo = radice
            nodo.file += 1; nodo.byte += v.dim
            for cartella in c.dropLast() {
                nodo = nodo.figlio(cartella)
                nodo.file += 1; nodo.byte += v.dim
            }
            nodo.nomiFile.append(c.last ?? a)
        }
        for v in p.viste {
            let c = Percorsi.componenti(v.a)
            var nodo = radice
            nodo.viste += 1
            for cartella in c.dropLast() {
                nodo = nodo.figlio(cartella)
                nodo.viste += 1
            }
            nodo.nomiViste.append(c.last ?? v.a)
        }
        return radice
    }

    static func albero(_ p: Piano) -> [String] {
        let radice = costruisci(p)
        if radice.figli.isEmpty && radice.nomiFile.isEmpty { return ["(nessun file da scrivere)"] }
        // in cima le cartelle principali, nell'ordine della spec; poi le altre
        let principali = [NomiRisultato.foto, NomiRisultato.posta, NomiRisultato.drive, NomiRisultato.documenti,
                          NomiRisultato.altro, NomiRisultato.daControllare]
        let figli = radice.figli.values.sorted { a, b in
            let ia = principali.firstIndex(of: a.nome) ?? principali.count
            let ib = principali.firstIndex(of: b.nome) ?? principali.count
            return (ia, a.nome) < (ib, b.nome)
        }
        var righe: [String] = []
        if !radice.nomiFile.isEmpty { righe.append(radice.nomiFile.joined(separator: ", ")) }
        for figlio in figli { righe += righeDi(figlio, livello: 1) }
        return righe
    }

    /// Una cartella per data: il nome comincia con una cifra (2019, 2019-07, 2019-07-14).
    static func perData(_ n: Nodo) -> Bool { n.nome.first?.isNumber == true }

    /// Le sottocartelle in ordine di nome: prima quelle per data, poi le altre, alla fine quelle che
    /// iniziano con «.» (Foto/.metadati).
    static func ordinati(_ n: Nodo) -> [Nodo] {
        n.figli.values.sorted { a, b in
            func gruppo(_ x: Nodo) -> Int { x.nome.hasPrefix(".") ? 2 : (perData(x) ? 0 : 1) }
            return (gruppo(a), a.nome) < (gruppo(b), b.nome)
        }
    }

    static func riassunto(_ n: Nodo) -> String {
        var parti: [String] = []
        if n.file > 0 { parti.append("\(Testo.conta(n.file, "file", "file")), \(Testo.byte(n.byte))") }
        if n.viste > 0 { parti.append(Testo.conta(n.viste, "collegamento", "collegamenti")) }
        return parti.joined(separator: " + ")
    }

    static func righeDi(_ n: Nodo, livello: Int) -> [String] {
        let rientro = String(repeating: "  ", count: livello - 1)
        var righe = ["\(rientro)\(n.nome)/  — \(riassunto(n))"]
        let nascosta = n.nome.hasPrefix(".")
        // esempi dei nomi scritti qui (prima i file, poi i collegamenti)
        if !nascosta {
            let nomi = n.nomiFile + n.nomiViste
            if !nomi.isEmpty {
                var es = nomi.prefix(esempi).joined(separator: ", ")
                if nomi.count > esempi { es += " … e \(Testo.conta(nomi.count - esempi, "altro", "altri"))" }
                righe.append("\(rientro)  \(es)")
            }
        }
        let figli = ordinati(n)
        guard !figli.isEmpty else { return righe }
        if nascosta || livello >= livelli {
            righe.append("\(rientro)  dentro: \(Testo.conta(figli.count, "cartella", "cartelle")) ("
                         + figli.prefix(esempi).map { $0.nome + "/" }.joined(separator: ", ")
                         + (figli.count > esempi ? ", …)" : ")"))
            return righe
        }
        func riassumi(_ saltate: ArraySlice<Nodo>) {
            let file = saltate.reduce(0) { $0 + $1.file }
            let viste = saltate.reduce(0) { $0 + $1.viste }
            var cosa = Testo.conta(file, "file", "file")
            if viste > 0 { cosa += " + " + Testo.conta(viste, "collegamento", "collegamenti") }
            righe.append("\(rientro)  … \(Testo.conta(saltate.count, "altra cartella", "altre cartelle")) (\(cosa))")
        }
        // le cartelle per data: tutte se sono poche, altrimenti le prime due e le ultime due
        let date = figli.filter(perData)
        if date.count > cartelleData {
            for f in date.prefix(2) { righe += righeDi(f, livello: livello + 1) }
            riassumi(date.dropFirst(2).dropLast(2))
            for f in date.suffix(2) { righe += righeDi(f, livello: livello + 1) }
        } else {
            for f in date { righe += righeDi(f, livello: livello + 1) }
        }
        // le altre (album, Archivio, Senza data, .metadati…)
        let altre = figli.filter { !perData($0) }
        for f in altre.prefix(sottocartelle) { righe += righeDi(f, livello: livello + 1) }
        if altre.count > sottocartelle { riassumi(altre.dropFirst(sottocartelle)) }
        return righe
    }

    // MARK: - conti e problemi

    static func sezioneConti(_ c: Conti) -> [String] {
        var r = ["Conti"]
        r.append("  Nel backup: \(Testo.conta(c.nelBackup.file, "file", "file")), \(Testo.byte(c.nelBackup.byte)) una volta estratti.")
        let nomi: [(TipoDestino, String)] = [(.sistemato, "nel nuovo ordine"), (.metadati, "dati delle foto in Foto/.metadati"),
                                             (.doppione, "doppioni (tenuto un file solo)"), (.lasciatoComE, "copiati com'erano"),
                                             (.nonRiconosciuto, "da controllare o illeggibili")]
        for (t, nome) in nomi {
            let v = c.perDestino[t.rawValue] ?? ContoFileByte()
            guard v.file > 0 else { continue }
            r.append("    \(nome): \(Testo.conta(v.file, "file", "file")), \(Testo.byte(v.byte))")
        }
        let viste: [(TipoVista, String, String)] = [(.album, "negli album", "negli album"),
                                                    (.documenti, "nei documenti per tipo e anno", "nei documenti per tipo e anno"),
                                                    (.contesto, "per contesto", "per contesto"),
                                                    (.doppione, "al posto di un doppione", "al posto dei doppioni")]
        let pezzi = viste.compactMap { t, s, pl -> String? in
            let n = c.viste[t.rawValue] ?? 0
            return n > 0 ? "\(Testo.numero(n)) \(n == 1 ? s : pl)" : nil
        }
        if !pezzi.isEmpty { r.append("  Collegamenti (non occupano spazio): " + Testo.elenco(pezzi) + ".") }
        var scrivere = "  Da scrivere nella copia nuova: \(Testo.conta(c.daScrivere.file, "file", "file")), \(Testo.byte(c.daScrivere.byte))"
        if c.daEstrarre.file > 0 && c.daCopiare.file > 0 {
            scrivere += " (\(Testo.byte(c.daEstrarre.byte)) dagli zip, \(Testo.byte(c.daCopiare.byte)) da file sciolti)"
        }
        r.append(scrivere + ".")
        if c.ignorati > 0 {
            r.append("  Non fanno parte del backup e non li conto: \(Testo.conta(c.ignorati, "file di sistema o collegamento", "file di sistema o collegamenti")).")
        }
        r.append(c.tornano ? "  I conti tornano: ogni file del backup ha uno e un solo posto."
                           : "  I CONTI NON TORNANO: c'è un errore nel programma, non si può andare avanti.")
        r.append("")
        return r
    }

    static func sezioneProblemi(_ problemi: [Problema]) -> [String] {
        guard !problemi.isEmpty else { return [] }
        var r = ["Da sapere"]
        let ordinati = problemi.enumerated().sorted { a, b in
            (Scheda.ordine(a.element.gravita), a.offset) < (Scheda.ordine(b.element.gravita), b.offset)
        }.map(\.element)
        for p in ordinati {
            let segno: String
            switch p.gravita {
            case .grave: segno = "Grave:"
            case .avviso: segno = "Attenzione:"
            case .info: segno = "Nota:"
            }
            var riga = "  \(segno) \(p.messaggio)"
            if !p.esempi.isEmpty { riga += " Per esempio: " + p.esempi.prefix(esempi).map { "«\($0)»" }.joined(separator: ", ") + "." }
            r.append(riga)
        }
        r.append("")
        return r
    }
}
