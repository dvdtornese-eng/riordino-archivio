// Prove.swift
// Due usi nascosti del programma, solo per le prove automatiche sul Mac (GitHub Actions), mai per le persone:
//
//   --verifica-motore <backup> <destinazione>
//       Analizza il backup e fa una copia nuova in <destinazione> con il motore CHE STA DENTRO il programma
//       impacchettato (prova che il DMG contiene il motore e che funziona). Esce con 0 se i conti tornano.
//
//   --istantanee <cartella> <backup>
//       Copia <backup> in una cartella temporanea e percorre DA SOLO i sette passi della finestra, come farebbe una
//       persona (tipo e opzioni, copia nuova con pausa e ripresa, «Annulla tutto», una copia con un file che non
//       riesce, «Riprova questi» e «Accetto il risultato», poi sul posto con la parola e «Annulla tutto»).
//       A ogni passo controlla lo stato e salva un'immagine della finestra, chiara e scura, in <cartella>: così chi
//       non ha un Mac sotto mano può guardare l'interfaccia. Esce con 1 se un passo non arriva dove deve.
//
// Nessuno dei due tocca <backup>: il primo lo legge soltanto, il secondo lavora su una copia.

import AppKit
import SwiftUI
import GuidaRiordino
import MotoreRiordino

enum VerificaMotore {
    static func esegui(backup: URL, destinazione: URL) -> Int32 {
        do {
            let a = try Servizi.analizza(backup)
            print("Analisi: \(a.riconoscimento.tipo.rawValue), \(a.totale.file) file, \(a.totale.zip) zip")
            let esito = Lavoratore(.copia(backup: backup, destinazione: destinazione)).esegui()
            guard case .copia(let r) = esito else {
                print("Esito inatteso: \(esito)")
                return 1
            }
            let conti = ContiFinali.da(r)
            print("Copia: \(r.stato.rawValue). \(r.spiegazione)")
            conti.righePrimaDopo.forEach { print($0) }
            print("Conti che tornano: \(conti.tornano ? "sì" : "no")")
            return [.completa, .daControllare].contains(r.stato) && conti.tornano ? 0 : 1
        } catch {
            print("Errore: \(error)")
            return 1
        }
    }
}

