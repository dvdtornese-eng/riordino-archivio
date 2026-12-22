// Verificatore.swift
// La VERIFICA finale della copia nuova (spec § 11), fatta dopo ogni giro:
//  - ogni file del piano si rilegge nel risultato: dimensione e SHA-256 devono essere quelle registrate, il CRC
//    quello dello zip (estratti), la SHA-256 quella dell'originale (file sciolti copiati: l'originale si rilegge);
//  - contabilità per file: ogni file del backup ha uno e un solo esito (scritto, doppione del file n, non
//    estraibile, da controllare con il motivo, non ancora fatto);
//  - conti dei byte prima e dopo, con il perché di ogni differenza (compressione degli zip, doppioni…);
//  - viste: i cloni si rileggono, le righe dell'indice devono portare a file scritti;
//  - nel risultato non devono esserci temporanei o file che non vengono dal piano (si guarda, non si tocca).
// Un file che non torna diventa «da controllare» anche nel registro (riga «errore»): al giro dopo non si
// riscrive, si verifica di nuovo.

import Foundation

struct Verifica {
    var file: [EsitoVoce] = []
    var viste: [EsitoVistaCopia] = []
    var conti = ContiCopia()
    var estranei: [String] = []
    var temporanei: [String] = []
    /// La posta (passo 7): indice, allegati, messaggi da controllare, con la verifica dei loro file.
    var posta: RapportoPosta?
}

