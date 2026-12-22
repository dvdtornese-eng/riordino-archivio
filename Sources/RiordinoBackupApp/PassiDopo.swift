// PassiDopo.swift
// I passi 4-7: dove va il risultato (con le opzioni), l'anteprima (albero e conti), il lavoro con avanzamento e pausa,
// la fine con i conti prima/dopo, i file da controllare («Riprova questi»), «Apri la cartella», «Apri il rapporto»,
// «Accetto il risultato» e «Annulla tutto».
// Nessun bottone cancella il backup: «Annulla tutto» toglie solo quello che il programma ha scritto (copia nuova) o
// rimette i file dove erano (sul posto), e chiede conferma dopo aver mostrato cosa farà.

import SwiftUI
import AppKit
import GuidaRiordino
import MotoreRiordino

// MARK: - passo 4: dove va il risultato

struct PassoDestinazione: View {
    @EnvironmentObject private var modello: ModelloGuida

    var body: some View {
        let s = modello.stato
        VStack(alignment: .leading, spacing: 18) {
            if s.modo == .sulPosto {
                Text("Il risultato andrà nella cartella «\(Proposte.nomeSulPosto)», dentro il backup:")
                if let d = s.destinazione { Percorso(url: d) }
                Avviso(tipo: .info, testo: "Questa cartella la propone il programma: sta sullo stesso disco del backup, così i "
                       + "file si spostano senza copiarli e senza occupare altro spazio.")
            } else {
                if let d = s.destinazione {
                    Text("La copia nuova andrà in questa cartella:")
                    Percorso(url: d)
                    Text(FileManager.default.fileExists(atPath: d.path)
                         ? "La cartella c'è già: il programma la riempie (o riprende il lavoro cominciato lì)."
                         : "La cartella non c'è ancora: la crea il programma quando cominci.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                } else {
                    Text("Scegli dove mettere la copia nuova: un disco o una cartella fuori dal backup, con abbastanza spazio.")
                        .fixedSize(horizontal: false, vertical: true)
                }
                Button(s.destinazione == nil ? "Scegli dove mettere la copia…" : "Cambia posto…") {
                    modello.scegliPostoCopia()
                }
                if let a = s.avviso { Avviso(tipo: .problema, testo: a) }
                if let c = s.conti {
                    Text(c.spazioCopia).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Text("Il backup non si tocca: si legge soltanto.").font(.callout).foregroundStyle(.secondary)
            }
            RiquadroOpzioni()
        }
    }
}

/// Le opzioni, chiuse in partenza: come dividere le foto e le parole di «Per contesto». Quando si riprende un lavoro
/// si vedono quelle di allora, con il perché non si cambiano.
struct RiquadroOpzioni: View {
    @EnvironmentObject private var modello: ModelloGuida

    var body: some View {
        let s = modello.stato
        if let r = s.opzioniBloccate {
            Avviso(tipo: .info, testo: "In questa cartella c'è un riordino già cominciato: per finirlo valgono le opzioni di "
                   + "allora (cambiandole, i file andrebbero in posti diversi).",
                   righe: Scelte.descrizione(r, conDocumenti: s.conDocumenti))
        } else {
            Riquadro {
                DisclosureGroup("Opzioni", isExpanded: $modello.opzioniAperte) {
                    VStack(alignment: .leading, spacing: 16) {
                        SceltaSchema()
                        if s.conDocumenti { ParoleContesto() }
                    }
                    .padding(.top, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .disabled(modello.occupato != nil)
                }
            }
        }
    }
}

/// Come dividere le foto, con un esempio di cartella per ogni scelta.
struct SceltaSchema: View {
    @EnvironmentObject private var modello: ModelloGuida

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Come dividere le foto").font(.headline).accessibilityAddTraits(.isHeader)
            Picker("Come dividere le foto", selection: Binding(get: { modello.stato.scelte.schemaFoto }, set: { nuovo in
                var scelte = modello.stato.scelte
                scelte.schemaFoto = nuovo
                modello.cambiaScelte(scelte)
            })) {
                ForEach(SchemaFoto.allCases, id: \.self) { schema in
                    Text("\(TestiSchema.nome(schema)): «\(TestiSchema.esempio(schema))»").tag(schema)
                }
            }
            .pickerStyle(.radioGroup)
            .labelsHidden()
            .accessibilityLabel("Come dividere le foto")
        }
    }
}

/// L'elenco delle cartelle di «Per contesto», con le loro parole: si modifica, si aggiunge, si toglie, si ripristina.
struct ParoleContesto: View {
    @EnvironmentObject private var modello: ModelloGuida

