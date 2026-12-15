// GuidaRiordinoTests.swift
// Prove della GUIDA della finestra (passo 9), senza interfaccia: i passi e quando si va avanti, la parola di consenso,
// le cartelle proposte, il lavoro su un filo di fondo con pausa e ripresa, i riassunti mostrati a schermo e
// «Annulla tutto». Girano su Linux come le prove del motore, su copie dell'archivio finto in cartelle temporanee:
// l'archivio finto non si tocca mai.

import XCTest
import Dispatch
import MotoreRiordino
@testable import GuidaRiordino

// MARK: - aiuti

/// L'archivio finto (prove/crea-archivio-finto.py): da RIORDINO_ARCHIVIO_FINTO, come nella CI, o creato con python3.
final class Archivio: @unchecked Sendable {
    static let condiviso = Archivio()
    private let lucchetto = NSLock()
    private var cartella: Result<URL, Error>?

    func base() throws -> URL {
        lucchetto.lock()
        defer { lucchetto.unlock() }
        if cartella == nil { cartella = Result { try Self.prepara() } }
        return try cartella!.get()
    }

    private static func prepara() throws -> URL {
        if let p = ProcessInfo.processInfo.environment["RIORDINO_ARCHIVIO_FINTO"], !p.isEmpty {
            return URL(fileURLWithPath: p, isDirectory: true)
        }
        let pacchetto = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent()
        let uscita = FileManager.default.temporaryDirectory.appendingPathComponent("guida-archivio-\(UUID().uuidString)")
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        p.arguments = ["python3", "-I", pacchetto.appendingPathComponent("prove/crea-archivio-finto.py").path, uscita.path]
        p.standardOutput = FileHandle.nullDevice
        try p.run()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else { throw XCTSkip("serve python3 o RIORDINO_ARCHIVIO_FINTO") }
        return uscita
    }
}

/// Una cartella temporanea con dentro la copia di una parte dell'archivio finto; si toglie alla fine della prova.
final class Prova {
    let radice: URL
    let backup: URL

    init(_ sotto: String) throws {
        let fm = FileManager.default
        radice = fm.temporaryDirectory.appendingPathComponent("guida-\(UUID().uuidString)")
        try fm.createDirectory(at: radice, withIntermediateDirectories: true)
        backup = radice.appendingPathComponent("Backup \(sotto)")
        try fm.copyItem(at: try Archivio.condiviso.base().appendingPathComponent(sotto), to: backup)
    }

    deinit { try? FileManager.default.removeItem(at: radice) }

    /// Nome, dimensione e contenuto di ogni file sotto `cartella` (per dire «non è cambiato niente»).
    static func fotografia(_ cartella: URL, salta: String? = nil) -> [String: Data] {
        var r: [String: Data] = [:]
        guard let giro = FileManager.default.enumerator(atPath: cartella.path) else { return r }
        while let relativo = giro.nextObject() as? String {
            if let s = salta, relativo == s || relativo.hasPrefix(s + "/") { continue }
            var cartellaQui: ObjCBool = false
            let u = cartella.appendingPathComponent(relativo)
            if FileManager.default.fileExists(atPath: u.path, isDirectory: &cartellaQui), !cartellaQui.boolValue {
                r[relativo] = (try? Data(contentsOf: u)) ?? Data()
            }
        }
        return r
    }
}

/// Opzioni fisse per le prove (il fuso decide le cartelle per data).
private func opzioni() -> OpzioniPiano {
    var o = OpzioniPiano()
    o.fusoOrario = TimeZone(identifier: "Europe/Rome")!
    return o
}

final class GuidaRiordinoTests: XCTestCase {

    // MARK: - consenso e passi

    func testLaParolaDiConsensoEsattamente() {
        XCTAssertEqual(Consenso.parola, "RIORDINA")
        XCTAssertTrue(Consenso.valido("RIORDINA"))
        XCTAssertTrue(Consenso.valido("  RIORDINA\n"))
        XCTAssertFalse(Consenso.valido("riordina"))
        XCTAssertFalse(Consenso.valido("Riordina"))
        XCTAssertFalse(Consenso.valido("RIORDINA!"))
        XCTAssertFalse(Consenso.valido(""))
        XCTAssertFalse(Consenso.valido("RIORDINA RIORDINA"))
    }

