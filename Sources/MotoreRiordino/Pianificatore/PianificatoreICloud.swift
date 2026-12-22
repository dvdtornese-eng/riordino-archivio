// PianificatoreICloud.swift
// Il piano per una copia di iCloud Foto (spec § 6.2 e § 8.1; passo 8, «procedura A»). Non è una strada a parte:
// prepara le proposte (il destino di ogni file) e poi il piano passa dalle stesse fasi di Google Takeout
// (doppioni per contenuto → dati accanto alla foto → nomi → viste → voci e conti, in Pianificatore.swift), e dopo
// dalla stessa copia, dallo stesso riordino sul posto, dalla stessa verifica e dallo stesso annullamento.
// SOLO LETTURA, come tutto il Pianificatore. iCloud non si mescola mai con Google: una cartella con dentro tutti e
// due è «mista» e si rifiuta prima di arrivare qui.
//
// Forme gestite: la copia scaricata da privacy.apple.com (zip «iCloud Photos Part N of M», anche già estratti),
// le cartelle di icloudpd (AAAA/MM/GG), le foto scaricate da iCloud.com («iCloud Photos.zip»), l'esportazione dall'app
// Foto e una cartella di foto e video qualsiasi. La libreria di Foto del Mac no (spec § 16).
//
// La data di ogni foto o video (spec § 8.1, nell'ordine):
//   1. la sua riga di «Photo Details.csv» (colonna originalCreationDate, in UTC, portata al fuso del piano). La riga
//      vale solo per i file della STESSA cartella dello STESSO zip (ogni parte ha il suo elenco): i nomi IMG_1234 si
//      ripetono fra le parti e il nome da solo non basta mai; [DA VERIFICARE] su un export vero che l'elenco stia
//      accanto alle foto, come nella ricerca (§ A1: «Photos/Photo Details.csv»);
//   2. le cartelle anno/mese/giorno in cui sta (icloudpd), così come sono scritte;
//   3. la data scritta dentro il file (EXIF, data di ripresa del video: DataNelFile.swift);
//   4. la data nel nome del file (IMG_20190714_…);
//   5. senza gli elenchi di Apple né le cartelle di icloudpd: la data scritta nel nome delle cartelle (CartelleUtente), il
//      giorno o almeno l'anno («Foto/2019/Senza mese»). Se il file dice solo quando è stato creato e l'anno della cartella
//      è un altro, vale la cartella;
//   6. altrimenti «Foto/Senza data».
// Lo «stesso scatto» (spec § 8.1: si muovono insieme): la foto, il video della Live Photo, la versione modificata
// IMG_E…, le istruzioni .AAE e il .xmp, riconosciuti dal nome (ScattoApple) nella stessa cartella dello stesso zip,
// stanno nella stessa cartella con la data della foto. Se due file con lo stesso nome hanno date lontane più di un
// giorno non sono lo stesso scatto (il contatore IMG_9999 riparte) e restano separati.
//
// [PROPOSTA] da far confermare a Davide (scritte nel LEGGIMI):
// - eliminate di recente (colonna «deleted» o cartella «Recently Deleted»), nascoste (colonna «hidden») e i file che
//   icloudpd ha messo da parte (.icloudpd-pruned) vanno in Foto/Eliminati di recente, Foto/Nascosti e
//   Foto/Non più su iCloud: mai mescolati con le altre, senza viste negli album né fra le preferite;
// - gli album di Apple (Albums/*.csv) sono viste in Foto/Album/<album>/; le preferite in Foto/Album/Preferiti/;
//   i ricordi (Memories/*.csv) non diventano viste;
// - gli elenchi CSV di Apple, le .AAE e i .xmp si conservano in Foto/.metadati (D6: le foto restano intatte);
// - senza gli elenchi di Apple, le cartelle con un nome che dice qualcosa diventano viste in Foto/Album.

import Foundation

/// Dove sta un file: lo stesso zip (nil = file sciolto) e la stessa cartella.
struct LuogoApple: Hashable {
    let archivio: Int?
    let cartella: String
}

/// Lo stesso scatto: stesso luogo e stessa chiave (ScattoApple.chiave).
struct ChiaveScatto: Hashable, Comparable {
    let archivio: Int
    let cartella: String
    let chiave: String

