#!/usr/bin/env python3
"""Crea un archivio di prova FINTO per Riordino Backup (passi 1 e 2).

Uso:
    python3 -I crea-archivio-finto.py CARTELLA

Dentro CARTELLA (che non deve esistere o deve essere vuota) nascono tre sottocartelle:

    takeout/            un finto Google Takeout a zip spezzati (-001, -002, -004, -005):
                        la parte 3 manca apposta, la parte 5 è troncata apposta
    takeout-estratto/   lo stesso Takeout come se l'utente avesse già estratto le parti sane (1, 2 e 4),
                        tranne due nomi che un disco del Mac non accetterebbe insieme (solo negli zip)
    icloud/             una finta copia di iCloud Foto da privacy.apple.com (3 parti)
    icloud-estratto/    la stessa copia con gli zip già aperti (cartelle «iCloud Photos Part N of 3»)
    icloudpd/           una finta cartella scaricata con icloudpd (AAAA/MM/GG, .xmp, .icloudpd-pruned)

Contenuti finti e piccoli: nessun dato reale, nessuna foto vera (i «file di foto» hanno solo
i primi byte giusti, il resto è riempitivo). Le stranezze riprodotte sono quelle del § 15.1
della spec che servono ai passi 1 e 2: per il Pianificatore anche foto senza JSON con la data nel
nome, RAW + JPEG dello stesso scatto, una foto condivisa dal partner a cavallo di capodanno, la
cartella bloccata, nomi uguali a parte le maiuscole, caratteri vietati su exFAT, copie identiche
in Drive e fra Google Foto e Drive, date di modifica dei file di Drive. I numeri che ne escono sono
controllati dalle prove Swift (Tests/MotoreRiordinoTests/ArchivioFintoTests.swift,
PianificatoreTests.swift e ICloudTests.swift) e da prove/prova-icloud.py: se cambi questo file,
aggiorna le prove.

Per iCloud (passo 8): elenchi «Photo Details.csv» con le colonne in un altro ordine e date scritte in
più modi (anche una che non si capisce), nomi con virgole e accenti (anche in forma NFD nel CSV),
elenchi degli album e dei ricordi, versioni modificate IMG_E con le .AAE, Live Photo (anche a cavallo
di capodanno), foto identiche in parti diverse, foto nascoste ed eliminate, nomi uguali con date
lontane, una voce d'album ambigua e una mancante, una riga del CSV storta.

Solo libreria standard di Python 3. Il risultato è sempre lo stesso a ogni esecuzione
(stesse date, anche quelle di modifica dei file estratti, stessi byte non compressi).
"""

import hashlib
import json
import os
import sys
import unicodedata
import zipfile
from datetime import datetime, timezone

# Data fissa scritta negli zip: così due esecuzioni danno gli stessi file.
DATA_ZIP = (2026, 12, 1, 10, 15, 0)
# Schema del nome degli zip visto in un esempio reale del 2024 (immich-go).
# [DA VERIFICARE] lo schema usato da Google nel 2026.
PREFISSO_TAKEOUT = "takeout-20261201T101500Z"

FOTO = "Takeout/Google Foto/"
DRIVE = "Takeout/Drive/"  # [DA VERIFICARE] il nome italiano: «Drive» o «Il mio Drive»


# ---------------------------------------------------------------- contenuti finti

def riempitivo(seme: str, lunghezza: int) -> bytes:
    """Byte di riempimento sempre uguali per lo stesso seme."""
    blocchi = []
    h = hashlib.sha256(seme.encode("utf-8")).digest()
    while sum(len(b) for b in blocchi) < lunghezza:
        blocchi.append(h)
        h = hashlib.sha256(h).digest()
    return b"".join(blocchi)[:lunghezza]


def lunghezza_da(seme: str) -> int:
    """Una lunghezza diversa per ogni seme (fra 300 e 1300 byte)."""
    return 300 + hashlib.sha256(("lunghezza:" + seme).encode("utf-8")).digest()[0] * 4


def jpeg(seme):
    return b"\xff\xd8\xff\xe0\x00\x10JFIF\x00\x01\x01\x00\x00\x01\x00\x01\x00\x00" + riempitivo(seme, lunghezza_da(seme)) + b"\xff\xd9"


def heic(seme):
    return b"\x00\x00\x00\x18ftypheic\x00\x00\x00\x00mif1heic" + riempitivo(seme, lunghezza_da(seme))


def png(seme):
    return b"\x89PNG\r\n\x1a\n\x00\x00\x00\rIHDR" + riempitivo(seme, lunghezza_da(seme))


def mp4(seme):
    return b"\x00\x00\x00\x18ftypisom\x00\x00\x02\x00isomiso2" + riempitivo(seme, lunghezza_da(seme))


def mov(seme):
    return b"\x00\x00\x00\x14ftypqt  \x00\x00\x00\x00qt  " + riempitivo(seme, lunghezza_da(seme))


def pdf(seme):
    return b"%PDF-1.4\n% documento finto per le prove\n" + riempitivo(seme, lunghezza_da(seme))


def ufficio(seme):
    # .docx, .xlsx e .pptx sono zip: qui basta che comincino come uno zip
    return b"PK\x03\x04" + riempitivo(seme, lunghezza_da(seme))


def testo(s: str) -> bytes:
    return s.encode("utf-8")


def istante(anno, mese, giorno, ora=10, minuto=0):
    return int(datetime(anno, mese, giorno, ora, minuto, tzinfo=timezone.utc).timestamp())


def json_foto(titolo, data, nuovo=True, **altro):
    """File di dati (JSON) di Google Foto. Il formato nuovo ha più campi (geoDataExif, googlePhotosOrigin)."""
    ts = istante(*data)
    d = {
        "title": titolo,
        "description": "",
        "imageViews": "3",
        "creationTime": {"timestamp": str(ts + 3600), "formatted": "data finta"},
        "photoTakenTime": {"timestamp": str(ts), "formatted": "data finta"},
        "geoData": {"latitude": 0.0, "longitude": 0.0, "altitude": 0.0,
                    "latitudeSpan": 0.0, "longitudeSpan": 0.0},
    }
    if nuovo:
        d["geoDataExif"] = dict(d["geoData"])
        d["googlePhotosOrigin"] = {"mobileUpload": {"deviceType": "IOS_PHONE"}}
    d.update(altro)
    return testo(json.dumps(d, ensure_ascii=False, indent=2))


