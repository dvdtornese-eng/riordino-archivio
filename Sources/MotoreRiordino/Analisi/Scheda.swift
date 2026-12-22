// Scheda.swift
// La scheda «Cosa c'è nel tuo backup» in italiano semplice (spec § 7.3).

import Foundation

/// Aiuti per scrivere numeri e parole in italiano.
public enum Testo {
    /// «1 file», «3 messaggi».
    public static func conta(_ n: Int, _ singolare: String, _ plurale: String) -> String {
        "\(numero(n)) \(n == 1 ? singolare : plurale)"
    }

    /// 1234567 → «1.234.567».
    public static func numero(_ n: Int) -> String {
        let cifre = String(abs(n))
        var gruppi: [String] = []
        var fine = cifre.endIndex
        while fine > cifre.startIndex {
            let inizio = cifre.index(fine, offsetBy: -3, limitedBy: cifre.startIndex) ?? cifre.startIndex
            gruppi.insert(String(cifre[inizio..<fine]), at: 0)
            fine = inizio
        }
        return (n < 0 ? "-" : "") + gruppi.joined(separator: ".")
    }

    /// Byte in KB/MB/GB (multipli di 1000, come il Finder), con la virgola.
    public static func byte(_ b: UInt64) -> String {
        if b < 1000 { return "\(b) byte" }
        let unita = ["KB", "MB", "GB", "TB"]
        var valore = Double(b) / 1000
        var i = 0
        while valore >= 1000 && i < unita.count - 1 { valore /= 1000; i += 1 }
        var arrotondato = (valore * 10).rounded() / 10
        // 999.950 byte fanno «1 MB», non «1000 KB»
        if arrotondato >= 1000 && i < unita.count - 1 { i += 1; arrotondato = (valore / 100).rounded() / 10 }
        var s = String(format: "%.1f", arrotondato).replacingOccurrences(of: ".", with: ",")
        if s.hasSuffix(",0") { s.removeLast(2) }
        return "\(s) \(unita[i])"
    }

    /// ["1", "2", "4"] → «1, 2 e 4».
    public static func elenco(_ voci: [String]) -> String {
        guard voci.count > 1 else { return voci.first ?? "" }
        return voci.dropLast().joined(separator: ", ") + " e " + voci.last!
    }

    static func anni(_ da: Int?, _ a: Int?) -> String? {
        guard let da = da, let a = a else { return nil }
        return da == a ? "del \(da)" : "dal \(da) al \(a)"
    }
}

public enum Scheda {
    public static func testo(_ a: Analisi) -> String {
        var r: [String] = []
        r.append("Cosa c'è nel tuo backup")
        r.append(String(repeating: "=", count: 23))
        r.append("Cartella: \(a.cartella)")
        r.append("Tipo: \(nomeTipo(a.riconoscimento)). \(a.riconoscimento.spiegazione)")
        r.append("")

        let t = a.totale
        r.append("In totale")
        var totale = "  "
        if t.zip == 0 && t.file == 0 {
            totale += "nessun file."
        } else {
            if t.zip > 0 { totale += Testo.conta(t.zip, "zip", "zip") + ", \(Testo.byte(t.byteZip)) compressi, " }
            totale += "circa \(Testo.byte(t.byteEstratti)) " + (t.zip > 0 ? "una volta estratti" : "in tutto")
            totale += ", \(Testo.conta(t.file, "file", "file"))."
        }
        r.append(totale)
        if t.zip > 0 && t.fileSciolti > 0 {
            r.append("  Di questi, \(Testo.conta(t.fileSciolti, "file è sciolto", "file sono sciolti")) nella cartella (fuori dagli zip).")
        }
        r.append("")

        if let g = a.google { r += sezioniGoogle(g) }
        if let i = a.icloud { r += sezioneICloud(i, forma: a.riconoscimento.formaICloud) }

        if !a.problemi.isEmpty {
            r.append("Problemi trovati")
            for p in a.problemi.sorted(by: { ordine($0.gravita) < ordine($1.gravita) }) {
                let segno: String
                switch p.gravita {
                case .grave: segno = "Grave:"
                case .avviso: segno = "Attenzione:"
                case .info: segno = "Nota:"
                }
                r.append("  \(segno) \(p.messaggio)")
            }
            r.append("")
        }
        r.append("Questa è solo un'analisi: nella cartella non ho scritto, spostato o cancellato nulla.")
        return r.joined(separator: "\n") + "\n"
    }

