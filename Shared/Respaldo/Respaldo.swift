//
//  Respaldo.swift
//  AleStore
//

import CryptoKit
import Foundation

/// El respaldo de los datos de una app, como una transacción: se hace aparte, se comprueba archivo por archivo contra su manifiesto y solo entonces
/// ocupa el lugar del anterior. Lo hace el ayudante (SideBackup), y AleStore lo comprueba otra vez antes de quitar la app.
enum Respaldo
{
    static let version = 1
    static let archivoDelManifiesto = ".respaldo.json"

    enum Clase: String, Codable, Sendable { case archivo, carpeta, enlace }

    struct Ficha: Codable, Equatable, Sendable
    {
        /// Desde la carpeta del respaldo: `App/Documents/notas.txt`, `group.com.ejemplo/numero`.
        var ruta: String
        var clase: Clase
        var bytes: Int64 = 0
        var sha256: String?
        /// A dónde apunta un enlace.
        var destino: String?
        /// Las carpetas se crean de nuevo, no se copian: sin esto perderían quién puede entrar, su cifrado y si van a iCloud.
        var permisos: Int?
        var proteccion: String?
        var sinCopiaEnICloud: Bool?
    }

    struct Omitido: Codable, Equatable, Sendable
    {
        var ruta: String
        var porque: String
        /// Sin él, el respaldo no está completo.
        var necesario: Bool
        /// Al restaurar: el respaldo ya decía que no lo tenía. Se queda como está en la app, y no es algo de él que falte por volver.
        var nuncaEstuvo: Bool?
        /// Es de algo que dos apps comparten, que se quedó como está hoy, y en el respaldo parecía más nuevo. Seguramente no falta nada.
        var porSiAcaso: Bool?
    }

    struct Manifiesto: Codable, Equatable, Sendable
    {
        var version = Respaldo.version
        var app: String
        /// En segundos desde 1970.
        var cuando: Int64
        /// De qué operación es. AleStore no da por bueno el de otra.
        var pedido: String?
        /// Las carpetas de grupos que la app ya no tiene. Vienen del respaldo anterior: nadie más las guarda.
        var heredadas: [String]?
        /// De dónde venía ese día lo de cada grupo.
        var lineas: [String: Linea]?
        var fichas: [Ficha]
        var omitidos: [Omitido]
        var sello = ""

        var completo: Bool { !self.omitidos.contains(where: \.necesario) }
        var bytes: Int64 { self.fichas.reduce(0) { $0 + $1.bytes } }

        /// El resumen de todo lo demás: un manifiesto cortado o cambiado se nota. Prueba que está entero, no quién lo hizo.
        func suSello() -> String
        {
            var h = SHA256()
            func suma(_ x: [String]) { h.update(data: Data((x.joined(separator: "\u{0}") + "\n").utf8)) }
            suma(["\(self.version)", self.app, "\(self.cuando)", self.pedido ?? "", "\(self.fichas.count)", "\(self.omitidos.count)"] + (self.heredadas ?? []))
            for (g, x) in (self.lineas ?? [:]).sorted(by: { $0.key < $1.key }) { suma(["linea", g, x.carpeta, "\(x.turno)"] + x.tramos.flatMap { [$0.carpeta, "\($0.desde)", "\($0.hasta ?? -1)", "\($0.huecos.count)"] + $0.huecos }) }
            for f in self.fichas { suma([f.ruta, f.clase.rawValue, "\(f.bytes)", f.sha256 ?? "", f.destino ?? "", f.permisos.map(String.init) ?? "", f.proteccion ?? "", "\(f.sinCopiaEnICloud ?? false)"]) }
            for o in self.omitidos { suma([o.ruta, o.porque, "\(o.necesario)"]) }
            return Respaldo.hex(h.finalize())
        }
    }

    /// Por qué no se pudo. El código es el del contrato de los dos motores.
    struct Falla: LocalizedError, CustomNSError, Equatable
    {
        enum Motivo: Int, Sendable, CaseIterable { case incompleto = 1, danado, sinEspacio, sinConfirmar, noVolvio, noHay, sinDevolver }
        let motivo: Motivo
        var detalle = ""
        var omitidos: [Omitido] = []
        /// Se puede seguir sin lo que falta, si la persona lo ve y lo acepta.
        var conTolera = false
        /// Carpetas de grupos que también usa otra app, y hoy no están como en el respaldo. Se puede seguir dejándolas así, si la persona lo acepta.
        var deOtra: [Compartida]?

        static let errorDomain = "net.ale-king-xp.alestore.respaldo"
        var errorCode: Int { self.motivo.rawValue }
        var codigo: String { "BACKUP-00\(self.motivo.rawValue)" }

        /// Lo que hay que añadir a la frase del contrato: qué archivos fueron y por qué.
        var explicacion: String
        {
            let nombres = self.omitidos.filter(\.necesario).prefix(4).map { "\($0.ruta) (\($0.porque))" }
            let sobran = self.omitidos.filter(\.necesario).count - nombres.count
            let lista = nombres.isEmpty ? "" : nombres.joined(separator: "; ") + (sobran > 0 ? " y \(sobran) más." : ".")
            return [self.detalle, lista].filter { !$0.isEmpty }.joined(separator: " ")
        }

        var errorDescription: String?
        {
            let que: String
            switch self.motivo
            {
            case .incompleto: que = "El respaldo no se completó, y el anterior sigue como estaba."
            case .danado: que = "El respaldo está dañado o alguien lo cambió. No se ha tocado nada."
            case .sinEspacio: que = "No hay espacio para el respaldo en este iPhone."
            case .sinConfirmar: que = "El respaldo no se pudo confirmar."
            case .noVolvio: que = "Los datos no volvieron a la app. El respaldo se conserva."
            case .noHay: que = "No se encontró el respaldo de esta app donde lo guarda AleStore."
            case .sinDevolver: que = "Esta app tiene datos guardados que todavía no ha recuperado."
            }
            return [que, self.explicacion].filter { !$0.isEmpty }.joined(separator: " ") + " (\(self.codigo))"
        }
        var errorUserInfo: [String: Any] { [NSLocalizedDescriptionKey: self.errorDescription ?? ""] }
    }

    /// Lo que se le pide al disco. Las pruebas ponen aquí uno que falla, o que se apaga, cuando toca.
    struct Disco: Sendable
    {
        var copiar: @Sendable (URL, URL) throws -> Void = { try FileManager.default.copyItem(at: $0, to: $1) }
        var mover: @Sendable (URL, URL) throws -> Void = { try FileManager.default.moveItem(at: $0, to: $1) }
        var borrar: @Sendable (URL) throws -> Void = { try FileManager.default.removeItem(at: $0) }
        var escribir: @Sendable (Data, URL) throws -> Void = {
            #if canImport(Darwin)
            // se tienen que poder leer con el iPhone bloqueado, aunque la app guarde lo suyo cerrado del todo
            try $0.write(to: $1, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            #else
            try $0.write(to: $1, options: .atomic)
            #endif
        }
        var libre: @Sendable (URL) -> Int64? = { ((try? FileManager.default.attributesOfFileSystem(forPath: $0.path))?[.systemFreeSize] as? NSNumber)?.int64Value }
        /// En un iPhone, una copia dentro del mismo disco no ocupa hasta que una de las dos cambia: exigir el doble de sitio negaría respaldos que caben.
        var clona: @Sendable (URL) -> Bool = { x in
            #if canImport(Darwin)
            return (try? x.resourceValues(forKeys: [.volumeSupportsFileCloningKey]))?.volumeSupportsFileCloning == true
            #else
            return false
            #endif
        }
        var espera: @Sendable () -> Void = { Thread.sleep(forTimeInterval: 0.2) }
        static let deVerdad = Disco()
    }

    typealias Avance = @Sendable (_ hechos: Int64, _ total: Int64) -> Void
}

// MARK: - Rutas

extension Respaldo
{
    /// Las partes de una ruta. Por bytes: a una barra se le pega el signo suelto con que empiece el nombre que sigue (lo que queda al quitar un emoji de un
    /// título, una tilde), y para Swift esa ya no es una barra. Partida por letras, ese archivo se quedaba fuera del respaldo sin que nadie lo dijera.
    static func partes(_ ruta: String) -> [String] { ruta.utf8.split(separator: UInt8(ascii: "/"), omittingEmptySubsequences: false).map { String(decoding: $0, as: UTF8.self) } }

    /// La carpeta en la que está. Vacía, si no está dentro de ninguna.
    static func arriba(de ruta: String) -> String { Self.partes(ruta).dropLast().joined(separator: "/") }

    static func esta(_ ruta: String, en carpeta: String) -> Bool { ruta.utf8.starts(with: (carpeta + "/").utf8) }
    /// Es una de esas rutas, o está dentro de alguna. La vacía es la carpeta que las tiene a todas.
    private static func esta(_ ruta: String, enAlguna: Set<String>) -> Bool { enAlguna.contains(ruta) || (!ruta.isEmpty && Self.esta(Self.arriba(de: ruta), enAlguna: enAlguna)) }

    /// Lo que queda de una ruta sin la carpeta en la que está.
    static func resto(_ ruta: String, de carpeta: String) -> String { String(decoding: ruta.utf8.dropFirst(carpeta.utf8.count + 1), as: UTF8.self) }
}

// MARK: - Qué cuenta y qué no

extension Respaldo
{
    /// Es del sistema, no de la app: describe la carpeta en la que está, o es la foto de arranque de lo que está abierto ahora, que es el ayudante. Ni se
    /// guarda ni se toca al restaurar.
    static func delSistema(_ ruta: String) -> Bool
    {
        let nombre = Self.partes(ruta).last
        if nombre == ".com.apple.mobile_container_manager.metadata.plist" || nombre == Self.carpetaDeTrabajo || nombre?.utf8.starts(with: Self.sobras.utf8) == true { return true }
        return Self.debajo(ruta, de: "Library", ["SplashBoard", "Saved Application State"])
    }

    /// Lo que iOS o la propia app vuelven a crear solos, y el buzón de «Abrir en», donde iOS no deja escribir. Se copia si se deja; si no, el respaldo vale.
    static func prescindible(_ ruta: String) -> Bool { Self.seVuelveACrear(ruta) || Self.debajo(ruta, de: "Documents", ["Inbox"]) }

    private static func seVuelveACrear(_ ruta: String) -> Bool { Self.debajo(ruta, de: "Library", ["Caches", "HTTPStorages"]) }

    private static func debajo(_ ruta: String, de carpeta: String, _ nombres: [String]) -> Bool
    {
        let partes = Self.partes(ruta)
        guard let i = partes.firstIndex(of: carpeta), i <= 1, partes.count > i + 1 else { return false }
        return nombres.contains(partes[i + 1])
    }

    /// Una ruta que no se sale de su carpeta.
    static func segura(_ ruta: String) -> Bool
    {
        return !ruta.utf8.contains(0) && Self.partes(ruta).allSatisfy { !["", ".", ".."].contains($0) }
    }

    /// Un enlace que se queda dentro de su raíz. Uno a otra parte no sirve en otra app, y en un respaldo cambiado podría llevar a cualquier sitio.
    static func seQueda(_ destino: String, desde ruta: String, raiz: String) -> Bool
    {
        guard !destino.isEmpty, destino.utf8.first != UInt8(ascii: "/"), !destino.utf8.contains(0) else { return false }
        var en = Self.partes(Self.resto(ruta, de: raiz)).dropLast()
        for x in Self.partes(destino) where !["", "."].contains(x)
        {
            if x != ".." { en.append(x) } else if en.popLast() == nil { return false }
        }
        return true
    }

    fileprivate static func hex(_ x: some Sequence<UInt8>) -> String
    {
        let cifras = Array("0123456789abcdef".utf8)
        return String(decoding: x.flatMap { [cifras[Int($0 >> 4)], cifras[Int($0 & 15)]] }, as: UTF8.self)
    }

    /// El resumen de un archivo, por trozos: los hay de varios GB.
    static func resumen(_ x: URL) throws -> (sha256: String, bytes: Int64)
    {
        let f = try FileHandle(forReadingFrom: x)
        defer { try? f.close() }
        var (h, n) = (SHA256(), Int64(0))
        while try enTrozos({
            guard let d = try f.read(upToCount: 1 << 20), !d.isEmpty else { return false }
            h.update(data: d)
            n += Int64(d.count)
            return true
        }) {}
        return (Self.hex(h.finalize()), n)
    }

    private static func enTrozos(_ b: () throws -> Bool) rethrows -> Bool
    {
        #if canImport(ObjectiveC)
        return try autoreleasepool(invoking: b)
        #else
        return try b()
        #endif
    }

    static func existe(_ x: URL) -> Bool { (try? FileManager.default.attributesOfItem(atPath: x.path)) != nil }

    static func clase(_ x: URL) throws -> (clase: Clase?, bytes: Int64, cambio: Date?)
    {
        let a = try FileManager.default.attributesOfItem(atPath: x.path)
        let clase: Clase? = [.typeRegular: .archivo, .typeDirectory: .carpeta, .typeSymbolicLink: .enlace][a[.type] as? FileAttributeType ?? .typeUnknown]
        return (clase, clase == .archivo ? (a[.size] as? NSNumber)?.int64Value ?? 0 : 0, a[.modificationDate] as? Date)
    }

    /// La ficha de una carpeta, con lo que hay que devolverle al crearla en otro sitio.
    private static func fichaDeCarpeta(_ x: URL, _ ruta: String) -> Ficha
    {
        let a = try? FileManager.default.attributesOfItem(atPath: x.path)
        var f = Ficha(ruta: ruta, clase: .carpeta, permisos: (a?[.posixPermissions] as? NSNumber)?.intValue)
        #if canImport(Darwin)
        f.proteccion = (a?[.protectionKey] as? FileProtectionType)?.rawValue
        f.sinCopiaEnICloud = (try? x.resourceValues(forKeys: [.isExcludedFromBackupKey]))?.isExcludedFromBackup == true ? true : nil
        #endif
        return f
    }

    private static func crear(_ x: URL, como f: Ficha) throws
    {
        // con menos permisos que estos no se podría escribir dentro lo que sigue
        var atributos: [FileAttributeKey: Any] = [.posixPermissions: NSNumber(value: (f.permisos ?? 0o755) | 0o700)]
        #if canImport(Darwin)
        if let p = f.proteccion { atributos[.protectionKey] = FileProtectionType(rawValue: p) }
        #endif
        try FileManager.default.createDirectory(at: x, withIntermediateDirectories: true, attributes: atributos)
        #if canImport(Darwin)
        if f.sinCopiaEnICloud == true
        {
            var (x, v) = (x, URLResourceValues())
            v.isExcludedFromBackup = true
            try? x.setResourceValues(v)
        }
        #endif
    }

    /// Lo que hay en una carpeta, de arriba abajo, con lo oculto y sin seguir enlaces. Lo que no se deja mirar va a `falla`.
    private static func listar(_ carpeta: URL, como ruta: String, falla: (String, Error?) -> Void) -> [Ficha]
    {
        let nombres: [String]
        do { nombres = try FileManager.default.contentsOfDirectory(atPath: carpeta.path).sorted() } catch { falla(ruta, error); return [] }
        return nombres.flatMap { nombre -> [Ficha] in
            let (suya, aqui) = (ruta.isEmpty ? nombre : ruta + "/" + nombre, carpeta.appendingPathComponent(nombre))
            if Self.delSistema(suya) || (ruta.isEmpty && nombre == Self.archivoDelManifiesto) { return [] }
            do
            {
                let x = try Self.clase(aqui)
                switch x.clase
                {
                case .archivo?: return [Ficha(ruta: suya, clase: .archivo, bytes: x.bytes)]
                case .enlace?: return [Ficha(ruta: suya, clase: .enlace, destino: try FileManager.default.destinationOfSymbolicLink(atPath: aqui.path))]
                case .carpeta?: return [Self.fichaDeCarpeta(aqui, suya)] + Self.listar(aqui, como: suya, falla: falla)
                case nil: falla(suya, nil); return []
                }
            }
            catch { falla(suya, error); return [] }
        }
    }