def nfd(s: str) -> str:
    return unicodedata.normalize("NFD", s)


def nfc(s: str) -> str:
    return unicodedata.normalize("NFC", s)


# ---------------------------------------------------------------- il finto Takeout

class Voce:
    """Un file dentro una parte (zip) del Takeout."""

    def __init__(self, parte, percorso, dati, compresso=True, cartella=False, data=None, solo_zip=False):
        self.parte = parte
        self.percorso = percorso
        self.dati = dati
        self.compresso = compresso
        self.cartella = cartella
        # data di modifica (anno, mese, giorno): nello zip e, per il Takeout già estratto, sul file
        self.data = data
        # nomi che un disco del Mac non distingue (maiuscole) o non gradisce: solo negli zip
        self.solo_zip = solo_zip


def contenuto_takeout():
    v = []

    def aggiungi(parte, percorso, dati, compresso=True, data=None, solo_zip=False):
        v.append(Voce(parte, percorso, dati, compresso, data=data, solo_zip=solo_zip))

    # ---- parte 1
    aggiungi(1, "Takeout/archive_browser.html",
             testo("<!doctype html><html><body><h1>Archivio finto di Google Takeout</h1>"
                   "<p>Solo per le prove di Riordino Backup.</p></body></html>\n"))
    # una voce «cartella»: non deve contare come file
    v.append(Voce(1, FOTO + "Photos from 2019/", b"", compresso=False, cartella=True))

    a = FOTO + "Photos from 2019/"
    aggiungi(1, a + "IMG_0001.JPG", jpeg("IMG_0001"), compresso=False)
    aggiungi(1, a + "IMG_0001.JPG.json", json_foto("IMG_0001.JPG", (2019, 5, 4), nuovo=False))  # formato vecchio
    aggiungi(1, a + "IMG_0002.JPG", jpeg("IMG_0002"), compresso=False)
    aggiungi(1, a + "IMG_0002.JPG.supplemental-metadata.json", json_foto("IMG_0002.JPG", (2019, 8, 10)))

    a = FOTO + "Photos from 2020/"
    aggiungi(1, a + "IMG_0003.JPG", jpeg("IMG_0003"), compresso=False)
    aggiungi(1, a + "IMG_0003.JPG.supplemental-metadata.json", json_foto("IMG_0003.JPG", (2020, 2, 1)))
    # stesso nome, foto diversa: il «(1)» cambia posto nel JSON (formato vecchio)
    aggiungi(1, a + "IMG_0003(1).JPG", jpeg("IMG_0003-bis"), compresso=False)
    aggiungi(1, a + "IMG_0003.JPG(1).json", json_foto("IMG_0003.JPG", (2020, 2, 2), nuovo=False))
    aggiungi(1, a + "IMG_0004.JPG", jpeg("IMG_0004"), compresso=False)
    aggiungi(1, a + "IMG_0004.JPG.supplemental-metadata.json", json_foto("IMG_0004.JPG", (2020, 7, 15)))
    # versione modificata senza JSON proprio
    aggiungi(1, a + "IMG_0004-modificato.JPG", jpeg("IMG_0004-modificato"), compresso=False)

    a = FOTO + "Photos from 2021/"
    # Live Photo: HEIC con JSON, MP4 senza
    aggiungi(1, a + "IMG_0005.HEIC", heic("IMG_0005"), compresso=False)
    aggiungi(1, a + "IMG_0005.HEIC.supplemental-metadata.json", json_foto("IMG_0005.HEIC", (2021, 3, 3)))
    aggiungi(1, a + "IMG_0005.MP4", mp4("IMG_0005-video"), compresso=False)
    # «(1)» nel formato nuovo: il numero va in fondo, dopo supplemental-metadata
    aggiungi(1, a + "IMG_0006.HEIC", heic("IMG_0006"), compresso=False)
    aggiungi(1, a + "IMG_0006.HEIC.supplemental-metadata.json", json_foto("IMG_0006.HEIC", (2021, 4, 1)))
    aggiungi(1, a + "IMG_0006(1).HEIC", heic("IMG_0006-bis"), compresso=False)
    aggiungi(1, a + "IMG_0006.HEIC.supplemental-metadata(1).json", json_foto("IMG_0006.HEIC", (2021, 4, 2)))

    # nomi lunghi: Google taglia il nome del JSON a 46 caratteri più «.json» (51 in tutto)
    n40 = "Panorama_dal_rifugio_Monte_Bianco_01.jpg"
    assert len(n40) == 40
    j40 = (n40 + ".supplemental-metadata")[:46] + ".json"
    assert j40 == n40 + ".suppl.json"
    aggiungi(1, a + n40, jpeg(n40), compresso=False)
    aggiungi(1, a + j40, json_foto(n40, (2021, 7, 20)))

    n50 = "Screenshot_20210615-123456_Applicazione_Meteo_1.jpg"
    assert len(n50) == 51
    j50 = n50[:46] + ".json"  # formato vecchio tagliato
    aggiungi(1, a + n50, jpeg(n50), compresso=False)
    aggiungi(1, a + j50, json_foto(n50, (2021, 6, 15), nuovo=False))

    # nome della foto tagliato a 47 caratteri; il nome intero sta nel campo «title» del JSON
    titolo = "Foto_del_matrimonio_di_Giulia_e_Marco_in_Toscana_2021.jpg"
    m47 = titolo[:43] + ".jpg"
    assert len(m47) == 47
    aggiungi(1, a + m47, jpeg(titolo), compresso=False)
    aggiungi(1, a + (titolo + ".supplemental-metadata")[:46] + ".json", json_foto(titolo, (2021, 9, 18)))

    # JSON nella parte 1, foto nella parte 2 (stessa cartella, zip diversi)
    aggiungi(1, FOTO + "Photos from 2022/IMG_0010.JPG.supplemental-metadata.json",
             json_foto("IMG_0010.JPG", (2022, 1, 5)))

    # album: una foto che c'è anche nella cartella dell'anno, una che c'è solo qui
    album = FOTO + "Vacanze in Città/"
    aggiungi(1, album + "metadati.json", testo(json.dumps({
        "title": "Vacanze in Città", "description": "Album finto per le prove", "access": "protected",
        "date": {"timestamp": str(istante(2022, 8, 1)), "formatted": "data finta"}}, ensure_ascii=False, indent=2)))
    aggiungi(1, album + "IMG_0001.JPG", jpeg("IMG_0001"), compresso=False)  # stessi byte della 2019
    aggiungi(1, album + "IMG_0001.JPG.json", json_foto("IMG_0001.JPG", (2019, 5, 4), nuovo=False))
    aggiungi(1, album + "IMG_0020.JPG", jpeg("IMG_0020"), compresso=False)
    aggiungi(1, album + "IMG_0020.JPG.supplemental-metadata.json", json_foto("IMG_0020.JPG", (2022, 8, 15)))
    # accenti: la foto con tutto il percorso in NFD (come se fosse passata da un Mac), il JSON in NFC
    aggiungi(1, nfd(album + "Caffè al bar.jpg"), jpeg("caffe"), compresso=False)
    aggiungi(1, nfc(album + "Caffè al bar.jpg.supplemental-metadata.json"),
             json_foto(nfc("Caffè al bar.jpg"), (2022, 8, 16)))

    # ---- parte 2
    a = FOTO + "Photos from 2022/"
    aggiungi(2, a + "IMG_0010.JPG", jpeg("IMG_0010"), compresso=False)
    # «Risparmio spazio»: un JPEG con il nome .HEIC
    aggiungi(2, a + "IMG_0011.HEIC", jpeg("IMG_0011"), compresso=False)
    aggiungi(2, a + "IMG_0011.HEIC.supplemental-metadata.json", json_foto("IMG_0011.HEIC", (2022, 3, 9)))
    # il JSON di una foto che sta nella parte 3, che manca
    aggiungi(2, a + "IMG_0050.JPG.supplemental-metadata.json", json_foto("IMG_0050.JPG", (2022, 11, 11)))
    aggiungi(2, FOTO + "Archivio/IMG_0030.JPG", jpeg("IMG_0030"), compresso=False)
    aggiungi(2, FOTO + "Archivio/IMG_0030.JPG.supplemental-metadata.json",
             json_foto("IMG_0030.JPG", (2022, 4, 4), archived=True))
    aggiungi(2, FOTO + "Cestino/IMG_0031.JPG", jpeg("IMG_0031"), compresso=False)
    aggiungi(2, FOTO + "Cestino/IMG_0031.JPG.supplemental-metadata.json",
             json_foto("IMG_0031.JPG", (2022, 5, 5), trashed=True))

    # [DA VERIFICARE] il nome italiano del file mbox di Gmail: il programma non si fida del nome
    aggiungi(2, "Takeout/Posta/Tutta la posta, inclusi Spam e Cestino.mbox", mbox())
    aggiungi(2, "Takeout/Calendar/Personale.ics", testo(
        "BEGIN:VCALENDAR\r\nVERSION:2.0\r\nPRODID:-//Archivio finto//IT\r\n"
        "BEGIN:VEVENT\r\nUID:evento-finto-1\r\nDTSTART:20220101T100000Z\r\nSUMMARY:Evento di prova\r\nEND:VEVENT\r\n"
        "END:VCALENDAR\r\n"))
    aggiungi(2, "Takeout/Contatti/Tutti i contatti/Tutti i contatti.vcf", testo(
        "BEGIN:VCARD\r\nVERSION:3.0\r\nFN:Persona di prova\r\nEMAIL:prova@example.invalid\r\nEND:VCARD\r\n"))

    # ---- parte 3: MANCA (non viene scritta). Dentro c'erano la foto IMG_0050 e altro.
    aggiungi(3, a + "IMG_0050.JPG", jpeg("IMG_0050"), compresso=False)
    aggiungi(3, DRIVE + "Lavoro/Contratto.pdf", pdf("contratto"))

    # ---- parte 4
    a = FOTO + "Foto del 2023/"  # cartella per anno all'italiana: va riconosciuta con la regola generica
    aggiungi(4, a + "IMG_0060.JPG", jpeg("IMG_0060"), compresso=False)
    aggiungi(4, a + "IMG_0060.JPG.supplemental-metadata.json", json_foto("IMG_0060.JPG", (2023, 1, 20)))
    aggiungi(4, a + "IMG_0061.MOV", mov("IMG_0061"), compresso=False)
    aggiungi(4, a + "IMG_0061.MOV.supplemental-metadata.json", json_foto("IMG_0061.MOV", (2023, 2, 2)))
    aggiungi(4, a + "IMG_0062.PNG", png("IMG_0062"), compresso=False)  # senza JSON
    # passo 2 (Pianificatore): senza JSON ma con la data nel nome
    aggiungi(4, a + "IMG_20230812_101500.jpg", jpeg("IMG_20230812_101500"), compresso=False)
    # stesso scatto in RAW e JPEG: solo il JPEG ha il JSON, il RAW prende la data «dallo stesso nome»
    aggiungi(4, a + "DSC_0100.JPG", jpeg("DSC_0100"), compresso=False)
    aggiungi(4, a + "DSC_0100.JPG.supplemental-metadata.json", json_foto("DSC_0100.JPG", (2023, 3, 10)))
    aggiungi(4, a + "DSC_0100.NEF", b"II*\x00\x08\x00\x00\x00" + riempitivo("DSC_0100.NEF", 900), compresso=False)
    # condivisa dal partner, scattata la notte di San Silvestro: in UTC è il 2023, a Roma già il 2024
    aggiungi(4, a + "IMG_0080.JPG", jpeg("IMG_0080"), compresso=False)
    aggiungi(4, a + "IMG_0080.JPG.supplemental-metadata.json",
             json_foto("IMG_0080.JPG", (2023, 12, 31, 23, 30),
                       googlePhotosOrigin={"fromPartnerSharing": {}}))
    # un file qualsiasi nella cartella delle foto: né foto, né video, né JSON (va in «Da controllare»)
    aggiungi(4, a + "descrizione.txt", testo("Un file di testo finto in mezzo alle foto.\n"))
    # cartella bloccata ([DA VERIFICARE] il nome che usa Takeout: qui quello inglese)
    aggiungi(4, FOTO + "Locked Folder/IMG_0090.JPG", jpeg("IMG_0090"), compresso=False)
    aggiungi(4, FOTO + "Locked Folder/IMG_0090.JPG.supplemental-metadata.json", json_foto("IMG_0090.JPG", (2022, 11, 11)))
    # Drive: nomi doppi nella stessa cartella, stesso nome in cartelle diverse, cartelle profonde.
    # Ogni file ha la sua data di modifica (per la vista Documenti/<Tipo>/<anno>).
    aggiungi(4, DRIVE + "Lavoro/Relazione.pdf", pdf("relazione-lavoro"), data=(2024, 3, 5))
    aggiungi(4, DRIVE + "Lavoro/Relazione(1).pdf", pdf("relazione-lavoro-2"), data=(2024, 3, 6))
    aggiungi(4, DRIVE + "Casa/Relazione.pdf", pdf("relazione-casa"), data=(2024, 11, 20))
    aggiungi(4, DRIVE + "Casa/Bilancio familiare.xlsx", ufficio("bilancio"), data=(2025, 1, 10))
    aggiungi(4, DRIVE + "Progetti/2021/Cliente Rossi/Bozze/Vecchie/nota.txt", testo("Nota finta.\n"), data=(2021, 5, 2))
    aggiungi(4, DRIVE + "Documento senza titolo.docx", ufficio("documento"), data=(2025, 6, 1))
    aggiungi(4, DRIVE + "Presentazione.pptx", ufficio("presentazione"), data=(2024, 9, 9))
    aggiungi(4, DRIVE + "Foto scansionate/scansione_001.png", png("scansione"), data=(2022, 2, 2))
    # passo 2 (Pianificatore): stesso nome con maiuscole diverse nella stessa cartella (solo negli zip:
    # sul disco del Mac sarebbero lo stesso file), caratteri che exFAT non accetta, copia identica in Drive,
    # la stessa foto in Google Foto e in Drive, una parola della vista «Per contesto»
    aggiungi(4, DRIVE + "Casa/relazione.PDF", pdf("relazione-casa-maiuscole"), data=(2024, 11, 21), solo_zip=True)
    aggiungi(4, DRIVE + "Lavoro/Domande: chi? cosa?.txt", testo("Domande finte.\n"), data=(2023, 4, 4), solo_zip=True)
    aggiungi(4, DRIVE + "Casa/Copia di Bilancio familiare.xlsx", ufficio("bilancio"), data=(2025, 1, 12))
    aggiungi(4, DRIVE + "Foto scansionate/IMG_0002.JPG", jpeg("IMG_0002"), data=(2022, 2, 3))
    aggiungi(4, DRIVE + "Casa/Bolletta luce marzo.pdf", pdf("bolletta"), data=(2024, 3, 30))

    # ---- parte 5: verrà troncata in mezzo alla quarta voce (le prime 3 restano recuperabili)
    a = FOTO + "Foto del 2023/"
    aggiungi(5, a + "IMG_0070.JPG", jpeg("IMG_0070"), compresso=False)
    aggiungi(5, a + "IMG_0070.JPG.supplemental-metadata.json", json_foto("IMG_0070.JPG", (2023, 6, 1)), compresso=False)
    aggiungi(5, DRIVE + "Lavoro/Preventivo.pdf", pdf("preventivo"), compresso=False, data=(2025, 2, 14))
    aggiungi(5, a + "IMG_0071.JPG", jpeg("IMG_0071"), compresso=False)
    aggiungi(5, a + "IMG_0071.JPG.supplemental-metadata.json", json_foto("IMG_0071.JPG", (2023, 6, 2)), compresso=False)
    return v


