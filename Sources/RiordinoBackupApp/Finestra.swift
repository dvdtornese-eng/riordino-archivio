// Finestra.swift
// La finestra unica: in cima il passo («Passo 3 di 7» e il titolo), in mezzo il contenuto del passo, in fondo i
// bottoni (Indietro con Esc, il bottone principale con Invio). Qui anche i passi 1, 2 e 3; i passi 4-7 sono in
// PassiDopo.swift. Testi brevi, in italiano semplice.

import SwiftUI
import AppKit
import GuidaRiordino
import MotoreRiordino

struct FinestraGuida: View {
    @EnvironmentObject private var modello: ModelloGuida

    var body: some View {
        VStack(spacing: 0) {
            Testata(passo: modello.stato.passo)
            Divider()
            ScrollView {
                contenuto
                    .padding(24)
                    .frame(maxWidth: 720, alignment: .leading)
                    .frame(maxWidth: .infinity)
            }
            Divider()
            BarraComandi()
        }
    }

    @ViewBuilder private var contenuto: some View {
        switch modello.stato.passo {
        case .benvenuto: PassoBenvenuto()
        case .cartella: PassoCartella()
        case .modo: PassoModo()
        case .destinazione: PassoDestinazione()
        case .anteprima: PassoAnteprima()
        case .lavoro: PassoLavoro()
        case .fine: PassoFine()
        }
    }
}

/// In cima: il numero del passo, il titolo e sette puntini (solo decorazione: VoiceOver legge «Passo 3 di 7»).
struct Testata: View {
    let passo: Passo

    var body: some View {
        HStack(spacing: 14) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 40, height: 40)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(passo.posizione).font(.callout).foregroundStyle(.secondary)
                Text(passo.titolo).font(.title2.weight(.bold)).accessibilityAddTraits(.isHeader)
            }
            .accessibilityElement(children: .combine)
            Spacer()
            HStack(spacing: 6) {
                ForEach(Passo.allCases, id: \.rawValue) { p in
                    Circle()
                        .fill(p <= passo ? Color.accentColor : Color(nsColor: .tertiaryLabelColor))
                        .frame(width: 8, height: 8)
                }
            }
            .accessibilityHidden(true)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 14)
    }
}

/// In fondo: Indietro (Esc), il motivo per cui non si può andare avanti, il bottone principale (Invio).
struct BarraComandi: View {
    @EnvironmentObject private var modello: ModelloGuida

    var body: some View {
        HStack(spacing: 12) {
            if modello.stato.puoTornareIndietro {
                Button("Indietro") { modello.indietro() }
                    .keyboardShortcut(.cancelAction)
                    .disabled(modello.occupato != nil)
            }
            Spacer()
            if let o = modello.occupato {
                InCorso(testo: o)
            } else if modello.stato.passo <= .anteprima, let perche = modello.stato.perCheFermo {
                Text(perche)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .multilineTextAlignment(.trailing)
            }
            principale
        }
        .controlSize(.large)
        .padding(.horizontal, 24)
        .padding(.vertical, 14)
    }

