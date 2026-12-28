#!/usr/bin/env python3
"""Mira el IPA terminado: que sea AleStore, que el ayudante de respaldos le responda y que no lleve llaves."""
import io, plistlib, re, sys, zipfile

ID = "net.ale-king-xp.alestore"
males = []
def pide(bien, que):
    print(("bien   " if bien else "FALLA  ") + que)
    if not bien:
        males.append(que)

z = zipfile.ZipFile(sys.argv[1])
nombres = z.namelist()
app = next(n for n in nombres if re.fullmatch(r"Payload/[^/]+\.app/Info\.plist", n))[: -len("Info.plist")]
i = plistlib.loads(z.read(app + "Info.plist"))
esquemas = [e for t in i.get("CFBundleURLTypes", []) for e in t.get("CFBundleURLSchemes", [])]
pide(i["CFBundleIdentifier"] == ID, f"identificador {i['CFBundleIdentifier']}")
pide(i.get("CFBundleDisplayName") == "AleStore", "se llama AleStore")
pide(set(esquemas) == {"alestore", f"alestore-{ID}"}, f"abre sus propios enlaces: {esquemas}")
pide(i.get("ALTPairingFile") is not None, "tiene el lugar del emparejamiento")
pide("es.lproj/Localizable.strings" in [n[len(app):] for n in nombres], "trae los textos en español")
ay = [n for n in nombres if n.endswith("SideBackup.ipa")]
pide(len(ay) == 1, "trae el ayudante de respaldos")
if ay:
    b = zipfile.ZipFile(io.BytesIO(z.read(ay[0])))
    e = next(n for n in b.namelist() if re.fullmatch(r"Payload/[^/]+\.app/Info\.plist", n))
    d = plistlib.loads(b.read(e))
    pide(d["CFBundleIdentifier"].startswith(ID), f"el ayudante es de AleStore: {d['CFBundleIdentifier']}")
    pide(b"alestore-" in b.read(e[: -len("Info.plist")] + d["CFBundleExecutable"]), "el ayudante responde a AleStore")
llaves = [n for n in nombres if re.search(r"\.(p12|pem|key|mobiledevicepairing|sideconf)$", n, re.I)]
pide(not llaves, f"no lleva llaves ni emparejamientos {llaves or ''}")
sys.exit(1 if males else 0)
