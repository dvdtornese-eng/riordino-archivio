// RapportoHTML.swift
// «RAPPORTO.html» alla radice del risultato (spec § 12): la pagina che chiunque apre con un browser, anche dal
// telefono, per sapere com'è andata, che cosa guardare e cosa fare adesso. Sta tutta in un file (lo stile è dentro
// la pagina, niente script, niente da scaricare) e il suo contenuto dipende solo dal rapporto e dall'accettazione.
// È un file di SERVIZIO: non è un'operazione del registro e non entra in nessun conto. Il programma ricorda
// l'impronta dell'ultima pagina scritta (`.riordino/rapporto-html.json`) e riscrive o toglie solo quella: se
// l'utente la cambia, o al suo posto c'è un file suo, resta com'è.

import Foundation

public enum RapportoHTML {
    public static let nomeFile = "RAPPORTO.html"
    /// In `.riordino/`: le impronte dell'ultima pagina scritta dal programma.
    static let datoImpronta = "rapporto-html.json"
    /// Quante voci si mostrano in ogni elenco: la pagina deve aprirsi anche con un backup enorme.
    static let massimo = 200

    // MARK: - copia nuova

    public static func html(_ r: RapportoCopia, accettato: String?) -> [UInt8] {
        let testata: (titolo: String, tono: String)
        switch r.stato {
        case .rifiutata: testata = ("Copia non cominciata", "occhio")
        case .fermata: testata = ("Copia fermata prima della fine", "occhio")
        case .completa: testata = ("Copia finita: i file sono al loro posto e verificati", "bene")
        case .daControllare:
            testata = r.conti?.tornano == false ? ("I conti non tornano", "male")
                                                : ("Copia finita, con cose da controllare", "occhio")
        }
        var p: [String] = []
        inizio(&p, titolo: testata.titolo, tono: testata.tono, spiegazione: r.spiegazione, accettato: accettato)

        p.append("<h2>Cosa è stato fatto</h2>")
        p.append("<p>La copia mette in ordine i file in una cartella nuova: nel backup non si scrive, non si sposta e non "
                 + "si cancella nulla.</p>")
        luoghi(&p, [("Backup (mai toccato)", r.sorgente), ("Risultato", r.destinazione)])
        if r.ripresa { p.append("<p>Questo giro ha ripreso una copia cominciata prima.</p>") }

        conti(&p, r.conti)
        posta(&p, r.posta)
        daControllare(&p, file: r.file, viste: r.viste, messiDaParte: r.messiDaParte ?? [], posta: r.posta, zip: [],
                      estranei: r.fileEstranei, temporanei: r.temporaneiRimasti, problemi: r.problemi)
        nomiCambiati(&p, r.nomiCambiati ?? [])
        viste(&p, r.indiceViste)

        var passi: [String] = []
        if r.stato == .fermata {
            passi.append("Libera spazio, poi riprendi dal programma (o rilancia lo stesso comando): riparte da dove si era "
                         + "fermato.")
        } else if r.stato == .daControllare {
            passi.append("Guarda l'elenco «Da controllare». Con «Riprova questi» nel programma (o rilanciando lo stesso "
                         + "comando) si riprovano solo i file che non è riuscito a scrivere.")
        }
        passi.append("Apri la cartella del risultato e guarda che ci sia quello che ti aspetti.")
        if accettato == nil && r.conti?.tornano == true && (r.stato == .completa || r.stato == .daControllare) {
            passi.append(comeAccettare(r.destinazione))
        }
        passi.append("Tieni il backup finché non sei sicuro: il programma non l'ha toccato e non lo cancellerà.")
        passi.append("Per togliere quello che il programma ha scritto: «Annulla tutto» nel programma, oppure "
                     + "<code>riordino annulla --destinazione "
                     + "&quot;\(testo(r.destinazione))&quot;</code>")
        cosaFare(&p, passi)
        return fine(p)
    }

