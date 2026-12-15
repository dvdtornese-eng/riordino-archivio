// Riconoscitore.swift
// Decide che tipo di backup è, DAL CONTENUTO (spec § 6). I nomi servono solo da conferma.
//
// Google Takeout: servono almeno due segnali concordi, e almeno uno deve venire dal contenuto o
// dalla struttura dentro gli zip (mai solo dai nomi).
// iCloud Foto: ordine della ricerca § A7: libreria .photoslibrary → copia da privacy.apple.com
// (Photo Details.csv con le 8 colonne, Albums/*.csv) → struttura icloudpd AAAA/MM/GG →
// esportazione dall'app Foto (.xmp, .aae). I segnali Apple si cercano solo FUORI da Takeout/
// (un iPhone che salva su Google Foto mette anche lì file .AAE o nomi IMG_E…).
// Una cartella con dentro sia Google sia Apple è «mista» e va rifiutata.

import Foundation

public enum TipoBackup: String, Codable, Sendable {
    case googleTakeout = "google-takeout"
    case iCloudFoto = "icloud-foto"
    case misto
    case sconosciuto
    case vuoto
}

public enum FormaICloud: String, Codable, Sendable {
    /// Libreria del Mac (.photoslibrary): non gestita nella versione 1.
    case libreriaFoto = "libreria-foto"
    /// Copia dei dati da privacy.apple.com (Photo Details.csv, Albums/*.csv).
    case privacyApple = "privacy-apple"
    /// Scaricata con icloudpd (cartelle AAAA/MM/GG).
    case icloudpd
    /// Esportazione dall'app Foto del Mac (.xmp o .aae accanto alle foto).
    case esportazioneFoto = "esportazione-app-foto"
}

public struct Segnale: Codable, Sendable, Equatable {
    public enum Famiglia: String, Codable, Sendable { case google, apple }
    /// Da dove viene il segnale: dal contenuto dei file, dalla struttura delle cartelle o solo da un nome.
    public enum Natura: String, Codable, Sendable { case contenuto, struttura, nome }

    public let famiglia: Famiglia
    public let codice: String
    public let natura: Natura
    public let quanti: Int
    public let descrizione: String
}

/// Gli indizi raccolti leggendo la cartella (numeri di file per ogni indizio).
public struct Indizi: Sendable, Equatable {
    // Google
    public var zipConNomeTakeout = 0
    public var fileSottoTakeout = 0
    public var archiveBrowser = 0
    public var jsonFotoGoogle = 0
    public var mboxGmail = 0
    public var nomiLocalizzatiGoogle = 0
    // Apple (solo fuori da Takeout/)
    public var photoDetails = 0
    public var csvAlbum = 0
    public var csvRicordi = 0
    public var zipConNomeICloud = 0
    public var mediaInAnnoMeseGiorno = 0
    public var indiziIcloudpd = 0
    public var librerieFoto = 0
    public var aaeApple = 0
    public var xmpAccanto = 0
    // generali
    public var elementi = 0
    public var media = 0

    public init() {}
}

public struct Riconoscimento: Codable, Sendable {
    public let tipo: TipoBackup
    public let formaICloud: FormaICloud?
    public let segnali: [Segnale]
    /// Spiegazione in parole semplici per l'utente.
    public let spiegazione: String
}

