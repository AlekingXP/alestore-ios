#!/usr/bin/env bash
# Recorre en Linux lo que hace la app al instalar, volver a firmar, renovar, respaldar y desactivar, con su propio código, contra un portal de Apple y
# un iPhone de mentira (Relleno/). Ve lo que las pruebas del motor no ven: qué se le pide a Apple, qué se guarda y qué se conserva de una firma a otra.
# Baja SideSign y CodeSignKit en los commits que usa la app. Hacen falta Swift 6, openssl y git.
# Uso: ./correr.sh [carpeta de trabajo] [más argumentos para swift test]
#      SOLO_COMPILAR=1 ./correr.sh <carpeta de trabajo>   deja las pruebas compiladas y no las corre
set -euo pipefail
AQUI="$(cd "$(dirname "$0")" && pwd)"
APP="$(cd "$AQUI/../../.." && pwd)"
T="${1:-$(mktemp -d)}"; shift || true
mkdir -p "$T"; cd "$T"; T="$PWD"

if [ ! -d sidesign ]; then
  git init -q sidesign
  git -C sidesign fetch -q --depth 1 https://github.com/SideStore/SideSign 752d1ef602aa792a432ffa1e71646dc1ecf7363c
  git -C sidesign checkout -q FETCH_HEAD
fi
# siempre desde limpio: los parches de la app cambian de una corrida a otra
git -C sidesign checkout -q . && git -C sidesign clean -qfd
mkdir -p submodulos && ln -sfn "$T/sidesign" submodulos/SideSign
"$APP/alestore/parches/aplicar.sh" "$T/submodulos" SideSign > /dev/null

rm -rf paquete/Sources paquete/Tests
mkdir -p paquete/Sources/{SideSign,SideBackup,SideStore,corte} paquete/Tests/Flujo
for x in Models/{Account,AppBundle,AppGroup,AppID,Device,Entitlement,Errors,Feature,InfoPlistParser,KeyStore,ProvisioningProfile,Team,X509Certificate} \
         Certificates/{CertificateParser,PKCS12Parser} CodeSigning/CodeSignerAPI Archiver/{Archive,FileManagerZip} Constants; do
  cp "sidesign/Sources/$x.swift" paquete/Sources/SideSign/
done
patch -s paquete/Sources/SideSign/Constants.swift "$AQUI/../heredado/Constants.linux.patch"
cp "$AQUI/Relleno/SideSign.swift" paquete/Sources/SideSign/Relleno.swift