    // MARK: - riordino sul posto

    public static func html(_ r: RapportoSulPosto, accettato: String?) -> [UInt8] {
        let testata: (titolo: String, tono: String)
        switch r.stato {
        case .rifiutato: testata = ("Riordino non cominciato", "occhio")
        case .anteprima: testata = ("Anteprima: non è stato toccato nulla", "occhio")
        case .fermato: testata = ("Riordino fermato prima della fine", "occhio")
        case .completo: testata = ("Riordino finito: i file sono al loro posto e verificati", "bene")
        case .daControllare:
            testata = r.conti?.tornano == false ? ("I conti non tornano", "male")
                                                : ("Riordino finito, con cose da controllare", "occhio")
        }
        var p: [String] = []
        inizio(&p, titolo: testata.titolo, tono: testata.tono, spiegazione: r.spiegazione, accettato: accettato)

        p.append("<h2>Cosa è stato fatto</h2>")
        p.append("<p>Il riordino sul posto mette in ordine il backup dov'è: i file sciolti si spostano, quelli degli zip "
                 + "si estraggono, e uno zip si toglie solo dopo che tutto il suo contenuto è stato verificato.</p>")
        luoghi(&p, [("Backup", r.backup), ("Risultato", r.destinazione)])
        if r.ripresa { p.append("<p>Questo giro ha ripreso un riordino cominciato prima.</p>") }
        p.append("<ul>")
        p.append("<li>File spostati: <span data-conto=\"spostati-file\">\(Testo.numero(r.spostati.file))</span> "
                 + "(\(Testo.byte(r.spostati.byte)))</li>")
        p.append("<li>File estratti dagli zip: <span data-conto=\"estratti-file\">\(Testo.numero(r.estratti.file))</span> "
                 + "(\(Testo.byte(r.estratti.byte)))</li>")
        if r.doppioniSciolti.file > 0 {
            p.append("<li>Doppioni sciolti rimasti nel backup: \(Testo.numero(r.doppioniSciolti.file)) (un file sciolto non "
                     + "si cancella mai)</li>")
        }
        p.append("</ul>")

        conti(&p, r.conti)
        posta(&p, r.posta)
        daControllare(&p, file: r.file, viste: r.viste, messiDaParte: r.messiDaParte ?? [], posta: r.posta, zip: r.zip,
                      estranei: r.fileEstranei, temporanei: r.temporaneiRimasti, problemi: r.problemi)
        nomiCambiati(&p, r.nomiCambiati ?? [])
        zipDelBackup(&p, r.zip)
        viste(&p, r.indiceViste)

        var passi: [String] = []
        if r.stato == .fermato {
            passi.append("Libera spazio, poi riprendi dal programma (o rilancia lo stesso comando): riparte da dove si era "
                         + "fermato.")
        } else if r.stato == .daControllare {
            passi.append("Guarda l'elenco «Da controllare». Con «Riprova questi» nel programma (o rilanciando lo stesso "
                         + "comando) si riprovano solo quelli.")
        }
        passi.append("Apri la cartella del risultato e guarda che ci sia quello che ti aspetti.")
        if accettato == nil && r.conti?.tornano == true && (r.stato == .completo || r.stato == .daControllare) {
            passi.append(comeAccettare(r.destinazione))
        }
        passi.append("Non cancellare la cartella nascosta <code>.riordino</code>: serve per tornare indietro.")
        var indietro = "Per tornare a com'era prima: «Annulla tutto» nel programma, oppure "
            + "<code>riordino annulla --destinazione "
            + "&quot;\(testo(r.destinazione))&quot;</code>"
        if r.zipTolti.file > 0, let cartella = r.ripristino {
            indietro += " Gli zip tolti non tornano zip: tornano i loro file, identici, in «\(testo(cartella))»."
        }
        passi.append(indietro)
        cosaFare(&p, passi)
        return fine(p)
    }

