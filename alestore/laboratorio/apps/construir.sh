#!/usr/bin/env bash
# Compila cada escenario dos veces y deja en salida/ un IPA sin firma y otro con firma local ad hoc.
# Uso: ./construir.sh             todos los escenarios
#      ./construir.sh D F         solo esos
#      ./construir.sh proyecto    solo genera el proyecto, para abrirlo en Xcode
set -euo pipefail

cd "$(dirname "$0")"
RAIZ="$PWD"
PROYECTO="PruebasAleStore.xcodeproj"
TODOS="A B C D E F H I"

fallar() {
  echo "construir.sh: $*" >&2
  exit 1
}

SOLO_PROYECTO=no
if [ "${1:-}" = proyecto ]; then
  SOLO_PROYECTO=si
  shift
fi
if [ "$#" -gt 0 ]; then ESCENARIOS="$*"; else ESCENARIOS="$TODOS"; fi
for letra in $ESCENARIOS; do
  case " $TODOS " in
    *" $letra "*) ;;
    *) fallar "no conozco el escenario «$letra». Este guion compila: $TODOS. El G va aparte, con G/crear.sh." ;;
  esac
done

command -v xcodegen >/dev/null 2>&1 \
  || fallar "no encuentro xcodegen. Instálalo con «brew install xcodegen» y vuelve a ejecutar este guion."
command -v xcodebuild >/dev/null 2>&1 \
  || fallar "no encuentro xcodebuild. Hace falta una Mac con Xcode instalado."
xcodebuild -version >/dev/null 2>&1 \
  || fallar "xcodebuild no responde. Abre Xcode una vez y ejecuta «sudo xcode-select -s /Applications/Xcode.app»."

if [ ! -f Ajustes.xcconfig ]; then
  cp Ajustes.xcconfig.ejemplo Ajustes.xcconfig
  echo "Aviso: no había Ajustes.xcconfig y copié el de ejemplo. Sus identificadores son inventados:"
  echo "       valen para el análisis, pero ningún perfil explícito tuyo cubrirá esos paquetes."
fi

# Xcode resuelve estas variables por su cuenta. El guion las lee para escribir generado/Ajustes.swift
# y por si toca firmar a mano.
ajuste() {
  sed -n 's|^[[:space:]]*'"$1"'[[:space:]]*=[[:space:]]*\([^[:space:]/]*\).*|\1|p' Ajustes.xcconfig | tail -n 1
}
EQUIPO="$(ajuste EQUIPO)"
PREFIJO="$(ajuste PREFIJO)"
GRUPO="$(ajuste GRUPO)"
if [ -z "$EQUIPO" ] || [ -z "$PREFIJO" ] || [ -z "$GRUPO" ]; then
  fallar "a Ajustes.xcconfig le falta EQUIPO, PREFIJO o GRUPO. Compáralo con Ajustes.xcconfig.ejemplo."
fi

SIN_FIRMA=(CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY=)
# Firma ad hoc: sin certificado ni perfil, pero con los permisos de cada objetivo dentro de la firma.
FIRMA_LOCAL=(
  CODE_SIGN_IDENTITY=-
  CODE_SIGNING_REQUIRED=NO
  CODE_SIGNING_ALLOWED=YES
  AD_HOC_CODE_SIGNING_ALLOWED=YES
  CODE_SIGN_STYLE=Manual
  DEVELOPMENT_TEAM=
  PROVISIONING_PROFILE_SPECIFIER=
)

case "$GRUPO" in
  *[!A-Za-z0-9._-]*) fallar "GRUPO solo puede llevar letras, números, puntos y guiones: «$GRUPO»." ;;
esac

REGISTROS="$RAIZ/compilado/registros"
mkdir -p generado salida "$REGISTROS"
# Una app real lleva el nombre de su grupo escrito en el programa. Sale de Ajustes.xcconfig para no fijarlo aquí.
# Y de qué código salió: la app D lo dice en el resultado que comparte.
COMMIT="$(git rev-parse --short HEAD 2>/dev/null || echo desconocido)"
printf '// Generado por construir.sh a partir de Ajustes.xcconfig.\nlet grupoDeAjustes = "%s"\nlet commitDeAjustes = "%s"\n' "$GRUPO" "$COMMIT" > generado/Ajustes.swift
xcodegen generate --spec project.yml

if [ "$SOLO_PROYECTO" = si ]; then
  echo "Proyecto listo. Ábrelo con: open $PROYECTO"
  exit 0
fi

producto() {  # letra variante -> ruta del .app compilado
  echo "$RAIZ/compilado/$1-$2/Build/Products/Release-iphoneos/Prueba$1.app"
}

compilar() {  # letra variante ajustes...
  local letra="$1" variante="$2"
  shift 2
  local registro="$REGISTROS/$letra-$variante.log"
  # Carpeta propia por variante: así una firma anterior nunca se cuela en el paquete sin firma.
  rm -rf "$RAIZ/compilado/$letra-$variante"
  if ! xcodebuild \
      -project "$PROYECTO" -scheme "Prueba$letra" -configuration Release \
      -destination "generic/platform=iOS" \
      -derivedDataPath "$RAIZ/compilado/$letra-$variante" \
      build "$@" > "$registro" 2>&1; then
    echo "  xcodebuild falló ($variante). Final de $registro:" >&2
    tail -n 25 "$registro" >&2
    return 1
  fi
}

