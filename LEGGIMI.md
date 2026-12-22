# Riordino Backup

Riordino Backup mette in ordine un backup di **Google Takeout**, una copia di **iCloud Foto** o una cartella di foto e video.
La spec è `analisi-sito/riordino-backup/SPEC-riordino-backup.md` (cartella del progetto). Qui ci sono il **passo 1**
(il programma guarda la cartella e dice cosa c'è dentro), il **passo 2** (prepara il piano del riordino e lo mostra
in anteprima) e il **passo 3** (esegue il piano in modalità «copia nuova»: scrive il risultato in una cartella
nuova, con registro, ripresa e verifica) e il **passo 5** (annulla una copia nuova: toglie dalla destinazione solo
quello che ci ha scritto il programma, controllando ogni file) e il **passo 6** (il riordino «sul posto»: dentro il
backup, sullo stesso disco, spostando i file e svuotando gli zip, solo con la parola di consenso; e il suo
annullamento) e il **passo 7** (la posta: dalla casella di Gmail, che resta intatta, un indice dei messaggi da
aprire con Excel o Numbers e gli allegati estratti) e il **passo 8** (iCloud Foto: le copie scaricate da
privacy.apple.com, le cartelle di icloudpd e le esportazioni dall'app Foto passano dalle stesse fasi di Google
Takeout: piano, copia nuova o sul posto, verifica, annullamento) e la **parte A del passo 9** (il programma per il Mac,
«Riordino Backup.app», con una finestra sola che guida in 7 passi, e il DMG da scaricare; la pagina sul sito è la
parte B). Analisi e anteprima sono **solo lettura**. Anche la copia nuova e il suo annullamento, per il backup,
sono solo lettura: nessun file del backup viene mai scritto, spostato, rinominato o cancellato; si scrive e si toglie
**solo dentro la destinazione**. Solo il riordino sul posto cambia il backup, e solo dopo la parola `RIORDINA`.

I numeri dei passi in questo file: 1 analisi, 2 piano e anteprima, 3 copia nuova, 5 annullamento, 6 sul posto,
7 posta, 8 iCloud Foto, 9 programma per il Mac. Nell'ordine di lavoro della spec (§ 18) la copia nuova è il punto (4), l'annullamento il (5),
il sul posto il (6), la posta il (7) e iCloud Foto (procedura A) l'(8);
fra parentesi, più sotto, i numeri della spec.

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
  - **Google senza la cartella «Takeout»** (scelta solo la cartella «Google Foto», un album, o «Takeout» con un altro
    nome): i servizi si riconoscono da come stanno i file di dati accanto alle foto.
  - **iCloud.com** (`iCloud Photos.zip`, anche con «(1)» o già estratto) e **una cartella di foto e video qualsiasi**
    (almeno metà dei file sono foto o video): si riordinano con le regole di iCloud Foto, con le sole date dei file.
  - Una libreria `.photoslibrary` accanto ad altre foto non ferma il lavoro: non si apre, si avvisa
    (`libreria-foto-accanto`). Decide il tipo solo se è da sola. I Takeout in formato `.tgz` si segnalano
    (`takeout-non-zip`): vanno aperti con un doppio clic.
  - `--tipo google | icloud` (nella finestra «Non è giusto? Scegli tu il tipo»): decide la persona, anche su una
    cartella mista. Con «google» i file di Apple finiscono in `Da controllare/`; con «icloud» la cartella «Takeout»
    vale come le altre.
- **Zip che non sono parti del backup**: uno zip dentro un servizio di un Takeout già estratto (di solito in Drive) è
  un documento e resta intero. Una parte scaricata a metà si riconosce anche senza «.zip» o con `.crdownload`,
  `.part`…: si recupera quello che si legge, e sul posto non si toglie mai.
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
Riconoscitore e dall'Abbinatore, non tocca nessun file e si può scrivere in JSON. Al passo 2 pianificava solo
Google Takeout; dal passo 8 pianifica anche le copie di iCloud Foto (vedi «Passo 8»). La libreria di Foto del Mac
(`.photoslibrary`) non ha un piano: il comando lo dice, consiglia di esportarla ed esce con 3.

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
  cartella che ha una data (stesso scatto, RAW + JPEG) → data scritta dentro il file → data scritta nel nome
  (`IMG_20190714_…`, `2019-07-14 …`, solo giorni che esistono) → l'anno della cartella «Foto del 2019», che manda la
  foto in **`Foto/2019/Senza mese/`** (scelta di Davide) → **`Foto/Senza data/`**. Le date del JSON sono in UTC e si convertono nel fuso del piano
  (una foto delle 23:30 UTC del 31 dicembre, a Roma, va nel gennaio dopo). Ogni voce dice da dove viene la data
  (`data.fonte`, `data.da`). La data dentro il file (`DataNelFile.swift`) si legge solo per le foto senza data dal JSON
  o dallo stesso scatto: EXIF di JPEG, HEIC/HEIF/AVIF, PNG, WebP, TIFF e RAW; per i video la data di Apple
  (`com.apple.quicktime.creationdate`) o quella del box `mvhd`, anche con `moov` in fondo. Il formato si riconosce dai
  byte, non dall'estensione, e si leggono pochi KB anche di un video da 10 GB. La spec la mette **prima** del JSON: qui
  il JSON resta prima ([PROPOSTA] da confermare con Davide).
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
  sullo stesso volume APFS i file sciolti si clonano: `spazio.necessarioConCloni` conta solo i byte da estrarre. Con `--destinazione` il piano dice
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

### I cloni: niente spazio in più

Se il backup è sullo stesso volume APFS della destinazione, i file sciolti si **clonano** (`Recinto.clonaDalBackup`,
`fclonefileat`): la copia è istantanea e non occupa spazio finché uno dei due file non cambia. I passi sono gli stessi
di una copia (temporaneo, rilettura, impronta confrontata, rinomina esclusiva, registro con `azione` «clona») e il
backup si apre in sola lettura. Se un clone non si può fare (altro volume, disco che non li sa fare, file bloccato o
ancora su iCloud) quel file si copia, dopo aver ricontrollato lo spazio.

### `RAPPORTO.html` e l'accettazione (§ 12)

Alla fine di ogni giro, nella radice del risultato, c'è `RAPPORTO.html` (`RapportoHTML.swift`): una pagina sola, senza
script e senza niente da scaricare, chiara o scura come il computer. Dice com'è andata, i conti prima e dopo, che cosa
controllare e perché, i nomi cambiati, gli zip tolti e rimasti, e che cosa fare adesso. È un file di servizio: non
entra nei conti. Il programma ricorda l'impronta dell'ultima pagina scritta (`.riordino/rapporto-html.json`): la
riscrive, o la toglie annullando, **solo se è ancora quella**; una pagina cambiata, o un file dell'utente con quel nome,
resta com'è.

«Accetto il risultato» (`riordino accetta --destinazione <cartella>`) scrive nel registro una riga `accettato` con
l'ora e aggiorna la pagina. Vuol dire solo che una persona ha controllato: non toglie nulla, non impedisce di annullare,
non cancella il backup. Si può accettare anche un risultato con file da controllare, ma non uno interrotto, annullato o
con i conti che non tornano. Un altro giro o un annullamento fanno decadere l'accettazione.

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

## Passo 6: il riordino sul posto (modalità 2) e il suo annullamento

`riordino sulposto <cartella> --destinazione <cartella>/Riordinato [--consenso RIORDINA] [--json]` riordina **dentro
il backup**, sullo stesso disco, senza fare una seconda copia (spec § 9.2-9.4, § 18 punto 6). È il passo più
delicato: tocca i file dell'utente. Il codice è in `Sources/MotoreRiordino/Esecutore/SulPosto.swift` (con
`RapportoSulPosto.swift`) e, per l'annullamento, in `Sources/MotoreRiordino/Annullatore/AnnullaSulPosto.swift`.
Si scrive e si sposta ancora **solo attraverso il Recinto**, e si toglie **solo attraverso la RimozioneControllata**.

**Dove va il risultato.** In una cartella nuova **figlia diretta della cartella del backup**, accanto agli zip
(`<backup>/Riordinato`): così sta sullo stesso disco per costruzione e ogni file si sposta con una rinomina, senza
copie. Il nome deve essere semplice e non cominciare con il punto; la cartella deve essere nuova o vuota (o contenere
questo riordino, da riprendere). Si rifiuta (codice 1, nulla toccato): una destinazione fuori dal backup o più in
profondità (per un altro disco o un'altra cartella c'è `riordino copia`), una cartella che è un altro disco montato
lì dentro, un backup su un disco di rete, un backup in iCloud Drive o in una cartella sincronizzata
(`~/Library/Mobile Documents/`, `~/Library/CloudStorage/`: lì i file possono essere solo online), una cartella con una
copia nuova o con un riordino annullato, un altro risultato del programma dentro il backup (a meno che contenga solo
`.riordino/`, cioè un riordino già annullato). [PROPOSTA] la cartella dentro il backup e il nome «Riordinato»
nell'aiuto.

