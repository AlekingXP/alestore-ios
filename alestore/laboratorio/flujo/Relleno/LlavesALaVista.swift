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
        /// Lo que contesta la persona si un archivo quiere ocupar el lugar de AleStore, y las huellas que se le enseñaron.
        var confirma = true
        var huellasPreguntadas: [String?] = []
        /// El ajuste de comparar también cuánto mide el archivo. De fábrica, apagado.
        var miraElTamano = false
        /// La ficha de la versión que se baja, si viene de una fuente.
        var version: AppVersion?
        /// Mirar después de cada paso, y no solo al terminar. Es lento: lo piden las pruebas de llaves.
        var vigila = false
        /// Lo que había con llave en mitad de una operación, antes de vaciar la carpeta temporal.
        var enTemporales: [String] = []
    }
    nonisolated(unsafe) private static var ajustes = Ajustes()
    
    static func olvidar()
    {
        self.ajustes = Ajustes()
        for x in ["aleStoresDeVerdad", "firmadasSinLlave"] { UserDefaults.standard.removeObject(forKey: x) }
    }
    
    var sinMaquina: Bool { get { Self.ajustes.sinMaquina } set { Self.ajustes.sinMaquina = newValue } }
    var vigila: Bool { get { Self.ajustes.vigila } set { Self.ajustes.vigila = newValue } }
    var confirma: Bool { get { Self.ajustes.confirma } set { Self.ajustes.confirma = newValue } }
    var huellasPreguntadas: [String?] { Self.ajustes.huellasPreguntadas }
    var miraElTamano: Bool { get { Self.ajustes.miraElTamano } set { Self.ajustes.miraElTamano = newValue } }
    var version: AppVersion? { get { Self.ajustes.version } set { Self.ajustes.version = newValue } }
    var enTemporales: [String] { get { Self.ajustes.enTemporales } set { Self.ajustes.enTemporales = newValue } }
    
    func confirmar(_ huella: String?) -> Bool
    {
        Self.ajustes.huellasPreguntadas.append(huella)
        return self.confirma
    }
    
    /// Lo que DownloadAppOperation deja apuntado: el archivo, si lo que se baja es un IPA y no una carpeta, y la ficha de su versión.
    func apuntarDescarga(_ op: AppOperation, _ c: InstallAppOperationContext) throws
    {
        guard !(op.app is InstalledApp), op.app.url!.isFileURL else { return }
        let ipa = c.temporaryDirectory.appendingPathComponent("App.ipa")
        try FileManager.default.moveItem(at: FileManager.default.zipAppBundle(at: op.app.url!, compressionLevel: .none), to: ipa)
        if self.version?.sha256 == "la suya" { self.version?.sha256 = Firma.sha256(ipa.path)!.hex }
        if let x = self.version, x.version.isEmpty { x.version = c.targetAppBundle!.version }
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