public enum Riconoscitore {
    public static func decidi(_ i: Indizi) -> Riconoscimento {
        var segnali: [Segnale] = []
        func s(_ f: Segnale.Famiglia, _ codice: String, _ natura: Segnale.Natura, _ n: Int, _ testo: String) {
            if n > 0 { segnali.append(Segnale(famiglia: f, codice: codice, natura: natura, quanti: n, descrizione: testo)) }
        }
        s(.google, "json-foto-google", .contenuto, i.jsonFotoGoogle, "file di dati di Google Foto (con la data di scatto)")
        s(.google, "mbox-gmail", .contenuto, i.mboxGmail, "posta di Gmail (intestazioni X-Gmail-Labels o X-GM-THRID)")
        s(.google, "radice-takeout", .struttura, i.fileSottoTakeout, "file dentro la cartella «Takeout»")
        s(.google, "archive-browser", .struttura, i.archiveBrowser, "pagina archive_browser.html di Takeout")
        s(.google, "nome-zip-takeout", .nome, i.zipConNomeTakeout, "zip con il nome dei file di Takeout")
        s(.google, "nomi-localizzati", .nome, i.nomiLocalizzatiGoogle, "cartelle con i nomi usati da Google (Google Foto, Posta, Archivio…)")

        s(.apple, "libreria-foto", .struttura, i.librerieFoto, "libreria di Foto del Mac (.photoslibrary)")
        s(.apple, "photo-details-csv", .contenuto, i.photoDetails, "elenco «Photo Details.csv» con le 8 colonne di Apple")
        s(.apple, "album-csv", .contenuto, i.csvAlbum, "elenchi degli album di iCloud (Albums/*.csv)")
        s(.apple, "ricordi-csv", .contenuto, i.csvRicordi, "elenchi dei ricordi di iCloud (Memories/*.csv)")
        s(.apple, "struttura-icloudpd", .struttura, i.mediaInAnnoMeseGiorno, "foto in cartelle anno/mese/giorno (icloudpd)")
        s(.apple, "indizi-icloudpd", .nome, i.indiziIcloudpd, "file con i nomi usati da icloudpd (_HEVC.MOV, .icloudpd-pruned)")
        s(.apple, "aae-apple", .contenuto, i.aaeApple, "istruzioni di modifica delle foto di Apple (.AAE)")
        s(.apple, "xmp-accanto", .struttura, i.xmpAccanto, "file .xmp accanto alle foto")
        s(.apple, "nome-zip-icloud", .nome, i.zipConNomeICloud, "zip con il nome «iCloud Photos Part N of M»")

        let google = segnali.filter { $0.famiglia == .google }
        let eGoogle = google.count >= 2 && google.contains { $0.natura != .nome }

        let forma: FormaICloud?
        if i.librerieFoto > 0 {
            forma = .libreriaFoto
        } else if i.photoDetails > 0 || i.csvAlbum > 0 || i.zipConNomeICloud > 0 {
            forma = .privacyApple
        } else if i.mediaInAnnoMeseGiorno > 0 {
            forma = .icloudpd
        } else if i.aaeApple > 0 || i.xmpAccanto > 0 {
            forma = .esportazioneFoto
        } else {
            forma = nil
        }
        // per dire «misto» servono segnali Apple forti, non solo .AAE o .xmp
        let appleForte = forma != nil && forma != .esportazioneFoto

        let tipo: TipoBackup
        if eGoogle && appleForte {
            tipo = .misto
        } else if eGoogle {
            tipo = .googleTakeout
        } else if forma != nil {
            tipo = .iCloudFoto
        } else if i.elementi == 0 {
            tipo = .vuoto
        } else {
            tipo = .sconosciuto
        }

        let spiegazione: String
        switch tipo {
        case .googleTakeout:
            spiegazione = "È un backup di Google Takeout: l'ho riconosciuto da \(google.count) segnali."
        case .iCloudFoto:
            switch forma {
            case .libreriaFoto?:
                spiegazione = "È una libreria di Foto del Mac (.photoslibrary). Questa versione non la apre: "
                    + "esporta le foto dall'app Foto e scegli la cartella esportata."
            case .privacyApple?:
                spiegazione = "È una copia di iCloud Foto scaricata da privacy.apple.com."
            case .icloudpd?:
                spiegazione = "Sembra una cartella di iCloud Foto scaricata con icloudpd (cartelle anno/mese/giorno)."
            case .esportazioneFoto?, nil:
                spiegazione = "Sembra un'esportazione dall'app Foto del Mac."
            }
        case .misto:
            spiegazione = "Nella cartella ci sono sia un backup di Google sia uno di Apple. "
                + "Metti i backup Google e Apple in due cartelle diverse."
        case .vuoto:
            spiegazione = "La cartella è vuota: non c'è nessun backup da analizzare."
        case .sconosciuto:
            spiegazione = i.media > 0
                ? "Non riconosco il tipo di backup: ci sono foto e video, ma senza i dati di Google o di Apple. Non è giusto? Scegli tu il tipo."
                : "Non riconosco il tipo di backup. Non è giusto? Scegli tu il tipo."
        }
        return Riconoscimento(tipo: tipo, formaICloud: tipo == .iCloudFoto || tipo == .misto ? forma : nil,
                              segnali: segnali, spiegazione: spiegazione)
    }
}
