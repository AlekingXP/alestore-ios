#!/usr/bin/env bash
# Compila la AleStore de verdad para un simulador de iPhone 15 Pro Max, la abre y entra en cada pantalla: con la letra de siempre, con letra grande y en oscuro.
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
# Para un simulador, Xcode guarda los permisos dentro del programa y deja la firma sin ellos. En un iPhone van en la firma, y ahí busca AleStore el nombre de su
# grupo. Se firma otra vez, sin certificado, con el mismo grupo que ya lleva dentro.
PERMISOS="$(find compilado/app/Build/Intermediates.noindex -name 'SideStore.app-Simulated.xcent' | head -n 1)"
[ -n "$PERMISOS" ] || { echo "correr.sh: Xcode no dejó los permisos de la app donde siempre." >&2; find compilado/app/Build/Intermediates.noindex -name '*.xcent' >&2; exit 1; }
python3 permisos.py "$PERMISOS" compilado/permisos.plist
codesign --force --sign - --preserve-metadata=identifier,flags --entitlements compilado/permisos.plist "$APP"
hasta 900 xcrun simctl bootstatus "$ID" -b | tail -n 1
hasta 180 xcrun simctl install "$ID" "$APP"

xcodegen generate -q
aviso "Recorro las pantallas"
BIEN=0
TEST_RUNNER_ALESTORE_ID="$SUYO" hasta 3000 xcodebuild test -project Recorrido.xcodeproj -scheme Recorrido -destination "id=$ID" -derivedDataPath compilado/prueba \
  -resultBundlePath compilado/recorrido.xcresult -collect-test-diagnostics never CODE_SIGN_IDENTITY=- > salida/recorrido.log 2>&1 || BIEN=1
grep -E "error:|Test Case.*(passed|failed)" salida/recorrido.log | sort -u | cut -c1-300 | head -40 || true
# lo que la app apuntó mientras tanto: sin cuenta ni iPhone, no hay nada de nadie
DATOS="$(xcrun simctl get_app_container "$ID" "$SUYO" data 2>/dev/null || true)"
[ -z "$DATOS" ] || [ ! -d "$DATOS/Library/Logs" ] || cp -R "$DATOS/Library/Logs" salida/registros-de-la-app
xcrun xcresulttool export attachments --path compilado/recorrido.xcresult --output-path compilado/fotos > /dev/null
python3 mira.py compilado/fotos salida || BIEN=1
exit $BIEN