    static func ordine(_ g: Problema.Gravita) -> Int {
        switch g { case .grave: return 0; case .avviso: return 1; case .info: return 2 }
    }

    static func nomeTipo(_ r: Riconoscimento) -> String {
        switch r.tipo {
        case .googleTakeout: return "Google Takeout"
        case .iCloudFoto: return r.formaICloud == .cartellaFoto ? "cartella di foto e video" : "iCloud Foto"
        case .misto: return "misto (Google e Apple insieme)"
        case .sconosciuto: return "non riconosciuto"
        case .vuoto: return "nessun backup"
        }
    }

    static func sezioniGoogle(_ g: RiepilogoGoogle) -> [String] {
        var r: [String] = []
        if let f = g.foto {
            r.append("Foto (cartella «\(f.cartella)»)")
            var riga = "  \(Testo.numero(f.immagini)) foto e \(Testo.numero(f.video)) video"
            if let anni = Testo.anni(f.annoDa, f.annoA) { riga += ", \(anni)" }
            r.append(riga + ".")
            var cartelle = [Testo.conta(f.cartelleAnno, "cartella per anno", "cartelle per anno"),
                            Testo.conta(f.album, "album", "album")]
            if f.inArchivio > 0 { cartelle.append("\(Testo.numero(f.inArchivio)) nell'Archivio") }
            if f.nelCestino > 0 { cartelle.append("\(Testo.numero(f.nelCestino)) nel Cestino") }
            if f.bloccate > 0 { cartelle.append("\(Testo.numero(f.bloccate)) nella cartella bloccata") }
            r.append("  " + Testo.elenco(cartelle) + ".")
            if f.copieInPiu > 0 || f.soloInAlbum > 0 {
                r.append("  \(Testo.conta(f.copieInPiu, "foto è una copia", "foto sono copie")) di una foto che c'è già in un'altra cartella; "
                         + "\(Testo.conta(f.soloInAlbum, "foto sta", "foto stanno")) solo in un album.")
            }
            let ab = f.abbinamento
            var dati = ["\(Testo.conta(ab.conDatiPropri, "ha il suo", "hanno il loro"))"]
            if ab.datiDellOriginale > 0 {
                dati.append("\(Testo.conta(ab.datiDellOriginale, "versione modificata usa", "versioni modificate usano")) quello dell'originale")
            }
            if ab.datiDellaFotoCompagna > 0 {
                dati.append("\(Testo.conta(ab.datiDellaFotoCompagna, "video di una Live Photo usa", "video di Live Photo usano")) quello della foto")
            }
            dati.append("\(Testo.numero(ab.senzaDati)) senza")
            r.append("  File di dati (JSON) con data e luogo: " + Testo.elenco(dati) + ".")
            r.append("")
        }
        if let p = g.posta {
            r.append("Posta (cartella «\(p.cartella)»)")
            var riga = "  \(Testo.conta(p.fileMbox, "file", "file")) di posta (mbox), \(Testo.byte(p.byte))"
            if let m = p.messaggi {
                riga += ": \(Testo.conta(m, "messaggio", "messaggi"))"
                if let anni = Testo.anni(p.annoDa, p.annoA) { riga += " \(anni)" }
                if let e = p.etichette { riga += ", \(Testo.conta(e, "etichetta", "etichette"))" }
            }
            r.append(riga + ".")
            r.append("")
        }
        if let d = g.drive {
            r.append("Drive (cartella «\(d.cartella)»)")
            r.append("  \(Testo.conta(d.file, "file", "file")) in \(Testo.conta(d.cartelle, "cartella", "cartelle")), \(Testo.byte(d.byte)).")
            let tipi = d.perTipo.sorted { ($1.value, $0.key) < ($0.value, $1.key) }.map { "\($0.key) \(Testo.numero($0.value))" }
            if !tipi.isEmpty { r.append("  Per tipo: " + tipi.joined(separator: ", ") + ".") }
            if d.nomiNumerati > 0 {
                r.append("  \(Testo.conta(d.nomiNumerati, "file ha", "file hanno")) lo stesso nome di un altro nella stessa cartella, con «(1)»: li terrò tutti.")
            }
            r.append("")
        }
        if !g.altriServizi.isEmpty {
            r.append("Altri servizi (li copierò così come sono in «Altro»)")
            for s in g.altriServizi {
                r.append("  \(s.cartella): \(Testo.conta(s.file, "file", "file")), \(Testo.byte(s.byte))" + (s.contenuto.map { " (\($0))" } ?? ""))
            }
            r.append("")
        }
        if g.fileFuoriTakeout > 0 {
            r.append((g.senzaTakeout ? "Fuori dai servizi di Google: " : "Fuori dalla cartella «Takeout»: ")
                     + "\(Testo.conta(g.fileFuoriTakeout, "file", "file")).")
            r.append("")
        }
        return r
    }

