// swift-tools-version: 6.0
// El motor de firma de la app, solo, para probarlo sin compilar la app ni tener un iPhone. En un Mac o en Linux:
//   swift test
// El código es el de SideStore/Core/Firma: Sources/Firma es un enlace. CodeSignKit va en la revisión que fija el proyecto de Xcode.
import PackageDescription

let package = Package(
    name: "motor",
    platforms: [.macOS(.v13), .iOS(.v15)],
    dependencies: [
        .package(url: "https://github.com/mahee96/CodeSignKit", revision: "d0c67710fda9a2646b9e829cb2cf443892728371"),
        .package(url: "https://github.com/apple/swift-crypto.git", exact: "4.3.1"), // la que ya usa CodeSignKit; en Linux ocupa el sitio de CryptoKit y Security
    ],
    targets: [
        .target(name: "Firma", dependencies: [.product(name: "CodeSignKit", package: "CodeSignKit"), .product(name: "Crypto", package: "swift-crypto"), .product(name: "CryptoExtras", package: "swift-crypto")]),
        .executableTarget(name: "medir", dependencies: ["Firma"]), // solo para medir: no va en la app
        .testTarget(name: "FirmaPruebas", dependencies: ["Firma"], resources: [.copy("Contrato"), .copy("Muestras")]),
    ]
)
