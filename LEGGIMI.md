# Riordino Backup — passi 1, 2, 3 e 5: l'analisi, l'anteprima, la copia nuova e l'annullamento

Riordino Backup aiuterà a mettere in ordine un backup di **Google Takeout** o una copia di **iCloud Foto**.
La spec è `analisi-sito/riordino-backup/SPEC-riordino-backup.md` (cartella del progetto). Qui ci sono il **passo 1**
(il programma guarda la cartella e dice cosa c'è dentro), il **passo 2** (prepara il piano del riordino e lo mostra
in anteprima) e il **passo 3** (esegue il piano in modalità «copia nuova»: scrive il risultato in una cartella
nuova, con registro, ripresa e verifica) e il **passo 5** (annulla una copia nuova: toglie dalla destinazione solo
quello che ci ha scritto il programma, controllando ogni file). Analisi e anteprima sono **solo lettura**. Anche la
copia nuova e l'annullamento, per il backup, sono solo lettura: nessun file del backup viene mai scritto, spostato,
rinominato o cancellato; si scrive e si toglie **solo dentro la destinazione**.

I numeri dei passi in questo file: 1 analisi, 2 piano e anteprima, 3 copia nuova, 5 annullamento. Nell'ordine di
lavoro della spec (§ 18) la copia nuova è il punto (4) e l'annullamento il (5); fra parentesi, più sotto, i numeri
della spec.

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

## Passo 3: la copia nuova (modalità 1)

`riordino copia <cartella> --destinazione <cartella> [--json]` (con le stesse `--schema`, `--fuso`,
`--nomi-compatibili` dell'anteprima) rifà il piano ed **esegue** la modalità «copia nuova» (spec § 9.1, § 9.5, § 10,
§ 11): gli zip si leggono a pezzi (mai un file intero in memoria) e si estraggono, i file sciolti si copiano, tutto
nella destinazione. Alla fine stampa il rapporto in parole (o in JSON). Il codice è in
`Sources/MotoreRiordino/Esecutore/`.

**Prima di cominciare** (non si scrive niente se uno di questi non va): il backup deve essere un Takeout
riordinabile (misto → 2, iCloud → 4, vuoto o sconosciuto → 3), i conti del piano devono tornare, la destinazione
non può stare dentro il backup né contenerlo (anche con `..` o collegamenti simbolici, controllati anche senza
distinguere maiuscole e minuscole), deve essere **vuota o non esistere**, oppure contenere `.riordino/` di una copia
**dello stesso piano** (allora si riprende); lo spazio libero deve bastare per i byte che mancano più 2 GB (§ 9.4,
altrimenti 5). Una sola copia alla volta per destinazione (`.riordino/blocco`, con `flock`).

### Il recinto: si scrive solo nella destinazione

`Recinto.swift` è **l'unico punto del motore che scrive**, e `RimozioneControllata.swift` (un'estensione del Recinto)
**l'unico che toglie** (una prova, `testSoloIlRecintoScrive`, cerca nel resto del motore le funzioni che scrivono,
rinominano, cancellano o lanciano programmi e fallisce se ne trova; controlla anche che in tutto il motore ci sia
**una sola** chiamata `unlinkat`, dentro `togliNome`). Ogni percorso è fatto di nomi
semplici (mai `..`, `.`, `/`, nomi vuoti o il carattere nullo) e ogni cartella si apre partendo dalla destinazione,
un nome alla volta, **senza seguire i collegamenti simbolici** (`openat` con `O_NOFOLLOW`): un collegamento messo
dentro la destinazione che porta fuori viene rifiutato. Durante la copia si tolgono soltanto i temporanei del
programma (`.riordino-parte-…`), mai altri file; si riscrivono soltanto i dati di lavoro del rapporto dentro
`.riordino/`. **Non esiste nessuna funzione che toglie file del backup**: le rimozioni dell'annullamento (passo 5)
passano tutte dalla rimozione controllata, solo dentro la destinazione.

### La scrittura sicura di ogni file (§ 9.5)

1. Riga «intento» nel registro, portata sul disco **prima** di toccare il file.
2. Temporaneo nuovo nella **stessa cartella** del file finale (`.riordino-parte-f<n>`, creato con `O_EXCL`), con la
   SHA-256 calcolata mentre si scrive.
