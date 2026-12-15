// Programma.swift
// Il programma: una finestra sola (scena «Window», macOS 13), chiaro e scuro come il sistema.
// Chiudere la finestra o il programma mentre lavora mette il lavoro IN PAUSA (fra un file e l'altro) e poi chiude:
// alla prossima apertura il programma propone di riprendere. «Annulla tutto», invece, si lascia finire.

import SwiftUI
import AppKit
import GuidaRiordino

struct RiordinoBackupApp: App {
    @NSApplicationDelegateAdaptor(Delegato.self) private var delegato
    @StateObject private var modello = ModelloGuida.condiviso

    var body: some Scene {
        Window("Riordino Backup", id: "guida") {
            FinestraGuida()
                .environmentObject(modello)
                .frame(minWidth: 720, minHeight: 600)
        }
        .defaultSize(width: 820, height: 700)
        .windowResizability(.contentMinSize)
        .commands {
            // niente «Nuovo»: c'è una finestra sola
            CommandGroup(replacing: .newItem) {}
        }
    }
}

final class Delegato: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let modello = ModelloGuida.condiviso
        guard modello.lavoroInCorso else { return .terminateNow }
        modello.fermaPerChiudere {
            NSApp.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}