# La entrada en la cuenta de Apple, con los parches puestos, para mirar qué escribe en el registro. Su cifrado y su anisette son de mentira
mkdir -p paquete/Sources/{Portal,AnisetteKit,GSACryptoKit} paquete/Tests/Registro
cp sidesign/Sources/{Logging,Constants,SideSign,SideSignHeaders}.swift sidesign/Sources/{DeveloperPortal,Models,Certificates}/*.swift paquete/Sources/Portal/
patch -s paquete/Sources/Portal/Constants.swift "$AQUI/../heredado/Constants.linux.patch"
for x in AnisetteKit GSACryptoKit; do cp "$AQUI/Registro/$x.swift" "paquete/Sources/$x/"; done
cp "$AQUI/Registro/RegistroPruebas.swift" paquete/Tests/Registro/

# El ayudante de respaldos. A su Bundle.main y a sus carpetas les contesta el iPhone de mentira.
for x in "$APP"/Shared/Errors/{ALTLocalizedError,UserInfoValue}.swift "$APP"/Shared/Extensions/GruposDeRespaldo.swift "$APP"/Shared/Respaldo/Respaldo.swift "$AQUI"/Relleno/{Ayudante,Archivos}.swift; do
  [ ! -f "$x" ] || sed 's/^import CryptoKit$/import Crypto/' "$x" > "paquete/Sources/SideBackup/$(basename "$x")"
done
# el que se apaga de golpe a mitad de un respaldo
cp "$AQUI/Corte/main.swift" paquete/Sources/corte/
sed 's/Bundle\.main\.bundleIdentifier/Optional(Ayudante.abierta.id)/; s/FileManager\.default\.replaceItemAt/FileManager.default.reemplazar/
     s/FileManager\.default\.urls(for: \.documentDirectory, in: \.userDomainMask)\[0\]/Ayudante.abierta.datos.appendingPathComponent("Documents")/
     s/FileManager\.default\.urls(for: \.libraryDirectory, in: \.userDomainMask)\[0\]/Ayudante.abierta.datos.appendingPathComponent("Library")/' \
  "$APP/SideBackup/BackupEngine.swift" > paquete/Sources/SideBackup/BackupEngine.swift

# El código de la app, tal cual. Solo se le quitan los import de lo que en Linux no existe y una consulta a la base de datos.
O=SideStore/Core/Operations
for x in "$APP"/SideStore/Core/Firma/*.swift \
         "$APP"/$O/{PipelineRunner,PipelineExecutor,RefreshGroup,FirmaDeApps,Recorrido,AleStoreDeVerdad,AbrirPaquete,OperationContexts,OperationStepDefinition,OperationStep,AsyncOperation,AppOperation,PipelineExecutionHandler,Errors/OperationError}.swift \
         "$APP"/$O/PipelineOperations/{AnalizarPaquete,CacheApp,CacheResignedMetadata,CleanStagedApp,EmbedSigningCert,FetchProvisioningProfiles,PatchInfoPlist,PerformBackupRestore,PreflightChecks,PrepareAppExtensionBundleIDs,RefreshApp}Operation.swift \
         "$APP"/$O/PipelineOperations/{RemoveAppExtensions,RemoveBackupData,ResignApp,StageApp,StageBackupApp,UpdateAppCertificate}Operation.swift \
         "$APP"/$O/PipelineOperations/{CacheSigningCert,CreateIpa,ExportResignedIpa,InstallApp,MarkAppInactive,RemoveApp,SendApp,SwapSignedApp,UninstallApp,VerifyApp}Operation.swift \
         "$APP"/$O/StandaloneOperations/{ClearAppCache,DeactivateApp,DownloadApp,InjectBatchProfiles}Operation.swift "$APP"/$O/Errors/VerificationError.swift "$APP"/Shared/Extensions/OperatingSystemVersion+Comparable.swift "$APP"/Shared/Errors/{ALTLocalizedError,UserInfoValue}.swift \
         "$APP"/Shared/Extensions/{FileManager+SharedDirectories,GruposDeRespaldo}.swift "$APP"/Shared/Respaldo/Respaldo.swift "$APP"/AltStore/Core/Extensions/FileManager+Backups.swift \
         "$APP"/SideStore/Core/Logging/{OperationLogging,SideStoreLogging}.swift \
         "$APP"/SideStore/Utils/{iostreams/AbstractClassError,concurrency/TaskChainCoalescer,common/AppBundleFingerprint}.swift \
         "$APP"/AltStore/Core/{Types/{ALTAppPermissions,AsyncManaged,Managed},Protocols/AppProtocol,Extensions/{Regex+Permissions,URL+Normalized}}.swift \
         "$APP"/SideStore/Utils/dignostics/errors/ErrorProcessing.swift "$APP"/SideStore/Views/MyApps/TextosDeRespaldo.swift "$APP"/AltStore/Types/ImportedAccount.swift \
         "$APP"/alestore/motor/Tests/FirmaPruebas/{Taller,Inventos}.swift; do
  [ -f "$x" ] || { echo "no está $x"; continue; }
  sed -E 's/^(@preconcurrency |@testable )?import (UIKit|CoreData|Network|Nuke|Firma|Minimuxer|UserNotifications)$/import Foundation/; s/^import CryptoKit$/import Crypto/' "$x" > "paquete/Sources/SideStore/$(basename "$x")"
done
# cómo se reconoce AleStore a sí misma
{ echo 'import Foundation'; sed -n '/^public extension String {/,$p' "$APP/Shared/Extensions/Bundle+AltStore.swift"; } > paquete/Sources/SideStore/IdDeAleStore.swift
grep -q isAltStoreAppID paquete/Sources/SideStore/IdDeAleStore.swift
sed -i '1i #if canImport(FoundationNetworking)\nimport FoundationNetworking\n#endif' paquete/Sources/SideStore/DownloadAppOperation.swift
sed -i '1i import Foundation' paquete/Sources/SideStore/VerificationError.swift
# aquí dentro están también las llaves inventadas: que solo vacíe lo de la app
sed -i 's/FileManager\.default\.temporaryDirectory/Mundo.raiz.appendingPathComponent("tmp")/' paquete/Sources/SideStore/ClearAppCacheOperation.swift
F=paquete/Sources/SideStore/FetchProvisioningProfilesOperation.swift
awk '/private func getPreferredBundleID\(/ { print "    private func getPreferredBundleID(for x: ALTApplication, team: ALTTeam) async -> String? { Mundo.actual.identificadorDeAntes(self.context.targetBundleIdentifier) }\n"; salta = 1 }
     /private func provisionAndFetchProfile\(/ { salta = 0 }
     !salta' "$F" > f.swift && mv f.swift "$F"
grep -q identificadorDeAntes "$F"
# Dónde avisan al mundo de mentira los que reparten los pasos: antes y después de cada uno, lo descargado antes de mirarlo, y lo firmado, que revisa también la
# tienda. Si uno de esos sitios cambia, aquí se nota: no se corre una prueba que ya no mira nada.
mete() { grep -q "$2" "paquete/Sources/SideStore/$1" || { echo "correr.sh: en $1 ya no está «$2»" >&2; exit 1; }; sed -i "s#$2#$3#" "paquete/Sources/SideStore/$1"; }
E=PipelineExecutor.swift
mete $E '^            try await self\.executeStep($' '            try await Mundo.actual.antesDelPaso(step, context); defer { Mundo.actual.despuesDelPaso() }; return &'
mete $E '^            operationProgress?\.step = title$' '&; Mundo.actual.dichos.append(title)'
mete $E '^                context\.targetAppBundle = downloadedAppBundle$' '&; try Mundo.actual.apuntarDescarga(appOperation, context)'
mete $E '^                context\.resignedAppBundle = resignedAppBundle$' '&; try Mundo.actual.segundaOpinion(context)'
# en Linux ese texto no se puede poner: es el que avisa a la pantalla
mete $E '^            self\.localizedAdditionalDescription = newValue$' ''
mete Recorrido.swift '(3, 2\.0)' '(3, 0.01)'
sed -Ei 's/#keyPath\(([A-Za-z.]+)\)/"\1"/' paquete/Sources/SideStore/InstallAppOperation.swift
cp "$AQUI"/Relleno/{App,Archivos,Ejecutor,Errores,Sistema,Portal,Telefono,Mundo,LlavesALaVista}.swift paquete/Sources/SideStore/
cp -R "$APP/alestore/motor/Tests/FirmaPruebas/Muestras" paquete/Sources/SideStore/
cp "$AQUI"/Pruebas/*.swift paquete/Tests/Flujo/

cat > paquete/Package.swift <<'FINSWIFT'
// swift-tools-version: 6.0
import PackageDescription
let kit: Target.Dependency = .product(name: "CodeSignKit", package: "CodeSignKit")
let package = Package(
    name: "flujo",
    dependencies: [
        .package(url: "https://github.com/mahee96/CodeSignKit", revision: "d0c67710fda9a2646b9e829cb2cf443892728371"),
        .package(url: "https://github.com/apple/swift-crypto.git", exact: "4.3.1"),
        .package(url: "https://github.com/SideStore/libdeflate", revision: "da6c7dae03b78dc71af973664575e4209786fbfe"),
    ],
    targets: [
        .target(name: "SideSign", dependencies: [kit, .product(name: "libdeflate", package: "libdeflate")]),
        .target(name: "SideBackup", dependencies: [.product(name: "Crypto", package: "swift-crypto")]),
        .executableTarget(name: "corte", dependencies: ["SideBackup"]),
        .target(name: "SideStore", dependencies: ["SideSign", "SideBackup", kit, .product(name: "Crypto", package: "swift-crypto"), .product(name: "CryptoExtras", package: "swift-crypto")], resources: [.copy("Muestras")]),
        .testTarget(name: "Flujo", dependencies: ["SideStore", "corte"]),
        .target(name: "AnisetteKit"),
        .target(name: "GSACryptoKit"),
        .target(name: "Portal", dependencies: [kit, "AnisetteKit", "GSACryptoKit"]),
        .testTarget(name: "Registro", dependencies: ["Portal"]),
    ],
    swiftLanguageModes: [.v5]
)
FINSWIFT
# Las cuentas, las llaves y los iPhone inventados se quedan en la carpeta de trabajo
export TMPDIR="$T/inventado"
rm -rf "$TMPDIR"; mkdir -p "$TMPDIR"
if [ -n "${SOLO_COMPILAR:-}" ]; then swift build --package-path paquete --build-tests; exit; fi
# hay un solo iPhone de mentira: las pruebas van de una en una
swift test --no-parallel --package-path paquete "$@"
