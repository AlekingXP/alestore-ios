import Foundation

// Perfil que quedó dentro del paquete al firmar. Dice lo que el perfil autoriza, no lo que la firma conserva.
struct PerfilInstalado {
    let nombre: String
    let patron: String
    let permisos: [String]
    let grupos: [String]

    var esComodin: Bool { patron.hasSuffix("*") }

    static let actual: PerfilInstalado? = leer()

    private static func leer() -> PerfilInstalado? {
        // El archivo es un sobre firmado que lleva un plist en texto; se recorta ese plist.
        guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
              let sobre = try? Data(contentsOf: url),
              let inicio = sobre.range(of: Data("<?xml".utf8)),
              let fin = sobre.range(of: Data("</plist>".utf8), in: inicio.lowerBound..<sobre.endIndex),
              let plist = try? PropertyListSerialization.propertyList(
                  from: sobre.subdata(in: inicio.lowerBound..<fin.upperBound), options: [], format: nil
              ) as? [String: Any],
              let permisos = plist["Entitlements"] as? [String: Any]
        else { return nil }

        let completo = permisos["application-identifier"] as? String ?? ""
        // El primer tramo es el prefijo del equipo y no hace falta enseñarlo.
        let patron = completo.split(separator: ".", maxSplits: 1).last.map { String($0) } ?? ""
        return PerfilInstalado(
            nombre: plist["Name"] as? String ?? "",
            patron: patron,
            permisos: permisos.keys.sorted(),
            grupos: permisos["com.apple.security.application-groups"] as? [String] ?? []
        )
    }
}