    private static func sinEspacio(_ error: Error) -> Bool
    {
        if (error as? Falla)?.motivo == .sinEspacio { return true }
        let e = error as NSError
        if e.domain == NSCocoaErrorDomain, e.code == CocoaError.fileWriteOutOfSpace.rawValue { return true }
        if e.domain == NSPOSIXErrorDomain, [Int(ENOSPC), Int(EDQUOT)].contains(e.code) { return true }
        return (e.userInfo[NSUnderlyingErrorKey] as? Error).map(Self.sinEspacio) ?? false
    }

    /// Hace falta sitio para `bytes`. En un disco que clona, solo para las carpetas y el manifiesto.
    private static func cabe(_ bytes: Int64, en x: URL, _ disco: Disco) throws
    {
        let (hacen, hay) = ((disco.clona(x) ? 0 : bytes) + 8 << 20, disco.libre(x))
        if let hay, hay < hacen { throw Falla(motivo: .sinEspacio, detalle: "Hacen falta \(Self.legible(hacen)) y quedan \(Self.legible(hay)).") }
    }

    static func legible(_ x: Int64) -> String { ByteCountFormatter.string(fromByteCount: x, countStyle: .file) }

    /// Copia un archivo y comprueba que la copia es igual al original. Si cambió mientras tanto, o estaba en uso, lo intenta otra vez.
    private static func copiar(_ de: URL, _ a: URL, esperado: String? = nil, _ disco: Disco) throws -> (sha256: String, bytes: Int64)
    {
        var ultimo: Error?
        for vez in 1 ... 3
        {
            if vez > 1 { disco.espera() }
            do
            {
                try? FileManager.default.removeItem(at: a)
                try disco.copiar(de, a)
                let copia = try Self.resumen(a)
                if copia.sha256 == (try esperado ?? Self.resumen(de).sha256)
                {
                    // su fecha dice cuál de dos es más nuevo. iOS la copia con el archivo; otros sistemas no
                    if let suya = (try? Self.clase(de))?.cambio, (try? Self.clase(a))?.cambio != suya { try? FileManager.default.setAttributes([.modificationDate: suya], ofItemAtPath: a.path) }
                    return copia
                }
                ultimo = nil
            }
            catch
            {
                if Self.sinEspacio(error) || !Self.existe(de) { throw error }
                ultimo = error
            }
        }
        try? FileManager.default.removeItem(at: a)
        throw ultimo ?? CocoaError(.fileReadCorruptFile, userInfo: [NSLocalizedDescriptionKey: "cambió mientras se copiaba"])
    }

    private static func porque(_ error: Error?) -> String
    {
        guard let error else { return "no es un archivo, una carpeta ni un enlace" }
        let e = error as NSError
        let suyo = e.userInfo[NSUnderlyingErrorKey] as? NSError ?? e
        if suyo.domain == NSPOSIXErrorDomain, [Int(EPERM), Int(EACCES)].contains(suyo.code) { return "iOS no lo permite" }
        if e.domain == NSCocoaErrorDomain, [CocoaError.fileReadNoPermission.rawValue, CocoaError.fileWriteNoPermission.rawValue].contains(e.code) { return "iOS no lo permite" }
        return String((e.userInfo[NSLocalizedDescriptionKey] as? String ?? e.localizedDescription).prefix(120))
    }
}

// MARK: - Dónde está cada cosa

extension Respaldo
{
    /// Dónde prepara una restauración, dentro de la propia app. Oculta y fuera de los respaldos.
    static let carpetaDeTrabajo = ".alestore-restauracion"
    /// Lo que quedó de una que ya terminó, mientras se borra.
    private static let sobras = ".alestore-sobra"

    private static func enCurso(_ respaldos: URL) -> URL { respaldos.appendingPathComponent(".en-curso", isDirectory: true) }
    private static func anterior(_ respaldos: URL, _ app: String) -> URL { respaldos.appendingPathComponent(".anterior." + app, isDirectory: true) }
    private static func marca(_ respaldos: URL, _ app: String) -> URL { respaldos.appendingPathComponent(".sin-devolver." + app) }
    /// Por qué un respaldo no se borra solo.
    fileprivate enum Razon: Codable, Equatable, Sendable
    {
        /// Algo suyo no volvió a la app, o es lo último que queda de ella.
        case falta
        /// La persona pidió volver a ese día, y todavía no ha vuelto.
        case elegido
        /// Lo trajo de fuera, y todavía no ha vuelto a la app. Puede que ya no tenga el archivo del que salió.
        case traido
        /// Por si acaso: volvió, pero estos archivos, que comparte con otra app, parecían más nuevos que los de hoy.
        case dudoso(Set<String>)
    }
    /// Las señas de los que no se borran solos, se llamen como se llamen, y por qué.
    private static func listaDeConservados(_ respaldos: URL, _ app: String) -> URL { respaldos.appendingPathComponent(".a-medias." + app) }
    private static func conservados(_ respaldos: URL, _ app: String) -> [String: Razon] { (try? JSONDecoder().decode([String: Razon].self, from: Data(contentsOf: Self.listaDeConservados(respaldos, app)))) ?? [:] }
    /// Si no se pudo, dice por qué: con el iPhone lleno no cabe ni esta lista.
    @discardableResult
    private static func apuntar(_ van: [String: Razon], _ respaldos: URL, _ app: String) -> Error?
    {
        let lista = Self.listaDeConservados(respaldos, app)
        do
        {
            if !van.isEmpty { try JSONEncoder().encode(van).write(to: lista, options: .atomic) } else if Self.existe(lista) { try FileManager.default.removeItem(at: lista) }
            return nil
        }
        catch { return error }
    }
    private static func porQueSeConserva(_ x: URL, _ respaldos: URL, _ app: String) -> Razon? { Self.seña(x).flatMap { Self.conservados(respaldos, app)[$0] } }
    /// Los archivos que hicieron dudar de uno, o nada si se conserva por otra razón.
    private static func dudas(_ x: URL, _ respaldos: URL, _ app: String) -> Set<String>? { if case .dudoso(let x)? = Self.porQueSeConserva(x, respaldos, app) { return x } else { return nil } }
    /// Apunta uno, o lo quita, y de paso olvida los que ya no están.
    @discardableResult
    private static func conservar(_ x: URL, _ razon: Razon?, _ respaldos: URL, _ app: String) -> Error?
    {
        let hay = Set(([Self.lugar(respaldos, app), Self.anterior(respaldos, app), Self.cambiando(respaldos, app)] + Self.losDeAntes(respaldos, app)).compactMap(Self.seña))
        var van = Self.conservados(respaldos, app).filter { hay.contains($0.key) }
        if let s = Self.seña(x) { van[s] = razon }
        return Self.apuntar(van, respaldos, app)
    }
    /// Uno que se va a poner en su lugar. Si no queda apuntado no se mueve nada: el siguiente respaldo se lo llevaría, y nadie sabría que la persona lo esperaba.
    private static func conservarAntesDeMover(_ x: URL, _ razon: Razon?, _ respaldos: URL, _ app: String) throws
    {
        guard let falla = Self.conservar(x, razon, respaldos, app) else { return }
        throw Self.sinEspacio(falla) ? Falla(motivo: .sinEspacio) : falla
    }
    /// El que deja su lugar porque la persona trae otro o lo pide. Con la marca de «sin devolver» es lo único que queda de los datos de la app. Y uno que se guardaba
    /// por si acaso pasa a ser lo que ella tenía antes de ese. Ninguno de los dos se borra solo, aunque después traiga otro.
    private static func conservarAlSalir(_ x: URL, _ respaldos: URL, _ app: String)
    {
        if Self.dudas(x, respaldos, app) != nil || (Self.porQueSeConserva(x, respaldos, app) == nil && Self.tieneLoQueFalta(x, respaldos, app)) { Self.conservar(x, .falta, respaldos, app) }
    }
    /// Donde espera el que se está cambiando de sitio, y el que se va cuando el cambio termina. Con nombre propio: lo de `.en-curso` se borra al empezar.
    private static func cambiando(_ respaldos: URL, _ app: String) -> URL { respaldos.appendingPathComponent(".cambiando." + app, isDirectory: true) }
    private static func saliente(_ respaldos: URL, _ app: String) -> URL { respaldos.appendingPathComponent(".saliente." + app, isDirectory: true) }
    static func lugar(_ respaldos: URL, _ app: String) -> URL { respaldos.appendingPathComponent(app, isDirectory: true) }
    /// El que la persona tenía antes de importar otro, o uno sin lista que se guardó al hacer el siguiente.
    static func lugarDelDeAntes(_ respaldos: URL, _ app: String) -> URL { respaldos.appendingPathComponent(app + ".bak", isDirectory: true) }
    /// Ese y los que esperan detrás de él: `app.bak`, `app.bak.2`…
    private static func losDeAntes(_ respaldos: URL, _ app: String) -> [URL]
    {
        let numero = { (n: String) in n == app + ".bak" ? 1 : n.hasPrefix(app + ".bak.") ? Int(n.dropFirst(app.count + 5)) : nil }
        let hay = ((try? FileManager.default.contentsOfDirectory(atPath: respaldos.path)) ?? []).compactMap { n in numero(n).map { ($0, n) } }
        return hay.sorted { $0.0 < $1.0 }.map { respaldos.appendingPathComponent($0.1, isDirectory: true) }
    }
    private static func sitioLibre(_ respaldos: URL, _ app: String) -> URL
    {
        let puestos = Self.losDeAntes(respaldos, app).map(\.lastPathComponent)
        return respaldos.appendingPathComponent((1...).lazy.map { $0 == 1 ? app + ".bak" : "\(app).bak.\($0)" }.first { !puestos.contains($0) }!, isDirectory: true)
    }
    /// Los de antes, con el día en que se hizo cada uno: para que la persona elija.
    static func deAntes(_ respaldos: URL, app: String) -> [(sitio: URL, dia: Date?)]
    {
        return Self.losDeAntes(respaldos, app).map { x in
            // lo dice su lista. La fecha de la carpeta, en uno que se trajo de fuera, es la del día en que entró
            let suyo = (try? Self.manifiesto(de: x)).flatMap { $0 }.map { Date(timeIntervalSince1970: Double($0.cuando)) }
            return (x, suyo ?? (try? Self.clase(x))?.cambio)
        }
    }

    /// ¿Hay un respaldo de esta app que se pueda usar?
    static func hay(_ respaldos: URL, app: String) -> Bool { Self.existe(Self.lugar(respaldos, app).appendingPathComponent(GruposDeRespaldo.deLaApp)) }

    private static func aMedias(_ respaldos: URL, _ app: String) -> [URL]
    {
        return ((try? FileManager.default.contentsOfDirectory(atPath: Self.enCurso(respaldos).path)) ?? []).filter { $0.hasPrefix(app + "~") }.map(Self.enCurso(respaldos).appendingPathComponent)
    }

    /// ¿Está el ayudante trabajando ahora mismo con los de esta app? Mientras tanto AleStore no toca nada suyo.
    static func enMarcha(_ respaldos: URL, app: String) -> Bool { Self.resultado(respaldos, app: app)?.sigueVivo == true }

    /// Arregla lo que dejó una operación cortada: si el cambio se quedó a medias, vuelve el respaldo anterior.
    static func recuperar(_ respaldos: URL, app: String, disco: Disco = .deVerdad)
    {
        for x in Self.aMedias(respaldos, app) { try? disco.borrar(x) }

        Self.terminarElCambio(respaldos, app, disco)
        let (suyo, viejo) = (Self.lugar(respaldos, app), Self.anterior(respaldos, app))
        guard Self.existe(viejo) else { return }
        if Self.existe(suyo)
        {
            // se cortó con el nuevo ya puesto: vale si está entero
            if let m = try? Self.comprobar(suyo, app: app) { Self.jubilar(viejo, por: m, respaldos, app, disco); return }
            try? Self.tirar(suyo, respaldos, app, disco)
        }
        try? disco.mover(viejo, suyo)
    }

    /// Un intercambio o una importación que se cortó. Por lo que hay se sabe en qué paso fue, y se termina o se vuelve atrás sin que falte ninguno.
    private static func terminarElCambio(_ respaldos: URL, _ app: String, _ disco: Disco)
    {
        let (suyo, bak, cambiando, saliente) = (Self.lugar(respaldos, app), Self.lugarDelDeAntes(respaldos, app), Self.cambiando(respaldos, app), Self.saliente(respaldos, app))
        if Self.existe(cambiando)
        {
            if !Self.existe(suyo) { try? disco.mover(cambiando, suyo) }
            else if !Self.existe(bak) { try? disco.mover(cambiando, bak) }
            else
            {
                // lo que se traía ya estaba puesto y el de antes todavía no se había quitado. Lo traído sigue fuera: vuelve el que había
                let sobra = Self.enCurso(respaldos).appendingPathComponent(app + "~" + UUID().uuidString, isDirectory: true)
                try? FileManager.default.createDirectory(at: sobra.deletingLastPathComponent(), withIntermediateDirectories: true)
                if (try? disco.mover(suyo, sobra)) != nil
                {
                    try? disco.mover(cambiando, suyo)
                    try? disco.borrar(sobra)
                }
            }
        }
        if Self.existe(saliente) { if Self.existe(bak) { try? disco.borrar(saliente) } else { try? disco.mover(saliente, bak) } }
        // el que esperaba detrás pasa a ser el de antes: es el que se puede pedir
        if !Self.existe(bak), let otro = Self.losDeAntes(respaldos, app).first { try? disco.mover(otro, bak) }
    }

    /// Se aparta de un golpe y se borra allí, donde `recuperar` quita lo que quede. Borrado en su sitio, un apagón a la mitad dejaba uno sin su lista y con
    /// archivos de menos, que pasaba por uno de una versión vieja y se podía restaurar.
    private static func tirar(_ x: URL, _ respaldos: URL, _ app: String, _ disco: Disco) throws
    {
        let sobra = Self.enCurso(respaldos).appendingPathComponent(app + "~" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: sobra.deletingLastPathComponent(), withIntermediateDirectories: true)
        try disco.mover(x, sobra)
        try disco.borrar(sobra)
    }

