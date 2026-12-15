# Riordino Backup — passi 1 e 2: l'analisi e l'anteprima

Riordino Backup aiuterà a mettere in ordine un backup di **Google Takeout** o una copia di **iCloud Foto**.
La spec è `analisi-sito/riordino-backup/SPEC-riordino-backup.md` (cartella del progetto). Qui ci sono il **passo 1**
(il programma guarda la cartella e dice cosa c'è dentro) e il **passo 2** (prepara il piano del riordino e lo mostra
in anteprima). **Solo lettura**: nessun file dell'utente viene mai scritto, spostato o cancellato, gli zip non
vengono estratti e la cartella di destinazione si legge soltanto (non viene nemmeno creata).

## Passo 1: cosa fa l'analisi

`riordino analizza <cartella>` stampa la scheda «Cosa c'è nel tuo backup» (spec § 7.3); con `--json` la stessa
cosa in JSON.

- **Inventario**: elenca i file sciolti e quelli dentro gli zip leggendo solo l'elenco finale dello zip
  (anche ZIP64, nomi UTF-8 con o senza il bit 11, campo Unicode 0x7075, vecchia codifica IBM 437).
  Controlla la sequenza delle parti di Takeout (`-001`…`-NNN`: buchi e doppioni) e di iCloud
  («iCloud Photos Part N of M»). Uno zip troncato non si ferma: si recuperano i file interi all'inizio e lo si dice.
- **Riconoscitore**: decide dal **contenuto**, non dal nome (spec § 6): JSON di Google Foto con `photoTakenTime`,
  mbox con `X-Gmail-Labels`/`X-GM-THRID`, `Photo Details.csv` a 8 colonne, elenchi degli album, cartelle
  anno/mese/giorno di icloudpd. Google e Apple nella stessa cartella = «misto»: si rifiuta e si spiega perché.
- **Abbinatore** (minimo): conta le foto con il loro file di dati JSON, quelle che usano il JSON di un'altra
  (versione `-modificato`/`-edited`, video di una Live Photo) e quelle senza. Regole: `.supplemental-metadata.json`
  e il vecchio `.json`, nomi tagliati a 46 caratteri (`.suppl.json`), «(1)» che cambia posto, campo `title`.
- Per leggere i pochi file piccoli che servono (JSON, CSV, inizio delle mbox) li decomprime in memoria con la
  zlib del sistema. Nessuna libreria esterna, solo Foundation: gira su Mac e su Linux.

## Passo 2: il piano e l'anteprima

`riordino anteprima <cartella> [--destinazione <cartella>] [--json]` prepara il **piano** (spec § 4.2, § 8, § 11)
e lo stampa in italiano semplice: l'albero proposto in riassunto (tre livelli, qualche nome d'esempio per cartella,
le cartelle per data riassunte se sono tante), i file che nasceranno nei passi successivi, i conti, lo spazio e i
problemi. Con `--json` c'è il piano completo, **una riga per ogni file del backup**, per la macchina.
Altre opzioni: `--schema anno|anno-mese|anno-mese-giorno` (predefinito `anno-mese`, spec § 8.1),
`--fuso Europe/Rome` (predefinito: il fuso del computer), `--nomi-compatibili` (vedi sotto).

Il piano è il modulo `Pianificatore` (`Sources/MotoreRiordino/Pianificatore/`): parte dall'Inventario, dal
Riconoscitore e dall'Abbinatore, non tocca nessun file e si può scrivere in JSON. In questo passo pianifica
**solo Google Takeout**; per iCloud Foto dice che il riordino arriverà al passo 8 (codice 4).

### Il destino di ogni file (spec § 11.1)

Ogni file del backup ha **uno e un solo** destino, con il motivo in parole semplici:

