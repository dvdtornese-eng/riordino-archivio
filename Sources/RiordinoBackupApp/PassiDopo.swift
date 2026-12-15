// PassiDopo.swift
// I passi 4-7: dove va il risultato, l'anteprima (albero e conti), il lavoro con avanzamento e pausa, la fine con i
// conti prima/dopo, i file da controllare, «Apri la cartella», «Apri il rapporto» e «Annulla tutto».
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
        }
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
                    Avviso(tipo: .info, testo: "In pausa. Premi «Riprendi» per continuare da dove eri rimasto: i file già "
                           + "fatti non si rifanno.")
                }
                if s.modo == .sulPosto && s.compito == nil {
                    Text("Il programma è stato chiuso a metà del riordino sul posto: per continuare a lavorare dentro il "
                         + "backup serve di nuovo la parola.")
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
            case .nessuno:
                if let conti = contiFinali {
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

    private var contiFinali: ContiFinali? {
        switch modello.stato.esito {
        case .copia(let r)?: return ContiFinali.da(r)
        case .sulPosto(let r)?: return ContiFinali.da(r)
        default: return nil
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
                    Button("No, tieni il riordino") { modello.lasciaStareAnnullamento() }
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
            // I due bottoni principali subito sotto i numeri, prima dei dettagli: si vedono senza scorrere.
            HStack(spacing: 12) {
                Button("Apri la cartella") { modello.apriCartella() }
                    .buttonStyle(.borderedProminent)
                Button("Apri il rapporto") { modello.apriRapporto(conti.rapporto) }
            }
            .controlSize(.large)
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