    /// Ya hay uno nuevo y entero. El anterior se va si el nuevo tiene todo lo suyo. Se guarda como el de antes, sin quitar el que hubiera, si no trae su lista (es
    /// de una versión vieja, y puede ser lo único que queda de los datos de una app que se reinstaló vacía), si la última vez no volvió entero a la app, si
    /// la persona lo trajo de fuera o lo eligió y no llegó a volver, o si tiene algo que al nuevo le falta.
    private static func jubilar(_ viejo: URL, por nuevo: Manifiesto, _ respaldos: URL, _ app: String, _ disco: Disco)
    {
        guard Self.existe(viejo) else { return }
        let m = (try? Self.manifiesto(de: viejo)).flatMap { $0 }, faltan = m.map { Self.tieneLoUnico($0, sin: nuevo, salioDeEl: true) } == true, razon = Self.porQueSeConserva(viejo, respaldos, app)
        if let m, m.version > 0, !faltan, razon == nil { try? Self.tirar(viejo, respaldos, app, disco); return }
        // el mismo, traído otra vez: basta uno, y es este si está entero. El que ya había puede estar sin señalar, o dañado, y por eso lo trajo
        let iguales = razon == .traido && m != nil ? Self.losDeAntes(respaldos, app).filter { x in (try? Self.manifiesto(de: x)).flatMap { $0 }?.sello == m?.sello } : []
        if !iguales.isEmpty, (try? Self.comprobar(viejo, app: app)) != nil { for x in iguales { try? Self.tirar(x, respaldos, app, disco) } }
        // uno que pidió o trajo lo sigue esperando: al devolverlo se vuelve a ese día
        if faltan { Self.conservar(viejo, razon == .elegido || razon == .traido ? .elegido : .falta, respaldos, app) }
        else if let suyas = Self.dudas(viejo, respaldos, app)
        {
            // de cada archivo que hizo dudar basta el último respaldo que lo trae: con un reloj que va y viene habría otro cada vez
            for x in Self.losDeAntes(respaldos, app)
            {
                guard let quedan = Self.dudas(x, respaldos, app)?.subtracting(suyas) else { continue }
                Self.conservar(x, .dudoso(quedan), respaldos, app)
                if quedan.isEmpty { try? Self.tirar(x, respaldos, app, disco) }
            }
        }
        try? disco.mover(viejo, Self.sitioLibre(respaldos, app))
    }

    /// ¿Guarda el que se va la última copia de algo? De lo que la app cambió o borró, no: el nuevo es como está ella hoy. Sí de lo que esta vez no se dejó leer, y
    /// de lo de un grupo que la app perdió y ha vuelto a tener: su carpeta entró vacía, y lo que guardaba solo está aquí.
    /// `salioDeEl`: el nuevo se hizo teniendo este delante, y de un grupo que la app ya no tiene copió lo suyo. Si no, lo que trae de ese grupo es de otro día.
    private static func tieneLoUnico(_ viejo: Manifiesto, sin nuevo: Manifiesto, salioDeEl: Bool = false) -> Bool
    {
        let hay = Dictionary(nuevo.fichas.map { ($0.ruta, $0) }) { a, _ in a }
        let (suyos, heredadas) = (Set(viejo.fichas.map { Self.raiz(de: $0.ruta) }).filter { !($0 + "/").hasPrefix(GruposDeRespaldo.deLaApp + "/") }, Set(nuevo.heredadas ?? []))
        let traidas = salioDeEl ? heredadas : []
        // de uno que no dejó de cambiar hay copia. De una carpeta que no se dejó mirar solo hay la carpeta
        let faltan = Set(nuevo.omitidos.filter { o in (hay[o.ruta]?.clase ?? .carpeta) == .carpeta && (o.necesario || heredadas.contains(Self.raiz(de: o.ruta))) }.map(\.ruta))
        // un grupo es el mismo con el sufijo de la cuenta y sin él
        let suNombre = Dictionary(GruposDeRespaldo.reparto(Set(nuevo.fichas.map { Self.raiz(de: $0.ruta) }).subtracting(traidas).sorted(), suyos.subtracting(traidas).sorted()).map { ($0.value, $0.key) }) { a, _ in a }
        let deHoy = Dictionary(uniqueKeysWithValues: suyos.subtracting(traidas).map { g in (g, suNombre[g].flatMap { nuevo.lineas?[$0] }) })
        return viejo.fichas.contains { f in
            guard f.clase != .carpeta else { return false }
            if Self.esta(f.ruta, enAlguna: faltan) { return true }
            let g = Self.raiz(de: f.ruta)
            guard let linea = deHoy[g], !Self.prescindible(f.ruta), case let resto = Self.resto(f.ruta, de: g), linea?.tiene([resto], de: viejo.lineas?[g]) != true else { return false }
            let suyo = suNombre[g].flatMap { hay[$0 + "/" + resto] }
            return suyo?.sha256 != f.sha256 || suyo?.destino != f.destino
        }
    }

    /// Quita el respaldo de una app, y con él lo que quedara de otros intentos. El que la persona tenía antes de importar otro, solo si se pide.
    static func quitar(_ respaldos: URL, app: String, tambienElDeAntes: Bool = false, disco: Disco = .deVerdad) throws
    {
        let otros = tambienElDeAntes ? [Self.cambiando(respaldos, app), Self.saliente(respaldos, app)] + Self.losDeAntes(respaldos, app) : []
        for x in [Self.anterior(respaldos, app), Self.lugar(respaldos, app)] + otros where Self.existe(x) { try Self.tirar(x, respaldos, app, disco) }
        for x in Self.aMedias(respaldos, app) + [Self.marca(respaldos, app), Self.sitioDelResultado(respaldos, app)] where Self.existe(x) { try FileManager.default.removeItem(at: x) }
        Self.conservar(Self.lugar(respaldos, app), nil, respaldos, app)
    }

    /// Todo lo que hay en la carpeta de respaldos, por la app a la que pertenece: también los intentos cortados y el que había antes de importar otro.
    static func porApp(en respaldos: URL) -> [String: [URL]]
    {
        var sale: [String: [URL]] = [:]
        let nombres = { (x: URL) in (try? FileManager.default.contentsOfDirectory(atPath: x.path)) ?? [] }
        for n in nombres(respaldos) where ![".en-curso", Self.archivoDelRegistro].contains(n)
        {
            let app = [".anterior.", ".sin-devolver.", ".a-medias.", ".resultado.", ".cambiando.", ".saliente."].first(where: n.hasPrefix).map { String(n.dropFirst($0.count)) }.map { $0.hasSuffix(".json") ? String($0.dropLast(5)) : $0 }
                ?? n.range(of: "\\.bak(\\.[0-9]+)?\\z", options: .regularExpression).map { String(n[..<$0.lowerBound]) } ?? n
            sale[app, default: []].append(respaldos.appendingPathComponent(n))
        }
        for n in nombres(Self.enCurso(respaldos)) { sale[n.split(separator: "~").first.map(String.init) ?? n, default: []].append(Self.enCurso(respaldos).appendingPathComponent(n)) }
        return sale
    }

    /// Una app que se desactivó y volvió a instalarse sin sus datos. Otro respaldo ahora guardaría la app vacía encima de lo único que queda de ellos.
    static func sinDevolver(_ respaldos: URL, app: String) -> Bool { Self.existe(Self.marca(respaldos, app)) && Self.hay(respaldos, app: app) }
    /// La marca lleva dentro las señas del respaldo que los tiene: otro que se traiga después no es ese.
    static func marcarSinDevolver(_ respaldos: URL, app: String) throws { try Data((Self.seña(Self.lugar(respaldos, app)) ?? "").utf8).write(to: Self.marca(respaldos, app), options: .atomic) }
    private static func tieneLoQueFalta(_ x: URL, _ respaldos: URL, _ app: String) -> Bool
    {
        guard Self.sinDevolver(respaldos, app: app) else { return false }
        let suya = (try? String(contentsOf: Self.marca(respaldos, app), encoding: .utf8)) ?? ""
        return suya.isEmpty || suya == Self.seña(x)
    }
    static func quitarMarca(_ respaldos: URL, app: String) { try? FileManager.default.removeItem(at: Self.marca(respaldos, app)) }

    /// Los datos volvieron y la app está puesta. Si algo no volvió, o no se sabe, se apunta: cuando haya otro respaldo, este se guarda en vez de borrarse.
    static func apuntarVuelta(_ respaldos: URL, app: String, entera: Bool) { Self.apuntarVuelta(respaldos, app, entera ? nil : .falta) }
    /// Con lo que dejó dicho el ayudante. Lo que el respaldo nunca tuvo no cuenta: si no, una app con un archivo que iOS no deja leer guardaría otro entero cada vez.
    static func apuntarVuelta(_ respaldos: URL, app: String, omitidos: [Omitido])
    {
        let faltan = omitidos.filter { $0.necesario && $0.nuncaEstuvo != true }
        Self.apuntarVuelta(respaldos, app, faltan.isEmpty ? nil : faltan.allSatisfy { $0.porSiAcaso == true } ? .dudoso(Set(faltan.map(\.ruta))) : .falta)
    }
    private static func apuntarVuelta(_ respaldos: URL, _ app: String, _ razon: Razon?)
    {
        let suyo = Self.lugar(respaldos, app)
        Self.conservar(suyo, razon, respaldos, app)
        // la marca se va la última: si no se pudo apuntar lo que falta, el siguiente respaldo se sigue deteniendo
        if razon == nil || !Self.existe(suyo) || Self.porQueSeConserva(suyo, respaldos, app) != nil { Self.quitarMarca(respaldos, app: app) }
    }
}

// MARK: - De dónde viene lo que dos apps comparten

extension Respaldo
{
    /// De dónde viene lo de un grupo. Lo usan varias apps, y cada una tiene su respaldo: así se sabe si lo de hoy continúa lo que guardó una de ellas, o si guardó
    /// algo que lo de hoy no tiene. Se cuenta en turnos del ayudante y no en horas: la de un iPhone la cambia cualquiera.
    struct Linea: Codable, Equatable, Sendable
    {
        /// Los turnos que esos datos pasaron en una carpeta. El grupo se llama siempre igual, pero si se queda sin apps iOS borra la suya, y después le da otra.
        struct Tramo: Codable, Equatable, Sendable
        {
            var carpeta: String
            var desde: Int
            /// Nada, si siguen ahí.
            var hasta: Int?
            /// Lo que se quedó por el camino desde entonces, porque no se dejó leer o no volvió.
            var huecos: [String] = []
        }
        /// Del último al primero. Tiene todo lo que hubo en cada uno, menos sus huecos, y menos lo que alguien cambió o borró después a sabiendas.
        var tramos: [Tramo]
        /// Dónde y en qué turno se vio por primera vez tal como es.
        var carpeta: String
        var turno: Int

        /// ¿Pasó por donde estaba la otra, con esos archivos suyos?
        func tiene(_ archivos: some Collection<String>, de otra: Linea?) -> Bool
        {
            guard let otra else { return false }
            return self.tramos.contains { x in
                guard x.carpeta == otra.carpeta, x.desde <= otra.turno, otra.turno <= x.hasta ?? .max else { return false }
                let huecos = Set(x.huecos)
                return huecos.isEmpty || !archivos.contains { Respaldo.esta($0, enAlguna: huecos) }
            }
        }
    }

    /// Una carpeta que usan varias apps, y cuándo cambió por última vez lo que hay hoy y lo que guarda el respaldo, en segundos desde 1970.
    struct Compartida: Codable, Equatable, Sendable
    {
        var grupo: String
        var hoy: Int64?
        var respaldo: Int64?
    }

    /// Lo que el ayudante recuerda de las carpetas de los grupos. Está junto a los respaldos, y solo lo escribe él.
    private struct Registro: Codable
    {
        struct Vista: Codable
        {
            var linea: Linea
            /// Cómo estaba todo. Mientras siga igual, nadie ha cambiado nada.
            var huella: String
            /// Cuándo se miró por última vez.
            var turno: Int
        }
        /// Cada registro tiene la suya, y va en el nombre de sus carpetas: si uno se pierde, sus turnos no se confunden con los del siguiente.
        var epoca = String(UUID().uuidString.prefix(8))
        var turno = 0
        var vistas: [String: Vista] = [:]
        /// De una carpeta que no está en la lista no se sabe nada anterior a este turno: se quitó alguna, para que no crezca sin fin.
        var olvidado = 0

        func nombre(_ carpeta: URL) -> String? { Respaldo.identidad(carpeta).map { self.epoca + $0 } }

        /// La línea de una carpeta que hoy tiene esa huella. Si no hay nada apuntado de ella, lo que tiene es suyo desde que nació.
        func linea(de carpeta: String, _ huella: String, en turno: Int) -> Linea
        {
            guard var x = self.vistas[carpeta] else { return Linea(tramos: [.init(carpeta: carpeta, desde: self.olvidado)], carpeta: carpeta, turno: turno) }
            if x.huella != huella { (x.linea.carpeta, x.linea.turno) = (carpeta, turno) }
            return x.linea
        }

        mutating func apunta(_ linea: Linea, _ huella: String, de carpeta: String)
        {
            self.vistas[carpeta] = Vista(linea: linea, huella: huella, turno: self.turno)
            guard self.vistas.count > 300, let x = self.vistas.min(by: { $0.value.turno < $1.value.turno })?.key else { return }
            (self.vistas[x], self.olvidado) = (nil, self.turno)
        }
    }

    /// La de una carpeta a la que se devolvió un respaldo en ese turno. `deHoy`: la que tenía, si el respaldo tiene todo lo suyo. `intacta`: la app volvió tal como se
    /// fue, y nadie ha tocado nada. Si la persona quiso volver a otro día, eso ya es un cambio.
    private static func lineaAlVolver(_ suya: Linea?, a carpeta: String, en turno: Int, sin huecos: [String], sobre deHoy: Linea?, intacta: Bool) -> Linea
    {
        var tramos = [Linea.Tramo(carpeta: carpeta, desde: deHoy?.tramos.first?.desde ?? turno)]
        for var x in suya?.tramos ?? []
        {
            x.huecos = Set(x.huecos + huecos).sorted()
            tramos.append(x)
        }
        for x in deHoy?.tramos.dropFirst() ?? [] where !tramos.contains(where: { $0.carpeta == x.carpeta && $0.desde <= x.desde && x.hasta ?? .max <= $0.hasta ?? .max && Set($0.huecos).isSubset(of: x.huecos) }) { tramos.append(x) }
        // sin tope, dos apps que se turnan la harían crecer cada vez
        var sale = Linea(tramos: Array(tramos.prefix(40)), carpeta: carpeta, turno: turno)
        if intacta, let suya { (sale.carpeta, sale.turno) = (suya.carpeta, suya.turno) }
        return sale
    }

    fileprivate static let archivoDelRegistro = ".lineas.json"
    /// El que hay, o uno nuevo si no está o no se entiende.
    private static func registro(_ respaldos: URL) -> Registro { (try? Data(contentsOf: respaldos.appendingPathComponent(Self.archivoDelRegistro))).flatMap { try? JSONDecoder().decode(Registro.self, from: $0) } ?? Registro() }
    private static func apuntar(_ x: Registro, _ respaldos: URL, _ disco: Disco) throws
    {
        let e = JSONEncoder()
        e.outputFormatting = .sortedKeys
        try disco.escribir(e.encode(x), respaldos.appendingPathComponent(Self.archivoDelRegistro))
    }

    private static func deDisco(_ x: URL) -> stat?
    {
        var s = stat()
        return lstat(x.path, &s) == 0 ? s : nil
    }

    /// Distingue una carpeta de otra que después se llame igual.
    private static func identidad(_ x: URL) -> String?
    {
        #if canImport(Darwin)
        return Self.deDisco(x).map { "#\($0.st_ino)@\($0.st_birthtimespec.tv_sec)" }
        #else
        return Self.deDisco(x).map { "#\($0.st_ino)" }
        #endif
    }

