// OpzioniRipresaTests.swift
// Prove di quello che la finestra lascia decidere e di quello che succede alla fine: la ripresa con le opzioni
// registrate, il tipo scelto a mano e il suo nome, la pulizia delle regole di «Per contesto», «Riprova questi», il
// rapporto da aprire e l'accettazione. Girano su Linux, su copie dell'archivio finto in cartelle temporanee.

import XCTest
import Foundation
@testable import MotoreRiordino
@testable import GuidaRiordino

// MARK: - aiuti

/// Opzioni fisse per queste prove (il fuso decide le cartelle per data).
private func opzioniRoma() -> OpzioniPiano {
    var o = OpzioniPiano()
    o.fusoOrario = TimeZone(identifier: "Europe/Rome")!
    return o
}

/// Una cartella temporanea con dentro questi file (ognuno con il suo nome come contenuto); la prova la toglie alla fine.
private func cartellaCon(_ nomi: [String]) throws -> (radice: URL, backup: URL) {
    let fm = FileManager.default
    let radice = fm.temporaryDirectory.appendingPathComponent("guida-scelte-\(UUID().uuidString)")
    let backup = radice.appendingPathComponent("Backup")
    try fm.createDirectory(at: backup, withIntermediateDirectories: true)
    for nome in nomi {
        try Data("contenuto di \(nome)".utf8).write(to: backup.appendingPathComponent(nome))
    }
    return (radice, backup)
}

/// Il riconoscimento di una cartella, fatto a mano.
private func riconoscimento(_ tipo: TipoBackup, _ forma: FormaICloud?) -> Riconoscimento {
    Riconoscimento(tipo: tipo, formaICloud: forma, segnali: [], spiegazione: "")
}

/// Un file di un rapporto, fatto a mano.
private func voce(_ n: Int, _ esito: EsitoFile, destino: TipoDestino = .sistemato) -> EsitoVoce {
    EsitoVoce(n: n, da: "file \(n)", destino: destino, a: "Foto/file \(n)", esito: esito, dim: 1, sha256: nil,
              doppioneDi: nil, motivo: nil, ripreso: nil)
}

/// La guida arrivata al passo 7 con questo esito.
private func allaFine(_ esito: EsitoLavoro, modo: Modo, cartella: URL) -> StatoGuida {
    var s = StatoGuida()
    s.riprendi(LavoroRicordato(procedura: .googleTakeout, modo: modo, backup: cartella.path,
                               destinazione: cartella.appendingPathComponent("Riordinato").path))
    s.registraEsito(esito)
    return s
}

final class OpzioniRipresaTests: XCTestCase {

    // MARK: - la ripresa usa le opzioni registrate

    private func controllaSoloAnno(_ voci: [EsitoVoce], file: StaticString = #filePath, line: UInt = #line) {
        let perData = voci.compactMap(\.a).filter { $0.hasPrefix("Foto/2") }
        XCTAssertFalse(perData.isEmpty, file: file, line: line)
        XCTAssertTrue(perData.allSatisfy { $0.split(separator: "/").count == 3 },
                      "divise solo per anno: \(perData.prefix(5))", file: file, line: line)
    }

    func testUnaCopiaCominciataPerAnnoSiRiprendeConLeOpzioniPredefinite() throws {
        let prova = try Prova("takeout")
        let dest = prova.radice.appendingPathComponent("Risultato")
        var perAnno = opzioniRoma()
        perAnno.schemaFoto = .anno
        let primo = Lavoratore(.copia(backup: prova.backup, destinazione: dest), opzioniPiano: perAnno, intervallo: 0)
        let pausa = primo.esegui { a in if a.fase == .file && a.fileFatti >= 3 { primo.pausa() } }
        guard case .inPausa = pausa else { return XCTFail("non è in pausa: \(pausa)") }

        var s = StatoGuida()
        s.riprendi(LavoroRicordato(procedura: .googleTakeout, modo: .copiaNuova, backup: prova.backup.path,
                                   destinazione: dest.path))
        XCTAssertEqual(s.opzioniBloccate?.schemaFoto, .anno)
        XCTAssertEqual(s.opzioniPiano().schemaFoto, .anno)
        XCTAssertEqual(s.opzioniPiano().fusoOrario.identifier, "Europe/Rome")
        var altre = s.scelte
        altre.schemaFoto = .annoMeseGiorno
        s.cambiaScelte(altre)
        XCTAssertEqual(s.scelte.schemaFoto, .annoMese, "durante una ripresa le opzioni non si cambiano")
        let anteprima = try XCTUnwrap(try Servizi.pianoFinale(stato: s, opzioni: OpzioniPiano()))
        XCTAssertEqual(anteprima.opzioni.schemaFoto, .anno)

        // il lavoratore mette da sé le opzioni registrate, anche se gli arrivano quelle predefinite
        let esito = Lavoratore(try XCTUnwrap(s.compito), opzioniPiano: OpzioniPiano()).esegui()
        guard case .copia(let r) = esito else { return XCTFail("esito inatteso: \(esito)") }
        XCTAssertTrue([.completa, .daControllare].contains(r.stato), r.spiegazione)
        XCTAssertTrue(r.ripresa)
        controllaSoloAnno(r.file)
    }

