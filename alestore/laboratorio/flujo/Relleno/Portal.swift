import Foundation
import SideSign

/// El portal de Apple, en memoria. Contesta en lo que la app le pide: identificadores, capacidades, grupos y perfiles. Sus reglas son las que Apple
/// tiene escritas y las que se ven al usarlo; no es Apple, así que lo que salga bien aquí falta verlo allí.
final class Portal: @unchecked Sendable
{
    /// Una respuesta del portal, como la da SideSign.
    private static func no(_ que: String) -> Error { ServerError.underlyingError(code: 35, message: que) }
    
    private struct Cuenta
    {
        var ids: [ALTAppID] = []
        var grupos: [ALTAppGroup] = []
        var asignados: [String: [String]] = [:]
    }
    
    private let candado = NSLock()
    private var cuentas: [String: Cuenta] = [:]
    private var anotado: [String] = []
    private var cuantos = 0
    
    /// Capacidades que Apple no deja activar, las que activa y luego no pone en el perfil, y grupos que ya son de otra persona.
    var (rechaza, calla, ajenos): (Set<String>, Set<String>, Set<String>) = ([], [], [])
    /// Grupos que acepta unir a un identificador y luego no pone en su perfil.
    var callaGrupos: Set<String> = []
    /// Grupos que están en la cuenta y Apple no deja unir a ningún identificador.
    var noUne: Set<String> = []
    /// Cuántas preguntas más contesta Apple antes de que se corte la conexión. Sin número, todas.
    var quedan: Int?
    /// Y cuál de las que vienen es la única que falla: la conexión vuelve enseguida, y lo que sigue no se entera.
    var fallaSolo: Int?
    
    func llamada() throws
    {
        try self.candado.withLock {
            if let n = self.fallaSolo
            {
                self.fallaSolo = n > 0 ? n - 1 : nil
                if n == 0 { throw URLError(.networkConnectionLost) }
            }
            guard let q = self.quedan else { return }
            guard q > 0 else { throw URLError(.notConnectedToInternet) }
            self.quedan = q - 1
        }
    }
    /// Lo que duran los perfiles que da.
    var dias = 6.0
    
    /// Lo que se le pidió desde la última vez que se miró.
    func pedidos() -> [String] { self.candado.withLock { defer { self.anotado = [] }; return self.anotado } }
    func ids(_ equipo: ALTTeam) -> [ALTAppID] { self.candado.withLock { self.cuentas[equipo.identifier]?.ids ?? [] } }
    func grupos(_ equipo: ALTTeam) -> [ALTAppGroup] { self.candado.withLock { self.cuentas[equipo.identifier]?.grupos ?? [] } }
    
    /// Lo que pone cada capacidad en el perfil, por su nombre en el portal. Escrito aquí aparte, sin mirar la tabla de la app.
    private static let pone: [String: (clave: String, valor: [String: Any])] = [
        "HK421J6T7P": ("com.apple.developer.healthkit", ["true": true]),
        "homeKit": ("com.apple.developer.homekit", ["true": true]),
        "dataProtection": ("com.apple.developer.default-data-protection", ["complete": "NSFileProtectionComplete", "unlessopen": "NSFileProtectionCompleteUnlessOpen"]),
        "WC421J6T7P": ("com.apple.external-accessory.wireless-configuration", ["true": true]),
        "IAD53UNK2F": ("inter-app-audio", ["true": true]),
        "push": ("aps-environment", ["true": "development"])
    ]
    private static let grupo = "APG3427HIY"
    private static let gratis: Set<String> = [grupo, "HK421J6T7P", "homeKit", "dataProtection", "WC421J6T7P", "IAD53UNK2F", "inAppPurchase", "gameCenter"]
    
    private func nuevo(_ prefijo: String) -> String { self.cuantos += 1; return prefijo + "\(self.cuantos)" }
    
    func registrar(id: String, nombre: String, _ equipo: ALTTeam) throws -> ALTAppID
    {
        return try self.candado.withLock {
            self.anotado.append("id \(id)")
            if self.cuentas.contains(where: { $0.key != equipo.identifier && $0.value.ids.contains { $0.bundleIdentifier == id } }) { throw Self.no("Ese identificador es de otra cuenta.") }
            if equipo.type == .free, self.cuentas[equipo.identifier, default: .init()].ids.count >= 10 { throw DeveloperPortalError.maximumAppIDLimitReached(cause: "10 App IDs") }
            let x = ALTAppID(identifier: self.nuevo("ID"), name: nombre, bundleIdentifier: id, expirationDate: Date(timeIntervalSinceNow: 7 * 86400))
            self.cuentas[equipo.identifier, default: .init()].ids.append(x)
            return x
        }
    }
    