**Consenso (§ 9.3).** Senza `--consenso` il comando è un'**anteprima**: stampa le avvertenze della spec (stai per
lavorare sul backup; se si interrompe riprende; si può annullare; **gli zip svuotati e tolti non tornano zip**, tornano
i loro file; un difetto del disco può rovinare i file che si stanno spostando, con la copia nuova no) e cosa farebbe:
file da spostare, file da estrarre, gli zip nell'ordine in cui li svuoterebbe con il loro destino (da togliere o resta,
con il motivo), lo spazio, e quanto spazio si libererebbe togliendo gli zip. Non tocca nulla: non nasce nemmeno la
cartella del risultato. Al terminale, dopo l'anteprima, chiede di scrivere la parola `RIORDINA` (invio per uscire senza
toccare nulla). Con `--consenso RIORDINA` lavora; con un'altra parola esce con 1 senza toccare nulla. Il consenso vale
per **un giro** (un lancio del comando): si scrive nel registro (riga `consenso`, portata sul disco) subito dopo
«inizio» e **prima di ogni mossa**; una ripresa chiede di nuovo la parola. Il permesso di togliere uno zip
(`ConsensoRegistrato`) nasce solo dal Registro, dopo quella riga: senza, la RimozioneControllata non toglie.

**I file sciolti** (Takeout già estratto) si **spostano**: prima si legge la SHA-256 e la si scrive nell'«intento»,
poi una **rinomina esclusiva** (`Recinto.sposta`: `renameatx_np` con `RENAME_EXCL` sul Mac, collegamento fisico e via il
nome vecchio, oppure controllo e rinomina dove le altre due non ci sono), mai sopra un altro file, mai copia e cancella;
dopo si controlla che al nome nuovo ci sia lo stesso file (stesso disco e numero, dimensione e data). Una rinomina non
tocca i dati: è lo stesso file. I doppioni sciolti restano dove sono (un file sciolto non si cancella mai) e le
cartelle vecchie rimaste vuote restano [PROPOSTA entrambe].

**Gli zip** si svuotano **uno alla volta**: ogni file si estrae come nella copia nuova (temporaneo, CRC dello zip,
SHA-256, rinomina esclusiva, rilettura). Quando tutto lo zip è fatto, lo zip si toglie (spec D3: davvero, non nel
Cestino) **solo** con il consenso registrato e **solo se**: l'elenco dello zip riletto adesso è esattamente quello del
piano; **ogni** sua voce ha un destino consapevole e controllato: estratta e verificata (anche i file di dati e
quelli «lasciati com'è», che si estraggono come gli altri), oppure doppione (D4: tenuto una volta) con il file tenuto
nel risultato, verificato e uguale; ogni file estratto, **riletto adesso** nel risultato, ha l'impronta del registro.
Righe `togli` (sul disco prima) → `tolto`. Se un controllo non torna lo zip **resta**, con il motivo (riga
`tenuto`), e il comando esce con 7. Restano sempre: gli zip incompleti o illeggibili, quelli con file che non si
possono leggere, e gli zip che non hanno il nome di una parte di Takeout (per esempio uno zip dell'utente dentro Drive:
il contenuto si estrae, ma lo zip è un suo documento) [PROPOSTA]. Sull'archivio finto: 71 file estratti, tolti 3 zip
(52,8 KB), resta la parte 005, troncata.

**Lo spazio (§ 9.4)** non è quello di tutto il backup: è il massimo che si occupa **in più** durante il lavoro (il
picco: i file estratti di uno zip prima che lo zip si tolga, più quelli degli zip che restano), più il 10 % e il
margine di lavoro (2 GB). Se non basta, il comando si ferma **prima di cominciare** (codice 5, nulla toccato) e lo dice
anche l'anteprima. Durante il lavoro, prima di ogni zip, si ricontrolla lo spazio libero (codice 5, si riprende
rilanciando).

**L'ordine degli zip** è scelto per liberare spazio presto (`OrdineZip`): è il problema dei compiti che chiedono
spazio e poi lo restituiscono. Prima gli zip che liberano almeno quanto occupano estraendoli, dal più piccolo; poi gli
altri, da quello che libera di più; per ultimi quelli che restano (non liberano nulla), dal più piccolo. Un doppione
rimanda la rimozione del suo zip finché non è svuotato lo zip che contiene il file tenuto, e il calcolo del picco ne
tiene conto. A parità decide il nome, così lo stesso backup dà sempre lo stesso ordine (archivio finto: 004, 001, 002,
005; picco 38,2 KB).

**Ripresa.** Il piano si salva in `.riordino/piano.json` e la ripresa riparte dal registro, non da un piano nuovo (il
backup è già cambiato). Interruzioni provate: a metà di un file, dopo il nome finale, a metà di uno spostamento con
collegamento (lo stesso file con due nomi: si toglie il nome vecchio solo se è lo stesso file), prima di togliere uno
zip, dopo averlo tolto e prima della riga `tolto`. `--prova <N>` (solo prove) si ferma dopo N file, esce con 6.

**Il backup non si riconosce due volte.** Il risultato ha `.riordino/esecuzione.json`: l'Inventario salta le cartelle
così (le elenca in `risultati`) e l'analisi lo dice con un avviso (`risultato-del-programma`): «non le conto nel
backup, così niente viene riordinato due volte». Dopo il riordino dell'archivio finto, `analizza` vede solo lo zip 005.

### L'annullamento sul posto

`riordino annulla --destinazione <backup>/Riordinato [--si]` riconosce il riordino sul posto dal registro e
**rimette i file nel backup, senza mai cancellarli**. In ogni dubbio il file resta dov'è e va «da controllare».
Senza `--si` è un'anteprima: non tocca nulla.

1. Le viste e `Viste.html` si tolgono come nella copia nuova, ma una vista solo se il file vero che mostra è ancora
   nel risultato, uguale.
2. I **doppioni** degli zip tolti (nel risultato c'era una copia sola) si **rifanno** nel backup, copiando il file
   tenuto (dal risultato, o dal backup se un giro di prima l'ha già rimesso lì). Sono copie: prima si controlla lo
   spazio; se non basta restano «da controllare» (il contenuto è nel file tenuto, non è perso), il resto va avanti e,
   liberato spazio, rilanciando si rifanno.
3. I **file**, dal più recente, tornano con una **rinomina esclusiva** (`Recinto.rimetti`), solo se riletti adesso
   hanno l'impronta del registro. Righe `rimetti` → `rimesso`.
   - Un file sciolto spostato torna **al suo posto di prima**, con lo stesso nome: è lo stesso file (stesso numero).
   - Un file estratto da uno zip **ancora nel backup** è una copia: si toglie come nella copia nuova (l'originale è
     nello zip).
   - Un file estratto da uno zip **già tolto** non si toglie mai: torna in `Takeout ripristinato/<nome dello zip
     senza .zip>/<percorso che aveva nello zip>`. **Gli zip non tornano zip** (§ 9.3): tornano i loro file, identici,
     come cartelle. I nomi tornano in forma composta (NFC) e, se due nomi nella stessa cartella si confondono per
     maiuscole e minuscole (`Relazione.pdf` e `relazione.PDF`, lo stesso file su un Mac), il secondo prende « (2)».
     La cartella si sceglie libera al primo annullamento («Takeout ripristinato», o con un numero) e si scrive nella
     riga `annulla`: i giri dopo usano la stessa. [PROPOSTA] il nome.
4. I temporanei e le cartelle del risultato rimaste vuote. Restano la cartella del risultato e `.riordino/`.

Sull'archivio finto: 68 file rimessi, 3 doppioni rifatti, 4 copie tolte (i 3 file dello zip 005, ancora nel backup,
e `Viste.html`); in `Takeout ripristinato` tornano tutti i 71 file dei tre zip tolti, con le stesse SHA-256. Un backup
di file sciolti torna **identico** (stessi percorsi, date e numeri di file). Un annullamento interrotto si riprende.
Dopo l'annullamento il backup si può analizzare e riordinare di nuovo (in un'altra cartella).

