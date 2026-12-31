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
    }
    
    struct Omitido: Codable, Equatable, Sendable
    {
        var ruta: String
        var porque: String
        /// Sin él, el respaldo no está completo.
        var necesario: Bool
    }
    
    struct Manifiesto: Codable, Equatable, Sendable
    {
        var version = Respaldo.version
        var app: String
        /// En segundos desde 1970.
        var cuando: Int64
        var fichas: [Ficha]
        var omitidos: [Omitido]
        var sello = ""
        
        var completo: Bool { !self.omitidos.contains(where: \.necesario) }
        var bytes: Int64 { self.fichas.reduce(0) { $0 + $1.bytes } }
        
        /// El resumen de todo lo demás: un manifiesto cortado o cambiado se nota.
        func suSello() -> String
        {
            var h = SHA256()
            func suma(_ x: [String]) { h.update(data: Data((x.joined(separator: "\u{0}") + "\n").utf8)) }
            suma(["\(self.version)", self.app, "\(self.cuando)", "\(self.fichas.count)", "\(self.omitidos.count)"])
            for f in self.fichas { suma([f.ruta, f.clase.rawValue, "\(f.bytes)", f.sha256 ?? "", f.destino ?? ""]) }
            for o in self.omitidos { suma([o.ruta, o.porque, "\(o.necesario)"]) }
            return Respaldo.hex(h.finalize())
        }
    }
    
    /// Por qué no se pudo. El código es el del contrato de los dos motores.
    struct Falla: LocalizedError, CustomNSError, Equatable
    {
        enum Motivo: Int, Sendable { case incompleto = 1, danado, sinEspacio, sinConfirmar, noVolvio, noHay }
        let motivo: Motivo
        var detalle = ""
        var omitidos: [Omitido] = []
        
        static let errorDomain = "net.ale-king-xp.alestore.respaldo"
        var errorCode: Int { self.motivo.rawValue }
        var codigo: String { "BACKUP-00\(self.motivo.rawValue)" }
        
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
            }
            let nombres = self.omitidos.filter(\.necesario).prefix(4).map { "\($0.ruta) (\($0.porque))" }
            let sobran = self.omitidos.filter(\.necesario).count - nombres.count
            let lista = nombres.isEmpty ? "" : nombres.joined(separator: "; ") + (sobran > 0 ? " y \(sobran) más." : ".")
            return [que, self.detalle, lista].filter { !$0.isEmpty }.joined(separator: " ") + " (\(self.codigo))"
        }
        var errorUserInfo: [String: Any] { [NSLocalizedDescriptionKey: self.errorDescription ?? ""] }
    }
    
    /// Lo que se le pide al disco. Las pruebas ponen aquí uno que falla cuando toca.
    struct Disco: Sendable
    {
        var copiar: @Sendable (URL, URL) throws -> Void = { try FileManager.default.copyItem(at: $0, to: $1) }
        var mover: @Sendable (URL, URL) throws -> Void = { try FileManager.default.moveItem(at: $0, to: $1) }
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

// MARK: - Qué cuenta y qué no

extension Respaldo
{
    /// Es del sistema: describe la carpeta en la que está. Llevarlo a otra le cambiaría la identidad.
    static func delSistema(_ ruta: String) -> Bool
    {
        let nombre = (ruta as NSString).lastPathComponent
        return nombre == ".com.apple.mobile_container_manager.metadata.plist" || nombre == Self.carpetaDeTrabajo
    }
    
    /// Lo que iOS o la propia app vuelven a crear solos, y el buzón de «Abrir en», donde iOS no deja escribir. Se copia si se deja; si no, el respaldo vale.
    static func prescindible(_ ruta: String) -> Bool
    {
        let partes = ruta.split(separator: "/").map(String.init)
        guard let i = partes.firstIndex(of: "Library") ?? partes.firstIndex(of: "Documents"), i <= 1, partes.count > i + 1 else { return false }
        if partes[i] == "Documents" { return partes[i + 1] == "Inbox" }
        return ["Caches", "SplashBoard", "Saved Application State"].contains(partes[i + 1])
    }
    
    /// Una ruta que no se sale de su carpeta.
    static func segura(_ ruta: String) -> Bool
    {
        return !ruta.utf8.contains(0) && ruta.split(separator: "/", omittingEmptySubsequences: false).allSatisfy { !["", ".", ".."].contains($0) }
    }
    
    /// Un enlace que se queda dentro de su raíz. Uno a otra parte no sirve en otra app, y en un respaldo cambiado podría llevar a cualquier sitio.
    static func seQueda(_ destino: String, desde ruta: String, raiz: String) -> Bool
    {
        guard !destino.isEmpty, !destino.hasPrefix("/"), !destino.utf8.contains(0) else { return false }
        var en = ruta.dropFirst(raiz.count + 1).split(separator: "/").dropLast().map(String.init)
        for x in destino.split(separator: "/") where x != "."
        {
            if x != ".." { en.append(String(x)) } else if en.popLast() == nil { return false }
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
    
    static func clase(_ x: URL) throws -> (clase: Clase?, bytes: Int64)
    {
        let a = try FileManager.default.attributesOfItem(atPath: x.path)
        let clase: Clase? = [.typeRegular: .archivo, .typeDirectory: .carpeta, .typeSymbolicLink: .enlace][a[.type] as? FileAttributeType ?? .typeUnknown]
        return (clase, clase == .archivo ? (a[.size] as? NSNumber)?.int64Value ?? 0 : 0)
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
                case .carpeta?: return [Ficha(ruta: suya, clase: .carpeta)] + Self.listar(aqui, como: suya, falla: falla)
                case nil: falla(suya, nil); return []
                }
            }
            catch { falla(suya, error); return [] }
        }
    }
    
    private static func sinEspacio(_ error: Error) -> Bool
    {
        let e = error as NSError
        if e.domain == NSCocoaErrorDomain, e.code == CocoaError.fileWriteOutOfSpace.rawValue { return true }
        if e.domain == NSPOSIXErrorDomain, [Int(ENOSPC), Int(EDQUOT)].contains(e.code) { return true }
        return (e.userInfo[NSUnderlyingErrorKey] as? Error).map(Self.sinEspacio) ?? false
    }
    
    private static func noEsta(_ error: Error) -> Bool
    {
        let e = error as NSError
        return (e.domain == NSCocoaErrorDomain && [CocoaError.fileNoSuchFile.rawValue, CocoaError.fileReadNoSuchFile.rawValue].contains(e.code)) || (e.domain == NSPOSIXErrorDomain && e.code == Int(ENOENT))
    }
    
    private static func cabe(_ bytes: Int64, en x: URL, _ disco: Disco) throws
    {
        // aunque clone, las carpetas y el manifiesto ocupan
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
                if Self.sinEspacio(error) || Self.noEsta(error) { throw error }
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
    static func lugar(_ respaldos: URL, _ app: String) -> URL { respaldos.appendingPathComponent(app, isDirectory: true) }
    
    /// Arregla lo que dejó una operación cortada: si el cambio se quedó a medias, vuelve el respaldo anterior.
    static func recuperar(_ respaldos: URL, app: String, disco: Disco = .deVerdad)
    {
        let aMedias = Self.enCurso(respaldos)
        for x in (try? FileManager.default.contentsOfDirectory(atPath: aMedias.path)) ?? [] where x.hasPrefix(app + "~") { try? FileManager.default.removeItem(at: aMedias.appendingPathComponent(x)) }
        
        let (suyo, viejo) = (Self.lugar(respaldos, app), Self.anterior(respaldos, app))
        guard Self.existe(viejo) else { return }
        if Self.existe(suyo)
        {
            // se cortó con el nuevo ya puesto: vale si está entero
            if (try? Self.comprobar(suyo, app: app)) != nil { try? FileManager.default.removeItem(at: viejo); return }
            try? FileManager.default.removeItem(at: suyo)
        }
        try? disco.mover(viejo, suyo)
    }
    
    /// Quita el respaldo de una app, y con él lo que quedara de otros intentos.
    static func quitar(_ respaldos: URL, app: String) throws
    {
        for x in [Self.anterior(respaldos, app), Self.lugar(respaldos, app)] where Self.existe(x) { try FileManager.default.removeItem(at: x) }
    }
    
    /// Las apps que tienen algo en la carpeta de respaldos, también las que solo conservan el anterior porque algo se cortó.
    static func apps(en respaldos: URL) -> Set<String>
    {
        let hay = (try? FileManager.default.contentsOfDirectory(atPath: respaldos.path)) ?? []
        return Set(hay.compactMap { $0.hasPrefix(".anterior.") ? String($0.dropFirst(10)) : $0.hasPrefix(".") ? nil : $0 })
    }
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
    static func comprobar(_ carpeta: URL, app: String, desde: Date? = nil, avance: Avance? = nil) throws -> Manifiesto
    {
        guard Self.existe(carpeta) else { throw Falla(motivo: .noHay) }
        guard let m = try Self.manifiesto(de: carpeta) else { throw Falla(motivo: .sinConfirmar, detalle: "No trae la lista de lo que guardó: es de una versión anterior de AleStore.") }
        guard m.app == app else { throw Falla(motivo: .danado, detalle: "Es de «\(m.app)».") }
        if let desde, m.cuando < Int64(desde.timeIntervalSince1970) { throw Falla(motivo: .sinConfirmar, detalle: "El que hay es de antes de esta operación.") }
        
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
            let arriba = (f.ruta as NSString).deletingLastPathComponent
            guard Self.segura(f.ruta), arriba.isEmpty || carpetas.contains(arriba), f.bytes >= 0 else { return false }
            return f.clase != .enlace || f.destino.map { Self.seQueda($0, desde: f.ruta, raiz: Self.raiz(de: f.ruta)) } == true
        }
    }
    
    /// La raíz a la que pertenece una ruta: `App/Documents`, `App/Library` o el nombre del grupo.
    private static func raiz(de ruta: String) -> String
    {
        let partes = ruta.split(separator: "/")
        return partes.prefix(partes.first.map(String.init) == GruposDeRespaldo.deLaApp ? 2 : 1).joined(separator: "/")
    }
}

