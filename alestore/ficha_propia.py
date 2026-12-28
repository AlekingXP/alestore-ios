#!/usr/bin/env python3
"""Escribe la ficha con la que AleStore se ofrece a sí misma la versión nueva.

Uso: python3 alestore/ficha_propia.py AleStore-0.1.6.ipa v0.1.6 > alestore-app.json

La ficha viaja junto al IPA en la versión publicada. La app la lee en
SideStore/Core/ActualizacionPropia.swift y solo acepta enlaces de este repositorio con su huella.
"""
import datetime, hashlib, json, pathlib, plistlib, re, sys, zipfile

ipa, etiqueta = pathlib.Path(sys.argv[1]), sys.argv[2]
z = zipfile.ZipFile(ipa)
i = plistlib.loads(z.read(next(n for n in z.namelist() if re.fullmatch(r"Payload/[^/]+\.app/Info\.plist", n))))
version = i["CFBundleShortVersionString"]
if etiqueta != f"v{version}":
    sys.exit(f"La etiqueta es {etiqueta} y el IPA dice {version}")
novedades = (pathlib.Path(__file__).parent / "NOVEDADES.txt").read_text(encoding="utf-8").strip()
json.dump({
    "name": "AleStore",
    "bundleIdentifier": i["CFBundleIdentifier"],
    "developerName": "Ale King",
    "subtitle": "Tu tienda de apps para iPhone",
    "localizedDescription": "La tienda de Ale King para instalar y renovar apps en el iPhone, sin cable y sin computadora. Basada en SideStore, software libre con licencia AGPL-3.0.",
    "iconURL": "https://tiendastoreios.ale-king-xp.net/icono-512.png",
    "tintColor": "#7C3AED",
    "category": "utilities",
    "screenshots": [],
    "versions": [{
        "version": version,
        "date": datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
        "localizedDescription": novedades,
        "downloadURL": f"https://github.com/AlekingXP/alestore-ios/releases/download/{etiqueta}/{ipa.name}",
        "size": ipa.stat().st_size,
        "sha256": hashlib.sha256(ipa.read_bytes()).hexdigest(),
        "minOSVersion": i["MinimumOSVersion"],
    }],
    "appPermissions": {"entitlements": [], "privacy": {}},
}, sys.stdout, ensure_ascii=False, indent=1)
