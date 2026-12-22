# Riordino Backup: prova da riga di comando il riconoscimento dei casi meno ordinati (cartelle di foto qualsiasi,
# zip di iCloud.com, Google Foto senza «Takeout», zip dell'utente in Drive, parti interrotte, libreria di Foto
# accanto ad altre foto, tipo scelto dall'utente). Ogni caso crea il suo backup FINTO in una cartella temporanea.
#
#   python3 -I prove/prova-riconoscimento.py PERCORSO/DI/riordino
#
# Di ogni caso controlla analisi e anteprima (e in tre casi copia nuova e annullamento), e che il backup non cambi
# nemmeno di un byte. Usa il solo Python standard. La cartella temporanea si toglie alla fine se tutto è andato bene.
import hashlib
import json
import os
import shutil
import struct
import subprocess
import sys
import tempfile
import traceback
import unicodedata
import zipfile
from datetime import datetime, timezone

riordino = sys.argv[1]
lavoro = tempfile.mkdtemp(prefix="prova-riconoscimento-")
FUSO = "Europe/Rome"
DATA_ZIP = (2026, 12, 1, 10, 15, 0)


def nfc(testo):
    return unicodedata.normalize("NFC", testo)


def sha_byte(dati):
    return hashlib.sha256(dati).hexdigest()


def sha(percorso):
    with open(percorso, "rb") as f:
        return sha_byte(f.read())


def esegui(atteso, *argomenti):
    """Lancia riordino con --json; il codice di uscita deve essere quello atteso. Restituisce il JSON se il codice
    è 0 (altrimenti il testo così com'è)."""
    r = subprocess.run([riordino, *argomenti, "--json"], capture_output=True, text=True)
    if r.returncode != atteso:
        print(r.stdout, r.stderr, sep="\n")
        raise RuntimeError("riordino %s: atteso %d, avuto %d" % (" ".join(argomenti), atteso, r.returncode))
    return json.loads(r.stdout) if atteso == 0 else r.stdout


def impronta(base):
    """Tutto quello che c'è sotto base: percorso → dimensione, data di modifica e contenuto."""
    r = {}
    for radice, cartelle, file in os.walk(base):
        for nome in cartelle:
            r[os.path.relpath(os.path.join(radice, nome), base)] = "cartella"
        for nome in file:
            p = os.path.join(radice, nome)
            st = os.lstat(p)
            r[os.path.relpath(p, base)] = (st.st_size, st.st_mtime_ns, sha(p))
    return r


# backup finti ----------------------------------------------------------------------------------------------------

def scrivi(base, relativo, dati):
    p = os.path.join(base, relativo)
    os.makedirs(os.path.dirname(p), exist_ok=True)
    with open(p, "wb") as f:
        f.write(dati)


def scrivi_zip(percorso, voci):
    """Uno zip senza compressione, così si sa dove finisce ogni file."""
    os.makedirs(os.path.dirname(percorso), exist_ok=True)
    with zipfile.ZipFile(percorso, "w") as z:
        for nome, dati in voci:
            z.writestr(zipfile.ZipInfo(nome, DATA_ZIP), dati)


def foto(seme):
    """Byte qualunque, diversi per ogni seme (senza EXIF): due «foto» uguali sarebbero doppioni."""
    return hashlib.sha256(seme.encode("utf-8")).digest() * 40


def jpeg_con_exif(quando):
    """Il più piccolo JPEG con un EXIF: IFD0 → IFD Exif → DateTimeOriginal («AAAA:MM:GG HH:MM:SS»)."""
    testo = quando.encode("ascii") + b"\0"
    tiff = b"II" + struct.pack("<HI", 42, 8)
    tiff += struct.pack("<HHHIII", 1, 0x8769, 4, 1, 26, 0)              # in 8: il puntatore all'IFD Exif (in 26)
    tiff += struct.pack("<HHHIII", 1, 0x9003, 2, len(testo), 44, 0)     # in 26: DateTimeOriginal, testo in 44
    tiff += testo
    app1 = b"Exif\0\0" + tiff
    return b"\xff\xd8\xff\xe1" + struct.pack(">H", len(app1) + 2) + app1 + b"\xff\xd9"


def istante(anno, mese, giorno):
    return int(datetime(anno, mese, giorno, 10, 0, tzinfo=timezone.utc).timestamp())


def json_foto(titolo, anno, mese, giorno):
    d = {"title": titolo, "imageViews": "1", "photoTakenTime": {"timestamp": str(istante(anno, mese, giorno))}}
    return json.dumps(d, indent=2).encode("utf-8")


