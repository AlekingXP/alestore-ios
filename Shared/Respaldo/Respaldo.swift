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
        var escribir: @Sendable (Data, URL) throws -> Void = { try $0.write(to: $1, options: .atomic) }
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
        if nombre == ".com.apple.mobile_container_manager.metadata.plist" || nombre == Self.carpetaDeTrabajo { return true }
        return Self.debajo(ruta, de: "Library", ["SplashBoard", "Saved Application State"])
    }

    /// Lo que iOS o la propia app vuelven a crear solos, y el buzón de «Abrir en», donde iOS no deja escribir. Se copia si se deja; si no, el respaldo vale.
    static func prescindible(_ ruta: String) -> Bool { Self.debajo(ruta, de: "Library", ["Caches", "HTTPStorages"]) || Self.debajo(ruta, de: "Documents", ["Inbox"]) }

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
                if copia.sha256 == (try esperado ?? Self.resumen(de).sha256) { return copia }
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

    private static func enCurso(_ respaldos: URL) -> URL { respaldos.appendingPathComponent(".en-curso", isDirectory: true) }
    private static func anterior(_ respaldos: URL, _ app: String) -> URL { respaldos.appendingPathComponent(".anterior." + app, isDirectory: true) }
    private static func marca(_ respaldos: URL, _ app: String) -> URL { respaldos.appendingPathComponent(".sin-devolver." + app) }
    /// Las señas de los respaldos que tienen algo que no volvió a la app. Mientras estén aquí no se borran solos, se llamen como se llamen.
    private static func listaDeConservados(_ respaldos: URL, _ app: String) -> URL { respaldos.appendingPathComponent(".a-medias." + app) }
    private static func conservados(_ respaldos: URL, _ app: String) -> Set<String> { Set(((try? String(contentsOf: Self.listaDeConservados(respaldos, app), encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)) }
    private static func seConserva(_ x: URL, _ respaldos: URL, _ app: String) -> Bool { Self.seña(x).map(Self.conservados(respaldos, app).contains) == true }
    /// Apunta uno, o lo quita, y de paso olvida los que ya no están.
    private static func conservar(_ x: URL, _ si: Bool, _ respaldos: URL, _ app: String)
    {
        let hay = Set(([Self.lugar(respaldos, app), Self.anterior(respaldos, app), Self.cambiando(respaldos, app)] + Self.losDeAntes(respaldos, app)).compactMap(Self.seña))
        var van = Self.conservados(respaldos, app).intersection(hay)
        if let s = Self.seña(x) { if si { van.insert(s) } else { van.remove(s) } }
        let lista = Self.listaDeConservados(respaldos, app)
        if van.isEmpty { try? FileManager.default.removeItem(at: lista) } else { try? Data(van.sorted().joined(separator: "\n").utf8).write(to: lista, options: .atomic) }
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
    /// de una versión vieja, y puede ser lo único que queda de los datos de una app que se reinstaló vacía), si la última vez no volvió entero a la app, o si el
    /// nuevo no pudo traer de él algo de un grupo que la app ya no tiene.
    private static func jubilar(_ viejo: URL, por nuevo: Manifiesto, _ respaldos: URL, _ app: String, _ disco: Disco)
    {
        guard Self.existe(viejo) else { return }
        let m = (try? Self.manifiesto(de: viejo)).flatMap { $0 }, sabido = Set(m?.omitidos.map(\.ruta) ?? [])
        let faltan = nuevo.omitidos.contains { o in !sabido.contains(o.ruta) && (nuevo.heredadas ?? []).contains { o.ruta == $0 || Self.esta(o.ruta, en: $0) } }
        if let m, m.version > 0, !faltan, !Self.seConserva(viejo, respaldos, app) { try? Self.tirar(viejo, respaldos, app, disco); return }
        if faltan { Self.conservar(viejo, true, respaldos, app) }
        try? disco.mover(viejo, Self.sitioLibre(respaldos, app))
    }

    /// Quita el respaldo de una app, y con él lo que quedara de otros intentos. El que la persona tenía antes de importar otro, solo si se pide.
    static func quitar(_ respaldos: URL, app: String, tambienElDeAntes: Bool = false, disco: Disco = .deVerdad) throws
    {
        let otros = tambienElDeAntes ? [Self.cambiando(respaldos, app), Self.saliente(respaldos, app)] + Self.losDeAntes(respaldos, app) : []
        for x in [Self.anterior(respaldos, app), Self.lugar(respaldos, app)] + otros where Self.existe(x) { try Self.tirar(x, respaldos, app, disco) }
        for x in Self.aMedias(respaldos, app) + [Self.marca(respaldos, app), Self.sitioDelResultado(respaldos, app)] where Self.existe(x) { try FileManager.default.removeItem(at: x) }
        Self.conservar(Self.lugar(respaldos, app), false, respaldos, app)
    }

    /// Todo lo que hay en la carpeta de respaldos, por la app a la que pertenece: también los intentos cortados y el que había antes de importar otro.
    static func porApp(en respaldos: URL) -> [String: [URL]]
    {
        var sale: [String: [URL]] = [:]
        let nombres = { (x: URL) in (try? FileManager.default.contentsOfDirectory(atPath: x.path)) ?? [] }
        for n in nombres(respaldos) where n != ".en-curso"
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
    static func marcarSinDevolver(_ respaldos: URL, app: String) throws { try Data().write(to: Self.marca(respaldos, app), options: .atomic) }
    static func quitarMarca(_ respaldos: URL, app: String) { try? FileManager.default.removeItem(at: Self.marca(respaldos, app)) }

    /// Los datos volvieron y la app está puesta. Si algo no volvió, se apunta: cuando haya otro respaldo, este se guarda en vez de borrarse, porque es el único que lo tiene.
    static func apuntarVuelta(_ respaldos: URL, app: String, entera: Bool)
    {
        let suyo = Self.lugar(respaldos, app)
        Self.conservar(suyo, !entera, respaldos, app)
        // la marca se va la última: si no se pudo apuntar lo que falta, el siguiente respaldo se sigue deteniendo
        if entera || !Self.existe(suyo) || Self.seConserva(suyo, respaldos, app) { Self.quitarMarca(respaldos, app: app) }
    }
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
        /// La persona acepta que se guarde como está hoy, aunque una restauración se cortara y la app siguiera usándose.
        var comoHoy = false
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
        // la app volvió a usarse después de la que se cortó: lo de hoy vale más que lo que había antes de ella. Pero eso lo dice la persona
        if !despues.isEmpty
        {
            guard e.comoHoy else { throw Falla(motivo: .noVolvio, detalle: "Una restauración se cortó, y la app siguió usándose después. Haz un respaldo y di que se guarde como está hoy.", omitidos: despues, conTolera: true) }
            // aquella no terminó: el respaldo de entonces tiene cosas que no volvieron, y al confirmar este se guarda en vez de borrarse
            Self.conservar(e.suyo, true, e.respaldos, e.app)
            Self.cerrar(e.taller, disco)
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
        func copia(_ f: Ficha) throws
        {
            var f = f
            omitidos[f.ruta] = nil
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
                omite(f.ruta, desaparecio ? "desapareció mientras se copiaba" : Self.porque(error), prescindible: desaparecio)
            }
        }

        avance?(0, total)
        // lo necesario primero: si se acaba el sitio, que sea con lo que se vuelve a crear solo
        for f in previas where !Self.prescindible(f.ruta) { try copia(f) }
        for f in previas where Self.prescindible(f.ruta) { try copia(f) }

        // Otra app con el mismo grupo pudo seguir escribiendo: una base de datos de un momento con su diario de otro no abre. Se mira otra vez, y lo que
        // cambió se copia de nuevo con todo lo suyo.
        for vez in 1 ... 4
        {
            let ahora = mirar()
            let (antes, despues) = (Dictionary(previas.map { ($0.ruta, $0) }) { a, _ in a }, Dictionary(ahora.fichas.map { ($0.ruta, $0) }) { a, _ in a })
            let cambiaron = Set(despues.values.filter { f in antes[f.ruta]?.clase != f.clase || antes[f.ruta]?.destino != f.destino || (f.clase == .archivo && (antes[f.ruta]?.bytes != f.bytes || fechas[f.ruta] != ahora.fechas[f.ruta])) }.map(\.ruta))
            let faltan = antes.keys.filter { despues[$0] == nil }
            if cambiaron.isEmpty, faltan.isEmpty { break }
            if vez == 4
            {
                for x in cambiaron { omite(x, "no dejó de cambiar mientras se copiaba") }
                break
            }
            for x in faltan.sorted(by: >)
            {
                van[x] = nil
                try? FileManager.default.removeItem(at: nuevo.appendingPathComponent(x))
            }
            let base = { (x: String) in ["-wal", "-shm", "-journal"].first(where: x.hasSuffix).map { String(x.dropLast($0.count)) } ?? x }
            let tocadas = Set(cambiaron.map(base))
            for f in ahora.fichas where cambiaron.contains(f.ruta) || (f.clase == .archivo && tocadas.contains(base(f.ruta))) { try copia(f) }
            (previas, fechas) = ahora
        }

        // todo lo que se vio está copiado o apuntado como que falta: callar uno sería decir que el respaldo está entero
        for f in previas where van[f.ruta] == nil && omitidos[f.ruta] == nil { omite(f.ruta, "no se copió") }

        let heredadas = try Self.heredar(e, a: nuevo, apunta: { van[$0.ruta] = $0 }, falta: { omitidos[$0] = Omitido(ruta: $0, porque: $1, necesario: false) })
        var m = Manifiesto(app: e.app, cuando: Int64(e.cuando.timeIntervalSince1970), pedido: e.pedido, heredadas: heredadas.isEmpty ? nil : heredadas,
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
        var numero: Int
    }

    /// Lo que el respaldo no tenía y salió de lo apartado para volver a su sitio. Se cambia de lugar, no se copia: iOS no deja leer algunos.
    private struct Rescate: Codable
    {
        var ruta: String
        /// De cuál de los cambios salió, y dónde estaba dentro de él.
        var numero: Int
        var dentro: String
    }

    /// El plan entero, escrito antes de tocar nada: con él se deshace una restauración que se cortó.
    private struct Plan: Codable
    {
        var raices: [String: String]
        var cambios: [Cambio]
        /// Cuándo se escribió. Lo que había en la app es de antes.
        var cuando = Date()
        /// Qué había en cada carpeta al empezar con ella. Un nombre que no esté aquí ni en `cambios` llegó después.
        var presentes: [String: [String]] = [:]
        var rescates: [Rescate]?

        func destino(_ ruta: String, _ ahora: [String: URL]) -> URL?
        {
            let raiz = Respaldo.raiz(de: ruta)
            // la carpeta de una app puede cambiar de sitio entre un arranque y otro: vale la de ahora
            guard let base = ahora[raiz] ?? self.raices[raiz].map({ URL(fileURLWithPath: $0) }), ruta.utf8.count > raiz.utf8.count else { return nil }
            return base.appendingPathComponent(Respaldo.resto(ruta, de: raiz))
        }
    }

    private static let archivoDelPlan = "plan.json"
    private static let archivoDeLoPuesto = "puesto.json"
    private static let archivoDeTerminado = "terminado"

    /// Cómo se dejó cada cosa que una restauración puso. Si ya no está así, alguien la cambió después. Con la hora no basta: lo que se copia con su fecha, o cambia
    /// de nombre, parece de antes, y un reloj adelantado hace nuevo lo viejo.
    private struct Puesto: Codable, Equatable
    {
        var clase: Clase?
        var bytes: Int64
        var cambio: Date?

        init?(_ x: URL)
        {
            guard let suyo = try? Respaldo.clase(x) else { return nil }
            (self.clase, self.bytes, self.cambio) = (suyo.clase, suyo.bytes, suyo.clase == .archivo ? suyo.cambio : nil)
        }
    }

    private static func plan(_ taller: URL) -> Plan? { (try? Data(contentsOf: taller.appendingPathComponent(Self.archivoDelPlan))).flatMap { try? JSONDecoder().decode(Plan.self, from: $0) } }

    /// Las restauraciones que no terminaron, de la primera a la última: cada una guarda en su carpeta su plan y lo que apartó. Casi siempre es una o ninguna. Otra va
    /// encima solo si la app se usó entre las dos, porque deshacer la primera quitaría lo que la persona tiene hoy.
    private static func intentos(_ taller: URL) -> [URL]
    {
        return ((try? FileManager.default.contentsOfDirectory(atPath: taller.path)) ?? []).compactMap { Int($0) }.sorted().map { taller.appendingPathComponent("\($0)", isDirectory: true) }
    }

    /// Lo que alguien cambió o añadió después de que una restauración se cortara, archivo por archivo. `movidas`: lo que está en algo que ella ya había cambiado de
    /// sitio, y en cuál de sus cambios. `quietas`: lo demás, que al deshacer no se toca pero dice si la app se usó. Nada, si no se puede saber.
    private static func cambiadas(_ intento: URL, _ plan: Plan, _ destinos: [String: URL]) -> (movidas: [(en: Cambio, ruta: String)], quietas: [String])?
    {
        guard let puesto = (try? Data(contentsOf: intento.appendingPathComponent(Self.archivoDeLoPuesto))).flatMap({ try? JSONDecoder().decode([String: Puesto].self, from: $0) }) else { return nil }
        // lo que volvió de lo apartado ya era de la app, y se devuelve aparte
        let rescatadas = Set((plan.rescates ?? []).map(\.ruta))
        func mirar(_ ruta: String, _ x: URL, _ esOtra: (String, Puesto) -> Bool) -> [String]
        {
            guard !rescatadas.contains(ruta), let hay = Puesto(x) else { return [] }
            let dentro = hay.clase == .carpeta ? (try? FileManager.default.contentsOfDirectory(atPath: x.path)) ?? [] : []
            return dentro.isEmpty ? (esOtra(ruta, hay) ? [ruta] : []) : dentro.flatMap { mirar(ruta + "/" + $0, x.appendingPathComponent($0), esOtra) }
        }
        // de lo que no se tocó no se apuntó cómo estaba: aquí sí, la hora
        func masNuevo(_ ruta: String, _ hay: Puesto) -> Bool { hay.cambio.map { $0 > plan.cuando + 1 } ?? false }
        var sale: (movidas: [(en: Cambio, ruta: String)], quietas: [String]) = ([], [])
        for c in plan.cambios
        {
            guard let destino = plan.destino(c.ruta, destinos) else { continue }
            if !c.habia || Self.existe(Self.apartado(c.numero, intento)) { sale.movidas += mirar(c.ruta, destino) { ruta, hay in hay.clase == .carpeta ? puesto[ruta] == nil : puesto[ruta] != hay }.map { (c, $0) } }
            else { sale.quietas += mirar(c.ruta, destino, masNuevo) }
        }
        let miradas = Set(plan.cambios.map(\.ruta))
        for carpeta in Set(destinos.keys).union(plan.presentes.keys)
        {
            guard let x = destinos[carpeta] ?? plan.destino(carpeta, destinos) else { continue }
            for nombre in (try? FileManager.default.contentsOfDirectory(atPath: x.path)) ?? [] where !miradas.contains(carpeta + "/" + nombre) && !Self.delSistema(carpeta + "/" + nombre)
            {
                let (ruta, llego) = (carpeta + "/" + nombre, plan.presentes[carpeta].map { !$0.contains(nombre) } ?? false)
                sale.quietas += llego ? [ruta] : mirar(ruta, x.appendingPathComponent(nombre), masNuevo)
            }
        }
        return sale
    }

    private static func apartado(_ numero: Int, _ intento: URL) -> URL { intento.appendingPathComponent("antes", isDirectory: true).appendingPathComponent("\(numero)") }

    /// Mientras el ayudante está en su lugar, en las carpetas de la app no escribe nadie, menos en sus cachés. Si algo cambió ahí, es que volvió y se usó. En las de
    /// sus grupos puede ser otra app.
    private static func soloEscribeElla(_ ruta: String) -> Bool { Self.esta(ruta, en: GruposDeRespaldo.deLaApp) && !Self.debajo(ruta, de: "Library", ["Caches", "HTTPStorages"]) }

    /// Deja los datos como estaban antes de las restauraciones que no terminaron. `pendientes`: lo que no se pudo; mientras quede algo no se borra lo apartado, que
    /// es la única copia, y se vuelve a intentar la próxima vez. `despues`: lo que la app cambió al usarse después de la última que queda, que entonces no se toca.
    @discardableResult
    static func deshacer(_ taller: URL, _ destinos: [String: URL], disco: Disco = .deVerdad) -> (pendientes: [Omitido], despues: [Omitido])
    {
        guard Self.existe(taller) else { return ([], []) }
        let terminado = Self.existe(taller.appendingPathComponent(Self.archivoDeTerminado))
        for x in Self.intentos(taller).reversed() where !terminado
        {
            guard let plan = Self.plan(x) else
            {
                if Self.existe(x.appendingPathComponent(Self.archivoDelPlan)) { return ([], [Omitido(ruta: GruposDeRespaldo.deLaApp, porque: "no se puede leer qué se había cambiado", necesario: true)]) }
                // sin plan todavía no se había tocado nada
                Self.borrar(intento: x, disco)
                continue
            }
            let suyas = Self.cambiadas(x, plan, destinos)
            let rutas = suyas.map { $0.movidas.map(\.ruta) + $0.quietas } ?? plan.cambios.map(\.ruta)
            guard let suyas, !rutas.contains(where: Self.soloEscribeElla), Self.cabenEnLoApartado(suyas.movidas, x, plan, destinos) else
            {
                return ([], rutas.map { Omitido(ruta: $0, porque: "cambió después de aquella restauración", necesario: true) })
            }
            let pendientes = Self.deshacer(x, plan, suyas.movidas, destinos, disco)
            guard pendientes.isEmpty else { return (pendientes, []) }
        }
        Self.cerrar(taller, disco)
        // si no se dejó borrar, lo que quede podría pasar por una restauración a medias de la próxima vez
        return Self.existe(taller) ? ([Omitido(ruta: GruposDeRespaldo.deLaApp, porque: "no se pudo recoger lo que se había apartado", necesario: true)], []) : ([], [])
    }

    /// Dónde va en lo apartado algo que otra app cambió después.
    private static func sitioEnLoApartado(_ x: (en: Cambio, ruta: String), _ intento: URL) -> URL
    {
        let suyo = Self.apartado(x.en.numero, intento)
        return x.ruta == x.en.ruta ? suyo : suyo.appendingPathComponent(Self.resto(x.ruta, de: x.en.ruta))
    }

    /// Un archivo donde antes había una carpeta, o al revés: juntarlos quitaría uno de los dos.
    private static func cabenEnLoApartado(_ suyas: [(en: Cambio, ruta: String)], _ intento: URL, _ plan: Plan, _ destinos: [String: URL]) -> Bool
    {
        suyas.allSatisfy { x in
            let (suyo, a) = (Self.apartado(x.en.numero, intento), Self.sitioEnLoApartado(x, intento))
            var arriba = a.deletingLastPathComponent()
            while x.ruta != x.en.ruta, arriba.path.utf8.count >= suyo.path.utf8.count
            {
                if let hay = try? Self.clase(arriba), hay.clase != .carpeta { return false }
                arriba.deleteLastPathComponent()
            }
            let esCarpeta = plan.destino(x.ruta, destinos).flatMap { try? Self.clase($0) }?.clase == .carpeta
            return (try? Self.clase(a)).map { ($0.clase == .carpeta) == esCarpeta } ?? true
        }
    }

    private static func deshacer(_ intento: URL, _ plan: Plan, _ suyas: [(en: Cambio, ruta: String)], _ destinos: [String: URL], _ disco: Disco) -> [Omitido]
    {
        var pendientes: [Omitido] = []
        func intenta(_ ruta: String, _ b: () throws -> Void) { do { try b() } catch { pendientes.append(Omitido(ruta: ruta, porque: Self.porque(error), necesario: true)) } }

        // lo que escribió otra app de su grupo es más nuevo: pasa a lo apartado, y vuelve con lo demás
        for x in suyas
        {
            guard let de = plan.destino(x.ruta, destinos) else { continue }
            let a = Self.sitioEnLoApartado(x, intento)
            if Self.existe(a), (try? Self.clase(a))?.clase == .carpeta { continue }
            intenta(x.ruta) {
                try FileManager.default.createDirectory(at: a.deletingLastPathComponent(), withIntermediateDirectories: true)
                if Self.existe(a) { try disco.borrar(a) }
                try disco.mover(de, a)
            }
        }
        for r in plan.rescates ?? []
        {
            let suyo = Self.apartado(r.numero, intento)
            // si lo apartado ya no está es que volvió entero, con esto dentro
            guard let puesto = plan.destino(r.ruta, destinos), Self.existe(suyo), Self.existe(puesto), !Self.existe(suyo.appendingPathComponent(r.dentro)) else { continue }
            intenta(r.ruta) { try disco.mover(puesto, suyo.appendingPathComponent(r.dentro)) }
        }
        // solo están donde se pusieron: seguir borraría la carpeta que los tiene
        guard pendientes.isEmpty else { return pendientes }

        for c in plan.cambios.reversed()
        {
            let guardado = Self.apartado(c.numero, intento)
            guard let destino = plan.destino(c.ruta, destinos) else
            {
                if Self.existe(guardado) { pendientes.append(Omitido(ruta: c.ruta, porque: "la app ya no tiene esa carpeta", necesario: true)) }
                continue
            }
            if Self.existe(guardado)
            {
                intenta(c.ruta) {
                    if Self.existe(destino) { try disco.borrar(destino) }
                    try disco.mover(guardado, destino)
                }
            }
            else if !c.habia, !Self.existe(intento.appendingPathComponent("nuevo").appendingPathComponent(c.ruta)) { try? disco.borrar(destino) }
        }
        if pendientes.isEmpty { Self.borrar(intento: intento, disco) }
        return pendientes
    }

    /// Primero el plan: sin él no queda nada que deshacer, y un apagón mientras se borra lo demás no devuelve solo una parte.
    private static func borrar(intento: URL, _ disco: Disco)
    {
        try? disco.borrar(intento.appendingPathComponent(Self.archivoDelPlan))
        try? disco.borrar(intento)
    }

    /// Lo apartado ya no hace falta: volvió todo, o la persona se queda con lo de hoy. Se deja dicho antes de borrar nada, por si se apaga a la mitad.
    private static func cerrar(_ taller: URL, _ disco: Disco)
    {
        try? disco.escribir(Data(), taller.appendingPathComponent(Self.archivoDeTerminado))
        for x in Self.intentos(taller).reversed() { Self.borrar(intento: x, disco) }
        try? disco.borrar(taller)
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
        // si la app se usó después de otra que se cortó, esta va encima: si tampoco termina, todo queda como está ahora, y lo que apartó aquella sigue guardado
        let pendientes = Self.deshacer(taller, destinos, disco: disco).pendientes
        let intento = taller.appendingPathComponent("\((Self.intentos(taller).last.flatMap { Int($0.lastPathComponent) } ?? 0) + 1)", isDirectory: true)
        guard pendientes.isEmpty else { throw Falla(motivo: .noVolvio, detalle: "Una restauración anterior se cortó y todavía no se pudo deshacer.", omitidos: pendientes) }
        Self.recuperar(e.respaldos, app: e.app, disco: disco)

        guard Self.existe(suyo) else { throw Falla(motivo: .noHay) }
        var omitidos: [Omitido] = []
        let m: Manifiesto
        if let x = try Self.manifiesto(de: suyo)
        {
            do { try Self.comprobar(suyo, app: e.app) }
            catch var f as Falla where f.motivo == .danado && !f.omitidos.isEmpty && x.app == e.app && Self.esCoherente(x)
            {
                f.conTolera = true
                guard e.tolera else { throw f }
                omitidos += f.omitidos
            }
            m = x
        }
        else { m = try Self.inventario(suyo, app: e.app) }

        let malas = Set(omitidos.map(\.ruta))
        let fichas = m.fichas.filter { destinos[Self.raiz(de: $0.ruta)] != nil && !malas.contains($0.ruta) }
        let total = fichas.reduce(0) { $0 + $1.bytes }
        let (nuevo, antes) = (intento.appendingPathComponent("nuevo", isDirectory: true), intento.appendingPathComponent("antes", isDirectory: true))
        var bien = false
        defer
        {
            if !bien
            {
                if let plan = Self.plan(intento)
                {
                    // la app no está: solo puede haber escrito otra de su grupo
                    let suyas = (Self.cambiadas(intento, plan, destinos)?.movidas ?? []).filter { !Self.esta($0.ruta, en: GruposDeRespaldo.deLaApp) }
                    _ = Self.deshacer(intento, plan, Self.cabenEnLoApartado(suyas, intento, plan, destinos) ? suyas : [], destinos, disco)
                }
                else { Self.borrar(intento: intento, disco) }
                if Self.intentos(taller).isEmpty { Self.cerrar(taller, disco) }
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
        if !e.tolera, omitidos.contains(where: \.necesario) { throw Falla(motivo: .noVolvio, omitidos: omitidos, conTolera: true) }

        let enLista = Set(m.fichas.map(\.ruta))
        // las versiones de antes se saltaban lo oculto sin decirlo. Lo que la app tiene así no sobra: el respaldo no sabe nada de ello
        let ocultos = m.version > 0 ? [] : e.raices.flatMap { r in Self.listar(r.carpeta, como: r.ruta) { _, _ in }.map(\.ruta) }.filter { Self.partes($0).last?.utf8.first == UInt8(ascii: ".") && !enLista.contains($0) }
        omitidos += ocultos.map { Omitido(ruta: $0, porque: "es un archivo oculto, y ese respaldo es de una versión que no los guardaba: se queda como está", necesario: false) }

        // de aquí en adelante solo se cambian cosas de sitio
        let noGuardado = Set(m.omitidos.map(\.ruta)).union(malas).union(ocultos)
        let hijos = Dictionary(grouping: fichas.map(\.ruta), by: Self.arriba(de:))
        var plan = Plan(raices: destinos.mapValues(\.path), cambios: [])
        let puesto = Dictionary(fichas.compactMap { f in Puesto(nuevo.appendingPathComponent(f.ruta)).map { (f.ruta, $0) } }) { _, x in x }
        try disco.escribir(JSONEncoder().encode(puesto), intento.appendingPathComponent(Self.archivoDeLoPuesto))

        /// Lo que hay ahora en una carpeta y no estaba el día del respaldo. Lo del sistema, lo que se crea solo y lo que el respaldo no pudo guardar se queda.
        func sobran(_ ruta: String) -> [String]
        {
            let carpeta = destinos[ruta] ?? plan.destino(ruta, destinos)
            return ((try? FileManager.default.contentsOfDirectory(atPath: carpeta?.path ?? "")) ?? []).sorted().map { ruta + "/" + $0 }.filter { x in
                !enLista.contains(x) && !Self.delSistema(x) && !Self.prescindible(x) && !noGuardado.contains { $0 == x || Self.esta($0, en: x) }
            }
        }
        func cambia(_ carpeta: String) throws
        {
            let desde = plan.cambios.count
            plan.presentes[carpeta] = (destinos[carpeta] ?? plan.destino(carpeta, destinos)).flatMap { try? FileManager.default.contentsOfDirectory(atPath: $0.path) } ?? []
            for x in (hijos[carpeta] ?? []) + sobran(carpeta) { plan.cambios.append(Cambio(ruta: x, habia: plan.destino(x, destinos).map(Self.existe) == true, numero: plan.cambios.count)) }
            try disco.escribir(JSONEncoder().encode(plan), intento.appendingPathComponent(Self.archivoDelPlan))
            for i in desde ..< plan.cambios.count
            {
                let c = plan.cambios[i], copia = nuevo.appendingPathComponent(c.ruta), guardado = antes.appendingPathComponent("\(c.numero)")
                guard let destino = plan.destino(c.ruta, destinos) else { continue }
                do
                {
                    if c.habia { try disco.mover(destino, guardado) }
                    if Self.existe(copia) { try disco.mover(copia, destino) }
                }
                catch
                {
                    if Self.existe(guardado), !Self.existe(destino) { try? disco.mover(guardado, destino) }
                    // iOS no deja mover algunas carpetas suyas: se cambia lo de dentro
                    if c.habia, (try? Self.clase(destino))?.clase == .carpeta, (try? Self.clase(copia))?.clase == .carpeta { try cambia(c.ruta) } else { try omite(c.ruta, error) }
                }
            }
        }
        for r in e.raices where enLista.contains(r.ruta) { try cambia(r.ruta) }

        // lo que el respaldo no pudo guardar y estaba dentro de una carpeta que se cambió entera: vuelve de lo que se apartó, y se queda como estaba
        func apartado(_ r: Rescate) -> URL { Self.apartado(r.numero, intento).appendingPathComponent(r.dentro) }
        let rescates = noGuardado.sorted().compactMap { x -> Rescate? in
            guard let destino = plan.destino(x, destinos), !Self.existe(destino) else { return nil }
            // la carpeta de arriba que se apartó: si iOS no dejó mover una, lo que se movió es lo de dentro
            guard let c = plan.cambios.first(where: { Self.esta(x, en: $0.ruta) && Self.existe(Self.apartado($0.numero, intento)) }) else { return nil }
            let r = Rescate(ruta: x, numero: c.numero, dentro: Self.resto(x, de: c.ruta))
            return Self.existe(apartado(r)) ? r : nil
        }
        if !rescates.isEmpty
        {
            plan.rescates = rescates
            try disco.escribir(JSONEncoder().encode(plan), intento.appendingPathComponent(Self.archivoDelPlan))
        }
        // uno puede ir dentro de otro, que ya se lo llevó
        for r in rescates where Self.existe(apartado(r))
        {
            guard let destino = plan.destino(r.ruta, destinos) else { continue }
            do
            {
                try FileManager.default.createDirectory(at: destino.deletingLastPathComponent(), withIntermediateDirectories: true)
                try disco.mover(apartado(r), destino)
            }
            // es la única copia, y lo apartado se borra al terminar: si no se puede dejar en su sitio, todo vuelve a como estaba
            catch where !Self.prescindible(r.ruta) { throw Falla(motivo: .noVolvio, detalle: "No se pudo dejar en su sitio \(r.ruta), que el respaldo no tiene: \(Self.porque(error)).") }
            catch {}
        }

        // que cada cosa esté donde debe. Su contenido ya se comprobó, y cambiarla de sitio no lo toca
        let fuera = omitidos.map(\.ruta)
        for f in fichas where f.ruta != Self.raiz(de: f.ruta) && !fuera.contains(where: { f.ruta == $0 || Self.esta(f.ruta, en: $0) })
        {
            guard let destino = plan.destino(f.ruta, destinos) else { continue }
            let x = try? Self.clase(destino)
            if x?.clase != f.clase || x?.bytes != f.bytes { try omite(f.ruta, CocoaError(.fileReadCorruptFile, userInfo: [NSLocalizedDescriptionKey: "no quedó en su sitio"])) }
        }
        if !e.tolera, omitidos.contains(where: \.necesario) { throw Falla(motivo: .noVolvio, omitidos: omitidos, conTolera: true) }
        bien = true
        Self.cerrar(taller, disco)
        avance?(total, total)

        let sinSitio = Set(m.fichas.map { Self.raiz(de: $0.ruta) }).subtracting([GruposDeRespaldo.deLaApp]).filter { r in destinos[r] == nil && m.fichas.contains { Self.esta($0.ruta, en: r) } }.sorted()
        let nunca = m.omitidos.filter { !malas.contains($0.ruta) }.map { Omitido(ruta: $0.ruta, porque: $0.porque, necesario: $0.necesario, nuncaEstuvo: true) }
        return Vuelta(manifiesto: m, omitidos: omitidos + nunca, sinSitio: sinSitio)
    }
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
        // lo que añaden los Mac al copiar o comprimir no es del respaldo, y al comprimir la carpeta entera queda un escalón más adentro
        let deUnMac = { (x: String) in x == ".DS_Store" || x == "__MACOSX" || x.hasPrefix("._") }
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
            // un ZIP no guarda los enlaces: se rehacen con lo que dice la lista
            for f in m.fichas where f.clase == .enlace && !Self.existe(nuevo.appendingPathComponent(f.ruta)) { try? FileManager.default.createSymbolicLink(atPath: nuevo.appendingPathComponent(f.ruta).path, withDestinationPath: f.destino!) }
            for f in m.fichas where f.clase == .carpeta && !Self.existe(nuevo.appendingPathComponent(f.ruta)) { try Self.crear(nuevo.appendingPathComponent(f.ruta), como: f) }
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
        guard Self.existe(suyo) else { try disco.mover(nuevo, suyo); return trae != nil }
        // el de antes se va, menos si es el que tiene lo que no volvió a la app: ese pasa a esperar detrás
        let detras = Self.existe(bak) && Self.seConserva(bak, respaldos, app) ? Self.sitioLibre(respaldos, app) : nil
        if !reemplaza, detras == nil, Self.existe(bak), ![suyo, bak].allSatisfy({ (try? Self.comprobar($0, app: app)) != nil })
        {
            throw Falla(motivo: .sinConfirmar, detalle: "Se borraría el que había antes, y no se puede comprobar cuál de los dos que tienes está entero.", conTolera: true)
        }
        // con la marca, el que hay es lo único que queda de sus datos: pasa a ser uno de los que no se borran solos
        if Self.sinDevolver(respaldos, app: app) { Self.conservar(suyo, true, respaldos, app) }
        do
        {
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
        try? disco.borrar(saliente)
        return trae != nil
    }

    /// Cambia el respaldo por uno de los de antes: el primero, si no se dice cuál. No se borra ninguno. Devuelve si había con cuál cambiarlo: entonces, volver a
    /// hacerlo los deja como estaban.
    @discardableResult
    static func intercambiar(_ respaldos: URL, app: String, con cual: URL? = nil, disco: Disco = .deVerdad) throws -> Bool
    {
        // al recuperar, el que esperaba detrás puede pasar a ser el primero: el elegido se busca por sus señas, no por su nombre
        let señas = cual.map { Self.seña($0) ?? "" }
        Self.recuperar(respaldos, app: app, disco: disco)
        let (suyo, bak, cambiando) = (Self.lugar(respaldos, app), Self.lugarDelDeAntes(respaldos, app), Self.cambiando(respaldos, app))
        guard let elegido = Self.losDeAntes(respaldos, app).first(where: { señas == nil || Self.seña($0) == señas }) else { throw Falla(motivo: .noHay) }
        if elegido.lastPathComponent != bak.lastPathComponent
        {
            // pasa a ser el primero, y el cambio es siempre con ese: un corte en medio solo los deja en otro orden
            let aparte = Self.sitioLibre(respaldos, app)
            try disco.mover(bak, aparte)
            do { try disco.mover(elegido, bak) } catch { try? disco.mover(aparte, bak); throw error }
        }
        guard Self.existe(suyo) else { try disco.mover(bak, suyo); return false }
        try disco.mover(suyo, cambiando)
        do { try disco.mover(bak, suyo) } catch { try? disco.mover(cambiando, suyo); throw error }
        do { try disco.mover(cambiando, bak) } catch { try? disco.mover(suyo, bak); try? disco.mover(cambiando, suyo); throw error }
        return true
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
        func termina(codigo: String? = nil, mensaje: String? = nil, omitidos: [Omitido] = [], conTolera: Bool = false, entera: Bool? = nil, sinSitio: [String] = [])
        {
            self.tarea?.cancel()
            self.candado.withLock {
                self.va = Resultado(pedido: self.va.pedido, hechos: self.va.hechos, total: self.va.total, codigo: codigo, mensaje: mensaje, omitidos: omitidos, conTolera: conTolera, entera: entera, sinSitio: sinSitio)
                Respaldo.dejar(self.va, self.sitio.respaldos, app: self.sitio.app)
            }
        }
    }
}
