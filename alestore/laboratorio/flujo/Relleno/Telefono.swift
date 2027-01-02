import CodeSignKit
import Foundation
import SideBackup
import SideSign

/// Un iPhone. Instala lo que la firma y el perfil permiten, abre lo que su perfil vigente autoriza y tiene una carpeta para cada app y otra para cada
/// grupo. Comprueba la firma, sello por sello, con el lector de CodeSignKit y no con el del motor que se prueba.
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
        let certificado: Data?
        var grupos: [String] { self.permisos["com.apple.security.application-groups"] as? [String] ?? [] }
    }
    
    /// Por el identificador de la app: ella primero, y detrás sus extensiones.
    private(set) var apps: [String: [Parte]] = [:]
    private(set) var carpetas: [String: URL] = [:]
    /// El último perfil que entró de cada identificador. Al renovar, el de antes vence y solo cuenta este.
    private(set) var perfiles: [String: ALTProvisioningProfile] = [:]
    
    private static let grupoDeAleStore = "group.net.ale-king-xp.alestore"
    /// Varias renovaciones entran a la vez. El iPhone de verdad las atiende de una en una.
    private let candado = NSRecursiveLock()
    private static var raiz: URL { Mundo.raiz.appendingPathComponent("iPhone") }
    func carpeta(delGrupo g: String) -> URL { Self.raiz.appendingPathComponent("grupos").appendingPathComponent(g) }
    private func datos(_ id: String) -> URL { Self.raiz.appendingPathComponent("datos").appendingPathComponent(id) }
    
    /// El que Apple tiene apuntado en los perfiles de estas pruebas, el que AleStore guardó, y si contesta cuando se le pregunta.
    var identificador = "00008110-000A"
    var guardado: String? = "00008110-000A"
    var contesta = true
    /// Un error con que el iPhone rechaza lo siguiente que se le mande.
    var rechaza: String?
    /// Cuántas veces se le pidió instalar algo.
    private(set) var intentos = 0
    /// Cuántos archivos de una carpeta llegan antes de que se corte el envío.
    var cortaElEnvio: Int?
    
    /// Lo que se le manda espera aquí, en una carpeta por app, hasta que se le pide instalarlo. El IPA se escribe encima del anterior, y la carpeta se vacía
    /// antes de mandarle otra (alestore/parches/minimuxer-envio.patch).
    private func llegada(_ id: String) -> URL { Self.raiz.appendingPathComponent("PublicStaging").appendingPathComponent(id) }
    
    /// Lo que hay esperando de una app.
    func llegadas(_ id: String) -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: self.llegada(id).path)) ?? []).sorted() }
    
    func recibir(_ carpeta: URL, de id: String) throws
    {
        let suya = self.llegada(id)
        try? FileManager.default.removeItem(at: suya)
        for (i, x) in Firma.archivos(de: carpeta).enumerated()
        {
            if i == self.cortaElEnvio
            {
                self.cortaElEnvio = nil
                throw Rechazo("InvalidVPN: broken pipe")
            }
            let sitio = suya.appendingPathComponent(carpeta.lastPathComponent).appendingPathComponent(x)
            try FileManager.default.createDirectory(at: sitio.deletingLastPathComponent(), withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: carpeta.appendingPathComponent(x), to: sitio)
        }
    }
    
    func recibir(ipa: Data, de id: String) throws
    {
        try FileManager.default.createDirectory(at: self.llegada(id), withIntermediateDirectories: true)
        try ipa.write(to: self.llegada(id).appendingPathComponent("app.ipa"))
    }
    
    /// Instala lo que se le mandó. `app`: la carpeta de la app; nada, si es el IPA.
    func instalarLoRecibido(_ id: String, app: String?) throws
    {
        let puesta = try self.ponerLoRecibido(id, app: app)
        if !self.esElAyudante(puesta) { try self.yaPuesta(puesta) }
    }
    /// La app de verdad acaba de entrar, y AleStore todavía no lo sabe. Aquí se corta la conexión, o se la cierra.
    var yaPuesta: (String) throws -> Void = { _ in }
    
    /// Devuelve el identificador con que entró, que no tiene por qué ser el que pidió AleStore.
    private func ponerLoRecibido(_ id: String, app: String?) throws -> String
    {
        let suya = self.llegada(id)
        if let app { return try self.instalar(suya.appendingPathComponent(app)) }
        let abierto = Self.raiz.appendingPathComponent("abriendo")
        defer { try? FileManager.default.removeItem(at: abierto) }
        guard try Taller.corre(["unzip", "-q", suya.appendingPathComponent("app.ipa").path, "-d", abierto.path]).bien else { throw Rechazo("PackageExtractionFailed") }
        let carga = abierto.appendingPathComponent("Payload")
        return try self.instalar(carga.appendingPathComponent(try FileManager.default.contentsOfDirectory(atPath: carga.path).first { $0.hasSuffix(".app") } ?? ""))
    }
    
    @discardableResult func instalar(_ carpeta: URL) throws -> String
    {
        self.candado.lock()
        defer { self.candado.unlock() }
        self.intentos += 1
        if let x = self.rechaza { throw Rechazo(x) }
        let firma = SignatureVerifier.verify(url: carpeta)
        guard firma.isValid else { throw Rechazo("ApplicationVerificationFailed: 0xe8008001 \(firma.errors.first ?? "")") }
        let extensiones = ["PlugIns", "Extensions"].flatMap { x in
            ((try? FileManager.default.contentsOfDirectory(at: carpeta.appendingPathComponent(x), includingPropertiesForKeys: nil)) ?? []).filter { $0.pathExtension == "appex" }
        }
        let partes = try ([carpeta] + extensiones.sorted { $0.path < $1.path }).map(Self.leer)
        for p in partes
        {
            guard p.id == partes[0].id || p.id.hasPrefix(partes[0].id + ".") else { throw Rechazo("AppexBundleIDNotPrefixed: \(p.id)") }
            guard p.perfil.expirationDate > Date() else { throw Rechazo("0xe8008011 \(p.id)") }
            guard p.perfil.deviceIDs.contains(self.identificador) else { throw Rechazo("0xe8008012 \(p.id)") }
            // con un solo perfil para todo, la extensión lleva el identificador de la app. Que un iPhone la acepte está sin comprobar: aquí se supone que sí
            let suyos = [p.id] + (Mundo.actual.unSoloPerfil ? [partes[0].id] : [])
            guard suyos.contains(where: { p.permisos["application-identifier"] as? String == "\(p.perfil.teamIdentifier).\($0)" }) else { throw Rechazo("0xe8008015 \(p.id): \(p.permisos["application-identifier"] ?? "sin identificador")") }
            guard p.certificado.map({ c in p.perfil.certificates.contains { $0.data == c } }) == true else { throw Rechazo("0xe8008018 \(p.id): su perfil no trae el certificado") }
            try Self.autoriza(p, p.perfil)
        }
        if let ya = self.apps[partes[0].id]?[0], ya.perfil.teamIdentifier != partes[0].perfil.teamIdentifier { throw Rechazo("MismatchedApplicationIdentifierEntitlement: \(ya.id) es de otro equipo") }
        let suya = Self.raiz.appendingPathComponent("apps").appendingPathComponent(partes[0].id + ".app")
        try FileManager.default.createDirectory(at: suya.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: carpeta, to: suya, shouldReplace: true)
        (self.apps[partes[0].id], self.carpetas[partes[0].id]) = (partes, suya)
        for p in partes { self.perfiles[p.id] = p.perfil }
        if self.esElAyudante(partes[0].id) { self.ayudantes.append(partes[0].permisos) }
        for x in ["Documents", "Library"].map(self.datos(partes[0].id).appendingPathComponent) + partes.flatMap(\.grupos).map(self.carpeta(delGrupo:)) { try FileManager.default.createDirectory(at: x, withIntermediateDirectories: true) }
        self.vaciarSinUso()
        return partes[0].id
    }
    
    func instalarPerfil(_ x: ALTProvisioningProfile) { self.candado.withLock { self.perfiles[x.bundleIdentifier] = x } }
    
    /// Lo que pide AleStore al quitar una app. `seCorta`: la conexión falla, antes o después de que el iPhone haga caso.
    enum Corte { case antes, despues }
    var seCorta: Corte?
    /// Lo que hay justo antes de que el iPhone quite una app.
    var alQuitar: (String) -> Void = { _ in }
    func quitar(_ id: String) throws
    {
        self.alQuitar(id)
        if self.seCorta == .antes { throw Rechazo("InvalidVPN: broken pipe") }
        self.desinstalar(id)
        if self.seCorta == .despues { throw Rechazo("InvalidVPN: broken pipe") }
    }
    
    func desinstalar(_ id: String)
    {
        self.candado.lock()
        defer { self.candado.unlock() }
        (self.apps[id], self.carpetas[id]) = (nil, nil)
        try? FileManager.default.removeItem(at: self.datos(id))
        self.vaciarSinUso()
    }
    
    /// Abre la app y sus extensiones con el perfil que hay ahora. Lanza por qué no, si no abre.
    func abrir(_ id: String) throws
    {
        self.candado.lock()
        defer { self.candado.unlock() }
        guard let partes = self.apps[id] else { throw Rechazo("\(id) no está instalada") }
        for p in partes
        {
            guard let perfil = self.perfiles[p.id] ?? (Mundo.actual.unSoloPerfil ? self.perfiles[id] : nil), perfil.expirationDate > Date() else { throw Rechazo("\(p.id) no tiene perfil vigente") }
            guard p.certificado.map({ c in perfil.certificates.contains { $0.data == c } }) == true else { throw Rechazo("\(p.id): su perfil no trae el certificado con que está firmada") }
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
    /// Todo lo que tiene una app: sus archivos y los de sus grupos, también los ocultos, con lo que dice cada uno.
    func todo(_ id: String) -> [String: String]
    {
        let suyos = Set((self.apps[id] ?? []).flatMap(\.grupos)).map { ($0, self.carpeta(delGrupo: $0)) }
        return ([("app", self.datos(id))] + suyos).reduce(into: [:]) { sale, x in
            for r in (try? FileManager.default.subpathsOfDirectory(atPath: x.1.path)) ?? [] { sale["\(x.0)/\(r)"] = (try? Data(contentsOf: x.1.appendingPathComponent(r))).map { String(decoding: $0, as: UTF8.self) } ?? "carpeta" }
        }
    }
    func sitio(_ ruta: String, de id: String) -> URL { self.datos(id).appendingPathComponent(ruta) }
    /// Los archivos que iOS no le deja leer al ayudante, por su nombre.
    var cerrados: Set<String> = [] { didSet { Ayudante.cerrar(self.cerrados) } }
    /// Pone un archivo en la carpeta de una app, o en la de su primer grupo.
    func poner(_ ruta: String, _ que: String, en id: String, grupo: Bool = false) throws
    {
        let x = (grupo ? self.carpeta(delGrupo: self.apps[id]![0].grupos[0]) : self.datos(id)).appendingPathComponent(ruta)
        try FileManager.default.createDirectory(at: x.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(que.utf8).write(to: x)
    }
    func grupos(_ id: String) -> [[String]] { (self.apps[id] ?? []).map { $0.grupos.sorted() } }
    func permisos(_ id: String) -> [String: Any] { self.apps[id]?.first?.permisos ?? [:] }
    
    // MARK: El ayudante de respaldos, que entra un momento con el identificador de la app
    
    /// Cómo se porta: contesta, hace su trabajo pero el enlace de vuelta se pierde, no hace nada, lo cierran a mitad y luego sigue, o lo cierran siempre.
    enum Ayudante_ { case contesta, pierdeElEnlace, noHaceNada, muereUnaVez, muereSiempre }
    var ayudante = Ayudante_.contesta
    /// Un grupo cuya carpeta iOS no abre, aunque esté en la firma.
    var noAbre: String?
    /// Los permisos con que entró cada vez.
    private(set) var ayudantes: [[String: Any]] = []
    private(set) var aperturas = 0
    
    func contesta(_ url: URL, en id: String) -> Bool
    {
        self.aperturas += 1
        switch self.ayudante
        {
        case .contesta, .pierdeElEnlace: return true
        case .noHaceNada: return false
        case .muereUnaVez, .muereSiempre:
            // dejó dicho que empezaba, y ya no late
            let pedido = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "pedido" }?.value ?? ""
            var x = Respaldo.Resultado(pedido: pedido, terminado: false)
            x.latido -= 60
            Respaldo.dejar(x, self.carpeta(delGrupo: Mundo.actual.grupoDeAleStore).appendingPathComponent("Backups"), app: id)
            if self.ayudante == .muereUnaVez { self.ayudante = .contesta }
            return false
        }
    }
    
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
        let abierta = Abierta(id: id, grupos: grupos, datos: self.datos(id)) { [unowned self] in grupos.contains($0) && $0 != self.noAbre ? self.carpeta(delGrupo: $0) : nil }
        try await Ayudante.atender(url, abierta)
    }
    
    // MARK: Por dentro
    
    /// iOS borra la carpeta de un grupo cuando ya no queda ninguna app que lo tenga.
    private func vaciarSinUso()
    {
        let enUso = Set(self.apps.values.flatMap { $0.flatMap(\.grupos) }).union([Mundo.actual.grupoDeAleStore])
        for g in (try? FileManager.default.contentsOfDirectory(atPath: Self.raiz.appendingPathComponent("grupos").path)) ?? [] where !enUso.contains(g)
        {
            // se aparta en vez de borrarse: este disco podría darle a la siguiente el mismo número, y un iPhone no lo repite
            let quitados = Self.raiz.appendingPathComponent("grupos quitados")
            try? FileManager.default.createDirectory(at: quitados, withIntermediateDirectories: true)
            try? FileManager.default.moveItem(at: self.carpeta(delGrupo: g), to: quitados.appendingPathComponent(UUID().uuidString))
        }
    }
    
    private static func plist(_ x: Data) -> [String: Any] { (try? PropertyListSerialization.propertyList(from: x, options: [], format: nil)) as? [String: Any] ?? [:] }
    
    private static func leer(_ carpeta: URL) throws -> Parte
    {
        let info = Self.plist(try Data(contentsOf: carpeta.appendingPathComponent("Info.plist")))
        guard let id = info["CFBundleIdentifier"] as? String, let exe = info["CFBundleExecutable"] as? String else { throw Rechazo("\(carpeta.lastPathComponent) sin identificador") }
        guard let datos = try? Data(contentsOf: carpeta.appendingPathComponent("embedded.mobileprovision")) else { throw Rechazo("0xe8008015 \(id): sin perfil") }
        let permisos = Self.plist(Data(try MachOParser.entitlements(at: carpeta.appendingPathComponent(exe)).utf8))
        return Parte(id: id, permisos: permisos, info: info, perfil: try ALTProvisioningProfile(data: datos), certificado: Firma.programa(de: carpeta)?.certificado?.der)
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
