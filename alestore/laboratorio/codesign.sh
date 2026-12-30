#!/bin/bash
# Pregunta a las herramientas de Apple qué opinan de lo que firman los dos motores. Solo corre en un Mac (o en GitHub Actions).
# La app, el certificado y los permisos son inventados: esto mira la forma de la firma, no que un iPhone la instale.
set -uo pipefail
AQUI=$(cd "$(dirname "$0")" && pwd)
D=$(mktemp -d); cd "$D"

echo "== El motor de la app firma la muestra"
ALESTORE_GUARDA="$D/aparato" swift test --package-path "$AQUI/../motor" --filter dejaUnaAppFirmada 2>&1 | tail -3
echo "== El motor de la tienda la firmó antes (muestras/servidor.zip)"
mkdir servidor && (cd servidor && unzip -q "$AQUI/muestras/servidor.zip" && mv Payload/A.app A.app)

echo "== La misma app firmada por Apple, con el mismo certificado"
mkdir apple && cp -R "$AQUI/../motor/Tests/FirmaPruebas/Muestras/capacidades" apple/A.app
openssl pkcs12 -export -inkey aparato/k.pem -in aparato/c.pem -out c.p12 -passout pass:clave -legacy 2>/dev/null || openssl pkcs12 -export -inkey aparato/k.pem -in aparato/c.pem -out c.p12 -passout pass:clave
security create-keychain -p x prueba.keychain && security unlock-keychain -p x prueba.keychain
security import c.p12 -k prueba.keychain -P clave -T /usr/bin/codesign >/dev/null
security set-key-partition-list -S apple-tool:,apple: -s -k x prueba.keychain >/dev/null 2>&1
security list-keychains -d user -s prueba.keychain login.keychain
sudo security add-trusted-cert -d -r trustRoot -k /Library/Keychains/System.keychain aparato/c.pem 2>/dev/null || true
codesign -d --entitlements - --xml aparato/A.app > a.plist 2>/dev/null
codesign -d --entitlements - --xml aparato/A.app/PlugIns/W.appex > w.plist 2>/dev/null
for x in PlugIns/W.appex:w.plist .:a.plist; do
  codesign -s "Apple Development: Prueba (XXXXX)" --keychain prueba.keychain --entitlements "${x#*:}" --generate-entitlement-der -f "apple/A.app/${x%%:*}" 2>&1 | tail -1
done

FALLAS=0
for q in apple aparato servidor; do
  for p in A.app A.app/PlugIns/W.appex; do
    echo; echo "================ $q: $p"
    codesign -dvvvvv "$q/$p" 2>&1 | grep -E "^Identifier|CodeDirectory|TeamIdentifier|Authority|  -[2357]=|Internal requirements|warning|invalid"
    echo "--- permisos que Apple lee del DER"; codesign -d --entitlements - --der "$q/$p" > "$q.der.txt" 2>&1; head -40 "$q.der.txt"
    grep -q "group.com.prueba.app" "$q.der.txt" || { echo "FALLA: Apple no lee el grupo en el DER"; FALLAS=1; }
    echo "--- requisitos"; codesign -d -r- "$q/$p" 2>&1 | tail -2
    echo "--- verificación"; codesign --verify --strict -vvv "$q/$p" 2>&1 | tail -4
  done
done
exit $FALLAS
