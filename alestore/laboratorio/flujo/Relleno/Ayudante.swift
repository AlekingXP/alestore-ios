import Foundation

// Lo que el ayudante de respaldos toma de iOS cuando está abierto: quién es, qué grupos lleva en su firma y dónde guarda la app a la que sustituye.

public struct Abierta: Sendable
{
    let id: String
    let grupos: [String]
    let datos: URL
    let carpeta: @Sendable (String) -> URL?
    
    public init(id: String, grupos: [String], datos: URL, carpeta: @escaping @Sendable (String) -> URL?)
    {
        (self.id, self.grupos, self.datos, self.carpeta) = (id, grupos, datos, carpeta)
    }
}

public enum Ayudante
{
    nonisolated(unsafe) static var abierta: Abierta!
    
    /// Los archivos que iOS no deja leer, por su nombre. Lo dice el disco y no los permisos: quien corre esto como root los lee todos.
    public static func cerrar(_ nombres: Set<String>)
    {
        BackupEngine.disco.copiar = { de, a in
            if nombres.contains(de.lastPathComponent) { throw CocoaError(.fileReadNoPermission) }
            try FileManager.default.copyItem(at: de, to: a)
        }
    }
    
    /// Lo que hace SideBackupApp con el enlace que le llega.
    public static func atender(_ url: URL, _ x: Abierta) async throws
    {
        self.abierta = x
        guard let orden = URLComponents(url: url, resolvingAgainstBaseURL: false).flatMap({ BackupEngine.Orden($0) }) else { throw CocoaError(.coderInvalidValue) }
        try await BackupEngine.shared.atender(orden)
    }
}

extension Bundle
{
    var appGroups: [String] { Ayudante.abierta.grupos }
    var altstoreAppGroup: String? { GruposDeRespaldo.elDeAleStore("group.net.ale-king-xp.alestore", entre: self.appGroups) }
}

extension FileManager
{
    func containerURL(forSecurityApplicationGroupIdentifier g: String) -> URL? { Ayudante.abierta.carpeta(g) }
    
    /// En un iPhone, replaceItemAt sirve también cuando no había nada que reemplazar. En Linux falla.
    func reemplazar(_ a: URL, withItemAt b: URL) throws -> URL?
    {
        if self.fileExists(atPath: a.path) { try self.removeItem(at: a) }
        try self.moveItem(at: b, to: a)
        return a
    }
}

typealias ErrorUserInfoKey = String

final class ConsoleLog: Sendable { static func getConsoleLog() throws -> ConsoleLog { ConsoleLog() } }
func debugLog(_ x: ConsoleLog, _ s: @autoclosure () -> String) {}
func verboseLog(_ x: ConsoleLog, _ s: @autoclosure () -> String) {}
