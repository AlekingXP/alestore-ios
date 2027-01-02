#!/usr/bin/env bash
# Enseña las pantallas de «Firma de apps» en un simulador, con informes hechos por el motor, y guarda sus fotos en salida/.
# Los informes (informes/) salen del banco de flujo: ALESTORE_INFORMES=…/informes ../flujo/correr.sh carpeta --filter informesParaLasPantallas
# Hacen falta un Mac con Xcode y xcodegen. No usa ninguna cuenta de Apple.
set -euo pipefail
cd "$(dirname "$0")"
APP=net.ale-king-xp.alestore.pantallas
hasta() { perl -e 'alarm shift; exec @ARGV or die' "$@"; }

rm -rf generado salida compilado
mkdir -p generado salida
cp -R ../../../AltStore/Resources/es.lproj generado/
xcodegen generate -q

ID="${SIMULADOR:-$(xcrun simctl list devices available -j | python3 -c '
import json, re, sys
suyos = [d for r, l in sorted(json.load(sys.stdin)["devices"].items(), reverse=True) if "iOS" in r for d in l if d["name"].startswith("iPhone")]
suyos.sort(key=lambda d: not re.fullmatch(r"iPhone \d+( Pro)?", d["name"]))
print(suyos[0]["udid"] if suyos else "")')}"
[ -n "$ID" ] || { echo "correr.sh: no hay ningún simulador de iPhone." >&2; exit 1; }
xcodebuild build -quiet -project Pantallas.xcodeproj -scheme Pantallas -destination "id=$ID" -derivedDataPath compilado CODE_SIGN_IDENTITY=-
xcrun simctl boot "$ID" 2>/dev/null || true
hasta 900 xcrun simctl bootstatus "$ID" -b | tail -n 1
xcrun simctl list devices | grep "$ID"
hasta 180 xcrun simctl install "$ID" compilado/Build/Products/Debug-iphonesimulator/Pantallas.app
DATOS="$(xcrun simctl get_app_container "$ID" $APP data)/Documents"
for idioma in es en; do
  hasta 600 xcrun simctl launch --console --terminate-running-process "$ID" $APP -AppleLanguages "($idioma)" -AppleLocale "${idioma}_GT" -idioma $idioma > /dev/null 2>&1 || true
  # lo que cuenta lo escribe la app, que termina con FIN
  for _ in $(seq 1 60); do ! grep -q "^FIN" "$DATOS/fotos-$idioma.txt" 2>/dev/null || break; sleep 5; done
  cat "$DATOS/fotos-$idioma.txt" | tee -a salida/fotos.txt
done
cp "$DATOS"/*.png salida/
xcrun simctl ui "$ID" appearance dark
for cual in lista 2-grupo-con-otro-nombre intentos/5-la-rechazo-el-iphone; do
  hasta 120 xcrun simctl launch --terminate-running-process "$ID" $APP -AppleLanguages "(es)" -AppleLocale es_GT -queda "$cual" > /dev/null
  sleep 5
  xcrun simctl io "$ID" screenshot "salida/telefono-${cual##*/}.png" 2>/dev/null
done
# dos idiomas, tres formas de verla, y la lista, la vacía, la del buscador y cada informe: si falta una, si salió en blanco o si algo no cabe a lo ancho, no vale
CADA=$((2 * 3 * (3 + $(ls informes/*.json informes/intentos/*.json | wc -l))))
HAY=$(grep -cE "^FOTO .*-1 [0-9]+$" salida/fotos.txt || true)
echo "$HAY de $CADA pantallas, en $(ls salida/*.png | wc -l | tr -d ' ') fotos"
! grep -E "EN BLANCO|SE SALE|error" salida/fotos.txt || exit 1
[ "$HAY" -eq "$CADA" ]