    /// Cómo está cada archivo de un grupo, en una palabra. Si alguien escribe en uno, lo quita o trae otro, aunque sea una carpeta entera con archivos viejos, sale otra.
    private static func huella(_ foto: [String: Estado], _ grupo: String, _ carpeta: URL) -> String
    {
        var h = SHA256()
        // cada app puede llamar al grupo con su sufijo o sin él: cuenta lo que hay dentro
        for (ruta, x) in foto.map({ (Self.resto($0.key, de: grupo), $0.value) }).sorted(by: { $0.0.utf8.lexicographicallyPrecedes($1.0.utf8) })
        {
            let suyo = [ruta, "\(x.bytes)", "\(x.cambio?.timeIntervalSince1970 ?? 0)", x.destino ?? "", "\(Self.deDisco(carpeta.appendingPathComponent(ruta))?.st_ino ?? 0)"]
            h.update(data: Data((suyo.joined(separator: "\u{0}") + "\n").utf8))
        }
        return Self.hex(h.finalize())
    }
    private static func huella(_ grupo: String, _ carpeta: URL) -> String { Self.huella(Self.foto([grupo: carpeta]), grupo, carpeta) }
}

// MARK: - De dónde viene

extension Respaldo
{
    /// Qué sabe AleStore del respaldo que hay. El sello de dentro prueba que está entero; que sea el que ella confirmó solo lo dice el que guardó fuera.
    enum Origen: String, Sendable, Equatable
    {
        case suyo
        /// De antes de que AleStore guardara su lista o su sello. Vale, pero no hay con qué compararlo.
        case viejo
        /// Viene de fuera, o cambió después de que AleStore lo confirmara.
        case deFuera
    }

    /// `sellos`: los que AleStore guardó de esta app, y las señas de las carpetas que conoce. Nada, si nunca guardó ninguno.
    static func origen(_ m: Manifiesto?, sellos: [String]?, carpeta: URL? = nil) -> Origen
    {
        guard let sellos else { return .viejo }
        // sin lista, pero es una carpeta que AleStore confirmó con la suya o que llegó de fuera: quitársela no la convierte en una de antes
        guard let m, m.version > 0 else { return carpeta.flatMap(Self.seña).map(sellos.contains) == true ? .deFuera : .viejo }
        return sellos.contains(m.sello) ? .suyo : .deFuera
    }

    /// Con qué se reconoce una carpeta aunque cambie de nombre, mientras siga en este disco.
    static func seña(_ x: URL) -> String? { ((try? FileManager.default.attributesOfItem(atPath: x.path))?[.systemFileNumber] as? NSNumber).map { "#\($0)" } }
}

// MARK: - Comprobar

extension Respaldo
{
    static func manifiesto(de carpeta: URL) throws -> Manifiesto?
    {
        let sitio = carpeta.appendingPathComponent(Self.archivoDelManifiesto)
        guard Self.existe(sitio) else { return nil }
        guard let m = try? JSONDecoder().decode(Manifiesto.self, from: Data(contentsOf: sitio)), m.version <= Self.version, m.sello == m.suSello() else
        {
            throw Falla(motivo: .danado, detalle: "Su lista de archivos no se puede leer.")
        }
        return m
    }

    /// Comprueba un respaldo entero contra su manifiesto: que no falte nada, que no sobre, que nada haya cambiado y que sea de esta app.
    @discardableResult
    static func comprobar(_ carpeta: URL, app: String, avance: Avance? = nil) throws -> Manifiesto
    {
        guard Self.existe(carpeta) else { throw Falla(motivo: .noHay) }
        guard let m = try Self.manifiesto(de: carpeta) else { throw Falla(motivo: .sinConfirmar, detalle: "No trae la lista de lo que guardó: es de una versión anterior de AleStore.") }
        guard m.app == app else { throw Falla(motivo: .danado, detalle: "Es de «\(m.app)».") }

        var mal: [Omitido] = []
        func anota(_ ruta: String, _ porque: String) { if mal.count < 200 { mal.append(Omitido(ruta: ruta, porque: porque, necesario: true)) } }

        let hay = Dictionary(Self.listar(carpeta, como: "") { anota($0, Self.porque($1)) }.map { ($0.ruta, $0) }) { x, _ in x }
        let esperadas = Dictionary(m.fichas.map { ($0.ruta, $0) }) { x, _ in x }
        guard esperadas.count == m.fichas.count, Self.esCoherente(m) else { throw Falla(motivo: .danado, detalle: "Su lista de archivos no es coherente.") }
        for x in hay.keys.sorted() where esperadas[x] == nil { anota(x, "no estaba en el respaldo") }

        let total = m.bytes
        var hechos: Int64 = 0
        for f in m.fichas
        {
            guard let x = hay[f.ruta], x.clase == f.clase else { anota(f.ruta, hay[f.ruta] == nil ? "falta" : "ya no es lo que era"); continue }
            if f.clase == .enlace, x.destino != f.destino { anota(f.ruta, "apunta a otro sitio") }
            guard f.clase == .archivo else { continue }
            if x.bytes != f.bytes { anota(f.ruta, "mide \(x.bytes) y medía \(f.bytes)") }
            else if (try? Self.resumen(carpeta.appendingPathComponent(f.ruta)).sha256) != f.sha256 { anota(f.ruta, "cambió") }
            hechos += f.bytes
            avance?(hechos, total)
        }
        guard mal.isEmpty else { throw Falla(motivo: .danado, omitidos: mal) }
        return m
    }

    /// Cada cosa está dentro de una carpeta de la lista, y ningún enlace se sale: así nada de lo que diga puede escribir fuera de su sitio.
    private static func esCoherente(_ m: Manifiesto) -> Bool
    {
        let carpetas = Set(m.fichas.filter { $0.clase == .carpeta }.map(\.ruta))
        return m.fichas.allSatisfy { f in
            let arriba = Self.arriba(de: f.ruta)
            guard Self.segura(f.ruta), arriba.isEmpty || carpetas.contains(arriba), f.bytes >= 0 else { return false }
            return f.clase != .enlace || f.destino.map { Self.seQueda($0, desde: f.ruta, raiz: Self.raiz(de: f.ruta)) } == true
        }
    }

    /// La raíz a la que pertenece una ruta: `App/Documents`, `App/Library` o el nombre del grupo.
    private static func raiz(de ruta: String) -> String
    {
        let partes = Self.partes(ruta)
        return partes.prefix(partes.first == GruposDeRespaldo.deLaApp ? 2 : 1).joined(separator: "/")
    }
}

// MARK: - Respaldar

extension Respaldo
{
    /// Lo que se le pide al ayudante: de qué app, qué carpeta va a qué sitio del respaldo, y dónde se guardan.
    struct Encargo: Sendable
    {
        var app: String
        var raices: [(ruta: String, carpeta: URL)]
        var respaldos: URL
        /// Una carpeta de la propia app donde se prepara una restauración.
        var taller: URL
        var pedido: String?
        /// La persona acepta guardar uno al que le falte algo, o devolver lo que se pueda de uno dañado.
        var tolera = false
        /// La persona acepta que se guarde como está hoy, aunque una restauración se cortara y los datos cambiaran después.
        var comoHoy = false
        /// Las carpetas de grupos que también usa otra app.
        var deOtras: Set<String> = []
        /// La app no estaba puesta: si hoy hay algo en la carpeta de un grupo suyo, es que la usa otra.
        var noEstaba = false
        /// La persona eligió volver a ese día, y no solo activar la app: que lo de hoy continúe lo de entonces no es lo que pidió.
        var aEseDia = false
        /// La persona acepta que esas carpetas se queden como están hoy, aunque no estén como en el respaldo.
        var gruposComoHoy = false
        var cuando = Date()
        var disco = Disco.deVerdad

        fileprivate var destinos: [String: URL] { Dictionary(self.raices.map { ($0.ruta, $0.carpeta) }) { a, _ in a } }
        fileprivate var grupos: [String] { self.raices.map(\.ruta).filter { !$0.hasPrefix(GruposDeRespaldo.deLaApp + "/") } }
        fileprivate var suyo: URL { Respaldo.lugar(self.respaldos, self.app) }
    }

    /// Copia lo de una app a la carpeta de respaldos. Hasta que el nuevo está entero y comprobado, el anterior no se toca; y después se queda al lado hasta que
    /// AleStore lo confirma.
    static func respaldar(_ e: Encargo, avance: Avance? = nil) throws -> Manifiesto
    {
        let disco = e.disco
        let (pendientes, despues) = Self.deshacer(e.taller, e.destinos, disco: disco)
        // lo que hay ahora está a medias: guardarlo sería guardar la mezcla
        guard pendientes.isEmpty else { throw Falla(motivo: .noVolvio, detalle: "Una restauración anterior se cortó y todavía no se pudo deshacer.", omitidos: pendientes) }
        // alguien escribió después de la que se cortó: lo de hoy vale más que lo que había antes de ella. Pero eso lo dice la persona
        if !despues.isEmpty
        {
            guard e.comoHoy else { throw Falla(motivo: .noVolvio, detalle: "Una restauración se cortó, y los datos de la app cambiaron después. Haz un respaldo y di que se guarde como está hoy.", omitidos: despues, conTolera: true) }
            // aquella no terminó: el respaldo de entonces tiene cosas que no volvieron, y al confirmar este se guarda en vez de borrarse
            Self.conservar(e.suyo, .falta, e.respaldos, e.app)
            guard Self.soltar(e.taller, de: e.taller, disco) else { throw Falla(motivo: .noVolvio, detalle: "No se pudo recoger lo que dejó a medias una restauración anterior.") }
        }
        Self.recuperar(e.respaldos, app: e.app, disco: disco)

        let nuevo = Self.enCurso(e.respaldos).appendingPathComponent(e.app + "~" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: nuevo, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: nuevo) }

        var omitidos: [String: Omitido] = [:]
        func omite(_ ruta: String, _ porque: String, prescindible: Bool = false) { omitidos[ruta] = Omitido(ruta: ruta, porque: porque, necesario: !prescindible && !Self.prescindible(ruta)) }
        func origen(_ ruta: String) -> URL?
        {
            let raiz = Self.raiz(de: ruta)
            return e.destinos[raiz].map { ruta == raiz ? $0 : $0.appendingPathComponent(Self.resto(ruta, de: raiz)) }
        }

        /// Lo que hay ahora mismo en la app, y cuándo cambió cada archivo.
        func mirar() -> (fichas: [Ficha], fechas: [String: Date])
        {
            var fichas: [Ficha] = []
            for (ruta, carpeta) in e.raices
            {
                // las de arriba (`App`) también se apuntan: cada cosa tiene que estar dentro de una carpeta de la lista
                let arriba = Self.arriba(de: ruta)
                if !arriba.isEmpty, !fichas.contains(where: { $0.ruta == arriba }) { fichas.append(Ficha(ruta: arriba, clase: .carpeta)) }
                fichas.append(Self.fichaDeCarpeta(carpeta, ruta))
                // lo que ya no está cuando se va a mirar no es un fallo: la app lo borró
                if Self.existe(carpeta) { fichas += Self.listar(carpeta, como: ruta) { omite($0, Self.porque($1), prescindible: $1 == nil || origen($0).map(Self.existe) == false) } }
            }
            let fechas = fichas.filter { $0.clase == .archivo }.reduce(into: [String: Date]()) { sale, f in sale[f.ruta] = origen(f.ruta).flatMap { try? Self.clase($0).cambio } }
            return (fichas, fechas)
        }

        var (previas, fechas) = mirar()
        let necesarios = previas.filter { !Self.prescindible($0.ruta) }.reduce(0) { $0 + $1.bytes }
        let total = previas.reduce(0) { $0 + $1.bytes }
        try Self.cabe(necesarios, en: e.respaldos, disco)

        var van: [String: Ficha] = [:]
        var (hechos, noCabenMas): (Int64, Bool) = (0, false)
        // los que no estaban cuando les tocó: si vuelven, se copian, aunque parezcan los de antes
        var idos: Set<String> = []
        func copia(_ f: Ficha) throws
        {
            var f = f
            (omitidos[f.ruta], van[f.ruta]) = (nil, nil)
            idos.remove(f.ruta)
            guard f.clase == .carpeta || origen(f.ruta) != nil else { omite(f.ruta, "no se sabe de qué carpeta es"); return }
            let sitio = nuevo.appendingPathComponent(f.ruta)
            do
            {
                switch f.clase
                {
                case .carpeta: try Self.crear(sitio, como: f)
                case .enlace:
                    guard Self.seQueda(f.destino ?? "", desde: f.ruta, raiz: Self.raiz(de: f.ruta)) else { omite(f.ruta, "es un enlace a otra parte del iPhone", prescindible: true); return }
                    try? FileManager.default.removeItem(at: sitio)
                    try FileManager.default.createSymbolicLink(atPath: sitio.path, withDestinationPath: f.destino!)
                case .archivo:
                    let sobra = Self.prescindible(f.ruta)
                    if sobra, noCabenMas { omite(f.ruta, "no cabía"); return }
                    do { (f.sha256, f.bytes) = try Self.copiar(origen(f.ruta)!, sitio, disco) }
                    catch where sobra && Self.sinEspacio(error)
                    {
                        // si solo falta sitio para lo que se vuelve a crear solo, el respaldo vale sin ello
                        noCabenMas = true
                        try? FileManager.default.removeItem(at: sitio)
                        omite(f.ruta, "no cabía")
                        return
                    }
                    hechos += f.bytes
                    avance?(min(hechos, total), total)
                }
                van[f.ruta] = f
            }
            catch
            {
                if Self.sinEspacio(error) { throw Falla(motivo: .sinEspacio, detalle: "Se llenó al copiar \(f.ruta).") }
                let desaparecio = origen(f.ruta).map(Self.existe) == false
                if desaparecio { idos.insert(f.ruta) }
                omite(f.ruta, desaparecio ? "desapareció mientras se copiaba" : Self.porque(error), prescindible: desaparecio)
            }
        }

        avance?(0, total)
        // lo necesario primero: si se acaba el sitio, que sea con lo que se vuelve a crear solo
        for f in previas where !Self.prescindible(f.ruta) { try copia(f) }
        for f in previas where Self.prescindible(f.ruta) { try copia(f) }

        // Otra app con el mismo grupo pudo seguir escribiendo: una base de datos de un momento con su diario de otro no abre. Se mira otra vez, y lo que
        // cambió se copia de nuevo con todo lo suyo.
        var huellas: [String: String] = [:]
        for vez in 1 ... 4
        {
            // antes de mirar: lo que cambie después se nota en la vuelta siguiente, o deja otra huella
            huellas = Dictionary(e.grupos.compactMap { g in e.destinos[g].map { (g, Self.huella(g, $0)) } }) { a, _ in a }
            let ahora = mirar()
            let (antes, despues) = (Dictionary(previas.map { ($0.ruta, $0) }) { a, _ in a }, Dictionary(ahora.fichas.map { ($0.ruta, $0) }) { a, _ in a })
            let cambiaron = Set(despues.values.filter { f in antes[f.ruta]?.clase != f.clase || antes[f.ruta]?.destino != f.destino || (f.clase == .archivo && (antes[f.ruta]?.bytes != f.bytes || fechas[f.ruta] != ahora.fechas[f.ruta])) || idos.contains(f.ruta) }.map(\.ruta))
            let faltan = antes.keys.filter { despues[$0] == nil }
            if cambiaron.isEmpty, faltan.isEmpty { break }
            if vez == 4
            {
                for x in cambiaron { omite(x, "no dejó de cambiar mientras se copiaba") }
                // los que ya no están, y no se llegaron a copiar, no son algo que le falte
                let sinCopia = Set(faltan.filter { van[$0] == nil })
                previas.removeAll { sinCopia.contains($0.ruta) }
                for x in sinCopia { omitidos[x] = nil }
                break
            }
            for x in faltan.sorted(by: >)
            {
                // ya no está en la app: no es algo que le falte al respaldo
                (van[x], omitidos[x]) = (nil, nil)
                try? FileManager.default.removeItem(at: nuevo.appendingPathComponent(x))
            }
            let tocadas = Set(cambiaron.map(Self.base(de:)))
            for f in ahora.fichas where cambiaron.contains(f.ruta) || (f.clase == .archivo && tocadas.contains(Self.base(de: f.ruta))) { try copia(f) }
            (previas, fechas) = ahora
        }

