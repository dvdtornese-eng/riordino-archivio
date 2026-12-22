// Analisi.swift
// I dati della scheda «Cosa c'è nel tuo backup» (spec § 7.3). Si scrivono anche in JSON (riordino analizza --json).

import Foundation

public struct Analisi: Codable, Sendable {
    public var versione = 1
    public let cartella: String
    public let riconoscimento: Riconoscimento
    public let totale: Totale
    public let archivi: [SchedaArchivio]
    public let parti: [SequenzaParti]
    public let percorsiInPiuZip: Inventario.PercorsiDoppi
    public let google: RiepilogoGoogle?
    public let icloud: RiepilogoICloud?
    public let problemi: [Problema]
    /// Promessa del passo 1: nella cartella analizzata non si è scritto nulla.
    public var soloLettura = true
}

public struct Totale: Codable, Sendable {
    public var zip = 0
    /// Byte occupati dagli zip sul disco.
    public var byteZip: UInt64 = 0
    /// Byte dei file sciolti più quelli dei file dentro gli zip, una volta estratti.
    public var byteEstratti: UInt64 = 0
    public var file = 0
    public var fileSciolti = 0
    public var fileNegliZip = 0
    public var ignorati = 0
}

public struct Problema: Codable, Sendable {
    public enum Gravita: String, Codable, Sendable { case info, avviso, grave }
    public let gravita: Gravita
    public let codice: String
    /// Cosa succede, perché, cosa puoi fare: in parole semplici.
    public let messaggio: String
    public let quanti: Int
    public var esempi: [String] = []
}

public struct RiepilogoGoogle: Codable, Sendable {
    public var foto: RiepilogoFotoGoogle?
    public var posta: RiepilogoPosta?
    public var drive: RiepilogoDrive?
    public var altriServizi: [ServizioAltro] = []
    /// File direttamente in «Takeout/» (per esempio archive_browser.html).
    public var fileTakeout = 0
    /// File nella cartella scelta ma fuori da «Takeout/».
    public var fileFuoriTakeout = 0
    /// La cartella «Takeout» non c'è: i servizi si sono riconosciuti dalla disposizione dei file.
    public var senzaTakeout = false
}

public struct RiepilogoFotoGoogle: Codable, Sendable {
    /// Nome della cartella del servizio (per esempio «Google Foto»).
    public let cartella: String
    /// «contenuto» se riconosciuta dai file di dati, «nome» se solo dal nome della cartella.
    public let riconosciutaDa: String
    public var immagini = 0
    public var video = 0
    public var annoDa: Int?
    public var annoA: Int?
    public var cartelleAnno = 0
    public var album = 0
    public var inArchivio = 0
    public var nelCestino = 0
    public var bloccate = 0
    /// Copie in più della stessa foto (stessa dimensione e stesso CRC) fra album e cartelle per anno.
    public var copieInPiu = 0
    /// Foto che stanno solo in un album e non nelle cartelle per anno.
    public var soloInAlbum = 0
    public var fileDiDati = 0
    public var datiAlbum = 0
    public var altriJSON = 0
    public var abbinamento = RiepilogoAbbinamento()
    public var estensioneSbagliata = 0
    public var esempiEstensioneSbagliata: [String] = []
    public var nomiNFD = 0
}

public struct RiepilogoAbbinamento: Codable, Sendable {
    public var conDatiPropri = 0
    public var datiDellOriginale = 0
    public var datiDellaFotoCompagna = 0
    public var senzaDati = 0
    public var datiSenzaFoto = 0
    public var perRegola: [String: Int] = [:]
    public var esempiSenzaDati: [String] = []
    public var esempiDatiSenzaFoto: [String] = []
}

public struct RiepilogoPosta: Codable, Sendable {
    public let cartella: String
    public var fileMbox = 0
    public var byte: UInt64 = 0
    public var conIntestazioniGmail = 0
    /// nil se i messaggi non sono stati contati.
    public var messaggi: Int?
    public var annoDa: Int?
    public var annoA: Int?
    public var etichette: Int?
}

public struct RiepilogoDrive: Codable, Sendable {
    public let cartella: String
    public var file = 0
    public var cartelle = 0
    public var byte: UInt64 = 0
    public var perTipo: [String: Int] = [:]
    /// File con «(1)», «(2)»… accanto a un file con lo stesso nome nella stessa cartella.
    public var nomiNumerati = 0
}

public struct ServizioAltro: Codable, Sendable {
    public let cartella: String
    public var file = 0
    public var byte: UInt64 = 0
    /// Cosa sembra dal contenuto: «calendario», «contatti».
    public var contenuto: String?
}

public struct RiepilogoICloud: Codable, Sendable {
    public var immagini = 0
    public var video = 0
    public var annoDa: Int?
    public var annoA: Int?
    public var fileDettagli = 0
    public var fileDettagliConColonneGiuste = 0
    public var righeDettagli = 0
    /// Foto con la loro riga in «Photo Details.csv» (nil se non c'è nessun CSV).
    public var conRiga: Int?
    public var senzaRiga: Int?
    public var righeSenzaFile: Int?
    public var preferite = 0
    public var nascoste = 0
    public var eliminate = 0
    public var album = 0
    public var vociAlbum = 0
    public var ricordi = 0
    /// Versioni modificate (IMG_E…) con l'originale accanto.
    public var modificate = 0
    public var aae = 0
    public var livePhoto = 0
    /// Stesso nome in parti diverse con contenuto diverso: sono foto diverse.
    public var nomiUgualiTraParti = 0
    public var inCartelleAnnoMeseGiorno = 0
    public var estensioneSbagliata = 0
    public var nomiNFD = 0
}

public struct OpzioniAnalisi: Sendable {
    /// Scorre le mbox per contare messaggi, anni ed etichette.
    public var contaPosta = true
    /// Legge i primi byte delle foto per scoprire le estensioni sbagliate.
    public var tipoVero = true
    /// Il tipo scelto dall'utente quando quello riconosciuto non è giusto (Google Takeout o iCloud Foto); nil = lo decide il
    /// programma.
    public var tipoForzato: TipoBackup?
    public init() {}
}