    private var spiegazione: String {
        let dove: String = "\(NomiRisultato.documenti)/\(NomiRisultato.perContesto)"
        return "Se il nome di un documento, o di una sua cartella, contiene una di queste parole, il documento compare "
            + "anche in «\(dove)», nella cartella indicata. A sinistra la cartella, a destra le parole separate da virgola."
    }

    var body: some View {
        let scelte = modello.stato.scelte
        let avvisi = scelte.pulite.avvisi
        VStack(alignment: .leading, spacing: 8) {
            Text("Documenti per contesto").font(.headline).accessibilityAddTraits(.isHeader)
            Text(spiegazione)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            ForEach(scelte.regole) { regola in
                RigaRegola(id: regola.id)
            }
            HStack {
                Button("Aggiungi una cartella") {
                    var nuove = modello.stato.scelte
                    nuove.regole.append(RegolaScritta())
                    modello.cambiaScelte(nuove)
                }
                Button("Ripristina") {
                    var nuove = modello.stato.scelte
                    nuove.regole = RegolaScritta.predefinite
                    modello.cambiaScelte(nuove)
                }
                .disabled(scelte.regoleDiPartenza)
                .accessibilityHint("Rimette le cartelle e le parole di partenza")
            }
            if !avvisi.isEmpty { Avviso(tipo: .attenzione, testo: "Da sistemare:", righe: avvisi) }
        }
    }
}

struct RigaRegola: View {
    @EnvironmentObject private var modello: ModelloGuida
    let id: UUID

    private var regola: RegolaScritta? { modello.stato.scelte.regole.first { $0.id == id } }

    var body: some View {
        let nome = regola?.cartella ?? ""
        HStack(spacing: 8) {
            TextField("Cartella", text: Binding(get: { regola?.cartella ?? "" }, set: { nuovo in
                cambia { $0.cartella = nuovo }
            }))
            .frame(width: 170)
            .accessibilityLabel("Nome della cartella")
            TextField("Parole, separate da virgola", text: Binding(get: { regola?.parole ?? "" }, set: { nuovo in
                cambia { $0.parole = nuovo }
            }))
            .accessibilityLabel("Parole della cartella \(nome), separate da virgola")
            Button {
                var scelte = modello.stato.scelte
                scelte.regole.removeAll { $0.id == id }
                modello.cambiaScelte(scelte)
            } label: {
                Image(systemName: "minus.circle")
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Togli la cartella \(nome)")
        }
        .textFieldStyle(.roundedBorder)
        .autocorrectionDisabled()
    }

    private func cambia(_ modifica: (inout RegolaScritta) -> Void) {
        var scelte = modello.stato.scelte
        guard let i = scelte.regole.firstIndex(where: { $0.id == id }) else { return }
        modifica(&scelte.regole[i])
        modello.cambiaScelte(scelte)
    }
}

// MARK: - passo 5: anteprima

struct PassoAnteprima: View {
    @EnvironmentObject private var modello: ModelloGuida