Le prove (`SulPostoTests.swift`, tutte su **copie** dell'archivio finto in cartelle temporanee): senza consenso
nulla cambia e la cartella non nasce; con il consenso il risultato è uguale a quello della copia nuova, il registro ha
il consenso prima di ogni mossa e ogni zip ha `togli` prima di `tolto`; i file sciolti spostati (stesso numero di file)
e annullati (backup identico); un file cambiato dopo il riordino resta; uno zip con un file guastato resta (codice 7);
un file cambiato nel risultato prima di togliere lo zip tiene lo zip; interruzioni e ripresa (sette punti, anche a
metà di uno zip e fra la rimozione di uno zip e la sua riga); lo spostamento interrotto fra i due nomi; annullamento
con gli zip ancora nel backup (backup identico) e dopo averli tolti (nessun file perso); annullamento interrotto e
ripreso; spazio che non basta per i doppioni e poi basta; spazio che non basta prima di cominciare; l'ordine degli
zip; le destinazioni rifiutate; il Recinto sul posto; uno zip che si toglie solo con consenso e controlli. La prova di
guardia (`testSoloIlRecintoScrive`) controlla anche che le chiamate che danno un nome nuovo a un file (`renameat`,
`renameatx_np`, `linkat`) stiano solo nel Recinto, che `ConsensoRegistrato` nasca solo nel Registro, che
`togliZipSvuotato` e `sposta(daBackup:)` si chiamino solo dal riordino sul posto e `rimetti(da:)` solo
dall'annullamento sul posto, e che `unlinkat` resti una chiamata sola.

## Passo 7: la posta (indice e allegati)

Quando nel backup c'è una casella di Gmail (il file `.mbox` di Takeout), la copia nuova e il riordino sul posto la
mettono **intatta** in `Posta/` e, dopo averla verificata, ne ricavano (spec § 8.2, § 18 punto 7, D5):

```
Posta/
  Tutta la posta, inclusi Spam e Cestino.mbox      la casella, così com'era (il programma la legge soltanto)
  indice.csv                                       un messaggio per riga, da aprire con Excel o Numbers
  Allegati/2021/2021-06-10 – Società di prova – fattura n° 12.pdf
  Allegati/Senza data/Mittente – nome.pdf          messaggi senza una data leggibile (né Date né riga «From »)
  Da controllare.mbox                              solo se ci sono messaggi illeggibili: copiati così come sono
```

Il codice è in `Sources/MotoreRiordino/Posta/` (`LettoreMbox.swift` il lettore, `DecodifichePosta.swift` righe,
base64 e quoted-printable, `TestiPosta.swift` charset, RFC 2047 e RFC 2231, `DatePosta.swift` le date) e in
`Sources/MotoreRiordino/Esecutore/LavoroPosta.swift` (indice, allegati, rapporto).

**Sempre a pezzi.** Una casella può pesare decine di GB: non si carica mai. Si legge a pezzi da 256 KB; una riga più
lunga di 1 MB (un allegato base64 tutto su una riga) si consegna a pezzi; base64 e quoted-printable si decodificano
a pezzi. Una prima lettura scrive l'indice riga per riga e annota, per ogni allegato, il suo tratto nella casella, la
codifica, la dimensione e l'impronta SHA-256 dei byte decodificati; poi ogni allegato **diverso** si estrae
rileggendo solo il suo tratto. Misurato (build ottimizzata, GitHub Actions): una casella finta di 400 MB si copia in
circa 25 secondi con 30-75 MB di memoria su Linux, in circa 21 secondi con 20 MB sul Mac; con una casella vera la
velocità dipende dal disco (l'impronta SHA-256 di ogni byte, letto e scritto, è il costo maggiore). Sul Mac i pezzi
letti con `FileHandle` restavano nella riserva «autorelease» di Foundation fino alla fine (la stessa copia arrivava a
1,2 GB, anche per l'analisi e per i file grandi dei passi precedenti): ora la riserva si svuota a ogni pezzo
(`senzaAccumulo`, in `LettoreContenuti.swift`).

**Dove comincia un messaggio.** Una riga `From …` con una data (`From 1234@xxx Sat May 04 10:00:00 +0000 2019`)
**seguita** da una riga che sembra un'intestazione (`Nome: valore`). Una riga «From » nel testo senza questi due
segni non spezza il messaggio. Righe con LF o CRLF, anche mescolate; le righe protette `>From ` (e `>>From `) perdono
un `>` nel testo e negli allegati non base64 (lettura mboxrd; vedi [DA VERIFICARE]). La stessa regola vale per
contare i messaggi nell'analisi (`ContatorePosta`).

**Cosa va nell'indice** (`indice.csv`, colonne in `IndiceCSV.colonne`, `LavoroPosta.swift`):

| Colonna | Cosa contiene |
|---|---|
| Data | data del messaggio nel fuso del riordino (`AAAA-MM-GG hh:mm:ss`); dall'intestazione `Date`, se manca o non si legge dalla riga «From » (detto nelle Note) |
| Da, A, Cc | mittente e destinatari, decodificati (RFC 2047) |
| Oggetto | decodificato (RFC 2047: UTF-8, ISO-8859-1/15, Windows-1252 e gli altri charset che Foundation conosce) |
| Etichette | `X-Gmail-Labels`, una per riga della cella (le virgolette di Gmail rispettate) |
| Allegati | quanti allegati ha il messaggio |
| File allegati | i file in `Posta/`, uno per riga della cella (`Allegati/2020/…`); un allegato identico a uno già estratto punta allo stesso file |
| Messaggio-ID | `Message-ID` |
| Conversazione | `X-GM-THRID` |
| Dimensione, Posizione | byte del messaggio e posizione nella casella (dalla sua riga «From »): per ritrovarlo |
| File mbox | la casella nel risultato (con più caselle, quella del messaggio) |
| Note | quello che non è andato liscio: charset sconosciuto (testo lasciato com'era), data dalla riga «From », allegato non decodificabile, parti piccole non estratte, messaggio in «Da controllare.mbox» |

[PROPOSTA] Formato pensato per Excel e Numbers in italiano: UTF-8 con BOM, separatore `;`, righe CRLF, virgolette
come RFC 4180 (una cella con `;`, `"`, a capo o spazi ai lati va fra virgolette, le virgolette raddoppiate); più
valori in una cella su righe diverse; un apostrofo davanti alle celle di testo che cominciano con `=`, `+`, `-` o `@`
(non diventano formule); i caratteri di controllo diventano spazi. Un testo che non si decodifica resta com'era
(i byte letti come Windows-1252) e la nota lo dice.

**Gli allegati.** Le parti multipart si seguono anche annidate; base64 e quoted-printable; i nomi da
`Content-Disposition` (`filename`) o da `Content-Type` (`name`), con RFC 2231 (anche spezzati in più pezzi e con il
charset) e RFC 2047 (anche fra virgolette). È un allegato: una parte con `Content-Disposition: attachment` o con un
nome; un messaggio inoltrato (`message/rfc822`), salvato come `messaggio inoltrato.eml`. Il testo senza nome è il
corpo del messaggio. [PROPOSTA] Le altre parti senza nome (immagini nel testo, loghi delle firme) si estraggono solo
da **10 KB** in su (`LettoreMbox.sogliaSenzaNome`), con un nome dato dal programma (`allegato.png`); le più piccole
restano nella casella, contate nel rapporto e scritte nelle Note.

Nome di ogni file: `Posta/Allegati/<AAAA>/<AAAA-MM-GG> – <mittente> – <nome>`, con l'anno e il giorno della data del
messaggio nel fuso del riordino (senza data: `Posta/Allegati/Senza data/<mittente> – <nome>`); il mittente è il nome
(o l'indirizzo) di `From`, al massimo 40 caratteri. I caratteri di controllo diventano `_`; `/`, `:` e gli altri
caratteri vietati si rendono sicuri come per tutti gli altri file (`NomiSicuri`, anche con i nomi compatibili per i
dischi exFAT/FAT); i nomi uguali prendono « (2)», « (3)»… come nel Pianificatore (`Riservatore`), senza mai prendere
un nome del piano, delle viste o degli altri file prodotti. Gli allegati **identici** (stessa SHA-256) si scrivono una
volta sola, con il nome della prima volta: le righe dell'indice puntano tutte a quel file. La data di modifica di ogni
allegato è la data del messaggio; quella di `indice.csv` e di `Da controllare.mbox` è quella della casella: due
riordini dello stesso backup danno gli stessi file, date comprese.

**I messaggi illeggibili** (intestazioni che non finiscono, un allegato base64 rotto, byte prima del primo messaggio)
non si scartano mai: si copiano così come sono in `Posta/Da controllare.mbox` e restano nella casella; l'indice ha la
loro riga (quando c'è) con la nota. Sono un **avviso** nel rapporto, non un errore (il codice resta 0).

**File prodotti, registro e annullamento.** Indice, allegati e `Da controllare.mbox` sono file «prodotti» come
`Viste.html`: si scrivono solo attraverso il Recinto (temporaneo, SHA-256 mentre si scrive, rinomina esclusiva), con
le loro righe nel registro (`intento` → `fatto` → `verificato`, chiave `produci` = il percorso). Per l'indice e per
`Da controllare.mbox` l'impronta si conosce solo alla fine: una seconda riga `intento` con la SHA-256 va sul disco
**prima** di dare il nome al file. L'elenco degli allegati si salva in `.riordino/posta.json`, così una ripresa non
rilegge tutta la casella (se manca, la rilegge senza scrivere e confronta le impronte). La verifica finale rilegge
ogni file della posta; uno cambiato o mancante è «da controllare» (codice 7). L'annullamento li toglie come gli altri
file del programma, solo se l'impronta registrata torna (uno cambiato dall'utente resta, codice 7); la casella torna
nel backup (sul posto) o resta dov'è (copia nuova): non viene mai cambiata.

**Anteprima e conti.** Il numero dei messaggi viene dall'analisi (che legge già la casella per contarli); gli
allegati non si contano nell'anteprima (servirebbe una lettura intera): «si contano durante la copia». Il rapporto
(JSON e parole) ha la sezione «Posta»: caselle, messaggi, allegati (trovati, file diversi, doppioni, non
decodificati, piccoli non estratti), illeggibili e i file della posta scritti e verificati; i conti della copia hanno
`fileDellaPosta` (i byte stanno in `byteDelProgramma`).

**Le prove** (`PostaTests.swift`): RFC 2047 (charset, parole spezzate, charset sconosciuto), RFC 2231, base64 e
quoted-printable a pezzi, le date, le righe protette, le celle del CSV; la casella dell'archivio finto letta a pezzi
di ogni grandezza (stessi messaggi); una casella generata di 32 MB (con `RIORDINO_POSTA_MB` anche di più) con un
allegato base64 su una riga sola di 24 MB: in memoria mai più di un pezzo di riga, impronte giuste; nella copia: numero dei
messaggi, ogni campo dell'indice riletto con un lettore CSV indipendente, allegati identici byte per byte, doppioni
scritti una volta, `Da controllare.mbox` uguale ai byte dei messaggi illeggibili, le date; i nomi compatibili;
interruzioni a ogni punto della posta e ripresa (anche senza `posta.json`) con lo stesso risultato; un file della
posta cambiato (codice 7); l'annullamento in copia nuova e sul posto (via indice e allegati, la casella resta o torna
identica, un allegato cambiato dall'utente resta) e il backup intatto. L'archivio finto ha 8 messaggi apposta
difficili (CRLF, latin-1, multipart annidati, nomi RFC 2231 e 2047, un nome con `../` e `:`, doppioni, un messaggio
inoltrato, un oggetto in un charset sconosciuto, un messaggio senza Date, un base64 rotto, intestazioni troncate).
Nella CI: `prove/controlla-posta.py` confronta indice e allegati con il modulo `email` di Python, e
`prove/crea-mbox-grande.py` con `prove/prova-mbox-grande.py` copiano una casella finta di 400 MB con la build
ottimizzata, misurando la memoria (sotto 150 MB), su Linux e sul Mac.

## Passo 8: iCloud Foto (procedura A)

Dal passo 8 le copie di **iCloud Foto** si riordinano come Google Takeout, con gli stessi comandi (`anteprima`,
`copia`, `sulposto`, `annulla`) e **dalle stesse fasi**: il piano → la copia nuova o il riordino sul posto → la
verifica → l'annullamento. Non c'è una strada a parte: cambia solo la preparazione delle proposte (dove va ogni
file), in `Sources/MotoreRiordino/Pianificatore/PianificatoreICloud.swift` (con le regole in `RegoleICloud.swift`);
poi doppioni per contenuto, nomi doppi, viste, voci e conti sono quelli di `Pianificatore.swift`, e Recinto,
Registro, Esecutore, SulPosto, Verificatore e Annullatore sono gli stessi. Il codice di uscita 4 («iCloud non ancora
riordinabile») non si usa più.

**Quali copie.** Le forme che il Riconoscitore distingue (spec § 6.2): la copia scaricata da **privacy.apple.com**
(zip `iCloud Photos Part N of M.zip`, oppure le stesse parti già estratte in cartelle `iCloud Photos Part N of M`),
le cartelle **anno/mese/giorno di icloudpd** e l'**esportazione dall'app Foto** (foto con le `.AAE` o i `.xmp`
accanto). In più **iCloud.com** (`iCloud Photos.zip`, senza elenchi) e una **cartella di foto e video qualsiasi**, che
seguono le stesse regole. Lo stesso backup dà lo stesso piano dagli zip e dalle cartelle estratte (provato file per file). La
**libreria di Foto del Mac** non si apre (spec § 16): codice 3, con il consiglio di esportarla. Google e Apple nella
stessa cartella restano «misto» (codice 2): **la procedura A non si mescola mai con Takeout**. [PROPOSTA] Il risultato
di iCloud ha la sua radice, la destinazione scelta per quel backup (o `<backup>/Riordinato` sul posto), con la
stessa struttura `Foto/…` di Takeout: due backup diversi si riordinano in due cartelle diverse.

**La data** di ogni foto e video, nell'ordine (spec § 8.1):
1. la sua riga di `Photos/Photo Details.csv`, colonna `originalCreationDate`, che negli export visti è in UTC
   («Saturday June 4,2022 12:11 PM GMT») e si porta al fuso del piano. [DA VERIFICARE] formato e fuso su un export
   del 2026: per prudenza si leggono anche le varianti vicine (senza giorno della settimana, con «at», 0-23 ore, con
   i secondi, «UTC», «Z», «+0200», mesi in italiano, ISO `2022-06-04T12:11:00Z`); una data che non torna con nessuna
   regola **non si indovina**: si scarta (avviso `date-csv-illeggibili`) e la foto prende la data dalle fonti dopo.
   Una data senza fuso vale per il giorno scritto. La riga vale **solo per i file della stessa cartella della stessa
   parte** (ogni parte ha il suo elenco; i nomi `IMG_1234` si ripetono fra le parti). Se lo stesso nome ha più righe
   con giorni diversi, la data del CSV non si usa (`date-csv-diverse`);
2. le cartelle `AAAA/MM/GG` di icloudpd in cui sta;
3. la data scritta dentro il file (come per Takeout);
4. la data scritta nel nome del file (`IMG_20190714_…`);
5. senza gli elenchi di Apple né le cartelle di icloudpd (esportazione dall'app Foto, iCloud.com, cartella qualsiasi):
   la data scritta nel nome delle cartelle, la più vicina al file. Il giorno («2019-08-15 Ferragosto»), o almeno l'anno
   («Scansioni 1998» → `Foto/1998/Senza mese/`). «Backup 2024» o «Foto esportate» non contano: parlano della copia. Se il
   file dice solo quando è stato creato, e la cartella dice un altro anno, vale la cartella;
6. altrimenti `Foto/Senza data/`.

**Le cartelle dell'utente diventano album** [PROPOSTA], quando non ci sono gli elenchi di Apple: `Vacanze/Sardegna` è la
vista `Foto/Album/Vacanze – Sardegna/`. Non fanno album i nomi che non dicono niente (`DCIM`, `100APPLE`, `Foto`,
`Download`…), quelli fatti solo di una data e quelli dati da un servizio. Cartelle con lo stesso nome fanno un album solo.

**Lo stesso scatto** si muove insieme (spec § 8.1): la foto, il video della **Live Photo** (`IMG_1234.HEIC` +
`IMG_1234.MOV`, per icloudpd `IMG_1234_HEVC.MOV`), la **versione modificata** (`IMG_E1234.JPG`), le istruzioni
**`.AAE`** (`IMG_1234.AAE`, `IMG_O1234.AAE`) e il **`.xmp`** di icloudpd (`IMG_1234.HEIC.xmp`), riconosciuti dal nome
solo nella stessa cartella della stessa parte. Decide la data il file «capo» (l'originale, la foto prima del video);
gli altri la seguono se la loro data è a non più di **un giorno** [PROPOSTA] (così una Live Photo scattata a cavallo
della mezzanotte resta in una cartella sola). Più lontane: non è lo stesso scatto (il contatore `IMG_9999` riparte),
ognuno con la sua data (info `stesso-nome-date-lontane`). `.AAE` e `.xmp` sono metadati (D6): vanno in
`Foto/.metadati/` con lo stesso percorso della foto (`Foto/2023/2023-01/IMG_0111.HEIC` →
`Foto/.metadati/2023/2023-01/IMG_0111.AAE`); le foto restano intatte.

**Separate, mai mescolate** [PROPOSTA i nomi]: `Foto/Eliminati di recente/` (colonna `deleted` = sì o cartella
`Recently Deleted`), `Foto/Nascosti/` (colonna `hidden` = sì) e `Foto/Non più su iCloud/` (la cartella
`.icloudpd-pruned` di icloudpd), ognuna divisa per data come l'albero. Se più di una vale, vince nell'ordine
eliminate, nascoste, non più su iCloud. Per le separate niente viste negli album né fra le preferite.

**Album = viste, non copie** (D4): ogni `Albums/<album>.csv` diventa `Foto/Album/<album>/<nome>`, collegamenti ai
file veri (con lo stesso scatto: il video della Live Photo e la versione modificata compresi). Un nome dell'album
vale per l'unico file con quel nome nella stessa parte; se nella parte non c'è, per l'unico con quel nome in tutto il
backup; se i file con quel nome sono più d'uno, niente vista (avviso `album-nome-ambiguo`: meglio nessuna vista che
quella sbagliata; il file resta nella sua data); un nome che non c'è è un'informazione (`album-file-mancante`). Le preferite (colonna `favorite`) sono la vista
`Foto/Album/Preferiti/` [PROPOSTA]. I ricordi (`Memories/*.csv`) non diventano viste [PROPOSTA]: restano fra i
metadati.

**Gli elenchi di Apple** (`Photo Details.csv`, gli album, i ricordi) si conservano in
`Foto/.metadati/<parte>/<percorso nella parte>`, per esempio
`Foto/.metadati/iCloud Photos Part 1 of 3/Photos/Photo Details.csv` [PROPOSTA] (D6: uno per parte, non si
mescolano). Le righe con un numero di colonne sbagliato si saltano e si dicono (avviso `righe-csv-storte`, con la
riga). Gli altri file che non sono né foto né elenchi vanno in `Da controllare/<percorso>`, come in Takeout.

**Doppioni** (D4): per contenuto (dimensione → CRC-32 → SHA-256), anche fra parti diverse: si tiene una copia, la
prima nell'ordine fisso delle parti (lo stesso dagli zip e dalle cartelle estratte); le viste degli album del
doppione portano al file tenuto.

**Sul posto e annullamento.** Gli zip `iCloud Photos Part N of M.zip` si svuotano, si verificano e si tolgono
**solo** con la parola `RIORDINA` e con gli stessi tre controlli di Takeout (elenco riletto uguale al piano, ogni voce
con un destino verificato, ogni file riletto con la sua impronta). Uno zip con un altro nome resta (il contenuto si
estrae) [PROPOSTA, come per Takeout]. Le avvertenze dicono «privacy.apple.com» e la cartella del ripristino.
L'annullamento rimette i file degli zip tolti in `iCloud ripristinato/<parte>/<percorso nella parte>` [PROPOSTA il
nome], come cartelle: gli zip non tornano zip. Dopo l'annullamento il backup si riconosce ancora (cartelle estratte)
e si può riordinare di nuovo.

**I problemi del piano** (oltre a quelli dell'analisi): `eliminati-di-recente`, `nascosti`, `non-piu-su-icloud`,
`preferite`, `scatto-insieme`, `stesso-nome-date-lontane`, `album-file-mancante` (informazioni); `date-csv-illeggibili`,
`date-csv-diverse`, `righe-csv-storte`, `csv-non-letto`, `album-nome-ambiguo` (avvisi).

Sull'archivio finto (`icloud`: 3 zip, 30 file): 29 file scritti, 1 doppione (IMG_0104 della parte 2 = IMG_0110
della parte 1), 9 viste negli album; `icloudpd`: 8 file, 7 scritti, 1 doppione. Le prove: `ICloudTests.swift` (le
date di Apple e quelle che si scartano, il nome dello stesso scatto, il destino di **ogni** file e da dove viene la
data, i conti, gli album come viste, lo stesso scatto insieme anche a mezzanotte, le separate, il fuso orario, zip
ed estratto uguali, icloudpd, l'esportazione dall'app Foto, la copia verificata e annullata, il sul posto senza e con
consenso e il suo annullamento, uno zip senza il nome di una parte che resta) e, nella CI su Linux e sul Mac,
`prove/prova-icloud.py`, che controlla dal comando con Python (`zipfile`, `hashlib`) ogni file scritto, la copia
interrotta e ripresa, il sul posto, l'annullamento e l'archivio finto identico.

## Passo 9, parte A: il programma per il Mac

Il programma per il Mac è un'app SwiftUI (macOS 13 o più recente, Apple Silicon e Intel) con **una finestra sola** che
porta per mano in 7 passi. Usa lo stesso motore del comando `riordino`: nessuna regola è scritta due volte.

1. **Benvenuto**: si sceglie che cosa riordinare, Google Takeout **oppure** iCloud Foto (mai insieme).
2. **La cartella del backup** (con la finestra di scelta del Mac) e la scheda «Cosa c'è nel tuo backup». Se la
   cartella è dell'altro tipo il programma lo dice e propone di passare all'altra procedura; una cartella mista non va.
   Se il tipo riconosciuto non è giusto: «Non è giusto? Scegli tu il tipo».
3. **Come riordinare**: «Copia nuova» (consigliata, scelta all'inizio: il backup non si tocca) oppure «Sul posto»
   (dentro il backup, sullo stesso disco). Per ognuna lo spazio che serve. Per il sul posto le avvertenze, sempre
   visibili, e la parola `RIORDINA` da scrivere (maiuscola, esatta): senza, non si va avanti.
4. **Dove**: per la copia nuova la proposta è una cartella accanto al backup («<nome> riordinato»), si può sceglierne
   un'altra (se è vuota si usa così, altrimenti si crea dentro una cartella nuova); per il sul posto la cartella è
   fissa, `<backup>/Riordinato`. In «Opzioni» si sceglie come dividere le foto (per anno, per anno e mese, per anno e
   giorno) e le parole della vista «Per contesto»; le scelte restano per la volta dopo.
5. **Anteprima**: l'albero di quello che verrà (due livelli, apribili) e i conti; i problemi che fermano il lavoro.
6. **Lavoro**: barra con file e byte («1.234 di 5.678 file · 1,2 GB di 4,5 GB»), la fase in parole, **Pausa** e
   **Riprendi**. Il lavoro gira su un filo a parte: la finestra non si blocca. Mentre lavora il Mac non va in stop.
7. **Fine**: i conti prima e dopo (file e GB), i file «da controllare» con il motivo, e i pulsanti «Apri la cartella»,
   «Apri il rapporto» (`RAPPORTO.html`), «Accetto il risultato», «Riprova questi» (solo se qualcosa non è riuscito:
   rifà solo quello, nella stessa cartella) e «Annulla tutto». «Annulla tutto» prima mostra cosa farebbe (l'anteprima dell'Annullatore) e
   chiede conferma; poi toglie la copia (o, sul posto, rimette ogni file nel backup).

**Nessun pulsante cancella il backup.** Il programma chiama solo le funzioni del motore che già lo garantiscono
(Recinto, RimozioneControllata), con le stesse prove.

La pausa (aggiunta al motore in questo passo): `RichiestaPausa` è un interruttore che l'Esecutore, il riordino sul
posto e l'Annullatore guardano **fra un file e l'altro** (mai a metà di un file, mai mentre si toglie uno zip già
verificato). Quando lo trovano acceso si fermano con `PausaRichiesta`; per riprendere si rilancia lo stesso lavoro, e il
registro sa già cosa è fatto. `Avanzamento` dice anche la fase (file, viste, posta, verifica). Se si chiude il
programma durante il lavoro, il lavoro va in pausa (al massimo 10 secondi di attesa) e alla riapertura il programma
propone di riprenderlo, con le opzioni con cui era cominciato; un riordino sul posto ripreso chiede di nuovo la parola.
Anche un «Annulla tutto» interrotto (corrente mancata, Mac spento) si ripropone alla riapertura: mostra cosa resta da
annullare e chiede di nuovo conferma.

Il codice è diviso in due:

- `Sources/GuidaRiordino/` — la logica della guida, **senza interfaccia** (solo Foundation), così si prova anche su
  Linux: i passi e quando si può andare avanti, la parola di consenso, le proposte di destinazione, il lavoro sul filo
  di fondo con pausa e ripresa, i testi dell'avanzamento, la scheda, l'albero, i conti finali, l'anteprima di «Annulla
  tutto», il ricordo di un lavoro a metà. Prove in `Tests/GuidaRiordinoTests/` (dall'inizio alla fine sull'archivio
  finto: copia nuova e sul posto, pausa e ripresa, «Annulla tutto», rifiuti ed errori).
- `Sources/RiordinoBackupApp/` — le schermate SwiftUI. Il bersaglio esiste **solo sul Mac** (`#if os(macOS)` in
  `Package.swift`): su Linux il pacchetto non lo vede e le prove del motore restano come prima.

Due comandi nascosti servono alle prove automatiche del DMG: `--verifica-motore <backup> <destinazione>` (una copia
nuova completa con il motore dentro l'app, codice 0 se i conti tornano) e `--istantanee <cartella> <backup>` (apre la
finestra fuori dallo schermo, percorre i 7 passi su una copia del backup, copia nuova e sul posto, pausa, «Annulla
tutto», e salva ogni passo in PNG chiaro e scuro). `--versione` stampa la versione.

### Il pacchetto e il DMG

```bash
cd app-sorgenti/riordino-backup
bash scripts/crea-app.sh     # dist/Riordino Backup.app: universale (arm64 + x86_64), icona disegnata, firma ad hoc
bash scripts/crea-dmg.sh     # dist/Riordino-Backup-macOS.dmg e dist/versione.json
```

- `crea-app.sh` compila per le due architetture e le unisce con `lipo`, disegna l'icona con `scripts/disegna.swift`
  (niente scaricato da internet), scrive `Info.plist` (versione da `VERSIONE`, numero di build da `GITHUB_RUN_NUMBER`,
  macOS minimo 13.0) e firma **ad hoc** (`codesign -s -`): Davide non è sviluppatore Apple registrato, quindi il Mac
  chiede di autorizzare l'apertura la prima volta.
- `crea-dmg.sh` mette nel DMG l'app, il collegamento «Applicazioni», la guida «Come aprirlo la prima volta.html»
  (Impostazioni di Sistema → Privacy e sicurezza → Apri comunque), `LEGGIMI.txt` e uno sfondo disegnato; prova a
  disporre le icone con il Finder (se non riesce, il DMG va bene lo stesso e `versione.json` lo dice in
  `finestra_disposta`), comprime e controlla con `hdiutil verify`. `versione.json` ha la stessa forma di quello di
  GPU Monitor (file, versione, byte, sha256, macOS minimo, architetture).

I lavori di GitHub:

- `.github/workflows/riordino-backup.yml` (come prima): il motore e la guida su Linux a ogni modifica; sul Mac solo
  a mano (`mac=true`), e lì compila anche l'app.
- `.github/workflows/riordino-backup-dmg.yml`: sulle PR che toccano l'app, la guida, gli script o `Package.swift`
  (o a mano), su un Mac di GitHub: prove della guida, app e DMG, poi controlla firma ad hoc, architetture, icona,
  macOS minimo, il DMG montato (collegamento, guida, sfondo), che il motore dentro l'app faccia una copia completa
  lasciando l'archivio finto identico, e le istantanee dei 7 passi. Il DMG e le istantanee restano come artefatti.
- `.github/workflows/riordino-backup-pubblica.yml`: su `main`, **solo quando esiste la pagina**
  `server/_privato/app/riordino-backup/index.html` (parte B), costruisce il DMG e lo mette in
  `server/_privato/app/riordino-backup/scarica/` con `versione.json`, poi fa partire la pubblicazione del sito. Finché
  la pagina non c'è, si ferma con un avviso e non pubblica niente.

## Codici di uscita

| Codice | `analizza` | `anteprima` | `copia` | `annulla` |
|---|---|---|---|---|
| 0 | backup riconosciuto (Google o iCloud) | piano pronto | copia finita e verificata (anche rilanciata su una copia già finita: non riscrive nulla) | con `--si`: tolto tutto quello che ha scritto il programma (anche rilanciato: niente da fare); senza: tutto si potrebbe togliere |
| 1 | errore: cartella che non esiste, uso sbagliato | errore, oppure destinazione che non si può usare (è un file, è dentro il backup o lo contiene, è in sola lettura) o conti che non tornano; il piano viene stampato lo stesso | come `anteprima`, più: manca `--destinazione`, destinazione non vuota o con la copia di un altro piano o con una copia annullata, un'altra copia ci sta lavorando, conti del risultato che non tornano | uso sbagliato, la cartella non esiste o non contiene una copia del programma, il registro non si legge, una copia ci sta lavorando, errore durante il lavoro (si riprende rilanciando); nulla toccato prima di cominciare |
| 2 | cartella mista Google + Apple (rifiutata) | come `analizza` | come `analizza` (non si scrive niente) | — |
| 3 | tipo sconosciuto o cartella vuota | come `analizza`, più la libreria di Foto del Mac (`.photoslibrary`, da esportare) | come `anteprima` (non si scrive niente) | — |
| 5 | — | lo spazio libero sulla destinazione non basta (se vale anche 1, vince 1) | spazio che non basta prima di cominciare (non si scrive niente), oppure disco pieno durante il lavoro (si riprende rilanciando) | — |
| 6 | — | — | fermata di prova (`--prova`) | fermata di prova (`--prova`) |
| 7 | — | — | finita, ma alcuni file sono da controllare (elenco con il motivo nel rapporto), anche file della posta (indice o allegati) non verificati; i messaggi illeggibili **non** danno 7: sono copiati in `Posta/Da controllare.mbox` e detti fra gli avvisi | finito, ma alcuni file scritti dal programma restano (cambiati dopo la copia, originale sparito o cambiato nel backup, collegamento al loro posto): elenco con il motivo; senza `--si`: resterebbero |

Il riordino sul posto e il suo annullamento:

| Codice | `sulposto` | `annulla` di un riordino sul posto |
|---|---|---|
| 0 | senza `--consenso`: anteprima pronta (nulla toccato); con `RIORDINA`: finito, verificato, tolti gli zip che si potevano togliere (anche rilanciato su un riordino finito) | con `--si`: ogni file è tornato nel backup (gli zip tolti come cartelle); senza: tutto si potrebbe rimettere |
| 1 | errore, parola di consenso sbagliata, destinazione che non va (non è figlia diretta del backup, è un altro disco, nome non semplice, non vuota, copia nuova o riordino annullato), backup su un disco di rete o in iCloud Drive, spazio libero che non si sa leggere, un altro risultato del programma nel backup; nulla toccato | come per la copia nuova (con `--backup` diverso dalla cartella che contiene il risultato: rifiutato) |
| 2, 3 | come `anteprima` | — |
| 5 | lo spazio per il picco più il margine non c'è: detto **prima** di cominciare (nulla toccato); oppure disco pieno durante il lavoro (si riprende) | — |
| 6 | fermata di prova (`--prova`) | fermata di prova (`--prova`) |
| 7 | finito, ma qualche file è da controllare o qualche zip resta perché un controllo non è tornato (nessun file perso) | qualche file non è tornato nel backup (cambiato dopo il riordino, posto già occupato, spazio per i doppioni): resta nel risultato, da controllare |

`accetta` esce con 0 se il risultato è accettato (anche se lo era già) e con 1 se non si può (nessun risultato, lavoro in
corso o interrotto, annullato, conti che non tornano). `--tipo` toglie il codice 2: la cartella mista si riordina come ha
detto la persona.

Il codice 4 non si usa più: fino al passo 7 voleva dire «copia di iCloud Foto riconosciuta, ma non ancora
riordinabile».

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
ls -R /tmp/risultato/Posta                          # la casella intatta, indice.csv, Allegati/, Da controllare.mbox
# posta: controllo indipendente con Python, e una casella finta grande (build ottimizzata, memoria misurata)
python3 -I prove/controlla-posta.py "/tmp/archivio-finto/takeout-estratto/Takeout/Posta/Tutta la posta, inclusi Spam e Cestino.mbox" \
  /tmp/risultato /tmp/risultato/.riordino/rapporto.json
python3 -I prove/crea-mbox-grande.py /tmp/posta-grande 400
swift build -c release && python3 -I prove/prova-mbox-grande.py /tmp/posta-grande "$(swift build -c release --show-bin-path)/riordino" 150
# interruzione e ripresa:
swift run riordino copia /tmp/archivio-finto/takeout --destinazione /tmp/ripresa --prova 10  # si ferma: codice 6
swift run riordino copia /tmp/archivio-finto/takeout --destinazione /tmp/ripresa             # riprende: codice 0
# annullamento:
swift run riordino annulla --destinazione /tmp/risultato         # anteprima: cosa toglierei, non tocca nulla
swift run riordino annulla --destinazione /tmp/risultato --si    # toglie: resta solo /tmp/risultato/.riordino
cat /tmp/risultato/.riordino/annullamento.txt
# riordino sul posto: SEMPRE su una copia dell'archivio finto (cambia il backup)
cp -R /tmp/archivio-finto/takeout /tmp/sulposto
swift run riordino sulposto /tmp/sulposto --destinazione /tmp/sulposto/Riordinato          # avvertenze e anteprima
swift run riordino sulposto /tmp/sulposto --destinazione /tmp/sulposto/Riordinato --consenso RIORDINA
ls /tmp/sulposto                                    # Riordinato e lo zip 005 (incompleto: resta)
swift run riordino annulla --destinazione /tmp/sulposto/Riordinato --si                     # i file tornano
ls "/tmp/sulposto/Takeout ripristinato"             # i file degli zip tolti, come cartelle
# iCloud Foto (passo 8): stessi comandi; e la prova completa dal comando, con Python
swift run riordino anteprima /tmp/archivio-finto/icloud --fuso Europe/Rome                 # 3 zip di privacy.apple.com
swift run riordino copia /tmp/archivio-finto/icloud-estratto --destinazione /tmp/icloud    # le stesse parti estratte
python3 -I prove/prova-icloud.py /tmp/archivio-finto "$(swift build --show-bin-path)/riordino"   # sul Mac: --mac
# i casi meno ordinati (cartelle qualsiasi, iCloud.com, senza «Takeout», parti interrotte, tipo scelto): si crea i suoi backup
python3 -I prove/prova-riconoscimento.py "$(swift build --show-bin-path)/riordino"
# RAPPORTO.html di una copia, controllato con Python; poi l'accettazione
python3 -I prove/controlla-rapporto.py /tmp/risultato
swift run riordino accetta --destinazione /tmp/risultato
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
comando una copia con i cloni seguita da anteprima e annullamento (cloni tolti, backup identico). Per il riordino sul
posto, sempre su copie dell'archivio finto in `/tmp`: anteprima che non cambia nulla e non crea la cartella, i rifiuti
(parola sbagliata, destinazione fuori dal backup o non figlia), riordino fermato con `--prova` e ripreso, il registro
(consenso prima di ogni mossa, `togli` prima di `tolto`), l'analisi dopo, l'annullamento (anteprima che non cambia
nulla, poi ogni file degli zip tolti identico in `Takeout ripristinato`), i file sciolti spostati con lo stesso numero
di file e tornati identici, e l'archivio finto originale intatto; sul Mac lo stesso con `RENAME_EXCL`. Per la
posta, su Linux e sul Mac: indice e allegati della copia controllati con il modulo `email` di Python
(`prove/controlla-posta.py`), e una casella finta di 400 MB copiata con la build ottimizzata sotto i 150 MB di
memoria, con gli allegati attesi, poi annullata (`prove/crea-mbox-grande.py`, `prove/prova-mbox-grande.py`).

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
Se cambi `crea-archivio-finto.py`, aggiorna `ArchivioFintoTests.swift` e `PianificatoreTests.swift` (e, per la posta,
`PostaTests.swift`, `prove/controlla-posta.py` e i conti della CI; per iCloud, `ICloudTests.swift` e
`prove/prova-icloud.py`).

## Com'è fatto

```
Package.swift
Sources/CZlib/                 la zlib del sistema (deflate e CRC-32)
Sources/MotoreRiordino/
  Zip/                         lettore di zip scritto da zero (APPNOTE), solo lettura
  Inventario/                  inventario della cartella, sequenza delle parti, tipi di file
  Riconoscitore/               riconoscimento dal contenuto, lettori di JSON, CSV e mbox
  Posta/                       la posta (passo 7): LettoreMbox (a pezzi, MIME), DecodifichePosta (righe, base64,
                               quoted-printable), TestiPosta (charset, RFC 2047, RFC 2231), DatePosta
  Abbinatore/                  foto ↔ file di dati JSON di Google Foto
  Analisi/                     analisi completa e scheda in italiano
  Impronte/                    SHA-256 scritta da zero (su Linux non c'è CryptoKit)
  Pianificatore/               il piano (Piano.swift), le regole (Regole.swift), la destinazione
                               (Destinazione.swift), il Pianificatore e l'anteprima in parole; per iCloud Foto
                               PianificatoreICloud.swift (le proposte) e RegoleICloud.swift (date di Apple,
                               stesso scatto, nomi delle cartelle); DataNelFile.swift (la data dentro i file)
  Esecutore/                   la copia nuova: Recinto (l'unico che scrive e sposta), RimozioneControllata
                               (l'unica che toglie), Registro, Esecutore, Verificatore, IndiceViste (Viste.html),
                               RapportoCopia (rapporto in JSON e parole), RapportoHTML (RAPPORTO.html),
                               Accettazione; il riordino sul posto: SulPosto
                               (con OrdineZip) e RapportoSulPosto; LavoroPosta (indice e allegati della posta)
  Annullatore/                 l'annullamento: Annullatore, AnnullaSulPosto (annullamento del riordino sul posto)
                               e RapportoAnnullamento (rapporto in JSON e parole)
  Esecutore/Pausa.swift        la pausa fra un file e l'altro (RichiestaPausa, PausaRichiesta)
Sources/riordino/              il comando `riordino` (analizza, anteprima, copia, sulposto, annulla, accetta)
Sources/GuidaRiordino/         la guida del programma per il Mac senza interfaccia (si prova anche su Linux)
Sources/RiordinoBackupApp/     le schermate SwiftUI (solo sul Mac)
Tests/MotoreRiordinoTests/     prove (XCTest)
Tests/GuidaRiordinoTests/      prove della guida, dall'inizio alla fine sull'archivio finto
scripts/                       crea-app.sh, crea-dmg.sh, disegna.swift (icona e sfondo), dmg/ (guida e LEGGIMI del DMG)
VERSIONE                       la versione del programma per il Mac
prove/crea-archivio-finto.py   l'archivio finto (solo libreria standard di Python)
prove/controlla-posta.py       controllo indipendente della posta di una copia (CI)
prove/crea-mbox-grande.py      una casella finta grande, scritta a pezzi; prove/prova-mbox-grande.py la copia e misura
prove/prova-icloud.py          iCloud Foto dal comando (anteprima, copia, sul posto, annullamento), controllato con Python
prove/prova-riconoscimento.py  nove backup finti meno ordinati, dal comando, controllati con Python
prove/controlla-rapporto.py    controllo indipendente di RAPPORTO.html (numeri uguali a rapporto.json, collegamenti)
```

Le regole di abbinamento vengono dallo studio di Neo (Apache-2.0) e della documentazione di immich-go
(vedi `ricerca-google.md`): il codice qui è scritto da zero, nessuna riga copiata.

## Cosa manca

Il programma è completo: tutti i passi della spec (§ 18) ci sono. Restano le prove che si possono fare solo su un backup
vero e su dischi veri (sotto, «[DA VERIFICARE]») e la prova della prima apertura su macOS 13, 14, 15 e 26.

Non lo fa, per scelta:

- non apre la libreria di Foto del Mac (`.photoslibrary`, § 16): dice come esportarla;
- non riordina sul posto dentro iCloud Drive o su un disco di rete: lì si usa la copia nuova;
- sul posto non toglie i doppioni sciolti né le cartelle vecchie vuote: toglierli vorrebbe un altro consenso;
- non legge i Takeout in formato `.tgz`: vanno aperti prima con un doppio clic;
- su exFAT gli album non sono collegamenti ma stanno in `Viste.html`: quel disco non sa fare i collegamenti.

La pagina sul sito è in `server/_privato/app/riordino-backup/` di tornil (`index.html`, `stile.css`, `app.js`: pulsante per
scaricare, guida illustrata «Apri comunque», disinstallazione, «Se qualcosa va storto»; sul telefono un avviso al posto
del pulsante). Il gate serve di `scarica/` solo i due percorsi esatti di `FILE_APP_CARTELLA_CONSENTITI`
(`riordino-backup/scarica/Riordino-Backup-macOS.dmg` e `riordino-backup/scarica/versione.json`). Il nodo della mappa è
`app.riordino-backup`, scritto nella voce `nodo` di `apps/apps.json` (telefono `no`, tablet `no`, desktop `completo`).

Nell'archivio finto mancano ancora: file `.MP`/`.MV` dei Pixel, uno zip ZIP64 vero sopra i 4 GB (i campi ZIP64 sono
provati solo su zip piccoli costruiti dalle prove Swift).

## [DA VERIFICARE] su un backup vero

- Lo schema del nome degli zip di Takeout nel 2026 (oggi: `takeout-AAAAMMGGThhmmssZ-NNN.zip`, visto in un esempio
  del 2024); il nome non dice quante parti ci sono in tutto, quindi le parti mancanti in fondo non si vedono.
- I nomi italiani delle cartelle: «Google Foto», «Foto del AAAA», «Posta», «Drive» o «Il mio Drive», «Archivio»,
  «Cestino», «Bloccate». Il programma non si fida dei nomi: servono solo come indizi deboli.
- Il nome del file mbox di Gmail e la sua variante (mboxo o mboxrd): una riga «From …» nel testo di un messaggio
  potrebbe essere contata come un messaggio nuovo. Dal passo 7 conta solo una riga «From » con la data e seguita da
  un'intestazione, nell'analisi come nella copia (vedi «Per il passo 7»).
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

Per il passo 6:

- [PROPOSTA] da confermare con Davide: il risultato in una cartella **dentro** il backup, figlia diretta
  (`<backup>/Riordinato`); il consenso chiesto a **ogni** lancio, anche per riprendere; gli zip che non hanno il nome
  di una parte di Takeout restano (il contenuto si estrae); i doppioni sciolti e le cartelle vecchie vuote restano;
  la cartella `Takeout ripristinato` per i file degli zip tolti, con i nomi in forma composta e « (2)» per i nomi che
  si confondono per maiuscole e minuscole; al terminale, la domanda della parola dopo l'anteprima.
- La rinomina esclusiva fra due cartelle (`renameatx_np` con `RENAME_EXCL`) è provata solo sul disco del Mac di
  GitHub (APFS), non su un disco esterno. Su exFAT e FAT non ci sono i collegamenti fisici: lì si usa «controllo e
  rinomina», che fra il controllo e la rinomina lascia una finestra piccolissima; da provare su un disco vero.
- Il riconoscimento dei dischi di rete (`volumeIsLocal`) e di iCloud Drive (`~/Library/Mobile Documents/`,
  `~/Library/CloudStorage/`) su un Mac vero, anche con i file «solo online» e con l'ottimizzazione dello spazio del Mac.
- Lo spostamento di una cartella con decine di migliaia di file: tempo, e cosa fanno Foto, Spotlight, Time Machine o
  un antivirus che aprono i file mentre si spostano.
- Il disco pieno durante lo svuotamento di uno zip è gestito (fermata, codice 5, ripresa) ma provato solo con lo
  spazio che non basta prima di cominciare e con lo spazio per i doppioni nell'annullamento.
- La «destinazione su un altro disco» è provata solo a mano su Linux (un disco temporaneo montato dentro il backup),
  non nelle prove automatiche.

Per il passo 7 (posta):

- Se Takeout scrive la casella come **mboxrd** (ogni `>From ` protetto con un `>` in più) o **mboxo** (solo le righe
  `From `): il programma toglie un `>` (lettura mboxrd). Con la mboxo una riga che nel messaggio era davvero `>From `
  perde il suo `>` (solo nel testo e negli allegati non base64, quasi sempre gli allegati sono base64). Da guardare in
  un Takeout vero.
- La forma esatta della riga `From ` di Gmail (oggi: `From <numero>@xxx <giorno> <mese> <gg> <hh:mm:ss> +0000 <anno>`)
  e la fine delle righe (LF o CRLF: il programma accetta entrambe, anche mescolate).
- Come Gmail scrive `X-Gmail-Labels` con virgole e virgolette nei nomi delle etichette, e in che lingua sono le
  etichette di sistema («Posta in arrivo» o «Inbox», «Importante», «Aperto»…).
- Il nome italiano del file della casella (nell'archivio finto «Tutta la posta, inclusi Spam e Cestino.mbox») e se,
  sopra una certa grandezza, Takeout divide la posta in più caselle (il programma ne legge quante ce ne sono).
- Le intestazioni scritte con byte UTF-8 «crudi» (senza RFC 2047): qui sono lette come UTF-8 se valide, altrimenti come
  Windows-1252 con una nota.
- [PROPOSTA] da confermare con Davide: la soglia di **10 KB** per le parti senza nome (immagini nel testo e loghi
  delle firme non si estraggono); il formato del CSV (BOM, `;`, CRLF, l'apostrofo davanti a `=`, `+`, `-`, `@`, più
  valori nella stessa cella su righe diverse); i nomi `Posta/Allegati/<AAAA>/<AAAA-MM-GG> – <mittente> – <nome>` e
  `Allegati/Senza data`, il mittente tagliato a 40 caratteri; i messaggi inoltrati salvati come `.eml`; i messaggi
  illeggibili come avviso (codice 0) e non come errore; l'allegato identico che prende il nome della prima volta.
- Tempo su una casella vera da decine di GB e su un disco esterno: misurato solo su caselle finte (400 MB in 21-25
  secondi con la build ottimizzata, su Linux e sul Mac di GitHub).
- Sul Mac la riserva «autorelease» si svuota a ogni pezzo nelle letture dei file e nella posta; i cicli «file per
  file» della copia e dell'annullamento non la svuotano: con decine di migliaia di file la memoria non è misurata.

Per il passo 8 (iCloud Foto):

- Il formato e il fuso di `originalCreationDate` in un export del 2026 (la ricerca, § A1, ha visto
  «Saturday June 4,2022 12:11 PM GMT», in UTC); le colonne di `Photo Details.csv` (si leggono per nome, in qualsiasi
  ordine) e se l'elenco sta in `Photos/` accanto alle foto in ogni parte.
- Come privacy.apple.com chiama la versione modificata e il video delle Live Photo (qui: `IMG_E1234`, stesso nome con
  `.MOV`), se le `.AAE` ci sono, e il nome della cartella delle eliminate di recente (`Recently Deleted`, una sola
  fonte; il programma riconosce anche «Eliminati di recente»).
- Se le colonne `hidden`, `deleted`, `favorite` dicono `yes`/`no` o `true`/`false` (il programma accetta entrambe, e
  `1`/`0`).
- Se gli elenchi degli album citano i file per nome (qui sì) e come si comportano con nomi uguali in parti diverse.
- Il nome della cartella `.icloudpd-pruned` e del video `_HEVC.MOV` nelle versioni recenti di icloudpd.
- [PROPOSTA] da confermare con Davide: i nomi `Foto/Eliminati di recente`, `Foto/Nascosti`, `Foto/Non più su iCloud`
  e la loro precedenza; la vista `Foto/Album/Preferiti`; i ricordi senza viste; gli elenchi CSV in
  `Foto/.metadati/<parte>/…`; `.AAE` e `.xmp` in `Foto/.metadati/` accanto al percorso della foto; un giorno di
  tolleranza per lo stesso scatto; la riga del CSV valida solo nella stessa cartella della stessa parte; il nome di un
  album cercato prima nella stessa parte e poi in tutto il backup (ambiguo: nessuna vista); il doppione tenuto nella
  prima parte; `iCloud ripristinato` per l'annullamento sul posto; il risultato di iCloud con la stessa struttura
  `Foto/…` di Takeout, in una sua destinazione; l'esportazione dall'app Foto riordinata con le stesse regole; le
  cartelle dell'utente che diventano album e danno l'anno alle foto senza data.
- Che «iCloud Photos» sia il nome dello zip di iCloud.com anche con il sito in italiano: con un altro nome la cartella si
  riconosce lo stesso, come cartella di foto e video.

Per il passo 9 (il programma per il Mac):

- **Nessuna persona ha ancora usato la finestra.** Le schermate sono state viste solo nelle istantanee del Mac di
  GitHub (PNG chiaro e scuro): da provare a mano, anche con VoiceOver, la tastiera (Invio = avanti, Esc = indietro) e
  il contrasto alto.
- L'apertura la prima volta su macOS 13, 14 e 15 con la firma ad hoc: il percorso «Privacy e sicurezza → Apri
  comunque» (su macOS 15 il clic destro → Apri non basta più) e i testi della guida nel DMG.
- Le domande del Mac sui permessi (dischi esterni, cartelle Documenti e Scrivania, volumi di rete): il programma non
  chiede niente da solo, apre solo quello che l'utente sceglie nella finestra di scelta.
- La disposizione delle icone nel DMG: sul Mac di GitHub il Finder potrebbe non rispondere (il DMG va bene lo stesso,
  ma senza sfondo e posizioni).
- I tempi su un backup vero: il piano si prepara fino a tre volte (conti al passo 3, anteprima al passo 5, piano
  finale se la destinazione cambia); su decine di migliaia di file potrebbe volerci un po' a ogni passo.
- [PROPOSTA] da confermare con Davide: la parola `RIORDINA` chiesta al passo 3 e di nuovo per riprendere dopo la
  riapertura; la cartella della copia nuova accanto al backup con il nome «<nome> riordinato»; il collegamento nel DMG
  chiamato «Applicazioni»; l'icona e lo sfondo disegnati dal programma; il numero di versione (`VERSIONE`).