// MARK: - Respaldar

extension Respaldo
{
    /// Copia lo de una app a la carpeta de respaldos. `raices`: qué carpeta va a qué sitio del respaldo. Hasta que el nuevo está entero y comprobado, el
    /// anterior no se toca; y después se queda al lado hasta que AleStore lo confirma.
    static func respaldar(app: String, raices: [(ruta: String, carpeta: URL)], en respaldos: URL, cuando: Date = Date(), tolera: Bool = false, disco: Disco = .deVerdad,
                          avance: Avance? = nil) throws -> Manifiesto
    {
        Self.recuperar(respaldos, app: app, disco: disco)
        let nuevo = Self.enCurso(respaldos).appendingPathComponent(app + "~" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: nuevo, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: nuevo) }
        
        var omitidos: [Omitido] = []
        func omite(_ ruta: String, _ porque: String, prescindible: Bool = false) { omitidos.append(Omitido(ruta: ruta, porque: porque, necesario: !prescindible && !Self.prescindible(ruta))) }
        
        var (previas, van): ([Ficha], [Ficha]) = ([], [])
        let sitios = Dictionary(uniqueKeysWithValues: raices.map { ($0.ruta, $0.carpeta) })
        for (ruta, carpeta) in raices
        {
            // las de arriba (`App`) también se apuntan: cada cosa tiene que estar dentro de una carpeta de la lista
            let arriba = (ruta as NSString).deletingLastPathComponent
            if !arriba.isEmpty, !previas.contains(where: { $0.ruta == arriba }) { previas.append(Ficha(ruta: arriba, clase: .carpeta)) }
            previas.append(Ficha(ruta: ruta, clase: .carpeta))
            if Self.existe(carpeta) { previas += Self.listar(carpeta, como: ruta) { omite($0, Self.porque($1), prescindible: $1 == nil || $1.map(Self.noEsta) == true) } }
        }
        let total = previas.reduce(0) { $0 + $1.bytes }
        try Self.cabe(total, en: respaldos, disco)
        