empaquetar() {  # app destino.ipa
  local app="$1" destino="$2" temporal
  temporal="$(mktemp -d)"
  mkdir "$temporal/Payload"
  cp -R "$app" "$temporal/Payload/"
  rm -f "$destino"
  (cd "$temporal" && zip -qry "$destino" Payload)
  rm -rf "$temporal"
}

piezas() {  # app -> sus extensiones y, al final, la app: el orden en que hay que firmar
  local extension
  for extension in "$1"/PlugIns/*.appex; do
    if [ -d "$extension" ]; then echo "$extension"; fi
  done
  echo "$1"
}

pedido_de() {  # pieza -> su archivo de Permisos/, que se llama igual que el objetivo
  echo "$RAIZ/Permisos/$(basename "${1%.*}").entitlements"
}

permisos_firmados() {  # pieza -> XML de los permisos que lleva su firma; vacío si no lleva
  codesign -d --entitlements - --xml "$1" 2>/dev/null || true
}

# Sin esta comprobación, un paquete firmado sin sus permisos pasaría por una app que no pide nada.
firma_local_correcta() {  # app
  local pieza pedido firmado clave
  while IFS= read -r pieza; do
    codesign -d "$pieza" >/dev/null 2>&1 || return 1
    pedido="$(pedido_de "$pieza")"
    if [ ! -f "$pedido" ]; then continue; fi
    firmado="$(permisos_firmados "$pieza")"
    while IFS= read -r clave; do
      case "$firmado" in
        *"<key>$clave</key>"*) ;;
        *) return 1 ;;
      esac
    done < <(sed -n 's|.*<key>\(.*\)</key>.*|\1|p' "$pedido")
  done < <(piezas "$1")
}

firmar_a_mano() {  # app
  local pieza pedido resuelto id
  while IFS= read -r pieza; do
    pedido="$(pedido_de "$pieza")"
    if [ ! -f "$pedido" ]; then
      codesign --force --sign - "$pieza"
      continue
    fi
    id="$(plutil -extract CFBundleIdentifier raw -o - "$pieza/Info.plist")"
    resuelto="$(mktemp)"
    sed -e 's|[$](GRUPO)|'"$GRUPO"'|g' -e 's|[$](EQUIPO)|'"$EQUIPO"'|g' \
        -e 's|[$](PRODUCT_BUNDLE_IDENTIFIER)|'"$id"'|g' "$pedido" > "$resuelto"
    if grep -q '[$](' "$resuelto"; then
      fallar "$pedido usa una variable que este guion no sabe resolver al firmar a mano."
    fi
    codesign --force --sign - --entitlements "$resuelto" "$pieza"
    rm -f "$resuelto"
  done < <(piezas "$1")
}

anotar_permisos() {  # app archivo: lo que lleva cada pieza, para comparar con lo que lea AleStore
  local app="$1" archivo="$2" pieza firmado
  : > "$archivo"
  while IFS= read -r pieza; do
    echo "== $(basename "$pieza")" >> "$archivo"
    if ! codesign -d "$pieza" >/dev/null 2>&1; then
      echo "sin firma" >> "$archivo"
      continue
    fi
    firmado="$(permisos_firmados "$pieza")"
    if [ -z "$firmado" ]; then
      echo "firmada, sin permisos" >> "$archivo"
    else
      printf '%s' "$firmado" | plutil -convert xml1 -o - - >> "$archivo" 2>/dev/null \
        || printf '%s\n' "$firmado" >> "$archivo"
    fi
  done < <(piezas "$app")
}

for letra in $ESCENARIOS; do
  echo "Escenario $letra"

  compilar "$letra" sin-firma "${SIN_FIRMA[@]}" \
    || fallar "el escenario $letra no compila. El registro completo está en $REGISTROS/$letra-sin-firma.log"
  app_sin="$(producto "$letra" sin-firma)"
  empaquetar "$app_sin" "$RAIZ/salida/$letra-sin-firma.ipa"
  anotar_permisos "$app_sin" "$RAIZ/salida/$letra-sin-firma.permisos.txt"

  app_local="$(producto "$letra" firma-local)"
  if compilar "$letra" firma-local "${FIRMA_LOCAL[@]}" && firma_local_correcta "$app_local"; then
    via="Xcode"
  else
    echo "  Xcode no dejó la firma local con sus permisos. Firmo con codesign una copia del paquete sin firma."
    via="codesign"
    rm -rf "$app_local"
    mkdir -p "$(dirname "$app_local")"
    cp -R "$app_sin" "$app_local"
    firmar_a_mano "$app_local"
    firma_local_correcta "$app_local" \
      || fallar "la firma local del escenario $letra no lleva los permisos de Permisos/. No entrego ese paquete."
  fi
  empaquetar "$app_local" "$RAIZ/salida/$letra-firma-local.ipa"
  anotar_permisos "$app_local" "$RAIZ/salida/$letra-firma-local.permisos.txt"

  echo "  listo: $letra-sin-firma.ipa y $letra-firma-local.ipa (firma local hecha con $via)"
done

echo
echo "Paquetes en $RAIZ/salida, con identificadores $PREFIJO.<letra>:"
ls -1 "$RAIZ/salida"
echo "El escenario G (Flutter) se construye aparte: G/crear.sh"
