import Foundation
import Security

// Lo que el laboratorio de la app D le pide al iPhone de verdad. En Linux lo contesta una prueba (Fuentes/Pruebas/Logica/Telefono.swift).

extension Sistema {
    static var deEsteIPhone: Sistema {
        let carpetas = { (x: FileManager.SearchPathDirectory) in FileManager.default.urls(for: x, in: .userDomainMask)[0] }
        return Sistema(
            documentos: carpetas(.documentDirectory),
            biblioteca: carpetas(.libraryDirectory),
            grupo: { GrupoCompartido.carpetaAbierta },
            preferencias: Preferencias(suyas: .standard),
            preferenciasDelGrupo: { Preferencias.delGrupo },
            llavero: Llavero(),
            vista: { .deAhora }
        )
    }
}

extension Laboratorio {
    /// Lo que mira el widget: si los archivos que la app dejó en la carpeta compartida están enteros. Nada si no hay grupo o todavía no hay archivos.
    static func grupoEntero() -> Bool? {
        guard let carpeta = GrupoCompartido.carpetaAbierta, FileManager.default.fileExists(atPath: carpeta.appendingPathComponent(Manifiesto.archivo).path) else { return nil }
        return revisar(.grupo, en: carpeta, preferencias: Preferencias.delGrupo, conSemilla: false).bien
    }
}

struct Preferencias: Cajon {
    let suyas: UserDefaults
    /// Las de la carpeta compartida, si la firma la da.
    static var delGrupo: Preferencias? { GrupoCompartido.abierto.flatMap { UserDefaults(suiteName: $0.grupo) }.map { Preferencias(suyas: $0) } }

    func leer(_ clave: String) -> Data? { suyas.data(forKey: clave) }

    @discardableResult func poner(_ clave: String, _ x: Data?) -> Bool {
        suyas.set(x, forKey: clave)
        return suyas.synchronize()
    }
}

/// No entra en los respaldos de AleStore, y iOS lo conserva aunque se quite la app, mientras la firme el mismo equipo.
struct Llavero: Cajon {
    private func consulta(_ clave: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "prueba-d", kSecAttrAccount as String: clave]
    }

    func leer(_ clave: String) -> Data? {
        var x: CFTypeRef?
        let pide = consulta(clave).merging([kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]) { $1 }
        return SecItemCopyMatching(pide as CFDictionary, &x) == errSecSuccess ? x as? Data : nil
    }

    @discardableResult func poner(_ clave: String, _ x: Data?) -> Bool {
        guard let x = x else {
            let sale = SecItemDelete(consulta(clave) as CFDictionary)
            return sale == errSecSuccess || sale == errSecItemNotFound
        }
        let nuevo: [String: Any] = [kSecValueData as String: x, kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        let sale = SecItemUpdate(consulta(clave) as CFDictionary, nuevo as CFDictionary)
        if sale != errSecItemNotFound { return sale == errSecSuccess }
        return SecItemAdd(consulta(clave).merging(nuevo) { $1 } as CFDictionary, nil) == errSecSuccess
    }
}

extension Vista {
    static var deAhora: Vista {
        let biblioteca = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
        return Vista(
            ahora: Date(),
            version: versionDeLaApp,
            paquete: Bundle.main.bundleURL.deletingLastPathComponent().lastPathComponent,
            casa: ((try? FileManager.default.attributesOfItem(atPath: biblioteca.path))?[.systemFileNumber] as? NSNumber)?.uint64Value,
            arranque: arranqueDelIPhone(),
            sesion: sesionDeArranque(),
            vence: PerfilInstalado.actual?.vence,
            grupo: GrupoCompartido.abierto?.grupo
        )
    }

    static var versionDeLaApp: String {
        let dato = { (clave: String) in Bundle.main.object(forInfoDictionaryKey: clave) as? String ?? "" }
        return "\(dato("CFBundleShortVersionString")) (\(dato("CFBundleVersion")))"
    }

    private static func arranqueDelIPhone() -> Date? {
        var (x, cuanto) = (timeval(), MemoryLayout<timeval>.stride)
        guard sysctlbyname("kern.boottime", &x, &cuanto, nil, 0) == 0, x.tv_sec > 0 else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(x.tv_sec))
    }

    /// iOS puede no dejarlo leer. Entonces se compara la hora de arranque.
    private static func sesionDeArranque() -> String? {
        var cuanto = 0
        guard sysctlbyname("kern.bootsessionuuid", nil, &cuanto, nil, 0) == 0, cuanto > 1 else { return nil }
        var x = [CChar](repeating: 0, count: cuanto)
        guard sysctlbyname("kern.bootsessionuuid", &x, &cuanto, nil, 0) == 0 else { return nil }
        return String(cString: x)
    }
}

extension Resultado.Aparato {
    static var este: Resultado.Aparato {
        let so = ProcessInfo.processInfo.operatingSystemVersion
        #if targetEnvironment(simulator)
        let (modelo, simulador) = (ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] ?? "simulador", true)
        #else
        var x = utsname()
        uname(&x)
        let (modelo, simulador) = (withUnsafeBytes(of: &x.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }, false)
        #endif
        return Resultado.Aparato(modelo: modelo, ios: "\(so.majorVersion).\(so.minorVersion)" + (so.patchVersion > 0 ? ".\(so.patchVersion)" : ""), simulador: simulador)
    }
}

extension Alrededor {
    static var deAhora: Alrededor {
        // el de la app no cuenta: aquí interesa lo que dejó dicho otro proceso
        let suya = GrupoCompartido.lecturasDeOtros().last { $0.quien.hasSuffix(".widget") }
        return Alrededor(
            esSimulador: Resultado.Aparato.este.simulador,
            grupo: GrupoCompartido.abierto?.grupo,
            esElDelCodigo: GrupoCompartido.estado == .abreElDelCodigo,
            contador: GrupoCompartido.leerContador(),
            widget: suya.map { ($0.contador, $0.datos, $0.cuando) }
        )
    }
}

extension Resultado {
    static func deAhora(_ laboratorio: Laboratorio) -> Resultado {
        Resultado(
            laboratorio, .deAhora, hecho: Date(), identificador: Bundle.main.bundleIdentifier ?? "", version: "\(Vista.versionDeLaApp), \(commitDeAjustes)", aparato: .este,
            perfil: PerfilInstalado.actual.map { Perfil(vence: $0.vence, comodin: $0.esComodin, permisos: $0.permisos) }
        )
    }
}