        var hechos: Int64 = 0
        avance?(0, total)
        for var f in previas
        {
            let raiz = Self.raiz(de: f.ruta)
            guard let origen = sitios[raiz].map({ f.ruta == raiz ? $0 : $0.appendingPathComponent(String(f.ruta.dropFirst(raiz.count + 1))) }) ?? (f.clase == .carpeta ? respaldos : nil) else { continue }
            let copia = nuevo.appendingPathComponent(f.ruta)
            do
            {
                switch f.clase
                {
                case .carpeta: try FileManager.default.createDirectory(at: copia, withIntermediateDirectories: true)
                case .enlace:
                    guard Self.seQueda(f.destino ?? "", desde: f.ruta, raiz: raiz) else { omite(f.ruta, "es un enlace a otra parte del iPhone", prescindible: true); continue }
                    try FileManager.default.createSymbolicLink(atPath: copia.path, withDestinationPath: f.destino!)
                case .archivo:
                    let (sha256, bytes) = try Self.copiar(origen, copia, disco)
                    hechos += f.bytes
                    (f.sha256, f.bytes) = (sha256, bytes)
                    avance?(min(hechos, total), total)
                }
                van.append(f)
            }
            catch
            {
                if Self.sinEspacio(error) { throw Falla(motivo: .sinEspacio, detalle: "Se llenó al copiar \(f.ruta).") }
                omite(f.ruta, Self.noEsta(error) ? "desapareció mientras se copiaba" : Self.porque(error), prescindible: Self.noEsta(error))
            }
        }
        
