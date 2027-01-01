#!/usr/bin/env python3
"""Saca de los permisos que Xcode mete en una app de simulador los que AleStore tiene que encontrar en su firma. Uso: permisos.py simulados.xcent salida.plist"""
import plistlib
import sys

with open(sys.argv[1], "rb") as f:
    grupos = plistlib.load(f).get("com.apple.security.application-groups")
if not grupos or any("$" in g for g in grupos):
    sys.exit(f"permisos.py: el grupo de la app no está, o está sin rellenar: {grupos}")
with open(sys.argv[2], "wb") as f:
    plistlib.dump({"com.apple.security.application-groups": grupos, "com.apple.security.get-task-allow": True}, f)
print("Su grupo es", *grupos)