        // todo lo que se vio está copiado o apuntado como que falta: callar uno sería decir que el respaldo está entero
        for f in previas where van[f.ruta] == nil && omitidos[f.ruta] == nil { omite(f.ruta, "no se copió") }

        let heredadas = try Self.heredar(e, a: nuevo, apunta: { van[$0.ruta] = $0 }, falta: { omitidos[$0] = Omitido(ruta: $0, porque: $1, necesario: false) })
        // de dónde viene lo de cada grupo, hasta qué turno, y qué le falta
        var (registro, suyas) = (Self.registro(e.respaldos), [String: Linea]())
        registro.turno += 1
        for g in e.grupos
        {
            guard let huella = huellas[g], let carpeta = e.destinos[g].flatMap(registro.nombre) else { continue }
            var linea = registro.linea(de: carpeta, huella, en: registro.turno)
            registro.apunta(linea, huella, de: carpeta)
            if !linea.tramos.isEmpty { linea.tramos[0].hasta = registro.turno }
            suyas[g] = linea
        }
        // si no se pudo apuntar, el siguiente usaría este mismo turno: sin línea, lo que se haga con este respaldo se pregunta
        if (try? Self.apuntar(registro, e.respaldos, disco)) == nil { suyas = [:] }
        let anterior = heredadas.isEmpty ? nil : (try? Self.manifiesto(de: e.suyo)).flatMap { $0 }
        for g in heredadas { suyas[g] = anterior?.lineas?[g] }
        for (g, faltan) in Dictionary(grouping: omitidos.values.map(\.ruta).filter { omitidos[$0]?.necesario == true || heredadas.contains(Self.raiz(de: $0)) }, by: Self.raiz(de:))
        {
            guard var linea = suyas[g] else { continue }
            for i in linea.tramos.indices { linea.tramos[i].huecos = Set(linea.tramos[i].huecos + faltan.map { $0 == g ? "" : Self.resto($0, de: g) }).sorted() }
            suyas[g] = linea
        }
        var m = Manifiesto(app: e.app, cuando: Int64(e.cuando.timeIntervalSince1970), pedido: e.pedido, heredadas: heredadas.isEmpty ? nil : heredadas, lineas: suyas.isEmpty ? nil : suyas,
                           fichas: van.values.sorted { $0.ruta.utf8.lexicographicallyPrecedes($1.ruta.utf8) }, omitidos: omitidos.values.sorted { $0.ruta < $1.ruta })
        m.sello = m.suSello()
        if !m.completo
        {
            // uno incompleto no se guarda como si valiera. Si la persona acepta tenerlo así, nunca en lugar de uno que está entero o puede estarlo
            let hayOtro = Self.hay(e.respaldos, app: e.app) && (try? Self.comprobar(e.suyo, app: e.app))?.completo != false
            if !e.tolera || hayOtro { throw Falla(motivo: .incompleto, omitidos: m.omitidos, conTolera: !hayOtro) }
        }

        do { try disco.escribir(JSONEncoder().encode(m), nuevo.appendingPathComponent(Self.archivoDelManifiesto)) }
        catch { throw Self.sinEspacio(error) ? Falla(motivo: .sinEspacio) : error }
        // se vuelve a leer del disco, como lo leerá quien lo restaure
        guard try Self.comprobar(nuevo, app: e.app) == m else { throw Falla(motivo: .incompleto, detalle: "Lo que quedó escrito no es lo que se copió.") }

        try Self.poner(nuevo, e.respaldos, e.app, disco)
        avance?(total, total)
        return m
    }

    /// Los archivos que SQLite deja junto a una base de datos. Van siempre con ella: con el diario de otro día, la base se rompe.
    private static let diarios = ["-wal", "-shm", "-journal"]
    private static func base(de ruta: String) -> String { Self.diarios.first(where: ruta.hasSuffix).map { String(ruta.dropLast($0.count)) } ?? ruta }

    /// Trae del respaldo anterior las carpetas de los grupos que la app ya no tiene. Son de cuando los tenía, y no están en ningún otro sitio. Si el anterior trae
    /// su lista, lo dañado y lo que falta se dice (`falta`): con un resumen nuevo pasaría por bueno, y nadie sabría ya que había algo más.
    private static func heredar(_ e: Encargo, a nuevo: URL, apunta: (Ficha) -> Void, falta: (_ ruta: String, _ porque: String) -> Void) throws -> [String]
    {
        let carpetas = ((try? FileManager.default.contentsOfDirectory(atPath: e.suyo.path)) ?? []).filter { !$0.hasPrefix(".") && (try? Self.clase(e.suyo.appendingPathComponent($0)).clase) == .carpeta }
        let sueltas = GruposDeRespaldo.sinDueno(e.grupos, carpetas).filter { !e.grupos.contains($0) && !((try? FileManager.default.contentsOfDirectory(atPath: e.suyo.appendingPathComponent($0).path)) ?? []).isEmpty }
        let lista = (try? Self.manifiesto(de: e.suyo)).flatMap { $0 }
        let esperadas = lista.map { Dictionary($0.fichas.map { ($0.ruta, $0) }) { a, _ in a } }
        for g in sueltas
        {
            var falla: Error?
            var vistas: Set<String> = []
            for o in lista?.omitidos ?? [] where o.ruta == g || Self.esta(o.ruta, en: g) { falta(o.ruta, o.porque) }
            for var f in [Self.fichaDeCarpeta(e.suyo.appendingPathComponent(g), g)] + Self.listar(e.suyo.appendingPathComponent(g), como: g, falla: { falla = falla ?? $1 ?? CocoaError(.fileReadUnknown); _ = $0 })
            {
                let sitio = nuevo.appendingPathComponent(f.ruta)
                vistas.insert(f.ruta)
                switch f.clase
                {
                case .carpeta: try Self.crear(sitio, como: f)
                case .enlace:
                    guard Self.seQueda(f.destino ?? "", desde: f.ruta, raiz: g) else { continue }
                    try FileManager.default.createSymbolicLink(atPath: sitio.path, withDestinationPath: f.destino!)
                case .archivo:
                    do { (f.sha256, f.bytes) = try Self.copiar(e.suyo.appendingPathComponent(f.ruta), sitio, esperado: esperadas?[f.ruta]?.sha256, e.disco) }
                    catch where esperadas?[f.ruta] != nil && !Self.sinEspacio(error) { falta(f.ruta, "ya estaba dañado en el respaldo anterior, que se guarda aparte"); continue }
                }
                apunta(f)
            }
            for f in lista?.fichas ?? [] where Self.esta(f.ruta, en: g) && !vistas.contains(f.ruta) { falta(f.ruta, "ya faltaba en el respaldo anterior, que se guarda aparte") }
            if let falla { throw Falla(motivo: .incompleto, detalle: "No se pudo conservar «\(g)», que solo está en el respaldo anterior: \(Self.porque(falla)).") }
        }
        return sueltas
    }

    private static func poner(_ nuevo: URL, _ respaldos: URL, _ app: String, _ disco: Disco) throws
    {
        let (suyo, viejo) = (Self.lugar(respaldos, app), Self.anterior(respaldos, app))
        let habia = Self.existe(suyo)
        if habia { try disco.mover(suyo, viejo) }
        do { try disco.mover(nuevo, suyo) }
        catch
        {
            if habia { try? disco.mover(viejo, suyo) }
            throw error
        }
    }

    /// Lo que hace AleStore cuando el ayudante dice que terminó: comprobarlo por su cuenta, archivo por archivo, y que sea el de esta operación y traiga todos
    /// los grupos de la app. Si no vale, vuelve el que había.
    static func confirmar(_ respaldos: URL, app: String, pedido: String, grupos: [String], disco: Disco = .deVerdad) throws -> Manifiesto
    {
        let (suyo, viejo) = (Self.lugar(respaldos, app), Self.anterior(respaldos, app))
        do
        {
            let m = try Self.comprobar(suyo, app: app)
            guard m.pedido == pedido else { throw Falla(motivo: .sinConfirmar, detalle: "El que hay es de otra operación.") }
            let trae = Set(m.fichas.filter { $0.clase == .carpeta }.map(\.ruta))
            let faltan = grupos.filter { !trae.contains($0) }
            guard faltan.isEmpty else { throw Falla(motivo: .incompleto, detalle: "No trae lo que la app comparte en \(faltan.joined(separator: ", ")).") }
            Self.jubilar(viejo, por: m, respaldos, app, disco)
            return m
        }
        catch
        {
            if Self.existe(viejo)
            {
                try? Self.tirar(suyo, respaldos, app, disco)
                try? disco.mover(viejo, suyo)
            }
            throw error
        }
    }
}

// MARK: - Restaurar

extension Respaldo
{
    /// Algo que una restauración cambia de sitio. Lo que había se guarda aparte con ese número; si no había nada, al deshacer se quita.
    private struct Cambio: Codable
    {
        var ruta: String
        var habia: Bool
        var numero = 0
    }

    /// El plan, escrito antes de tocar nada: con él se deshace una restauración que se cortó.
    private struct Plan: Codable
    {
        var raices: [String: String]
        var cambios: [Cambio] = []

        func destino(_ ruta: String, _ ahora: [String: URL]) -> URL?
        {
            let raiz = Respaldo.raiz(de: ruta)
            // la carpeta de una app puede cambiar de sitio entre un arranque y otro: vale la de ahora
            guard let base = ahora[raiz] ?? self.raices[raiz].map({ URL(fileURLWithPath: $0) }), ruta.utf8.count > raiz.utf8.count else { return nil }
            return base.appendingPathComponent(Respaldo.resto(ruta, de: raiz))
        }
    }

    private static let archivoDelPlan = "plan.json"
    /// Cómo estaba cada archivo de la app al empezar, y cómo es cada uno de los que se ponen. El que no sea como dice una de las dos listas lo escribió alguien
    /// después.
    private static let archivoDeLoQueHabia = "habia.json"
    private static let archivoDeLoPuesto = "puesto.json"

    /// Lo que se ve de un archivo sin abrirlo. Con la hora sola no basta para saber si es nuevo: lo que se copia con su fecha, o cambia de nombre, parece de
    /// antes, y un reloj adelantado hace nuevo lo viejo.
    private struct Estado: Codable, Equatable
    {
        var clase: Clase?
        var bytes: Int64
        var cambio: Date?
        var destino: String?

        init?(_ x: URL)
        {
            guard let suyo = try? Respaldo.clase(x) else { return nil }
            (self.clase, self.bytes) = (suyo.clase, suyo.bytes)
            self.cambio = suyo.clase == .archivo ? suyo.cambio : nil
            self.destino = suyo.clase == .enlace ? try? FileManager.default.destinationOfSymbolicLink(atPath: x.path) : nil
        }
    }

    /// Cómo está cada archivo de esas carpetas. Las carpetas no cuentan, que una vacía la deja cualquiera. Tampoco las cachés ni lo del sistema.
    private static func foto(_ raices: [String: URL]) -> [String: Estado]
    {
        var sale: [String: Estado] = [:]
        func mirar(_ ruta: String, _ x: URL)
        {
            for nombre in (try? FileManager.default.contentsOfDirectory(atPath: x.path)) ?? []
            {
                let (suya, aqui) = (ruta + "/" + nombre, x.appendingPathComponent(nombre, isDirectory: false))
                guard !Self.delSistema(suya), !Self.seVuelveACrear(suya), let e = Estado(aqui) else { continue }
                if e.clase == .carpeta { mirar(suya, aqui) } else { sale[suya] = e }
            }
        }
        for (ruta, x) in raices { mirar(ruta, x) }
        return sale
    }

    private static func plan(_ intento: URL) -> Plan? { (try? Data(contentsOf: intento.appendingPathComponent(Self.archivoDelPlan))).flatMap { try? JSONDecoder().decode(Plan.self, from: $0) } }

    private static func apartado(_ numero: Int, _ intento: URL) -> URL { intento.appendingPathComponent("antes", isDirectory: true).appendingPathComponent("\(numero)") }

    /// Las restauraciones que no terminaron, de la primera a la última: cada una guarda en su carpeta su plan y lo que apartó. Casi siempre es una o ninguna. Otra va
    /// encima solo si alguien escribió entre las dos, porque deshacer la primera quitaría lo que hay hoy.
    private static func intentos(_ taller: URL) -> [URL]
    {
        return ((try? FileManager.default.contentsOfDirectory(atPath: taller.path)) ?? []).compactMap { Int($0) }.sorted().map { taller.appendingPathComponent("\($0)", isDirectory: true) }
    }

    /// Lo que alguien escribió en la app o en sus grupos después de que una restauración se cortara. Nada, si no se puede saber.
    private static func escritoDespues(_ intento: URL, _ plan: Plan, _ destinos: [String: URL]) -> [String]?
    {
        func lee(_ nombre: String) -> [String: Estado]? { (try? Data(contentsOf: intento.appendingPathComponent(nombre))).flatMap { try? JSONDecoder().decode([String: Estado].self, from: $0) } }
        guard let habia = lee(Self.archivoDeLoQueHabia), let puesto = lee(Self.archivoDeLoPuesto) else { return nil }
        let raices = plan.raices.mapValues { URL(fileURLWithPath: $0, isDirectory: true) }.merging(destinos) { $1 }
        return Self.foto(raices).filter { ruta, x in habia[ruta] != x && puesto[ruta] != x }.map(\.key).sorted()
    }

    /// Los datos de la app van juntos, y los de cada grupo aparte: en un grupo puede escribir otra app.
    private static func conjunto(_ ruta: String) -> String { Self.partes(ruta).first ?? ruta }