    // MARK: - le parti della pagina

    private static let stile = """
    :root { --sfondo: #ffffff; --testo: #1c1c1e; --tenue: #56565e; --bordo: #d9d9de; --riquadro: #f5f5f7;
      --bene: #1d6b32; --occhio: #8a5300; --male: #a1261d; --collegamento: #0a58ca; }
    @media (prefers-color-scheme: dark) {
      :root { --sfondo: #141416; --testo: #ececf0; --tenue: #a4a4ad; --bordo: #34343a; --riquadro: #1f1f23;
        --bene: #6fd08c; --occhio: #f0b357; --male: #ff8a80; --collegamento: #7fb0ff; }
    }
    body { margin: 0; padding: 1rem; background: var(--sfondo); color: var(--testo); font: 16px/1.5 system-ui, sans-serif; }
    main { max-width: 46rem; margin: 0 auto; }
    h1 { font-size: 1.4rem; line-height: 1.3; }
    h2 { font-size: 1.1rem; margin-top: 2rem; border-bottom: 1px solid var(--bordo); padding-bottom: 0.3rem; }
    a { color: var(--collegamento); }
    li, p, code { overflow-wrap: anywhere; }
    li { margin-bottom: 0.4rem; }
    small { color: var(--tenue); }
    table { width: 100%; border-collapse: collapse; }
    th, td { text-align: left; vertical-align: top; padding: 0.4rem 0.3rem; border-bottom: 1px solid var(--bordo); }
    td { text-align: right; white-space: nowrap; }
    thead th { color: var(--tenue); font-weight: normal; }
    tbody th { font-weight: normal; }
    .riquadro { background: var(--riquadro); border-left: 0.3rem solid var(--bordo); border-radius: 0.4rem;
      padding: 0.2rem 1rem; margin: 1rem 0; }
    .bene { border-left-color: var(--bene); }
    .occhio { border-left-color: var(--occhio); }
    .male { border-left-color: var(--male); }
    """

    private static func inizio(_ p: inout [String], titolo: String, tono: String, spiegazione: String, accettato: String?) {
        p.append("<!DOCTYPE html>")
        p.append("<html lang=\"it\">")
        p.append("<head>")
        p.append("<meta charset=\"utf-8\">")
        p.append("<meta name=\"viewport\" content=\"width=device-width, initial-scale=1\">")
        p.append("<meta name=\"color-scheme\" content=\"light dark\">")
        p.append("<title>Rapporto del riordino</title>")
        p.append("<style>")
        p.append(stile)
        p.append("</style>")
        p.append("</head>")
        p.append("<body>")
        p.append("<main>")
        p.append("<h1>Rapporto del riordino</h1>")
        p.append("<div class=\"riquadro \(tono)\">")
        p.append("<p><strong>\(testo(titolo))</strong></p>")
        p.append("<p>\(testo(spiegazione))</p>")
        p.append("</div>")
        if let ora = accettato {
            let leggibile = ora.replacingOccurrences(of: "T", with: " alle ").replacingOccurrences(of: "Z", with: " (ora UTC)")
            p.append("<div class=\"riquadro bene\" id=\"accettazione\">")
            p.append("<p><strong>Risultato accettato</strong> il <time datetime=\"\(testo(ora))\">\(testo(leggibile))</time>.</p>")
            p.append("<p>Vuol dire solo che una persona ha controllato: per questo non è stato tolto nulla, si può ancora "
                     + "annullare e il backup non si cancella.</p>")
            p.append("</div>")
        }
    }

    private static func fine(_ p: [String]) -> [UInt8] {
        let chiusura = ["</main>", "</body>", "</html>"]
        return Array(((p + chiusura).joined(separator: "\n") + "\n").utf8)
    }

    private static func luoghi(_ p: inout [String], _ voci: [(String, String)]) {
        for (nome, percorso) in voci {
            p.append("<p>\(testo(nome)): <code>\(testo(percorso))</code></p>")
        }
    }