3. Controllo di dimensione, CRC dello zip e (se il piano la conosce) SHA-256 **prima** di dargli il nome.
4. Data di modifica originale (`futimens`): quella Unix dello zip (campo 0x5455) se c'è, altrimenti la data DOS
   dello zip letta nel fuso del piano, per i file sciolti quella del file con i nanosecondi.
5. Scarico sul disco: `F_FULLFSYNC` sul Mac (chiede anche al disco di svuotare la sua memoria), `fsync` altrove.
6. **Rinomina esclusiva**, mai sopra un file che c'è già:
   - sul Mac `renameatx_np` con `RENAME_EXCL` (atomica);
   - su Linux (dove girano le prove) e dove `RENAME_EXCL` non c'è: **collegamento fisico + togli il temporaneo**
     (`linkat` fallisce se il nome c'è già, poi `unlinkat`). Swift su Linux non espone `renameat2` con
     `RENAME_NOREPLACE`, per questo si usa il collegamento. Se la corrente manca fra i due passi restano due nomi
     dello stesso file: alla ripresa il temporaneo si toglie;
   - solo se il disco non sa fare nemmeno i collegamenti fisici (exFAT, FAT): controllo che il nome sia libero e
     rinomino. Non è atomico, ma la destinazione è nostra e bloccata. Il modo usato è nel rapporto (`rinomina`).
7. Scarico della cartella, riga «fatto», **rilettura** del file e riga «verificato» (portata sul disco).

Un errore su un file finisce nel registro con il motivo e il lavoro continua con gli altri (§ 10); il **disco pieno
ferma tutto** (codice 5, si riprende rilanciando). Ordine del lavoro (§ 10): prima i file di dati delle foto (piccoli),
poi gli altri, poi foto e video, per ultima la posta.

### Il registro e la ripresa

`.riordino/registro.jsonl`, solo aggiunte, una riga JSON per evento, chiavi in ordine alfabetico:

```
{"esecuzione":"…","fase":"avvio","t":"2026-12-13T10:41:00Z"}
{"a":"Foto/2019/2019-07/IMG_1234.JPG","azione":"estrai","crc":"9a1f…","da":"takeout-…-003.zip!Takeout/…/IMG_1234.JPG","dim":2483112,"fase":"intento","n":1042,"parte":".riordino-parte-f1042","t":"…"}
{"fase":"fatto","n":1042,"sha256":"…","t":"…"}
{"fase":"verificato","n":1042,"sha256":"…","t":"…"}
{"fase":"fine","motivo":"completa","t":"…"}
```

`n` è il numero del file nel piano; le viste clonate usano `vista`, i file prodotti (`Viste.html`) `produci`. Altre
fasi: `ripresa`, `errore` (con `motivo`), e quelle dell'annullamento (passo 5, sotto). Il registro non si cancella mai
da solo: è quello che dice all'annullamento cosa ha scritto il programma.

**Ripresa**: rilanciando lo stesso comando sulla stessa destinazione (senza opzioni si usano quelle registrate) si
riparte dal registro. I file «verificati» non si riscrivono; un «intento» senza «fatto» si guarda sul disco: il
temporaneo si toglie e il file si rifà, a meno che il nome finale ci sia già con il contenuto giusto (interruzione
dopo la rinomina), e allora si verifica soltanto. Un file nel risultato che **non** ha scritto il programma non si
tocca mai: va fra quelli da controllare. Una riga tagliata a metà in fondo al registro (corrente mancata mentre si
scriveva) si salta e si conta (`righeIlleggibili`). Il piano ha un'impronta (SHA-256 del piano in JSON): se il backup
o le opzioni sono cambiati, la ripresa viene rifiutata invece di mescolare due piani.

Cosa c'è in `.riordino/`: `blocco`, `piano.json` (il piano eseguito), `esecuzione.json` (identità, impronta del piano,
opzioni), `registro.jsonl`, `rapporto.json` e `rapporto.txt` (rifatti a ogni giro).

**`indice.sqlite`: non serve, nemmeno per l'annullamento** (vedi «Passo 5»). La fonte di verità è il registro JSONL,
che si scrive con le sole funzioni di sistema; un indice SQLite si potrebbe ricostruire dal registro in ogni momento,
ma legherebbe il pacchetto alla libreria SQLite del sistema anche su Linux senza che copia e annullamento ne abbiano
bisogno.

