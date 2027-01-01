#!/usr/bin/env bash
# Prueba la app D con el motor de respaldos de la app de AleStore (Shared/Respaldo), los dos de verdad: que todo lo que D siembra vuelve entero al restaurar
# y al activar, y que uno estropeado no se restaura. En Linux o en un Mac, con Swift y SQLite. Uso: ./con-el-respaldo.sh [carpeta de alestore-ios]
set -euo pipefail
cd "$(dirname "$0")"
# copiada en la app, su repositorio está tres carpetas más arriba
APP="$(cd "${1:-../../..}" && pwd)"
[ -f "$APP/Shared/Respaldo/Respaldo.swift" ] || { echo "con-el-respaldo.sh: en $APP no está Shared/Respaldo/Respaldo.swift. Dame la carpeta de alestore-ios." >&2; exit 2; }
T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT
LINUX=()
if [ "$(uname)" = Linux ]; then
  LINUX=(Fuentes/Linux/SHA256.swift -Xcc "-fmodule-map-file=$PWD/Fuentes/Linux/CSQLite/module.modulemap")
  quita='s/^import CryptoKit$//'
else
  quita=''
fi
for x in Shared/Respaldo/Respaldo.swift Shared/Extensions/GruposDeRespaldo.swift; do sed "$quita" "$APP/$x" > "$T/$(basename "$x")"; done
swiftc -O -swift-version 5 Fuentes/Laboratorio/*.swift "$T"/*.swift Fuentes/Pruebas/Respaldo/main.swift ${LINUX[@]+"${LINUX[@]}"} -o "$T/prueba"
"$T/prueba"
