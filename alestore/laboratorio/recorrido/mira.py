#!/usr/bin/env python3
"""Ordena lo que dejó el recorrido y dice qué frases salieron en inglés y qué encontró la revisión de accesibilidad.

Uso: mira.py adjuntos salida     adjuntos es lo que saca «xcresulttool export attachments»
En las pestañas no se falla por el inglés: las noticias y las apps las escribe cada fuente. En Ajustes todo es de la app.
"""
import collections
import json
import os
import re
import shutil
import sys

DE_FUENTES = {"Novedades", "Fuentes", "Explorar", "Mis apps"}
INGLES = re.compile(r"\b(?:the|and|with|your|you|this|that|from|not|are|was|were|will|can|cannot|failed|tap|installed|unknown|loading|settings|search|cancel|back|done|delete|edit|share|source|sources|refresh|sign|expires|enabled|disabled|"
                    r"connection|server|servers|certificate|certificates|profile|profiles|signer|status|name|type|key|keys|none|default|overview|ready|missing|details|app's|developer|options|customizations?|logs?|files?|folder|size)\b", re.I)
# Una ruta, un identificador o el nombre de un archivo no son una frase, aunque vayan en la misma fila que una.
NOMBRES = re.compile(r"\S*[/.]\S+")
# Lo que dice el propio iPhone al leer la pantalla, y los nombres de cosas.
NO_CUENTAN = re.compile(r"^(?:https?://\S+|[\w.\-/]+|.*\bMIT\b.*|.*(?:License|Copyright|Permission is hereby).*)$", re.S)


def lee(archivo):
    with open(archivo, encoding="utf-8") as f: return json.load(f)


def servidores(textos):
    """Los nombres de la lista de servidores de Anisette: cada uno se lo puso su dueño. La fila se lee «#14, nombre, dirección», y el nombre va también suelto."""
    filas = [m for t in textos if (m := re.fullmatch(r"#\d+, (.+), https?://\S+", t, re.S))]
    return {m[0] for m in filas} | {m[1] for m in filas}


def claras(archivo):
    """Las pantallas con el fondo claro."""
    return {p["pantalla"] for p in lee(archivo) if p.get("fondo", 0) > 0.5} if os.path.exists(archivo) else set()


def main(adjuntos, salida):
    lista = lee(os.path.join(adjuntos, "manifest.json"))
    mal, cuantas, trozos, legibles, avisos = [], 0, 0, 0, collections.defaultdict(list)
    for prueba in lista:
        cual = "grande" if "LetraGrande" in prueba["testIdentifier"] else "oscuro" if "EnOscuro" in prueba["testIdentifier"] else "normal"
        for x in prueba["attachments"]:
            de = os.path.join(adjuntos, x["exportedFileName"])
            nombre = re.sub(r"_\d+_[0-9A-F-]{36}(?=\.\w+$)", "", x["suggestedHumanReadableName"])
            if nombre.endswith(".json"):
                for p in lee(de):
                    if p.get("cerrada"):
                        mal.append(f"{cual}: la app se cerró sola en «{p['pantalla']}»")
                        continue
                    if "trozo" in p: trozos += 1
                    else: cuantas += 1
                    for a in p["avisos"]:
                        # el contraste se mide en la foto: la revisión de Apple llama ilegible a una letra negra sobre blanco
                        medido = a.get("medido")
                        if medido and float(medido) >= 4.5: legibles += 1
                        else: avisos[(a["que"], p["pantalla"])].append((cual, a["quien"][:70] + (f" ({medido} a 1)" if medido else "")))
                    if p["pantalla"] in DE_FUENTES or p["pantalla"] == "Licencias": continue
                    de_otros = servidores(p["textos"])
                    for t in p["textos"]:
                        if t in de_otros: continue
                        if INGLES.search(NOMBRES.sub(" ", t)) and not NO_CUENTAN.match(t): mal.append(f"{cual}: inglés en «{p['pantalla']}»: {t[:140]!r}")
                if cual == "oscuro" and (siguen := claras(de)):
                    print(f"En oscuro siguen claras {len(siguen)}: " + ", ".join(sorted(siguen)))
                    if siguen >= claras(os.path.join(salida, "normal-pantallas.json")): mal.append("oscuro: el teléfono no se puso en oscuro, o AleStore no le hace caso")
                shutil.copy(de, os.path.join(salida, f"{cual}-pantallas.json"))
            elif nombre.lower().endswith((".png", ".jpg", ".jpeg", ".heic")):
                shutil.copy(de, os.path.join(salida, f"{cual}-{nombre}".replace("/", "-")))
    print(f"{cuantas} pantallas abiertas" + (f", y {trozos} trozos más de las que no caben enteras" if trozos else ""))
    print("Accesibilidad, según Xcode:")
    for (que, pantalla), quien in sorted(avisos.items()):
        print(f"  {pantalla}: {que} ({len(quien)}): " + "; ".join(sorted({q or '(sin nombre)' for _, q in quien})[:4]))
    if not avisos: print("  nada")
    if legibles: print(f"  Sin contar {legibles} avisos de contraste: medidos en la foto, pasan de 4,5 a 1")
    for x in dict.fromkeys(mal): print("FALLA  " + x)
    if not cuantas: print("FALLA  no se abrió ninguna pantalla")
    return 1 if mal or not cuantas else 0


if __name__ == "__main__":
    sys.exit(main(*sys.argv[1:3]))