    func testUnRiordinoSulPostoCominciatoPerAnnoSiRiprendeConLeOpzioniPredefinite() throws {
        let prova = try Prova("takeout")
        let dest = prova.backup.appendingPathComponent("Riordinato")
        let compito = CompitoLavoro.sulPosto(backup: prova.backup, destinazione: dest, consenso: Consenso.parola)
        var perAnno = opzioniRoma()
        perAnno.schemaFoto = .anno
        let primo = Lavoratore(compito, opzioniPiano: perAnno, intervallo: 0)
        let pausa = primo.esegui { a in if a.fase == .file && a.fileFatti >= 3 { primo.pausa() } }
        guard case .inPausa = pausa else { return XCTFail("non è in pausa: \(pausa)") }

        // anche i conti del passo 3 usano le opzioni registrate: il sul posto resta possibile
        let conti = try Servizi.conti(backup: prova.backup, opzioni: OpzioniPiano())
        XCTAssertEqual(conti.sulPosto.stato, .anteprima, conti.sulPosto.spiegazione)

        let esito = Lavoratore(compito, opzioniPiano: OpzioniPiano()).esegui()
        guard case .sulPosto(let r) = esito else { return XCTFail("esito inatteso: \(esito)") }
        XCTAssertTrue([.completo, .daControllare].contains(r.stato), r.spiegazione)
        controllaSoloAnno(r.file)
    }

    // MARK: - il tipo scelto a mano

    func testTipoSceltoAManoSuUnaCartellaMista() throws {
        let base = try Archivio.condiviso.base()
        var s = StatoGuida()
        s.scegliProcedura(.iCloudFoto)
        XCTAssertTrue(s.avanti())
        s.scegliBackup(base)
        XCTAssertFalse(s.puoScegliereTipo, "prima dell'analisi non c'è niente da correggere")
        s.registraAnalisi(try Servizi.analizza(base))
        XCTAssertEqual(s.esitoCartella, .misto)
        XCTAssertTrue(s.puoScegliereTipo)

        s.scegliTipo(.googleTakeout)
        XCTAssertEqual(s.tipoForzato, .googleTakeout)
        XCTAssertEqual(s.procedura, .googleTakeout, "la procedura segue il tipo scelto")
        XCTAssertNil(s.analisi, "la cartella va riguardata")
        XCTAssertEqual(s.opzioniPiano().analisi.tipoForzato, .googleTakeout)
        s.registraAnalisi(try Servizi.analizza(base, tipoForzato: s.tipoForzato))
        XCTAssertEqual(s.esitoCartella, .va)

        // cambiare procedura contro il tipo scelto lo toglie
        s.scegliProcedura(.iCloudFoto)
        XCTAssertNil(s.tipoForzato)
        XCTAssertNil(s.analisi)

        s.scegliTipo(.iCloudFoto)
        s.scegliBackup(base.appendingPathComponent("takeout"))
        XCTAssertNil(s.tipoForzato, "un'altra cartella azzera la scelta")
        XCTAssertNil(s.opzioniPiano().analisi.tipoForzato)
        XCTAssertEqual(SceltaTipo.di(nil), .automatico)
        XCTAssertEqual(SceltaTipo.di(.iCloudFoto), .iCloudFoto)
    }

