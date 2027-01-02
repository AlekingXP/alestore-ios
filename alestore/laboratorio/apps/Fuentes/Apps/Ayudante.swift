import SwiftUI

// El ayudante de respaldos de AleStore, con su motor de verdad y sin sus pantallas ni sus enlaces. Solo para el laboratorio.

extension Bundle {
    static let baseAltStoreAppGroupID = "group.com.ejemplo.alestorelab"
    var appGroups: [String] { self.object(forInfoDictionaryKey: "ALTAppGroups") as? [String] ?? [] }
    var altstoreAppGroup: String? { GruposDeRespaldo.elDeAleStore(Bundle.baseAltStoreAppGroupID, entre: self.appGroups) }
}

@main
struct Ayudante: App {
    init() {
        let a = ProcessInfo.processInfo.arguments
        guard a.contains("-guarda") || a.contains("-restaura") else { return }
        Task.detached {
            await Faena.hacer(a)
            exit(0)
        }
    }

    var body: some Scene { WindowGroup { Text("Ayudante de laboratorio") } }
}

enum Faena {
    /// Cada dominio de ajustes de la app y de sus grupos, con su archivo.
    static func dominios() -> [(dominio: String, archivo: URL)] {
        var carpetas = [FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]]
        for g in Bundle.main.appGroups where g != Bundle.main.altstoreAppGroup {
            if let c = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: g) { carpetas.append(c.appendingPathComponent("Library")) }
        }
        return carpetas.flatMap { c -> [(String, URL)] in
            let p = c.appendingPathComponent("Preferences")
            return ((try? FileManager.default.contentsOfDirectory(atPath: p.path)) ?? []).filter { $0.hasSuffix(".plist") }.sorted().map { (String($0.dropLast(6)), p.appendingPathComponent($0)) }
        }
    }

    static func deArchivo(_ x: URL) -> [String: Any] {
        (try? Data(contentsOf: x)).flatMap { try? PropertyListSerialization.propertyList(from: $0, format: nil) } as? [String: Any] ?? [:]
    }

    static func deIOS(_ dominio: String) -> [String: Any] {
        CFPreferencesCopyMultiple(nil, dominio as CFString, kCFPreferencesCurrentUser, kCFPreferencesAnyHost) as? [String: Any] ?? [:]
    }

    static func huella(_ x: [String: Any]) -> String {
        x.keys.sorted().map { k in "\(k)=\((x[k] as? Data).map { String(decoding: $0.prefix(24), as: UTF8.self) } ?? String(describing: x[k]!).prefix(24).description)" }.joined(separator: ",").replacingOccurrences(of: "\n", with: " ")
    }

    static func dice(_ cuando: String) {
        for (d, f) in dominios() {
            let (a, b) = (deArchivo(f), deIOS(d))
            let iguales = NSDictionary(dictionary: a).isEqual(to: b)
            print("AYUDANTE \(cuando) \(d): \(iguales ? "iguales" : "DISTINTOS") archivo[\(huella(a).prefix(160))]\(iguales ? "" : " ios[\(huella(b).prefix(160))]")")
        }
    }

    /// Le dice a iOS, por su puerta, lo que quedó en cada archivo de ajustes.
    static func publica() {
        for (d, f) in dominios() {
            let valores = deArchivo(f)
            let hay = CFPreferencesCopyKeyList(d as CFString, kCFPreferencesCurrentUser, kCFPreferencesAnyHost) as? [String] ?? []
            CFPreferencesSetMultiple(valores as CFDictionary, hay.filter { valores[$0] == nil } as CFArray, d as CFString, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
            let pudo = CFPreferencesSynchronize(d as CFString, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
            print("AYUDANTE publicó \(d): \(valores.count) claves, sincronizó \(pudo)")
        }
    }

    static func hacer(_ a: [String]) async {
        let guarda = a.contains("-guarda")
        if a.contains("-mira") { dice("antes") }
        var c = URLComponents(string: "sidebackup://\(guarda ? "backup" : "restore")")!
        let pedido = UUID().uuidString
        c.queryItems = [URLQueryItem(name: "pedido", value: pedido)] + (guarda ? [] : [URLQueryItem(name: "elegido", value: "1")])
        do {
            let empieza = Date()
            let h = try await BackupEngine.shared.atender(BackupEngine.Orden(c)!)
            if guarda {
                let (respaldos, app) = (try BackupEngine.carpetaDeRespaldos(), Bundle.main.bundleIdentifier!)
                _ = try Respaldo.confirmar(respaldos, app: app, pedido: pedido, grupos: Bundle.main.appGroups.filter { $0 != Bundle.main.altstoreAppGroup })
            }
            print("AYUDANTE \(guarda ? "guardó" : "restauró") en \(String(format: "%.2f", Date().timeIntervalSince(empieza))) s: \(h.omitidos.count) omitidos, entera \(String(describing: h.entera))")
            for x in h.omitidos.prefix(12) { print("AYUDANTE   \(x.necesario ? "FALTA" : "sin copiar") \(x.ruta): \(x.porque)") }
        } catch { print("AYUDANTE falló: \(error)") }
        if a.contains("-publica") { publica() }
        guard a.contains("-mira") else { return }
        var van = 0.0
        for s in [0.0, 0.5, 1, 2, 4, 8, 14] {
            Thread.sleep(forTimeInterval: s - van)
            van = s
            dice("a los \(s) s")
        }
    }
}
