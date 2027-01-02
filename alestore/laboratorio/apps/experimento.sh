#!/usr/bin/env bash
# Experimento 2: cuánto tarda iOS en escribir los ajustes que una app acaba de cambiar, y qué pasa con ellos si otra app entra antes en su lugar.
set -uo pipefail
cd "$(dirname "$0")"
echo "commit $(git rev-parse HEAD)"
./construir.sh proyecto > /dev/null || exit 1
ajuste() { sed -n 's|^[[:space:]]*'"$1"'[[:space:]]*=[[:space:]]*\([^[:space:]/]*\).*|\1|p' Ajustes.xcconfig | tail -n 1; }
APP="$(ajuste PREFIJO).d"; GRUPO="$(ajuste GRUPO)"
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
for e in PruebaD Guarda; do
  aviso "Compilo $e"
  xcodebuild build -quiet -project PruebasAleStore.xcodeproj -scheme $e -destination "id=$ID" -derivedDataPath compilado/$e CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM= 2>&1 | grep -E "error:|warning: unre" | head -20
  [ -d "compilado/$e/Build/Products/Debug-iphonesimulator/$e.app" ] || { echo "FALLA  no compiló $e"; exit 1; }
done
D=compilado/PruebaD/Build/Products/Debug-iphonesimulator/PruebaD.app
G=compilado/Guarda/Build/Products/Debug-iphonesimulator/Guarda.app
pon() { hasta 180 xcrun simctl install "$ID" "$1" || echo "no se instaló $1"; }
GUARDA="$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$G/Info.plist")"
cat > compilado/abre.py <<'FINPY'
# abre D con argumentos, dice cómo ve sus datos en cuanto contesta, y la deja abierta
import json, subprocess, sys, time
ID, APP, titulo, *args = sys.argv[1:]
for vez in range(3):
    p = subprocess.Popen(["xcrun", "simctl", "launch", "--console", "--terminate-running-process", ID, APP, "-diagnostico", *args], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, errors="replace")
    linea = ""
    fin = time.time() + 60
    while time.time() < fin:
        linea = p.stdout.readline()
        if not linea or "DIAGNOSTICO " in linea: break
    if "DIAGNOSTICO " in linea: break
    print("   (D no contestó)")
cuando = time.time()
if "DIAGNOSTICO " not in linea: sys.exit("   sin respuesta")
r = json.loads(linea.split("DIAGNOSTICO ", 1)[1])["resultado"]
p_ = {y["id"]: y["estado"] for y in r["pruebas"]}
mal = {d["raiz"]: {k: d[k] for k in ("faltan", "cambiaron", "sobran") if d[k]} for d in r["datos"]}
print("   %s: datos=%s generacion=%s %s" % (titulo, p_.get("datos"), [d.get("generacion") for d in r["datos"]], {k: v for k, v in mal.items() if v} or ""), flush=True)
open("compilado/cuando.txt", "w").write(str(cuando))
FINPY
cat > compilado/mira.py <<'FINPY'
# cuánto tardan en cambiar los dos archivos de ajustes desde que D contestó
import os, subprocess, sys, time
ID, APP, GRUPO, titulo = sys.argv[1:5]
t0 = float(open("compilado/cuando.txt").read())
d = lambda *x: subprocess.run(["xcrun", "simctl", "get_app_container", ID, APP, *x], capture_output=True, text=True).stdout.strip()
sitios = {"app": d("data") + f"/Library/Preferences/{APP}.plist", "grupo": d(GRUPO) + f"/Library/Preferences/{GRUPO}.plist"}
def como(x):
    try: s = os.stat(x); return (s.st_ino, s.st_mtime)
    except OSError: return None
antes, sale = {k: como(x) for k, x in sitios.items()}, {}
yaEran = {k: (v and v[1] >= t0 - 1) for k, v in antes.items()}
while time.time() < t0 + 45 and len(sale) < 2:
    for k, x in sitios.items():
        if k not in sale and como(x) != antes[k]: sale[k] = time.time() - t0
    time.sleep(0.05)
print("   %s: %s" % (titulo, ", ".join("%s %s" % (k, "%.1f s" % sale[k] if k in sale else "no cambió en 45 s" + (" (ya era nuevo)" if yaEran[k] else "")) for k in sitios)), flush=True)
FINPY
abre() { python3 compilado/abre.py "$ID" "$APP" "$@"; }
mira() { python3 compilado/mira.py "$ID" "$APP" "$GRUPO" "$1"; }

pon "$G"; pon "$D"; abre "recién hecha" -de-nuevo; sleep 15
aviso "CUÁNTO TARDA EN ESCRIBIR"
for i in 1 2 3; do abre "cambiada" -cambiar; mira "D sigue abierta $i"; done
for i in 1 2 3; do abre "cambiada" -cambiar; xcrun simctl launch "$ID" "$GUARDA" > /dev/null; mira "D pasa a segundo plano $i"; done
for i in 1 2 3; do abre "cambiada" -cambiar; xcrun simctl terminate "$ID" "$APP"; mira "D se cierra $i"; done
aviso "QUÉ PASA SI SE INSTALA ENCIMA"
for s in 0 3 6 8 10 12 15; do
  for i in 1 2; do
    sleep 14; abre "cambiada" -cambiar; sleep $s; pon "$D"; abre "instalada encima a los $s s, $i"
  done
done
aviso "LO MISMO, CON D EN SEGUNDO PLANO"
for s in 0 3 6; do sleep 14; abre "cambiada" -cambiar; xcrun simctl launch "$ID" "$GUARDA" > /dev/null; sleep $s; pon "$D"; abre "en segundo plano, encima a los $s s"; done
aviso "QUÉ DICE cfprefsd"
xcrun simctl spawn "$ID" log show --last 20m --style compact --predicate 'process == "cfprefsd"' 2>/dev/null | grep -E "creating file|renaming|temporary path" | sed 's|/Users/runner/Library/Developer/CoreSimulator/Devices/[^/]*||' | cut -c1-260 | tail -30
exit 0