def base64_righe(dati, larghezza=76, fine="\n"):
    """Base64 a righe di `larghezza` caratteri, come lo scrivono i programmi di posta."""
    import base64
    t = base64.b64encode(dati).decode("ascii")
    return "".join(t[i:i + larghezza] + fine for i in range(0, len(t), larghezza))


def riempitivo(seme, n):
    """`n` byte sempre uguali, che non si comprimono (catena di SHA-256)."""
    fuori = b""
    blocco = seme.encode("utf-8")
    while len(fuori) < n:
        blocco = hashlib.sha256(blocco).digest()
        fuori += blocco
    return fuori[:n]


# I contenuti degli allegati della mbox finta (le prove Swift li ritrovano byte per byte).
ALLEGATO_PDF = b"%PDF-1.4\n% allegato finto\n"
FATTURA_PDF = "%PDF-1.4\n% fattura finta n° 12\n".encode("utf-8")
NOTE_TXT = "Prima riga delle note è accentata.\nSeconda riga con soft break e un uguale =.".encode("utf-8")
NOME_STRANO_TXT = b"contenuto del file con il nome strano\n"
SENZA_NOME_BIN = b"dati senza nome\x00\x01\x02"
DATI_BIN = bytes(range(256)) + bytes(range(44))
LOGO_PNG = b"\x89PNG\r\n\x1a\n" + riempitivo("logo della firma", 120)          # piccolo: non si estrae
IMMAGINE_PNG = b"\x89PNG\r\n\x1a\n" + riempitivo("immagine nel testo", 12000)  # da 10 KB in su: si estrae


