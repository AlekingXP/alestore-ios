#!/bin/sh
# Compara lo que calcula GSACryptoKit al entrar en la cuenta de Apple con otra implementación, escrita aparte en Python.
# No usa red salvo para bajar esa biblioteca, ni ninguna cuenta: las claves de la prueba son azar.
# Uso: alestore/laboratorio/srp/correr.sh [carpeta de GSACryptoKit]
set -eu
AQUI="$(cd "$(dirname "$0")" && pwd)"
COMMIT=eae2590eaf17fe98ce9c76b3ec2bd42b780eb123   # el que fija Package.resolved de la app
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
GSA="${1:-}"
if [ -z "$GSA" ]; then
  GSA="$T/GSACryptoKit"
  git init -q "$GSA"
  git -C "$GSA" fetch -q --depth 1 https://github.com/mahee96/GSACryptoKit "$COMMIT"
  git -C "$GSA" checkout -q FETCH_HEAD
fi
cd "$T"
swiftc -O -parse-as-library -emit-module -emit-library -static -module-name Crypto "$AQUI/Crypto.swift" -o libCrypto.a
swiftc -O -module-name srp -I "$T" "$AQUI/main.swift" "$GSA/Sources/BigUInt.swift" "$GSA/Sources/SRPClient.swift" libCrypto.a -o srp
python3 "$AQUI/prueba.py" "$T/srp" "$GSA/Sources/SRPClient.swift"
