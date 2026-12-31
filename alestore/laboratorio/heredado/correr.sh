#!/usr/bin/env bash
# Reproduce lo que hacía el firmador heredado (SideSign y CodeSignKit, en los commits que usa la app) en siete casos.
# Corre en Linux o en un Mac con Swift 6. Baja su código, compila solo lo que firma y revisa el resultado con el motor de la tienda.
# Las apps, el certificado y los perfiles son inventados.
# Uso: ./correr.sh ruta-de-alestore-nucleo [carpeta de trabajo]
set -euo pipefail
AQUI="$(cd "$(dirname "$0")" && pwd)"
NUCLEO="$(cd "$(dirname "$1")" && pwd)/$(basename "$1")"
T="${2:-$(mktemp -d)}"
mkdir -p "$T"; cd "$T"

traer() {  # carpeta repositorio commit
  [ -d "$1" ] || { git init -q "$1"; git -C "$1" fetch -q --depth 1 "https://github.com/$2" "$3"; git -C "$1" checkout -q FETCH_HEAD; }
}
traer sidesign SideStore/SideSign 752d1ef602aa792a432ffa1e71646dc1ecf7363c

mkdir -p paquete/Sources/SideSignMin paquete/Sources/comparar
for x in Models/{Account,AppBundle,Device,Entitlement,Errors,Feature,InfoPlistParser,KeyStore,ProvisioningProfile,Team,X509Certificate} \
         Certificates/{CertificateParser,PKCS12Parser} CodeSigning/CodeSignerAPI Constants; do
  cp "sidesign/Sources/$x.swift" paquete/Sources/SideSignMin/
done
# lo único que cambia: las cabeceras de anisette, que arrastran otra dependencia y no intervienen al firmar
patch -s paquete/Sources/SideSignMin/Constants.swift "$AQUI/Constants.linux.patch"
printf 'func debugLog(_ s: @autoclosure () -> String) {}\nfunc verboseLog(_ s: @autoclosure () -> String) {}\n' > paquete/Sources/SideSignMin/Registro.swift
cp "$AQUI/main.swift" paquete/Sources/comparar/
cat > paquete/Package.swift <<'FINSWIFT'
// swift-tools-version: 6.0
import PackageDescription
let package = Package(
    name: "heredado",
    dependencies: [.package(url: "https://github.com/mahee96/CodeSignKit.git", revision: "d0c67710fda9a2646b9e829cb2cf443892728371")],
    targets: [
        .target(name: "SideSignMin", dependencies: ["CodeSignKit"]),
        .executableTarget(name: "comparar", dependencies: ["SideSignMin", "CodeSignKit"]),
    ]
)
FINSWIFT
swift build --package-path paquete -c release

openssl req -x509 -newkey rsa:2048 -nodes -keyout k.pem -out c.pem -days 30 -subj "/CN=Apple Development: Prueba (XXXXX)/OU=ABCDE12345/O=Prueba" -addext "extendedKeyUsage=critical,codeSigning" 2>/dev/null
openssl x509 -in c.pem -outform DER -out c.der
openssl pkcs12 -export -legacy -inkey k.pem -in c.pem -out c.p12 -passout pass:clave 2>/dev/null || openssl pkcs12 -export -inkey k.pem -in c.pem -out c.p12 -passout pass:clave
python3 "$AQUI/heredado.py" "$AQUI/../../motor/Tests/FirmaPruebas/Muestras" "$NUCLEO" "$(swift build --package-path paquete -c release --show-bin-path)/comparar" "$T"
