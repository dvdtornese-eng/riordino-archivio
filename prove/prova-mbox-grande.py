# Riordino Backup, passo 7: copia e annulla la casella GRANDE e FINTA creata da crea-mbox-grande.py, misurando la
# memoria del programma. Lo usano le prove della CI, su Linux e sul Mac, con la build ottimizzata (-c release).
#
#   python3 -I prove/prova-mbox-grande.py CARTELLA PERCORSO/DI/riordino MEMORIA_MASSIMA_MB
#
# Controlla: la copia finisce (codice 0) con la memoria massima (RSS) sotto MEMORIA_MASSIMA_MB, molto meno della
# casella (quindi letta a pezzi); i messaggi dell'indice sono quelli scritti; gli allegati in «Posta/Allegati» sono
# esattamente quelli attesi (ognuno una volta sola, identico byte per byte); l'annullamento toglie tutto (resta
# solo .riordino); la casella non è mai cambiata.
import csv
import hashlib
import io
import json
import os
import resource
import subprocess
import sys
import time

cartella, riordino, limite = sys.argv[1], sys.argv[2], int(sys.argv[3])
atteso = json.load(open(os.path.join(cartella, "atteso.json"), encoding="utf-8"))
casella = os.path.join(cartella, "takeout", "Takeout", "Posta", "Tutta la posta, inclusi Spam e Cestino.mbox")
copia = os.path.join(cartella, "copia")


def impronta(percorso):
    h = hashlib.sha256()
    with open(percorso, "rb") as f:
        for pezzo in iter(lambda: f.read(1 << 20), b""):
            h.update(pezzo)
    return h.hexdigest()


prima = impronta(casella)
assert os.path.getsize(casella) > 2 * limite << 20, "la casella deve essere molto più grande del limite di memoria"

def memoria_massima():
    """La memoria massima (RSS, in MB) dei programmi lanciati finora: macOS la dà in byte, Linux in KB."""
    picco = resource.getrusage(resource.RUSAGE_CHILDREN).ru_maxrss
    return picco / (1 << 20) if sys.platform == "darwin" else picco / 1024


# 0. l'analisi da sola (legge tutta la casella per contare i messaggi): anche lei a pezzi
a = subprocess.run([riordino, "analizza", os.path.join(cartella, "takeout")], stdout=subprocess.DEVNULL)
assert a.returncode == 0, a.returncode
print("Analisi: memoria massima %.0f MB" % memoria_massima())
assert memoria_massima() < limite, "troppa memoria nell'analisi: %.0f MB" % memoria_massima()

# 1. la copia, misurando la memoria massima del programma (la più alta fra analisi e copia)
inizio = time.time()
r = subprocess.run([riordino, "copia", os.path.join(cartella, "takeout"), "--destinazione", copia,
                    "--fuso", "Europe/Rome", "--json"], stdout=subprocess.PIPE)
secondi = time.time() - inizio
picco_mb = memoria_massima()
assert r.returncode == 0, (r.returncode, r.stdout[-2000:])
rapporto = json.loads(r.stdout)
p = rapporto["posta"]
print("Copia di %d MB in %.1f secondi, memoria massima %.0f MB (limite %d MB)"
      % (os.path.getsize(casella) >> 20, secondi, picco_mb, limite))
assert picco_mb < limite, "troppa memoria: %.0f MB" % picco_mb

# 2. i conti e l'indice
assert p["messaggi"] == atteso["messaggi"] and p["illeggibili"] == 0 and p["nonEstratti"] == 0, p
assert p["allegatiDiversi"] == len(atteso["allegati"]) and p["doppioni"] > 0, p
grezzo = open(os.path.join(copia, "Posta", "indice.csv"), "rb").read()
assert grezzo.startswith(b"\xef\xbb\xbf")
righe = list(csv.reader(io.StringIO(grezzo[3:].decode("utf-8"), newline=""), delimiter=";"))
assert len(righe) == 1 + atteso["messaggi"] and all(len(x) == len(righe[0]) for x in righe), len(righe)

# 3. gli allegati: esattamente quelli attesi, ognuno una volta sola
trovati = []
for radice, _, file in os.walk(os.path.join(copia, "Posta", "Allegati")):
    trovati += [impronta(os.path.join(radice, f)) for f in file]
assert sorted(trovati) == atteso["allegati"], (len(trovati), len(atteso["allegati"]))
print("Indice:", atteso["messaggi"], "messaggi; allegati:", len(trovati), "file diversi, identici,",
      p["doppioni"], "doppioni scritti una volta sola")

# 4. l'annullamento toglie indice e allegati (e la copia della casella); la casella originale non è cambiata
a = subprocess.run([riordino, "annulla", "--destinazione", copia, "--si"], stdout=subprocess.DEVNULL)
assert a.returncode == 0, a.returncode
assert os.listdir(copia) == [".riordino"], os.listdir(copia)
assert impronta(casella) == prima, "la casella è cambiata"
print("Annullato: resta solo .riordino; la casella originale è identica.")