extension LavoroCopia {
    func verifica() throws -> Verifica {
        var r = Verifica()
        var esiti = [EsitoVoce?](repeating: nil, count: piano.file.count)
        var misurati: [Int: UInt64] = [:]
        let lettura = registro.lettura

        // 1. i file con un posto nel risultato (e quelli che non si possono leggere)
        for v in piano.file where v.destino != .doppione {
            func esito(_ e: EsitoFile, _ motivo: String?, sha: String? = nil, ripreso: Bool? = nil) {
                esiti[v.n - 1] = EsitoVoce(n: v.n, da: v.da, destino: v.destino, a: v.a, esito: e, dim: v.dim, sha256: sha,
                                           doppioneDi: nil, motivo: motivo, ripreso: ripreso)
            }
            guard let a = v.a, v.azione != .nessuna else {
                esito(.nonEstraibile, v.motivo)
                continue
            }
            let s = lettura.stato(.file(v.n))
            if let e = s?.errore {
                esito(.daControllare, e)
                continue
            }
            guard let registrata = s?.verificato else {
                esito(.nonFatto, (s?.tentativi ?? 0) > 0 ? "interrotto a metà: si completa rilanciando" : "non ancora fatto")
                continue
            }
            do {
                let riletto = try recinto.impronta(try Recinto.componenti(a))
                if riletto.sha256 != registrata {
                    throw NonCorrisponde(description: "riletto, il file non è quello scritto e verificato prima: è cambiato nel risultato")
                }
                try Self.controllaAttese(riletto, v)
                if confrontaOriginali, v.azione == .copia, v.sha256 == nil, let e = inventario.elementi[safe: v.n - 1] {
                    // copia di un file sciolto: l'impronta si confronta con l'originale, riletto ora (§ 11.1)
                    let originale = try improntaOriginale(e)
                    if originale.sha256 != riletto.sha256 {
                        throw NonCorrisponde(description: "l'impronta SHA-256 non è quella dell'originale nel backup")
                    }
                }
                misurati[v.n] = riletto.dim
                esito(.scritto, nil, sha: riletto.sha256, ripreso: s?.ripreso == true ? true : nil)
            } catch {
                let motivo = String(describing: error)
                try? errore(.file(v.n), "verifica finale: \(motivo)")
                esito(.daControllare, "verifica finale: \(motivo)")
            }
        }

        // 2. i doppioni: il loro esito è quello del file tenuto
        for v in piano.file where v.destino == .doppione {
            let tenuto = v.doppioneDi.flatMap { esiti[safe: $0 - 1] ?? nil }
            if let t = tenuto, t.esito == .scritto {
                esiti[v.n - 1] = EsitoVoce(n: v.n, da: v.da, destino: v.destino, a: nil, esito: .doppione, dim: v.dim,
                                           sha256: t.sha256, doppioneDi: v.doppioneDi, motivo: v.motivo, ripreso: nil)
            } else {
                let e: EsitoFile = tenuto?.esito == .nonFatto ? .nonFatto : .daControllare
                esiti[v.n - 1] = EsitoVoce(n: v.n, da: v.da, destino: v.destino, a: nil, esito: e, dim: v.dim, sha256: nil,
                                           doppioneDi: v.doppioneDi,
                                           motivo: "doppione del file \(v.doppioneDi.map(String.init) ?? "?"), che non è nel risultato",
                                           ripreso: nil)
            }
        }
        r.file = esiti.compactMap { $0 }

        // 3. le viste
        for vista in piano.viste {
            let modo = modiViste[vista.n] ?? .indice
            let vero = esiti[safe: vista.di - 1] ?? nil
            var aPosto = true
            var motivo: String?
            if vero?.esito != .scritto {
                aPosto = false
                motivo = "il file che mostra non è nel risultato"
            } else if modo == .clone {
                let clone = try? recinto.impronta(try Recinto.componenti(vista.a))
                if clone?.sha256 != vero?.sha256 {
                    aPosto = false
                    motivo = "il clone non è uguale al file vero"
                }
            } else if !indiceScritto {
                aPosto = false
                motivo = "l'indice \(NomiRisultato.indiceViste) non è stato scritto"
            }
            r.viste.append(EsitoVistaCopia(n: vista.n, tipo: vista.tipo, a: vista.a, di: vista.di, modo: modo,
                                           aPosto: aPosto, motivo: motivo))
        }

        // 3b. la posta: ogni file prodotto (indice, allegati, Da controllare.mbox) si rilegge
        if var p = posta {
            let (scritti, male) = verificaPosta()
            p.prodotti = scritti
            p.prodottiDaControllare = male
            r.posta = p
        }

        // 4. i conti (spec § 11.2)
        var c = ContiCopia()
        c.prima = piano.conti.nelBackup
        c.primaSuDisco = primaSuDisco ?? (inventario.archivi.reduce(UInt64(0)) { $0 + $1.dimensioneSuDisco }
            + inventario.elementi.filter { $0.archivio == nil }.reduce(UInt64(0)) { $0 + $1.dimensione })
        for e in EsitoFile.allCases { c.perEsito[e.rawValue] = ContoFileByte() }
        for e in r.file { c.perEsito[e.esito.rawValue, default: ContoFileByte()].aggiungi(e.dim) }
        c.dopo = ContoFileByte(file: misurati.count, byte: misurati.values.reduce(0, +))
        if !inventario.archivi.isEmpty || piano.file.contains(where: { $0.azione == .estrai }) {
            c.differenze.append(DifferenzaByte(motivo: "zip: compressione e intestazioni (una volta estratti, i file occupano uno spazio diverso da quello dentro gli zip)",
                                               file: 0, byte: Int64(c.primaSuDisco) - Int64(c.prima.byte)))
        } else if c.primaSuDisco != c.prima.byte {
            c.differenze.append(DifferenzaByte(motivo: "file cambiati nel backup durante il lavoro", file: 0,
                                               byte: Int64(c.primaSuDisco) - Int64(c.prima.byte)))
        }
        let righe: [(EsitoFile, String)] = [
            (.doppione, "doppioni identici tenuti una volta"),
            (.nonEstraibile, "file che non si possono leggere nel backup (zip con password o compressione sconosciuta)"),
            (.daControllare, "file da controllare, non nel risultato"),
            (.nonFatto, "file non ancora fatti"),
        ]
        for (e, motivo) in righe {
            let conto = c.perEsito[e.rawValue] ?? ContoFileByte()
            if conto.file > 0 { c.differenze.append(DifferenzaByte(motivo: motivo, file: conto.file, byte: Int64(conto.byte))) }
        }
        c.viste = r.viste.count
        c.visteClonate = r.viste.filter { $0.modo == .clone }.count
        c.visteNellIndice = r.viste.filter { $0.modo == .indice }.count
        c.visteDaControllare = r.viste.filter { !$0.aPosto }.count
        if indiceScritto, case .file(let d, _)? = try? recinto.tipo([NomiRisultato.indiceViste]) { c.byteDelProgramma = d }
        if let p = r.posta {
            c.fileDellaPosta = p.prodotti.file
            c.byteDelProgramma += p.prodotti.byte
        }
        let sommaFile = c.perEsito.values.reduce(0) { $0 + $1.file }
        let spiegati = Int64(c.primaSuDisco) - c.differenze.reduce(Int64(0)) { $0 + $1.byte }
        c.tornano = r.file.count == piano.file.count && sommaFile == c.prima.file
            && c.dopo.file == (c.perEsito[EsitoFile.scritto.rawValue]?.file ?? -1)
            && spiegati == Int64(c.dopo.byte)
            && Set(r.file.map(\.n)).count == piano.file.count
        r.conti = c

        // 5. cosa c'è nel risultato che non viene dal piano (solo lettura)
        var attesi = Set(piano.file.compactMap(\.a).map(Percorsi.nfc))
        for v in piano.viste { attesi.insert(Percorsi.nfc(v.a)) }
        attesi.insert(NomiRisultato.indiceViste)
        // i file prodotti dal programma (posta), anche quelli di un giro di prima: sono nel registro
        for (a, k) in lettura.scritti { if case .prodotto = k { attesi.insert(Percorsi.nfc(a)) } }
        for p in prodottiPosta { attesi.insert(Percorsi.nfc(p)) }
        // la pagina del rapporto di un giro di prima, se è ancora quella scritta dal programma
        if case .nostra? = try? recinto.statoRapportoHTML() { attesi.insert(RapportoHTML.nomeFile) }
        if let giro = FileManager.default.enumerator(atPath: recinto.radice.path) {
            while let relativo = giro.nextObject() as? String {
                if relativo == Recinto.cartellaLavoro { giro.skipDescendants(); continue }
                let tipo = giro.fileAttributes?[.type] as? FileAttributeType
                if tipo == .typeDirectory { continue }
                let nome = Percorsi.nome(relativo)
                if nome.hasPrefix(Recinto.prefissoTemporaneo) { r.temporanei.append(relativo); continue }
                if nome == ".DS_Store" || nome.hasPrefix("._") { continue }
                if !attesi.contains(Percorsi.nfc(relativo)) { r.estranei.append(relativo) }
            }
        }
        r.temporanei.sort()
        r.estranei.sort()
        return r
    }

