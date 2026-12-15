// main.swift
// Riordino Backup per il Mac: la finestra unica che guida il riordino passo per passo (spec § 18 punto 9).
// Senza argomenti apre la finestra. Due usi nascosti servono solo alle prove automatiche sul Mac (GitHub Actions):
//   --verifica-motore <backup> <destinazione>   analizza e copia con il motore DENTRO il programma impacchettato
//   --istantanee <cartella> <backup>            percorre i sette passi da solo e salva un'immagine di ogni passo
//                                               (chiaro e scuro) in <cartella>; esce con 1 se un passo non va
// Nessuno dei due tocca il backup: copiano in cartelle nuove (il secondo lavora su una copia fatta apposta).

import AppKit
import GuidaRiordino
import MotoreRiordino

let argomenti = Array(CommandLine.arguments.dropFirst())

if argomenti.first == "--versione" {
    print(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "sviluppo")
    exit(0)
}

if argomenti.first == "--verifica-motore" {
    guard argomenti.count == 3 else {
        FileHandle.standardError.write(Data("Uso: --verifica-motore <backup> <destinazione>\n".utf8))
        exit(1)
    }
    exit(VerificaMotore.esegui(backup: URL(fileURLWithPath: argomenti[1]), destinazione: URL(fileURLWithPath: argomenti[2])))
}

if argomenti.first == "--istantanee" {
    guard argomenti.count == 3 else {
        FileHandle.standardError.write(Data("Uso: --istantanee <cartella delle immagini> <backup>\n".utf8))
        exit(1)
    }
    let codice = MainActor.assumeIsolated {
        Istantanee.esegui(uscita: URL(fileURLWithPath: argomenti[1]), backup: URL(fileURLWithPath: argomenti[2]))
    }
    exit(codice)
}

// il codice qui in cima gira sul filo principale: lo si dice al compilatore
MainActor.assumeIsolated {
    RiordinoBackupApp.main()
}