def mbox():
    """Due messaggi con le intestazioni di Gmail."""
    r = ""
    for n, quando in ((1, "Sat May 04 10:00:00 +0000 2019"), (2, "Mon Feb 03 09:30:00 +0000 2020")):
        r += ("From %d@xxx %s\n" % (1000000000000000000 + n, quando)
              + "X-GM-THRID: %d\n" % (1000000000000000000 + n)
              + "X-Gmail-Labels: Posta in arrivo,Aperto\n"
              + "From: Prova <prova@example.com>\n"
              + "Subject: messaggio finto %d\n" % n
              + "\n"
              + "Testo finto.\n\n")
    return r.encode("utf-8")


# controlli comuni ------------------------------------------------------------------------------------------------

def analizza(cartella, tipo, forma=None):
    a = esegui(0, "analizza", cartella)
    r = a["riconoscimento"]
    assert r["tipo"] == tipo, "%s: tipo %s invece di %s" % (cartella, r["tipo"], tipo)
    if forma:
        assert r.get("formaICloud") == forma, "%s: forma %s invece di %s" % (cartella, r.get("formaICloud"), forma)
    return a


def anteprima(cartella, *opzioni):
    p = esegui(0, "anteprima", cartella, "--fuso", FUSO, *opzioni)
    c = p["conti"]
    assert p["pronto"] is True and p["soloLettura"] is True, p["spiegazione"]
    assert c["tornano"] is True, cartella + ": i conti del piano non tornano"
    assert len(p["file"]) == c["nelBackup"]["file"], (cartella, len(p["file"]), c["nelBackup"])
    senza = [v["da"] for v in p["file"] if not v.get("a") and v["destino"] != "doppione"]
    assert not senza, "%s: file senza un posto: %s" % (cartella, senza)
    return p


def destini(piano):
    """«da» → «a» (None per i doppioni)."""
    return {nfc(v["da"]): v.get("a") and nfc(v["a"]) for v in piano["file"]}


def controlla_destini(piano, attesi):
    d = destini(piano)
    assert set(d) == set(attesi), "file del piano diversi da quelli attesi: %s" % sorted(set(d) ^ set(attesi))
    for da, a in attesi.items():
        assert d[da] == a, "%s: va in «%s» invece che in «%s»" % (da, d[da], a)


def viste_album(piano):
    return {nfc(v["a"]) for v in piano["viste"] if v["tipo"] == "album"}


def copia_e_annulla(nome, cartella, originali):
    """Copia nuova: ogni file è identico al suo originale (`originali`: «da» → SHA-256) e in più ci sono solo le
    viste, la posta estratta, Viste.html e RAPPORTO.html. Poi l'annullamento lascia solo .riordino."""
    dest = os.path.join(lavoro, "copia-" + nome)
    r = esegui(0, "copia", cartella, "--destinazione", dest, "--fuso", FUSO)
    assert r["stato"] == "completa" and r["codice"] == 0, r["spiegazione"]
    assert r["conti"]["tornano"] is True, "i conti della copia non tornano"
    with open(os.path.join(dest, ".riordino", "piano.json"), encoding="utf-8") as f:
        piano = json.load(f)
    attesi = set()
    for v in piano["file"]:
        if not v.get("a"):
            continue
        scritto = os.path.join(dest, v["a"])
        assert os.path.isfile(scritto), "manca nella copia: " + v["a"]
        assert sha(scritto) == originali[nfc(v["da"])], "diverso dall'originale: " + v["a"]
        attesi.add(nfc(v["a"]))
    viste = {nfc(v["a"]) for v in piano["viste"]}
    di_servizio = {"Viste.html", "RAPPORTO.html"}
    assert os.path.isfile(os.path.join(dest, "RAPPORTO.html")), "manca RAPPORTO.html"
    for radice, cartelle, file in os.walk(dest):
        if radice == dest and ".riordino" in cartelle:
            cartelle.remove(".riordino")
        for f in file:
            relativo = nfc(os.path.relpath(os.path.join(radice, f), dest))
            assert relativo in attesi or relativo in viste or relativo in di_servizio or relativo.startswith("Posta/"), \
                "file in più nella copia: " + relativo
    r = esegui(0, "annulla", "--destinazione", dest, "--si")
    assert r["stato"] == "completo", r["spiegazione"]
    assert os.listdir(dest) == [".riordino"], "dopo l'annullamento restano: %s" % os.listdir(dest)


def originali_sciolti(cartella):
    return {nfc(k): v[2] for k, v in impronta(cartella).items() if v != "cartella"}


def intatto(cartella, prima):
    assert impronta(cartella) == prima, "il backup è cambiato: " + cartella


