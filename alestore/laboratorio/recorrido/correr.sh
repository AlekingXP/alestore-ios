#!/usr/bin/env bash
# Compila la AleStore de verdad para un simulador de iPhone 15 Pro Max, la abre y entra en cada pantalla, con la letra de siempre y con letra grande.
# Falla si no abre, si se cierra sola, si falta una pantalla o si un ajuste enseña una frase en inglés. Lo de accesibilidad se cuenta y queda escrito, sin fallar.
# Hacen falta un Mac con Xcode, xcodegen, los submódulos y alestore/parches/aplicar.sh. No usa ninguna cuenta de Apple.
set -euo pipefail
cd "$(dirname "$0")"
hasta() { perl -e 'alarm shift; exec @ARGV or die' "$@"; }
aviso() { echo "[$(date +%H:%M:%S)] $*"; }
AQUI="$PWD"

rm -rf salida compilado
mkdir -p salida
SISTEMA="$(xcrun simctl list runtimes available -j | python3 -c '
import json, sys
suyos = [r for r in json.load(sys.stdin)["runtimes"] if r["name"].startswith("iOS")]
suyos.sort(key=lambda r: [int(x) for x in r["version"].split(".")])
print(suyos[-1]["identifier"] if suyos else "")')"
[ -n "$SISTEMA" ] || { echo "correr.sh: no hay ningún iOS para simuladores." >&2; exit 1; }
ID="$(xcrun simctl create Recorrido com.apple.CoreSimulator.SimDeviceType.iPhone-15-Pro-Max "$SISTEMA")"
trap 'xcrun simctl shutdown "$ID" 2>/dev/null || true; xcrun simctl delete "$ID" 2>/dev/null || true' EXIT
xcrun simctl boot "$ID"

aviso "Compilo la app de pruebas para $SISTEMA"
xcodebuild build -quiet -project ../../../AltStore.xcodeproj -scheme SideStore -configuration Release -destination "id=$ID" -derivedDataPath compilado/app \
  ONLY_ACTIVE_ARCH=YES CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM=XYZ0123456 ORG_IDENTIFIER=net.ale-king-xp.beta \
  ALESTORE_NAME="AleStore Beta" ALESTORE_URL_SCHEME=alestorebeta ALESTORE_BETA=1 > salida/compilar.log 2>&1 \
  || { grep -E "error:|\*\* " salida/compilar.log | sort -u | head -60; exit 1; }
APP="$AQUI/compilado/app/Build/Products/Release-iphonesimulator/SideStore.app"
SUYO="$(plutil -extract CFBundleIdentifier raw "$APP/Info.plist")"
aviso "Es $SUYO $(plutil -extract CFBundleShortVersionString raw "$APP/Info.plist")"
hasta 900 xcrun simctl bootstatus "$ID" -b | tail -n 1
hasta 180 xcrun simctl install "$ID" "$APP"

xcodegen generate -q
aviso "Recorro las pantallas"
BIEN=0
TEST_RUNNER_ALESTORE_ID="$SUYO" hasta 3000 xcodebuild test -project Recorrido.xcodeproj -scheme Recorrido -destination "id=$ID" -derivedDataPath compilado/prueba \
  -resultBundlePath compilado/recorrido.xcresult CODE_SIGN_IDENTITY=- > salida/recorrido.log 2>&1 || BIEN=1
grep -E "error:|Test Case.*(passed|failed)" salida/recorrido.log | sort -u | cut -c1-300 | head -40 || true
xcrun xcresulttool export attachments --path compilado/recorrido.xcresult --output-path compilado/fotos > /dev/null
python3 mira.py compilado/fotos salida || BIEN=1
exit $BIEN