    var body: some View {
        let s = modello.stato
        VStack(alignment: .leading, spacing: 18) {
            if let o = modello.occupato {
                if let l = modello.lettura {
                    InCorsoConAnnulla(testo: o, fatti: l.fatti, totali: l.totali, annulla: { modello.fermaAnteprima() })
                } else {
                    InCorso(testo: o)
                }
            }
            if let a = s.avviso { Avviso(tipo: .problema, testo: a) }
            if let p = s.pianoFinale {
                Riquadro(titolo: "Ecco come sarà il risultato") {
                    if let d = s.destinazione { Percorso(url: d) }
                    ForEach(Albero.da(p)) { nodo in RamoAlbero(nodo: nodo, aperto: nodo.nome == NomiRisultato.foto) }
                }
                Riquadro(titolo: "I conti") {
                    ForEach(Array(Albero.conti(p).enumerated()), id: \.offset) { _, riga in
                        Text(riga).fixedSize(horizontal: false, vertical: true)
                    }
                    Text("Foto divise: \(TestiSchema.nome(p.opzioni.schemaFoto)). Per cambiare le opzioni torna indietro.")
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if s.modo == .copiaNuova {
                        Text(p.spazio.spiegazione).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    } else if let spazio = s.conti?.spazioSulPosto {
                        Text(spazio).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
                if let problema = s.problemaDestinazione {
                    Avviso(tipo: .problema, testo: problema + " Torna indietro e scegli un'altra cartella.")
                }
                let avvisi = p.problemi.filter { $0.gravita != .info }.map { $0.messaggio }
                if !avvisi.isEmpty { Avviso(tipo: .attenzione, testo: "Cose da sapere:", righe: avvisi) }
                if s.modo == .sulPosto {
                    Avviso(tipo: .attenzione, testo: "Hai scritto \(Consenso.parola): cominciando, il programma sposta i file "
                           + "dentro il backup. Alla fine potrai annullare tutto.")
                } else {
                    Avviso(tipo: .info, testo: "Il backup non verrà toccato. Alla fine potrai annullare tutto.")
                }
            }
        }
    }
}

/// Una cartella del risultato, con le sue sottocartelle (si aprono e si chiudono).
struct RamoAlbero: View {
    let nodo: NodoAlbero
    @State var aperto: Bool

    var body: some View {
        if nodo.figli.isEmpty {
            riga
        } else {
            DisclosureGroup(isExpanded: $aperto) {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(nodo.figli) { f in RamoAlbero(nodo: f, aperto: false) }
                    if nodo.altre > 0 {
                        Text("e altre \(nodo.altre) cartelle").foregroundStyle(.secondary).padding(.leading, 26)
                    }
                }
                .padding(.leading, 12)
            } label: {
                riga
            }
        }
    }

    private var riga: some View {
        HStack(spacing: 8) {
            Image(systemName: "folder").foregroundStyle(Color.accentColor).accessibilityHidden(true)
            Text(nodo.nome).font(.body.weight(.medium))
            Text(nodo.descrizione).foregroundStyle(.secondary).monospacedDigit()
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Cartella \(nodo.nome): \(nodo.descrizione)")
    }
}

// MARK: - passo 6: il lavoro

struct PassoLavoro: View {
    @EnvironmentObject private var modello: ModelloGuida

    var body: some View {
        let s = modello.stato
        VStack(alignment: .leading, spacing: 18) {
            if let compito = s.compito ?? compitoSenzaParola {
                BarraAvanzamento(compito: compito)
            }
            if modello.lavoroInCorso {
                if modello.pausaChiesta {
                    InCorso(testo: "Mi fermo alla fine del file in corso…")
                }
            } else if s.daRiprendere {
                if let a = s.avviso {
                    Avviso(tipo: .attenzione, testo: a)
                } else {
                    Avviso(tipo: .info, testo: s.testoAttesa)
                }
                // riprovando, il campo resta anche dopo aver scritto la parola: si vede che va bene
                if s.modo == .sulPosto && (s.compito == nil || s.riprovaInAttesa) {
                    Text(s.testoParolaDiNuovo)
                        .fixedSize(horizontal: false, vertical: true)
                    ParolaDiConsenso()
                }
            }
            if let d = s.destinazione {
                Text("Risultato in:").font(.callout).foregroundStyle(.secondary)
                Percorso(url: d)
            }
            Text("Finché il programma lavora, il Mac non va in stop. Se chiudi la finestra il lavoro va in pausa e riprende "
                 + "da dove era rimasto quando riapri il programma.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// Per mostrare l'avanzamento anche quando sul posto manca la parola (dopo aver riaperto il programma).
    private var compitoSenzaParola: CompitoLavoro? {
        let s = modello.stato
        guard let b = s.backup, let d = s.destinazione else { return nil }
        return s.modo == .sulPosto ? .sulPosto(backup: b, destinazione: d, consenso: "") : .copia(backup: b, destinazione: d)
    }
}

/// La barra di avanzamento con la fase, i file e i byte, e il file in corso.
struct BarraAvanzamento: View {
    @EnvironmentObject private var modello: ModelloGuida
    let compito: CompitoLavoro

    var body: some View {
        let a = modello.avanzamento
        let frazione = a.map { TestiLavoro.frazione($0) } ?? 0
        VStack(alignment: .leading, spacing: 10) {
            Text(a.map { TestiLavoro.fase($0.fase, compito: compito) } ?? (modello.lavoroInCorso ? "Comincio…" : "Fermo"))
                .font(.title3.weight(.semibold))
            ProgressView(value: frazione)
                .accessibilityLabel("Avanzamento")
                .accessibilityValue("\(Int((frazione * 100).rounded())) per cento")
            if let a = a {
                Text(TestiLavoro.conti(a)).monospacedDigit()
                if let ultimo = a.ultimo {
                    Text(ultimo)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .accessibilityLabel("File in corso: \(ultimo)")
                }
            }
        }
    }
}

// MARK: - passo 7: la fine

struct PassoFine: View {
    @EnvironmentObject private var modello: ModelloGuida

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            switch modello.annulla {
            case .fatto(let r):
                Avviso(tipo: r.va ? .fatto : .attenzione, testo: r.titolo, righe: r.righe)
                Text("Il backup non è stato cancellato.").foregroundStyle(.secondary)
                if !r.va {
                    Button("Continua ad annullare") { modello.chiediAnnullamento() }
                        .disabled(modello.occupato != nil)
                        .accessibilityHint("Guarda cosa resta da annullare, poi chiede conferma")
                }
            case .nessuno:
                if let conti = modello.stato.contiFinali {
                    Conti(conti: conti)
                    annulla
                }
            default:
                // L'anteprima di «Annulla tutto» e il lavoro dell'annullamento prendono il posto dei conti, in cima:
                // così la domanda e i due bottoni si vedono subito, senza scorrere.
                annulla
            }
        }
    }

    @ViewBuilder private var annulla: some View {
        switch modello.annulla {
        case .nessuno, .fatto:
            Riquadro(titolo: "Non ti piace il risultato?") {
                Text(modello.stato.modo == .sulPosto
                     ? "«Annulla tutto» rimette i file del backup dove erano. Prima ti mostra cosa farà."
                     : "«Annulla tutto» toglie la copia che il programma ha scritto. Il backup non si tocca. Prima ti "
                       + "mostra cosa farà.")
                    .fixedSize(horizontal: false, vertical: true)
                Button("Annulla tutto…") { modello.chiediAnnullamento() }
            }
        case .preparo:
            InCorso(testo: "Guardo cosa togliere…")
        case .anteprima(let r):
            Riquadro(titolo: r.titolo) {
                ForEach(Array(r.righe.enumerated()), id: \.offset) { _, riga in
                    Text(riga).fixedSize(horizontal: false, vertical: true)
                }
                HStack {
                    if r.va {
                        Button("Sì, annulla tutto", role: .destructive) { modello.confermaAnnullamento() }
                    }
                    Button(modello.stato.contiFinali == nil ? "Non ora" : "No, tieni il riordino") {
                        modello.lasciaStareAnnullamento()
                    }
                        .keyboardShortcut(.cancelAction)
                }
            }
        case .inCorso:
            Riquadro(titolo: "Annullo il riordino…") {
                if let d = modello.stato.destinazione {
                    BarraAvanzamento(compito: .annulla(destinazione: d, esegui: true))
                }
            }
        }
    }
}

/// I conti finali: prima e dopo, doppioni, collegamenti, i file da controllare e i bottoni.
struct Conti: View {
    @EnvironmentObject private var modello: ModelloGuida
    let conti: ContiFinali

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Avviso(tipo: conti.completo ? .fatto : .attenzione, testo: conti.titolo)
            HStack(alignment: .top, spacing: 16) {
                Numero(titolo: "Prima", file: conti.prima.file, byte: conti.prima.byte)
                Image(systemName: "arrow.right").font(.title2).foregroundStyle(.secondary).accessibilityHidden(true)
                Numero(titolo: "Dopo", file: conti.dopo.file, byte: conti.dopo.byte)
            }
            // I bottoni principali subito sotto i numeri, prima dei dettagli: si vedono senza scorrere.
            HStack(spacing: 12) {
                Button("Apri la cartella") { modello.apriCartella() }
                    .buttonStyle(.borderedProminent)
                Button("Apri il rapporto") { modello.apriRapporto(conti.rapportoDaAprire) }
                if modello.stato.puoAccettare {
                    Button("Accetto il risultato") { modello.chiediAccettazione() }
                        .disabled(modello.chiedeAccettazione || modello.occupato != nil)
                }
            }
            .controlSize(.large)
            if let a = modello.stato.avviso { Avviso(tipo: .problema, testo: a) }
            if let ora = modello.stato.accettato {
                Avviso(tipo: .fatto, testo: TestiAccettazione.accettato(ora))
            } else if modello.chiedeAccettazione {
                Riquadro(titolo: "Accetti il risultato?") {
                    Text(TestiAccettazione.spiegazione).fixedSize(horizontal: false, vertical: true)
                    HStack {
                        Button("Sì, accetto") { modello.confermaAccettazione() }
                        Button("Non ancora") { modello.lasciaStareAccettazione() }
                            .keyboardShortcut(.cancelAction)
                    }
                }
            }
            if modello.stato.puoRiprovare {
                Riquadro(titolo: "Qualcosa non è riuscito (\(Testo.numero(modello.stato.daRiprovare)))") {
                    Text("Il programma può rifare solo quello che non è riuscito, nella stessa cartella, senza mai scrivere "
                         + "sopra un file che c'è già. Se il motivo è qualcosa che puoi sistemare (disco, file aperto, "
                         + "cartella al posto di un file), sistemalo prima.")
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Riprova questi") { modello.riprova() }
                        .disabled(modello.occupato != nil)
                        .accessibilityHint("Rilancia il lavoro sulla stessa cartella per i soli file non riusciti")
                }
            }
            Riquadro {
                if conti.doppioni.file > 0 {
                    RigaConSimbolo(simbolo: "square.on.square", titolo: "Doppioni tenuti una volta sola",
                                   testo: "\(Testo.conta(conti.doppioni.file, "file", "file")), "
                                       + "\(Testo.byte(conti.doppioni.byte)) risparmiati.")
                }
                if conti.viste > 0 {
                    RigaConSimbolo(simbolo: "link", titolo: "Album e viste",
                                   testo: "\(Testo.numero(conti.viste)) collegamenti: non sono copie e non occupano spazio.")
                }
                ForEach(Array(conti.righe.enumerated()), id: \.offset) { _, riga in
                    Text(riga).fixedSize(horizontal: false, vertical: true)
                }
                Text(conti.tornano ? "I conti tornano: ogni file del backup ha il suo posto."
                                   : "I conti non tornano: guarda il rapporto.")
                    .foregroundStyle(conti.tornano ? Color.secondary : Color.red)
            }
            if !conti.daControllare.isEmpty {
                Riquadro(titolo: "Da controllare (\(Testo.numero(conti.daControllare.count)))") {
                    Text("Questi file il programma non sa dove metterli, o qualcosa non è tornato. Sono nella cartella "
                         + "«\(NomiRisultato.daControllare)», con il motivo.")
                        .fixedSize(horizontal: false, vertical: true)
                    ForEach(conti.daControllare.prefix(20)) { f in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(f.percorso).font(.callout.weight(.medium)).textSelection(.enabled)
                            if !f.motivo.isEmpty { Text(f.motivo).font(.callout).foregroundStyle(.secondary) }
                        }
                        .accessibilityElement(children: .combine)
                    }
                    if conti.daControllare.count > 20 {
                        Text("E altri \(Testo.numero(conti.daControllare.count - 20)): l'elenco completo è nel rapporto.")
                            .foregroundStyle(.secondary)
                    }
                    Button("Apri la cartella «\(NomiRisultato.daControllare)»") { modello.apriDaControllare() }
                }
            }
            Text("Il backup non è stato cancellato: nessun bottone di questo programma lo cancella.")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
    }
}

/// Un numero grande: file e byte.
struct Numero: View {
    let titolo: String
    let file: Int
    let byte: UInt64

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(titolo).font(.callout).foregroundStyle(.secondary)
            Text(Testo.conta(file, "file", "file")).font(.title2.weight(.semibold)).monospacedDigit()
            Text(Testo.byte(byte)).font(.title3).monospacedDigit()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color(nsColor: .separatorColor)))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(titolo): \(Testo.conta(file, "file", "file")), \(Testo.byte(byte))")
    }
}
