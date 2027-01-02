#!/usr/bin/env bash
# Lo que las pruebas del respaldo imitan, con un disco que se llena de verdad y un archivo que de verdad no se deja leer.
# Hace falta ser root: monta un disco en memoria y corre como otro usuario. Uso: ./disco-de-verdad.sh <carpeta de trabajo de correr.sh>
set -euo pipefail
T="$(cd "$1" && pwd)"
CORTE="$(ls "$T"/paquete/.build/debug/corte)"
[ "$(id -u)" = 0 ] || { echo "hace falta ser root"; exit 2; }
M="$(mktemp -d)"; B="$(mktemp -d)"
trap 'umount "$M"; rmdir "$M"; rm -r "$B"' EXIT
mount -t tmpfs -o size=14m,mode=755 tmpfs "$M"
APP=com.ejemplo.d
falla() { echo "MAL: $1"; exit 1; }
huella() { (cd "$M/r/$APP" && find . -type f -print0 | sort -z | xargs -0 sha256sum | sha256sum); }

cp "$CORTE" "$B/corte"; chmod 755 "$B" "$B/corte"
mkdir -p "$M"/d/Documents "$M"/d/Library "$M"/r
head -c 1500000 /dev/urandom > "$M/d/Documents/a.bin"
head -c 1500000 /dev/urandom > "$M/d/Documents/b.bin"
SIN_MIRAR_EL_SITIO=1 "$B/corte" respaldar $APP "$M/d" "$M/r" 0 > /dev/null || falla "el primer respaldo no salió"
antes="$(huella)"

echo "== el disco se llena a mitad de la copia"
echo nuevo > "$M/d/Documents/a.bin"
libre=$(df --output=avail -k "$M" | tail -1)
head -c $((libre * 1024 - 700000)) /dev/zero > "$M/relleno"
sale="$(SIN_MIRAR_EL_SITIO=1 "$B/corte" respaldar $APP "$M/d" "$M/r" 0 2>&1)" && falla "dio por bueno un respaldo sin sitio"
echo "   $sale"
grep -q 'BACKUP-003' <<< "$sale" || falla "no dice que falta espacio"
[ "$(huella)" = "$antes" ] || falla "tocó el respaldo anterior"
[ -z "$(ls -A "$M/r/.en-curso")" ] || falla "dejó restos"
rm "$M/relleno"

echo "== un archivo que el sistema no deja leer"
chown -R 65534:65534 "$M/d" "$M/r"
chown 0:0 "$M/d/Documents/b.bin"; chmod 000 "$M/d/Documents/b.bin"
sale="$(SIN_MIRAR_EL_SITIO=1 setpriv --reuid=65534 --regid=65534 --clear-groups "$B/corte" respaldar $APP "$M/d" "$M/r" 0 2>&1)" && falla "dio por bueno un respaldo sin un archivo"
echo "   $sale"
grep -q 'BACKUP-001' <<< "$sale" && grep -q 'b.bin' <<< "$sale" || falla "no dice qué archivo falta"
[ "$(huella)" = "$antes" ] || falla "tocó el respaldo anterior"

echo "== y con todo en su sitio, sale"
chmod 600 "$M/d/Documents/b.bin"; chown 65534:65534 "$M/d/Documents/b.bin"
SIN_MIRAR_EL_SITIO=1 setpriv --reuid=65534 --regid=65534 --clear-groups "$B/corte" respaldar $APP "$M/d" "$M/r" 0 > /dev/null || falla "no salió"
[ "$(huella)" != "$antes" ] || falla "no guardó lo nuevo"
como() { SIN_MIRAR_EL_SITIO=1 TOLERA=1 setpriv --reuid=65534 --regid=65534 --clear-groups "$B/corte" "$1" $APP "$M/d" "$M/r" 0; }
echo "== una carpeta de solo lectura: dos vueltas enteras, y no estorba a la siguiente"
mkdir -p "$M/d/Documents/proyecto/paquete"; echo dentro > "$M/d/Documents/proyecto/paquete/a.txt"
chown -R 65534:65534 "$M/d/Documents/proyecto"; chmod 555 "$M/d/Documents/proyecto/paquete"
for vuelta in 1 2; do
  for que in respaldar restaurar; do sale="$(como $que 2>&1)" || falla "en la vuelta $vuelta no dejó $que: $sale"; done
done
[ "$(cat "$M/d/Documents/proyecto/paquete/a.txt")" = dentro ] || falla "se perdió lo de dentro"
[ -z "$(find "$M/d/Library" -name '.alestore*')" ] || falla "dejó restos en la app"

echo "== una carpeta que no deja ver lo que tiene dentro: no se cambia por una vacía"
mkdir "$M/d/Documents/cerrada"; echo "tres años" > "$M/d/Documents/cerrada/tesis.doc"
chown -R 65534:65534 "$M/d/Documents/cerrada"; chmod 300 "$M/d/Documents/cerrada"
# sin otro que esté entero: uno al que le falta algo nunca ocupa su lugar
rm -r "$M/r"; mkdir "$M/r"; chown 65534:65534 "$M/r"
for que in respaldar restaurar; do sale="$(como $que 2>&1)" || falla "no dejó $que: $sale"; done
[ "$(cat "$M/d/Documents/cerrada/tesis.doc" 2>/dev/null)" = "tres años" ] || falla "se perdió lo que tenía dentro"
rm -r "$M/d/Documents/cerrada"

echo "== la operación entera, con un archivo cerrado dentro de la app"
# el programa de la tienda está en la carpeta de quien corre esto, y el otro usuario no puede abrirlo
unset ALESTORE_NUCLEO
P="$(dirname "$(readlink -f "$CORTE")")"
cp -r "$P"/Flujo-test-runner "$P"/Flujo.so "$P"/*.bundle "$B"/
mkdir "$B/casa"; chown -R 65534:65534 "$B"
sale="$(cd "$B" && HOME="$B/casa" TMPDIR="$B/casa" setpriv --reuid=65534 --regid=65534 --clear-groups ./Flujo-test-runner --testing-library swift-testing --no-parallel --filter unArchivoQueNoSeDejaLeer 2>&1)" || { tail -30 <<< "$sale"; falla "la operación entera"; }
grep -q 'with 1 test' <<< "$sale" || falla "la prueba no corrió"
echo "BIEN: seis de seis"
