#!/usr/bin/env python3
#
#  decrypt_sideconf.py
#  SideStore
#
#  Created by Magesh K on 8/3/26.
#  Copyright © 2026 SideStore. All rights reserved.
#
"""Abre un respaldo de cuenta (.sideconf) en una computadora. Entiende los de ahora y los de antes de la 0.1.8.

    python3 decrypt_sideconf.py Account.sideconf                     dice qué lleva, sin enseñar los secretos
    python3 decrypt_sideconf.py Account.sideconf --guardar a.json    lo guarda entero, en claro: bórralo después

La clave se pregunta. Como argumento quedaría en el historial de la consola."""

import argparse
import getpass
import json
import os
import sys

try:
    from cryptography.exceptions import InvalidTag
    from cryptography.hazmat.primitives import hashes
    from cryptography.hazmat.primitives.ciphers.aead import AESGCM
    from cryptography.hazmat.primitives.kdf.pbkdf2 import PBKDF2HMAC
except ImportError:
    sys.exit("Falta una librería: python3 -m pip install cryptography")

# la misma cabecera que SideStore/Core/Firma/RespaldoDeCuenta.swift
MARCA = b"ALESTORE\x02"
VUELTAS_DE_ANTES = 10_000
VUELTAS_MAXIMAS = 10_000_000


def abrir(archivo: bytes, clave: str) -> bytes:
    if archivo.startswith(MARCA):
        donde = len(MARCA) + 4
        vueltas = int.from_bytes(archivo[len(MARCA):donde], "big")
        sellado = archivo[:donde + 16]
    else:
        donde, vueltas, sellado = 0, VUELTAS_DE_ANTES, None
    sal, resto = archivo[donde:donde + 16], archivo[donde + 16:]
    if len(resto) <= 28 or not 0 < vueltas <= VUELTAS_MAXIMAS:
        raise ValueError("el archivo no es un respaldo de cuenta, o está cortado")
    llave = PBKDF2HMAC(algorithm=hashes.SHA256(), length=32, salt=sal, iterations=vueltas).derive(clave.encode())
    try:
        return AESGCM(llave).decrypt(resto[:12], resto[12:], sellado)
    except InvalidTag:
        raise ValueError("la clave no es la de este archivo, o el archivo está dañado")


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("archivo")
    p.add_argument("--guardar", metavar="ruta", help="guarda el contenido entero, con la llave y las claves en claro")
    a = p.parse_args()
    try:
        with open(a.archivo, "rb") as f:
            datos = abrir(f.read(), getpass.getpass("Clave del archivo: "))
    except (OSError, ValueError) as e:
        sys.exit(f"No se pudo abrir: {e}")

    for campo, valor in sorted(json.loads(datos).items()):
        print(f"{campo}: {'está' if valor not in (None, '') else 'vacío'}{f', {len(valor)} caracteres' if isinstance(valor, str) else ''}")
    if a.guardar:
        # solo para quien lo abre
        with os.fdopen(os.open(a.guardar, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600), "wb") as f:
            f.write(datos)
        print(f"Guardado en claro en {a.guardar}. Bórralo cuando termines.")


if __name__ == "__main__":
    main()
