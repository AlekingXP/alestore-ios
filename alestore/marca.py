#!/usr/bin/env python3
"""Pone el nombre AleStore en los textos que ve la persona. Se vuelve a correr después de traer cambios de SideStore.

No toca identificadores, claves guardadas, nombres de archivos, direcciones ni los créditos a SideStore.
"""
import pathlib, re, sys

RAIZ = pathlib.Path(__file__).resolve().parent.parent
CARPETAS = ("AltStore", "SideStore", "AltWidget", "SideBackup")
# Literales que son datos o nombres internos, no texto.
INTERNO = re.compile(
    r'^(SideStore|AltStore)$|^SideStore\.[A-Za-z]|^(com|io|group)\.|://|\.(conf|plist|sqlite|ipa)$|Backup App$|Installed App$'
    r'|ThemeDidChange|\bQueue$|^AltStore(Core)?\b|\\\(Bundle', re.I)
# Aquí «SideStore» sí es el proyecto original.
CREDITO = re.compile(r"SideStore Team|patreon|SideStore Classic|SideStore Teal|SideStore\.conf|SideStore VPN", re.I)
# `Text("SideStore")` y parecidos: el nombre solo, pero a la vista.
SOLO = re.compile(r'(Text\(|title: |infoDictionary\?\["CFBundleDisplayName"\] as\? String \?\? |app\.name = )"SideStore"')
LITERAL = re.compile(r'"(?:[^"\\]|\\.)*"')

def linea(s):
    if re.match(r"\s*(//|\*|/\*)", s) or re.search(r"\b(debugLog|verboseLog|print|NSLog|Logger)\(", s):
        return s
    if "named:" in s or "forResource" in s or "UserDefaults" in s or "hasPrefix" in s or "starts(with" in s or "forKey" in s:
        return s
    s = SOLO.sub(r'\1"AleStore"', s)
    return LITERAL.sub(lambda m: m[0] if INTERNO.search(m[0][1:-1]) or CREDITO.search(m[0]) else re.sub(r"\bSideStore\b", "AleStore", m[0]), s)

def main():
    n = 0
    for c in CARPETAS:
        for f in (RAIZ / c).rglob("*"):
            if "Tests" in f.parts or f.suffix not in (".swift", ".storyboard"):
                continue
            a = f.read_text(encoding="utf-8")
            if f.suffix == ".swift":
                b = "".join(linea(x) for x in a.splitlines(keepends=True))
            else:
                b = re.sub(r'\b(text|title|headerTitle|footerTitle|placeholder)="([^"]*)"',
                           lambda m: m[0] if CREDITO.search(m[2]) else f'{m[1]}="{m[2].replace("SideStore", "AleStore")}"', a)
            if a != b:
                f.write_text(b, encoding="utf-8")
                n += 1
    print(f"{n} archivos")

sys.exit(main())