| Destino | Cosa vuol dire | Dove va |
|---|---|---|
| `sistemato` | nel nuovo ordine | `Foto/AAAA/AAAA-MM/…`, `Posta/…`, `Drive/…` |
| `metadati` | file di dati JSON di Google Foto (D6) | `Foto/.metadati/…` |
| `doppione` | stesso contenuto (SHA-256) di un file già nel piano: un solo file fisico (D4) | nessun posto; `doppioneDi` dice quale file si tiene |
| `lasciato-com-e` | copiato senza modifiche | `Altro/<servizio>/…`, `Altro/archive_browser.html`, file della posta che non sono mbox |
| `non-riconosciuto` | il programma non sa dove metterlo | `Da controllare/<percorso originale>`; senza posto se è illeggibile (zip con password, compressione sconosciuta) |

**L'invariante** (provata dalle prove e dalla CI): file con un destino = file inventariati, la somma dei byte torna,
due file non finiscono mai nello stesso posto (confrontati come li confronta il disco: maiuscole e accenti uguali),
ogni doppione e ogni vista rimandano a un file che verrà scritto. Se non torna, `conti.tornano` è falso, il piano lo
dice come problema grave e il comando esce con 1.

### Le regole

- **Foto e video** (§ 8.1). La data, in ordine: `photoTakenTime` del JSON proprio → JSON dell'originale (versione
  `-modificato`) o della foto (video di una Live Photo) → **[PROPOSTA]** la foto con lo stesso nome nella stessa
  cartella che ha una data (stesso scatto, RAW + JPEG) → data scritta nel nome (`IMG_20190714_…`, `2019-07-14 …`,
  solo giorni che esistono) → **`Foto/Senza data/`**. Le date del JSON sono in UTC e si convertono nel fuso del piano
  (una foto delle 23:30 UTC del 31 dicembre, a Roma, va nel gennaio dopo). Ogni voce dice da dove viene la data
  (`data.fonte`, `data.da`). La data di scatto dentro il file (EXIF/QuickTime), prima fonte della spec, **non si
  legge ancora** (vedi «Cosa manca»).
- **Separate, mai mescolate** (§ 8.1): `Foto/Archivio/`, `Foto/Cestino di Google/`, `Foto/Bloccate/`,
  `Foto/Condivise dal partner/` (dal campo `googlePhotosOrigin.fromPartnerSharing` del JSON), ognuna divisa per data.
- **Album e «Foto del AAAA» = viste, non copie** (D4): la foto va una volta sola nell'albero per data; l'album è un
  elenco di collegamenti `Foto/Album/<album>/<nome>`. Le foto che stanno solo in un album vanno nella cartella della
  loro data, con il collegamento nell'album.
- **JSON** (D6, § 8.1): in `Foto/.metadati/` con lo stesso percorso relativo della foto
  (`Foto/2019/2019-05/IMG.JPG` → `Foto/.metadati/2019/2019-05/IMG.JPG.json`), con il loro nome. Il JSON della copia
  in un album e i dati dell'album vanno in `Foto/.metadati/Album/<album>/`; un JSON senza la sua foto tiene il
  percorso che aveva in Google Foto.
- **Posta** (D5): per ora solo il posto della mbox originale, intera (`Posta/<nome>.mbox`). `Posta/indice.csv`,
  `Posta/Allegati/` e `Posta/Da controllare.mbox` sono nell'elenco `daProdurre`, «da produrre al passo 7».
- **Drive** (§ 8.4): stessa struttura di cartelle che aveva su Drive. In più due viste di collegamenti:
  `Documenti/<Tipo>/<AAAA>/` (tipo dall'estensione: PDF, Testi, Fogli, Presentazioni, Immagini, Archivi, Audio,
  Video, Altro; anno dalla data di modifica nello zip o del file, altrimenti `Senza data`) e
  `Documenti/Per contesto/<cartella>/` con parole chiave **[PROPOSTA]** modificabili (`RegolaContesto.predefinite`:
  fattura/fatture → Fatture, contratto/contratti → Contratti, bolletta/bollette → Bollette, 730 → 730), cercate
  come parole intere nel nome del file e delle sue cartelle. Nessun file esce da `Drive/`.