def mbox():
    """Una mbox di Gmail con 8 messaggi (vedi le prove PostaTests): etichette con virgole e accenti, allegati in
    base64 e quoted-printable, multipart annidati, nomi RFC 2231 e RFC 2047, charset diversi, una riga «>From »,
    fine riga CRLF, un messaggio senza data, un allegato doppio, un nome vietato, un messaggio inoltrato, un
    allegato che non si decodifica e un messaggio rotto (l'ultimo)."""
    m = []
    m.append(
        "From 1000000000000000001@xxx Sat May 04 10:00:00 +0000 2019\n"
        "X-GM-THRID: 1000000000000000001\n"
        "X-Gmail-Labels: Posta in arrivo,Importante,Aperto\n"
        "From: Mittente di prova <mittente@example.invalid>\n"
        "To: Destinatario di prova <destinatario@example.invalid>\n"
        "Subject: Messaggio di prova 1\n"
        "Date: Sat, 4 May 2019 10:00:00 +0000\n"
        "Message-ID: <prova-1@example.invalid>\n"
        "Content-Type: text/plain; charset=UTF-8\n"
        "\n"
        "Testo del primo messaggio.\n"
        ">From questa riga è protetta (mboxrd) e non apre un messaggio nuovo.\n"
        "\n")
    m.append(
        "From 1000000000000000002@xxx Mon Feb 03 09:30:00 +0000 2020\n"
        "X-GM-THRID: 1000000000000000002\n"
        "X-Gmail-Labels: Inviata,Aperto\n"
        "From: Destinatario di prova <destinatario@example.invalid>\n"
        "To: Mittente di prova <mittente@example.invalid>\n"
        "Subject: Messaggio con allegato\n"
        "Date: Mon, 3 Feb 2020 09:30:00 +0000\n"
        "Message-ID: <prova-2@example.invalid>\n"
        "MIME-Version: 1.0\n"
        "Content-Type: multipart/mixed; boundary=\"confine-finto\"\n"
        "\n"
        "--confine-finto\n"
        "Content-Type: text/plain; charset=UTF-8\n"
        "\n"
        "Ecco l'allegato.\n"
        "--confine-finto\n"
        "Content-Type: application/pdf; name=\"allegato.pdf\"\n"
        "Content-Disposition: attachment; filename=\"allegato.pdf\"\n"
        "Content-Transfer-Encoding: base64\n"
        "\n"
        + base64_righe(ALLEGATO_PDF) +
        "--confine-finto--\n"
        "\n")
    # charset raro (ISO-8859-1) e fine riga CRLF
    m.append((
        "From 1000000000000000003@xxx Tue Mar 09 08:00:00 +0000 2021\r\n"
        "X-GM-THRID: 1000000000000000003\r\n"
        "X-Gmail-Labels: Posta in arrivo,Lavoro/Clienti,Aperto\r\n"
        "From: Mittente di prova <mittente@example.invalid>\r\n"
        "Subject: =?ISO-8859-1?Q?Citt=E0_di_prova?=\r\n"
        "Date: Tue, 9 Mar 2021 08:00:00 +0000\r\n"
        "Message-ID: <prova-3@example.invalid>\r\n"
        "Content-Type: text/plain; charset=ISO-8859-1\r\n"
        "Content-Transfer-Encoding: 8bit\r\n"
        "\r\n").encode("ascii") + "Città e perché, scritto in Latin-1.\r\n\r\n".encode("latin-1"))
    # multipart annidati (mixed > alternative), testo quoted-printable, un logo piccolo nel testo, un nome RFC 2231
    # spezzato in due pezzi, un nome RFC 2047, intestazioni in UTF-8 (base64), ISO-8859-15 e Windows-1252,
    # etichette con una virgola fra virgolette e un accento
    m.append(
        "From 1000000000000000004@xxx Thu Jun 10 15:45:00 +0000 2021\n"
        "X-GM-THRID: 1000000000000000004\n"
        "X-Gmail-Labels: \"Viaggi, 2022\",Società,Aperto\n"
        "From: =?UTF-8?B?U29jaWV0w6AgZGkgcHJvdmE=?= <societa@example.invalid>\n"
        "To: Mittente di prova <mittente@example.invalid>,\n"
        " altro@example.invalid\n"
        "Cc: =?iso-8859-15?Q?Ufficio_=A4uro?= <ufficio@example.invalid>\n"
        "Subject: =?windows-1252?Q?Preventivo_=93nuovo=94_=96_giugno?=\n"
        "Date: Thu, 10 Jun 2021 17:45:00 +0200\n"
        "Message-ID: <prova-4@example.invalid>\n"
        "MIME-Version: 1.0\n"
        "Content-Type: multipart/mixed; boundary=\"esterno\"\n"
        "\n"
        "Preambolo che i programmi di posta non mostrano.\n"
        "--esterno\n"
        "Content-Type: multipart/alternative; boundary=\"interno\"\n"
        "\n"
        "--interno\n"
        "Content-Type: text/plain; charset=UTF-8\n"
        "Content-Transfer-Encoding: quoted-printable\n"
        "\n"
        "Buongiorno, ecco il preventivo. Prezzo: 10 =E2=82=AC, riga spezzata con un a =\n"
        "capo morbido.\n"
        "--interno\n"
        "Content-Type: text/html; charset=UTF-8\n"
        "Content-Transfer-Encoding: quoted-printable\n"
        "\n"
        "<p>Buongiorno, ecco il preventivo.</p>\n"
        "--interno--\n"
        "--esterno\n"
        "Content-Type: image/png\n"
        "Content-Transfer-Encoding: base64\n"
        "Content-ID: <logo@firma>\n"
        "Content-Disposition: inline\n"
        "\n"
        + base64_righe(LOGO_PNG) +
        "--esterno\n"
        "Content-Type: application/pdf\n"
        "Content-Disposition: attachment;\n"
        " filename*0*=UTF-8''fattura%20n%C2%B0%20;\n"
        " filename*1=\"12.pdf\"\n"
        "Content-Transfer-Encoding: base64\n"
        "\n"
        + base64_righe(FATTURA_PDF) +
        "--esterno\n"
        "Content-Type: text/plain; charset=UTF-8; name=\"=?UTF-8?Q?note_=C3=A8.txt?=\"\n"
        "Content-Disposition: attachment; filename=\"=?UTF-8?Q?note_=C3=A8.txt?=\"\n"
        "Content-Transfer-Encoding: quoted-printable\n"
        "\n"
        "Prima riga delle note =C3=A8 accentata.\n"
        "Seconda riga con soft=\n"
        " break e un uguale =3D.\n"
        "--esterno--\n"
        "\n")
    # fine riga CRLF con allegati: la copia identica di allegato.pdf (base64 a righe diverse) con un altro nome,
    # un nome vietato («/», «:», «?» e un carattere di controllo, in RFC 2231), un allegato senza nome e un
    # messaggio inoltrato (message/rfc822)
    m.append((
        "From 1000000000000000005@xxx Thu Sep 01 08:00:00 +0000 2022\r\n"
        "X-GM-THRID: 1000000000000000005\r\n"
        "X-Gmail-Labels: Posta in arrivo\r\n"
        "From: Persona di prova <persona@example.invalid>\r\n"
        "To: Mittente di prova <mittente@example.invalid>\r\n"
        "Subject: Inoltro con allegati\r\n"
        "Date: Thu, 1 Sep 2022 10:00:00 +0200\r\n"
        "Message-ID: <prova-5@example.invalid>\r\n"
        "MIME-Version: 1.0\r\n"
        "Content-Type: multipart/mixed; boundary=b5\r\n"
        "\r\n"
        "--b5\r\n"
        "Content-Type: text/plain; charset=UTF-8\r\n"
        "\r\n"
        "Ti inoltro tutto.\r\n"
        "--b5\r\n"
        "Content-Type: application/pdf; name=\"copia dell'allegato.pdf\"\r\n"
        "Content-Disposition: attachment; filename=\"copia dell'allegato.pdf\"\r\n"
        "Content-Transfer-Encoding: base64\r\n"
        "\r\n"
        + base64_righe(ALLEGATO_PDF, larghezza=12, fine="\r\n") +
        "--b5\r\n"
        "Content-Type: text/plain\r\n"
        "Content-Disposition: attachment; filename*=UTF-8''..%2F..%2Ffuori%3Aprova%3F%01.txt\r\n"
        "Content-Transfer-Encoding: base64\r\n"
        "\r\n"
        + base64_righe(NOME_STRANO_TXT, fine="\r\n") +
        "--b5\r\n"
        "Content-Type: application/octet-stream\r\n"
        "Content-Disposition: attachment\r\n"
        "Content-Transfer-Encoding: base64\r\n"
        "\r\n"
        + base64_righe(SENZA_NOME_BIN, fine="\r\n") +
        "--b5\r\n"
        "Content-Type: message/rfc822\r\n"
        "Content-Disposition: attachment\r\n"
        "\r\n"
        "From: Persona di prova <persona@example.invalid>\r\n"
        "Subject: Messaggio inoltrato\r\n"
        "Date: Wed, 31 Aug 2022 10:00:00 +0200\r\n"
        "\r\n"
        "Testo del messaggio inoltrato.\r\n"
        "--b5--\r\n"
        "\r\n").encode("ascii"))
    # senza l'intestazione Date (la data viene dalla riga «From »), un oggetto in un charset sconosciuto (resta
    # com'era, con una nota), un allegato con il nome e un'immagine senza nome da 10 KB in su (si estrae)
    m.append(
        "From 1000000000000000006@xxx Fri Mar 03 07:15:00 +0000 2023\n"
        "X-GM-THRID: 1000000000000000006\n"
        "X-Gmail-Labels: Posta in arrivo\n"
        "From: Mittente di prova <mittente@example.invalid>\n"
        "Subject: =?x-sconosciuto?Q?Oggetto_strano?=\n"
        "Message-ID: <prova-6@example.invalid>\n"
        "Content-Type: multipart/mixed; boundary=b6\n"
        "\n"
        "--b6\n"
        "Content-Type: text/plain\n"
        "\n"
        "Senza data.\n"
        "--b6\n"
        "Content-Type: application/octet-stream; name=\"dati.bin\"\n"
        "Content-Transfer-Encoding: base64\n"
        "\n"
        + base64_righe(DATI_BIN) +
        "--b6\n"
        "Content-Type: image/png\n"
        "Content-Transfer-Encoding: base64\n"
        "\n"
        + base64_righe(IMMAGINE_PNG) +
        "--b6--\n"
        "\n")
    # un allegato che non si decodifica (base64 rotto) e una data che non si legge: il messaggio è illeggibile e va
    # in «Da controllare.mbox»
    m.append(
        "From 1000000000000000007@xxx Fri May 05 11:00:00 +0000 2023\n"
        "X-GM-THRID: 1000000000000000007\n"
        "X-Gmail-Labels: Posta in arrivo\n"
        "From: Mittente di prova <mittente@example.invalid>\n"
        "Subject: Allegato rotto\n"
        "Date: ieri pomeriggio\n"
        "Message-ID: <prova-7@example.invalid>\n"
        "Content-Type: multipart/mixed; boundary=b7\n"
        "\n"
        "--b7\n"
        "Content-Type: application/pdf; name=\"rotto.pdf\"\n"
        "Content-Transfer-Encoding: base64\n"
        "\n"
        "JVBERi0x@@@@\n"
        "--b7--\n"
        "\n")
    # messaggio rotto: intestazioni a metà, nessuna riga vuota, nessun corpo
    m.append(
        "From 1000000000000000008@xxx Wed Nov 15 12:00:00 +0000 2023\n"
        "X-GM-THRID: 1000000000000000008\n"
        "X-Gmail-Labels: Spam\n"
        "From: sconosciuto@example.invalid\n"
        "Subject: Messaggio rotto\n"
        "Content-Type: text/pla")
    return b"".join(x if isinstance(x, bytes) else x.encode("utf-8") for x in m)


