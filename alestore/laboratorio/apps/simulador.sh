#!/usr/bin/env bash
# Corre el escenario D en un simulador con el mismo programa y distintas firmas, y comprueba qué nombre del grupo abre en cada una.
# En un simulador no hay certificados ni perfiles: esto prueba qué hace iOS con el grupo que declara el programa, no la firma.
# Uso: ./simulador.sh            qué nombre abre con cada firma, sin tocar la pantalla
#      ./simulador.sh pantalla   toca la pantalla: que el widget lea lo que escribió la app, lo que D dice de sus datos, y que se pueda leer y tocar
#      ./simulador.sh datos      cierra la app, reinicia el simulador, y respalda, restaura, quita y pone la app como lo haría AleStore
set -euo pipefail
cd "$(dirname "$0")"
# la auditoría de la tienda no acepta este registro para otro commit
echo "commit $(git rev-parse HEAD 2>/dev/null || echo desconocido)"

./construir.sh proyecto >/dev/null
# Xcode graba un video de cada prueba de pantalla, y las fotos que hacen falta ya las guarda la prueba. Sin él, mirar lo que se sube tarda un minuto y no media hora.
ESQUEMA=PruebasAleStore.xcodeproj/xcshareddata/xcschemes/PruebaD.xcscheme
perl -pi -e 's/<TestAction$/<TestAction\n      systemAttachmentLifetime = "keepNever"/' "$ESQUEMA"
grep -q keepNever "$ESQUEMA" || { echo "simulador.sh: no encontré dónde apagar el video de las pruebas." >&2; exit 1; }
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

preguntar() {  # archivo argumentos...: abre la app con -diagnostico y guarda lo que contesta. Si calla, enseña lo que dijo el simulador y por qué se cerró
  local sale="$1" dicho=compilado/registros/consola.txt queja=compilado/registros/lanzar.txt cierre
  shift
  hasta 180 xcrun simctl launch --console --terminate-running-process "$ID" "$APP" -diagnostico "$@" > "$dicho" 2> "$queja" || true
  sed -n 's/^.*DIAGNOSTICO //p' "$dicho" > "$sale"
  [ ! -s "$sale" ] || return 0
  aviso "La app no contestó. Esto fue lo que salió:"
  tail -n 15 "$queja" "$dicho"
  cierre="$(ls -t "$HOME"/Library/Logs/DiagnosticReports/PruebaD* 2>/dev/null | head -n 1 || true)"
  [ -z "$cierre" ] || { echo "$cierre"; head -c 5000 "$cierre"; echo; }
  return 1
}