- **Altri servizi** (Calendar, Contatti…): `Altro/<servizio>/…`, così come sono. File fuori da `Takeout/`:
  `Da controllare/`.
- **Doppioni** (D4): foto, video e file di Drive si confrontano **per contenuto**, anche fra cartelle e servizi diversi
  (dimensione → CRC-32 → SHA-256: si legge il contenuto solo dei candidati). Si tiene, in ordine: la copia nell'albero
  per data, poi quella nelle cartelle separate, poi quella in Drive; a parità, quella con una data, quella in una
  cartella per anno, il percorso originale. Dove il doppione stava fuori dall'albero delle foto (per esempio in Drive)
  resta un collegamento (vista di tipo `doppione`). Gli altri file sono doppioni solo se andrebbero nello stesso posto
  con lo stesso contenuto (lo stesso file in due zip). I file vuoti non sono mai doppioni.
- **Nomi doppi** (§ 8.3), regola fissa: i file si mettono in un ordine stabile (posto nel risultato, poi la stessa
  precedenza dei doppioni, poi il percorso originale); al primo giro ognuno prende il suo nome se è libero, al secondo
  chi l'ha trovato preso riceve il primo numero libero **` (2)`, ` (3)`…** prima dell'ultima estensione
  (`IMG_0001 (2).JPG`). Così un nome che nel backup è già `IMG (2).JPG` non viene mai tolto da un numero aggiunto dal
  programma. Nomi uguali a parte maiuscole o accenti (NFC/NFD) contano come uguali; un file non prende mai il nome di
  una cartella. I file che nasceranno nei passi successivi (indice della posta, rapporto) tengono il loro nome; le viste
  si sistemano dopo i file. Niente viene mai sovrascritto. Ogni nome cambiato è nel piano (`nomeCambiato`, con il motivo).
- **Nomi sicuri**: sempre NFC; `.` e `..` diventano `_` e `__`, `/` diventa `_` (nessun percorso esce dalla
  destinazione, anche con zip costruiti male); nomi oltre 255 byte accorciati tenendo l'estensione. Con
  `--nomi-compatibili` (o se il disco di destinazione è exFAT/FAT/NTFS, solo sul Mac) anche `" * : < > ? \ |`
  diventano `_`.
- **Spazio** (§ 9.1, § 9.4): `conti.daScrivere` sono i byte della modalità «copia nuova» (gli zip si estraggono, i file
  sciolti si copiano; i doppioni e le viste non occupano spazio), più **2 GB** di margine. Se il backup è già estratto
  sullo stesso volume APFS, `spazio.necessarioConCloni` conta solo i byte da estrarre. Con `--destinazione` il piano dice
  se lo spazio basta (`spazio.basta`).
- **Destinazione** (§ 7.1, § 9.4), solo letta: se esiste, se è una cartella, se è vuota, se è dentro il backup o lo
  contiene (rifiutata), se è sullo stesso volume, se si può scrivere, lo spazio libero (se non esiste ancora, quello
  della cartella che la conterrà) e, sul Mac, il tipo di volume e i cloni.
- **Sempre lo stesso piano** per lo stesso backup e le stesse opzioni: voci nell'ordine dell'inventario, viste in ordine
  di percorso, nessun ordine da dizionari, nessuna data «di oggi». Con una destinazione cambia solo la lettura dello
  spazio libero.

Il JSON (`Piano`, `versione: 1`): `file` (una voce per file: `n`, `da` come `zip!percorso`, `dim`, `crc`, `categoria`,
`destino`, `azione` `estrai`/`copia`/`nessuna`, `a`, `motivo`, `data`, `doppioneDi`, `sha256`, `nomeCambiato`), `viste`
(`tipo` album/documenti/contesto/doppione, `a`, `di` = numero del file mostrato), `daProdurre`, `conti`, `destinazione`,
`spazio`, `problemi`, `opzioni`, `soloLettura: true`.