    /// Deja los datos como estaban antes de las restauraciones que no terminaron. Los de la app, o los de un grupo, vuelven todos o ninguno: si alguien escribió
    /// ahí después, se quedan como están, porque juntar lo de hoy con lo de antes rompe una base de datos, que va en varios archivos. `pendientes`: lo que no se
    /// pudo. Lo apartado es la única copia: sigue guardado, y se intenta otra vez la próxima. `despues`: lo que se escribió donde no se tocó nada.
    @discardableResult
    static func deshacer(_ taller: URL, _ destinos: [String: URL], disco: Disco = .deVerdad) -> (pendientes: [Omitido], despues: [Omitido])
    {
        Self.borrarSobras(taller, disco)
        guard Self.existe(taller) else { return ([], []) }
        func laApp(_ porque: String) -> [Omitido] { [Omitido(ruta: GruposDeRespaldo.deLaApp, porque: porque, necesario: true)] }
        // en una compilación de prueba el plan estaba suelto, y no decía cómo dejó cada archivo
        if Self.existe(taller.appendingPathComponent(Self.archivoDelPlan)) { return ([], laApp("no se puede saber qué se había cambiado")) }
        var (pendientes, despues, quietos) = ([Omitido](), [Omitido](), Set<String>())
        for x in Self.intentos(taller).reversed()
        {
            // sin plan todavía no se había tocado nada
            if Self.existe(x.appendingPathComponent(Self.archivoDelPlan))
            {
                guard var plan = Self.plan(x), let otros = Self.escritoDespues(x, plan, destinos) else { return (pendientes, despues + laApp("no se puede leer qué se había cambiado")) }
                var quedan: [Cambio] = []
                let hechos = plan.cambios.filter { Self.seHizo($0, x, plan, destinos) }
                for (cual, suyos) in Dictionary(grouping: hechos, by: { Self.conjunto($0.ruta) }).sorted(by: { $0.key < $1.key })
                {
                    if !quietos.contains(cual), cual != GruposDeRespaldo.deLaApp, destinos[cual] == nil, plan.raices[cual].map({ Self.existe(URL(fileURLWithPath: $0)) }) != true
                    {
                        // la app perdió ese grupo, y su carpeta con él: nunca habrá dónde devolverlo. Lo decide la persona, igual que con lo que cambió después
                        despues.append(Omitido(ruta: cual, porque: "la app ya no tiene esa carpeta compartida", necesario: true))
                        quietos.insert(cual)
                    }
                    if !quietos.contains(cual)
                    {
                        let nuevos = otros.filter { Self.conjunto($0) == cual }
                        let noVolvieron = nuevos.isEmpty ? Self.deshacer(suyos, x, plan, destinos, disco) : []
                        despues += nuevos.map { Omitido(ruta: $0, porque: "cambió después de aquella restauración", necesario: true) }
                        pendientes += noVolvieron
                        if nuevos.isEmpty, noVolvieron.isEmpty { continue }
                        quietos.insert(cual)
                    }
                    quedan += suyos
                }
                if !quedan.isEmpty
                {
                    // lo que ya volvió no se vuelve a mirar: desde ahora la app puede escribir ahí
                    plan.cambios = quedan.sorted { $0.numero < $1.numero }
                    if quedan.count < hechos.count { try? disco.escribir(JSONEncoder().encode(plan), x.appendingPathComponent(Self.archivoDelPlan)) }
                    continue
                }
            }
            guard Self.soltar(x, de: taller, disco) else { return (pendientes + laApp("no se pudo recoger lo que se había apartado"), despues) }
        }
        if Self.intentos(taller).isEmpty, !Self.soltar(taller, de: taller, disco) { pendientes += laApp("no se pudo recoger lo que se había apartado") }
        return (pendientes, despues)
    }

    /// ¿Llegó a hacerse? Si se cortó antes, no hay nada que deshacer.
    private static func seHizo(_ c: Cambio, _ intento: URL, _ plan: Plan, _ destinos: [String: URL]) -> Bool
    {
        if Self.existe(Self.apartado(c.numero, intento)) { return true }
        return !c.habia && !Self.existe(intento.appendingPathComponent("nuevo").appendingPathComponent(c.ruta)) && plan.destino(c.ruta, destinos).map(Self.existe) == true
    }

    private static func deshacer(_ cambios: [Cambio], _ intento: URL, _ plan: Plan, _ destinos: [String: URL], _ disco: Disco) -> [Omitido]
    {
        var pendientes: [Omitido] = []
        for c in cambios.reversed()
        {
            let guardado = Self.apartado(c.numero, intento)
            guard let destino = plan.destino(c.ruta, destinos) else { pendientes.append(Omitido(ruta: c.ruta, porque: "la app ya no tiene esa carpeta", necesario: true)); continue }
            do
            {
                // lo que hay puesto es una copia de lo del respaldo: es lo único que se borra
                if Self.existe(destino) { Self.borrarDelTodo(destino, disco) }
                if Self.existe(destino) { try disco.borrar(destino) }
                if Self.existe(guardado) { try Self.mudar(guardado, destino, disco) }
            }
            catch { pendientes.append(Omitido(ruta: c.ruta, porque: Self.porque(error), necesario: true)) }
        }
        return pendientes
    }

    /// Lo que ya no hace falta se aparta de un golpe y después se borra: un apagón a la mitad no deja medio plan que deshacer. Lo que no se deje borrar no detiene
    /// nada, y se intenta otra vez la próxima.
    private static func soltar(_ x: URL, de taller: URL, _ disco: Disco) -> Bool
    {
        guard Self.existe(x) else { return true }
        let junto = taller.deletingLastPathComponent()
        let libre = (1...).lazy.map { junto.appendingPathComponent("\(Self.sobras)-\($0)", isDirectory: true) }.first { !Self.existe($0) }!
        do { try disco.mover(x, libre) } catch { return false }
        Self.borrarDelTodo(libre, disco)
        return true
    }

    private static func borrarSobras(_ taller: URL, _ disco: Disco)
    {
        let junto = taller.deletingLastPathComponent()
        for x in (try? FileManager.default.contentsOfDirectory(atPath: junto.path)) ?? [] where x.hasPrefix(Self.sobras) { Self.borrarDelTodo(junto.appendingPathComponent(x), disco) }
    }

    /// Cambia algo de sitio. A una carpeta de solo lectura no la deja el disco: se le da permiso ese momento, y se le devuelve el suyo.
    private static func mudar(_ de: URL, _ a: URL, _ disco: Disco) throws
    {
        do { try disco.mover(de, a) }
        catch
        {
            guard (try? Self.clase(de))?.clase == .carpeta, !Self.existe(a), let modo = ((try? FileManager.default.attributesOfItem(atPath: de.path))?[.posixPermissions] as? NSNumber)?.intValue, modo & 0o200 == 0 else { throw error }
            func pon(_ x: Int, _ donde: URL) throws { try FileManager.default.setAttributes([.posixPermissions: NSNumber(value: x)], ofItemAtPath: donde.path) }
            try pon(modo | 0o200, de)
            do { try disco.mover(de, a) } catch { try? pon(modo, de); throw error }
            try? pon(modo, a)
        }
    }

    /// De una carpeta de solo lectura no se puede quitar nada: entonces se le da permiso antes, a ella y a las de dentro.
    private static func borrarDelTodo(_ x: URL, _ disco: Disco)
    {
        if (try? disco.borrar(x)) != nil { return }
        func abrir(_ x: URL)
        {
            // por un enlace se le cambiaría el permiso a lo que señala, que puede estar en uso
            guard let suya = (try? Self.clase(x))?.clase, suya != .enlace else { return }
            #if canImport(Darwin)
            try? FileManager.default.setAttributes([.immutable: false], ofItemAtPath: x.path)
            #endif
            guard suya == .carpeta else { return }
            try? FileManager.default.setAttributes([.posixPermissions: NSNumber(value: 0o700)], ofItemAtPath: x.path)
            for dentro in (try? FileManager.default.contentsOfDirectory(atPath: x.path)) ?? [] { abrir(x.appendingPathComponent(dentro)) }
        }
        abrir(x)
        try? disco.borrar(x)
    }

    /// Uno de antes de los manifiestos: no se puede saber si estaba entero, pero sí que vuelve todo lo que tiene.
    private static func inventario(_ carpeta: URL, app: String) throws -> Manifiesto
    {
        guard Self.existe(carpeta.appendingPathComponent(GruposDeRespaldo.deLaApp)) else { throw Falla(motivo: .noHay) }
        var omitidos: [Omitido] = []
        let hay = Self.listar(carpeta, como: "") { omitidos.append(Omitido(ruta: $0, porque: Self.porque($1), necesario: $1 != nil && !Self.prescindible($0))) }
        let fichas = hay.compactMap { x -> Ficha? in
            var f = x
            if f.clase == .enlace, !Self.seQueda(f.destino ?? "", desde: f.ruta, raiz: Self.raiz(de: f.ruta)) { return nil }
            guard f.clase == .archivo else { return f }
            guard let r = try? Self.resumen(carpeta.appendingPathComponent(f.ruta)) else
            {
                omitidos.append(Omitido(ruta: f.ruta, porque: "no se puede leer", necesario: !Self.prescindible(f.ruta)))
                return nil
            }
            (f.sha256, f.bytes) = (r.sha256, r.bytes)
            return f
        }
        return Manifiesto(version: 0, app: app, cuando: 0, fichas: fichas, omitidos: omitidos)
    }

    /// Lo que pasó con una restauración.
    struct Vuelta: Sendable
    {
        var manifiesto: Manifiesto
        /// Lo que no volvió, o ya no estaba en el respaldo.
        var omitidos: [Omitido]
        /// Las carpetas del respaldo que la app no tiene dónde recibir. Siguen en él.
        var sinSitio: [String]
        /// Volvió todo, y el respaldo se puede comprobar. Uno de antes de los manifiestos no se borra solo.
        var entera: Bool { self.sinSitio.isEmpty && self.manifiesto.version > 0 && !self.omitidos.contains(where: \.necesario) }
    }