# i casi ----------------------------------------------------------------------------------------------------------

def caso_cartella_di_foto():
    b = os.path.join(lavoro, "cartella-di-foto")
    file = {
        "Vacanze/Sardegna/IMG_20190714_101112.jpg": "Foto/2019/2019-07/IMG_20190714_101112.jpg",
        "Scansioni/2018/nonna.jpg": "Foto/2018/Senza mese/nonna.jpg",              # si sa solo l'anno
        "2019-08-15 Ferragosto/pranzo.jpg": "Foto/2019/2019-08/pranzo.jpg",        # il giorno della cartella
        "DCIM/100APPLE/IMG_0001.JPG": "Foto/Senza data/IMG_0001.JPG",
        "note.txt": "Da controllare/note.txt",
        "Vacanze/spese.csv": "Da controllare/Vacanze/spese.csv",
    }
    for relativo in file:
        scrivi(b, relativo, foto(relativo))
    prima = impronta(b)
    analizza(b, "icloud-foto", "cartella-di-foto")
    p = anteprima(b)
    controlla_destini(p, file)
    album = {
        "Foto/Album/Vacanze – Sardegna/IMG_20190714_101112.jpg",
        "Foto/Album/Scansioni/nonna.jpg",
        "Foto/Album/2019-08-15 Ferragosto/pranzo.jpg",
    }
    assert viste_album(p) == album, "viste degli album: %s" % sorted(viste_album(p))
    copia_e_annulla("cartella-di-foto", b, originali_sciolti(b))
    intatto(b, prima)
    print("Cartella di foto ok: date dal nome e dalle cartelle, album dalle cartelle, copia e annullamento.")


def caso_data_dentro_il_file():
    b = os.path.join(lavoro, "exif")
    scrivi(b, "DCIM/100APPLE/IMG_0002.JPG", jpeg_con_exif("2017:03:05 10:20:30"))
    prima = impronta(b)
    analizza(b, "icloud-foto", "cartella-di-foto")
    p = anteprima(b)
    controlla_destini(p, {"DCIM/100APPLE/IMG_0002.JPG": "Foto/2017/2017-03/IMG_0002.JPG"})
    data = p["file"][0]["data"]
    assert data["giorno"] == "2017-03-05" and data["fonte"] == "dentro-il-file", data
    assert not viste_album(p), "DCIM non è un album: %s" % viste_album(p)
    intatto(b, prima)
    print("Data EXIF dentro il file ok.")


def caso_poche_foto():
    b = os.path.join(lavoro, "poche-foto")
    nomi = ["a.jpg", "b.mov"] + ["documento%d.txt" % i for i in range(1, 6)]
    for nome in nomi:
        scrivi(b, nome, foto(nome))
    prima = impronta(b)
    analisi = esegui(3, "analizza", b)
    assert json.loads(analisi)["riconoscimento"]["tipo"] == "sconosciuto", analisi
    esegui(3, "anteprima", b)
    p = anteprima(b, "--tipo", "icloud")
    r = p["riconoscimento"]
    assert r["tipo"] == "icloud-foto" and r.get("formaICloud") == "cartella-di-foto", r
    intatto(b, prima)
    print("Poche foto ok: non riconosciuta (3), pianificata se il tipo lo sceglie l'utente.")


def caso_icloud_com():
    b = os.path.join(lavoro, "icloud-com")
    primo, secondo = "iCloud Photos.zip", "iCloud Photos (1).zip"
    scrivi_zip(os.path.join(b, primo), [
        ("iCloud Photos/IMG_0001.JPG", foto("primo")),
        ("iCloud Photos/IMG_20200102_030405.jpg", foto("gennaio")),
    ])
    scrivi_zip(os.path.join(b, secondo), [
        ("iCloud Photos/IMG_0001.JPG", foto("secondo")),
        ("iCloud Photos/IMG_20210304_050607.jpg", foto("marzo")),
    ])
    prima = impronta(b)
    analizza(b, "icloud-foto", "icloud-com")
    p = anteprima(b)
    d = destini(p)
    assert len(d) == 4, d
    assert d[primo + "!iCloud Photos/IMG_20200102_030405.jpg"] == "Foto/2020/2020-01/IMG_20200102_030405.jpg", d
    assert d[secondo + "!iCloud Photos/IMG_20210304_050607.jpg"] == "Foto/2021/2021-03/IMG_20210304_050607.jpg", d
    omonimi = [d[z + "!iCloud Photos/IMG_0001.JPG"] for z in (primo, secondo)]
    assert all(x.startswith("Foto/Senza data/") for x in omonimi) and len(set(omonimi)) == 2, omonimi
    assert not viste_album(p), "nessun album per le foto di iCloud.com: %s" % viste_album(p)
    intatto(b, prima)
    print("Zip di iCloud.com ok: riconosciuti, nessun album.")


