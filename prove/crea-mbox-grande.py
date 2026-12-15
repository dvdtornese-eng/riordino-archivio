# Riordino Backup, passo 7: crea una casella di posta GRANDE e FINTA (nessun dato reale), scritta a pezzi, per
# provare che il programma la legge a pezzi con poca memoria. Lo usano le prove della CI, su Linux e sul Mac.
#
#   python3 -I prove/crea-mbox-grande.py CARTELLA MEGA
#
# Crea CARTELLA/takeout/Takeout/Posta/Tutta la posta, inclusi Spam e Cestino.mbox di circa MEGA MB (più
# archive_browser.html, perché sia riconosciuta come un Takeout già estratto) e CARTELLA/atteso.json con quello
# che la copia deve trovare: il numero dei messaggi e l'impronta SHA-256 di ogni allegato diverso. Dentro: tanti
# messaggi piccoli, allegati base64 a righe da 76, ogni tanto un allegato di decine di MB su UNA riga sola (una
# riga lunghissima non deve finire tutta in memoria) e allegati ripetuti (si scrivono una volta sola).
import base64
import hashlib
import json
import os
import sys

cartella, mega = sys.argv[1], int(sys.argv[2])
takeout = os.path.join(cartella, "takeout", "Takeout")
os.makedirs(os.path.join(takeout, "Posta"), exist_ok=True)
with open(os.path.join(takeout, "archive_browser.html"), "w", encoding="utf-8") as f:
    f.write("<!DOCTYPE html><title>Archivio finto</title>\n")

# un blocco di byte generati (multiplo di 57: una riga base64 da 76), riusato con un'etichetta diversa in testa
blocco = bytearray()
seme = b"riordino-backup: mbox grande finta"
while len(blocco) < 57 * 3449:
    seme = hashlib.sha256(seme).digest()
    blocco += seme
blocco = bytes(blocco[:57 * 3449])

scritti = 0
messaggi = 0
impronte = set()
uscita = open(os.path.join(takeout, "Posta", "Tutta la posta, inclusi Spam e Cestino.mbox"), "wb")


def scrivi(b):
    global scritti
    uscita.write(b)
    scritti += len(b)


def intestazioni(k, oggetto, tipo):
    anno = 2008 + k % 17
    return ("From 1%018d@xxx Sat May 04 10:00:00 +0000 %d\n"
            "X-GM-THRID: 1%018d\n"
            "X-Gmail-Labels: Posta in arrivo,Etichetta %d\n"
            "From: Mittente %d <mittente%d@example.invalid>\n"
            "To: Destinatario di prova <destinatario@example.invalid>\n"
            "Subject: %s\n"
            "Date: Sat, 4 May %d 10:00:00 +0000\n"
            "Message-ID: <grande-%d@example.invalid>\n"
            "MIME-Version: 1.0\n"
            "Content-Type: %s\n\n" % (k, anno, k // 3, k % 7, k % 50, k % 50, oggetto, anno, k, tipo)).encode("ascii")


def allegato(nome, quanti_blocchi, etichetta, riga_sola):
    """Un allegato base64 di quanti_blocchi × 196.593 byte, mandato a pezzi (mai tutto in memoria)."""
    h = hashlib.sha256()
    scrivi(("--b\nContent-Type: application/octet-stream; name=\"%s\"\nContent-Disposition: attachment; "
            "filename=\"%s\"\nContent-Transfer-Encoding: base64\n\n" % (nome, nome)).encode("ascii"))
    for i in range(quanti_blocchi):
        d = etichetta.to_bytes(4, "big") + i.to_bytes(4, "big") + blocco[8:]
        h.update(d)
        e = base64.b64encode(d)
        scrivi(e if riga_sola else b"".join(e[j:j + 76] + b"\n" for j in range(0, len(e), 76)))
    if riga_sola:
        scrivi(b"\n")
    impronte.add(h.hexdigest())


while scritti < mega << 20:
    messaggi += 1
    k = messaggi
    if k % 25 == 0:
        # un messaggio con allegati: uno nuovo e, ogni due volte, lo stesso «contratto» di sempre (un doppione)
        scrivi(intestazioni(k, "Allegati %d" % k, "multipart/mixed; boundary=b"))
        scrivi(b"--b\nContent-Type: text/plain; charset=utf-8\n\nIn allegato i documenti.\n>From qui comincia una riga protetta\n")
        riga_sola = k % 100 == 0
        allegato("documento %d.bin" % k, 60 if riga_sola else 8, k, riga_sola)
        if k % 50 == 0:
            allegato("contratto.pdf", 2, 0, False)
        scrivi(b"--b--\n\n")
    else:
        scrivi(intestazioni(k, "Messaggio %d" % k, "text/plain; charset=utf-8"))
        scrivi(b"Testo del messaggio %d.\n\nUn saluto.\n\n" % k)
uscita.close()

with open(os.path.join(cartella, "atteso.json"), "w", encoding="utf-8") as f:
    json.dump({"messaggi": messaggi, "byte": scritti, "allegati": sorted(impronte)}, f, indent=1)
print("Casella finta:", messaggi, "messaggi,", scritti >> 20, "MB,", len(impronte), "allegati diversi")