@MainActor
enum Istantanee {
    static func esegui(uscita: URL, backup sorgente: URL) -> Int32 {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let fm = FileManager.default
        let radice = fm.temporaryDirectory.appendingPathComponent("riordino-istantanee-\(UUID().uuidString)")
        let backup = radice.appendingPathComponent("Backup di prova")
        do {
            try fm.createDirectory(at: uscita, withIntermediateDirectories: true)
            try fm.createDirectory(at: radice, withIntermediateDirectories: true)
            try fm.copyItem(at: sorgente, to: backup)
        } catch {
            print("Non riesco a preparare la prova: \(error)")
            return 1
        }
        defer { try? fm.removeItem(at: radice) }

        let dominio = "it.tornil.RiordinoBackup.istantanee"
        let preferenze = UserDefaults(suiteName: dominio) ?? .standard
        preferenze.removePersistentDomain(forName: dominio)
        let modello = ModelloGuida(preferenze: preferenze)
        let larghezza: CGFloat = 820, altezza: CGFloat = 700
        let finestra = NSWindow(contentRect: NSRect(x: 80, y: 80, width: larghezza, height: altezza),
                                styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        finestra.isReleasedWhenClosed = false
        finestra.title = "Riordino Backup"
        // Lo sfondo della finestra si disegna nella vista: l'istantanea della sola vista non lo prende, e nel tema
        // scuro le scritte chiare finirebbero su un fondo trasparente.
        let vista = NSHostingView(rootView: FinestraGuida().environmentObject(modello)
            .frame(width: larghezza, height: altezza)
            .background(Color(nsColor: .windowBackgroundColor)))
        finestra.contentView = vista
        finestra.orderFrontRegardless()

        var errori: [String] = []
        func controlla(_ vero: Bool, _ cosa: String) {
            if vero { print("  va: \(cosa)") } else { errori.append(cosa); print("  NON VA: \(cosa)") }
        }
        func aspetta(_ secondi: Double = 180) {
            let limite = Date().addingTimeInterval(secondi)
            repeat { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) } while !modello.fermo && Date() < limite
            RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        }
        func foto(_ nome: String) {
            for (aspetto, suffisso) in [(NSAppearance.Name.aqua, "chiaro"), (NSAppearance.Name.darkAqua, "scuro")] {
                finestra.appearance = NSAppearance(named: aspetto)
                RunLoop.main.run(until: Date().addingTimeInterval(0.4))
                vista.layoutSubtreeIfNeeded()
                guard let rep = vista.bitmapImageRepForCachingDisplay(in: vista.bounds) else {
                    controlla(false, "\(nome): immagine non creata")
                    continue
                }
                vista.cacheDisplay(in: vista.bounds, to: rep)
                guard let png = rep.representation(using: .png, properties: [:]) else {
                    controlla(false, "\(nome): PNG non creato")
                    continue
                }
                do { try png.write(to: uscita.appendingPathComponent("\(nome)-\(suffisso).png")) } catch {
                    controlla(false, "\(nome): \(error)")
                }
            }
            print("Istantanea \(nome) (passo \(modello.stato.passo.rawValue))")
        }

        // 1-7: copia nuova
        print("Copia nuova")
        controlla(modello.stato.passo == .benvenuto, "si comincia dal passo 1")
        foto("1-benvenuto")
        modello.scegliProcedura(.googleTakeout)
        modello.avanti()
        controlla(modello.stato.passo == .cartella, "passo 2 dopo aver scelto Google Takeout")
        modello.usaBackup(backup)
        aspetta()
        controlla(modello.stato.analisi != nil && modello.stato.esitoCartella == .va, "analisi del backup di prova")
        foto("2-cartella")
        modello.sceltaTipoAperta = true
        modello.scegliTipo(.googleTakeout)
        aspetta()
        controlla(modello.stato.tipoForzato == .googleTakeout && modello.stato.esitoCartella == .va, "tipo scelto a mano")
        foto("2-tipo-scelto")
        modello.scegliTipo(.automatico)
        aspetta()
        controlla(modello.stato.tipoForzato == nil && modello.stato.esitoCartella == .va, "di nuovo decide il programma")
        modello.sceltaTipoAperta = false
        modello.avanti()
        aspetta()
        controlla(modello.stato.passo == .modo && modello.stato.conti != nil, "passo 3 con i conti dello spazio")
        controlla(modello.stato.modo == .copiaNuova, "copia nuova scelta all'inizio")
        foto("3-modo-copia")
        modello.scegliModo(.sulPosto)
        controlla(!modello.stato.puoAndareAvanti, "sul posto senza la parola non si va avanti")
        modello.impostaParola(Consenso.parola)
        controlla(modello.stato.puoAndareAvanti, "sul posto con la parola si va avanti")
        foto("3-modo-sul-posto")
        modello.scegliModo(.copiaNuova)
        modello.avanti()
        controlla(modello.stato.passo == .destinazione && modello.stato.destinazione != nil, "passo 4 con la cartella proposta")
        foto("4-destinazione")
        modello.opzioniAperte = true
        foto("4-opzioni")
        modello.opzioniAperte = false
        modello.avanti()
        aspetta()
        controlla(modello.stato.passo == .anteprima && modello.stato.pianoFinale != nil, "passo 5 con l'anteprima")
        controlla(modello.stato.puoAndareAvanti, "si può cominciare")
        foto("5-anteprima")
        modello.comincia()
        modello.pausa()
        aspetta()
        controlla(modello.stato.passo == .lavoro && modello.stato.daRiprendere, "passo 6 in pausa")
        foto("6-lavoro-in-pausa")
        modello.riprendi()
        aspetta()
        controlla(modello.stato.passo == .fine, "passo 7 dopo la ripresa")
        foto("7-fine-copia")
        modello.chiediAnnullamento()
        aspetta()
        if case .anteprima(let a) = modello.annulla { controlla(a.va, "anteprima di «Annulla tutto»") } else {
            controlla(false, "anteprima di «Annulla tutto»")
        }
        foto("7-annulla-anteprima")
        // l'annullamento si ferma a metà: riaprendo il programma si ripropone, poi si finisce da qui
        modello.confermaAnnullamento()
        modello.pausa()
        aspetta()
        let riaperto = ModelloGuida(preferenze: preferenze)
        controlla(riaperto.ricordato?.annullamento == true, "annullamento a metà: alla riapertura si ripropone")
        modello.chiediAnnullamento()
        aspetta()
        modello.confermaAnnullamento()
        aspetta()
        controlla(ModelloGuida(preferenze: preferenze).ricordato == nil, "annullamento finito: non si ripropone più")
        if case .fatto(let a) = modello.annulla { controlla(a.va, "«Annulla tutto» finito") } else {
            controlla(false, "«Annulla tutto» finito")
        }
        foto("7-annullato")

        // un file che non riesce (una cartella al suo posto), poi «Riprova questi» e «Accetto il risultato»
        print("Riprova")
        modello.ricomincia()
        modello.scegliProcedura(.googleTakeout)
        modello.avanti()
        modello.usaBackup(backup)
        aspetta()
        modello.avanti()
        aspetta()
        modello.avanti()
        modello.avanti()
        aspetta()
        let daFare = modello.stato.pianoFinale?.file.last(where: {
            $0.categoria == .foto && $0.a != nil && $0.azione != .nessuna
        })
        modello.comincia()
        modello.pausa()
        aspetta()
        if let d = modello.stato.destinazione, let a = daFare?.a {
            let ostacolo = d.appendingPathComponent(a)
            controlla((try? fm.createDirectory(at: ostacolo, withIntermediateDirectories: true)) != nil,
                      "ostacolo preparato")
            modello.riprendi()
            aspetta()
            controlla(modello.stato.puoRiprovare, "file non riuscito: c'è «Riprova questi»")
            foto("7-fine-da-riprovare")
            controlla((try? fm.removeItem(at: ostacolo)) != nil, "ostacolo tolto")
            modello.riprova()
            aspetta()
            controlla(modello.stato.passo == .fine && !modello.stato.puoRiprovare, "riprovato: non resta niente")
            modello.chiediAccettazione()
            foto("7-accetta-conferma")
            modello.confermaAccettazione()
            aspetta()
            controlla(modello.stato.accettato != nil, "risultato accettato")
            foto("7-accettato")
        } else {
            controlla(false, "un file da usare per la prova di «Riprova questi»")
        }

        // di nuovo, sul posto (sulla copia di prova)
        print("Sul posto")
        modello.ricomincia()
        modello.scegliProcedura(.googleTakeout)
        modello.avanti()
        modello.usaBackup(backup)
        aspetta()
        modello.avanti()
        aspetta()
        modello.scegliModo(.sulPosto)
        modello.impostaParola(Consenso.parola)
        modello.avanti()
        controlla(modello.stato.destinazione?.lastPathComponent == Proposte.nomeSulPosto, "sul posto: «Riordinato» proposta")
        foto("4-destinazione-sul-posto")
        modello.avanti()
        aspetta()
        modello.comincia()
        aspetta()
        controlla(modello.stato.passo == .fine, "sul posto finito")
        foto("7-fine-sul-posto")
        modello.chiediAnnullamento()
        aspetta()
        modello.confermaAnnullamento()
        aspetta()
        if case .fatto(let a) = modello.annulla { controlla(a.va, "sul posto annullato") } else {
            controlla(false, "sul posto annullato")
        }

        finestra.close()
        print(errori.isEmpty ? "Tutti i passi vanno." : "Passi che non vanno: \(errori.joined(separator: "; "))")
        return errori.isEmpty ? 0 : 1
    }
}