    static func < (a: ChiaveScatto, b: ChiaveScatto) -> Bool {
        (a.archivio, a.cartella, a.chiave) < (b.archivio, b.cartella, b.chiave)
    }
}

/// Quello che dicono di un nome le righe di «Photo Details.csv» della sua cartella (se le righe sono più d'una,
/// le colonne sì/no valgono se una qualsiasi dice sì; la data vale solo se tutte quelle leggibili dicono lo stesso giorno).
struct RigaApple {
    /// Indice (in `elementi`) del primo «Photo Details.csv» che cita il nome.
    let csv: Int
    var date: [DataApple] = []
    var illeggibili = 0
    var preferita = false
    var nascosta = false
    var eliminata = false
}

/// Perché una foto si tiene separata dalle altre (in ordine di precedenza).
enum SeparazioneApple: Int, Comparable {
    case eliminata = 0
    case nascosta = 1
    case nonPiuSuICloud = 2

    var cartella: String {
        switch self {
        case .eliminata: return NomiRisultato.eliminatiDiRecente
        case .nascosta: return NomiRisultato.nascosti
        case .nonPiuSuICloud: return NomiRisultato.nonPiuSuICloud
        }
    }

    var motivo: String {
        switch self {
        case .eliminata: return "era fra gli eliminati di recente di iCloud"
        case .nascosta: return "era fra le foto nascoste di iCloud"
        case .nonPiuSuICloud: return "icloudpd l'aveva messa da parte perché non è più su iCloud"
        }
    }

    static func < (a: SeparazioneApple, b: SeparazioneApple) -> Bool { a.rawValue < b.rawValue }
}

extension Pianificazione {
    /// Il tipo di un elenco CSV di Apple.
    enum ElencoApple { case dettagli, album, ricordi, altro }

    /// La parte da cui viene un file: lo zip, oppure la cartella «iCloud Photos Part N of M» di uno zip già estratto;
    /// "" per gli altri file sciolti (una cartella sola). Serve a capire a quale file si riferisce una voce d'album.
    func parteApple(_ k: Int) -> String {
        let e = elementi[k]
        if let a = e.archivio { return "zip \(a)" }
        if let c = Percorsi.componenti(e.percorsoNFC).dropLast().first(where: SequenzaParti.eCartellaICloud) {
            return "cartella " + c
        }
        return ""
    }

    /// In Foto/.metadati i file di uno zip stanno sotto il nome della sua parte («iCloud Photos Part 1 of 3»), così gli
    /// elenchi con lo stesso nome di parti diverse non si confondono; nessuna cartella in più se lo zip la ha già dentro.
    func cartellaDellaParte(_ e: Elemento) -> [String] {
        guard let a = e.archivio else { return [] }
        let parte = nomeDelloZip(a)
        return Percorsi.componenti(e.percorsoNFC).first == parte ? [] : [parte]
    }

    /// Il nome di uno zip senza «.zip»; per una parte scaricata a metà, il nome della parte.
    func nomeDelloZip(_ a: Int) -> String {
        Percorsi.nfc(Percorsi.radice(SequenzaParti.nomeCompleto(Percorsi.nome(lavoro.inventario.archivi[a].nome))))
    }

    /// Non ci sono gli elenchi di Apple: contano i nomi delle cartelle (CartelleUtente).
    var conCartelleDellUtente: Bool { analisi.riconoscimento.formaICloud?.conCartelleDellUtente == true }

    /// Il giorno delle cartelle anno/mese/giorno (icloudpd) in cui sta il file, se ci sono e il giorno esiste.
    static func giornoDalleCartelle(_ percorso: String) -> Giorno? {
        let c = Percorsi.componenti(percorso)
        guard Lavoro.inAnnoMeseGiorno(c) else { return nil }
        let n = c.count
        guard let a = Int(c[n - 4]), let m = Int(c[n - 3]), let g = Int(c[n - 2]) else { return nil }
        return Giorno(anno: a, mese: m, giorno: g)
    }

