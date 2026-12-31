import CodeSignKit
import Foundation
import SideBackup
import SideSign

/// Un iPhone. Instala lo que la firma y el perfil permiten, abre lo que su perfil vigente autoriza y tiene una carpeta para cada app y otra para cada
/// grupo. Mira la firma con el lector de CodeSignKit, no con el del motor que se prueba.
final class Telefono: @unchecked Sendable
{
    struct Rechazo: Error, CustomStringConvertible
    {
        let description: String
        init(_ x: String) { self.description = x }
    }
    
    struct Parte
    {
        let id: String
        let permisos: [String: Any]
        let info: [String: Any]
        let perfil: ALTProvisioningProfile
        var grupos: [String] { self.permisos["com.apple.security.application-groups"] as? [String] ?? [] }
    }
    
    /// Por el identificador de la app: ella primero, y detrás sus extensiones.
    private(set) var apps: [String: [Parte]] = [:]
    private(set) var carpetas: [String: URL] = [:]
    /// El último perfil que entró de cada identificador. Al renovar, el de antes vence y solo cuenta este.
    private(set) var perfiles: [String: ALTProvisioningProfile] = [:]
    
    private static let grupoDeAleStore = "group.net.ale-king-xp.alestore"
    private static var raiz: URL { Mundo.raiz.appendingPathComponent("iPhone") }
    func carpeta(delGrupo g: String) -> URL { Self.raiz.appendingPathComponent("grupos").appendingPathComponent(g) }
    private func datos(_ id: String) -> URL { Self.raiz.appendingPathComponent("datos").appendingPathComponent(id) }
    
    /// Un error con que el iPhone rechaza lo siguiente que se le mande.
    var rechaza: String?
    
    func instalar(_ carpeta: URL) throws
    {
        if let x = self.rechaza { throw Rechazo(x) }
        let extensiones = ["PlugIns", "Extensions"].flatMap { x in
            ((try? FileManager.default.contentsOfDirectory(at: carpeta.appendingPathComponent(x), includingPropertiesForKeys: nil)) ?? []).filter { $0.pathExtension == "appex" }
        }
        let partes = try ([carpeta] + extensiones.sorted { $0.path < $1.path }).map(Self.leer)
        for p in partes
        {
            guard p.id == partes[0].id || p.id.hasPrefix(partes[0].id + ".") else { throw Rechazo("AppexBundleIDNotPrefixed: \(p.id)") }
            guard p.perfil.expirationDate > Date() else { throw Rechazo("0xe8008011 \(p.id)") }
            guard p.permisos["application-identifier"] as? String == "\(p.perfil.teamIdentifier).\(p.id)" else { throw Rechazo("0xe8008015 \(p.id): \(p.permisos["application-identifier"] ?? "sin identificador")") }
            try Self.autoriza(p, p.perfil)
        }
        if let ya = self.apps[partes[0].id]?[0], ya.perfil.teamIdentifier != partes[0].perfil.teamIdentifier { throw Rechazo("MismatchedApplicationIdentifierEntitlement: \(ya.id) es de otro equipo") }
        let suya = Self.raiz.appendingPathComponent("apps").appendingPathComponent(partes[0].id + ".app")
        try FileManager.default.createDirectory(at: suya.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: carpeta, to: suya, shouldReplace: true)
        (self.apps[partes[0].id], self.carpetas[partes[0].id]) = (partes, suya)
        for p in partes { self.perfiles[p.id] = p.perfil }
        for x in ["Documents", "Library"].map(self.datos(partes[0].id).appendingPathComponent) + partes.flatMap(\.grupos).map(self.carpeta(delGrupo:)) { try FileManager.default.createDirectory(at: x, withIntermediateDirectories: true) }
        self.vaciarSinUso()
    }
    
    func instalarPerfil(_ x: ALTProvisioningProfile) { self.perfiles[x.bundleIdentifier] = x }
    
    func desinstalar(_ id: String)
    {
        (self.apps[id], self.carpetas[id]) = (nil, nil)
        try? FileManager.default.removeItem(at: self.datos(id))
        self.vaciarSinUso()
    }
    
    /// Abre la app y sus extensiones con el perfil que hay ahora. Lanza por qué no, si no abre.
    func abrir(_ id: String) throws
    {
        guard let partes = self.apps[id] else { throw Rechazo("\(id) no está instalada") }
        for p in partes
        {
            guard let perfil = self.perfiles[p.id], perfil.expirationDate > Date() else { throw Rechazo("\(p.id) no tiene perfil vigente") }
            try Self.autoriza(p, perfil)
        }
        if id.contains("net.ale-king-xp.alestore"), !partes[0].grupos.contains(where: { $0.contains(Self.grupoDeAleStore) }) { throw Rechazo("AleStore no encuentra su grupo") }
    }
    
    /// La app guarda un número en la carpeta de su grupo.
    func escribir(_ n: Int, desde id: String) throws
    {
        try self.abrir(id)
        guard let g = self.apps[id]![0].grupos.first else { throw Rechazo("App Group missing") }
        try Data("\(n)".utf8).write(to: self.carpeta(delGrupo: g).appendingPathComponent("numero"))
    }
    
    /// Y otro en la suya, que no ve nadie más.
    func guardar(_ n: Int, en id: String) throws
    {
        try self.abrir(id)
        try Data("\(n)".utf8).write(to: self.datos(id).appendingPathComponent("Documents/numero"))
    }
    
