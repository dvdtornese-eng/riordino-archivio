// IndiceViste.swift
// «Viste.html» alla radice del risultato (spec D4): l'indice cliccabile di tutte le viste del piano (album,
// documenti per tipo e anno, per contesto, posto dei doppioni). Ogni riga porta, con un collegamento relativo,
// al file VERO, che nel risultato sta una volta sola: le viste non si copiano mai.
// Si apre con qualunque browser, su qualunque computer, anche da un disco exFAT o di rete.
// Il contenuto dipende solo dal piano (niente date o percorsi assoluti): lo stesso piano dà lo stesso file.

import Foundation

enum IndiceViste {
    static func titolo(_ t: TipoVista) -> String {
        switch t {
        case .album: return "Album"
        case .documenti: return "Documenti per tipo e anno"
        case .contesto: return "Documenti per contesto"
        case .doppione: return "Posti dei file uguali (doppioni tenuti una volta)"
        }
    }

    static func html(piano: Piano) -> [UInt8] {
        var r: [String] = []
        r.append("<!DOCTYPE html>")
        r.append("<html lang=\"it\">")
        r.append("<head>")
        r.append("<meta charset=\"utf-8\">")
        r.append("<meta name=\"viewport\" content=\"width=device-width, initial-scale=1\">")
        r.append("<title>Viste del riordino</title>")
        r.append("</head>")
        r.append("<body>")
        r.append("<h1>Viste del riordino</h1>")
        r.append("<p>Le viste mostrano gli stessi file in un altro ordine: per album, per tipo e anno, per contesto. "
                 + "Non sono copie: ogni riga porta al file vero, che nel risultato c’è una volta sola. "
                 + "Sui dischi che sanno fare i cloni (APFS, sul Mac) le viste sono anche nelle loro cartelle, "
                 + "come cloni che non occupano spazio; sugli altri dischi ci sono solo qui.</p>")
        r.append("<p>Viste in tutto: \(Testo.numero(piano.viste.count)).</p>")
        for tipo in TipoVista.allCases {
            let viste = piano.viste.filter { $0.tipo == tipo }
            guard !viste.isEmpty else { continue }
            r.append("<h2>\(testo(titolo(tipo))) (\(Testo.numero(viste.count)))</h2>")
            let perCartella = Dictionary(grouping: viste) { Percorsi.cartella($0.a) }
            for cartella in perCartella.keys.sorted() {
                r.append("<h3>\(testo(cartella.isEmpty ? "(radice)" : cartella))</h3>")
                r.append("<ul>")
                for v in perCartella[cartella]!.sorted(by: { ($0.a, $0.n) < ($1.a, $1.n) }) {
                    guard v.di >= 1, v.di <= piano.file.count, let vero = piano.file[v.di - 1].a else { continue }
                    r.append("<li data-vista=\"\(v.n)\" data-di=\"\(v.di)\"><a href=\"\(collegamento(vero))\">"
                             + "\(testo(Percorsi.nome(v.a)))</a> — <span>\(testo(vero))</span></li>")
                }
                r.append("</ul>")
            }
        }
        r.append("</body>")
        r.append("</html>")
        return Array((r.joined(separator: "\n") + "\n").utf8)
    }

    /// Collegamento relativo alla radice del risultato: «./Foto/2022/2022-08/Caff%C3%A8%20al%20bar.jpg».
    /// Ogni nome è codificato byte per byte (UTF-8), tranne lettere e cifre inglesi e «-._~».
    static func collegamento(_ relativo: String) -> String {
        "./" + Percorsi.componenti(relativo).map(codifica).joined(separator: "/")
    }

    static func codifica(_ nome: String) -> String {
        var s = ""
        for b in nome.utf8 {
            switch b {
            case 0x30...0x39, 0x41...0x5A, 0x61...0x7A, 0x2D, 0x2E, 0x5F, 0x7E:
                s.unicodeScalars.append(Unicode.Scalar(b))
            default:
                s += String(format: "%%%02X", b)
            }
        }
        return s
    }

    /// Testo sicuro dentro l'HTML.
    static func testo(_ s: String) -> String {
        var r = ""
        for c in s {
            switch c {
            case "&": r += "&amp;"
            case "<": r += "&lt;"
            case ">": r += "&gt;"
            case "\"": r += "&quot;"
            case "'": r += "&#39;"
            default: r.append(c)
            }
        }
        return r
    }
}