## Codici di uscita

| Codice | `analizza` | `anteprima` |
|---|---|---|
| 0 | backup riconosciuto (Google o iCloud) | piano pronto |
| 1 | errore: cartella che non esiste, uso sbagliato | errore, oppure destinazione che non si può usare (è un file, è dentro il backup o lo contiene, è in sola lettura) o conti che non tornano; il piano viene stampato lo stesso |
| 2 | cartella mista Google + Apple (rifiutata) | come `analizza` |
| 3 | tipo sconosciuto o cartella vuota | come `analizza` |
| 4 | — | copia di iCloud Foto: riconosciuta, ma il riordino arriva al passo 8 |
| 5 | — | lo spazio libero sulla destinazione non basta (se vale anche 1, vince 1) |

## Come si prova

Serve Swift 5.9 o più recente (sul Mac basta Xcode; su Linux l'immagine `swift:6.0`) e Python 3.

```bash
cd app-sorgenti/riordino-backup
python3 -I prove/crea-archivio-finto.py /tmp/archivio-finto     # archivio FINTO, nessun dato reale
RIORDINO_ARCHIVIO_FINTO=/tmp/archivio-finto swift test           # senza la variabile lo crea da solo, se c'è python3
swift run riordino analizza /tmp/archivio-finto/takeout          # Takeout a parti, con una parte mancante e una troncata
swift run riordino analizza /tmp/archivio-finto/icloud --json    # iCloud da privacy.apple.com
swift run riordino analizza /tmp/archivio-finto                  # Google + Apple insieme: «misto», codice 2
swift run riordino anteprima /tmp/archivio-finto/takeout --fuso Europe/Rome          # l'albero proposto e i conti
swift run riordino anteprima /tmp/archivio-finto/takeout --destinazione /tmp/nuova --json   # il piano completo
```

Su Linux senza Swift installato: `docker run --rm -v "$PWD":/w -w /w swift:6.0 swift test`.
Le stesse prove girano su GitHub Actions (`.github/workflows/riordino-backup.yml`) a ogni modifica di questa cartella.

Le prove controllano i **numeri esatti** della scheda sull'archivio finto e che la cartella analizzata resti
identica byte per byte (percorsi, dimensioni, date, CRC). Per il piano (`PianificatoreTests.swift`,
`RegolePianoTests.swift`): il destino di ogni tipo di file, l'invariante dei conti, i doppioni (anche fra Google Foto
e Drive), i nomi doppi, le foto senza data, gli album come viste, Drive con le sottocartelle e le viste dei documenti,
il fuso orario, i nomi compatibili, la destinazione (dentro il backup, non vuota, un file, che non esiste), lo stesso
piano due volte, uno zip con percorsi `..` e `/`, le date nei nomi, l'impronta SHA-256 (vettori ufficiali) e che
**backup e destinazione restino identici** byte per byte (la destinazione che non esiste non viene creata).
Se cambi `crea-archivio-finto.py`, aggiorna `ArchivioFintoTests.swift` e `PianificatoreTests.swift`.

## Com'è fatto

```
Package.swift
Sources/CZlib/                 la zlib del sistema (deflate e CRC-32)
Sources/MotoreRiordino/
  Zip/                         lettore di zip scritto da zero (APPNOTE), solo lettura
  Inventario/                  inventario della cartella, sequenza delle parti, tipi di file
  Riconoscitore/               riconoscimento dal contenuto, lettori di JSON, CSV e mbox
  Abbinatore/                  foto ↔ file di dati JSON di Google Foto
  Analisi/                     analisi completa e scheda in italiano
  Impronte/                    SHA-256 scritta da zero (su Linux non c'è CryptoKit)
  Pianificatore/               il piano (Piano.swift), le regole (Regole.swift), la destinazione
                               (Destinazione.swift), il Pianificatore e l'anteprima in parole
Sources/riordino/              il comando `riordino` (analizza, anteprima)
Tests/MotoreRiordinoTests/     prove (XCTest)
prove/crea-archivio-finto.py   l'archivio finto (solo libreria standard di Python)
```

