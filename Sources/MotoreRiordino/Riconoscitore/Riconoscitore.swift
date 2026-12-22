// Riconoscitore.swift
// Decide che tipo di backup è, DAL CONTENUTO (spec § 6). I nomi servono solo da conferma.
//
// Google Takeout: servono almeno due segnali concordi, e almeno uno deve venire dal contenuto o
// dalla struttura dentro gli zip (mai solo dai nomi). La cartella «Takeout» può mancare (l'utente ha scelto
// «Google Foto», o le ha cambiato nome): allora vale la disposizione dei file di dati accanto alle foto.
// iCloud Foto: ordine della ricerca § A7: copia da privacy.apple.com (Photo Details.csv con le 8 colonne,
// Albums/*.csv) → struttura icloudpd AAAA/MM/GG → zip di iCloud.com → esportazione dall'app Foto (.xmp, .aae).
// I segnali Apple si cercano solo FUORI da Takeout/ (un iPhone che salva su Google Foto mette anche lì file .AAE o
// nomi IMG_E…). Una libreria .photoslibrary non si apre: decide il tipo solo se nella cartella non c'è altro.
// Una cartella con dentro sia Google sia Apple è «mista» e va rifiutata.
// Se non è né Google né Apple ma è fatta soprattutto di foto e video, è una cartella di foto qualsiasi: si riordina
// con le stesse regole di iCloud Foto, solo con le date dei file.
// L'utente può sempre dire lui il tipo («Non è giusto? Scegli tu il tipo»): allora decide lui.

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
    /// Foto scelte e scaricate da iCloud.com («iCloud Photos.zip»): solo i file, senza elenchi.
    case iCloudWeb = "icloud-com"
    /// Esportazione dall'app Foto del Mac (.xmp o .aae accanto alle foto).
    case esportazioneFoto = "esportazione-app-foto"
    /// Una cartella di foto e video qualsiasi, senza i dati di Google o di Apple.
    case cartellaFoto = "cartella-di-foto"

    /// Le cartelle le ha fatte l'utente (o l'app Foto con i suoi album): i loro nomi dicono qualcosa delle foto.
    var conCartelleDellUtente: Bool { self == .cartellaFoto || self == .esportazioneFoto || self == .iCloudWeb }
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
    /// Foto con il loro file di dati, o caselle di Gmail, in un backup senza la cartella «Takeout».
    public var senzaTakeout = 0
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
    /// Foto e video dentro uno zip, o una cartella, con il nome che dà iCloud.com.
    public var mediaICloudWeb = 0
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
    /// `forzato`: il tipo scelto dall'utente (Google Takeout o iCloud Foto), che vince sui segnali.
    public static func decidi(_ i: Indizi, forzato: TipoBackup? = nil) -> Riconoscimento {
        var segnali: [Segnale] = []
        func s(_ f: Segnale.Famiglia, _ codice: String, _ natura: Segnale.Natura, _ n: Int, _ testo: String) {
            if n > 0 { segnali.append(Segnale(famiglia: f, codice: codice, natura: natura, quanti: n, descrizione: testo)) }
        }
        s(.google, "json-foto-google", .contenuto, i.jsonFotoGoogle, "file di dati di Google Foto (con la data di scatto)")
        s(.google, "mbox-gmail", .contenuto, i.mboxGmail, "posta di Gmail (intestazioni X-Gmail-Labels o X-GM-THRID)")
        s(.google, "radice-takeout", .struttura, i.fileSottoTakeout, "file dentro la cartella «Takeout»")
        s(.google, "senza-takeout", .struttura, i.senzaTakeout, "file disposti come in Takeout, senza la cartella «Takeout»")
        s(.google, "archive-browser", .struttura, i.archiveBrowser, "pagina archive_browser.html di Takeout")
        s(.google, "nome-zip-takeout", .nome, i.zipConNomeTakeout, "zip con il nome dei file di Takeout")
        s(.google, "nomi-localizzati", .nome, i.nomiLocalizzatiGoogle, "cartelle con i nomi usati da Google (Google Foto, Posta, Archivio…)")

        s(.apple, "libreria-foto", .struttura, i.librerieFoto, "libreria di Foto del Mac (.photoslibrary)")
        s(.apple, "photo-details-csv", .contenuto, i.photoDetails, "elenco «Photo Details.csv» con le 8 colonne di Apple")
        s(.apple, "album-csv", .contenuto, i.csvAlbum, "elenchi degli album di iCloud (Albums/*.csv)")
        s(.apple, "ricordi-csv", .contenuto, i.csvRicordi, "elenchi dei ricordi di iCloud (Memories/*.csv)")
        s(.apple, "struttura-icloudpd", .struttura, i.mediaInAnnoMeseGiorno, "foto in cartelle anno/mese/giorno (icloudpd)")
        s(.apple, "indizi-icloudpd", .nome, i.indiziIcloudpd, "file con i nomi usati da icloudpd (_HEVC.MOV, .icloudpd-pruned)")
        s(.apple, "icloud-com", .struttura, i.mediaICloudWeb, "foto dentro «iCloud Photos», come le scarica iCloud.com")
        s(.apple, "aae-apple", .contenuto, i.aaeApple, "istruzioni di modifica delle foto di Apple (.AAE)")
        s(.apple, "xmp-accanto", .struttura, i.xmpAccanto, "file .xmp accanto alle foto")
        s(.apple, "nome-zip-icloud", .nome, i.zipConNomeICloud, "zip con il nome «iCloud Photos Part N of M»")

        let google = segnali.filter { $0.famiglia == .google }
        let eGoogle = google.count >= 2 && google.contains { $0.natura != .nome }

        var forma: FormaICloud?
        if i.photoDetails > 0 || i.csvAlbum > 0 || i.zipConNomeICloud > 0 {
            forma = .privacyApple
        } else if i.mediaInAnnoMeseGiorno > 0 {
            forma = .icloudpd
        } else if i.mediaICloudWeb > 0 {
            forma = .iCloudWeb
        } else if i.aaeApple > 0 || i.xmpAccanto > 0 {
            forma = .esportazioneFoto
        } else if i.media > 0 && (forzato == .iCloudFoto || i.media * 2 >= i.elementi) {
            forma = .cartellaFoto
        } else if i.librerieFoto > 0 {
            forma = .libreriaFoto
        }
        // per dire «misto» servono segnali Apple forti, non solo .AAE o .xmp
        let appleForte = forma == .privacyApple || forma == .icloudpd || forma == .iCloudWeb

        let tipo: TipoBackup
        if let f = forzato, f == .googleTakeout || f == .iCloudFoto, i.elementi > 0 {
            tipo = f
            if f == .iCloudFoto && (forma == nil || forma == .libreriaFoto) { forma = .cartellaFoto }
        } else if eGoogle && appleForte {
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
        case .googleTakeout where forzato != nil:
            spiegazione = "Lo tratto come un backup di Google Takeout: l'hai scelto tu."
        case .iCloudFoto where forzato != nil && forma == .cartellaFoto:
            spiegazione = "Lo tratto come una cartella di foto e video: l'hai scelto tu."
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
            case .iCloudWeb?:
                spiegazione = "Sono foto scaricate da iCloud.com («iCloud Photos»): non hanno elenchi di date, uso quelle dentro i file."
            case .cartellaFoto?:
                spiegazione = "È una cartella di foto e video, senza i dati di Google o di Apple: la riordino con le date dentro i "
                    + "file, nei nomi e nelle cartelle."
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
                ? "Non riconosco il tipo di backup: ci sono foto e video, ma sono meno degli altri file e senza i dati di Google o di "
                    + "Apple. Non è giusto? Scegli tu il tipo."
                : "Non riconosco il tipo di backup. Non è giusto? Scegli tu il tipo."
        }
        return Riconoscimento(tipo: tipo, formaICloud: tipo == .iCloudFoto || tipo == .misto ? forma : nil,
                              segnali: segnali, spiegazione: spiegazione)
    }
}