    private static func numero(_ x: URL) -> Int? { (try? Data(contentsOf: x.appendingPathComponent("numero"))).flatMap { Int(String(decoding: $0, as: UTF8.self)) } }
    func guardado(_ id: String) -> Int? { Self.numero(self.datos(id).appendingPathComponent("Documents")) }
    /// Lo que lee en su grupo cada extensión, por orden.
    func leen(_ id: String) -> [Int?] { (self.apps[id] ?? []).dropFirst().map { $0.grupos.first.flatMap { Self.numero(self.carpeta(delGrupo: $0)) } } }
    /// Lo que hay en la carpeta de cada grupo.
    var compartido: [String: Int]
    {
        let grupos = (try? FileManager.default.contentsOfDirectory(atPath: Self.raiz.appendingPathComponent("grupos").path)) ?? []
        return grupos.reduce(into: [:]) { $0[$1] = Self.numero(self.carpeta(delGrupo: $1)) }
    }
    func grupos(_ id: String) -> [[String]] { (self.apps[id] ?? []).map { $0.grupos.sorted() } }
    func permisos(_ id: String) -> [String: Any] { self.apps[id]?.first?.permisos ?? [:] }
    
    // MARK: El ayudante de respaldos, que entra un momento con el identificador de la app
    
    func esElAyudante(_ id: String) -> Bool { (self.apps[id]?[0].info["UTExportedTypeDeclarations"] as? [[String: Any]])?.contains { $0["UTTypeDescription"] as? String == "SideStore Backup App" } == true }
    
    /// La app que atiende este enlace, si alguna lo dice en su Info.plist.
    func quienAbre(_ url: URL) -> String?
    {
        return self.apps.first { ($0.value[0].info["CFBundleURLTypes"] as? [[String: Any]] ?? []).contains { ($0["CFBundleURLSchemes"] as? [String])?.contains { $0.lowercased() == url.scheme?.lowercased() } == true } }?.key
    }
    
    /// Corre el código del ayudante con la carpeta de la app a la que sustituye. Sin el grupo de AleStore no arranca, y la app de verdad no contesta.
    func atender(_ url: URL, en id: String) async throws
    {
        let grupos = self.apps[id]![0].grupos
        try self.abrir(id)
        guard self.esElAyudante(id), grupos.contains(where: { $0.contains(Self.grupoDeAleStore) }) else { throw OperationError.timedOut }
        let abierta = Abierta(id: id, grupos: grupos, datos: self.datos(id)) { [unowned self] in grupos.contains($0) ? self.carpeta(delGrupo: $0) : nil }
        if url.host == "backup" { try await Ayudante.respaldar(abierta) } else { try await Ayudante.restaurar(abierta) }
    }
    
    // MARK: Por dentro
    
    /// iOS borra la carpeta de un grupo cuando ya no queda ninguna app que lo tenga.
    private func vaciarSinUso()
    {
        let enUso = Set(self.apps.values.flatMap { $0.flatMap(\.grupos) }).union([Mundo.actual.grupoDeAleStore])
        for g in (try? FileManager.default.contentsOfDirectory(atPath: Self.raiz.appendingPathComponent("grupos").path)) ?? [] where !enUso.contains(g) { try? FileManager.default.removeItem(at: self.carpeta(delGrupo: g)) }
    }
    
    private static func plist(_ x: Data) -> [String: Any] { (try? PropertyListSerialization.propertyList(from: x, options: [], format: nil)) as? [String: Any] ?? [:] }
    
    private static func leer(_ carpeta: URL) throws -> Parte
    {
        let info = Self.plist(try Data(contentsOf: carpeta.appendingPathComponent("Info.plist")))
        guard let id = info["CFBundleIdentifier"] as? String, let exe = info["CFBundleExecutable"] as? String else { throw Rechazo("\(carpeta.lastPathComponent) sin identificador") }
        guard let datos = try? Data(contentsOf: carpeta.appendingPathComponent("embedded.mobileprovision")) else { throw Rechazo("0xe8008015 \(id): sin perfil") }
        let permisos = Self.plist(Data(try MachOParser.entitlements(at: carpeta.appendingPathComponent(exe)).utf8))
        return Parte(id: id, permisos: permisos, info: info, perfil: try ALTProvisioningProfile(data: datos))
    }
    
    /// Todo lo que pide la firma tiene que estar en el perfil. Es la regla de Apple (TN3125).
    private static func autoriza(_ p: Parte, _ perfil: ALTProvisioningProfile) throws
    {
        let da = perfil.entitlements as [String: Any]
        for (clave, pide) in p.permisos.sorted(by: { $0.key < $1.key }) where !Self.cabe(pide, da[clave]) { throw Rechazo("0xe8008016 \(p.id): su perfil no autoriza \(clave)") }
    }
    
    private static func cabe(_ pide: Any, _ da: Any?) -> Bool
    {
        if let x = pide as? Bool { return !x || da as? Bool == true }
        if let x = pide as? [String]
        {
            let y = da as? [String] ?? (da as? String).map { [$0] } ?? []
            return x.allSatisfy { uno in y.contains { Self.cabe(uno, $0) } }
        }
        guard let x = pide as? String, let y = da as? String else { return false }
        return x == y || (y.hasSuffix("*") && x.hasPrefix(y.dropLast()))
    }
}
