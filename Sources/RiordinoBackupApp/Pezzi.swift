// Pezzi.swift
// I pezzi della finestra usati in più passi: il riquadro, la scelta grande (una scheda che si seleziona), gli avvisi,
// la riga con il simbolo. Solo colori e caratteri del sistema: chiaro e scuro, contrasto e dimensione del testo
// seguono le impostazioni del Mac. Ogni pezzo ha la sua etichetta per VoiceOver.

import SwiftUI
import MotoreRiordino

/// Un riquadro con il bordo morbido, per raggruppare.
struct Riquadro<Contenuto: View>: View {
    var titolo: String?
    @ViewBuilder var contenuto: Contenuto

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let t = titolo {
                Text(t).font(.headline).accessibilityAddTraits(.isHeader)
            }
            contenuto
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color(nsColor: .separatorColor)))
    }
}

/// Una scelta grande (procedura, modo): si preme tutta la scheda. Spenta se non si può scegliere.
struct SceltaGrande<Dettaglio: View>: View {
    let simbolo: String
    let titolo: String
    let testo: String
    let scelta: Bool
    var attiva = true
    let azione: () -> Void
    @ViewBuilder var dettaglio: Dettaglio

    var body: some View {
        Button(action: azione) {
            HStack(alignment: .top, spacing: 14) {
                Image(systemName: simbolo)
                    .font(.system(size: 26))
                    .frame(width: 36)
                    .foregroundStyle(attiva ? Color.accentColor : Color.secondary)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 6) {
                    Text(titolo).font(.title3.weight(.semibold))
                    Text(testo).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    dettaglio
                }
                Spacer(minLength: 0)
                Image(systemName: scelta ? "checkmark.circle.fill" : "circle")
                    .font(.title2)
                    .foregroundStyle(scelta ? Color.accentColor : Color.secondary)
                    .accessibilityHidden(true)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12)
                .stroke(scelta ? Color.accentColor : Color(nsColor: .separatorColor), lineWidth: scelta ? 2 : 1))
            .opacity(attiva ? 1 : 0.6)
        }
        .buttonStyle(.plain)
        .disabled(!attiva)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(scelta ? [.isButton, .isSelected] : .isButton)
        .accessibilityHint(attiva ? "Premi per scegliere" : "Non disponibile")
    }
}

extension SceltaGrande where Dettaglio == EmptyView {
    init(simbolo: String, titolo: String, testo: String, scelta: Bool, attiva: Bool = true, azione: @escaping () -> Void) {
        self.init(simbolo: simbolo, titolo: titolo, testo: testo, scelta: scelta, attiva: attiva, azione: azione) {
            EmptyView()
        }
    }
}

/// Un avviso colorato: informazione, attenzione o problema.
struct Avviso: View {
    enum Tipo { case info, attenzione, problema, fatto }
    let tipo: Tipo
    let testo: String
    var righe: [String] = []

    private var simbolo: String {
        switch tipo {
        case .info: return "info.circle.fill"
        case .attenzione: return "exclamationmark.triangle.fill"
        case .problema: return "xmark.octagon.fill"
        case .fatto: return "checkmark.seal.fill"
        }
    }

    private var colore: Color {
        switch tipo {
        case .info: return .accentColor
        case .attenzione: return .orange
        case .problema: return .red
        case .fatto: return .green
        }
    }

    private var nomeTipo: String {
        switch tipo {
        case .info: return "Nota"
        case .attenzione: return "Attenzione"
        case .problema: return "Problema"
        case .fatto: return "Fatto"
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: simbolo).foregroundStyle(colore).font(.title3).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) {
                Text(testo).fixedSize(horizontal: false, vertical: true)
                ForEach(Array(righe.enumerated()), id: \.offset) { _, r in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text("•").accessibilityHidden(true)
                        Text(r).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(colore.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(colore.opacity(0.45)))
        .accessibilityElement(children: .combine)
        .accessibilityLabel(([nomeTipo + ": " + testo] + righe).joined(separator: ". "))
    }
}

/// Una riga con simbolo, titolo e testo (la scheda del backup, i conti).
struct RigaConSimbolo: View {
    let simbolo: String
    let titolo: String
    let testo: String

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: simbolo)
                .frame(width: 24)
                .foregroundStyle(Color.accentColor)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(titolo).font(.body.weight(.semibold))
                Text(testo).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }
}

/// «Sto facendo…» con la rotellina: il motore lavora su un filo di fondo, la finestra resta libera.
struct InCorso: View {
    let testo: String

    var body: some View {
        HStack(spacing: 10) {
            ProgressView().controlSize(.small)
            Text(testo).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(testo)
    }
}

/// Un lavoro di fondo che si può fermare: barra, quanto si è letto e «Annulla» (per la preparazione dell'anteprima).
struct InCorsoConAnnulla: View {
    let testo: String
    let fatti: UInt64
    let totali: UInt64
    let annulla: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                ProgressView().controlSize(.small)
                Text(testo).foregroundStyle(.secondary)
            }
            if totali > 0 {
                ProgressView(value: min(1, Double(fatti) / Double(totali)))
                Text("Guardo i file che potrebbero essere doppioni: \(Testo.byte(fatti)) di \(Testo.byte(totali)). "
                     + "Non si scrive ancora nulla.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            // Esc ferma il calcolo («Indietro», che usa anche lui Esc, è spento mentre si lavora)
            Button("Annulla", action: annulla)
                .keyboardShortcut(.cancelAction)
                .accessibilityHint("Ferma la preparazione dell'anteprima e torna al passo prima. Non si scrive nulla.")
        }
    }
}

/// Un percorso di cartella, leggibile e selezionabile.
struct Percorso: View {
    let url: URL

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "folder.fill").foregroundStyle(Color.accentColor).accessibilityHidden(true)
            Text(url.path)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Cartella: \(url.path)")
    }
}