    func testTipoSceltoAManoSuUnaCartellaNonRiconosciutaArrivaAlMotore() throws {
        let cartella = try cartellaCon(["uno.txt", "due.txt", "tre.txt"])
        defer { try? FileManager.default.removeItem(at: cartella.radice) }
        var s = StatoGuida()
        s.scegliProcedura(.googleTakeout)
        XCTAssertTrue(s.avanti())
        s.scegliBackup(cartella.backup)
        s.registraAnalisi(try Servizi.analizza(cartella.backup))
        XCTAssertEqual(s.analisi?.riconoscimento.tipo, .sconosciuto)
        XCTAssertFalse(s.avanti())
        XCTAssertTrue(s.puoScegliereTipo)
        s.scegliTipo(.iCloudFoto)
        s.registraAnalisi(try Servizi.analizza(cartella.backup, tipoForzato: s.tipoForzato))
        XCTAssertEqual(s.esitoCartella, .va)
        let avanti = s.avanti()
        XCTAssertTrue(avanti, s.perCheFermo ?? "")

        let dest = cartella.radice.appendingPathComponent("Risultato")
        let copia = Lavoratore(.copia(backup: cartella.backup, destinazione: dest),
                               opzioniPiano: s.opzioniPiano(da: opzioniRoma())).esegui()
        guard case .copia(let r) = copia else { return XCTFail("esito inatteso: \(copia)") }
        XCTAssertTrue([.completa, .daControllare].contains(r.stato), r.spiegazione)
        XCTAssertEqual(Ripresa.opzioniRegistrate(destinazione: dest)?.tipo, .iCloudFoto)

        let dentro = cartella.backup.appendingPathComponent("Riordinato")
        let sulPosto = Lavoratore(.sulPosto(backup: cartella.backup, destinazione: dentro, consenso: Consenso.parola),
                                  opzioniPiano: s.opzioniPiano(da: opzioniRoma())).esegui()
        guard case .sulPosto(let p) = sulPosto else { return XCTFail("esito inatteso: \(sulPosto)") }
        XCTAssertTrue([.completo, .daControllare].contains(p.stato), p.spiegazione)
    }

    func testCartellaVuotaSenzaScelta() throws {
        let cartella = try cartellaCon([])
        defer { try? FileManager.default.removeItem(at: cartella.radice) }
        var s = StatoGuida()
        s.scegliBackup(cartella.backup)
        s.registraAnalisi(try Servizi.analizza(cartella.backup))
        XCTAssertFalse(s.puoScegliereTipo)
    }

    // MARK: - il nome del tipo

    func testCartellaDiFotoNonSiChiamaICloud() throws {
        let cartella = try cartellaCon(["a.jpg", "b.jpg", "c.jpg"])
        defer { try? FileManager.default.removeItem(at: cartella.radice) }
        let a = try Servizi.analizza(cartella.backup)
        XCTAssertEqual(a.riconoscimento.formaICloud, .cartellaFoto)
        XCTAssertEqual(NomeTipo.di(a.riconoscimento), "cartella di foto e video")
        XCTAssertTrue(SchedaBackup.righe(a).contains { $0.testo == "Lo tratto come: cartella di foto e video." })
        XCTAssertFalse(SchedaBackup.dettagli(a).contains("Tipo: iCloud Foto"))
        XCTAssertFalse(SchedaBackup.dettagli(a).contains("\nFoto di iCloud\n"))

        var s = StatoGuida()
        s.scegliProcedura(.googleTakeout)
        s.avanti()
        s.scegliBackup(cartella.backup)
        s.registraAnalisi(a)
        XCTAssertEqual(s.esitoCartella, .altraProcedura(.iCloudFoto))
        let messaggio = try XCTUnwrap(s.messaggioCartella)
        XCTAssertEqual(s.perCheFermo, messaggio)
        XCTAssertFalse(messaggio.contains("iCloud"), messaggio)
        XCTAssertEqual(NomeTipo.testoPassa(.iCloudFoto, a.riconoscimento), "Riordina come cartella di foto")

        let avvertenze = Avvertenze.sulPosto(procedura: .iCloudFoto, ripristino: nil, forma: .cartellaFoto)
        XCTAssertEqual(avvertenze.count, 5)
        XCTAssertFalse(avvertenze.joined(separator: " ").contains("Apple"))
    }