# ---------------------------------------------------------------- la finta copia di iCloud Foto

def riga_csv(*campi):
    fuori = []
    for c in campi:
        c = str(c)
        if any(x in c for x in ',"\n'):
            c = '"' + c.replace('"', '""') + '"'
        fuori.append(c)
    return ",".join(fuori) + "\n"


def data_apple(anno, mese, giorno):
    # formato visto negli export reali: «Saturday June 4,2022 12:11 PM GMT» (in UTC)
    d = datetime(anno, mese, giorno, 12, 11, tzinfo=timezone.utc)
    return d.strftime("%A %B ") + f"{d.day},{d.year} 12:11 PM GMT"


INTESTAZIONE_DETTAGLI = ("imgName", "fileChecksum", "favorite", "hidden", "deleted",
                         "originalCreationDate", "viewCount", "importDate")


def dettagli(righe):
    """«Photo Details.csv» con le colonne nell'ordine visto; la data è (anno, mese, giorno) o già scritta."""
    s = riga_csv(*INTESTAZIONE_DETTAGLI)
    for nome, pref, nasc, elim, data in righe:
        d = data if isinstance(data, str) else data_apple(*data)
        s += riga_csv(nome, "SommaFintaNonVerificabile" + nome.replace(".", ""), pref, nasc, elim, d, 2, d)
    return testo(s)


