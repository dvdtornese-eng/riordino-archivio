# Riordino Backup, passo 8: prova da riga di comando le copie di iCloud Foto dell'archivio FINTO creato da
# crea-archivio-finto.py (cartelle «icloud», «icloud-estratto», «icloudpd»). Lo usano le prove della CI, su Linux
# e sul Mac (--mac: le viste degli album diventano cloni su APFS e i file si spostano con RENAME_EXCL).
#
#   python3 -I prove/prova-icloud.py ARCHIVIO_FINTO PERCORSO/DI/riordino [--mac]
#
# Controlla, con il solo Python standard (e i suoi moduli zipfile e hashlib, indipendenti dal programma):
#   1. analisi e anteprima riconoscono le tre forme, il piano è pronto, i conti tornano, ogni file ha un destino,
#      lo stesso backup dà lo stesso piano, zip ed estratto danno gli stessi destini; la libreria di Foto (3);
#   2. copia nuova: ogni file scritto è identico al suo originale nello zip, nient'altro nel risultato (più
#      Viste.html, e sul Mac i cloni delle viste); interrotta e ripresa = intera; zip, estratto e copia uguali;
#      l'annullamento lascia solo .riordino;
#   3. sul posto: senza consenso nulla cambia; con RIORDINA gli zip si tolgono e il risultato è quello della copia;
#      l'annullamento rimette ogni file degli zip in «iCloud ripristinato/<parte>/<percorso>», identico; i file
#      sciolti si spostano (stesso numero di file) e con l'annullamento il backup torna identico;
#   4. l'archivio finto non cambia mai, nemmeno di un byte.
# In più «RAPPORTO.html» (con controlla-rapporto.py): c'è dopo la copia e il riordino sul posto, riporta
# l'accettazione dopo «accetta» e non c'è più dopo l'annullamento.
# Lavora in una cartella temporanea, che toglie alla fine se tutto è andato bene.
import collections
import hashlib
import json
import os
import shutil
import subprocess
import sys
import tempfile
import unicodedata
import zipfile

archivio, riordino = sys.argv[1], sys.argv[2]
mac = "--mac" in sys.argv[3:]
lavoro = tempfile.mkdtemp(prefix="prova-icloud-")
FUSO = "Europe/Rome"
PARTI = ["iCloud Photos Part %d of 3" % i for i in (1, 2, 3)]
ZIP = [p + ".zip" for p in PARTI]


def nfc(testo):
    return unicodedata.normalize("NFC", testo)


def sha(percorso):
    h = hashlib.sha256()
    with open(percorso, "rb") as f:
        for pezzo in iter(lambda: f.read(1 << 20), b""):
            h.update(pezzo)
    return h.hexdigest()


def esegui(atteso, *argomenti, risposta_json=True):
    """Lancia riordino; il codice di uscita deve essere quello atteso. Restituisce il JSON se il codice è 0
    (altrimenti il testo così com'è)."""
    comando = [riordino, *argomenti] + (["--json"] if risposta_json else [])
    r = subprocess.run(comando, capture_output=True, text=True)
    if r.returncode != atteso:
        print(r.stdout, r.stderr, sep="\n")
        raise SystemExit("riordino %s: atteso %d, avuto %d" % (" ".join(argomenti), atteso, r.returncode))
    return json.loads(r.stdout) if risposta_json and atteso == 0 else r.stdout


def impronta(base, fuori=None, numeri=False):
    """Tutto quello che c'è sotto base (tranne la cartella `fuori` in cima): percorso → tipo, dimensione, data,
    contenuto e, se chiesto, il numero del file (lo stesso numero dice: lo stesso file, spostato e non copiato)."""
    r = {}
    for radice, cartelle, file in os.walk(base):
        if fuori and radice == base and fuori in cartelle:
            cartelle.remove(fuori)
        for nome in cartelle:
            r[nfc(os.path.relpath(os.path.join(radice, nome), base))] = "cartella"
        for nome in file:
            p = os.path.join(radice, nome)
            st = os.lstat(p)
            r[nfc(os.path.relpath(p, base))] = (st.st_size, st.st_mtime_ns, st.st_ino if numeri else 0, sha(p))
    return r