    func testNonSiVaAvantiSenzaLeScelte() throws {
        var s = StatoGuida()
        XCTAssertEqual(s.passo, .benvenuto)
        XCTAssertFalse(s.puoTornareIndietro)
        XCTAssertNotNil(s.perCheFermo)
        XCTAssertFalse(s.avanti())
        s.scegliProcedura(.googleTakeout)
        XCTAssertTrue(s.avanti())
        XCTAssertEqual(s.passo, .cartella)
        XCTAssertFalse(s.avanti(), "senza cartella non si va avanti")
        XCTAssertEqual(s.perCheFermo, "Scegli la cartella del backup.")
        s.scegliBackup(URL(fileURLWithPath: "/non/esiste"))
        XCTAssertFalse(s.avanti(), "senza analisi non si va avanti")
        XCTAssertTrue(s.indietro())
        XCTAssertEqual(s.passo, .benvenuto)
        // cambiare procedura dimentica i conti e la parola
        s.parola = "RIORDINA"
        s.scegliProcedura(.iCloudFoto)
        XCTAssertEqual(s.parola, "")
        XCTAssertFalse(s.comincia(), "si comincia solo dal passo 5")
        XCTAssertNil(s.compito)
    }

    func testCartellaDellAltroTipoOMista() throws {
        let base = try Archivio.condiviso.base()
        let takeout = try Servizi.analizza(base.appendingPathComponent("takeout"))
        XCTAssertEqual(EsitoCartella.di(takeout, procedura: .googleTakeout), .va)
        XCTAssertEqual(EsitoCartella.di(takeout, procedura: .iCloudFoto), .altraProcedura(.googleTakeout))
        let icloud = try Servizi.analizza(base.appendingPathComponent("icloud"))
        XCTAssertEqual(EsitoCartella.di(icloud, procedura: .iCloudFoto), .va)
        XCTAssertEqual(EsitoCartella.di(icloud, procedura: .googleTakeout), .altraProcedura(.iCloudFoto))
        let misto = try Servizi.analizza(base)
        XCTAssertEqual(EsitoCartella.di(misto, procedura: .googleTakeout), .misto)
        XCTAssertNotNil(EsitoCartella.misto.messaggio)
        XCTAssertNil(EsitoCartella.va.messaggio)

        // la guida si ferma al passo 2 con il messaggio dell'esito
        var s = StatoGuida()
        s.scegliProcedura(.iCloudFoto)
        s.avanti()
        s.scegliBackup(base.appendingPathComponent("takeout"))
        s.registraAnalisi(takeout)
        XCTAssertFalse(s.avanti())
        XCTAssertEqual(s.perCheFermo, EsitoCartella.altraProcedura(.googleTakeout).messaggio)
    }

    // MARK: - schede e testi

    func testSchedaDelBackup() throws {
        let base = try Archivio.condiviso.base()
        let takeout = SchedaBackup.righe(try Servizi.analizza(base.appendingPathComponent("takeout")))
        XCTAssertEqual(takeout.first?.titolo, "In totale")
        XCTAssertTrue(takeout.first?.testo.contains("74 file in 4 zip") ?? false, takeout.first?.testo ?? "")
        XCTAssertTrue(takeout.contains { $0.titolo == "Foto" })
        XCTAssertTrue(takeout.contains { $0.titolo == "Posta" })
        let icloud = SchedaBackup.righe(try Servizi.analizza(base.appendingPathComponent("icloud")))
        XCTAssertTrue(icloud.contains { $0.titolo == "Foto e video" })
        XCTAssertFalse(icloud.contains { $0.titolo == "Posta" })
        XCTAssertEqual(Set(takeout.map(\.id)).count, takeout.count, "ogni riga ha un nome diverso")
    }

    func testTestiDellAvanzamento() {
        let a = Avanzamento(fileFatti: 1234, fileTotali: 5678, byteFatti: 1_200_000_000, byteTotali: 4_500_000_000,
                            ultimo: nil)
        XCTAssertEqual(TestiLavoro.conti(a), "1.234 di 5.678 file · 1,2 GB di 4,5 GB")
        XCTAssertEqual(TestiLavoro.frazione(a), 1.2 / 4.5, accuracy: 0.0001)
        let soloFile = Avanzamento(fileFatti: 1, fileTotali: 4, byteFatti: 0, byteTotali: 0, ultimo: nil)
        XCTAssertEqual(TestiLavoro.frazione(soloFile), 0.25)
        XCTAssertEqual(TestiLavoro.conti(soloFile), "1 di 4 file")
        let d = URL(fileURLWithPath: "/tmp/x")
        XCTAssertEqual(TestiLavoro.fase(.file, compito: .copia(backup: d, destinazione: d)), "Copio i file")
        XCTAssertEqual(TestiLavoro.fase(.verifica, compito: .copia(backup: d, destinazione: d)), "Controllo che i conti tornino")
        XCTAssertEqual(TestiLavoro.fase(.file, compito: .annulla(destinazione: d, esegui: true)), "Annullo il riordino")
    }