    func testNomiDeiTipi() {
        XCTAssertEqual(NomeTipo.di(riconoscimento(.googleTakeout, nil)), "Google Takeout")
        XCTAssertEqual(NomeTipo.di(riconoscimento(.iCloudFoto, .iCloudWeb)), "foto scaricate da iCloud.com")
        XCTAssertEqual(NomeTipo.di(riconoscimento(.iCloudFoto, .privacyApple)), "iCloud Foto")
        XCTAssertEqual(NomeTipo.di(riconoscimento(.iCloudFoto, .icloudpd)), "iCloud Foto")
        XCTAssertEqual(NomeTipo.frase(riconoscimento(.sconosciuto, nil)), "Non lo riconosco.")
        XCTAssertEqual(NomeTipo.testoPassa(.googleTakeout, nil), "Passa a Google Takeout")
    }

    // MARK: - le opzioni

    func testPuliziaDelleRegole() {
        XCTAssertEqual(PuliziaRegole.pulisci(RegolaScritta.predefinite).regole, RegolaContesto.predefinite)
        XCTAssertTrue(PuliziaRegole.pulisci(RegolaScritta.predefinite).avvisi.isEmpty)

        let pulite = PuliziaRegole.pulisci([
            RegolaScritta(cartella: "  Casa ", parole: " mutuo , affitto,, Mutuo ; condominio "),
            RegolaScritta(cartella: "casa", parole: "AFFITTO, imu"),
            RegolaScritta(cartella: "", parole: ""),
        ])
        XCTAssertEqual(pulite.regole, [RegolaContesto(cartella: "Casa", parole: ["mutuo", "affitto", "condominio", "imu"])])
        XCTAssertTrue(pulite.avvisi.isEmpty, "\(pulite.avvisi)")

        for nome in ["a/b", ".nascosta", "finisce.", "che?", "due:punti", ".."] {
            let r = PuliziaRegole.pulisci([RegolaScritta(cartella: nome, parole: "uno")])
            XCTAssertTrue(r.regole.isEmpty, nome)
            XCTAssertEqual(r.avvisi.count, 1, nome)
        }

        let conFrase = PuliziaRegole.pulisci([RegolaScritta(cartella: "Documenti", parole: "carta identità, patente")])
        XCTAssertEqual(conFrase.regole, [RegolaContesto(cartella: "Documenti", parole: ["patente"])])
        XCTAssertEqual(conFrase.avvisi.count, 1)

        let monche = PuliziaRegole.pulisci([RegolaScritta(cartella: "Vuota", parole: " , "),
                                            RegolaScritta(cartella: "", parole: "orfana")])
        XCTAssertTrue(monche.regole.isEmpty)
        XCTAssertEqual(monche.avvisi.count, 2)
    }

    func testLeSceltePassanoAlPianoERestano() throws {
        var scelte = Scelte()
        XCTAssertEqual(scelte.schemaFoto, .annoMese)
        XCTAssertTrue(Scelte(regole: RegolaScritta.predefinite.map {
            RegolaScritta(cartella: $0.cartella, parole: $0.parole)
        }).regoleDiPartenza)
        scelte.schemaFoto = .annoMeseGiorno
        scelte.regole = [RegolaScritta(cartella: "Auto", parole: "bollo")]
        XCTAssertFalse(scelte.regoleDiPartenza)
        XCTAssertEqual(Scelte.da(scelte.dati()), scelte)
        XCTAssertEqual(Scelte.da(nil), Scelte())
        XCTAssertEqual(Scelte.da(Data("niente".utf8)), Scelte())
        XCTAssertEqual(TestiSchema.esempio(.annoMese), "Foto/2019/2019-07")

        var s = StatoGuida()
        s.cambiaScelte(scelte)
        let o = s.opzioniPiano(da: opzioniRoma())
        XCTAssertEqual(o.schemaFoto, .annoMeseGiorno)
        XCTAssertEqual(o.regoleContesto, [RegolaContesto(cartella: "Auto", parole: ["bollo"])])
        s.ricomincia()
        XCTAssertEqual(s.scelte, scelte, "ricominciando le opzioni restano")

        // cambiare le opzioni dopo l'anteprima la fa rifare
        let cartella = try cartellaCon(["a.jpg", "b.jpg"])
        defer { try? FileManager.default.removeItem(at: cartella.radice) }
        s.scegliProcedura(.iCloudFoto)
        s.scegliBackup(cartella.backup)
        s.scegliDestinazione(cartella.radice.appendingPathComponent("Risultato"))
        XCTAssertNil(s.opzioniBloccate)
        s.registraPianoFinale(try XCTUnwrap(try Servizi.pianoFinale(stato: s, opzioni: s.opzioniPiano(da: opzioniRoma()))))
        XCTAssertEqual(s.pianoFinale?.opzioni.schemaFoto, .annoMeseGiorno)
        s.cambiaScelte(scelte)
        XCTAssertNotNil(s.pianoFinale, "le stesse opzioni non cambiano niente")
        s.cambiaScelte(Scelte())
        XCTAssertNil(s.pianoFinale)
    }

