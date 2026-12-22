# Riordino Backup: controlla «RAPPORTO.html» alla radice di un risultato dell'archivio FINTO, in modo indipendente
# dal programma (con html.parser di Python). Lo usano le prove della CI e prova-icloud.py, su Linux e sul Mac.
#
#   python3 -I prove/controlla-rapporto.py DESTINAZIONE [ORA_DELL_ACCETTAZIONE]
#
# Controlla: la pagina c'è ed è HTML ben formato, in italiano, tutta in un file (niente script, niente risorse da
# fuori, collegamenti solo dentro il risultato); i conti che nomina sono quelli di .riordino/rapporto.json; con
# l'ora, la pagina riporta quell'accettazione; senza, non ne riporta nessuna.
import json
import os
import sys
from html.parser import HTMLParser

destinazione = sys.argv[1]
accettato = sys.argv[2] if len(sys.argv) > 2 else None
# gli elementi senza chiusura
VUOTI = {"meta", "br", "hr", "img", "input", "link"}


class Pagina(HTMLParser):
    def __init__(self):
        super().__init__()
        self.aperti, self.tag, self.ids, self.collegamenti = [], set(), set(), []
        self.conti, self.conto, self.lingua = {}, None, None

    def handle_starttag(self, tag, attributi):
        a = dict(attributi)
        self.tag.add(tag)
        assert "src" not in a, (tag, a)
        if tag == "html":
            self.lingua = a.get("lang")
        if "id" in a:
            self.ids.add(a["id"])
        if "href" in a:
            self.collegamenti.append(a["href"])
        if tag in VUOTI:
            return
        self.aperti.append(tag)
        if "data-conto" in a:
            self.conto = a["data-conto"]
            self.conti[self.conto] = ""

    def handle_endtag(self, tag):
        assert self.aperti and self.aperti[-1] == tag, ("chiusura che non torna", tag, self.aperti)
        self.aperti.pop()
        self.conto = None

    def handle_data(self, dati):
        if self.conto:
            self.conti[self.conto] += dati


def numero(n):
    """1234567 → «1.234.567», come il programma."""
    return format(n, ",").replace(",", ".")


with open(os.path.join(destinazione, "RAPPORTO.html"), encoding="utf-8") as f:
    testo = f.read()
with open(os.path.join(destinazione, ".riordino", "rapporto.json"), encoding="utf-8") as f:
    r = json.load(f)

assert testo.startswith("<!DOCTYPE html>"), testo[:80]
assert "<script" not in testo.lower(), "la pagina ha uno script"
p = Pagina()
p.feed(testo)
p.close()
assert not p.aperti, ("elementi non chiusi", p.aperti)
assert p.lingua == "it" and {"head", "title", "style", "body", "h1", "table"} <= p.tag, (p.lingua, p.tag)
assert all(c.startswith("./") for c in p.collegamenti), p.collegamenti
for c in p.collegamenti:
    assert ".." not in c.split("/"), c

# i conti
attesi = {"prima-file": r["conti"]["prima"]["file"], "dopo-file": r["conti"]["dopo"]["file"],
          "nomi-cambiati": len(r.get("nomiCambiati", []))}
if r["modalita"] == "sul-posto":
    tolti = sum(1 for z in r["zip"] if z["esito"] in ("tolto", "gia-tolto"))
    attesi["spostati-file"] = r["spostati"]["file"]
    attesi["estratti-file"] = r["estratti"]["file"]
    if r["zip"]:
        attesi["zip-tolti"] = tolti
        attesi["zip-rimasti"] = len(r["zip"]) - tolti
for chiave, n in attesi.items():
    assert p.conti.get(chiave) == numero(n), (chiave, p.conti.get(chiave), n)

# l'accettazione
if accettato:
    assert "accettazione" in p.ids and 'datetime="%s"' % accettato in testo, "manca l'accettazione"
else:
    assert "accettazione" not in p.ids, "accettazione che nessuno ha dato"
print("RAPPORTO.html ok:", ", ".join("%s %s" % (k, p.conti[k]) for k in sorted(attesi)),
      "(accettato)" if accettato else "")
