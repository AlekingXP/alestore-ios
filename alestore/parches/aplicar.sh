#!/usr/bin/env bash
# Pone en los submódulos lo que AleStore les cambia. Son de otros repositorios: aquí solo viven los parches, uno por asunto, y así se ve qué es nuestro.
# Uso: alestore/parches/aplicar.sh [carpeta de los submódulos, «Dependencies» si no se dice] [solo este submódulo]
set -euo pipefail
AQUI="$(cd "$(dirname "$0")" && pwd)"
D="${1:-$AQUI/../../Dependencies}"
for x in "$AQUI"/SideSign.patch "$AQUI"/SideSign-*.patch "$AQUI"/minimuxer.patch "$AQUI"/minimuxer-*.patch; do
  [ -f "$x" ] || continue
  n="$(basename "$x" .patch)"; n="${n%%-*}"
  [ -z "${2:-}" ] || [ "$2" = "$n" ] || continue
  git -C "$D/$n" apply "$x"
  echo "$(basename "$x")"
done
