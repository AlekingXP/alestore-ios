#!/usr/bin/env bash
# Corre el escenario D en un simulador con el mismo programa y distintas firmas, y comprueba qué nombre del grupo abre en cada una.
# En un simulador no hay certificados ni perfiles: esto prueba qué hace iOS con el grupo que declara el programa, no la firma.
# Uso: ./simulador.sh            qué nombre abre con cada firma, sin tocar la pantalla
#      ./simulador.sh pantalla   pone el widget en la pantalla de inicio y mira si lee lo que escribió la app
set -euo pipefail
cd "$(dirname "$0")"

./construir.sh proyecto >/dev/null
ajuste() { sed -n 's|^[[:space:]]*'"$1"'[[:space:]]*=[[:space:]]*\([^[:space:]/]*\).*|\1|p' Ajustes.xcconfig | tail -n 1; }
APP="$(ajuste PREFIJO).d"
GRUPO="$(ajuste GRUPO)"
# Lo que hacen SideStore y AleStore con un grupo que no está en la cuenta: el mismo nombre con el equipo detrás.
OTRO="$GRUPO.$(ajuste EQUIPO)"
FALLAS=0

# En los Mac gratuitos de GitHub un simulador puede quedarse pensando: nada espera más de estos segundos.
hasta() { perl -e 'alarm shift; exec @ARGV or die' "$@"; }
aviso() { echo "[$(date +%H:%M:%S)] $*"; }

ID="${SIMULADOR:-$(xcrun simctl list devices available -j | python3 -c '
import json, re, sys
suyos = [d for r, l in sorted(json.load(sys.stdin)["devices"].items(), reverse=True) if "iOS" in r for d in l if d["name"].startswith("iPhone")]
# uno corriente antes que los plegables y los pequeños: su pantalla de inicio es la que conoce la prueba
suyos.sort(key=lambda d: not re.fullmatch(r"iPhone \d+( Pro)?", d["name"]))
print(suyos[0]["udid"] if suyos else "")')}"
[ -n "$ID" ] || { echo "simulador.sh: no hay ningún simulador de iPhone." >&2; exit 1; }
aviso "Enciendo el simulador"
xcrun simctl boot "$ID" 2>/dev/null || true
hasta 900 xcrun simctl bootstatus "$ID" -b | tail -n 1
xcrun simctl list devices | grep "$ID"

compilar() {  # nombre grupo-de-la-app grupo-del-widget ajustes...
  local en="compilado/simulador-$1" a="$2" w="$3"
  aviso "Compilo la app con esa firma ($1)"
  shift 3
  rm -rf "$en"
  # Cada objetivo toma su propio grupo: GRUPO_PruebaD para la app y GRUPO_PruebaDWidget para el widget.
  xcodebuild build-for-testing -quiet -project PruebasAleStore.xcodeproj -scheme PruebaD -destination "id=$ID" -derivedDataPath "$en" \
    CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM= 'GRUPO=$(GRUPO_$(TARGET_NAME))' "GRUPO_PruebaD=$a" "GRUPO_PruebaDWidget=$w" "$@"
}
producto() { echo "compilado/simulador-$1/Build/Products/Debug-iphonesimulator/PruebaD.app"; }

avisar() {  # app cómo: le dice a la app y a su widget cómo se llama ahora el grupo, igual que hace quien la firma
  local pieza
  for pieza in "$1/PlugIns/PruebaDWidget.appex" "$1"; do
    plutil -remove ALTAppGroups "$pieza/Info.plist" >/dev/null 2>&1 || true
    rm -f "$pieza/embedded.mobileprovision"
    case "$2" in
      info) plutil -insert ALTAppGroups -json "[\"$OTRO\"]" "$pieza/Info.plist" ;;
      perfil) printf '<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>Entitlements</key><dict><key>com.apple.security.application-groups</key><array><string>%s</string></array></dict></dict></plist>' "$OTRO" > "$pieza/embedded.mobileprovision" ;;
    esac
    codesign --force --sign - --preserve-metadata=identifier,entitlements,flags "$pieza" 2>/dev/null
  done
}

ver() {  # título app estado-esperado nombres-que-abren
  local sale="salida/simulador-$(echo "$1" | tr -d ',.' | tr ' ' '-').json"
  mkdir -p salida
  xcrun simctl uninstall "$ID" "$APP" 2>/dev/null || true
  hasta 180 xcrun simctl install "$ID" "$2"
  hasta 180 xcrun simctl launch --console --terminate-running-process "$ID" "$APP" -diagnostico -sumar 2>/dev/null | sed -n 's/^.*DIAGNOSTICO //p' > "$sale" || true
  python3 - "$1" "$sale" "$3" "$4" <<'FINPY' || FALLAS=1
import json, sys
titulo, archivo, estado, abren = sys.argv[1:]
respuestas = open(archivo).read().splitlines()   # iOS puede abrir la app dos veces: vale la primera
if not respuestas: sys.exit(f"FALLA  {titulo}: la app no contestó")
x = json.loads(respuestas[0])
hay = " ".join(n["origen"] for n in x["nombres"] if n["abre"])
bien = x["estado"] == estado and hay == abren and x.get("contador") == (1 if abren else None)
print(("bien   " if bien else "FALLA  ") + titulo + ": " + x["estado"] + ", abre " + (hay or "ninguno") + ", contador " + str(x.get("contador")))
sys.exit(not bien)
FINPY
}

pantalla() {  # título carpeta: el widget de verdad, en la pantalla de inicio
  local r="salida/pantalla-$2.xcresult"
  rm -rf "$r"
  xcrun simctl uninstall "$ID" "$APP" 2>/dev/null || true
  aviso "Pongo el widget en la pantalla de inicio ($2)"
  # tres intentos: en estos Mac la app a veces tarda más en abrir de lo que espera la prueba
  if hasta 1500 xcodebuild test-without-building -retry-tests-on-failure -test-iterations 3 -project PruebasAleStore.xcodeproj -scheme PruebaD -destination "id=$ID" \
      -derivedDataPath "compilado/simulador-$2" -resultBundlePath "$r" > "compilado/registros/pantalla-$2.log" 2>&1
  then echo "bien   $1: el widget leyó lo que escribió la app"
  else echo "FALLA  $1: míralo en $r"; grep -E "error:" "compilado/registros/pantalla-$2.log" | head -5; FALLAS=1
  fi
}

mkdir -p compilado/registros
echo "La app busca $GRUPO"
compilar igual "$GRUPO" "$GRUPO"
compilar otro "$OTRO" "$OTRO"

if [ "${1:-}" = pantalla ]; then
  avisar "$(producto otro)" info
  pantalla "el grupo con su nombre, con el widget puesto" igual
  pantalla "renombrado, con el widget puesto" otro
  exit $FALLAS
fi

ver "el grupo con su nombre" "$(producto igual)" abreElDelCodigo "Código"
ver "renombrado y nadie avisa a la app" "$(producto otro)" ningunoAbre ""
avisar "$(producto otro)" perfil
ver "renombrado, lo dice el perfil" "$(producto otro)" soloAbreElDeLaFirma "Perfil"
avisar "$(producto otro)" info
ver "renombrado, lo dice el Info.plist" "$(producto otro)" soloAbreElDeLaFirma "Info.plist"
compilar sin "$GRUPO" "$GRUPO" CODE_SIGN_ENTITLEMENTS=
ver "sin grupo en la firma" "$(producto sin)" ningunoAbre ""
exit $FALLAS