ver() {  # título app estado-esperado nombres-que-abren
  local sale="salida/simulador-$(echo "$1" | tr -d ',.' | tr ' ' '-').json"
  mkdir -p salida
  # dos veces como mucho: a estos Mac les cuesta a veces abrir la primera después de compilar. Cada vez, recién instalada
  for _ in 1 2; do
    xcrun simctl uninstall "$ID" "$APP" 2>/dev/null || true
    hasta 180 xcrun simctl install "$ID" "$2"
    ! preguntar "$sale" -sumar || break
  done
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

pantalla() {  # título carpeta prueba: una de las de Fuentes/Pruebas, tocando la pantalla de verdad
  local nombre="pantalla-$2-${3//\//-}"
  local r="salida/$nombre.xcresult"
  rm -rf "$r"
  xcrun simctl uninstall "$ID" "$APP" 2>/dev/null || true
  aviso "Corro $3 en la pantalla ($2)"
  # tres intentos: en estos Mac la app a veces tarda más en abrir de lo que espera la prueba
  if hasta 1500 xcodebuild test-without-building -retry-tests-on-failure -test-iterations 3 -project PruebasAleStore.xcodeproj -scheme PruebaD -destination "id=$ID" \
      -derivedDataPath "compilado/simulador-$2" -resultBundlePath "$r" -collect-test-diagnostics never "-only-testing:PruebaDEnPantalla/$3" > "compilado/registros/$nombre.log" 2>&1
  then echo "bien   $1"
  else echo "FALLA  $1: míralo en $r"; grep -E "error:" "compilado/registros/$nombre.log" | head -5; FALLAS=1
  fi
  # lo que la prueba dejó pasar también se dice
  grep -hoE "^(SIN ELEMENTO|NO CUENTA).*" "compilado/registros/$nombre.log" | sort | uniq -c | cut -c1-240 | head -20 || true
}

# ---- los datos de D: lo que AleStore hace con una app, hecho aquí a mano sobre sus carpetas

abre() {  # título lo-que-tiene-que-decir [argumentos]: abre D, la deja mirar sus datos y compara. «cierre=bien datos=bien» o «generacion=2»
  local titulo="$1" espera="$2" sale
  shift 2
  sale="salida/datos-$(echo "$titulo" | tr -d ',.' | tr ' ' '-').json"
  preguntar "$sale" "$@" || true
  python3 - "$titulo" "$sale" "$espera" <<'FINPY' || FALLAS=1
import json, sys
titulo, archivo, espera = sys.argv[1:]
respuestas = open(archivo).read().splitlines()   # iOS puede abrir la app dos veces: vale la primera
if not respuestas: sys.exit(f"FALLA  {titulo}: la app no contestó")
x = json.loads(respuestas[0])
r = x["resultado"]
dice = {p["id"]: p["estado"] for p in r["pruebas"]}
dice["generacion"] = str(next((d.get("generacion") for d in r["datos"]), None))
mal = [f"{k} es {dice.get(k)} y tenía que ser {v}" for k, v in (y.split("=") for y in espera.split()) if dice.get(k) != v]
if x.get("error"): mal.append(x["error"])
print(("FALLA  " if mal else "bien   ") + titulo + ": " + ("; ".join(mal) or espera))
if mal:
    for d in r["datos"]:
        if d["faltan"] or d["cambiaron"] or d["sobran"]: print("         ", d["raiz"], {k: d[k] for k in ("faltan", "cambiaron", "sobran") if d[k]})
    print("          historial:", ", ".join(h["que"] for h in r["historial"][-6:]))
    if r.get("llavero"): print("          llavero:", r["llavero"])
sys.exit(bool(mal))
FINPY
}

carpetas() {  # dónde están ahora mismo Documents, Library y la carpeta del grupo. Cambian de sitio al instalar
  DATOS="$(xcrun simctl get_app_container "$ID" "$APP" data)"
  COMPARTIDA="$(xcrun simctl get_app_container "$ID" "$APP" "$GRUPO")"
}

respaldar() {  # destino [descuidado]: el descuidado se salta lo oculto del primer nivel
  local de a
  carpetas
  rm -rf "compilado/respaldos/$1"
  for de in "$DATOS/Documents" "$DATOS/Library" "$COMPARTIDA"; do
    if [ "$de" = "$COMPARTIDA" ]; then a="compilado/respaldos/$1/Grupo"; else a="compilado/respaldos/$1/$(basename "$de")"; fi
    mkdir -p "$a"
    if [ "${2:-}" = descuidado ]; then cp -Rp "$de"/* "$a/"; else cp -Rp "$de/." "$a/"; fi
  done
}

restaurar() {  # origen: quita lo que hay dentro de cada carpeta y pone lo del respaldo. La carpeta misma se queda, como hace el ayudante
  local en
  carpetas
  xcrun simctl terminate "$ID" "$APP" 2>/dev/null || true
  for en in "$DATOS/Documents" "$DATOS/Library" "$COMPARTIDA"; do
    find "$en" -mindepth 1 -maxdepth 1 ! -name '.com.apple.mobile_container_manager.metadata.plist' -exec rm -rf {} +
    if [ "$en" = "$COMPARTIDA" ]; then cp -Rp "compilado/respaldos/$1/Grupo/." "$en/"; else cp -Rp "compilado/respaldos/$1/$(basename "$en")/." "$en/"; fi
  done
}

datos() {
  mkdir -p salida
  xcrun simctl uninstall "$ID" "$APP" 2>/dev/null || true
  hasta 180 xcrun simctl install "$ID" "$(producto igual)"
  # el llavero del simulador recuerda la app aunque se quite: se empieza de cero
  abre "recién instalada" "datos=bien cierre=falta respaldo=falta desactivar=falta generacion=1" -de-nuevo
  abre "cerrada y abierta" "datos=bien cierre=bien"

  aviso "Reinicio el simulador"
  xcrun simctl shutdown "$ID"
  xcrun simctl boot "$ID"
  hasta 900 xcrun simctl bootstatus "$ID" -b | tail -n 1
  # la hora de arranque de un simulador es la del Mac: que lo distinga de cerrarla solo se ve en un iPhone
  abre "simulador reiniciado" "datos=bien"

  respaldar respaldo
  abre "datos cambiados" "datos=bien generacion=2 respaldo=falta" -cambiar
  restaurar respaldo
  abre "respaldo restaurado" "datos=bien respaldo=bien desactivar=falta generacion=1"

  respaldar descuidado descuidado
  abre "datos cambiados otra vez" "datos=bien generacion=2" -cambiar
  restaurar descuidado
  abre "un respaldo sin lo oculto se nota" "datos=mal respaldo=mal"

  abre "de nuevo" "datos=bien generacion=1" -de-nuevo
  respaldar respaldo
  xcrun simctl uninstall "$ID" "$APP"
  hasta 180 xcrun simctl install "$ID" "$(producto igual)"
  restaurar respaldo
  abre "desactivada y activada" "datos=bien desactivar=bien respaldo=falta"
  xcrun simctl uninstall "$ID" "$APP"
  hasta 180 xcrun simctl install "$ID" "$(producto igual)"
  abre "activada sin su respaldo" "desactivar=mal"
}

mkdir -p compilado/registros
echo "La app busca $GRUPO"
compilar igual "$GRUPO" "$GRUPO"
if [ "${1:-}" = datos ]; then
  datos
  exit $FALLAS
fi
compilar otro "$OTRO" "$OTRO"

if [ "${1:-}" = pantalla ]; then
  avisar "$(producto otro)" info
  pantalla "el grupo con su nombre: el widget leyó lo que escribió la app" igual WidgetEnInicio
  pantalla "renombrado: el widget leyó lo que escribió la app" otro WidgetEnInicio
  pantalla "la pantalla de D dice cómo están sus datos, y comparte el resultado" igual DatosEnPantalla
  pantalla "la pantalla de D se puede leer y tocar" igual LecturaEnPantalla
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