    /// Devuelve a una app lo que tiene su respaldo. Primero lo copia y lo comprueba todo al lado; solo entonces lo cambia por lo que hay, y si algo falla
    /// lo deja como estaba. Al terminar, la app tiene lo que había ese día: lo que creó después se va, salvo lo que el respaldo dice que no pudo guardar.
    static func restaurar(_ e: Encargo, avance: Avance? = nil) throws -> Vuelta
    {
        let (disco, destinos, taller, suyo) = (e.disco, e.destinos, e.taller, e.suyo)
        // si alguien escribió después de otra que se cortó, esta va encima: si tampoco termina, todo queda como está ahora, y lo que apartó aquella sigue guardado
        let pendientes = Self.deshacer(taller, destinos, disco: disco).pendientes
        let intento = taller.appendingPathComponent("\((Self.intentos(taller).last.flatMap { Int($0.lastPathComponent) } ?? 0) + 1)", isDirectory: true)
        guard pendientes.isEmpty else { throw Falla(motivo: .noVolvio, detalle: "Una restauración anterior se cortó y todavía no se pudo deshacer.", omitidos: pendientes) }
        Self.recuperar(e.respaldos, app: e.app, disco: disco)
        // se pidió volver a ese día, o se trajo de fuera, y todavía no ha vuelto: quien después activa la app está terminando aquello
        var e = e
        if let razon = Self.porQueSeConserva(suyo, e.respaldos, e.app), [.elegido, .traido].contains(razon) { e.aEseDia = true }

        guard Self.existe(suyo) else { throw Falla(motivo: .noHay) }
        let lista = try Self.manifiesto(de: suyo)
        let m = try lista ?? Self.inventario(suyo, app: e.app)
        var danado: Falla?
        if lista != nil
        {
            do { try Self.comprobar(suyo, app: e.app) }
            catch let f as Falla where f.motivo == .danado && !f.omitidos.isEmpty && m.app == e.app && Self.esCoherente(m) { danado = f }
        }

        // la carpeta de un grupo puede usarla también otra app: devolverla le quitaría lo que guardó después del respaldo
        let compartidas = Self.compartidas(e, m)
        guard compartidas.cambiaron.isEmpty || e.gruposComoHoy else { throw Self.chocan(compartidas.cambiaron) }
        let quietas = Set(compartidas.siguen + compartidas.cambiaron.map(\.grupo))

        var omitidos = (danado?.omitidos ?? []).filter { !quietas.contains(Self.raiz(de: $0.ruta)) }
        let malas = Set(omitidos.map(\.ruta))
        var plan = Plan(raices: destinos.mapValues(\.path))
        func estaHoy(_ ruta: String) -> Bool { plan.destino(ruta, destinos).map(Self.existe) == true }
        /// Lo que se queda como está hoy en la app, porque el respaldo no lo tiene o no se pudo traer. De una base de datos se queda todo: con el diario de otro
        /// día se rompe.
        func seQuedan() -> Set<String>
        {
            let deHoy = (m.omitidos + omitidos).map(\.ruta).filter { !quietas.contains(Self.raiz(de: $0)) && estaHoy($0) }
            let (bases, dichos) = (Dictionary(deHoy.map { (Self.base(de: $0), $0) }) { a, _ in a }, Set(omitidos.map(\.ruta)))
            var sale = Set(deHoy)
            for f in m.fichas where f.clase == .archivo && !sale.contains(f.ruta) && destinos[Self.raiz(de: f.ruta)] != nil
            {
                guard let otro = bases[Self.base(de: f.ruta)] else { continue }
                sale.insert(f.ruta)
                if dichos.contains(f.ruta) { continue }
                omitidos.append(Omitido(ruta: f.ruta, porque: "es de la misma base de datos que \(Self.partes(otro).last ?? otro), que se queda como está hoy", necesario: !Self.prescindible(f.ruta)))
            }
            return sale.union(bases.keys.flatMap { b in [b] + Self.diarios.map { b + $0 } }.filter(estaHoy))
        }
        var intocables = seQuedan()
        if var f = danado, !omitidos.isEmpty, !e.tolera
        {
            (f.omitidos, f.conTolera) = (omitidos, true)
            throw f
        }

        let fichas = m.fichas.filter { f in destinos[Self.raiz(de: f.ruta)] != nil && !malas.contains(f.ruta) && !quietas.contains(Self.raiz(de: f.ruta)) }
        let total = fichas.reduce(0) { $0 + $1.bytes }
        let (nuevo, antes) = (intento.appendingPathComponent("nuevo", isDirectory: true), intento.appendingPathComponent("antes", isDirectory: true))
        var (bien, deAntes) = (false, [String: Registro.Vista?]())
        defer
        {
            if !bien
            {
                let quedo = Self.deshacer(taller, destinos, disco: disco)
                // volvió todo a su sitio: lo de cada grupo sigue viniendo de donde venía
                if !deAntes.isEmpty, quedo.pendientes.isEmpty, quedo.despues.isEmpty
                {
                    var registro = Self.registro(e.respaldos)
                    for (carpeta, x) in deAntes { registro.vistas[carpeta] = x }
                    try? Self.apuntar(registro, e.respaldos, disco)
                }
            }
        }
        for x in [nuevo, antes] { try FileManager.default.createDirectory(at: x, withIntermediateDirectories: true) }
        try Self.cabe(total, en: taller, disco)

        func omite(_ ruta: String, _ error: Error) throws
        {
            if Self.sinEspacio(error) { throw Falla(motivo: .sinEspacio, detalle: "Se llenó al devolver \(ruta).") }
            omitidos.append(Omitido(ruta: ruta, porque: Self.porque(error), necesario: !Self.prescindible(ruta)))
        }

        var hechos: Int64 = 0
        avance?(0, total)
        for f in fichas
        {
            let copia = nuevo.appendingPathComponent(f.ruta)
            do
            {
                switch f.clase
                {
                case .carpeta: try Self.crear(copia, como: f)
                case .enlace: try FileManager.default.createSymbolicLink(atPath: copia.path, withDestinationPath: f.destino!)
                case .archivo:
                    _ = try Self.copiar(suyo.appendingPathComponent(f.ruta), copia, esperado: f.sha256, disco)
                    hechos += f.bytes
                    avance?(hechos, total)
                }
            }
            catch { try omite(f.ruta, error) }
        }
        intocables = seQuedan()
        if !e.tolera, omitidos.contains(where: \.necesario) { throw Falla(motivo: .noVolvio, omitidos: omitidos, conTolera: true) }

        let enLista = Set(m.fichas.map(\.ruta))
        // las versiones de antes se saltaban lo oculto sin decirlo. Lo que la app tiene así no sobra: el respaldo no sabe nada de ello
        let ocultos = m.version > 0 ? [] : e.raices.flatMap { r in Self.listar(r.carpeta, como: r.ruta) { _, _ in }.map(\.ruta) }.filter { Self.partes($0).last?.utf8.first == UInt8(ascii: ".") && !enLista.contains($0) }
        omitidos += ocultos.map { Omitido(ruta: $0, porque: "es un archivo oculto, y ese respaldo es de una versión que no los guardaba: se queda como está", necesario: false) }

        // de aquí en adelante solo se cambian cosas de sitio. Lo intocable no se toca: se cambia lo de alrededor
        intocables.formUnion(ocultos)
        let hijos = Dictionary(grouping: fichas.map(\.ruta), by: Self.arriba(de:))
        var encima = Set<String>()
        for x in intocables where estaHoy(x)
        {
            var arriba = Self.arriba(de: x)
            while !arriba.isEmpty, encima.insert(arriba).inserted { arriba = Self.arriba(de: arriba) }
        }
        let puesto = fichas.filter { $0.clase != .carpeta }.reduce(into: [String: Estado]()) { sale, f in sale[f.ruta] = Estado(nuevo.appendingPathComponent(f.ruta)) }
        func apunta(_ x: some Encodable, _ nombre: String) throws
        {
            do { try disco.escribir(JSONEncoder().encode(x), intento.appendingPathComponent(nombre)) }
            catch where Self.sinEspacio(error) { throw Falla(motivo: .sinEspacio, detalle: "Se llenó al apuntar lo que se iba a cambiar.") }
        }
        let habia = Self.foto(destinos)
        try apunta(habia, Self.archivoDeLoQueHabia)
        try apunta(puesto, Self.archivoDeLoPuesto)

        /// Qué hay que cambiar en una carpeta: lo que trae el respaldo, y lo que no estaba ese día. Lo del sistema y lo que se crea solo se queda.
        func cambios(en carpeta: String) throws -> [Cambio]
        {
            let suya = destinos[carpeta] ?? plan.destino(carpeta, destinos)
            let hay = ((try? FileManager.default.contentsOfDirectory(atPath: suya?.path ?? "")) ?? []).sorted().map { carpeta + "/" + $0 }
            // en las cachés se queda lo que no estaba ese día, menos el diario de una base que sí vuelve
            let sobran = hay.filter { !enLista.contains($0) && !Self.delSistema($0) && (!Self.prescindible($0) || enLista.contains(Self.base(de: $0))) }
            var sale: [Cambio] = []
            for x in (hijos[carpeta] ?? []) + sobran where !intocables.contains(x)
            {
                let (viene, esta) = ((try? Self.clase(nuevo.appendingPathComponent(x)))?.clase, plan.destino(x, destinos).flatMap { try? Self.clase($0) })
                // un enlace a otra carpeta se cambia él, no lo que hay donde señala
                if !encima.contains(x) || esta?.clase != .carpeta { if esta != nil || viene != nil { sale.append(Cambio(ruta: x, habia: esta != nil)) } }
                else if viene == nil || viene == .carpeta { sale += try cambios(en: x) }
                else { try omite(x, CocoaError(.fileWriteFileExists, userInfo: [NSLocalizedDescriptionKey: "en su lugar hay una carpeta con algo que el respaldo no tiene"])) }
            }
            return sale
        }
        let enteras = Set((m.omitidos + omitidos).map(\.ruta)).union(quietas)
        // copiar tarda, y mientras tanto la otra app pudo escribir algo que el respaldo ya no tiene
        let ahoraChocan = compartidas.vuelven.sorted { $0.key < $1.key }.compactMap { g, x in destinos[g].flatMap { Self.huella(g, $0) != x.huella ? Self.fechas(g, $0, e, m) : nil } }
        guard ahoraChocan.isEmpty else { throw Self.chocan(ahoraChocan) }
        // se apunta antes de tocar un grupo que ya no se sabe qué tiene: si esto se corta, más vale preguntar de más
        let cambian = e.grupos.filter { enLista.contains($0) && !enteras.contains($0) }
        var (turno, apuntadas) = (0, [String: String]())
        if !cambian.isEmpty
        {
            var registro = Self.registro(e.respaldos)
            registro.turno += 1
            turno = registro.turno
            for g in cambian
            {
                guard let carpeta = destinos[g].flatMap(registro.nombre) else { continue }
                apuntadas[g] = carpeta
                deAntes[carpeta] = .some(registro.vistas[carpeta])
                registro.apunta(Linea(tramos: [.init(carpeta: carpeta, desde: turno)], carpeta: carpeta, turno: turno), "", de: carpeta)
            }
            do { try Self.apuntar(registro, e.respaldos, disco) } catch { throw Falla(motivo: Self.sinEspacio(error) ? .sinEspacio : .noVolvio, detalle: "No se pudo apuntar lo que se iba a cambiar.") }
        }
        var noSeMovieron: Set<String> = []
        var faltan = try e.raices.filter { enLista.contains($0.ruta) && !enteras.contains($0.ruta) }.flatMap { try cambios(en: $0.ruta) }
        while !faltan.isEmpty
        {
            let desde = plan.cambios.count
            for c in faltan { plan.cambios.append(Cambio(ruta: c.ruta, habia: c.habia, numero: plan.cambios.count)) }
            faltan = []
            try apunta(plan, Self.archivoDelPlan)
            for c in plan.cambios[desde...]
            {
                let (copia, guardado) = (nuevo.appendingPathComponent(c.ruta), Self.apartado(c.numero, intento))
                guard let destino = plan.destino(c.ruta, destinos) else { continue }
                do
                {
                    if c.habia { try Self.mudar(destino, guardado, disco) }
                    if Self.existe(copia) { try Self.mudar(copia, destino, disco) }
                }
                catch
                {
                    // si lo de hoy no puede volver a su sitio, lo apartado es la única copia: se deshace todo
                    if Self.existe(guardado), !Self.existe(destino) { try Self.mudar(guardado, destino, disco) }
                    // iOS no deja mover algunas carpetas suyas: se cambia lo de dentro
                    if c.habia, (try? Self.clase(destino))?.clase == .carpeta, (try? Self.clase(copia))?.clase == .carpeta { faltan += try cambios(en: c.ruta); continue }
                    try omite(c.ruta, error)
                    if c.habia { noSeMovieron.insert(c.ruta) }
                }
            }
        }

        // de una base de datos que no se dejó cambiar entera, lo que sí cambió vuelve a ser lo de hoy
        let rotas = Set(noSeMovieron.map(Self.base(de:)))
        let aMedias = plan.cambios.filter { rotas.contains(Self.base(de: $0.ruta)) && !noSeMovieron.contains($0.ruta) && Self.seHizo($0, intento, plan, destinos) }
        if !aMedias.isEmpty
        {
            guard Self.deshacer(aMedias, intento, plan, destinos, disco).isEmpty else { throw Falla(motivo: .noVolvio, omitidos: omitidos, conTolera: true) }
            omitidos += aMedias.map { Omitido(ruta: $0.ruta, porque: "es de una base de datos que no se dejó cambiar entera: se queda como está hoy", necesario: !Self.prescindible($0.ruta)) }
        }

        // que cada cosa esté donde debe. Su contenido ya se comprobó, y cambiarla de sitio no lo toca
        let fuera = intocables.union(omitidos.map(\.ruta))
        for f in fichas where f.ruta != Self.raiz(de: f.ruta) && !fuera.contains(where: { f.ruta == $0 || Self.esta(f.ruta, en: $0) })
        {
            guard let destino = plan.destino(f.ruta, destinos) else { continue }
            let x = try? Self.clase(destino)
            if x?.clase != f.clase || x?.bytes != f.bytes { try omite(f.ruta, CocoaError(.fileReadCorruptFile, userInfo: [NSLocalizedDescriptionKey: "no quedó en su sitio"])) }
        }
        if !e.tolera, omitidos.contains(where: \.necesario) { throw Falla(motivo: .noVolvio, omitidos: omitidos, conTolera: true) }
        // aquí termina: sin el plan ya no hay nada que deshacer
        guard Self.soltar(taller, de: taller, disco) else { throw Falla(motivo: .noVolvio, detalle: "No se pudo recoger lo que se había apartado.") }
        bien = true
        // ahora ya se sabe: continúa lo del respaldo, menos lo que no volvió
        if !apuntadas.isEmpty
        {
            // se lee otra vez: mientras este movía archivos, otro ayudante pudo apuntar lo suyo
            var registro = Self.registro(e.respaldos)
            for (g, carpeta) in apuntadas
            {
                let (faltan, quedo) = (omitidos.filter { Self.esta($0.ruta, en: g) }, Self.foto([g: destinos[g]!]))
                // lo que no es como lo puso este ni como estaba lo escribió otra app mientras tanto
                let nadieEscribio = quedo.allSatisfy { $0.value == puesto[$0.key] || $0.value == habia[$0.key] }
                    && puesto.keys.allSatisfy { x in !Self.esta(x, en: g) || quedo[x] != nil || Self.delSistema(x) || Self.seVuelveACrear(x) || faltan.contains { $0.ruta == x } }
                let linea = Self.lineaAlVolver(m.lineas?[g], a: carpeta, en: turno, sin: faltan.filter(\.necesario).map { Self.resto($0.ruta, de: g) }, sobre: compartidas.vuelven[g]?.linea, intacta: e.noEstaba && !e.aEseDia && nadieEscribio)
                registro.apunta(linea, Self.huella(quedo, g, destinos[g]!), de: carpeta)
            }
            try? Self.apuntar(registro, e.respaldos, disco)
        }
        avance?(total, total)

        let sinSitio = Set(m.fichas.map { Self.raiz(de: $0.ruta) }).subtracting([GruposDeRespaldo.deLaApp]).filter { r in destinos[r] == nil && m.fichas.contains { Self.esta($0.ruta, en: r) } }.sorted()
        // de uno que no dejó de cambiar sí hay copia. Si no se puso, porque la app tiene el suyo, es algo que falta por volver
        let nunca = m.omitidos.filter { o in !malas.contains(o.ruta) && !omitidos.contains { $0.ruta == o.ruta } }
            .map { Omitido(ruta: $0.ruta, porque: $0.porque, necesario: $0.necesario, nuncaEstuvo: !(enLista.contains($0.ruta) && intocables.contains($0.ruta))) }
        let dejadas = compartidas.cambiaron.map { Omitido(ruta: $0.grupo, porque: "también la usa otra app: se queda como está hoy", necesario: true) }
            + compartidas.siguen.map { Omitido(ruta: $0, porque: "también la usa otra app\(compartidas.dudas.contains { [g = $0] x in Self.esta(x, en: g) } ? "" : ", y no le falta nada"): se queda como está hoy", necesario: false) }
            + compartidas.dudas.map { Omitido(ruta: $0, porque: "lo usa también otra app y se queda como está hoy, aunque en el respaldo parece más nuevo: por eso se conserva", necesario: true, porSiAcaso: true) }
        return Vuelta(manifiesto: m, omitidos: omitidos + nunca + dejadas, sinSitio: sinSitio)
    }

    /// Las carpetas de grupos que usa también otra app. `siguen`: no hay nada que devolverles, porque tienen todo lo que trae el respaldo, o porque la app no estaba
    /// puesta y lo de hoy continúa lo que ella dejó: es como si no se hubiera ido. `vuelven`: hoy no hay nada, o es el respaldo el que tiene todo lo de hoy. Se
    /// devuelven, y nadie pierde nada. `cambiaron`: cada parte tiene algo que la otra no, y eso lo decide la persona.
    /// `dudas`: de las que siguen, los archivos que hoy están de otra forma y con una fecha más vieja que en el respaldo. Puede haberlos puesto ahí quien no lleva
    /// estas cuentas, como la 0.1.7. Que falte uno no dice nada: lo normal es que la otra app ya lo usara y lo borrara.
    private static func compartidas(_ e: Encargo, _ m: Manifiesto) -> (siguen: [String], dudas: [String], cambiaron: [Compartida], vuelven: [String: (linea: Linea?, huella: String)])
    {
        var sale = (siguen: [String](), dudas: [String](), cambiaron: [Compartida](), vuelven: [String: (linea: Linea?, huella: String)]())
        let registro = Self.registro(e.respaldos)
        for g in e.grupos.sorted() where e.noEstaba || e.deOtras.contains(g)
        {
            guard let carpeta = e.destinos[g] else { continue }
            let hoy = Self.foto([g: carpeta]), huella = Self.huella(hoy, g, carpeta)
            let (suLinea, deHoy) = (m.lineas?[g], registro.nombre(carpeta).map { registro.linea(de: $0, huella, en: registro.turno + 1) })
            if hoy.isEmpty { sale.vuelven[g] = (deHoy, huella); continue }
            let suyas = m.fichas.filter { $0.clase != .carpeta && Self.esta($0.ruta, en: g) && !Self.delSistema($0.ruta) && !Self.seVuelveACrear($0.ruta) }
            if suyas.isEmpty { sale.siguen.append(g); continue }
            func esIgual(_ f: Ficha) -> Bool
            {
                guard let x = hoy[f.ruta], x.clase == f.clase, x.destino == f.destino else { return false }
                return f.clase != .archivo || (x.bytes == f.bytes && (try? Self.resumen(carpeta.appendingPathComponent(Self.resto(f.ruta, de: g))).sha256) == f.sha256)
            }
            if e.noEstaba, !e.aEseDia, deHoy?.tiene(suyas.map { Self.resto($0.ruta, de: g) }, de: suLinea) == true
            {
                sale.siguen.append(g)
                let suyo = Self.foto([g: e.suyo.appendingPathComponent(g)])
                sale.dudas += suyas.filter { f in Self.fecha(hoy[f.ruta]).map { $0 < Self.fecha(suyo[f.ruta], de: m) ?? .min } == true && !esIgual(f) }.map(\.ruta)
                continue
            }
            if suLinea?.tiene(hoy.keys.map { Self.resto($0, de: g) }, de: deHoy) == true { sale.vuelven[g] = (deHoy, huella); continue }
            // no se sabe de dónde viene cada uno. Antes de preguntar se comparan: si todo lo de uno está igual en el otro, no hay nada que elegir
            let iguales = suyas.filter(esIgual).count
            if iguales == suyas.count { sale.siguen.append(g) } else if iguales == hoy.count { sale.vuelven[g] = (deHoy, huella) } else { sale.cambiaron.append(Self.fechas(g, carpeta, e, m)) }
        }
        return sale
    }

    /// Cuándo cambió un archivo por última vez, en segundos desde 1970. `de`: está en ese respaldo. Al abrir un ZIP cada uno se escribe de nuevo, con la fecha de ese
    /// día, y ninguno puede ser posterior al respaldo que lo trae.
    private static func fecha(_ x: Estado?, de m: Manifiesto? = nil) -> Int64?
    {
        guard let suya = x?.cambio.map({ Int64($0.timeIntervalSince1970) }) else { return nil }
        return m.map { $0.version > 0 ? min(suya, $0.cuando) : suya } ?? suya
    }
    private static func fechas(_ grupo: String, _ carpeta: URL, _ e: Encargo, _ m: Manifiesto) -> Compartida
    {
        func ultima(_ x: URL, _ m: Manifiesto? = nil) -> Int64? { Self.foto([grupo: x]).values.compactMap { Self.fecha($0, de: m) }.max() }
        return Compartida(grupo: grupo, hoy: ultima(carpeta), respaldo: ultima(e.suyo.appendingPathComponent(grupo), m))
    }
    private static func chocan(_ x: [Compartida]) -> Falla { Falla(motivo: .noVolvio, detalle: "También usa esa carpeta otra app, y hoy no está como en el respaldo: \(x.map(\.grupo).joined(separator: ", ")).", deOtra: x) }
}

// MARK: - Traer uno de fuera