Le regole di abbinamento vengono dallo studio di Neo (Apache-2.0) e della documentazione di immich-go
(vedi `ricerca-google.md`): il codice qui è scritto da zero, nessuna riga copiata.

## Cosa manca (passi successivi della spec, § 18)

1. `Esecutore` in modalità 1 (copia nuova), registro e verifica dei conti (passo 4): qui nascono anche le viste
   (cloni su APFS, altrimenti `Viste.html`), `RAPPORTO.html` e `.riordino`.
2. Annullamento (5). Modalità 2, spostamento sul posto con consenso (6).
3. Posta (7): `indice.csv`, allegati, messaggi illeggibili.
4. iCloud (8): il piano per le copie di iCloud Foto (date dai CSV, album, ricordi).
5. Distribuzione sul Mac e pagina sul sito (9). Ora **non** c'è nessuna pagina e nessun nodo della mappa.
6. Da aggiungere al Pianificatore prima dell'Esecutore: la **data dentro il file** (EXIF/QuickTime), che per la spec
   viene prima del JSON; oggi le foto senza JSON e senza data nel nome finiscono in `Senza data` anche se la data ce
   l'hanno dentro. La scelta delle opzioni (schema, parole per contesto) dall'interfaccia.

Nell'archivio finto mancano ancora: file `.MP`/`.MV` dei Pixel, foto con la data solo nell'EXIF, uno zip ZIP64 vero
sopra i 4 GB (i campi ZIP64 sono provati solo su zip piccoli costruiti dalle prove Swift).

## [DA VERIFICARE] su un backup vero

- Lo schema del nome degli zip di Takeout nel 2026 (oggi: `takeout-AAAAMMGGThhmmssZ-NNN.zip`, visto in un esempio
  del 2024); il nome non dice quante parti ci sono in tutto, quindi le parti mancanti in fondo non si vedono.
- I nomi italiani delle cartelle: «Google Foto», «Foto del AAAA», «Posta», «Drive» o «Il mio Drive», «Archivio»,
  «Cestino», «Bloccate». Il programma non si fida dei nomi: servono solo come indizi deboli.
- Il nome del file mbox di Gmail e la sua variante (mboxo o mboxrd): una riga «From …» nel testo di un messaggio
  potrebbe essere contata come un messaggio nuovo.
- Il limite di 46 caratteri: contato in caratteri o in byte UTF-8 (qui in caratteri).
- Il nome della cartella principale nelle copie di privacy.apple.com e la presenza di `Photo Details.csv` in ogni parte.

Per il passo 2:

- Il nome della cartella bloccata dentro Takeout (nell'archivio finto `Locked Folder`; il programma riconosce anche
  «Bloccata» e «Cartella bloccata») e il campo `googlePhotosOrigin.fromPartnerSharing` delle foto del partner.
- La data di modifica dei file di Drive negli zip (o sul disco dopo l'estrazione): si usa come «anno» della vista
  `Documenti/<Tipo>/<AAAA>/`, ma va verificato che sia la data di modifica su Drive e non quella dell'esportazione.
- Che `photoTakenTime` sia davvero in UTC (la spec lo dice; qui si converte nel fuso del piano).
- [PROPOSTA] da confermare con Davide: la data «dalla foto con lo stesso nome» (RAW + JPEG), i nomi delle cartelle
  scelti qui (`Senza data`, `Bloccate`, `Condivise dal partner`, `Album`, `Da controllare`, `Per contesto`, tutti in
  `NomiRisultato`, un posto solo) e le parole chiave della vista per contesto.