    /// Giorni di distanza fra due giorni «AAAA-MM-GG» (nil se uno dei due non è un giorno).
    static func distanzaInGiorni(_ a: String, _ b: String) -> Int64? {
        guard let x = Giorno(testo: a), let y = Giorno(testo: b) else { return nil }
        return abs(DataApple.giorniDal1970(x.anno, x.mese, x.giorno) - DataApple.giorniDal1970(y.anno, y.mese, y.giorno))
    }

    // MARK: - il destino proposto per ogni file

    mutating func proponiICloud() {
        let fuso = opzioni.fusoOrario
        proposte = elementi.indices.map { _ in Proposta(categoria: .fuoriTakeout, destino: .nonRiconosciuto, percorso: nil, motivo: "") }
        // i file dentro una cartella «Takeout» non sono di Apple: si mettono da parte (qui sotto)
        let apple = elementi.indices.filter { !lavoro.posti[$0].sottoTakeout }
        var problemi: [Problema] = []
        func aggiungi(_ g: Problema.Gravita, _ codice: String, _ esempi: [String], _ messaggio: String) {
            guard !esempi.isEmpty else { return }
            problemi.append(Problema(gravita: g, codice: codice, messaggio: messaggio, quanti: esempi.count,
                                     esempi: Array(esempi.prefix(5))))
        }

        // --- 1. gli elenchi di Apple: «Photo Details.csv» (per nome di colonna), album, ricordi
        var righe: [LuogoApple: [String: RigaApple]] = [:]
        var elenchi: [Int: ElencoApple] = [:]
        var album: [(k: Int, nome: String, voci: [String])] = []
        var righeStorte: [String] = []
        var nonLetti: [String] = []
        for k in apple where elementi[k].estensione == "csv" {
            let e = elementi[k]
            guard let b = lavoro.primiByte[k] else {
                if conCartelleDellUtente { continue }   // è un file dell'utente, non un elenco di Apple
                elenchi[k] = .altro
                nonLetti.append(da(e))
                continue
            }
            let tutte = LettoreCSV.righe(b)
            let cartella = Percorsi.componenti(e.percorsoNFC).dropLast().last
            let prima = tutte.first?.first?.trimmingCharacters(in: .whitespaces) ?? ""
            if let intestazione = tutte.first, let c = LettoreCSV.colonneDiDettagli(intestazione) {
                elenchi[k] = .dettagli
                let luogo = LuogoApple(archivio: e.archivio, cartella: e.cartella)
                for (n, riga) in tutte.dropFirst().enumerated() {
                    guard riga.count == intestazione.count else { righeStorte.append("\(da(e)), riga \(n + 2)"); continue }
                    let nome = Percorsi.nfc(riga[c["imgName"]!].trimmingCharacters(in: .whitespaces))
                    guard !nome.isEmpty else { continue }
                    var r = righe[luogo]?[nome] ?? RigaApple(csv: k)
                    let testo = riga[c["originalCreationDate"]!]
                    if let d = DataApple.leggi(testo) {
                        r.date.append(d)
                    } else if !testo.trimmingCharacters(in: .whitespaces).isEmpty {
                        r.illeggibili += 1
                    }
                    r.preferita = r.preferita || LettoreCSV.si(riga[c["favorite"]!])
                    r.nascosta = r.nascosta || LettoreCSV.si(riga[c["hidden"]!])
                    r.eliminata = r.eliminata || LettoreCSV.si(riga[c["deleted"]!])
                    righe[luogo, default: [:]][nome] = r
                }
            } else if cartella == NomiApple.album, LettoreCSV.colonneAlbum.contains(prima) {
                elenchi[k] = .album
                let voci = tutte.dropFirst().compactMap { $0.first }
                    .map { Percorsi.nfc($0.trimmingCharacters(in: .whitespaces)) }.filter { !$0.isEmpty }
                album.append((k, Percorsi.nfc(Percorsi.radice(e.nome)), voci))
            } else if cartella == NomiApple.ricordi, LettoreCSV.colonneAlbum.contains(prima) {
                elenchi[k] = .ricordi
            } else if !conCartelleDellUtente {
                elenchi[k] = .altro
            }
        }

        // --- 2. la data propria di ogni foto e video
        let media = apple.filter { TipiFile.eMedia(elementi[$0].estensione) }
        var propria: [Int: DataFoto] = [:]
        var rigaDi: [Int: RigaApple] = [:]
        var dateIlleggibili: [String] = []
        var dateDiverse: [String] = []
        // quello che dicono le cartelle dell'utente, una volta per cartella
        var detto: [LuogoApple: (data: DataFoto?, album: String?)] = [:]
        if conCartelleDellUtente {
            for k in media {
                let e = elementi[k]
                let luogo = LuogoApple(archivio: e.archivio, cartella: e.cartella)
                if detto[luogo] != nil { continue }
                let cartelle = Array(Percorsi.componenti(e.percorsoNFC).dropLast())
                let zip: String? = e.archivio.map { nomeDelloZip($0) }
                detto[luogo] = (data: CartelleUtente.data(cartelle, zip: zip), album: CartelleUtente.album(cartelle, zip: zip))
            }
        }
        for k in media {
            let e = elementi[k]
            let dataCartella: DataFoto? = detto[LuogoApple(archivio: e.archivio, cartella: e.cartella)]?.data
            if let r = righe[LuogoApple(archivio: e.archivio, cartella: e.cartella)]?[e.nome] {
                rigaDi[k] = r
                let giorni = Set(r.date.compactMap { $0.giorno(fuso: fuso)?.testo })
                if giorni.count == 1, let g = giorni.first, let d = r.date.first(where: { $0.giorno(fuso: fuso)?.testo == g }) {
                    propria[k] = DataFoto(giorno: g, fonte: .csvApple, istante: d.istante, da: r.csv + 1)
                } else if giorni.count > 1 {
                    dateDiverse.append(da(e))
                } else if r.illeggibili > 0 {
                    dateIlleggibili.append(da(e))
                }
            }
            if propria[k] == nil, let g = Self.giornoDalleCartelle(e.percorsoNFC) {
                propria[k] = DataFoto(giorno: g.testo, fonte: .cartellaGiorno, istante: nil, da: nil)
            }
            if propria[k] == nil, let t = dataDentroIlFile(k) {
                // un file che dice solo quando è stato creato, in una cartella di un altro anno: è la data di una copia
                var vale = true
                if !t.sicura, let d = dataCartella, let anno = Int(d.giorno.prefix(4)) { vale = Self.concorda(t.giorno, anno: anno) }
                if vale { propria[k] = DataFoto(giorno: t.giorno.testo, fonte: .dentroIlFile, istante: t.istante, da: nil) }
            }
            if propria[k] == nil, let g = DataNelNome.giorno(e.nome) {
                propria[k] = DataFoto(giorno: g.testo, fonte: .nomeFile, istante: nil, da: nil)
            }
            if propria[k] == nil { propria[k] = dataCartella }
        }

        // --- 3. lo stesso scatto: insieme, con la data della foto (il capo: l'originale, la foto prima del video)
        func chiaveScatto(_ k: Int) -> ChiaveScatto {
            let e = elementi[k]
            return ChiaveScatto(archivio: e.archivio ?? -1, cartella: e.cartella, chiave: ScattoApple.chiave(e.nome))
        }
        func primaNelloScatto(_ a: Int, _ b: Int) -> Bool {
            let x = elementi[a], y = elementi[b]
            return (ScattoApple.modificata(x.nome) ? 1 : 0, TipiFile.eVideo(x.estensione) ? 1 : 0, x.nome, a)
                < (ScattoApple.modificata(y.nome) ? 1 : 0, TipiFile.eVideo(y.estensione) ? 1 : 0, y.nome, b)
        }
        let gruppi = Dictionary(grouping: media, by: chiaveScatto)
        var data: [Int: DataFoto] = [:]
        var capoDi: [Int: Int] = [:]
        var capoDelGruppo: [ChiaveScatto: Int] = [:]
        var insiemeConAltraData: [String] = []
        var dateLontane: [String] = []
        for chiave in gruppi.keys.sorted() {
            let membri = gruppi[chiave]!.sorted(by: primaNelloScatto)
            let capo = membri[0]
            capoDelGruppo[chiave] = capo
            // la data di riferimento: quella del capo; se non ce l'ha, quella del primo che ne ha una. Un giorno vale più di
            // un anno solo
            let conGiorno: Int? = membri.first(where: { propria[$0] != nil && propria[$0]!.soloAnno == nil })
            let riferimento: Int? = conGiorno ?? membri.first(where: { propria[$0] != nil })
            for m in membri {
                capoDi[m] = capo
                guard let r = riferimento, let dr = propria[r] else { continue }   // nessuna data: insieme in «Senza data»
                if let dm = propria[m] {
                    if dm.giorno == dr.giorno { data[m] = dm; continue }
                    if dm.soloAnno != nil {
                        // di questo si sa solo l'anno della cartella: prende il giorno dell'altro
                    } else if let d = Self.distanzaInGiorni(dm.giorno, dr.giorno), d <= 1 {
                        // la Live Photo a cavallo della mezzanotte: il video segue la foto
                        insiemeConAltraData.append(da(elementi[m]))
                    } else {
                        // stesso nome, date lontane: non è lo stesso scatto
                        data[m] = dm
                        capoDi[m] = m
                        dateLontane.append(da(elementi[m]))
                        continue
                    }
                }
                data[m] = m == r ? dr : DataFoto(giorno: dr.giorno, fonte: .stessoScatto, istante: dr.istante, da: r + 1)
            }
        }

        // --- 4. separate, preferite, album: decisi per tutto lo scatto (se uno è nascosto, lo è anche il suo video)
        var separazione: [Int: SeparazioneApple] = [:]   // capo → separazione
        var preferito = Set<Int>()                        // capi
        for k in media {
            let e = elementi[k]
            let capo = capoDi[k]!
            let cartelle = Percorsi.componenti(e.percorsoNFC).dropLast()
            var s: SeparazioneApple?
            if rigaDi[k]?.eliminata == true || cartelle.contains(where: { NomiApple.eliminatiDiRecente.contains($0) }) { s = .eliminata }
            else if rigaDi[k]?.nascosta == true { s = .nascosta }
            else if cartelle.contains(NomiApple.potati) { s = .nonPiuSuICloud }
            if let s = s { separazione[capo] = min(separazione[capo] ?? s, s) }
            if rigaDi[k]?.preferita == true { preferito.insert(capo) }
        }
        // album: la voce indica un nome; vale il file con quel nome nella stessa parte, altrimenti l'unico con quel
        // nome in tutto il backup; se sono di più non si indovina (nessuna vista, il file resta nel suo anno)
        let mediaPerNome = Dictionary(grouping: media, by: { elementi[$0].nome })
        var albumDelCapo: [Int: [VistaAlbum]] = [:]
        var albumAmbigui: [String] = []
        var albumMancanti: [String] = []
        for a in album {
            let parte = parteApple(a.k)
            for nome in a.voci {
                let tutti = mediaPerNome[nome] ?? []
                let qui = tutti.filter { parteApple($0) == parte }
                let scelto: Int? = qui.count == 1 ? qui[0] : (qui.isEmpty && tutti.count == 1 ? tutti[0] : nil)
                guard let s = scelto else {
                    let voce = "«\(a.nome)»: \(nome)"
                    if tutti.isEmpty { albumMancanti.append(voce) } else { albumAmbigui.append(voce) }
                    continue
                }
                let capo = capoDi[s]!
                let vista = VistaAlbum(album: a.nome, motivo: "è nell'album «\(a.nome)» di iCloud (elenco «\(elementi[a.k].nome)»)")
                if !(albumDelCapo[capo] ?? []).contains(where: { $0.album == a.nome }) { albumDelCapo[capo, default: []].append(vista) }
            }
        }

        // senza gli elenchi di Apple gli album sono le cartelle dell'utente
        for k in media {
            guard let nome = detto[LuogoApple(archivio: elementi[k].archivio, cartella: elementi[k].cartella)]?.album else { continue }
            let capo = capoDi[k]!
            if (albumDelCapo[capo] ?? []).contains(where: { $0.album == nome }) { continue }
            albumDelCapo[capo, default: []].append(VistaAlbum(album: nome, motivo: "nel backup stava nella cartella «\(nome)»"))
        }

        // --- 5. le istruzioni .AAE e i .xmp: con il loro scatto, se c'è nella stessa cartella dello stesso zip
        for k in apple where ["aae", "xmp"].contains(elementi[k].estensione) {
            if let capo = capoDelGruppo[chiaveScatto(k)] { datiDelloScatto[k] = capo }
        }

        // --- 6. le proposte
        var separate: [SeparazioneApple: [String]] = [:]
        var preferite: [String] = []
        for (k, e) in elementi.enumerated() {
            var p: Proposta
            if lavoro.posti[k].sottoTakeout {
                p = Proposta(categoria: .takeout, destino: .nonRiconosciuto,
                             percorso: [NomiRisultato.daControllare] + Percorsi.componenti(e.percorsoNFC),
                             motivo: "è dentro una cartella «Takeout», ma questa è una copia di iCloud Foto: "
                                + "non lo mescolo con le foto di Apple, lo metto da parte")
            } else if TipiFile.eMedia(e.estensione) {
                let capo = capoDi[k]!
                let s = separazione[capo]
                var viste: [VistaAlbum] = []
                if s == nil {
                    viste = albumDelCapo[capo] ?? []
                    if preferito.contains(capo) {
                        viste.append(VistaAlbum(album: NomiRisultato.preferiti,
                                                motivo: "è fra le preferite di iCloud (colonna «favorite» di «Photo Details.csv»)"))
                        preferite.append(da(e))
                    }
                } else {
                    separate[s!, default: []].append(da(e))
                }
                p = propostaMediaApple(k, data: data[k], separata: s, viste: viste)
            } else if let tipo = elenchi[k] {
                p = propostaElencoApple(k, tipo: tipo)
            } else if let capo = datiDelloScatto[k] {
                let cosa = e.estensione == "aae" ? "istruzioni della modifica (.AAE)" : "dati (.xmp)"
                p = Proposta(categoria: .datiFoto, destino: .metadati,
                             percorso: [NomiRisultato.foto, NomiRisultato.metadati] + cartellaDellaParte(e) + Percorsi.componenti(e.percorsoNFC),
                             motivo: "\(cosa) della foto «\(elementi[capo].nome)»: conservati in Foto/.metadati, nella stessa "
                                + "cartella della foto; la foto resta intatta")
            } else if ["aae", "xmp"].contains(e.estensione) {
                p = Proposta(categoria: .datiFoto, destino: .metadati,
                             percorso: [NomiRisultato.foto, NomiRisultato.metadati] + cartellaDellaParte(e) + Percorsi.componenti(e.percorsoNFC),
                             motivo: "file di dati di Apple (.\(e.estensione)) senza la sua foto accanto (forse in una parte mancante): "
                                + "conservato in Foto/.metadati con il percorso che aveva nel backup")
            } else {
                p = Proposta(categoria: .altroFoto, destino: .nonRiconosciuto,
                             percorso: [NomiRisultato.daControllare] + Percorsi.componenti(e.percorsoNFC),
                             motivo: conCartelleDellUtente ? "non è né una foto né un video: lo metto da parte"
                                : "è nella copia di iCloud Foto ma non è né una foto, né un video, né un file di dati di Apple: "
                                + "lo metto da parte")
            }
            p.origine = (cartellaDellaParte(e) + [e.percorsoNFC]).joined(separator: "/")
            rifinisci(&p, e)
            proposte[k] = p
        }

        // --- 7. i problemi, in parole semplici (ogni messaggio con quanti file e qualche esempio)
        func uno(_ l: [String], _ singolare: String, _ plurale: String) -> String { l.count == 1 ? singolare : plurale }
        let eliminate = separate[.eliminata] ?? [], nascoste = separate[.nascosta] ?? [], potate = separate[.nonPiuSuICloud] ?? []
        aggiungi(.info, "eliminati-di-recente", eliminate,
                 "\(Testo.conta(eliminate.count, "foto o video era", "foto o video erano")) fra gli eliminati di recente di iCloud: "
                 + uno(eliminate, "lo metto", "li metto") + " in «\(NomiRisultato.foto)/\(NomiRisultato.eliminatiDiRecente)», "
                 + "separati dalle altre foto e fuori dagli album. Guardali prima di decidere se buttarli.")
        aggiungi(.info, "nascosti", nascoste,
                 "\(Testo.conta(nascoste.count, "foto o video era nascosto", "foto o video erano nascosti")) in Foto di Apple: "
                 + uno(nascoste, "lo metto", "li metto") + " in «\(NomiRisultato.foto)/\(NomiRisultato.nascosti)», separati dalle "
                 + "altre foto, fuori dagli album e dalle preferite.")
        aggiungi(.info, "non-piu-su-icloud", potate,
                 "\(Testo.conta(potate.count, "file era stato messo", "file erano stati messi")) da parte da icloudpd perché non "
                 + uno(potate, "è", "sono") + " più su iCloud: " + uno(potate, "lo metto", "li metto")
                 + " in «\(NomiRisultato.foto)/\(NomiRisultato.nonPiuSuICloud)», separati dalle altre foto.")
        aggiungi(.info, "preferite", preferite,
                 "\(Testo.conta(preferite.count, "foto o video è fra le preferite", "foto o video sono fra le preferite")) di iCloud: "
                 + uno(preferite, "compare", "compaiono") + " anche in «\(NomiRisultato.foto)/\(NomiRisultato.album)/"
                 + "\(NomiRisultato.preferiti)» (collegamenti, non copie).")
        aggiungi(.avviso, "date-csv-illeggibili", dateIlleggibili,
                 "In «Photo Details.csv» la data di \(Testo.conta(dateIlleggibili.count, "file", "file")) è scritta in un modo che "
                 + "non conosco: non la indovino, uso le cartelle anno/mese/giorno, la data dentro il file o quella nel nome "
                 + "(altrimenti «\(NomiRisultato.senzaData)»).")
        aggiungi(.avviso, "date-csv-diverse", dateDiverse,
                 "\(Testo.conta(dateDiverse.count, "file ha", "file hanno")) più righe in «Photo Details.csv» con giorni diversi: "
                 + "non ne scelgo una a caso, uso le cartelle anno/mese/giorno, la data dentro il file o quella nel nome "
                 + "(altrimenti «\(NomiRisultato.senzaData)»).")
        aggiungi(.avviso, "righe-csv-storte", righeStorte,
                 "\(Testo.conta(righeStorte.count, "riga", "righe")) di «Photo Details.csv» " + uno(righeStorte, "ha", "hanno")
                 + " un numero di campi sbagliato: non " + uno(righeStorte, "la uso", "le uso") + " (l'elenco resta comunque in "
                 + "\(NomiRisultato.foto)/\(NomiRisultato.metadati)).")
        aggiungi(.avviso, "csv-non-letto", nonLetti,
                 "\(Testo.conta(nonLetti.count, "elenco CSV non si legge", "elenchi CSV non si leggono")) (o è troppo grande): "
                 + uno(nonLetti, "lo conservo", "li conservo") + " in \(NomiRisultato.foto)/\(NomiRisultato.metadati), ma non "
                 + uno(nonLetti, "lo uso", "li uso") + " per le date e gli album.")
        aggiungi(.info, "scatto-insieme", insiemeConAltraData,
                 "\(Testo.conta(insiemeConAltraData.count, "file dello stesso scatto aveva", "file dello stesso scatto avevano")) "
                 + "la data di un giorno vicino ma diverso (per esempio il video di una Live Photo a cavallo della mezzanotte): "
                 + uno(insiemeConAltraData, "lo tengo", "li tengo") + " insieme alla foto, con la sua data.")
        aggiungi(.info, "stesso-nome-date-lontane", dateLontane,
                 "\(Testo.conta(dateLontane.count, "file ha", "file hanno")) lo stesso nome di base di un'altra foto della stessa "
                 + "cartella ma una data lontana più di un giorno: non è lo stesso scatto (i numeri IMG_ ricominciano), "
                 + uno(dateLontane, "lo tengo separato", "li tengo separati") + ".")
        aggiungi(.avviso, "album-nome-ambiguo", albumAmbigui,
                 "\(Testo.conta(albumAmbigui.count, "voce degli album indica", "voci degli album indicano")) un nome che c'è in più "
                 + "file (in parti o cartelle diverse): non so quale sia, quindi non creo il collegamento nell'album. Il file "
                 + "resta comunque nella sua cartella per data.")
        aggiungi(.info, "album-file-mancante", albumMancanti,
                 "\(Testo.conta(albumMancanti.count, "voce degli album indica", "voci degli album indicano")) un file che non c'è "
                 + "(forse in una parte mancante): niente collegamento nell'album.")
        problemiICloud = problemi
    }