def dettagli_liberi(colonne, righe):
    """«Photo Details.csv» con le colonne nell'ordine dato e le date già scritte (in modi diversi)."""
    s = riga_csv(*colonne)
    for nome, pref, nasc, elim, data in righe:
        valori = {"imgName": nome, "fileChecksum": "SommaFinta" + nome.replace(".", ""), "favorite": pref,
                  "hidden": nasc, "deleted": elim, "originalCreationDate": data, "viewCount": 3,
                  "importDate": data}
        s += riga_csv(*(valori[c] for c in colonne))
    return testo(s)


AAE = testo('<?xml version="1.0" encoding="UTF-8"?>\n'
            '<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">\n'
            '<plist version="1.0"><dict>\n'
            '<key>adjustmentFormatIdentifier</key><string>com.apple.photo</string>\n'
            '<key>adjustmentFormatVersion</key><string>1.4</string>\n'
            '</dict></plist>\n')


def contenuto_icloud():
    # [DA VERIFICARE] la cartella radice negli export reali («Photos/» o «iCloud Photos/»):
    # il programma cerca «Photo Details.csv» ovunque e non si fida della radice.
    p1 = [
        ("Photos/IMG_0101.HEIC", heic("i-0101")),
        ("Photos/IMG_0101.MOV", mov("i-0101-video")),       # Live Photo
        ("Photos/IMG_0102.JPG", jpeg("i-0102")),
        ("Photos/IMG_E0102.JPG", jpeg("i-0102-modificata")),  # versione modificata
        ("Photos/IMG_0102.AAE", AAE),                         # istruzioni della modifica
        ("Photos/IMG_0103.PNG", png("i-0103")),
        ("Photos/IMG_0105.MOV", mov("i-0105-parte1")),
        ("Photos/Café, al mare.JPG", jpeg("i-cafe")),         # virgola e accento nel nome
        ("Photos/IMG_0110.JPG", jpeg("i-0104")),              # identica a IMG_0104.JPG della parte 2
        ("Photos/Photo Details.csv", dettagli([
            ("IMG_0101.HEIC", "no", "no", "no", (2021, 6, 4)),
            ("IMG_0101.MOV", "no", "no", "no", (2021, 6, 4)),
            ("IMG_0102.JPG", "no", "no", "no", (2022, 1, 2)),
            ("IMG_E0102.JPG", "no", "no", "no", (2022, 1, 2)),
            ("IMG_0103.PNG", "no", "yes", "no", (2022, 2, 3)),
            ("IMG_0105.MOV", "no", "no", "no", (2020, 7, 7)),
            # nel CSV il nome è in forma NFD (come lo scrivono i Mac); la sera tardi in UTC è già il giorno
            # dopo a Roma: 31 luglio 23:30 UTC = 1° agosto 01:30
            (unicodedata.normalize("NFD", "Café, al mare.JPG"), "no", "no", "no", "Wednesday July 31,2019 11:30 PM GMT"),
            ("IMG_0110.JPG", "no", "no", "no", (2023, 3, 3)),
        ])),
        ("Albums/Vacanze.csv", testo("imgName\nIMG_0101.HEIC\nIMG_0102.JPG\n")),
    ]
    p2 = [
        ("Photos/IMG_0104.JPG", jpeg("i-0104")),
        ("Photos/IMG_0105.MOV", mov("i-0105-parte2")),  # stesso nome della parte 1, video diverso
        ("Photos/IMG_0106.HEIC", heic("i-0106")),
        ("Photos/IMG_0107.JPG", jpeg("i-0107")),         # senza riga nel CSV
        ("Photos/IMG_0109.JPG", jpeg("i-0109")),         # data che non si capisce
        ("Photos/IMG_20180505_101010.JPG", jpeg("i-20180505")),  # senza riga, data nel nome
        # le colonne in un altro ordine e le date scritte in modi diversi [DA VERIFICARE]: il programma legge
        # le colonne per nome e scarta le date che non capisce
        ("Photos/Photo Details.csv", dettagli_liberi(
            ("originalCreationDate", "imgName", "importDate", "favorite", "viewCount", "hidden", "fileChecksum", "deleted"),
            [
                ("IMG_0104.JPG", "yes", "no", "no", "2023-03-03T12:11:00Z"),
                ("IMG_0105.MOV", "no", "no", "no", "May 5, 2025 12:11 PM UTC"),
                ("IMG_0106.HEIC", "no", "no", "yes", "Thursday April 4,2024 12:11 PM GMT"),
                ("IMG_0108.JPG", "no", "no", "no", "Friday April 5,2024 12:11 PM GMT"),  # riga senza file
                ("IMG_0109.JPG", "no", "no", "no", "il giorno di Pasqua"),
            ])),
        ("Albums/Preferite.csv", testo("Images\nIMG_0104.JPG\n")),
        ("Memories/Estate 2022.csv", testo("imageName\nIMG_0101.HEIC\n")),
    ]
    p3 = [
        ("Photos/IMG_0111.HEIC", heic("i-0111")),        # Live Photo a cavallo di capodanno (a Roma)
        ("Photos/IMG_0111.MOV", mov("i-0111-video")),
        ("Photos/IMG_0111.AAE", AAE),
        ("Photos/IMG_0112.JPG", jpeg("i-0112")),         # nascosta: anche il suo video va con lei
        ("Photos/IMG_0112.MOV", mov("i-0112-video")),
        ("Photos/IMG_0113.JPG", jpeg("i-0113")),         # stesso nome, date lontane: non è lo stesso scatto
        ("Photos/IMG_0113.MOV", mov("i-0113-video")),
        ("Recently Deleted/IMG_0120.JPG", jpeg("i-0120")),  # [DA VERIFICARE] la cartella (una sola fonte)
        ("Photos/Photo Details.csv", testo(
            riga_csv(*INTESTAZIONE_DETTAGLI)
            + riga_csv("IMG_0111.HEIC", "x1", "no", "no", "no", "Saturday December 31,2022 11:00 PM GMT", 1,
                       "Saturday December 31,2022 11:00 PM GMT")
            + riga_csv("IMG_0111.MOV", "x2", "no", "no", "no", "Saturday December 31,2022 10:59 PM GMT", 1,
                       "Saturday December 31,2022 10:59 PM GMT")
            + riga_csv("IMG_0112.JPG", "x3", "no", "yes", "no", data_apple(2022, 8, 8), 1, data_apple(2022, 8, 8))
            + riga_csv("IMG_0112.MOV", "x4", "no", "no", "no", data_apple(2022, 8, 8), 1, data_apple(2022, 8, 8))
            + riga_csv("IMG_0113.JPG", "x5", "no", "no", "no", data_apple(2016, 1, 1), 1, data_apple(2016, 1, 1))
            + riga_csv("IMG_0113.MOV", "x6", "no", "no", "no", data_apple(2022, 9, 9), 1, data_apple(2022, 9, 9))
            + "IMG_0199.JPG,riga storta\n")),
        ("Albums/Città d'arte.csv", testo("imgName\nIMG_0105.MOV\nIMG_0111.HEIC\nIMG_0104.JPG\nIMG_0199.JPG\nIMG_0112.JPG\n")),
    ]
    return [p1, p2, p3]