def controlla_rapporto(dest, *accettato):
    """«RAPPORTO.html» del risultato, controllato da controlla-rapporto.py (accanto a questo file)."""
    script = os.path.join(os.path.dirname(os.path.abspath(__file__)), "controlla-rapporto.py")
    subprocess.run([sys.executable, "-I", script, dest, *accettato], check=True)


def albero(dest):
    """I file del risultato fuori da .riordino, senza Viste.html (nomina la cartella) e RAPPORTO.html (racconta il
    giro): percorso → SHA-256."""
    r = {}
    for radice, cartelle, file in os.walk(dest):
        if radice == dest and ".riordino" in cartelle:
            cartelle.remove(".riordino")
        for nome in file:
            relativo = nfc(os.path.relpath(os.path.join(radice, nome), dest))
            if relativo not in ("Viste.html", "RAPPORTO.html"):
                r[relativo] = sha(os.path.join(radice, nome))
    return r


def origine(da):
    """Lo stesso testo per uno zip e per la sua cartella estratta: «Part 1 of 3.zip!x» = «Part 1 of 3/x»."""
    return nfc(da.replace(".zip!", "/"))


def contenuti_zip(cartella):
    """«nome dello zip!percorso» → SHA-256 di ogni file degli zip di iCloud, letti con zipfile."""
    r = {}
    for nome in ZIP:
        with zipfile.ZipFile(os.path.join(cartella, nome)) as z:
            for i in z.infolist():
                if not i.is_dir():
                    r[nome + "!" + nfc(i.filename)] = hashlib.sha256(z.read(i)).hexdigest()
    return r


fin_prima = impronta(archivio)

# 1. analisi e anteprima ---------------------------------------------------------------------------------------
forme = {"icloud": "privacy-apple", "icloud-estratto": "privacy-apple", "icloudpd": "icloudpd"}
piani = {}
for sotto, forma in forme.items():
    a = esegui(0, "analizza", os.path.join(archivio, sotto))
    assert a["riconoscimento"]["tipo"] == "icloud-foto", (sotto, a["riconoscimento"])
    assert a["riconoscimento"].get("formaICloud") == forma, (sotto, a["riconoscimento"])
    p = esegui(0, "anteprima", os.path.join(archivio, sotto), "--fuso", FUSO)
    c = p["conti"]
    assert p["pronto"] is True and p["soloLettura"] is True, p["spiegazione"]
    assert c["tornano"] is True, sotto + ": i conti del piano non tornano"
    assert len(p["file"]) == c["nelBackup"]["file"] == sum(v["file"] for v in c["perDestino"].values()), sotto
    assert all(v.get("a") or v["destino"] == "doppione" for v in p["file"]), sotto + ": un file senza posto"
    posti = [nfc(v["a"]).lower() for v in p["file"] if v.get("a")] + [nfc(v["a"]).lower() for v in p["viste"]]
    assert len(set(posti)) == len(posti), sotto + ": due file nello stesso posto"
    assert all(x.startswith("foto/") for x in posti), sotto + ": un file fuori da Foto/"
    assert esegui(0, "anteprima", os.path.join(archivio, sotto), "--fuso", FUSO, risposta_json=False) \
        == esegui(0, "anteprima", os.path.join(archivio, sotto), "--fuso", FUSO, risposta_json=False), \
        sotto + ": due piani diversi per lo stesso backup"
    piani[sotto] = p
    print("Piano %s ok: %d file, %d da scrivere, %d viste" % (sotto, len(p["file"]), c["daScrivere"]["file"], len(p["viste"])))