    private static func riga(_ p: inout [String], _ nome: String, _ chiave: String, _ conto: ContoFileByte) {
        p.append("<tr><th scope=\"row\">\(testo(nome))</th><td data-conto=\"\(chiave)-file\">\(Testo.numero(conto.file))</td>"
                 + "<td>\(Testo.byte(conto.byte))</td></tr>")
    }

    private static func conti(_ p: inout [String], _ conti: ContiCopia?) {
        guard let c = conti else { return }
        p.append("<h2>Prima e dopo</h2>")
        p.append("<table>")
        p.append("<thead><tr><th scope=\"col\">Che cosa</th><th scope=\"col\">File</th><th scope=\"col\">Dimensione</th></tr></thead>")
        p.append("<tbody>")
        riga(&p, "Prima: nel backup (dimensione una volta estratti)", "prima", c.prima)
        riga(&p, "Dopo: nel risultato, verificati", "dopo", c.dopo)
        let altri: [(String, EsitoFile)] = [("Doppioni identici, tenuti una volta", .doppione),
                                            ("Non si leggono nel backup", .nonEstraibile),
                                            ("Da controllare", .daControllare), ("Ancora da fare", .nonFatto)]
        for (nome, esito) in altri {
            if let conto = c.perEsito[esito.rawValue], conto.file > 0 { riga(&p, nome, esito.rawValue, conto) }
        }
        p.append("</tbody>")
        p.append("</table>")
        p.append("<p>Il backup occupava sul disco \(Testo.byte(c.primaSuDisco)).</p>")
        if !c.differenze.isEmpty {
            p.append("<p>Perché i byte non sono identici:</p>")
            p.append("<ul>")
            for d in c.differenze {
                let segno = d.byte >= 0 ? "in meno" : "in più"
                p.append("<li>\(Testo.byte(d.byte.magnitude)) \(segno): \(testo(d.motivo))"
                         + (d.file > 0 ? " (\(Testo.conta(d.file, "file", "file")))" : "") + "</li>")
            }
            p.append("</ul>")
        }
        if c.viste > 0 {
            p.append("<p>Viste (album, documenti per tipo, contesto): <span data-conto=\"viste\">\(Testo.numero(c.viste))</span>. "
                     + "Sono altri modi di vedere gli stessi file, senza copie in più.</p>")
        }
        if c.fileDellaPosta > 0 {
            p.append("<p>In più ci sono \(Testo.conta(c.fileDellaPosta, "file della posta", "file della posta")) "
                     + "(indice e allegati), che non erano nel backup come file a sé.</p>")
        }
        p.append(c.tornano ? "<p>I conti tornano: ogni file del backup ha il suo destino.</p>"
                           : "<p><strong>I conti NON tornano</strong>: qualche file non ha un destino o non è quello giusto. "
                             + "Non accettare il risultato.</p>")
    }

    private static func posta(_ p: inout [String], _ posta: RapportoPosta?) {
        guard let m = posta else { return }
        p.append("<h2>Posta</h2>")
        p.append("<ul>")
        p.append("<li>Messaggi: \(Testo.numero(m.messaggi))</li>")
        if m.allegati > 0 {
            p.append("<li>Allegati: \(Testo.numero(m.allegati)), in \(Testo.conta(m.allegatiDiversi, "file diverso", "file diversi"))</li>")
        }
        if let indice = m.indice {
            p.append("<li><a href=\"\(IndiceViste.collegamento(indice))\">Apri l'elenco dei messaggi</a></li>")
        }
        if let parte = m.daControllare {
            p.append("<li>Messaggi che non si leggono: \(Testo.numero(m.illeggibili)), copiati così come sono in "
                     + "<a href=\"\(IndiceViste.collegamento(parte))\">\(testo(parte))</a></li>")
        }
        p.append("</ul>")
    }

