# Riordino Backup, passo 7: controlla la posta prodotta da una copia dell'archivio FINTO, in modo indipendente dal
# programma (con il modulo email di Python). Lo usano le prove della CI, su Linux e sul Mac.
#
#   python3 -I prove/controlla-posta.py CASELLA.mbox DESTINAZIONE RAPPORTO.json
#
# Controlla: il rapporto (messaggi, allegati, illeggibili); «Posta/indice.csv» (BOM UTF-8, «;», una riga per
# messaggio, tutte con le stesse colonne, rileggibile come CSV); ogni «File allegati» esiste e ogni file in
# «Posta/Allegati» è nominato nell'indice; gli allegati base64 con un nome sono identici byte per byte a quelli
# letti da Python; le posizioni dell'indice cadono sull'inizio di un messaggio nella casella; «Da controllare.mbox»
# contiene, così come sono, solo byte della casella. Nessun dato reale: l'archivio finto è inventato.
import base64
import binascii
import csv
import hashlib
import io
import json
import mailbox
import os
import sys
import unicodedata

casella, destinazione, rapporto = sys.argv[1:4]
nfc = lambda t: unicodedata.normalize("NFC", t)
posta = os.path.join(destinazione, "Posta")

# 1. il rapporto
r = json.load(open(rapporto, encoding="utf-8"))
p = r["posta"]
assert p["messaggi"] == 8 and p["illeggibili"] == 2 and p["nonEstratti"] == 1, p
assert p["allegati"] == 10 and p["allegatiDiversi"] == 8 and p["doppioni"] == 1 and p["piccoliSenzaNome"] == 1, p
assert p["indice"] == "Posta/indice.csv" and p["daControllare"] == "Posta/Da controllare.mbox", p
assert not p["prodottiDaControllare"], p["prodottiDaControllare"]

# 2. l'indice: BOM, «;», una riga per messaggio, rileggibile
grezzo = open(os.path.join(posta, "indice.csv"), "rb").read()
assert grezzo.startswith(b"\xef\xbb\xbf"), "manca il BOM UTF-8"
righe = list(csv.reader(io.StringIO(grezzo[3:].decode("utf-8"), newline=""), delimiter=";"))
intestazione = righe[0]
assert intestazione[:5] == ["Data", "Da", "A", "Cc", "Oggetto"], intestazione
assert len(righe) == 1 + p["messaggi"], len(righe)
assert all(len(x) == len(intestazione) for x in righe), "righe con un numero diverso di colonne"
col = {n: i for i, n in enumerate(intestazione)}
oggetti = [x[col["Oggetto"]] for x in righe[1:]]
assert "Preventivo “nuovo” – giugno" in oggetti, oggetti

# 3. i file degli allegati: ognuno nominato esiste, ognuno su disco è nominato
nominati = {nfc(f) for x in righe[1:] for f in x[col["File allegati"]].split("\n") if f}
su_disco = set()
for radice, _, file in os.walk(os.path.join(posta, "Allegati")):
    for f in file:
        su_disco.add(nfc(os.path.relpath(os.path.join(radice, f), posta)))
assert nominati == su_disco, (sorted(nominati ^ su_disco))
impronte = {hashlib.sha256(open(os.path.join(posta, f), "rb").read()).hexdigest() for f in su_disco}

# 4. gli allegati base64 con un nome, letti da Python (senza entrare nei messaggi inoltrati), sono tutti lì
def parti(m):
    if m.is_multipart() and not m.get_content_type().startswith("message/"):
        for s in m.get_payload():
            yield from parti(s)
    else:
        yield m

confrontati = 0
for m in mailbox.mbox(casella, create=False):
    for parte in parti(m):
        if not parte.get_filename() or parte.get("Content-Transfer-Encoding", "").strip().lower() != "base64":
            continue
        testo = "".join(str(parte.get_payload()).split())
        try:
            dati = base64.b64decode(testo, validate=True)
        except binascii.Error:
            continue   # l'allegato rotto apposta: il programma lo segnala e non lo estrae
        assert hashlib.sha256(dati).hexdigest() in impronte, parte.get_filename()
        confrontati += 1
assert confrontati >= 5, confrontati

# 5. posizioni e dimensioni: ogni messaggio comincia con «From » e i tratti non si sovrappongono
dati = open(casella, "rb").read()
fine = 0
for x in sorted(righe[1:], key=lambda x: int(x[col["Posizione"]])):
    inizio, dim = int(x[col["Posizione"]]), int(x[col["Dimensione"]])
    assert inizio >= fine and dati[inizio:inizio + 5] == b"From ", (inizio, dati[inizio:inizio + 20])
    fine = inizio + dim
assert fine <= len(dati)

# 6. «Da controllare.mbox»: i messaggi illeggibili, copiati così come sono dalla casella
controllare = open(os.path.join(posta, "Da controllare.mbox"), "rb").read()
pezzi = [b"From " + x for x in controllare.split(b"\nFrom ")[1:]]
pezzi.insert(0, controllare.split(b"\nFrom ")[0])
assert len(pezzi) == p["illeggibili"], len(pezzi)
for pezzo in pezzi:
    assert pezzo.rstrip(b"\r\n") in dati, pezzo[:60]

print("Posta ok:", p["messaggi"], "messaggi nell'indice,", len(su_disco), "file allegati,", confrontati,
      "allegati base64 identici a quelli letti da Python,", p["illeggibili"], "messaggi da controllare.")