        var m = Manifiesto(app: app, cuando: Int64(cuando.timeIntervalSince1970), fichas: van, omitidos: omitidos)
        m.sello = m.suSello()
        // uno incompleto no se guarda como si valiera; si la persona aceptó tenerlo así, nunca en lugar de uno entero
        if !m.completo, !tolera || (try? Self.comprobar(Self.lugar(respaldos, app), app: app))?.completo == true { throw Falla(motivo: .incompleto, omitidos: omitidos) }
        
        do { try JSONEncoder().encode(m).write(to: nuevo.appendingPathComponent(Self.archivoDelManifiesto), options: .atomic) }
        catch { throw Self.sinEspacio(error) ? Falla(motivo: .sinEspacio) : error }
        // se vuelve a leer del disco, como lo leerá quien lo restaure
        guard try Self.comprobar(nuevo, app: app) == m else { throw Falla(motivo: .incompleto, detalle: "Lo que quedó escrito no es lo que se copió.") }
        
        try Self.poner(nuevo, respaldos, app, disco)
        avance?(total, total)
        return m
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
    
    /// Lo que hace AleStore cuando el ayudante dice que terminó: comprobarlo por su cuenta. Si no vale, vuelve el que había.
    static func confirmar(_ respaldos: URL, app: String, desde: Date, disco: Disco = .deVerdad) throws -> Manifiesto
    {
        let (suyo, viejo) = (Self.lugar(respaldos, app), Self.anterior(respaldos, app))
        do
        {
            let m = try Self.comprobar(suyo, app: app, desde: desde)
            try? FileManager.default.removeItem(at: viejo)
            return m
        }
        catch
        {
            if Self.existe(viejo)
            {
                try? FileManager.default.removeItem(at: suyo)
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
    
    /// El plan entero, escrito antes de tocar nada: con él se deshace una restauración que se cortó.
    private struct Plan: Codable
    {
        var raices: [String: String]
        var cambios: [Cambio]
        
        func destino(_ ruta: String, _ ahora: [String: URL]) -> URL?
        {
            let raiz = Respaldo.raiz(de: ruta)
            // la carpeta de una app puede cambiar de sitio entre un arranque y otro: vale la de ahora
            guard let base = ahora[raiz] ?? self.raices[raiz].map({ URL(fileURLWithPath: $0) }), ruta.utf8.count > raiz.utf8.count else { return nil }
            return base.appendingPathComponent(String(ruta.dropFirst(raiz.count + 1)))
        }
    }
    
    private static let archivoDelPlan = "plan.json"
    
    /// Deja los datos como estaban antes de una restauración que no terminó.
    static func deshacer(_ taller: URL, _ destinos: [String: URL], disco: Disco = .deVerdad)
    {
        guard Self.existe(taller) else { return }
        if let plan = (try? Data(contentsOf: taller.appendingPathComponent(Self.archivoDelPlan))).flatMap({ try? JSONDecoder().decode(Plan.self, from: $0) })
        {
            for c in plan.cambios.reversed()
            {
                guard let destino = plan.destino(c.ruta, destinos) else { continue }
                let guardado = taller.appendingPathComponent("antes").appendingPathComponent("\(c.numero)")
                if Self.existe(guardado)
                {
                    try? FileManager.default.removeItem(at: destino)
                    try? disco.mover(guardado, destino)
                }
                else if !c.habia, !Self.existe(taller.appendingPathComponent("nuevo").appendingPathComponent(c.ruta)) { try? FileManager.default.removeItem(at: destino) }
            }
        }
        try? FileManager.default.removeItem(at: taller)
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
    
    /// Devuelve a una app lo que tiene su respaldo. Primero lo copia y lo comprueba todo al lado; solo entonces lo cambia por lo que hay, y si algo falla
    /// lo deja como estaba. `raices`: qué parte del respaldo va a qué carpeta. `taller`: una carpeta de la propia app donde prepararlo.
    static func restaurar(app: String, de respaldos: URL, a raices: [(ruta: String, carpeta: URL)], taller: URL, tolera: Bool = false, disco: Disco = .deVerdad,
                          avance: Avance? = nil) throws -> (manifiesto: Manifiesto, omitidos: [Omitido])
    {
        let destinos = Dictionary(uniqueKeysWithValues: raices.map { ($0.ruta, $0.carpeta) })
        Self.deshacer(taller, destinos, disco: disco)
        Self.recuperar(respaldos, app: app, disco: disco)
        
        let suyo = Self.lugar(respaldos, app)
        guard Self.existe(suyo) else { throw Falla(motivo: .noHay) }
        var omitidos: [Omitido] = []
        let m: Manifiesto
        if let x = try Self.manifiesto(de: suyo)
        {
            do { try Self.comprobar(suyo, app: app) }
            catch let e as Falla where tolera && e.motivo == .danado && !e.omitidos.isEmpty && x.app == app && Self.esCoherente(x) { omitidos += e.omitidos }
            m = x
        }
        else { m = try Self.inventario(suyo, app: app) }
        
        let malas = Set(omitidos.map(\.ruta))
        let fichas = m.fichas.filter { destinos[Self.raiz(de: $0.ruta)] != nil && !malas.contains($0.ruta) }
        let total = fichas.reduce(0) { $0 + $1.bytes }
        let (nuevo, antes) = (taller.appendingPathComponent("nuevo", isDirectory: true), taller.appendingPathComponent("antes", isDirectory: true))
        var bien = false
        defer { if !bien { Self.deshacer(taller, destinos, disco: disco) } }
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
                case .carpeta: try FileManager.default.createDirectory(at: copia, withIntermediateDirectories: true)
                case .enlace: try FileManager.default.createSymbolicLink(atPath: copia.path, withDestinationPath: f.destino!)
                case .archivo:
                    _ = try Self.copiar(suyo.appendingPathComponent(f.ruta), copia, esperado: f.sha256, disco)
                    hechos += f.bytes
                    avance?(hechos, total)
                }
            }
            catch { try omite(f.ruta, error) }
        }
        if !tolera, omitidos.contains(where: \.necesario) { throw Falla(motivo: .noVolvio, omitidos: omitidos) }
        
        // de aquí en adelante solo se cambian cosas de sitio
        let enLista = Set(m.fichas.map(\.ruta))
        let hijos = Dictionary(grouping: fichas.map(\.ruta)) { ($0 as NSString).deletingLastPathComponent }
        var plan = Plan(raices: destinos.mapValues(\.path), cambios: [])
        func suma(_ rutas: [String]) throws -> Range<Int>
        {
            let desde = plan.cambios.count
            for r in rutas
            {
                // el diario de una base de datos es de la que hay ahora: junto a la del respaldo la estropearía
                for x in [r] + ["-wal", "-shm", "-journal"].map({ r + $0 }).filter({ !enLista.contains($0) })
                {
                    let habia = plan.destino(x, destinos).map(Self.existe) == true
                    if x == r || habia { plan.cambios.append(Cambio(ruta: x, habia: habia, numero: plan.cambios.count)) }
                }
            }
            try JSONEncoder().encode(plan).write(to: taller.appendingPathComponent(Self.archivoDelPlan), options: .atomic)
            return desde ..< plan.cambios.count
        }
        func cambia(_ rutas: [String]) throws
        {
            for i in try suma(rutas)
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
                    if c.habia, (try? Self.clase(destino))?.clase == .carpeta, (try? Self.clase(copia))?.clase == .carpeta { try cambia(hijos[c.ruta] ?? []) } else { try omite(c.ruta, error) }
                }
            }
        }
        try cambia(raices.flatMap { hijos[$0.ruta] ?? [] })
        