### Le viste (D4) e `Viste.html`

Album, «Foto del AAAA», documenti per tipo e per contesto e i doppioni fuori dall'albero delle foto sono **viste**:
non si copiano mai come file in più.

- **`Viste.html`**, nella radice del risultato, si scrive **sempre** (su ogni sistema) quando il piano ha delle viste:
  una pagina semplice, senza script, con un collegamento **relativo** (`./Foto/…`) per ogni vista verso il file vero.
  Il suo contenuto dipende solo dal piano: due copie dello stesso backup danno la stessa pagina.
- **Sul Mac con APFS** ogni vista è anche un **clone** del file vero nel risultato (`clonefileat`, nessun byte in più
  sul disco), al suo posto (`Foto/Album/<album>/…`). Se il disco non sa clonare (o non è APFS), la vista resta solo
  nell'indice: nessuna copia di ripiego.
- I file di dati JSON delle foto vanno in `Foto/.metadati/` (D6), come nel piano.

### La verifica e i conti (§ 11)

Alla fine si **rilegge ogni file scritto** e si confronta con l'impronta registrata; per i file sciolti si rilegge
anche l'originale nel backup e si confronta la SHA-256. I conti: file e byte **prima** (nel backup) e **dopo** (nel
risultato), per esito (`scritto`, `doppione`, `non-estraibile`, `da-controllare`, `non-fatto`), e le differenze in
byte con il motivo (compressione degli zip, doppioni, file non estraibili, da controllare). Si cercano anche i
temporanei rimasti e i file estranei nel risultato. Il rapporto va in `.riordino/rapporto.json` e
`.riordino/rapporto.txt` (in italiano). Stato: `completa`, `da-controllare` (codice 7), `fermata` (5) o
`rifiutata` (1); se i conti non tornano il codice è 1.