    static func sezioneICloud(_ i: RiepilogoICloud, forma: FormaICloud?) -> [String] {
        var r: [String] = [forma == .cartellaFoto ? "Foto e video" : "Foto di iCloud"]
        var riga = "  \(Testo.numero(i.immagini)) foto e \(Testo.numero(i.video)) video"
        if let anni = Testo.anni(i.annoDa, i.annoA) { riga += ", \(anni)" }
        r.append(riga + ".")
        if i.fileDettagli > 0 {
            var d = "  Elenco «Photo Details.csv»: \(Testo.conta(i.fileDettagli, "file", "file")), \(Testo.conta(i.righeDettagli, "riga", "righe"))"
            if let c = i.conRiga, let s = i.senzaRiga {
                d += "; \(Testo.conta(c, "foto ha la sua riga", "foto hanno la loro riga")), \(Testo.numero(s)) no"
            }
            r.append(d + ".")
            r.append("  \(Testo.conta(i.preferite, "preferita", "preferite")), \(Testo.conta(i.nascoste, "nascosta", "nascoste")), "
                     + "\(Testo.conta(i.eliminate, "eliminata", "eliminate")) (secondo l'elenco).")
        }
        if i.album > 0 || i.ricordi > 0 {
            r.append("  \(Testo.conta(i.album, "album", "album")) (\(Testo.conta(i.vociAlbum, "voce", "voci"))), \(Testo.conta(i.ricordi, "ricordo", "ricordi")).")
        }
        var extra: [String] = []
        if i.modificate > 0 { extra.append(Testo.conta(i.modificate, "versione modificata (IMG_E…) accanto all'originale", "versioni modificate (IMG_E…) accanto all'originale")) }
        if i.aae > 0 { extra.append(Testo.conta(i.aae, "file di modifica (.AAE)", "file di modifica (.AAE)")) }
        if i.livePhoto > 0 { extra.append(Testo.conta(i.livePhoto, "Live Photo (foto e video)", "Live Photo (foto e video)")) }
        if i.inCartelleAnnoMeseGiorno > 0 { extra.append("\(Testo.numero(i.inCartelleAnnoMeseGiorno)) in cartelle anno/mese/giorno") }
        if !extra.isEmpty { r.append("  " + Testo.elenco(extra) + ".") }
        r.append("")
        return r
    }
}