    @ViewBuilder private var principale: some View {
        let s = modello.stato
        switch s.passo {
        case .benvenuto, .cartella, .modo, .destinazione:
            Button("Continua") { modello.avanti() }
                .keyboardShortcut(.defaultAction)
                .disabled(!s.puoAndareAvanti || modello.occupato != nil)
        case .anteprima:
            Button(s.modo == .sulPosto ? "Comincia il riordino sul posto" : "Comincia la copia") { modello.comincia() }
                .keyboardShortcut(.defaultAction)
                .disabled(!s.puoAndareAvanti || modello.occupato != nil)
        case .lavoro:
            if modello.lavoroInCorso {
                Button(modello.pausaChiesta ? "Mi fermo…" : "Pausa") { modello.pausa() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(modello.pausaChiesta)
                    .accessibilityHint("Il lavoro si ferma alla fine del file in corso")
            } else {
                if s.riprovaInAttesa {
                    Button("Lascia stare") { modello.lasciaStareRiprova() }
                        .keyboardShortcut(.cancelAction)
                        .accessibilityHint("Torna ai conti senza riprovare")
                }
                Button(s.etichettaRiparti) { modello.riprendi() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!s.daRiprendere || s.compito == nil)
            }
        case .fine:
            Button("Ricomincia") { modello.ricomincia() }
                .disabled(modello.lavoroInCorso)
            Button("Esci") { NSApp.terminate(nil) }
                .keyboardShortcut(.defaultAction)
                .disabled(modello.lavoroInCorso)
        }
    }
}

// MARK: - passo 1: benvenuto e scelta della procedura

struct PassoBenvenuto: View {
    @EnvironmentObject private var modello: ModelloGuida

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            if let r = modello.ricordato {
                let annullando = r.annullamento == true
                Riquadro(titolo: annullando ? "Hai un annullamento lasciato a metà" : "Hai un riordino lasciato a metà") {
                    Text(annullando
                         ? "«Annulla tutto» in «\(r.destinazione)» si è fermato prima della fine. Prima ti mostra cosa resta "
                            + "da annullare, poi chiede conferma."
                         : "Il lavoro in «\(r.destinazione)» si è fermato prima della fine. Riprende da dove era rimasto: "
                            + "i file già fatti non si rifanno.")
                        .fixedSize(horizontal: false, vertical: true)
                    HStack {
                        Button(annullando ? "Finisci di annullare" : "Riprendi quel lavoro") { modello.riprendiRicordato() }
                            .buttonStyle(.borderedProminent)
                        Button("Non ora") { modello.dimenticaRicordato() }
                    }
                }
            }
            Text("Questo programma mette in ordine il backup delle tue foto e dei tuoi file: le foto per anno e mese, "
                 + "la posta per anno, i documenti per tipo. I doppioni si tengono una volta sola. "
                 + "Il tuo backup non viene mai cancellato.")
                .font(.title3)
                .fixedSize(horizontal: false, vertical: true)
            Text("Che backup vuoi riordinare?").font(.headline).accessibilityAddTraits(.isHeader)
            ForEach(Procedura.allCases, id: \.self) { p in
                SceltaGrande(simbolo: p == .googleTakeout ? "shippingbox" : "icloud",
                             titolo: p.nomeScelta, testo: p.descrizione, scelta: modello.stato.procedura == p) {
                    modello.scegliProcedura(p)
                }
            }
            Avviso(tipo: .info, testo: "Un backup alla volta: Google e Apple non si mescolano. Se li hai tutti e due, "
                   + "riordinali uno dopo l'altro, in due cartelle diverse.")
        }
    }
}

// MARK: - passo 2: la cartella del backup e la scheda

struct PassoCartella: View {
    @EnvironmentObject private var modello: ModelloGuida

