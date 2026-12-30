#!/usr/bin/env bash
# Escenario G: genera una app Flutter mínima, la compila sin firmar y deja sus dos IPA en ../salida/.
set -euo pipefail

cd "$(dirname "$0")"
AQUI="$PWD"
RAIZ="$(cd "$AQUI/.." && pwd)"
SALIDA="$RAIZ/salida"

fallar() {
  echo "crear.sh: $*" >&2
  exit 1
}

command -v flutter >/dev/null 2>&1 \
  || fallar "no encuentro flutter. Instálalo desde flutter.dev y comprueba la instalación con «flutter doctor»."
command -v xcodebuild >/dev/null 2>&1 \
  || fallar "no encuentro xcodebuild. Flutter compila para iOS con Xcode: hace falta una Mac con Xcode instalado."

# El mismo prefijo que el resto de los escenarios; el identificador queda como prefijo.pruebag.
AJUSTES="$RAIZ/Ajustes.xcconfig"
if [ ! -f "$AJUSTES" ]; then AJUSTES="$RAIZ/Ajustes.xcconfig.ejemplo"; fi
PREFIJO="$(sed -n 's|^[[:space:]]*PREFIJO[[:space:]]*=[[:space:]]*\([^[:space:]/]*\).*|\1|p' "$AJUSTES" | tail -n 1)"
if [ -z "$PREFIJO" ]; then fallar "no encuentro PREFIJO en $AJUSTES."; fi

# Se parte siempre de una app recién generada para que el resultado no dependa de restos anteriores.
rm -rf "$AQUI/app"
flutter create --platforms=ios --org "$PREFIJO" --project-name pruebag "$AQUI/app"
cp "$AQUI/main.dart" "$AQUI/app/lib/main.dart"
# La prueba que trae la plantilla habla de la pantalla que se acaba de sustituir.
rm -f "$AQUI/app/test/widget_test.dart"

(cd "$AQUI/app" && flutter build ios --release --no-codesign)

APP="$AQUI/app/build/ios/iphoneos/Runner.app"
if [ ! -d "$APP" ]; then fallar "Flutter terminó pero no encuentro $APP."; fi

empaquetar() {  # app destino.ipa
  local app="$1" destino="$2" temporal
  temporal="$(mktemp -d)"
  mkdir "$temporal/Payload"
  cp -R "$app" "$temporal/Payload/"
  rm -f "$destino"
  (cd "$temporal" && zip -qry "$destino" Payload)
  rm -rf "$temporal"
}

mkdir -p "$SALIDA"
empaquetar "$APP" "$SALIDA/G-sin-firma.ipa"

# Firma local sobre una copia: primero los marcos (frameworks) de dentro y al final la app.
COPIA="$(mktemp -d)"
cp -R "$APP" "$COPIA/"
for marco in "$COPIA/Runner.app/Frameworks/"*.framework; do
  if [ -d "$marco" ]; then codesign --force --sign - "$marco"; fi
done
codesign --force --sign - "$COPIA/Runner.app"
empaquetar "$COPIA/Runner.app" "$SALIDA/G-firma-local.ipa"
rm -rf "$COPIA"

echo "Listo: G-sin-firma.ipa y G-firma-local.ipa en $SALIDA (identificador $PREFIJO.pruebag)"