def contenuto_icloudpd():
    """Una cartella scaricata con icloudpd: AAAA/MM/GG, il video delle Live Photo con «_HEVC», il .xmp accanto,
    i file non più su iCloud in .icloudpd-pruned (ricerca § A4). [DA VERIFICARE] su una cartella vera."""
    return [
        ("2021/06/04/IMG_2001.HEIC", heic("p-2001")),
        ("2021/06/04/IMG_2001_HEVC.MOV", mov("p-2001-video")),
        ("2021/06/04/IMG_2001.HEIC.xmp", testo('<?xpacket begin="" id="W5M0MpCehiHzreSzNTczkc9d"?>\n'
                                                '<x:xmpmeta xmlns:x="adobe:ns:meta/"></x:xmpmeta>\n')),
        ("2022/01/02/IMG_2002.JPG", jpeg("p-2002")),
        ("2022/01/02/IMG_2002.MOV", mov("p-2002-video")),
        ("2023/12/31/IMG_2003.JPG", jpeg("p-2003")),
        ("2020/02/29/IMG_2005.JPG", jpeg("p-2003")),   # identica a IMG_2003.JPG
        (".icloudpd-pruned/IMG_2004.JPG", jpeg("p-2004")),
    ]


# ---------------------------------------------------------------- scrittura