    func testRicordoDiUnLavoroAMeta() throws {
        let r = LavoroRicordato(procedura: .googleTakeout, modo: .sulPosto, backup: "/a/b", destinazione: "/a/b/Riordinato")
        XCTAssertEqual(LavoroRicordato.da(r.dati()), r)
        XCTAssertNil(LavoroRicordato.da(Data("niente".utf8)))
        XCTAssertEqual(r.stato, .assente)
        var s = StatoGuida()
        s.riprendi(r)
        XCTAssertEqual(s.passo, .lavoro)
        XCTAssertNil(s.compito, "sul posto la parola si scrive di nuovo dopo aver riaperto il programma")
        s.parola = "RIORDINA"
        XCTAssertEqual(s.compito, .sulPosto(backup: URL(fileURLWithPath: "/a/b"),
                                            destinazione: URL(fileURLWithPath: "/a/b/Riordinato"), consenso: "RIORDINA"))
        XCTAssertFalse(s.puoTornareIndietro)
        XCTAssertEqual(s.daRicordare, r)
    }

    func testCopiaNuovaInUnPostoScelto() throws {
        let prova = try Prova("takeout")
        let fm = FileManager.default
        let vuota = prova.radice.appendingPathComponent("Disco vuoto")
        try fm.createDirectory(at: vuota, withIntermediateDirectories: true)
        XCTAssertEqual(Proposte.copiaNuova(in: vuota, backup: prova.backup)?.path, vuota.path, "una cartella vuota si usa così")
        let piena = prova.radice.appendingPathComponent("Disco pieno")
        try fm.createDirectory(at: piena.appendingPathComponent("Backup takeout riordinato/altro"), withIntermediateDirectories: true)
        XCTAssertEqual(Proposte.copiaNuova(in: piena, backup: prova.backup)?.lastPathComponent, "Backup takeout riordinato 2",
                       "dentro una cartella piena si propone un nome libero")
        XCTAssertNil(Proposte.copiaNuova(in: prova.backup, backup: prova.backup), "mai dentro il backup")
        XCTAssertNil(Proposte.copiaNuova(in: prova.backup.appendingPathComponent("Takeout"), backup: prova.backup))
        XCTAssertFalse(fm.fileExists(atPath: piena.appendingPathComponent("Backup takeout riordinato 2").path))
    }

    // MARK: - il percorso intero: copia nuova

