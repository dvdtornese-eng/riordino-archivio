# Riordino Backup — passo 1: l'analisi

Riordino Backup aiuterà a mettere in ordine un backup di **Google Takeout** o una copia di **iCloud Foto**.
La spec è `analisi-sito/riordino-backup/SPEC-riordino-backup.md` (cartella del progetto). Questo è il **passo 1**:
il programma guarda la cartella e dice cosa c'è dentro. **Solo lettura**: nessun file dell'utente viene mai
scritto, spostato o cancellato, e gli zip non vengono estratti.

## Cosa fa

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

Codici di uscita: `0` backup riconosciuto, `1` errore o uso sbagliato, `2` cartella mista (rifiutata),
`3` tipo sconosciuto o cartella vuota.

## Come si prova

Serve Swift 5.9 o più recente (sul Mac basta Xcode; su Linux l'immagine `swift:6.0`) e Python 3.

```bash
cd app-sorgenti/riordino-backup
python3 -I prove/crea-archivio-finto.py /tmp/archivio-finto     # archivio FINTO, nessun dato reale
RIORDINO_ARCHIVIO_FINTO=/tmp/archivio-finto swift test           # senza la variabile lo crea da solo, se c'è python3
swift run riordino analizza /tmp/archivio-finto/takeout          # Takeout a parti, con una parte mancante e una troncata
swift run riordino analizza /tmp/archivio-finto/icloud --json    # iCloud da privacy.apple.com
swift run riordino analizza /tmp/archivio-finto                  # Google + Apple insieme: «misto», codice 2
```

Su Linux senza Swift installato: `docker run --rm -v "$PWD":/w -w /w swift:6.0 swift test`.
Le stesse prove girano su GitHub Actions (`.github/workflows/riordino-backup.yml`) a ogni modifica di questa cartella.

Le prove controllano i **numeri esatti** della scheda sull'archivio finto e che la cartella analizzata resti
identica byte per byte (percorsi, dimensioni, date, CRC). Se cambi `crea-archivio-finto.py`, aggiorna
`Tests/MotoreRiordinoTests/ArchivioFintoTests.swift`.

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
Sources/riordino/              il comando `riordino`
Tests/MotoreRiordinoTests/     prove (XCTest)
prove/crea-archivio-finto.py   l'archivio finto (solo libreria standard di Python)
```

Le regole di abbinamento vengono dallo studio di Neo (Apache-2.0) e della documentazione di immich-go
(vedi `ricerca-google.md`): il codice qui è scritto da zero, nessuna riga copiata.

## Cosa manca (passi successivi della spec, § 18)

1. `Pianificatore` e anteprima della proposta di riordino.
2. `Esecutore` in modalità 1 (copia nuova), registro e verifica dei conti.
3. Annullamento.
4. Modalità 2 (spostamento sul posto, con consenso).
5. Posta (mbox → cartelle).
6. iCloud completo (date dai CSV, album, ricordi).
7. Distribuzione sul Mac e pagina sul sito (ora **non** c'è nessuna pagina e nessun nodo della mappa).

Nell'archivio finto mancano ancora: cartella «Bloccate», file `.MP`/`.MV` dei Pixel, nomi con `:` e `?`,
uno zip ZIP64 vero sopra i 4 GB (i campi ZIP64 sono provati solo su zip piccoli costruiti dalle prove Swift).

## [DA VERIFICARE] su un backup vero

- Lo schema del nome degli zip di Takeout nel 2026 (oggi: `takeout-AAAAMMGGThhmmssZ-NNN.zip`, visto in un esempio
  del 2024); il nome non dice quante parti ci sono in tutto, quindi le parti mancanti in fondo non si vedono.
- I nomi italiani delle cartelle: «Google Foto», «Foto del AAAA», «Posta», «Drive» o «Il mio Drive», «Archivio»,
  «Cestino», «Bloccate». Il programma non si fida dei nomi: servono solo come indizi deboli.
- Il nome del file mbox di Gmail e la sua variante (mboxo o mboxrd): una riga «From …» nel testo di un messaggio
  potrebbe essere contata come un messaggio nuovo.
- Il limite di 46 caratteri: contato in caratteri o in byte UTF-8 (qui in caratteri).
- Il nome della cartella principale nelle copie di privacy.apple.com e la presenza di `Photo Details.csv` in ogni parte.
