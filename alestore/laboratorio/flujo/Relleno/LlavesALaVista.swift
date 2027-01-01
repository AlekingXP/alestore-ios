import CodeSignKit
import Foundation
import SideSign

// La llave con que se firma no puede acabar en ningún sitio que lea otra app, que se comparta o que entre en una copia. Aquí se busca en todos después de
// cada operación, por sus bytes y no por el nombre del archivo.

extension Mundo
{
    /// Lo que cada prueba de llaves cambia. Aparte, para no tocar el resto del mundo.
    struct Ajustes
    {
        /// AleStore no tiene apuntado el dato con que se cifra su llave.
        var sinMaquina = false
        /// Los dos ajustes que hacen que lo firmado acabe también en un IPA.
        var (exporta, mandaIPA) = (false, false)
        /// Lo que contesta la persona si un archivo quiere ocupar el lugar de AleStore, y las huellas que se le enseñaron.
        var confirma = true
        var preguntas: [String?] = []
        /// La ficha de la versión que se baja, si viene de una fuente.
        var version: AppVersion?
        /// Lo que había con llave cuando una operación terminó, antes de vaciar la carpeta temporal.
        var enTemporales: [String] = []
    }
    nonisolated(unsafe) private static var ajustes = Ajustes()
    
    static func olvidar()
    {
        self.ajustes = Ajustes()
        for x in ["aleStoresDeVerdad", "firmadasSinLlave"] { UserDefaults.standard.removeObject(forKey: x) }
    }
    
    var sinMaquina: Bool { get { Self.ajustes.sinMaquina } set { Self.ajustes.sinMaquina = newValue } }
    var exporta: Bool { get { Self.ajustes.exporta } set { Self.ajustes.exporta = newValue } }
    var mandaIPA: Bool { get { Self.ajustes.mandaIPA } set { Self.ajustes.mandaIPA = newValue } }
    var confirma: Bool { get { Self.ajustes.confirma } set { Self.ajustes.confirma = newValue } }
    var preguntas: [String?] { Self.ajustes.preguntas }
    var version: AppVersion? { get { Self.ajustes.version } set { Self.ajustes.version = newValue } }
    var enTemporales: [String] { get { Self.ajustes.enTemporales } set { Self.ajustes.enTemporales = newValue } }
    
    func confirmar(_ huella: String?) -> Bool
    {
        Self.ajustes.preguntas.append(huella)
        return self.confirma
    }
    
    /// Lo que DownloadAppOperation deja apuntado: el archivo, si lo que se baja es un IPA y no una carpeta, y la ficha de su versión.
    func apuntarDescarga(_ op: AppOperation, _ c: InstallAppOperationContext) throws
    {
        guard !(op.app is InstalledApp) else { return }
        let ipa = c.temporaryDirectory.appendingPathComponent("App.ipa")
        try FileManager.default.moveItem(at: FileManager.default.zipAppBundle(at: op.app.url!, compressionLevel: .none), to: ipa)
        if self.version?.sha256 == "la suya" { self.version?.sha256 = try Firma.huella(de: ipa) }
        (c.ipaURL, c.appVersion) = (ipa, self.version)
    }
    
    /// Un trozo del centro de cada llave privada de este mundo, tal cual y en base64. No sale por casualidad en otro archivo.
    private static let agujas: [(de: String, bytes: Data)] = {
        let suyas = cuentas.map { ($0.equipo.identifier, $0.llave) } + [("de fuera", Taller.otra)]
        return suyas.flatMap { nombre, x in
            let d = ASN1Helper.decodePEM(String(decoding: try! Data(contentsOf: x.clave), as: UTF8.self))!
            let trozo = Data(d[(d.count / 2) ..< (d.count / 2 + 48)])
            // en base64 un mismo trozo se escribe de tres maneras, según dónde caiga
            let escritos = (0 ..< 3).map { Data(Data(repeating: 0, count: $0) + trozo).base64EncodedString().dropFirst(4).dropLast(4) }
            return [(nombre, trozo)] + escritos.map { (nombre, Data($0.utf8)) }
        }
    }()
    
    /// Los archivos de una carpeta que llevan una llave privada a la vista, por su ruta. No cuenta lo que todavía no ha entrado al iPhone.
    func conLlave(_ carpeta: URL) -> [String]
    {
        return Firma.archivos(de: carpeta).filter { x in
            guard !x.hasPrefix("llegan/"), !x.hasPrefix("tmp/W.appex"), let datos = try? Data(contentsOf: carpeta.appendingPathComponent(x), options: .mappedIfSafe) else { return false }
            return Self.agujas.contains { datos.range(of: $0.bytes) != nil }
        }
    }
    
    /// Todo lo que hay en el iPhone, en la carpeta de AleStore, en Documentos y en la temporal.
    var llavesALaVista: [String] { self.conLlave(Self.raiz) }
}

extension FileManager
{
    var documentsDirectory: URL { Mundo.raiz.appendingPathComponent("Documents") }
    
    enum Compresion { case none }
    /// Un IPA de verdad, sin comprimir, que es como los hace la app. El escritor de SideSign no se compila aquí.
    func zipAppBundle(at app: URL, compressionLevel: Compresion) throws -> URL
    {
        let sitio = self.uniqueTemporaryURL(), carga = sitio.appendingPathComponent("Payload")
        defer { try? self.removeItem(at: sitio) }
        try self.createDirectory(at: carga, withIntermediateDirectories: true)
        try self.copyItem(at: app, to: carga.appendingPathComponent(app.lastPathComponent))
        let sale = app.deletingPathExtension().appendingPathExtension("ipa")
        try? self.removeItem(at: sale)
        guard try Taller.corre(["sh", "-c", "cd \"$1\" && zip -0 -qr \"$2\" Payload", "sh", sitio.path, sale.path]).bien else { throw CocoaError(.fileWriteUnknown) }
        return sale
    }
}

extension UserDefaults
{
    var isExportResignedAppEnabled: Bool { Mundo.actual.exporta }
    var preferResignedIPA: Bool { Mundo.actual.mandaIPA }
}