    // MARK: - «Riprova questi»

    func testRiprovaQuestiDopoUnFileNonRiuscito() throws {
        let prova = try Prova("takeout")
        let fm = FileManager.default
        let dest = prova.radice.appendingPathComponent("Risultato")
        let compito = CompitoLavoro.copia(backup: prova.backup, destinazione: dest)
        var pianificata = opzioniRoma()
        pianificata.destinazione = dest
        let piano = try Pianificatore.pianifica(cartella: prova.backup, opzioni: pianificata)
        let scelto = try XCTUnwrap(piano.file.last(where: { $0.categoria == .foto && $0.a != nil && $0.azione != .nessuna }))

        // si ferma dopo un file, poi al posto di una foto compare una cartella: quella foto non riesce
        let primo = Lavoratore(compito, opzioniPiano: opzioniRoma(), intervallo: 0)
        let pausa = primo.esegui { a in if a.fase == .file && a.fileFatti >= 1 { primo.pausa() } }
        guard case .inPausa = pausa else { return XCTFail("non è in pausa: \(pausa)") }
        let ostacolo = dest.appendingPathComponent(try XCTUnwrap(scelto.a))
        try fm.createDirectory(at: ostacolo, withIntermediateDirectories: true)

        var s = StatoGuida()
        s.riprendi(LavoroRicordato(procedura: .googleTakeout, modo: .copiaNuova, backup: prova.backup.path,
                                   destinazione: dest.path))
        let male = Lavoratore(try XCTUnwrap(s.compito)).esegui()
        guard case .copia(let r) = male else { return XCTFail("esito inatteso: \(male)") }
        XCTAssertEqual(r.stato, .daControllare, r.spiegazione)
        s.registraEsito(male)
        XCTAssertEqual(s.passo, .fine)
        XCTAssertTrue(s.puoRiprovare)

        try fm.removeItem(at: ostacolo)
        XCTAssertTrue(s.riprova())
        XCTAssertEqual(s.passo, .lavoro)
        XCTAssertTrue(s.daRiprendere)
        XCTAssertEqual(s.etichettaRiparti, "Riprova")
        // chiuso il programma adesso, il lavoro si ripropone anche se il rapporto di prima dice «finito»
        let ricordo = try XCTUnwrap(s.daRicordare)
        XCTAssertEqual(ricordo.riprova, true)
        XCTAssertEqual(LavoroRicordato.da(ricordo.dati()), ricordo)
        XCTAssertEqual(ricordo.stato, .daRiprendere)
        XCTAssertEqual(Ripresa.stato(destinazione: dest), .finito)

        let bene = Lavoratore(try XCTUnwrap(s.compito)).esegui()
        guard case .copia(let f) = bene else { return XCTFail("esito inatteso: \(bene)") }
        XCTAssertEqual(f.stato, .completa, f.spiegazione)
        s.registraEsito(bene)
        XCTAssertEqual(s.passo, .fine)
        XCTAssertFalse(s.puoRiprovare)
        XCTAssertFalse(s.riprovando)
        XCTAssertNil(s.daRicordare?.riprova)

        // l'accettazione scritta nella cartella si rilegge arrivando alla fine
        XCTAssertTrue(s.puoAccettare)
        let ora = try Accettazione.registra(destinazione: dest)
        s.registraEsito(bene)
        XCTAssertEqual(s.accettato, ora)
        XCTAssertFalse(s.puoAccettare)
    }