destini = {s: {origine(v["da"]): v.get("a") and nfc(v["a"]) for v in p["file"]} for s, p in piani.items()}
assert destini["icloud"] == destini["icloud-estratto"], "zip ed estratto con destini diversi"
assert sorted(v["a"] for v in piani["icloud"]["viste"]) == sorted(v["a"] for v in piani["icloud-estratto"]["viste"])
d = destini["icloud"]
attesi = {
    PARTI[0] + "/Photos/Café, al mare.JPG": "Foto/2019/2019-08/Café, al mare.JPG",   # 31 luglio 23:30 UTC
    PARTI[2] + "/Photos/IMG_0111.HEIC": "Foto/2023/2023-01/IMG_0111.HEIC",           # Live Photo a mezzanotte:
    PARTI[2] + "/Photos/IMG_0111.MOV": "Foto/2023/2023-01/IMG_0111.MOV",             # foto e video insieme
    PARTI[2] + "/Photos/IMG_0111.AAE": "Foto/.metadati/2023/2023-01/IMG_0111.AAE",
    PARTI[0] + "/Photos/IMG_0103.PNG": "Foto/Nascosti/2022/2022-02/IMG_0103.PNG",
    PARTI[1] + "/Photos/IMG_0106.HEIC": "Foto/Eliminati di recente/2024/2024-04/IMG_0106.HEIC",
    PARTI[1] + "/Photos/IMG_0104.JPG": None,                                         # doppione di IMG_0110
    PARTI[1] + "/Photos/Photo Details.csv": "Foto/.metadati/%s/Photos/Photo Details.csv" % PARTI[1],
}
for da, a in attesi.items():
    assert d[nfc(da)] == (a and nfc(a)), (da, d[nfc(da)], a)
assert destini["icloudpd"][".icloudpd-pruned/IMG_2004.JPG"] == "Foto/Non più su iCloud/Senza data/IMG_2004.JPG"
album = {nfc(v["a"]) for v in piani["icloud"]["viste"]}
assert {"Foto/Album/Vacanze/IMG_0101.MOV", "Foto/Album/Preferiti/IMG_0104.JPG", nfc("Foto/Album/Città d'arte/IMG_0111.MOV")} <= album, album
print("Destini ok: zip ed estratto uguali, Live Photo insieme, separati, doppioni, album come viste.")

# la libreria di Foto del Mac non si apre: 3, e nulla si scrive
libreria = os.path.join(lavoro, "libreria")
os.makedirs(os.path.join(libreria, "Foto.photoslibrary", "database"))
open(os.path.join(libreria, "Foto.photoslibrary", "database", "Photos.sqlite"), "wb").write(b"finta")
assert esegui(0, "analizza", libreria)["riconoscimento"]["formaICloud"] == "libreria-foto"
esegui(3, "anteprima", libreria)
esegui(3, "copia", libreria, "--destinazione", os.path.join(lavoro, "copia-libreria"))
assert not os.path.exists(os.path.join(lavoro, "copia-libreria"))
print("Libreria di Foto: codice 3, nulla scritto.")

# 2. copia nuova ----------------------------------------------------------------------------------------------
icloud = os.path.join(archivio, "icloud")
intera = os.path.join(lavoro, "copia-intera")
r = esegui(0, "copia", icloud, "--destinazione", intera, "--fuso", FUSO)
assert r["stato"] == "completa" and r["codice"] == 0, r["spiegazione"]
assert r["conti"]["tornano"] is True and not r["fileEstranei"] and not r["temporaneiRimasti"], r["conti"]
piano = json.load(open(os.path.join(intera, ".riordino", "piano.json"), encoding="utf-8"))
nei_zip = contenuti_zip(icloud)
scritti = [v for v in piano["file"] if v.get("a")]
for v in scritti:
    assert sha(os.path.join(intera, v["a"])) == nei_zip[nfc(v["da"])], v["da"]