def scrivi_zip(percorso, voci):
    """voci: lista di (nome, dati, compresso, cartella) o (nome, dati, compresso, cartella, data)."""
    with zipfile.ZipFile(percorso, "w") as zf:
        for voce in voci:
            nome, dati, compresso, cartella = voce[:4]
            data = voce[4] if len(voce) > 4 and voce[4] else None
            zi = zipfile.ZipInfo(nome, date_time=(data + (12, 0, 0)) if data else DATA_ZIP)
            if cartella:
                zi.external_attr = (0o40755 << 16) | 0x10
                zi.compress_type = zipfile.ZIP_STORED
            else:
                zi.external_attr = 0o644 << 16
                zi.compress_type = zipfile.ZIP_DEFLATED if compresso else zipfile.ZIP_STORED
            zf.writestr(zi, dati)


def tronca(percorso, nome_voce, quanti_byte_dopo=10):
    """Taglia lo zip in mezzo all'intestazione della voce indicata: le voci prima restano intere."""
    with zipfile.ZipFile(percorso) as zf:
        offset = zf.getinfo(nome_voce).header_offset
    os.truncate(percorso, offset + quanti_byte_dopo)


def scrivi_file(radice, relativo, dati, data=None):
    p = os.path.join(radice, *relativo.split("/"))
    os.makedirs(os.path.dirname(p), exist_ok=True)
    with open(p, "wb") as f:
        f.write(dati)
    # data di modifica fissa (mezzogiorno UTC: lo stesso giorno in ogni fuso orario d'Europa)
    a, m, g = data if data else DATA_ZIP[:3]
    t = datetime(a, m, g, 12, 0, tzinfo=timezone.utc).timestamp()
    os.utime(p, (t, t))


def principale(argv):
    if len(argv) != 2 or argv[1] in ("-h", "--help", "aiuto"):
        print(__doc__.strip())
        return 0 if len(argv) == 2 else 2
    uscita = os.path.abspath(argv[1])
    if os.path.exists(uscita) and os.listdir(uscita):
        print(f"La cartella {uscita} non è vuota: scegline una nuova o vuota.", file=sys.stderr)
        return 1
    os.makedirs(uscita, exist_ok=True)

    # --- Takeout a zip spezzati
    voci = contenuto_takeout()
    cartella_takeout = os.path.join(uscita, "takeout")
    os.makedirs(cartella_takeout)
    for parte in (1, 2, 4, 5):  # la 3 manca apposta
        nome = f"{PREFISSO_TAKEOUT}-{parte:03d}.zip"
        scrivi_zip(os.path.join(cartella_takeout, nome),
                   [(x.percorso, x.dati, x.compresso, x.cartella, x.data) for x in voci if x.parte == parte])
    tronca(os.path.join(cartella_takeout, f"{PREFISSO_TAKEOUT}-005.zip"), FOTO + "Foto del 2023/IMG_0071.JPG")

    # --- lo stesso Takeout già estratto (solo le parti sane)
    cartella_estratto = os.path.join(uscita, "takeout-estratto")
    for x in voci:
        if x.parte in (1, 2, 4) and not x.cartella and not x.solo_zip:
            scrivi_file(cartella_estratto, x.percorso, x.dati, x.data)

    # --- iCloud Foto
    cartella_icloud = os.path.join(uscita, "icloud")
    os.makedirs(cartella_icloud)
    parti = contenuto_icloud()
    for i, contenuto in enumerate(parti, start=1):
        nome = f"iCloud Photos Part {i} of {len(parti)}.zip"
        scrivi_zip(os.path.join(cartella_icloud, nome),
                   [(n, d, not n.endswith((".JPG", ".HEIC", ".MOV", ".PNG")), False) for n, d in contenuto])

    # --- la stessa copia di iCloud con gli zip già aperti (una cartella per parte)
    cartella_icloud_estratto = os.path.join(uscita, "icloud-estratto")
    for i, contenuto in enumerate(parti, start=1):
        for n, d in contenuto:
            scrivi_file(cartella_icloud_estratto, f"iCloud Photos Part {i} of {len(parti)}/{n}", d)

    # --- una cartella scaricata con icloudpd
    cartella_icloudpd = os.path.join(uscita, "icloudpd")
    for n, d in contenuto_icloudpd():
        scrivi_file(cartella_icloudpd, n, d)

    print(f"Archivio finto creato in {uscita}")
    for sotto in ("takeout", "takeout-estratto", "icloud", "icloud-estratto", "icloudpd"):
        n = sum(len(f) for _, _, f in os.walk(os.path.join(uscita, sotto)))
        print(f"  {sotto}/: {n} file")
    return 0


if __name__ == "__main__":
    sys.exit(principale(sys.argv))