    func testRiprovaSulPostoChiedeDiNuovoLaParola() throws {
        let cartella = try cartellaCon([])
        defer { try? FileManager.default.removeItem(at: cartella.radice) }
        var rapporto = RapportoSulPosto(backup: cartella.backup.path, destinazione: "", stato: .daControllare, codice: 7,
                                        spiegazione: "")
        rapporto.file = [voce(1, .scritto), voce(2, .daControllare)]
        var s = allaFine(.sulPosto(rapporto), modo: .sulPosto, cartella: cartella.backup)
        s.parola = Consenso.parola
        XCTAssertEqual(s.daRiprovare, 1)
        XCTAssertTrue(s.riprova())
        XCTAssertEqual(s.parola, "")
        XCTAssertNil(s.compito, "sul posto la parola si scrive di nuovo")
        XCTAssertTrue(s.riprovaInAttesa)
        s.parola = Consenso.parola
        XCTAssertNotNil(s.compito)

        XCTAssertTrue(s.lasciaStareRiprova())
        XCTAssertEqual(s.passo, .fine)
        XCTAssertEqual(s.daRiprovare, 1)

        // se il motore rifiuta, si torna ai conti di prima con il motivo
        XCTAssertTrue(s.riprova())
        s.registraEsito(.sulPosto(RapportoSulPosto(backup: cartella.backup.path, destinazione: "", stato: .rifiutato,
                                                   codice: 5, spiegazione: "Lo spazio non basta.")))
        XCTAssertEqual(s.passo, .fine)
        XCTAssertEqual(s.daRiprovare, 1)
        XCTAssertEqual(s.avviso, "Non ho potuto riprovare. Lo spazio non basta.")
    }

    func testQuandoNonSiRiprova() {
        var r = RapportoCopia(sorgente: "/a", destinazione: "/b", stato: .completa, codice: 0, spiegazione: "")
        r.file = [voce(1, .daControllare)]
        XCTAssertEqual(Riprova.quanti(.copia(r)), 0, "solo i lavori da controllare")
        r.stato = .daControllare
        XCTAssertEqual(Riprova.quanti(.copia(r)), 1)
        r.file = [voce(1, .scritto, destino: .nonRiconosciuto), voce(2, .daControllare, destino: .doppione),
                  voce(3, .nonEstraibile)]
        XCTAssertEqual(Riprova.quanti(.copia(r)), 0, "niente che il motore rifarebbe")

        var p = RapportoSulPosto(backup: "/a", destinazione: "/a/R", stato: .daControllare, codice: 7, spiegazione: "")
        p.zip = [ZipSulPosto(nome: "a.zip", dimensione: 1, file: 1, ordine: 1, esito: .resta, motivo: "", controllato: true),
                 ZipSulPosto(nome: "b.zip", dimensione: 1, file: 1, ordine: 2, esito: .resta, motivo: "", controllato: false),
                 ZipSulPosto(nome: "c.zip", dimensione: 1, file: 1, ordine: 3, esito: .tolto, motivo: nil, controllato: false)]
        XCTAssertEqual(Riprova.quanti(.sulPosto(p)), 1)
        XCTAssertEqual(Riprova.quanti(.inPausa), 0)
    }

    // MARK: - un annullamento lasciato a metà