    /// Il rapporto del giro.
    func rapporto(_ v: Verifica, esecuzione: String, ripresa: Bool) -> RapportoCopia {
        let c = v.conti
        let daControllare = c.perEsito[EsitoFile.daControllare.rawValue]?.file ?? 0
        let nonFatti = c.perEsito[EsitoFile.nonFatto.rawValue]?.file ?? 0
        let postaMale = v.posta?.prodottiDaControllare.count ?? 0
        let stato: StatoCopia
        let codice: Int32
        var spiegazione: String
        if fermataPerSpazio {
            stato = .fermata
            codice = 5
            spiegazione = "Mi sono fermato: sul disco della destinazione non c'è più spazio. Libera spazio e rilancia lo stesso comando: "
                + "riprendo da dove ero rimasto."
        } else if !c.tornano {
            stato = .daControllare
            codice = 1
            spiegazione = "I conti NON tornano: qualche file non ha un destino o non è quello giusto. È un errore del programma: "
                + "non accettare il risultato."
        } else if daControllare > 0 || nonFatti > 0 || c.visteDaControllare > 0 || postaMale > 0 {
            stato = .daControllare
            codice = 7
            var parti: [String] = []
            if daControllare + nonFatti > 0 { parti.append(Testo.conta(daControllare + nonFatti, "file è", "file sono") + " da controllare") }
            if c.visteDaControllare > 0 { parti.append(Testo.conta(c.visteDaControllare, "vista è", "viste sono") + " da controllare") }
            if postaMale > 0 {
                parti.append(Testo.conta(postaMale, "file della posta (indice o allegati) è", "file della posta (indice o allegati) sono")
                             + " da controllare")
            }
            spiegazione = "Copia finita, ma " + Testo.elenco(parti)
                + ": guarda l'elenco con il motivo. Rilanciando lo stesso comando riprovo solo quelli, senza mai "
                + "scrivere sopra un file che c'è già."
        } else {
            stato = .completa
            codice = 0
            var scritti = Testo.conta(c.dopo.file, "file scritto e verificato", "file scritti e verificati")
            if c.fileDellaPosta > 0 {
                scritti += " (più " + Testo.conta(c.fileDellaPosta, "file della posta", "file della posta") + ": indice e allegati)"
            }
            spiegazione = "Copia finita: \(scritti) "
                + "in «\(recinto.radice.path)». Il tuo backup originale è ancora qui: «\(piano.sorgente)». "
                + "Il programma non l'ha toccato e non lo cancellerà."
        }
        var r = RapportoCopia(sorgente: piano.sorgente, destinazione: recinto.radice.path, stato: stato, codice: codice,
                              spiegazione: spiegazione)
        r.esecuzione = esecuzione
        r.ripresa = ripresa
        r.giri = registro.lettura.righe.filter { $0.fase == .avvio || $0.fase == .ripresa }.count
        r.rinomina = recinto.modoUsato?.rawValue
        r.indiceViste = indiceScritto ? NomiRisultato.indiceViste : nil
        r.posta = v.posta
        r.scrittiInQuestoGiro = scrittiInQuestoGiro
        r.file = v.file
        r.viste = v.viste
        r.conti = c
        r.fileEstranei = v.estranei
        r.temporaneiRimasti = v.temporanei
        r.nomiCambiati = VoceSpiegata.nomiCambiati(piano)
        r.messiDaParte = VoceSpiegata.messiDaParte(piano)
        r.problemi = problemi + TestoPosta.problemi(v.posta)
        if !v.estranei.isEmpty {
            r.problemi.append(Problema(gravita: .avviso, codice: "file-estranei", messaggio:
                "Nel risultato ci sono \(Testo.conta(v.estranei.count, "file", "file")) che non vengono dal piano: "
                + "non li ho toccati.", quanti: v.estranei.count, esempi: Array(v.estranei.prefix(5))))
        }
        if !v.temporanei.isEmpty && stato != .fermata {
            r.problemi.append(Problema(gravita: .avviso, codice: "temporanei-rimasti", messaggio:
                "Sono rimasti \(Testo.conta(v.temporanei.count, "file temporaneo", "file temporanei")) del programma: "
                + "si tolgono al prossimo giro.", quanti: v.temporanei.count, esempi: Array(v.temporanei.prefix(5))))
        }
        r.righeRegistro = registro.lettura.righe.count
        r.righeIlleggibili = registro.lettura.illeggibili
        return r
    }

    /// Scrive la pagina «RAPPORTO.html», il rapporto in `.riordino/` (JSON e parole) e la riga «fine» nel registro.
    /// Se il disco è pieno non si riesce: il rapporto resta quello restituito, con un avviso.
    func salva(_ r: inout RapportoCopia) {
        // la pagina per prima: se non si scrive, il perché finisce anche nel rapporto salvato
        if let problema = RapportoHTML.salvaPagina(RapportoHTML.html(r, accettato: nil), recinto) {
            r.problemi.append(problema)
        }
        do {
            let c = JSONEncoder()
            c.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            try recinto.scriviDatoDiLavoro("rapporto.json", [UInt8](try c.encode(r)), sostituisci: true)
            try recinto.scriviDatoDiLavoro("rapporto.txt", Array(TestoCopia.testo(r).utf8), sostituisci: true)
            try registro.scrivi(RigaRegistro(t: registro.adesso(), fase: .fine, motivo: r.stato.rawValue), scarica: true)
        } catch {
            r.problemi.append(Problema(gravita: .avviso, codice: "rapporto-non-salvato", messaggio:
                "Non sono riuscito a salvare il rapporto in .riordino: \(error)", quanti: 1))
        }
    }
}

extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}