    func activar(_ features: [ALTFeature: String], en id: ALTAppID, _ equipo: ALTTeam) throws -> ALTAppID
    {
        return try self.candado.withLock {
            self.anotado.append("activar \(features.map { "\($0.key.rawValue)=\($0.value)" }.sorted().joined(separator: ","))")
            for (f, valor) in features where valor != "false"
            {
                if self.rechaza.contains(f.rawValue) { throw Self.no("Apple no deja activar \(f.rawValue).") }
                if equipo.type == .free, !Self.gratis.contains(f.rawValue) { throw Self.no("\(f.rawValue) no se da a una cuenta gratuita.") }
            }
            guard let i = self.cuentas[equipo.identifier]?.ids.firstIndex(where: { $0.identifier == id.identifier }) else { throw Self.no("No existe ese identificador.") }
            self.cuentas[equipo.identifier]!.ids[i].features.merge(features) { $1 }
            return self.cuentas[equipo.identifier]!.ids[i]
        }
    }
    
    func registrar(grupo: String, nombre: String, _ equipo: ALTTeam) throws -> ALTAppGroup
    {
        return try self.candado.withLock {
            self.anotado.append("grupo \(grupo)")
            let deOtra = self.cuentas.contains { $0.key != equipo.identifier && $0.value.grupos.contains { $0.identifier == grupo } }
            if self.ajenos.contains(grupo) || deOtra { throw Self.no("Ese grupo ya es de otra cuenta.") }
            let x = ALTAppGroup(name: nombre, identifier: grupo, groupID: self.nuevo("G"))
            self.cuentas[equipo.identifier, default: .init()].grupos.append(x)
            return x
        }
    }
    
    func asignar(_ grupos: [ALTAppGroup], a id: ALTAppID, _ equipo: ALTTeam) throws
    {
        try self.candado.withLock {
            self.anotado.append("asignar \(grupos.map(\.identifier).sorted().joined(separator: ","))")
            let hay = Set((self.cuentas[equipo.identifier]?.grupos ?? []).map(\.identifier))
            if let x = grupos.first(where: { !hay.contains($0.identifier) }) { throw DeveloperPortalError.appGroupDoesNotExist(x.identifier) }
            if grupos.contains(where: { self.noUne.contains($0.identifier) }) { throw Self.no("No se puede unir ese grupo.") }
            self.cuentas[equipo.identifier, default: .init()].asignados[id.identifier] = grupos.map(\.identifier)
        }
    }
    
    /// Quita un grupo de la cuenta, como si la persona lo borrara en la página de Apple.
    func borrar(grupo: String, _ equipo: ALTTeam)
    {
        self.candado.withLock {
            self.cuentas[equipo.identifier]?.grupos.removeAll { $0.identifier == grupo }
            for k in (self.cuentas[equipo.identifier]?.asignados ?? [:]).keys { self.cuentas[equipo.identifier]!.asignados[k]!.removeAll { $0 == grupo } }
        }
    }
    
    /// El perfil trae lo que el identificador tiene activado, nada más.
    func perfil(_ id: ALTAppID, _ cuenta: Mundo.Cuenta) throws -> ALTProvisioningProfile
    {
        let (features, asignados) = try self.candado.withLock { () throws -> ([ALTFeature: String], [String]) in
            guard let c = self.cuentas[cuenta.equipo.identifier], let x = c.ids.first(where: { $0.identifier == id.identifier }) else { throw Self.no("No existe ese identificador.") }
            return (x.features, c.asignados[id.identifier] ?? [])
        }
        var mas: [String: Any] = [:]
        for (f, valor) in features where valor != "false" && !self.calla.contains(f.rawValue)
        {
            if f.rawValue == Self.grupo { mas["com.apple.security.application-groups"] = asignados.filter { !self.callaGrupos.contains($0) } }
            else if let x = Self.pone[f.rawValue] { mas[x.clave] = x.valor[valor] ?? true }
        }
        return try cuenta.perfil(id.bundleIdentifier, mas, dias: self.dias)
    }
}

/// Con los nombres que usa la app.
public final class DeveloperPortalProxy: @unchecked Sendable
{
    public static let shared = DeveloperPortalProxy()
    public static var currentDeviceType: ALTDeviceType { .iPhone }
    private var portal: Portal
    {
        get throws
        {
            try Mundo.actual.portal.llamada()
            return Mundo.actual.portal
        }
    }
    
    public func fetchAppIDs(for team: ALTTeam) async throws -> [ALTAppID] { try self.portal.ids(team) }
    public func fetchAppGroups(for team: ALTTeam) async throws -> [ALTAppGroup] { try self.portal.grupos(team) }
    public func addAppID(name: String, bundleIdentifier: String, team: ALTTeam) async throws -> ALTAppID { try self.portal.registrar(id: bundleIdentifier, nombre: name, team) }
    public func updateAppID(_ appID: ALTAppID, team: ALTTeam) async throws -> ALTAppID { try self.portal.activar(appID.features, en: appID, team) }
    public func addAppGroup(name: String, groupIdentifier: String, team: ALTTeam) async throws -> ALTAppGroup { try self.portal.registrar(grupo: groupIdentifier, nombre: name, team) }
    public func assignAppID(_ appID: ALTAppID, to groups: [ALTAppGroup], team: ALTTeam) async throws { try self.portal.asignar(groups, a: appID, team) }
    public func downloadProvisioningProfile(for appID: ALTAppID, deviceType: ALTDeviceType, team: ALTTeam) async throws -> ALTProvisioningProfile { try self.portal.perfil(appID, Mundo.actual.cuenta) }
}