    var body: some View {
        let s = modello.stato
        VStack(alignment: .leading, spacing: 18) {
            Text(s.procedura == .iCloudFoto
                 ? "Scegli la cartella con le tue foto e i tuoi video: quelli scaricati da iCloud (anche gli zip di "
                   + "privacy.apple.com: non serve estrarli) o una cartella qualsiasi."
                 : "Scegli la cartella dove hai messo gli zip scaricati da Google Takeout (anche più zip, per esempio "
                   + "«takeout-…-001.zip» e «takeout-…-002.zip»): non serve estrarli.")
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 12) {
                Button(s.backup == nil ? "Scegli la cartella del backup…" : "Scegli un'altra cartella…") {
                    modello.scegliCartellaBackup()
                }
                .controlSize(.large)
                .disabled(modello.occupato != nil)
                if let b = s.backup { Percorso(url: b) }
            }
            if let o = modello.occupato { InCorso(testo: o) }
            if let a = s.avviso { Avviso(tipo: .problema, testo: a) }
            if let a = s.analisi {
                Riquadro(titolo: "Cosa c'è nel tuo backup") {
                    ForEach(SchedaBackup.righe(a)) { r in
                        RigaConSimbolo(simbolo: r.simbolo, titolo: r.titolo, testo: r.testo)
                    }
                    DisclosureGroup("Tutti i dettagli") {
                        Text(SchedaBackup.dettagli(a))
                            .font(.system(.callout, design: .monospaced))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.top, 6)
                    }
                }
                let avvisi = SchedaBackup.avvisi(a)
                if !avvisi.isEmpty {
                    Avviso(tipo: .attenzione, testo: "Cose da sapere su questo backup:", righe: avvisi)
                }
                if let messaggio = s.messaggioCartella {
                    Avviso(tipo: .problema, testo: messaggio)
                    if case .altraProcedura(let altra)? = s.esitoCartella {
                        Button(NomeTipo.testoPassa(altra, a.riconoscimento)) { modello.scegliProcedura(altra) }
                    }
                }
                if s.puoScegliereTipo { RiquadroTipo() }
                Text("Per guardare non ho scritto, spostato o cancellato nulla.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

/// «Non è giusto? Scegli tu il tipo»: chiuso in partenza (il modello lo apre quando la cartella non va).
struct RiquadroTipo: View {
    @EnvironmentObject private var modello: ModelloGuida

    var body: some View {
        Riquadro {
            DisclosureGroup("Non è giusto? Scegli tu il tipo", isExpanded: $modello.sceltaTipoAperta) {
                VStack(alignment: .leading, spacing: 8) {
                    Picker("Tipo di backup", selection: Binding(get: { SceltaTipo.di(modello.stato.tipoForzato) },
                                                                set: { modello.scegliTipo($0) })) {
                        ForEach(SceltaTipo.allCases) { t in
                            Text(t.nome).tag(t)
                        }
                    }
                    .pickerStyle(.radioGroup)
                    .labelsHidden()
                    .disabled(modello.occupato != nil)
                    .accessibilityLabel("Tipo di backup")
                    Text("La cartella viene riguardata con il tipo che scegli. Non si scrive nulla.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.top, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

// MARK: - passo 3: copia nuova o sul posto

struct PassoModo: View {
    @EnvironmentObject private var modello: ModelloGuida

    var body: some View {
        let s = modello.stato
        VStack(alignment: .leading, spacing: 18) {
            Text("Come vuoi riordinare? Se non sei sicuro, scegli la copia nuova: il backup resta com'è.")
                .fixedSize(horizontal: false, vertical: true)
            if let o = modello.occupato { InCorso(testo: o) }
            if let a = s.avviso { Avviso(tipo: .problema, testo: a) }
            SceltaGrande(simbolo: "doc.on.doc", titolo: "Copia nuova (consigliata)",
                         testo: "Il backup resta com'è: il programma lo legge e scrive il risultato in una cartella nuova. "
                            + "Serve più spazio.",
                         scelta: s.modo == .copiaNuova, attiva: s.conti != nil, azione: { modello.scegliModo(.copiaNuova) }) {
                if let c = s.conti { Text(c.spazioCopia).font(.callout).fixedSize(horizontal: false, vertical: true) }
            }
            SceltaGrande(simbolo: "arrow.triangle.2.circlepath", titolo: "Sul posto",
                         testo: "Il programma lavora dentro il backup: sposta i file, estrae gli zip e alla fine toglie gli "
                            + "zip svuotati e controllati. Serve meno spazio.",
                         scelta: s.modo == .sulPosto, attiva: s.conti?.sulPostoPossibile == true,
                         azione: { modello.scegliModo(.sulPosto) }) {
                if let c = s.conti {
                    if let perche = c.sulPostoNonPossibilePerche {
                        Text("Qui non si può: \(perche)").font(.callout).fixedSize(horizontal: false, vertical: true)
                    } else if let spazio = c.spazioSulPosto {
                        Text(spazio).font(.callout).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            if s.modo == .sulPosto, let p = s.procedura, let c = s.conti {
                Avviso(tipo: .attenzione, testo: "Leggi prima di continuare:",
                       righe: Avvertenze.sulPosto(procedura: p, ripristino: c.sulPosto.ripristino,
                                                  forma: s.analisi?.riconoscimento.formaICloud))
                ParolaDiConsenso()
            }
        }
    }
}

/// Il campo dove si scrive RIORDINA (sul posto). Niente la scrive al posto della persona.
struct ParolaDiConsenso: View {
    @EnvironmentObject private var modello: ModelloGuida

    var body: some View {
        let valida = Consenso.valido(modello.stato.parola)
        VStack(alignment: .leading, spacing: 8) {
            Text("Se sei d'accordo, scrivi \(Consenso.parola) (in maiuscolo):")
                .font(.headline)
            HStack(spacing: 10) {
                TextField(Consenso.parola, text: Binding(get: { modello.stato.parola },
                                                         set: { modello.impostaParola($0) }))
                    .textFieldStyle(.roundedBorder)
                    .font(.title3)
                    .frame(maxWidth: 220)
                    .autocorrectionDisabled()
                    .accessibilityLabel("Parola di conferma")
                    .accessibilityHint("Scrivi \(Consenso.parola) in maiuscolo per lavorare sul posto")
                if valida {
                    Label("Va bene", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                }
            }
        }
    }
}