risultato = albero(intera)
viste = {nfc(v["a"]) for v in piano["viste"]}
if mac:
    # su APFS ogni vista è un clone, uguale al file vero
    assert r["conti"]["visteClonate"] == len(piano["viste"]), r["conti"]
    for v in piano["viste"]:
        assert risultato[nfc(v["a"])] == risultato[nfc(piano["file"][v["di"] - 1]["a"])], v["a"]
    assert set(risultato) == {nfc(v["a"]) for v in scritti} | viste
else:
    assert r["conti"]["visteNellIndice"] == len(piano["viste"]), r["conti"]
    assert set(risultato) == {nfc(v["a"]) for v in scritti}, set(risultato) ^ {nfc(v["a"]) for v in scritti}
assert os.path.isfile(os.path.join(intera, "Viste.html"))
print("Copia ok: %d file scritti, ognuno identico al suo originale nello zip; %d viste%s." % (
    len(scritti), len(piano["viste"]), " (cloni)" if mac else " nell'indice"))

controlla_rapporto(intera)

ripresa = os.path.join(lavoro, "copia-ripresa")
esegui(6, "copia", icloud, "--destinazione", ripresa, "--fuso", FUSO, "--prova", "5")
r = esegui(0, "copia", icloud, "--destinazione", ripresa)
assert r["ripresa"] is True and r["giri"] == 2, (r["ripresa"], r["giri"])
assert albero(ripresa) == risultato, "copia interrotta e ripresa diversa dalla copia intera"
estratta = os.path.join(lavoro, "copia-estratta")
esegui(0, "copia", os.path.join(archivio, "icloud-estratto"), "--destinazione", estratta, "--fuso", FUSO)
assert albero(estratta) == risultato, "la cartella estratta dà un risultato diverso dagli zip"
esegui(0, "copia", os.path.join(archivio, "icloudpd"), "--destinazione", os.path.join(lavoro, "copia-icloudpd"), "--fuso", FUSO)
print("Copia interrotta e ripresa = copia intera = copia della cartella estratta.")

a = esegui(0, "accetta", "--destinazione", intera)
assert a["nelRapporto"] is True, a
controlla_rapporto(intera, a["accettato"])
assert esegui(0, "accetta", "--destinazione", intera)["accettato"] == a["accettato"], "accettare due volte cambia l'ora"
assert albero(intera) == risultato, "accettare ha cambiato i file del risultato"

prima = impronta(intera)
r = esegui(0, "annulla", "--destinazione", intera)
assert r["stato"] == "anteprima" and impronta(intera) == prima, "l'anteprima dell'annullamento ha cambiato qualcosa"
r = esegui(0, "annulla", "--destinazione", intera, "--si")
assert r["stato"] == "completo", r["spiegazione"]
assert os.listdir(intera) == [".riordino"], os.listdir(intera)
esegui(1, "accetta", "--destinazione", intera)
print("Annullamento della copia ok: resta solo .riordino, e non c'è più niente da accettare.")

# 3. sul posto ------------------------------------------------------------------------------------------------
b = os.path.join(lavoro, "sulposto-zip")
shutil.copytree(icloud, b)
dest = os.path.join(b, "Riordinato")
prima = impronta(b)
r = esegui(0, "sulposto", b, "--destinazione", dest, "--fuso", FUSO)
assert r["stato"] == "anteprima" and not r["consenso"], r["spiegazione"]
assert sorted(z["nome"] for z in r["zip"] if z["esito"] == "da-togliere") == ZIP, r["zip"]
assert any("iCloud ripristinato" in a for a in r["avvertenze"]), r["avvertenze"]
esegui(1, "sulposto", b, "--destinazione", dest, "--consenso", "riordina")
assert impronta(b) == prima and not os.path.exists(dest), "senza la parola giusta qualcosa è cambiato"
r = esegui(0, "sulposto", b, "--destinazione", dest, "--fuso", FUSO, "--consenso", "RIORDINA")
assert r["stato"] == "completo" and r["codice"] == 0, r["spiegazione"]
assert r["zipTolti"]["file"] == 3 and r["estratti"]["file"] == len(scritti), (r["zipTolti"], r["estratti"])
assert r["conti"]["tornano"] is True
if mac:
    assert r["rinomina"] == "rename-excl", r["rinomina"]