`--prova <N>` (solo per le prove, non è nell'aiuto) scrive N file e si ferma a metà del successivo, come se mancasse la
corrente: esce con 6 lasciando il registro e il temporaneo come li lascerebbe un'interruzione vera.

## Passo 5: l'annullamento della copia nuova

`riordino annulla --destinazione <cartella> [--si] [--backup <cartella>] [--json]` toglie dalla destinazione quello
che ci ha scritto la copia nuova (spec § 4.2, § 9.5 regola 3), e solo quello: la cartella torna com'era prima della
copia. Nella copia nuova il backup non è mai stato toccato, quindi annullare vuol dire **solo togliere dalla
destinazione**. Il codice è in `Sources/MotoreRiordino/Annullatore/` e, per le rimozioni, in
`Sources/MotoreRiordino/Esecutore/RimozioneControllata.swift`.

**Conferma.** Senza `--si` è un'**anteprima**: dice cosa toglierebbe (file e byte), cosa resterebbe e perché, ed esce
**senza toccare nulla** (non scrive nemmeno nel registro e non crea il blocco). I controlli dell'anteprima sono quelli
veloci: cosa c'è al posto di ogni file e la sua dimensione, l'originale presente nell'elenco del backup con la stessa
dimensione. Le impronte SHA-256 si rileggono solo con `--si`: un file cambiato senza cambiare dimensione l'anteprima
lo conta fra quelli da togliere, e con `--si` resta (e finisce fra quelli da controllare).

**Cosa si toglie.** Si legge `.riordino/registro.jsonl` e lo si percorre **al contrario** (dall'ultima operazione):

- i file che il registro dice scritti dal programma (righe «intento» con il loro percorso `a`): i file del piano, i
  cloni delle viste (Mac), `Viste.html`; anche quelli di una copia interrotta, compreso un file che aveva già il suo
  nome ma non ancora la riga «fatto»;
- i temporanei `.riordino-parte-…` rimasti, ma solo quelli che il registro nomina;
- per ultime le cartelle che stanno sopra i percorsi scritti, dalla più profonda, **solo se sono vuote** (`unlinkat`
  con `AT_REMOVEDIR`: il sistema rifiuta da solo una cartella con dentro qualcosa). La destinazione stessa resta.

**Cosa non si tocca mai**: il backup (si legge soltanto, per controllare gli originali); un file che il registro non
nomina (per esempio messo dall'utente dopo la copia: resta, ed è elencato fra i «file che non ha scritto il
programma»); un file cambiato o sostituito dopo la copia; `.riordino/`; tutto quello che sta oltre un collegamento
simbolico.

**I controlli prima di togliere un file** (`togliScritto`, tutti dentro il Recinto; se uno non va il file resta, va
fra quelli **da controllare** con il motivo, e nel registro si scrive una riga «tenuto»):

1. il percorso è fatto di nomi semplici, non è in `.riordino/`, e si apre dalla radice della destinazione un nome
   alla volta **senza seguire collegamenti** (una cartella sostituita da un collegamento che porta fuori: rifiutata);
2. il registro lo nomina come scritto da questa operazione;
3. è un file normale (non un collegamento, non una cartella), e non cambia mentre lo si rilegge;
4. dimensione e SHA-256 sono quelle del registro («fatto»/«verificato»; per un file senza «fatto» la dimensione e il
   CRC della riga «intento»; per un clone senza impronta quella del suo file vero; per `Viste.html` senza impronta
   quella rifatta dal piano salvato);
5. **l'originale è ancora nel backup ed è uguale**: si rilegge adesso (dallo zip o dal file sciolto) e se ne calcola
   la SHA-256. Se l'originale non c'è più, o è diverso, la copia **resta**: potrebbe essere l'unica versione buona;
6. il nome porta ancora allo stesso file (stesso disco, stesso numero di file, stesse date: nessuno l'ha sostituito
   nel frattempo);
7. riga «togli» nel registro, **portata sul disco prima** di togliere; poi il file (`unlinkat`); poi lo scarico della
   cartella; poi la riga «tolto».

**Niente Cestino: si toglie davvero.** Quello che si toglie è una **copia** il cui originale è nel backup, controllato
byte per byte un attimo prima (punto 5). Il Cestino di un disco esterno sul Mac non libera spazio finché non si svuota
(spec § 3.3), su Linux non c'è, e spostare nel Cestino vorrebbe dire scrivere fuori dalla destinazione. Per questo un
file il cui originale manca o è cambiato non si toglie affatto. Le cartelle che restano (non vuote) e i file rimasti
sono nel rapporto.

**Il registro dell'annullamento** (le stesse regole: solo aggiunte, una riga JSON per evento):

```
{"esecuzione":"…","fase":"annulla","t":"…"}
{"a":"Foto/2019/2019-07/IMG_1234.JPG","dim":2483112,"fase":"togli","n":1042,"sha256":"…","t":"…"}
{"fase":"tolto","n":1042,"t":"…"}
{"a":"Foto/2019/2019-07/IMG_1235.JPG","fase":"tenuto","motivo":"… è stato cambiato dopo la copia, non lo tolgo","n":1043,"t":"…"}
{"a":"Foto/2019/.riordino-parte-f1044","azione":"temporaneo","fase":"togli","t":"…"}
{"a":"Foto/2019/2019-07","azione":"cartella","fase":"tolto","t":"…"}
{"fase":"fine-annullamento","motivo":"completo","t":"…"}
```

**Ripresa e blocco.** Se l'annullamento si interrompe, si **rilancia lo stesso comando**: i file già tolti si saltano;
un «togli» senza «tolto» si guarda sul disco (se il file non c'è più era stato tolto, e si scrive «tolto»; altrimenti
si ricontrolla da capo). Rilanciato a lavoro finito non fa nulla. Un annullamento non parte mentre una copia (o un altro
annullamento) lavora sulla stessa cartella (`.riordino/blocco`, lo stesso `flock` della copia; l'anteprima guarda
soltanto se è preso). «Ferma e annulla» durante il lavoro (§ 9.5 regola 4, nell'interfaccia che verrà) vuol dire:
prima si ferma la copia, che lascia il blocco, poi si annulla. Una copia annullata **non si riprende più**: `riordino copia` sulla stessa cartella viene
rifiutata (codice 1); per rifarla si sceglie un'altra cartella.

**`.riordino/` resta** (scelta): registro, piano, rapporto della copia e, in più, `annullamento.json` e
`annullamento.txt` (rifatti a ogni giro). Annullare non cancella la storia del lavoro (§ 9.5 regola 5): dopo
l'annullamento nella destinazione restano solo `.riordino/` e i file che il programma non ha scritto. Chi vuole la
cartella completamente vuota può togliere `.riordino/` a mano.

**Il backup spostato.** Il backup si cerca dove era durante la copia (`esecuzione.json`); se non c'è più si toglie solo
quello che non ha un originale (`Viste.html` e i temporanei) e tutto il resto resta, con l'avviso. `--backup <cartella>` dice dov'è
adesso (si legge soltanto).

**Quanto ci vuole.** Ogni file si rilegge due volte (la copia e il suo originale), quindi l'annullamento legge circa il
doppio dei byte della copia: è il prezzo del controllo, e per questo si fa per file, con la ripresa.

**`indice.sqlite`: non serve.** Il registro si legge una volta sola, dall'inizio alla fine, e lo stato di ogni
operazione va in dizionari in memoria: una riga costa sempre lo stesso, a qualunque punto del lavoro. Misura (prova
temporanea, non nel repository; Linux, contenitore `swift:6.0`, compilazione `release`): un registro di **100 000
file** con copia e annullamento completi (500 000 righe, 75 MB) si legge in **circa 5 secondi** e occupa **circa
340 MB** di memoria in più. È poco rispetto alla rilettura di centinaia di GB che l'annullamento fa comunque. Se la
memoria diventasse un problema, si può tenere in memoria solo lo stato di ogni operazione e non le righe, senza
SQLite. Il tempo e la memoria sul Mac sono [DA VERIFICARE].

Il rapporto (`annullamento.json`, `annullamento.txt`, o `--json` sullo schermo): `stato` (`anteprima`, `completo`,
`da-controllare`, `rifiutato`), il codice, i conti in file e byte per esito (`tolto`, `gia-tolto`, `assente`,
`da-togliere`, `da-controllare`), i temporanei e le cartelle tolte, ogni voce con il suo esito e motivo, le cartelle
rimaste, i file che il programma non ha scritto, gli avvisi.

`--prova <N>` (solo per le prove, non è nell'aiuto) si ferma dopo N file tolti, a metà del successivo: il file è tolto
ma la riga «tolto» non è ancora scritta, come se mancasse la corrente; esce con 6.

## Codici di uscita

| Codice | `analizza` | `anteprima` | `copia` | `annulla` |
|---|---|---|---|---|
| 0 | backup riconosciuto (Google o iCloud) | piano pronto | copia finita e verificata (anche rilanciata su una copia già finita: non riscrive nulla) | con `--si`: tolto tutto quello che ha scritto il programma (anche rilanciato: niente da fare); senza: tutto si potrebbe togliere |
| 1 | errore: cartella che non esiste, uso sbagliato | errore, oppure destinazione che non si può usare (è un file, è dentro il backup o lo contiene, è in sola lettura) o conti che non tornano; il piano viene stampato lo stesso | come `anteprima`, più: manca `--destinazione`, destinazione non vuota o con la copia di un altro piano o con una copia annullata, un'altra copia ci sta lavorando, conti del risultato che non tornano | uso sbagliato, la cartella non esiste o non contiene una copia del programma, il registro non si legge, una copia ci sta lavorando, errore durante il lavoro (si riprende rilanciando); nulla toccato prima di cominciare |
| 2 | cartella mista Google + Apple (rifiutata) | come `analizza` | come `analizza` (non si scrive niente) | — |
| 3 | tipo sconosciuto o cartella vuota | come `analizza` | come `analizza` | — |
| 4 | — | copia di iCloud Foto: riconosciuta, ma il riordino arriva al passo 8 | come `anteprima` (non si scrive niente) | — |
| 5 | — | lo spazio libero sulla destinazione non basta (se vale anche 1, vince 1) | spazio che non basta prima di cominciare (non si scrive niente), oppure disco pieno durante il lavoro (si riprende rilanciando) | — |
| 6 | — | — | fermata di prova (`--prova`) | fermata di prova (`--prova`) |
| 7 | — | — | finita, ma alcuni file sono da controllare (elenco con il motivo nel rapporto) | finito, ma alcuni file scritti dal programma restano (cambiati dopo la copia, originale sparito o cambiato nel backup, collegamento al loro posto): elenco con il motivo; senza `--si`: resterebbero |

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
swift run riordino copia /tmp/archivio-finto/takeout --destinazione /tmp/risultato           # la copia nuova
cat /tmp/risultato/.riordino/rapporto.txt                                                    # il rapporto
# interruzione e ripresa:
swift run riordino copia /tmp/archivio-finto/takeout --destinazione /tmp/ripresa --prova 10  # si ferma: codice 6
swift run riordino copia /tmp/archivio-finto/takeout --destinazione /tmp/ripresa             # riprende: codice 0
# annullamento:
swift run riordino annulla --destinazione /tmp/risultato         # anteprima: cosa toglierei, non tocca nulla
swift run riordino annulla --destinazione /tmp/risultato --si    # toglie: resta solo /tmp/risultato/.riordino
cat /tmp/risultato/.riordino/annullamento.txt
```

Su Linux senza Swift installato: `docker run --rm -v "$PWD":/w -w /w swift:6.0 swift test`.
Le stesse prove girano su GitHub Actions (`.github/workflows/riordino-backup.yml`) a ogni modifica di questa cartella;
lì la copia si esegue anche dal comando sull'archivio finto: copia intera, copia interrotta e ripresa (i due risultati
devono essere uguali: percorsi, dimensioni, date, SHA-256), il registro ben fatto, rilancio su una copia finita, i
rifiuti con i loro codici e il backup identico prima e dopo. Poi l'annullamento dal comando: anteprima che non cambia
un byte (nemmeno in `.riordino/`), `--si` che lascia solo `.riordino/`, il registro con «togli» prima di ogni
«tolto», il rilancio che non fa nulla, la copia annullata che non si riprende, un file dell'utente e un file cambiato
che restano (codice 7), un annullamento interrotto (`--prova`, codice 6) e ripreso, l'annullamento di una copia
interrotta, i rifiuti e il backup identico. Il lavoro `prove-mac` (macOS, a mano da «Run workflow» con `mac`
spuntato) compila ed esegue le prove anche sul Mac, dove ci sono `RENAME_EXCL`, `F_FULLFSYNC` e i cloni, e dal
comando una copia con i cloni seguita da anteprima e annullamento (cloni tolti, backup identico).

Le prove della copia (`EsecutoreTests.swift`, `RecintoTests.swift`): tutti i file copiati e verificati con la SHA-256
dell'originale e le date di modifica; il backup identico byte per byte; i conti che tornano; il registro ben fatto;
la ripresa dopo un'interruzione a metà file, dopo la rinomina e dopo interruzioni ripetute (risultato uguale a una copia
senza interruzioni); una riga tagliata in fondo al registro; il rilancio su una copia finita che non riscrive nulla;
un file messo nel risultato da altri che non si sovrascrive; `Viste.html` con collegamenti validi; le viste senza
cloni; due copie uguali (nomi deterministici); i tre modi di rinomina; destinazione non vuota, dentro o intorno al
backup, spazio che non basta, piano diverso, due copie insieme; il recinto (percorsi non validi, collegamenti
simbolici che portano fuori, mai sopra un file, si tolgono solo i temporanei, solo il recinto scrive e solo la
rimozione controllata toglie).

Le prove dell'annullamento (`AnnullatoreTests.swift`): copia e annullamento riportano la cartella com'era (solo
`.riordino/`, conti in file e byte, registro con «togli» prima di «tolto»), l'anteprima non cambia nulla, il rilancio
non fa nulla; la cartella già estratta e il backup identico; i file dell'utente (anche uno che si finge un temporaneo)
restano; un file cambiato dopo la copia (stessa dimensione, dimensione diversa, sostituito) resta; un originale
sparito o cambiato nel backup tiene la sua copia; il backup spostato (`--backup`); l'annullamento di una copia
interrotta a metà file e dopo la rinomina; un annullamento interrotto e ripreso (anche al primo file); una copia al
lavoro che blocca l'annullamento; una copia annullata che non si riprende; una cartella senza copia; una cartella e un
file sostituiti da collegamenti che portano fuori (fuori non cambia nulla); la rimozione controllata chiamata
direttamente che rifiuta ciò che non deve togliere; sul Mac, i cloni delle viste tolti.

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
  Esecutore/                   la copia nuova: Recinto (l'unico che scrive), RimozioneControllata (l'unica che
                               toglie), Registro, Esecutore, Verificatore, IndiceViste (Viste.html),
                               RapportoCopia (rapporto in JSON e parole)
  Annullatore/                 l'annullamento: Annullatore e RapportoAnnullamento (rapporto in JSON e parole)
Sources/riordino/              il comando `riordino` (analizza, anteprima, copia, annulla)
Tests/MotoreRiordinoTests/     prove (XCTest)
prove/crea-archivio-finto.py   l'archivio finto (solo libreria standard di Python)
```

Le regole di abbinamento vengono dallo studio di Neo (Apache-2.0) e della documentazione di immich-go
(vedi `ricerca-google.md`): il codice qui è scritto da zero, nessuna riga copiata.

## Cosa manca (passi successivi della spec, § 18)

1. Della copia nuova mancano ancora: `RAPPORTO.html` nella radice del risultato e l'accettazione dell'utente (§ 12),
   i pulsanti «Riprova questi» e «Pausa» dell'interfaccia (§ 10). I file sciolti si copiano sempre, anche quando il backup è già estratto sullo stesso volume APFS e
   si potrebbero clonare (`spazio.necessarioConCloni` del piano lo prevede): da fare con le prove su un Mac vero.
2. Modalità 2, spostamento sul posto con consenso (6), con il suo annullamento (rimettere i file al loro posto nel
   backup: è un'altra cosa rispetto al passo 5, che annulla solo la copia nuova). Il pulsante «Annulla» e la sua
   conferma nell'interfaccia.
3. Posta (7): `indice.csv`, allegati, messaggi illeggibili.
4. iCloud (8): il piano per le copie di iCloud Foto (date dai CSV, album, ricordi).
5. Distribuzione sul Mac e pagina sul sito (9). Ora **non** c'è nessuna pagina e nessun nodo della mappa.
6. Da aggiungere al Pianificatore: la **data dentro il file** (EXIF/QuickTime), che per la spec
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

Per il passo 3:

- **Il codice solo-Mac non lo compila la CI automatica** (gira su Linux): `renameatx_np`/`RENAME_EXCL`, `F_FULLFSYNC`,
  `F_NOCACHE`, `clonefileat`, `st_mtimespec`. È dietro `#if os(macOS)`/`canImport(Darwin)` e si prova con il lavoro
  manuale `prove-mac`; i cloni (e la loro verifica) non sono mai stati eseguiti su un APFS vero.
- Quale modo di rinomina funziona su exFAT, FAT e sui dischi di rete (SMB, AFP), e se lì `flock` blocca davvero.
- La velocità di `F_FULLFSYNC` file per file su un disco esterno con decine di migliaia di foto: la spec (§ 4.3)
  prevede lo scarico «a gruppi»; qui ogni file si scarica da solo (più lento, più sicuro). Da misurare con la prova di
  carico (§ 15.2).
- Il fuso delle date DOS negli zip di Takeout (qui: il fuso del piano) e se Takeout scrive il campo 0x5455 con la data
  Unix (se c'è, vince).
- Il disco pieno a metà lavoro è gestito (fermata, codice 5, ripresa) ma non è provato fino in fondo: le prove
  controllano solo lo spazio che non basta **prima** di cominciare (codice 5, nessun file scritto, destinazione
  nemmeno creata).

Per il passo 5:

- [PROPOSTA] da confermare con Davide: l'annullamento toglie **davvero** (niente Cestino), solo dopo aver riletto
  copia e originale; `.riordino/` resta con la storia; una copia annullata non si riprende.
- [PROPOSTA] Il Finder sul Mac crea `.DS_Store` (e, sui dischi non Apple, file `._…`) nelle cartelle che apre: il
  programma non li ha scritti e quindi **non li toglie**, e le cartelle che li contengono restano (elencate nel
  rapporto). Toglierli da soli sarebbe comodo ma vorrebbe dire togliere file che il registro non nomina.
- Il comportamento di `unlinkat`, della rimozione delle cartelle vuote e di `flock` su exFAT, FAT e dischi di rete.
- I cloni tolti dall'annullamento sono provati solo sul disco del Mac di GitHub (APFS), non su un disco esterno.
- Tempo e memoria dell'annullamento su un backup vero da decine di migliaia di foto (la rilettura di copia e originale
  domina; la lettura del registro è misurata solo su Linux, vedi sopra).
- Che succede se una parte di Takeout nel backup si rovina dopo la copia (zip che non si legge più): le copie che
  venivano da lì restano «da controllare» (provato solo con originali tolti o cambiati, non con zip rovinati).
