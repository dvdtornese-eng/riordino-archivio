// SequenzaParti.swift
// Controlla che ci siano tutte le parti di un backup diviso in più zip.
//
// Google Takeout: «takeout-AAAAMMGGThhmmssZ-NNN.zip» (schema visto in un esempio reale del 2024,
// [DA VERIFICARE] quello del 2026). Il nome non dice quante parti sono in tutto: si vedono i buchi
// nella sequenza, non le parti mancanti in fondo.
// iCloud (privacy.apple.com): «iCloud Photos Part N of M.zip»: qui il totale è scritto nel nome.
// Il browser può aggiungere «(1)» a un file scaricato due volte.

import Foundation

public struct SequenzaParti: Codable, Sendable, Equatable {
    public enum Tipo: String, Codable, Sendable {
        case takeout
        case icloud
    }

    public let tipo: Tipo
    /// Parte comune del nome, per esempio «takeout-20261201T101500Z» o «iCloud Photos».
    public let prefisso: String
    public let trovate: [Int]
    /// Solo per iCloud: il «di M» scritto nel nome.
    public let totaleDichiarato: Int?
    public let mancanti: [Int]
    /// Parti presenti più di una volta (per esempio scaricate due volte).
    public let doppie: [Int]

    // creati a ogni uso (pochi zip): così non c'è stato condiviso fra i thread
    static var schemaTakeout: NSRegularExpression { try! NSRegularExpression(
        pattern: #"^(takeout-[0-9]{8}T[0-9]{6}Z(?:-[0-9]+)*)-([0-9]{3,})(?: ?\([0-9]+\))?\.zip$"#,
        options: [.caseInsensitive]) }
    static var schemaICloud: NSRegularExpression { try! NSRegularExpression(
        pattern: #"^(iCloud Photos) Part ([0-9]+) of ([0-9]+)(?: ?\([0-9]+\))?\.zip$"#,
        options: [.caseInsensitive]) }

    /// Il nome dello zip segue lo schema di Google Takeout?
    public static func eNomeTakeout(_ nome: String) -> Bool { cattura(schemaTakeout, nome) != nil }
    /// Il nome dello zip segue lo schema di iCloud (privacy.apple.com)?
    public static func eNomeICloud(_ nome: String) -> Bool { cattura(schemaICloud, nome) != nil }
    /// Il nome di una cartella è quello di una parte di iCloud già estratta («iCloud Photos Part 2 of 3»)?
    /// Serve al Pianificatore per riconoscere le parti anche quando gli zip sono stati aperti.
    public static func eCartellaICloud(_ nome: String) -> Bool {
        let schema = try! NSRegularExpression(pattern: #"^iCloud Photos Part [0-9]+ of [0-9]+(?: ?\([0-9]+\))?$"#,
                                              options: [.caseInsensitive])
        return cattura(schema, nome) != nil
    }

    /// Raggruppa gli zip per esportazione e trova le parti mancanti o doppie.
    public static func trova(nomiZip: [String]) -> [SequenzaParti] {
        var takeout: [String: [Int]] = [:]
        var icloud: [Int: [Int]] = [:]   // totale dichiarato -> numeri trovati
        for nome in nomiZip {
            if let g = cattura(schemaTakeout, nome), let n = Int(g[2]) {
                takeout[g[1], default: []].append(n)
            } else if let g = cattura(schemaICloud, nome), let n = Int(g[2]), let m = Int(g[3]) {
                icloud[m, default: []].append(n)
            }
        }
        var risultato: [SequenzaParti] = []
        for (prefisso, numeri) in takeout.sorted(by: { $0.key < $1.key }) {
            let presenti = Set(numeri)
            let massimo = numeri.max() ?? 0
            risultato.append(SequenzaParti(
                tipo: .takeout, prefisso: prefisso, trovate: presenti.sorted(), totaleDichiarato: nil,
                mancanti: (1...max(1, massimo)).filter { !presenti.contains($0) },
                doppie: doppioni(numeri)))
        }
        for (totale, numeri) in icloud.sorted(by: { $0.key < $1.key }) {
            let presenti = Set(numeri)
            risultato.append(SequenzaParti(
                tipo: .icloud, prefisso: "iCloud Photos", trovate: presenti.sorted(), totaleDichiarato: totale,
                mancanti: (1...max(1, totale)).filter { !presenti.contains($0) },
                doppie: doppioni(numeri)))
        }
        return risultato
    }

    private static func doppioni(_ numeri: [Int]) -> [Int] {
        var visti: [Int: Int] = [:]
        for n in numeri { visti[n, default: 0] += 1 }
        return visti.filter { $0.value > 1 }.map(\.key).sorted()
    }

    private static func cattura(_ schema: NSRegularExpression, _ testo: String) -> [String]? {
        let intero = NSRange(testo.startIndex..., in: testo)
        guard let m = schema.firstMatch(in: testo, range: intero) else { return nil }
        return (0..<m.numberOfRanges).map { i in
            guard let r = Range(m.range(at: i), in: testo) else { return "" }
            return String(testo[r])
        }
    }
}