    /// Foto o video di Apple: Foto/[separata/]AAAA/AAAA-MM/nome; con il solo anno Foto/[separata/]AAAA/Senza mese/nome;
    /// senza data Foto/[separata/]Senza data/nome.
    func propostaMediaApple(_ k: Int, data: DataFoto?, separata: SeparazioneApple?, viste: [VistaAlbum]) -> Proposta {
        let e = elementi[k]
        let video = TipiFile.eVideo(e.estensione)
        var percorso = [NomiRisultato.foto]
        if let s = separata { percorso.append(s.cartella) }
        var motivo: String
        if let d = data, let g = Giorno(testo: d.giorno) {
            percorso += opzioni.schemaFoto.cartelle(g)
            motivo = "\(video ? "video" : "foto") con data \(g.esteso), " + Self.descrizione(d.fonte)
        } else if let anno = data?.soloAnno {
            percorso += opzioni.schemaFoto.cartelle(soloAnno: anno)
            motivo = "\(video ? "video" : "foto") di cui si sa solo l'anno, il \(anno), " + Self.descrizione(.cartellaAnno)
                + ": non c'è una data né dentro il file né nel suo nome"
        } else {
            percorso.append(NomiRisultato.senzaData)
            let dove = conCartelleDellUtente ? "dentro il file, nel suo nome o in quelli delle cartelle in cui stava"
                : "in «Photo Details.csv», nelle cartelle anno/mese/giorno, dentro il file o nel suo nome"
            motivo = "\(video ? "video" : "foto") senza data: nessuna data che si capisca " + dove
        }
        if let s = separata { motivo += "; \(s.motivo): la tengo separata dalle altre" }
        percorso.append(e.nome)
        var p = Proposta(categoria: video ? .video : .foto, destino: .sistemato, percorso: percorso, motivo: motivo, data: data)
        p.area = separata == nil ? .alberoFoto : .fotoSeparate
        p.rango = 0
        p.confrontaContenuto = true
        p.visteAlbum = viste
        return p
    }