extension Respaldo
{
    /// Pone un respaldo que la persona trae de fuera, ya abierto en una carpeta. Hasta que se sabe que sirve, no se toca ni el que hay ni el de antes. El que
    /// había queda guardado. Devuelve si se pudo comprobar: uno viejo no trae su lista. El que había pasa a ser el de antes, y el de antes se va: si alguno de
    /// esos dos no se puede comprobar, no se sabe cuál es el bueno, y se detiene con `conTolera` hasta que la persona diga `reemplaza`.
    @discardableResult
    static func importar(_ carpeta: URL, app: String, en respaldos: URL, reemplaza: Bool = false, disco: Disco = .deVerdad) throws -> Bool
    {
        Self.recuperar(respaldos, app: app, disco: disco)
        let nuevo = Self.enCurso(respaldos).appendingPathComponent(app + "~" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: nuevo, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: nuevo) }
        // lo que añaden un Mac o un Windows al copiar o comprimir no es del respaldo, y al comprimir la carpeta entera queda un escalón más adentro
        let deUnMac = { (x: String) in [".DS_Store", "__MACOSX", "desktop.ini", "Thumbs.db"].contains(x) || x.hasPrefix("._") }
        var carpeta = carpeta
        if !Self.existe(carpeta.appendingPathComponent(GruposDeRespaldo.deLaApp)), case let x = try FileManager.default.contentsOfDirectory(atPath: carpeta.path).filter({ !deUnMac($0) }), x.count == 1
        {
            carpeta.appendPathComponent(x[0], isDirectory: true)
        }
        for x in try FileManager.default.contentsOfDirectory(atPath: carpeta.path) where !deUnMac(x)
        {
            do { try disco.copiar(carpeta.appendingPathComponent(x), nuevo.appendingPathComponent(x)) } catch { throw Self.sinEspacio(error) ? Falla(motivo: .sinEspacio) : error }
        }
        guard Self.existe(nuevo.appendingPathComponent(GruposDeRespaldo.deLaApp)) else { throw Falla(motivo: .noHay, detalle: "Esa carpeta no es un respaldo: no trae la carpeta «App».") }

        let trae = try Self.manifiesto(de: nuevo)
        if var m = trae
        {
            guard GruposDeRespaldo.sinEquipo(m.app) == GruposDeRespaldo.sinEquipo(app) else { throw Falla(motivo: .danado, detalle: "Es de «\(m.app)».") }
            guard Self.esCoherente(m) else { throw Falla(motivo: .danado, detalle: "Su lista de archivos no es coherente.") }
            // también las dejan dentro de cada carpeta que se mira. Las que nombra la lista son de la app
            let suyas = Set(m.fichas.map(\.ruta))
            for x in Self.listar(nuevo, como: "", falla: { _, _ in }) where !suyas.contains(x.ruta) && Self.partes(x.ruta).contains(where: deUnMac) { try? disco.borrar(nuevo.appendingPathComponent(x.ruta)) }
            // un ZIP no guarda los enlaces, y algunos tampoco las carpetas vacías: se rehacen con lo que dice la lista
            for f in m.fichas where f.clase == .carpeta && !Self.existe(nuevo.appendingPathComponent(f.ruta)) { try Self.crear(nuevo.appendingPathComponent(f.ruta), como: f) }
            for f in m.fichas where f.clase == .enlace && !Self.existe(nuevo.appendingPathComponent(f.ruta)) { try? FileManager.default.createSymbolicLink(atPath: nuevo.appendingPathComponent(f.ruta).path, withDestinationPath: f.destino!) }
            try Self.comprobar(nuevo, app: m.app)
            // hecho con otra cuenta es la misma app con otro final
            if m.app != app
            {
                m.app = app
                m.sello = m.suSello()
                try disco.escribir(JSONEncoder().encode(m), nuevo.appendingPathComponent(Self.archivoDelManifiesto))
            }
        }

        let (suyo, bak, cambiando, saliente) = (Self.lugar(respaldos, app), Self.lugarDelDeAntes(respaldos, app), Self.cambiando(respaldos, app), Self.saliente(respaldos, app))
        // se apunta antes de mover, por si se corta justo después. Si no llega a entrar, queda apuntado lo de antes
        let conservados = Self.conservados(respaldos, app)
        var bien = false
        defer { if !bien { Self.apuntar(conservados, respaldos, app) } }
        guard Self.existe(suyo) else
        {
            try Self.conservarAntesDeMover(nuevo, .traido, respaldos, app)
            try disco.mover(nuevo, suyo)
            bien = true
            return trae != nil
        }
        // de uno que trajo y cambia por otro sin haberlo devuelto, ya dijo que no era ese. Se olvida al final: si esto se corta, vuelve a su lugar
        let noEraEse = Self.porQueSeConserva(suyo, respaldos, app) == .traido && !Self.tieneLoQueFalta(suyo, respaldos, app)
        if !noEraEse { Self.conservarAlSalir(suyo, respaldos, app) }
        // el de antes se va, menos si es de los que no se borran solos, o si guarda de un grupo algo que no está en los otros dos: entonces pasa a esperar detrás
        let (deBak, deSuyo) = ((try? Self.manifiesto(de: bak)).flatMap { $0 }, (try? Self.manifiesto(de: suyo)).flatMap { $0 })
        let esUnico = deBak.map { x in deSuyo.map { Self.tieneLoUnico(x, sin: $0) } == true && trae.map { Self.tieneLoUnico(x, sin: $0) } != false } == true
        let detras = Self.existe(bak) && (esUnico || Self.porQueSeConserva(bak, respaldos, app) != nil) ? Self.sitioLibre(respaldos, app) : nil
        if !reemplaza, detras == nil, Self.existe(bak), ![suyo, bak].allSatisfy({ (try? Self.comprobar($0, app: app)) != nil })
        {
            throw Falla(motivo: .sinConfirmar, detalle: "Se borraría el que había antes, y no se puede comprobar cuál de los dos que tienes está entero.", conTolera: true)
        }
        do
        {
            try Self.conservarAntesDeMover(nuevo, .traido, respaldos, app)
            try disco.mover(suyo, cambiando)
            try disco.mover(nuevo, suyo)
            if Self.existe(bak) { try disco.mover(bak, detras ?? saliente) }
            try disco.mover(cambiando, bak)
        }
        catch
        {
            if !Self.existe(bak), let x = [saliente, detras].compactMap({ $0 }).first(where: Self.existe) { try? disco.mover(x, bak) }
            if Self.existe(cambiando)
            {
                if Self.existe(suyo) { try? disco.mover(suyo, nuevo) }
                try? disco.mover(cambiando, suyo)
            }
            throw error
        }
        bien = true
        if noEraEse { Self.conservar(bak, nil, respaldos, app) }
        try? disco.borrar(saliente)
        return trae != nil
    }

    /// Un cambio de un respaldo por otro: cuál estaba en su lugar, cuál era el primero de los de antes, y por qué se conservaba cada uno. Sirve para desistir.
    struct DiaPedido: Sendable
    {
        fileprivate let estaba: String?
        fileprivate let primero: String?
        fileprivate let antes: [String: Razon]
    }

    /// Cambia el respaldo por uno de los de antes: el que eligió la persona, o el primero. No se borra ninguno, y el que vuelve a su lugar tampoco se irá solo hasta
    /// que llegue a la app, aunque AleStore se cierre antes.
    @discardableResult
    static func intercambiar(_ respaldos: URL, app: String, con cual: URL? = nil, disco: Disco = .deVerdad) throws -> DiaPedido
    {
        // al recuperar, el que esperaba detrás puede pasar a ser el primero: el elegido se busca por sus señas, no por su nombre
        let señas = cual.map { Self.seña($0) ?? "" }
        Self.recuperar(respaldos, app: app, disco: disco)
        let suyo = Self.lugar(respaldos, app)
        guard let elegido = Self.losDeAntes(respaldos, app).first(where: { señas == nil || Self.seña($0) == señas }) else { throw Falla(motivo: .noHay) }
        // antes de moverlos, por si se corta justo después. Si no se dejan mover, queda apuntado lo de antes
        let pedido = DiaPedido(estaba: Self.seña(suyo), primero: Self.seña(Self.lugarDelDeAntes(respaldos, app)), antes: Self.conservados(respaldos, app))
        Self.conservarAlSalir(suyo, respaldos, app)
        // si lo pone AleStore nadie eligió ese día, a no ser que ya lo hubiera pedido o traído antes y siga sin volver
        let antes = pedido.antes[Self.seña(elegido) ?? ""]
        do
        {
            try Self.conservarAntesDeMover(elegido, cual != nil ? .elegido : antes == .elegido || antes == .traido ? antes : .falta, respaldos, app)
            try Self.cambiarDeLugar(elegido, respaldos, app, disco)
            return pedido
        }
        catch { Self.apuntar(pedido.antes, respaldos, app); throw error }
    }

    /// No se restauró: cada uno vuelve a su sitio y a lo que se apuntaba de él. Si lo pedido ya había llegado a la app, se quedan como cuando todo sale bien: lo
    /// que ella tenía antes solo está en el otro, y en su lugar se iría con el siguiente respaldo.
    static func desistir(_ pedido: DiaPedido, _ respaldos: URL, app: String, disco: Disco = .deVerdad) throws
    {
        Self.recuperar(respaldos, app: app, disco: disco)
        let (suyo, bak) = (Self.lugar(respaldos, app), Self.lugarDelDeAntes(respaldos, app))
        guard Self.porQueSeConserva(suyo, respaldos, app) == .elegido else { return }
        let deAntes = { (seña: String?) in Self.losDeAntes(respaldos, app).first { Self.seña($0) == seña } }
        if let estaba = pedido.estaba
        {
            guard let otro = deAntes(estaba) else { return }
            try Self.cambiarDeLugar(otro, respaldos, app, disco)
        }
        else { try disco.mover(suyo, Self.sitioLibre(respaldos, app)) }
        // al traer otro solo se mira si sobra el primero: si se quedara detrás, no se iría nunca
        if let primero = deAntes(pedido.primero), primero.lastPathComponent != bak.lastPathComponent
        {
            if Self.existe(bak) { try disco.mover(bak, Self.sitioLibre(respaldos, app)) }
            try disco.mover(primero, bak)
        }
        for x in [suyo] + Self.losDeAntes(respaldos, app) { Self.conservar(x, Self.seña(x).flatMap { pedido.antes[$0] }, respaldos, app) }
    }

    /// Pone en su lugar uno de los de antes, y el que estaba, si había, pasa a ser el primero de ellos.
    private static func cambiarDeLugar(_ elegido: URL, _ respaldos: URL, _ app: String, _ disco: Disco) throws
    {
        let (suyo, bak, cambiando) = (Self.lugar(respaldos, app), Self.lugarDelDeAntes(respaldos, app), Self.cambiando(respaldos, app))
        if elegido.lastPathComponent != bak.lastPathComponent
        {
            // pasa a ser el primero, y el cambio es siempre con ese: un corte en medio solo los deja en otro orden
            let aparte = Self.sitioLibre(respaldos, app)
            try disco.mover(bak, aparte)
            do { try disco.mover(elegido, bak) } catch { try? disco.mover(aparte, bak); throw error }
        }
        guard Self.existe(suyo) else { try disco.mover(bak, suyo); return }
        try disco.mover(suyo, cambiando)
        do { try disco.mover(bak, suyo) } catch { try? disco.mover(cambiando, suyo); throw error }
        do { try disco.mover(cambiando, bak) } catch { try? disco.mover(suyo, bak); try? disco.mover(cambiando, suyo); throw error }
    }
}

// MARK: - Lo que el ayudante deja dicho

extension Respaldo
{
    /// Cómo va, o cómo terminó, una operación del ayudante. El enlace con que vuelve a AleStore puede perderse, y en él no caben los nombres de los archivos.
    struct Resultado: Codable, Equatable, Sendable
    {
        var pedido: String
        var terminado = true
        /// La última vez que dio señales, en segundos desde 1970.
        var latido = Int64(Date().timeIntervalSince1970)
        var hechos: Int64 = 0
        var total: Int64 = 0
        var codigo: String?
        var mensaje: String?
        var omitidos: [Omitido] = []
        /// Falló, pero se puede seguir sin lo que falta si la persona lo acepta.
        var conTolera = false
        /// Falló porque otra app usa esas carpetas, y no están como en el respaldo. Se puede seguir dejándolas como están.
        var deOtra: [Compartida]?
        /// Al restaurar: volvió todo, y qué carpetas no tenían a dónde.
        var entera: Bool?
        var sinSitio: [String] = []

        var sigueVivo: Bool { !self.terminado && Int64(Date().timeIntervalSince1970) - self.latido < 10 }
    }

    private static func sitioDelResultado(_ respaldos: URL, _ app: String) -> URL { respaldos.appendingPathComponent(".resultado." + app + ".json") }
    /// Al poner al ayudante se olvida lo que dijo la otra vez: así, lo que haya después es de esta.
    static func olvidarResultado(_ respaldos: URL, app: String) { try? FileManager.default.removeItem(at: Self.sitioDelResultado(respaldos, app)) }

    static func dejar(_ x: Resultado, _ respaldos: URL, app: String)
    {
        try? FileManager.default.createDirectory(at: respaldos, withIntermediateDirectories: true)
        try? JSONEncoder().encode(x).write(to: Self.sitioDelResultado(respaldos, app), options: .atomic)
    }

    static func resultado(_ respaldos: URL, app: String) -> Resultado?
    {
        return (try? Data(contentsOf: Self.sitioDelResultado(respaldos, app))).flatMap { try? JSONDecoder().decode(Resultado.self, from: $0) }
    }

    /// Deja dicho cada dos segundos que el ayudante sigue y por dónde va. Un archivo de varios GB tarda, y sin esto AleStore no distingue lento de muerto.
    final class Latido: @unchecked Sendable
    {
        private let candado = NSLock()
        private let sitio: (respaldos: URL, app: String)
        private var va: Resultado
        private var tarea: Task<Void, Never>?

        init(pedido: String, _ respaldos: URL, app: String, cada segundos: Double = 2)
        {
            (self.sitio, self.va) = ((respaldos, app), Resultado(pedido: pedido, terminado: false))
            self.apunta()
            self.tarea = Task.detached { [weak self] in
                while !Task.isCancelled
                {
                    try? await Task.sleep(nanoseconds: UInt64(segundos * 1e9))
                    self?.apunta()
                }
            }
        }
        deinit { self.tarea?.cancel() }

        func avanza(_ hechos: Int64, _ total: Int64) { self.candado.withLock { (self.va.hechos, self.va.total) = (hechos, total) } }

        private func apunta()
        {
            self.candado.withLock {
                guard !self.va.terminado else { return }
                self.va.latido = Int64(Date().timeIntervalSince1970)
                Respaldo.dejar(self.va, self.sitio.respaldos, app: self.sitio.app)
            }
        }

        /// Lo último que se escribe: después de esto ya no late.
        func termina(codigo: String? = nil, mensaje: String? = nil, omitidos: [Omitido] = [], conTolera: Bool = false, deOtra: [Compartida]? = nil, entera: Bool? = nil, sinSitio: [String] = [])
        {
            self.tarea?.cancel()
            self.candado.withLock {
                self.va = Resultado(pedido: self.va.pedido, hechos: self.va.hechos, total: self.va.total, codigo: codigo, mensaje: mensaje, omitidos: omitidos, conTolera: conTolera, deOtra: deOtra, entera: entera, sinSitio: sinSitio)
                Respaldo.dejar(self.va, self.sitio.respaldos, app: self.sitio.app)
            }
        }
    }
}