assert os.listdir(b) == ["Riordinato"], os.listdir(b)
assert albero(dest) == risultato, "il riordino sul posto dà un risultato diverso dalla copia nuova"
controlla_rapporto(dest)
a = esegui(0, "accetta", "--destinazione", dest)
assert a["nelRapporto"] is True, a
controlla_rapporto(dest, a["accettato"])
print("Sul posto ok: %d file estratti e verificati, 3 zip tolti con il consenso, risultato = copia nuova." % len(scritti))

prima = impronta(b)
r = esegui(0, "annulla", "--destinazione", dest)
assert r["stato"] == "anteprima" and r["ripristino"] == "iCloud ripristinato", (r["stato"], r.get("ripristino"))
assert impronta(b) == prima, "l'anteprima dell'annullamento ha cambiato qualcosa"
r = esegui(0, "annulla", "--destinazione", dest, "--si")
c = r["conti"]["perEsito"]
assert r["stato"] == "completo" and r["codice"] == 0, r["spiegazione"]
assert c["rimesso"]["file"] + c["ricreato"]["file"] == len(nei_zip), c
assert os.listdir(dest) == [".riordino"], os.listdir(dest)
ripristino = os.path.join(b, "iCloud ripristinato")
for da, h in nei_zip.items():
    nome, dentro = da.split("!", 1)
    assert sha(os.path.join(ripristino, nome[:-4], dentro)) == h, da
tornati = sum(len(f) for _, _, f in os.walk(ripristino))
assert tornati == len(nei_zip), (tornati, len(nei_zip))
print("Annullamento sul posto ok: %d file degli zip tolti tornati identici in «iCloud ripristinato»." % tornati)

# file sciolti: si spostano (stesso numero di file) e con l'annullamento tornano identici
e = os.path.join(lavoro, "sulposto-estratto")
shutil.copytree(os.path.join(archivio, "icloud-estratto"), e)
numeri = {k: v[2] for k, v in impronta(e, numeri=True).items() if v != "cartella"}
prima = impronta(e, fuori="Riordinato", numeri=True)
dest = os.path.join(e, "Riordinato")
r = esegui(0, "sulposto", e, "--destinazione", dest, "--fuso", FUSO, "--consenso", "RIORDINA")
assert r["stato"] == "completo" and r["spostati"]["file"] == len(scritti) and r["estratti"]["file"] == 0, r["spiegazione"]
if mac:
    assert r["rinomina"] == "rename-excl", r["rinomina"]
righe = [json.loads(x) for x in open(os.path.join(dest, ".riordino", "registro.jsonl"), encoding="utf-8")]
mosse = [x for x in righe if x["fase"] == "intento" and x.get("azione") == "sposta"]
assert len(mosse) == len(scritti), len(mosse)
for m in mosse:
    assert os.stat(os.path.join(dest, m["a"])).st_ino == numeri[nfc(m["da"])], m
assert albero(dest) == risultato
esegui(0, "annulla", "--destinazione", dest, "--si")
assert impronta(e, fuori="Riordinato", numeri=True) == prima, "il backup sciolto non è tornato identico"
print("File sciolti: %d spostati (stesso file), e con l'annullamento il backup è tornato identico." % len(mosse))

# 4. l'archivio finto non è cambiato -----------------------------------------------------------------------------
assert impronta(archivio) == fin_prima, "l'archivio finto è cambiato"
print("L'archivio finto è rimasto identico.")
shutil.rmtree(lavoro)
