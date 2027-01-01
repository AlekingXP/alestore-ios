import Foundation

// El almacén compartido, visto desde la app y desde cada una de sus extensiones.
// Al firmar, el grupo puede quedar con otro nombre. Por eso se prueban todos los que la app puede conocer y se dice cuál abre.
enum GrupoCompartido {
    struct Nombre: Codable, Equatable, Identifiable {
        let origen: String
        let grupo: String
        let abre: Bool
        var id: String { origen + " " + grupo }
    }

    enum Estado: String, Codable {
        case abreElDelCodigo, soloAbreElDeLaFirma, ningunoAbre
    }

    // Lo que vio cada proceso. Se guarda en la carpeta del grupo: si la app encuentra la de su widget, los dos entran a la misma.
    struct Lectura: Codable, Identifiable {
        let quien: String
        let contador: Int
        let cuando: Date
        let nombres: [Nombre]
        /// Si los archivos que la app dejó en la carpeta estaban enteros. Solo lo mira el widget de D.
        var datos: Bool?
        var id: String { quien }
    }

    static var letra: String {
        Bundle.main.object(forInfoDictionaryKey: "AleEscenario") as? String ?? ""
    }

    private static let yo = Bundle.main.bundleIdentifier ?? "desconocido"

    static let nombres: [Nombre] = {
        // Va compilado, como en una app real: AleStore lo busca dentro del programa cuando el paquete llega sin firma.
        // construir.sh escribe grupoDeAjustes en generado/Ajustes.swift.
        let conocidos: [(String, [String])] = [
            ("Código", [grupoDeAjustes]),
            // Aquí dejan el nombre definitivo AleStore y SideStore.
            ("Info.plist", Bundle.main.object(forInfoDictionaryKey: "ALTAppGroups") as? [String] ?? []),
            ("Perfil", PerfilInstalado.actual?.grupos ?? []),
        ]
        return conocidos.flatMap { origen, grupos in
            grupos.filter { !$0.isEmpty }.map { Nombre(origen: origen, grupo: $0, abre: carpeta(de: $0) != nil) }
        }
    }()

    static let abierto = nombres.first { $0.abre }

    static var estado: Estado {
        guard let abierto = abierto else { return .ningunoAbre }
        return abierto.origen == "Código" ? .abreElDelCodigo : .soloAbreElDeLaFirma
    }

    // UserDefaults(suiteName:) da un objeto aunque falte el permiso; en iOS solo la carpeta del grupo lo delata.
    private static func carpeta(de grupo: String) -> URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: grupo)
    }

    static var carpetaAbierta: URL? { abierto.flatMap { carpeta(de: $0.grupo) } }

    private static var almacen: UserDefaults? {
        abierto.flatMap { UserDefaults(suiteName: $0.grupo) }
    }

    // Una clave por escenario: C, D y F usan el mismo grupo y no deben pisarse.
    private static var clave: String { "contador." + letra }

    // nil quiere decir que no hay grupo, para no confundirlo con un contador en cero.
    static func leerContador() -> Int? {
        almacen?.integer(forKey: clave)
    }

    static func sumarUno() -> Int? {
        guard let almacen = almacen else { return nil }
        let nuevo = almacen.integer(forKey: clave) + 1
        almacen.set(nuevo, forKey: clave)
        return nuevo
    }

    private static var lugarDeLecturas: URL? {
        carpetaAbierta?.appendingPathComponent("lecturas-" + letra, isDirectory: true)
    }

    // Lee el contador y deja dicho, en la carpeta del grupo, qué leyó este proceso.
    @discardableResult
    static func leerYAnotar(datos: Bool? = nil) -> Int? {
        guard let contador = leerContador(), let lugar = lugarDeLecturas else { return nil }
        let lectura = Lectura(quien: yo, contador: contador, cuando: Date(), nombres: nombres, datos: datos)
        try? FileManager.default.createDirectory(at: lugar, withIntermediateDirectories: true)
        try? JSONEncoder().encode(lectura).write(to: lugar.appendingPathComponent(yo + ".json"), options: .atomic)
        return contador
    }

    // Lo que anotaron los demás procesos en esta misma carpeta.
    static func lecturasDeOtros() -> [Lectura] {
        guard let lugar = lugarDeLecturas,
              let archivos = try? FileManager.default.contentsOfDirectory(at: lugar, includingPropertiesForKeys: nil)
        else { return [] }
        return archivos
            .compactMap { try? JSONDecoder().decode(Lectura.self, from: Data(contentsOf: $0)) }
            .filter { $0.quien != yo }
            .sorted { $0.quien < $1.quien }
    }
}