    func testCopiaNuovaDallInizioAllaFineEAnnullaTutto() throws {
        let prova = try Prova("takeout")
        let prima = Prova.fotografia(prova.backup)
        var s = StatoGuida()
        s.scegliProcedura(.googleTakeout)
        XCTAssertTrue(s.avanti())
        s.scegliBackup(prova.backup)
        s.registraAnalisi(try Servizi.analizza(prova.backup))
        XCTAssertTrue(s.avanti(), s.perCheFermo ?? "")
        XCTAssertEqual(s.passo, .modo)
        XCTAssertFalse(s.avanti(), "senza i conti dello spazio non si sceglie")

        let conti = try Servizi.conti(backup: prova.backup, opzioni: opzioni())
        s.registraConti(conti)
        XCTAssertEqual(s.modo, .copiaNuova, "la copia nuova è la scelta di partenza")
        XCTAssertEqual(conti.sulPosto.stato, .anteprima, conti.sulPosto.spiegazione)
        XCTAssertTrue(conti.spazioCopia.contains("Serve circa"))
        XCTAssertNotNil(conti.spazioSulPosto)
        let proposta = try XCTUnwrap(Proposte.copiaNuova(backup: prova.backup))
        XCTAssertEqual(proposta.lastPathComponent, "Backup takeout riordinato")
        XCTAssertEqual(Proposte.sulPosto(backup: prova.backup).lastPathComponent, "Riordinato")
        XCTAssertFalse(FileManager.default.fileExists(atPath: proposta.path), "proporre non crea niente")
        XCTAssertFalse(FileManager.default.fileExists(atPath: prova.backup.appendingPathComponent("Riordinato").path))

        XCTAssertTrue(s.avanti())
        XCTAssertEqual(s.passo, .destinazione)
        XCTAssertFalse(s.avanti())
        s.scegliDestinazione(proposta)
        XCTAssertTrue(s.avanti())
        XCTAssertEqual(s.passo, .anteprima)
        XCTAssertFalse(s.comincia(), "senza anteprima non si comincia")
        let piano = try XCTUnwrap(try Servizi.pianoFinale(stato: s, opzioni: opzioni()))
        s.registraPianoFinale(piano)
        XCTAssertNil(s.problemaDestinazione)
        let albero = Albero.da(piano)
        XCTAssertEqual(albero.first?.nome, "Foto")
        XCTAssertTrue(albero.contains { $0.nome == "Posta" })
        XCTAssertFalse(albero.contains { $0.nome.hasPrefix(".") }, "le cartelle nascoste non si mostrano")
        let fileNellAlbero = albero.reduce(0) { $0 + $1.file }
        XCTAssertEqual(fileNellAlbero, piano.conti.daScrivere.file, "l'albero conta tutti i file da scrivere")
        XCTAssertFalse(Albero.conti(piano).isEmpty)

        XCTAssertTrue(s.comincia())
        XCTAssertEqual(s.passo, .lavoro)
        XCTAssertFalse(s.puoTornareIndietro)
        let compito = try XCTUnwrap(s.compito)
        let esito = Lavoratore(compito, opzioniPiano: opzioni()).esegui()
        guard case .copia(let r) = esito else { return XCTFail("esito inatteso: \(esito)") }
        s.registraEsito(esito)
        XCTAssertEqual(s.passo, .fine)
        let conti7 = ContiFinali.da(r)
        XCTAssertEqual(conti7.prima.file, piano.conti.nelBackup.file)
        XCTAssertEqual(conti7.righePrimaDopo.count, 2)
        XCTAssertTrue(FileManager.default.fileExists(atPath: conti7.rapporto.path), "il rapporto in parole c'è")
        XCTAssertEqual(Ripresa.stato(destinazione: proposta), .finito)
        XCTAssertNotEqual(Proposte.copiaNuova(backup: prova.backup), proposta,
                          "una copia finita non si ripropone: si prende il nome dopo")
        XCTAssertEqual(Prova.fotografia(prova.backup), prima, "la copia nuova non tocca il backup")

        // Annulla tutto: prima l'anteprima (non tocca nulla), poi davvero
        let dopoLaCopia = Prova.fotografia(proposta)
        guard case .annullamento(let a) = Lavoratore(.annulla(destinazione: proposta, esegui: false)).esegui() else {
            return XCTFail("niente anteprima")
        }
        let anteprima = RiassuntoAnnullamento.anteprima(a)
        XCTAssertTrue(anteprima.va)
        XCTAssertTrue(anteprima.righe.contains("Il backup non si tocca: resta com'era."))
        XCTAssertEqual(Prova.fotografia(proposta), dopoLaCopia, "l'anteprima dell'annullamento non toglie niente")
        let annulla = Lavoratore(.annulla(destinazione: proposta, esegui: true)).esegui()
        guard case .annullamento(let fatto) = annulla else { return XCTFail("niente annullamento") }
        XCTAssertEqual(fatto.stato, .completo, fatto.spiegazione)
        XCTAssertTrue(RiassuntoAnnullamento.fine(fatto).va)
        XCTAssertEqual(Ripresa.stato(destinazione: proposta), .annullato)
        XCTAssertEqual(Prova.fotografia(prova.backup), prima, "annullare non tocca il backup")
        XCTAssertEqual(Prova.fotografia(proposta, salta: Recinto.cartellaLavoro), [:], "resta solo il registro")
        s.registraEsito(annulla)
        XCTAssertEqual(s.passo, .fine)
        s.ricomincia()
        XCTAssertEqual(s.passo, .benvenuto)
        XCTAssertNil(s.backup)
    }

    // MARK: - pausa e ripresa sul filo di fondo