    /// Un elenco CSV di Apple: conservato così com'è in Foto/.metadati, sotto il nome della sua parte.
    func propostaElencoApple(_ k: Int, tipo: ElencoApple) -> Proposta {
        let e = elementi[k]
        let motivo: String
        switch tipo {
        case .dettagli:
            motivo = "elenco «Photo Details.csv» di Apple (date, preferite, nascoste, eliminate): conservato in Foto/.metadati "
                + "così com'è; le foto restano intatte"
        case .album:
            let nome = Percorsi.nfc(Percorsi.radice(e.nome))
            motivo = "elenco dell'album «\(nome)» di Apple: conservato in Foto/.metadati; l'album diventa una vista in "
                + "Foto/Album/\(nome)"
        case .ricordi:
            motivo = "elenco di un ricordo di Apple: conservato in Foto/.metadati (i ricordi non diventano viste)"
        case .altro:
            motivo = "elenco CSV della copia di Apple che non uso: conservato in Foto/.metadati così com'è"
        }
        return Proposta(categoria: .datiFoto, destino: .metadati,
                        percorso: [NomiRisultato.foto, NomiRisultato.metadati] + cartellaDellaParte(e) + Percorsi.componenti(e.percorsoNFC),
                        motivo: motivo)
    }

    /// Le istruzioni .AAE e i .xmp vanno in Foto/.metadati nella stessa cartella della foto del loro scatto (dove la foto
    /// sarà davvero: se è un doppione, accanto alla copia che si tiene), con il loro nome: come i JSON di Google (D6).
    mutating func collocaMetadatiICloud() {
        for (j, capo) in datiDelloScatto.sorted(by: { $0.key < $1.key }) {
            guard let pj = proposte[j].percorso, proposte[j].destino == .metadati else { continue }
            let fisico = doppioneDi[capo] ?? capo
            guard let pf = proposte[fisico].percorso, pf.count >= 2 else { continue }
            proposte[j].percorso = [NomiRisultato.foto, NomiRisultato.metadati] + Array(pf.dropFirst().dropLast()) + [pj.last!]
        }
    }
}