def caso_google_senza_takeout():
    base = os.path.join(lavoro, "senza-takeout")
    google = os.path.join(base, "Google Foto")
    anno = os.path.join(google, "Foto del 2019")
    scrivi(anno, "a.jpg", foto("a"))
    scrivi(anno, "a.jpg.supplemental-metadata.json", json_foto("a.jpg", 2019, 6, 15))
    scrivi(google, "Vacanze/b.jpg", foto("b"))
    scrivi(google, "Vacanze/b.jpg.supplemental-metadata.json", json_foto("b.jpg", 2020, 5, 20))
    casella = "Posta/Tutta la posta.mbox"
    scrivi(base, casella, mbox())
    prima = impronta(base)

    # la cartella con tutto, la sola «Google Foto», la sola cartella di un anno
    for cartella, davanti, album in ((base, "Google Foto/Foto del 2019/", True), (google, "Foto del 2019/", True),
                                     (anno, "", False)):
        analizza(cartella, "google-takeout")
        p = anteprima(cartella)
        d = destini(p)
        assert d[davanti + "a.jpg"] == "Foto/2019/2019-06/a.jpg", d
        if album:
            b = davanti.replace("Foto del 2019/", "Vacanze/") + "b.jpg"
            assert d[b] == "Foto/2020/2020-05/b.jpg", d
            assert viste_album(p) == {"Foto/Album/Vacanze/b.jpg"}, viste_album(p)
        else:
            assert not viste_album(p), viste_album(p)
        if cartella == base:
            assert d[casella].startswith("Posta/"), "la casella va in «%s»" % d[casella]
    copia_e_annulla("senza-takeout", base, originali_sciolti(base))
    intatto(base, prima)
    print("Google Foto senza «Takeout» ok: tre cartelle scelte, date dal JSON, album, posta, copia e annullamento.")


def caso_zip_in_drive():
    b = os.path.join(lavoro, "zip-in-drive")
    anno = "Takeout/Google Foto/Foto del 2019/"
    scrivi(b, anno + "a.jpg", foto("a"))
    scrivi(b, anno + "a.jpg.supplemental-metadata.json", json_foto("a.jpg", 2019, 6, 15))
    archivio = "Takeout/Drive/Lavoro/archivio.zip"
    scrivi_zip(os.path.join(b, archivio), [("relazione.txt", b"relazione finta"), ("immagine.jpg", foto("dentro"))])
    prima = impronta(b)
    a = analizza(b, "google-takeout")
    assert a["archivi"] == [], "lo zip dell'utente è stato aperto: %s" % a["archivi"]
    p = anteprima(b)
    d = destini(p)
    assert len(d) == 3, d
    assert d[archivio] == "Drive/Lavoro/archivio.zip", d
    copia_e_annulla("zip-in-drive", b, originali_sciolti(b))
    intatto(b, prima)
    print("Zip dell'utente in Drive ok: resta un file solo, identico nella copia.")


def caso_parte_interrotta():
    b = os.path.join(lavoro, "parte-interrotta")
    anno = "Takeout/Google Foto/Foto del 2019/"

    def voci(nomi):
        r = []
        for n in nomi:
            r.append((anno + n, foto(n) * 2))
            r.append((anno + n + ".supplemental-metadata.json", json_foto(n, 2019, 6, 15)))
        return r

    prima_parte = "takeout-20260101T000000Z-4-001.zip"
    seconda = "takeout-20260101T000000Z-4-002"
    finta = "takeout-20260101T000000Z-4-003"
    nella_prima = voci(["a.jpg", "b.jpg"])
    scrivi_zip(os.path.join(b, prima_parte), nella_prima)
    scrivi_zip(os.path.join(b, seconda), voci(["c.jpg", "d.jpg", "e.jpg", "f.jpg"]))
    # tagliata a metà: restano interi i file che finiscono prima del taglio
    percorso = os.path.join(b, seconda)
    taglio = os.path.getsize(percorso) // 2
    with zipfile.ZipFile(percorso) as z:
        interi = [i.filename for i in z.infolist()
                  if i.header_offset + 30 + len(i.filename.encode("utf-8")) + len(i.extra) + i.compress_size <= taglio]
    with open(percorso, "r+b") as f:
        f.truncate(taglio)
    assert 0 < len(interi) < 8, interi
    scrivi(b, finta, b"non sono uno zip\n")
    prima = impronta(b)

    a = analizza(b, "google-takeout")
    stati = {s["nome"]: s["stato"] for s in a["archivi"]}
    assert stati == {prima_parte: "integro", seconda: "troncato"}, stati
    recuperati = [s["vociRecuperate"] for s in a["archivi"] if s["nome"] == seconda]
    assert recuperati == [len(interi)], (recuperati, len(interi))
    parti = [s["trovate"] for s in a["parti"] if s["tipo"] == "takeout"]
    assert parti == [[1, 2]], a["parti"]
    d = destini(anteprima(b))
    attesi = {prima_parte + "!" + n for n, _ in nella_prima} | {seconda + "!" + n for n in interi} | {finta}
    assert set(d) == attesi, sorted(set(d) ^ attesi)
    assert d[finta], "il file che non è uno zip non ha un posto"
    intatto(b, prima)
    print("Parte interrotta ok: troncata, parti 1 e 2, %d file interi recuperati; il finto zip resta un file." % len(interi))