        // que cada cosa esté donde debe. Su contenido ya se comprobó, y cambiarla de sitio no lo toca
        let fuera = omitidos.map(\.ruta)
        for f in fichas where f.ruta != Self.raiz(de: f.ruta) && !fuera.contains(where: { f.ruta == $0 || f.ruta.hasPrefix($0 + "/") })
        {
            guard let destino = plan.destino(f.ruta, destinos) else { continue }
            let x = try? Self.clase(destino)
            if x?.clase != f.clase || x?.bytes != f.bytes { try omite(f.ruta, CocoaError(.fileReadCorruptFile, userInfo: [NSLocalizedDescriptionKey: "no quedó en su sitio"])) }
        }
        if !tolera, omitidos.contains(where: \.necesario) { throw Falla(motivo: .noVolvio, omitidos: omitidos) }
        bien = true
        try? FileManager.default.removeItem(at: taller)
        avance?(total, total)
        return (m, omitidos + m.omitidos.filter { !malas.contains($0.ruta) })
    }
}

// MARK: - Lo que el ayudante deja dicho

extension Respaldo
{
    /// Cómo terminó una operación del ayudante. El enlace con que vuelve a AleStore puede perderse, y en él no caben los nombres de los archivos.
    struct Resultado: Codable, Equatable, Sendable
    {
        var pedido: String
        var codigo: String?
        var mensaje: String?
        var omitidos: [Omitido] = []
    }
    
    private static func sitioDelResultado(_ respaldos: URL, _ app: String) -> URL { respaldos.appendingPathComponent(".resultado." + app + ".json") }
    
    static func dejar(_ x: Resultado, _ respaldos: URL, app: String)
    {
        try? FileManager.default.createDirectory(at: respaldos, withIntermediateDirectories: true)
        try? JSONEncoder().encode(x).write(to: Self.sitioDelResultado(respaldos, app), options: .atomic)
    }
    
    static func resultado(_ respaldos: URL, app: String, pedido: String) -> Resultado?
    {
        let x = (try? Data(contentsOf: Self.sitioDelResultado(respaldos, app))).flatMap { try? JSONDecoder().decode(Resultado.self, from: $0) }
        return x?.pedido == pedido ? x : nil
    }
}
