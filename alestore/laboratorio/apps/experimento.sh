#!/usr/bin/env bash
# Experimento: qué hace iOS con los ajustes de una app cuando el ayudante devuelve sus archivos.
set -uo pipefail
cd "$(dirname "$0")"
echo "commit $(git rev-parse HEAD)"
./construir.sh proyecto > /dev/null || exit 1
ajuste() { sed -n 's|^[[:space:]]*'"$1"'[[:space:]]*=[[:space:]]*\([^[:space:]/]*\).*|\1|p' Ajustes.xcconfig | tail -n 1; }
APP="$(ajuste PREFIJO).d"
hasta() { perl -e 'alarm shift; exec @ARGV or die' "$@"; }
aviso() { echo "[$(date +%H:%M:%S)] $*"; }
ID="$(xcrun simctl list devices available -j | python3 -c '
import json, re, sys
suyos = [d for r, l in sorted(json.load(sys.stdin)["devices"].items(), reverse=True) if "iOS" in r for d in l if d["name"].startswith("iPhone")]
suyos.sort(key=lambda d: not re.fullmatch(r"iPhone \d+( Pro)?", d["name"]))
print(suyos[0]["udid"] if suyos else "")')"
aviso "Enciendo el simulador"
xcrun simctl boot "$ID" 2>/dev/null || true
hasta 900 xcrun simctl bootstatus "$ID" -b | tail -n 1
mkdir -p salida compilado/registros
for e in PruebaD PruebaDAyudante Guarda; do
  aviso "Compilo $e"
  xcodebuild build -quiet -project PruebasAleStore.xcodeproj -scheme $e -destination "id=$ID" -derivedDataPath compilado/$e CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM= 2>&1 | grep -E "error:|warning: unre" | head -20
  [ -d "compilado/$e/Build/Products/Debug-iphonesimulator/$e.app" ] || { echo "FALLA  no compiló $e"; exit 1; }
done
D=compilado/PruebaD/Build/Products/Debug-iphonesimulator/PruebaD.app
A=compilado/PruebaDAyudante/Build/Products/Debug-iphonesimulator/PruebaDAyudante.app
G=compilado/Guarda/Build/Products/Debug-iphonesimulator/Guarda.app
pon() { hasta 180 xcrun simctl install "$ID" "$1" || echo "no se instaló $1"; }
abre() {  # título argumentos...: abre D y cuenta cómo ve sus datos
  local titulo="$1"; shift
  for _ in 1 2 3; do
    hasta 120 xcrun simctl launch --console --terminate-running-process "$ID" "$APP" -diagnostico "$@" > compilado/registros/d.txt 2>&1 || true
    grep -q DIAGNOSTICO compilado/registros/d.txt && break
    echo "   (D no contestó: $(tail -n 2 compilado/registros/d.txt | tr '\n' ' ' | cut -c1-200))"
  done
  sed -n 's/^.*DIAGNOSTICO //p' compilado/registros/d.txt | head -n 1 | python3 -c '
import json, sys
t = sys.argv[1]; x = sys.stdin.read()
if not x.strip(): print(f"   {t}: SIN RESPUESTA"); sys.exit()
r = json.loads(x)["resultado"]; p = {y["id"]: y["estado"] for y in r["pruebas"]}
mal = {d["raiz"]: {k: d[k] for k in ("faltan", "cambiaron", "sobran") if d[k]} for d in r["datos"]}
print("   %s: datos=%s respaldo=%s generacion=%s %s" % (t, p.get("datos"), p.get("respaldo"), [d.get("generacion") for d in r["datos"]], {k: v for k, v in mal.items() if v} or ""))' "$titulo"
}
ayuda() {  # argumentos del ayudante
  for _ in 1 2 3; do
    hasta 120 xcrun simctl launch --console --terminate-running-process "$ID" "$APP" "$@" > compilado/registros/a.txt 2>&1 || true
    grep -q AYUDANTE compilado/registros/a.txt && break
    echo "   (el ayudante no contestó: $(tail -n 2 compilado/registros/a.txt | tr '\n' ' ' | cut -c1-200))"
  done
  grep -a AYUDANTE compilado/registros/a.txt | sed 's/^.*AYUDANTE/   ·/' | cut -c1-420
}
ronda() {  # nombre, argumentos al guardar, argumentos al restaurar
  aviso "RONDA $1"
  xcrun simctl uninstall "$ID" "$APP" 2>/dev/null || true
  pon "$D"; abre "recién hecha" -de-nuevo
  pon "$A"; ayuda -guarda $2
  pon "$D"; abre "cambiada" -cambiar
  pon "$A"; ayuda -restaura $3
  pon "$D"; abre "VUELTA $1"
  abre "otra vez"
}
pon "$G"
for i in 1 2 3; do ronda "callada $i" "" ""; done
ronda "mirando 1" "-mira" "-mira"
xcrun simctl spawn "$ID" log show --last 90s --style compact --predicate 'process == "cfprefsd"' 2>/dev/null | grep -i "alestoreprueba" | cut -c1-260 | tail -40
for i in 1 2 3; do ronda "publicando $i" "" "-publica"; done
ronda "publicando y mirando 1" "-mira" "-publica -mira"
# lo peor: sin reinstalar nada entre el cambio y la vuelta, y con prisa
aviso "RONDA sin nada en medio"
xcrun simctl uninstall "$ID" "$APP" 2>/dev/null || true
pon "$D"; abre "recién hecha" -de-nuevo; pon "$A"; ayuda -guarda; pon "$D"; abre "cambiada" -cambiar; pon "$A"; ayuda -restaura; ayuda -restaura -mira; pon "$D"; abre "VUELTA con dos seguidas"
exit 0
