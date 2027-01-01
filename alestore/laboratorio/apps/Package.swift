// swift-tools-version: 5.9
// La lógica de la app D, sin pantallas, para probarla en Linux o en un Mac sin Xcode: ./probar-logica.sh
// Las apps no se construyen con esto: salen de project.yml.
import PackageDescription

let package = Package(
    name: "laboratorio",
    targets: [
        .systemLibrary(name: "CSQLite", path: "Fuentes/Linux/CSQLite"),
        .target(
            name: "Laboratorio",
            dependencies: [.target(name: "CSQLite", condition: .when(platforms: [.linux]))],
            path: "Fuentes",
            exclude: ["Apps", "Comun", "Extensiones", "Pruebas", "Linux/CSQLite"],
            sources: ["Laboratorio", "Linux"],
            // sin esto, resumir los archivos de 5 MB con el SHA-256 de Linux tarda minutos
            swiftSettings: [.unsafeFlags(["-O"])]
        ),
        .testTarget(name: "LaboratorioPruebas", dependencies: ["Laboratorio"], path: "Fuentes/Pruebas/Logica"),
    ]
)
