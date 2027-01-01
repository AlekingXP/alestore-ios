#!/usr/bin/env bash
# Prueba la lógica de la app D sin pantallas: la semilla, el manifiesto, la base con su WAL, y cómo distingue cerrar, reiniciar, renovar, restaurar y activar.
# En Linux hacen falta Swift y los archivos de SQLite para compilar (libsqlite3-dev). Uso: ./probar-logica.sh [argumentos para swift test]
set -euo pipefail
cd "$(dirname "$0")"
# fuera de aquí: esta carpeta se copia entera al repositorio de la app
swift test --scratch-path "${ALESTORE_LOGICA:-${TMPDIR:-/tmp}/alestore-logica}" "$@"
