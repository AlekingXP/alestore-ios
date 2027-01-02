#!/bin/bash
# Pregunta a las herramientas de Apple qué opinan de lo que firman los dos motores. Solo corre en un Mac (o en GitHub Actions).
# La app, el certificado y los permisos son inventados: esto mira la forma de la firma, no que un iPhone la instale.
set -uo pipefail
AQUI=$(cd "$(dirname "$0")" && pwd)
# la auditoría de la tienda no acepta este registro para otro commit
echo "commit $(git -C "$AQUI" rev-parse HEAD 2>/dev/null || echo desconocido)"
D=$(mktemp -d); cd "$D"
FALLAS=0

echo "== El motor de la app firma la muestra"
ALESTORE_GUARDA="$D/aparato" swift test --package-path "$AQUI/../motor" --filter dejaUnaAppFirmada 2>&1 | grep -E "Test run|error"
echo "== El motor de la tienda la firmó antes (muestras/servidor.zip)"
mkdir servidor && (cd servidor && unzip -q "$AQUI/muestras/servidor.zip" && mv Payload/*.app A.app && mv Payload/servidor.pem .)

echo "== La misma app firmada por Apple, con el mismo certificado"
mkdir apple && cp -R aparato/A.app apple/A.app
openssl pkcs12 -export -inkey aparato/k.pem -in aparato/c.pem -out c.p12 -passout pass:clave -legacy 2>/dev/null || openssl pkcs12 -export -inkey aparato/k.pem -in aparato/c.pem -out c.p12 -passout pass:clave
security create-keychain -p x prueba.keychain && security unlock-keychain -p x prueba.keychain
security import c.p12 -k prueba.keychain -P clave -T /usr/bin/codesign >/dev/null
security set-key-partition-list -S apple-tool:,apple: -s -k x prueba.keychain >/dev/null 2>&1
security list-keychains -d user -s prueba.keychain login.keychain
# el Mac se fía de los certificados inventados solo mientras dura la prueba: así codesign puede revisar la firma entera
for x in aparato/c.pem servidor/servidor.pem; do
  sudo security add-trusted-cert -d -r trustRoot -p codeSign -k /Library/Keychains/System.keychain "$x" || echo "este Mac no dejó confiar en $x"
done
security find-identity -v -p codesigning prueba.keychain
codesign -d --entitlements - --xml aparato/A.app > a.plist 2>/dev/null
codesign -d --entitlements - --xml aparato/A.app/PlugIns/W.appex > w.plist 2>/dev/null
for x in PlugIns/W.appex:w.plist .:a.plist; do
  codesign -s "Apple Development: Prueba (XXXXX)" --keychain prueba.keychain --entitlements "${x#*:}" --generate-entitlement-der -f "apple/A.app/${x%%:*}" 2>&1 | tail -1
done

for q in apple aparato servidor; do
  for p in A.app A.app/PlugIns/W.appex; do
    echo; echo "================ $q: $p"
    codesign -dvvvvv "$q/$p" 2>&1 | grep -E "^Identifier|CodeDirectory|TeamIdentifier|Authority|  -[2357]=|Internal requirements|warning|invalid"
    echo "--- con qué empieza el DER: 70 es la forma de hoy, 31 la de antes de macOS 12"; codesign -d --entitlements - --der "$q/$p" 2>/dev/null | head -c 12 | xxd
    # sin --xml ni --der, codesign enseña lo que él mismo entiende del DER
    echo "--- permisos, como los entiende Apple"; codesign -d --entitlements - "$q/$p" > "$q.txt" 2>&1; grep -a -vE "^Executable" "$q.txt" | head -40
    grep -a -q "group.com.prueba.app" "$q.txt" && ! grep -a -qi "invalid entitlements" "$q.txt" || { echo "FALLA: Apple no entiende los permisos"; FALLAS=1; }
    echo "--- requisitos"; codesign -d -r- "$q/$p" 2>&1 | tail -1
    echo "--- verificación"; codesign --verify --strict -vvv "$q/$p" 2>&1 | tail -4
  done
done
exit $FALLAS