    /// Un elenco lungo si taglia alle prime voci: si dice quante ne restano e dove sono tutte.
    private static func elenco<T>(_ p: inout [String], _ voci: [T], _ riga: (T) -> String) {
        guard !voci.isEmpty else { return }
        p.append("<ul>")
        for v in voci.prefix(massimo) { p.append("<li>\(riga(v))</li>") }
        p.append("</ul>")
        if voci.count > massimo {
            p.append("<p>… e altri \(Testo.numero(voci.count - massimo)) (elenco completo in "
                     + "<code>\(Recinto.cartellaLavoro)/rapporto.json</code>).</p>")
        }
    }

    private static func daControllare(_ p: inout [String], file: [EsitoVoce], viste: [EsitoVistaCopia],
                                      messiDaParte: [VoceSpiegata], posta: RapportoPosta?, zip: [ZipSulPosto],
                                      estranei: [String], temporanei: [String], problemi: [Problema]) {
        var voci: [String] = []
        for e in file where e.esito == .daControllare {
            voci.append("<code>\(testo(e.a ?? e.da))</code><br><small>\(testo(e.motivo ?? "errore"))</small>")
        }
        for e in file where e.esito == .nonEstraibile {
            voci.append("<code>\(testo(e.da))</code><br><small>\(testo(e.motivo ?? "non si legge nel backup"))</small>")
        }
        for z in zip where z.esito == .resta && z.controllato {
            voci.append("Zip rimasto: <code>\(testo(z.nome))</code><br><small>\(testo(z.motivo ?? "un controllo non è tornato"))</small>")
        }
        for v in viste where !v.aPosto {
            voci.append("Vista: <code>\(testo(v.a))</code><br><small>\(testo(v.motivo ?? "il file che mostra non è nel risultato"))</small>")
        }
        for c in posta?.caselleSaltate ?? [] {
            voci.append("Casella di posta non letta: <code>\(testo(c))</code>")
        }
        for f in posta?.prodottiDaControllare ?? [] {
            voci.append("<code>\(testo(f.a))</code><br><small>\(testo(f.motivo))</small>")
        }
        let scritti = Set(file.filter { $0.esito == .scritto }.compactMap(\.a))
        for v in messiDaParte where scritti.contains(v.a) {
            voci.append("<a href=\"\(IndiceViste.collegamento(v.a))\">\(testo(v.a))</a><br><small>\(testo(v.perche))</small>")
        }
        for f in estranei {
            voci.append("<a href=\"\(IndiceViste.collegamento(f))\">\(testo(f))</a><br>"
                        + "<small>non viene dal programma: non l'ha toccato</small>")
        }
        for f in temporanei {
            voci.append("<code>\(testo(f))</code><br><small>file temporaneo rimasto: si toglie al prossimo giro</small>")
        }
        // gli avvisi che ripetono gli elenchi qui sopra, o che parlano di questa pagina, non servono
        let ripetuti: Set<String> = ["file-estranei", "temporanei-rimasti", "rapporto-html-non-salvato"]
        for a in problemi where a.gravita != .info && !ripetuti.contains(a.codice) {
            voci.append(testo(a.messaggio))
        }

        p.append("<h2>Da controllare (<span data-conto=\"da-controllare\">\(Testo.numero(voci.count))</span>)</h2>")
        let nonFatti = file.filter { $0.esito == .nonFatto }.count
        if nonFatti > 0 {
            p.append("<p>Ancora da fare: \(Testo.conta(nonFatti, "file", "file")). Riprendi dal programma, o rilancia lo stesso "
                     + "comando.</p>")
        }
        if voci.isEmpty { p.append("<p>Il programma non segnala niente da guardare.</p>") }
        elenco(&p, voci) { $0 }
    }