    func testUnAnnullamentoInterrottoSiRiproponeFinoInFondo() throws {
        let prova = try Prova("takeout-estratto")
        let dest = prova.radice.appendingPathComponent("Risultato")
        let compito = CompitoLavoro.copia(backup: prova.backup, destinazione: dest)
        let copia = Lavoratore(compito, opzioniPiano: opzioniRoma()).esegui()
        guard case .copia(let r) = copia else { return XCTFail("esito inatteso: \(copia)") }
        XCTAssertTrue([.completa, .daControllare].contains(r.stato), r.spiegazione)

        var s = StatoGuida()
        s.riprendi(LavoroRicordato(procedura: .googleTakeout, modo: .copiaNuova, backup: prova.backup.path,
                                   destinazione: dest.path))
        s.registraEsito(copia)
        let ricordo = try XCTUnwrap(s.daRicordareAnnullando)
        XCTAssertEqual(ricordo.annullamento, true)
        XCTAssertNil(ricordo.riprova)
        XCTAssertEqual(LavoroRicordato.da(ricordo.dati()), ricordo)
        XCTAssertEqual(ricordo.stato, .daRiprendere, "confermato ma non ancora cominciato")

        // si ferma dopo qualche file, come se il programma si chiudesse
        let primo = Lavoratore(.annulla(destinazione: dest, esegui: true), intervallo: 0)
        let pausa = primo.esegui { a in if a.fileFatti >= 3 { primo.pausa() } }
        guard case .inPausa = pausa else { return XCTFail("non si è fermato: \(pausa)") }
        XCTAssertEqual(ricordo.stato, .daRiprendere)
        XCTAssertEqual(Ripresa.stato(destinazione: dest), .annullato, "il riordino non si riprende più")

        // alla riapertura: passo 7 senza conti, l'anteprima di quello che resta, poi si finisce
        var dopo = StatoGuida()
        dopo.riprendi(ricordo)
        XCTAssertEqual(dopo.passo, .fine)
        XCTAssertNil(dopo.contiFinali)
        XCTAssertFalse(dopo.puoAccettare)
        let d = try XCTUnwrap(dopo.destinazione)
        guard case .annullamento(let a) = Lavoratore(.annulla(destinazione: d, esegui: false)).esegui() else {
            return XCTFail("l'anteprima non c'è")
        }
        XCTAssertTrue(RiassuntoAnnullamento.anteprima(a).va)
        guard case .annullamento(let f) = Lavoratore(.annulla(destinazione: d, esegui: true)).esegui() else {
            return XCTFail("l'annullamento non è finito")
        }
        XCTAssertTrue(RiassuntoAnnullamento.fine(f).va, f.spiegazione)
        XCTAssertEqual(ricordo.stato, .annullato)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dest.path), [Recinto.cartellaLavoro])
    }

    func testUnAnnullamentoRifiutatoNonDiceAnnullato() {
        let r = RiassuntoAnnullamento.fine(RapportoAnnullamento(destinazione: "/a", stato: .rifiutato, codice: 1,
                                                                spiegazione: "Una copia ci sta lavorando."))
        XCTAssertFalse(r.va)
        XCTAssertEqual(r.titolo, "L'annullamento non è cominciato")
        XCTAssertEqual(r.righe, ["Una copia ci sta lavorando."])
    }

    // MARK: - il rapporto e l'accettazione

    func testSiApreLaPaginaDelRapportoSeCE() throws {
        let cartella = try cartellaCon([])
        defer { try? FileManager.default.removeItem(at: cartella.radice) }
        let conti = ContiFinali.da(RapportoCopia(sorgente: "/a", destinazione: cartella.backup.path, stato: .completa,
                                                 codice: 0, spiegazione: ""))
        XCTAssertEqual(conti.rapportoDaAprire, conti.rapporto)
        try Data("<html></html>".utf8).write(to: cartella.backup.appendingPathComponent(RapportoHTML.nomeFile))
        XCTAssertEqual(conti.rapportoDaAprire.lastPathComponent, "RAPPORTO.html")
    }

    func testSiAccettaSoloSeIContiTornano() throws {
        let cartella = try cartellaCon([])
        defer { try? FileManager.default.removeItem(at: cartella.radice) }
        var r = RapportoCopia(sorgente: cartella.backup.path, destinazione: "", stato: .completa, codice: 0,
                              spiegazione: "")
        var s = allaFine(.copia(r), modo: .copiaNuova, cartella: cartella.backup)
        XCTAssertFalse(s.puoAccettare, "senza conti che tornano non si accetta")
        var conti = ContiCopia()
        conti.tornano = true
        r.conti = conti
        s = allaFine(.copia(r), modo: .copiaNuova, cartella: cartella.backup)
        XCTAssertNil(s.accettato)
        XCTAssertTrue(s.puoAccettare)
        s.registraAccettazione("2026-07-14T10:30:00Z")
        XCTAssertFalse(s.puoAccettare)
        let roma = try XCTUnwrap(TimeZone(identifier: "Europe/Rome"))
        XCTAssertEqual(TestiAccettazione.accettato("2026-07-14T10:30:00Z", fuso: roma),
                       "Accettato il 14 luglio 2026 alle 12:30.")
        XCTAssertEqual(TestiAccettazione.accettato("chissà"), "Accettato il chissà.")
    }
}