def caso_libreria_accanto_alle_foto():
    b = os.path.join(lavoro, "libreria-e-foto")
    scrivi(b, "Gita/IMG_20190714_101112.jpg", foto("gita"))
    scrivi(b, "Foto.photoslibrary/database/Photos.sqlite", b"finta")
    scrivi(b, "Foto.photoslibrary/originals/A/IMG_9999.JPG", foto("nella libreria"))
    prima = impronta(b)
    analizza(b, "icloud-foto", "cartella-di-foto")
    p = anteprima(b)
    controlla_destini(p, {"Gita/IMG_20190714_101112.jpg": "Foto/2019/2019-07/IMG_20190714_101112.jpg"})
    codici = [x["codice"] for x in p["problemi"]]
    assert "libreria-foto-accanto" in codici, "manca l'avviso della libreria: %s" % codici
    intatto(b, prima)

    sola = os.path.join(lavoro, "sola-libreria")
    scrivi(sola, "Foto.photoslibrary/database/Photos.sqlite", b"finta")
    prima = impronta(sola)
    analizza(sola, "icloud-foto", "libreria-foto")
    esegui(3, "anteprima", sola)
    intatto(sola, prima)
    print("Libreria di Foto ok: accanto alle foto si avvisa e non si tocca; da sola esce con 3.")


def caso_tipo_scelto_su_cartella_mista():
    b = os.path.join(lavoro, "mista")
    anno = "Takeout/Google Foto/Foto del 2019/"
    scrivi(b, anno + "a.jpg", foto("a"))
    scrivi(b, anno + "a.jpg.supplemental-metadata.json", json_foto("a.jpg", 2019, 6, 15))
    apple = "iCloud Photos Part 1 of 1.zip"
    elenco = ("imgName,fileChecksum,favorite,hidden,deleted,originalCreationDate,viewCount,importDate\n"
              'IMG_0501.JPG,finto,no,no,no,"Saturday June 4,2022 12:11 PM GMT",1,"Saturday June 4,2022 12:11 PM GMT"\n')
    scrivi_zip(os.path.join(b, apple), [("Photos/IMG_0501.JPG", foto("apple")),
                                        ("Photos/Photo Details.csv", elenco.encode("utf-8"))])
    prima = impronta(b)
    esegui(2, "anteprima", b)
    p = anteprima(b, "--tipo", "google")
    assert p["riconoscimento"]["tipo"] == "google-takeout", p["riconoscimento"]
    d = destini(p)
    assert d[anno + "a.jpg"] == "Foto/2019/2019-06/a.jpg", d
    di_apple = {k: v for k, v in d.items() if k.startswith(apple + "!")}
    assert len(di_apple) == 2 and all(v and v.startswith("Da controllare/") for v in di_apple.values()), di_apple
    intatto(b, prima)
    print("Cartella mista ok: senza scelta esce con 2; con «google» i file di Apple vanno in «Da controllare».")



# tutti i casi, anche se uno non torna: un giro solo dice tutto quello che non va
sbagliati = 0
for caso in (caso_cartella_di_foto, caso_data_dentro_il_file, caso_poche_foto, caso_icloud_com,
             caso_google_senza_takeout, caso_zip_in_drive, caso_parte_interrotta,
             caso_libreria_accanto_alle_foto, caso_tipo_scelto_su_cartella_mista):
    try:
        caso()
    except Exception:
        sbagliati += 1
        print("NON TORNA: %s" % caso.__name__, flush=True)
        traceback.print_exc()
shutil.rmtree(lavoro)
if sbagliati:
    sys.exit("%d casi su 9 non tornano" % sbagliati)