    private static func nomiCambiati(_ p: inout [String], _ voci: [VoceSpiegata]) {
        p.append("<h2>Nomi cambiati (<span data-conto=\"nomi-cambiati\">\(Testo.numero(voci.count))</span>)</h2>")
        if voci.isEmpty {
            p.append("<p>Nessun file ha un nome diverso da quello di prima.</p>")
            return
        }
        p.append("<p>Questi file nel risultato hanno un nome (o una cartella) che il programma ha dovuto cambiare.</p>")
        elenco(&p, voci) {
            "<code>\(testo($0.da))</code> → <code>\(testo($0.a))</code><br><small>\(testo($0.perche))</small>"
        }
    }

    private static func zipDelBackup(_ p: inout [String], _ zip: [ZipSulPosto]) {
        guard !zip.isEmpty else { return }
        let tolti = zip.filter { $0.esito == .tolto || $0.esito == .giaTolto }
        let rimasti = zip.filter { $0.esito != .tolto && $0.esito != .giaTolto }
        p.append("<h2>Zip tolti (<span data-conto=\"zip-tolti\">\(Testo.numero(tolti.count))</span>)</h2>")
        elenco(&p, tolti) { "<code>\(testo($0.nome))</code> (\(Testo.byte($0.dimensione)))" }
        p.append("<h2>Zip rimasti al loro posto (<span data-conto=\"zip-rimasti\">\(Testo.numero(rimasti.count))</span>)</h2>")
        elenco(&p, rimasti) {
            "<code>\(testo($0.nome))</code><br><small>\(testo($0.motivo ?? "non ancora svuotato"))</small>"
        }
    }

    private static func viste(_ p: inout [String], _ indice: String?) {
        guard let indice = indice else { return }
        p.append("<h2>Viste</h2>")
        p.append("<p><a href=\"\(IndiceViste.collegamento(indice))\">Apri l'indice delle viste</a> (album, documenti per "
                 + "tipo e anno, contesto).</p>")
    }

    private static func comeAccettare(_ destinazione: String) -> String {
        "Quando hai controllato, premi «Accetto il risultato» nel programma (oppure: <code>riordino accetta "
            + "--destinazione &quot;\(testo(destinazione))&quot;</code>). Si scrive solo che hai controllato: non toglie "
            + "nulla, non impedisce di annullare e non cancella il backup."
    }

    /// Le voci sono già HTML.
    private static func cosaFare(_ p: inout [String], _ passi: [String]) {
        p.append("<h2>Cosa fare adesso</h2>")
        p.append("<ul>")
        for v in passi { p.append("<li>\(v)</li>") }
        p.append("</ul>")
    }

    private static func testo(_ s: String) -> String { IndiceViste.testo(s) }

    // MARK: - scrittura

    /// Scrive la pagina alla fine di un giro. Restituisce il problema da mettere nel rapporto, se non l'ha scritta:
    /// mai un errore, il lavoro è fatto anche senza la pagina.
    static func salvaPagina(_ pagina: [UInt8], _ recinto: Recinto) -> Problema? {
        do {
            if try recinto.scriviRapportoHTML(pagina) { return nil }
            return Problema(gravita: .info, codice: "rapporto-html-non-toccato", messaggio:
                "«\(nomeFile)» c'è già e non è quello scritto dal programma: l'ho lasciato com'è. Il rapporto è in "
                + "\(Recinto.cartellaLavoro)/rapporto.txt.", quanti: 1)
        } catch {
            return Problema(gravita: .avviso, codice: "rapporto-html-non-salvato", messaggio:
                "Non sono riuscito a scrivere «\(nomeFile)»: \(error)", quanti: 1)
        }
    }
}

/// Le impronte dell'ultima pagina scritta dal programma (`.riordino/rapporto-html.json`).
struct ImprontePagina: Codable {
    let sha256: String
    /// La pagina di prima: se un'interruzione cade fra le due scritture, si riconosce anche lei.
    let precedente: String?
}