    func testPausaERipresaSulFiloDiFondo() throws {
        let prova = try Prova("takeout")
        let dest = prova.radice.appendingPathComponent("Risultato")
        let consegna = DispatchQueue(label: "consegna")
        let chiave = DispatchSpecificKey<Bool>()
        consegna.setSpecific(key: chiave, value: true)

        final class Raccolta: @unchecked Sendable {
            var fatti: [Int] = []
            var suConsegna = true
            var esito: EsitoLavoro?
        }
        let raccolta = Raccolta()
        let finito = DispatchSemaphore(value: 0)
        let lavoratore = Lavoratore(.copia(backup: prova.backup, destinazione: dest), opzioniPiano: opzioni(), intervallo: 0)
        lavoratore.avvia(consegna: consegna, avanzamento: { a in
            raccolta.suConsegna = raccolta.suConsegna && DispatchQueue.getSpecific(key: chiave) == true
            if a.fase == .file { raccolta.fatti.append(a.fileFatti) }
            if a.fase == .file && a.fileFatti >= 5 { lavoratore.pausa() }
        }, fine: { e in
            raccolta.suConsegna = raccolta.suConsegna && DispatchQueue.getSpecific(key: chiave) == true
            raccolta.esito = e
            finito.signal()
        })
        XCTAssertEqual(finito.wait(timeout: .now() + 120), .success)
        consegna.sync {}
        guard case .inPausa = raccolta.esito else { return XCTFail("non è in pausa: \(String(describing: raccolta.esito))") }
        XCTAssertTrue(raccolta.suConsegna, "avanzamento ed esito arrivano sulla coda scelta")
        XCTAssertEqual(raccolta.fatti, raccolta.fatti.sorted(), "i numeri non tornano indietro")
        XCTAssertTrue(lavoratore.pausaChiesta)
        XCTAssertEqual(Ripresa.stato(destinazione: dest), .daRiprendere)

        // nella guida: la pausa resta al passo 6 e si può riprendere
        var s = StatoGuida()
        s.riprendi(LavoroRicordato(procedura: .googleTakeout, modo: .copiaNuova, backup: prova.backup.path,
                                   destinazione: dest.path))
        s.registraEsito(.inPausa)
        XCTAssertEqual(s.passo, .lavoro)
        XCTAssertTrue(s.daRiprendere)

        // una cartella con un lavoro da riprendere dello stesso backup si ripropone
        let accanto = prova.backup.deletingLastPathComponent().appendingPathComponent("Backup takeout riordinato")
        try FileManager.default.moveItem(at: dest, to: accanto)
        XCTAssertEqual(Proposte.copiaNuova(backup: prova.backup)?.path, accanto.path)

        let ripresa = lavoratore.perRiprendere()
        XCTAssertFalse(ripresa.pausaChiesta, "un lavoratore nuovo non è in pausa")
        let esito = Lavoratore(.copia(backup: prova.backup, destinazione: accanto), opzioniPiano: opzioni()).esegui()
        guard case .copia(let r) = esito else { return XCTFail("esito inatteso: \(esito)") }
        XCTAssertTrue(r.ripresa)
        XCTAssertTrue([.completa, .daControllare].contains(r.stato), r.spiegazione)
        s.registraEsito(esito)
        XCTAssertEqual(s.passo, .fine)
        XCTAssertFalse(s.daRiprendere)
    }

    // MARK: - sul posto: la parola, la pausa, la fine e l'annullamento

