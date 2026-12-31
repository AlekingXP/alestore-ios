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
for idioma in es en; do
  hasta 600 xcrun simctl launch --console --terminate-running-process "$ID" $APP -AppleLanguages "($idioma)" -AppleLocale "${idioma}_GT" -idioma $idioma 2>&1 | grep -E "FOTO|SE SALE|error" || true
done
cp "$(xcrun simctl get_app_container "$ID" $APP data)"/Documents/*.png salida/
xcrun simctl ui "$ID" appearance dark
for cual in lista 2-grupo-con-otro-nombre 5-la-rechazo-el-iphone; do
  hasta 120 xcrun simctl launch --terminate-running-process "$ID" $APP -AppleLanguages "(es)" -AppleLocale es_GT -queda "$cual" > /dev/null
  sleep 5
  xcrun simctl io "$ID" screenshot "salida/telefono-$cual.png" 2>/dev/null
done
ls salida | wc -l