    func testSulPostoConLaParolaEAnnullaTutto() throws {
        let prova = try Prova("takeout")
        let prima = Prova.fotografia(prova.backup)
        var s = StatoGuida()
        s.scegliProcedura(.googleTakeout)
        s.avanti()
        s.scegliBackup(prova.backup)
        s.registraAnalisi(try Servizi.analizza(prova.backup))
        s.avanti()
        let conti = try Servizi.conti(backup: prova.backup, opzioni: opzioni())
        s.registraConti(conti)
        XCTAssertTrue(conti.sulPostoPossibile, conti.sulPostoNonPossibilePerche ?? "")
        s.scegliModo(.sulPosto)
        XCTAssertEqual(s.perCheFermo, "Per lavorare sul posto scrivi la parola RIORDINA.")
        s.parola = "riordina"
        XCTAssertFalse(s.avanti())
        s.parola = "RIORDINA"
        XCTAssertTrue(s.avanti())
        let avvertenze = Avvertenze.sulPosto(procedura: .googleTakeout, ripristino: conti.sulPosto.ripristino)
        XCTAssertEqual(avvertenze.count, 5)
        XCTAssertTrue(avvertenze[3].contains("Takeout ripristinato"))

        s.scegliDestinazione(Proposte.sulPosto(backup: prova.backup))
        s.avanti()
        s.registraPianoFinale(try XCTUnwrap(try Servizi.pianoFinale(stato: s, opzioni: opzioni())))
        XCTAssertNil(s.perCheFermo)
        XCTAssertTrue(s.comincia())
        let compito = try XCTUnwrap(s.compito)
        XCTAssertEqual(compito, .sulPosto(backup: prova.backup, destinazione: prova.backup.appendingPathComponent("Riordinato"),
                                          consenso: "RIORDINA"))
        XCTAssertEqual(Prova.fotografia(prova.backup), prima, "fino a qui non si è toccato nulla")

        // pausa dopo 3 file, poi ripresa con la stessa parola (stessa sessione)
        let primo = Lavoratore(compito, opzioniPiano: opzioni(), intervallo: 0)
        let pausa = primo.esegui { a in if a.fase == .file && a.fileFatti >= 3 { primo.pausa() } }
        guard case .inPausa = pausa else { return XCTFail("non è in pausa: \(pausa)") }
        s.registraEsito(pausa)
        XCTAssertTrue(s.daRiprendere)
        XCTAssertEqual(Ripresa.stato(destinazione: compito.destinazione), .daRiprendere)
        XCTAssertEqual(Proposte.sulPosto(backup: prova.backup).path, compito.destinazione.path,
                       "si ripropone il lavoro da riprendere")
        let esito = primo.perRiprendere().esegui()
        guard case .sulPosto(let r) = esito else { return XCTFail("esito inatteso: \(esito)") }
        XCTAssertTrue([.completo, .daControllare].contains(r.stato), r.spiegazione)
        XCTAssertEqual(r.giri, 2)
        s.registraEsito(esito)
        XCTAssertEqual(s.passo, .fine)
        let finali = ContiFinali.da(r)
        XCTAssertTrue(finali.righe.first?.hasPrefix("Spostati:") ?? false)
        XCTAssertEqual(Ripresa.stato(destinazione: compito.destinazione), .finito)

        // Annulla tutto: i file tornano nel backup
        guard case .annullamento(let a) = Lavoratore(.annulla(destinazione: compito.destinazione, esegui: false)).esegui()
        else { return XCTFail("niente anteprima") }
        let anteprima = RiassuntoAnnullamento.anteprima(a)
        XCTAssertTrue(anteprima.va, anteprima.righe.joined(separator: " "))
        XCTAssertTrue(anteprima.righe.first?.hasPrefix("Rimetto nel backup") ?? false)
        guard case .annullamento(let fatto) = Lavoratore(.annulla(destinazione: compito.destinazione, esegui: true)).esegui()
        else { return XCTFail("niente annullamento") }
        XCTAssertEqual(fatto.stato, .completo, fatto.spiegazione)
        XCTAssertEqual(Ripresa.stato(destinazione: compito.destinazione), .annullato)
        XCTAssertNotEqual(Proposte.sulPosto(backup: prova.backup).path, compito.destinazione.path,
                          "un riordino annullato non si riprende: si propone un altro nome")
    }

    func testUnRifiutoDelMotoreTornaAlPasso5EUnErroreRestaAl6() throws {
        let prova = try Prova("takeout")
        let unFile = prova.radice.appendingPathComponent("non una cartella")
        try Data("x".utf8).write(to: unFile)
        var s = StatoGuida()
        s.riprendi(LavoroRicordato(procedura: .googleTakeout, modo: .copiaNuova, backup: prova.backup.path,
                                   destinazione: unFile.path))
        let esito = Lavoratore(try XCTUnwrap(s.compito)).esegui()
        guard case .copia(let r) = esito else { return XCTFail("esito inatteso: \(esito)") }
        XCTAssertEqual(r.stato, .rifiutata)
        s.registraEsito(esito)
        XCTAssertEqual(s.passo, .anteprima, "niente è stato scritto: si torna a scegliere")
        XCTAssertEqual(s.avviso, r.spiegazione)

        // un errore imprevisto (qui: il backup non c'è più) resta al passo 6, da riprendere
        var t = StatoGuida()
        t.riprendi(LavoroRicordato(procedura: .googleTakeout, modo: .copiaNuova, backup: "/non/esiste",
                                   destinazione: prova.radice.appendingPathComponent("R").path))
        let errore = Lavoratore(try XCTUnwrap(t.compito)).esegui()
        guard case .errore = errore else { return XCTFail("esito inatteso: \(errore)") }
        t.registraEsito(errore)
        XCTAssertEqual(t.passo, .lavoro)
        XCTAssertTrue(t.daRiprendere)
        XCTAssertTrue(t.avviso?.hasPrefix("Il lavoro si è fermato per un errore") ?? false)
    }
}
