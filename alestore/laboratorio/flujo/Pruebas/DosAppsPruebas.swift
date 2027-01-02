import Foundation
import Testing
@testable import SideStore

/// Dos apps que comparten un grupo, cada una con sus respaldos, muchos días al azar. Lo que una escribe lleva detrás las señas de todo lo que había antes, así que
/// se puede saber si algo de lo escrito ya no está en ningún sitio. Los datos son inventados y de usar y tirar.
@Suite(.serialized) struct DosApps
{
    private struct Azar: RandomNumberGenerator
    {
        var x: UInt64
        mutating func next() -> UInt64 { self.x = self.x &* 6364136223846793005 &+ 1442695040888963407; return self.x ^ (self.x >> 29) }
    }
    
    /// Un disco que deja de contestar después de tantos pasos.
    private final class Quedan: @unchecked Sendable
    {
        private(set) var n: Int
        init(_ n: Int) { self.n = n }
        private func paso() throws { self.n -= 1; if self.n < 0 { throw CocoaError(.fileWriteUnknown) } }
        var disco: Respaldo.Disco
        {
            var x = Respaldo.Disco()
            x.mover = { try self.paso(); try FileManager.default.moveItem(at: $0, to: $1) }
            x.borrar = { try self.paso(); try FileManager.default.removeItem(at: $0) }
            x.escribir = { try self.paso(); try $0.write(to: $1, options: .atomic) }
            return x
        }
    }
    
    /// Un iPhone con dos apps, la carpeta que comparten y los respaldos de AleStore.
    private final class Casa
    {
        static let grupo = "group.com.ejemplo", apps = ["com.ejemplo.d", "com.ejemplo.e"], archivos = ["a", "b", "base", "base-wal"]
        let sitio = FileManager.default.temporaryDirectory.appendingPathComponent("respaldo-\(UUID().uuidString)")
        var puestas: Set<String> = []
        /// Las que llevan el grupo en su firma.
        var conGrupo = Set(Casa.apps)
        var carpeta: URL?
        var (numero, carpetas) = (0, 0)
        /// Lo que escribió cada una y nadie tiró a sabiendas, por archivo. Y lo que alguna borró.
        var (escrito, borrado) = ([String: Set<Int>](), Set<Int>())
        var (preguntas, deMas, aceptadas, calladas, cortes, regresos) = (0, 0, [String: Int](), 0, 0, 0)
        var pasos: [String] = []
        
        init() throws { try FileManager.default.createDirectory(at: self.respaldos, withIntermediateDirectories: true) }
        deinit { try? FileManager.default.removeItem(at: self.sitio) }
        
        var respaldos: URL { self.sitio.appendingPathComponent("Backups") }
        func datos(_ app: String) -> URL { self.sitio.appendingPathComponent(app) }
        func usan(menos app: String = "") -> Bool { self.puestas.contains { $0 != app && self.conGrupo.contains($0) } }
        func lee(_ x: URL) -> Set<Int> { Set(((try? String(contentsOf: x, encoding: .utf8)) ?? "").split(separator: " ").compactMap { Int($0) }) }
        func deHoy(_ archivo: String) -> Set<Int> { self.carpeta.map { self.lee($0.appendingPathComponent(archivo)) } ?? [] }
        /// Todos los respaldos de una app, con los de antes.
        func respaldos(de app: String) -> [URL] { ((try? FileManager.default.contentsOfDirectory(atPath: self.respaldos.path)) ?? []).filter { $0 == app || $0.hasPrefix(app + ".bak") || $0 == ".anterior." + app }.map(self.respaldos.appendingPathComponent) }
        
        /// iOS le da una carpeta al grupo cuando hace falta, y se la quita cuando ya no lo lleva ninguna app. La vieja se aparta, para que este disco no repita su número.
        func carpetaDelGrupo()
        {
            if self.usan(), self.carpeta == nil
            {
                self.carpetas += 1
                self.carpeta = self.sitio.appendingPathComponent("grupo \(self.carpetas)")
                try! FileManager.default.createDirectory(at: self.carpeta!, withIntermediateDirectories: true)
            }
            else if !self.usan(), let vieja = self.carpeta
            {
                // lo que no estaba en ningún respaldo se lo lleva iOS, no AleStore
                for x in Self.archivos { self.escrito[x]?.subtract(self.deHoy(x).subtracting(Self.apps.flatMap(self.respaldos(de:)).reduce(into: []) { $0.formUnion(self.lee($1.appendingPathComponent(Self.grupo + "/" + x))) })) }
                try! FileManager.default.moveItem(at: vieja, to: vieja.appendingPathExtension("quitada"))
                self.carpeta = nil
            }
        }
        
        func encargo(_ app: String, _ disco: Respaldo.Disco = .deVerdad) -> Respaldo.Encargo
        {
            let x = self.datos(app)
            var e = Respaldo.Encargo(app: app, raices: [("App/Documents", x.appendingPathComponent("Documents")), ("App/Library", x.appendingPathComponent("Library"))], respaldos: self.respaldos, taller: x.appendingPathComponent("Library/" + Respaldo.carpetaDeTrabajo))
            if self.conGrupo.contains(app), let carpeta { e.raices.append((Self.grupo, carpeta)) }
            (e.disco, e.disco.espera) = (disco, {})
            return e
        }
        
        func escribe(_ app: String, _ archivo: String) throws
        {
            self.numero += 1
            for (x, suyo) in [(self.carpeta!.appendingPathComponent(archivo), archivo), (self.datos(app).appendingPathComponent("Documents/x"), app)]
            {
                try Data((self.lee(x).union([self.numero]).sorted().map(String.init).joined(separator: " ")).utf8).write(to: x)
                self.escrito[suyo, default: []].insert(self.numero)
            }
        }
        
        func borra(_ archivo: String)
        {
            self.escrito[archivo]?.subtract(self.deHoy(archivo))
            self.borrado.formUnion(self.deHoy(archivo))
            try? FileManager.default.removeItem(at: self.carpeta!.appendingPathComponent(archivo))
        }
        
        func respalda(_ app: String) throws
        {
            self.numero += 1
            // el disco apunta la hora a saltos, y nadie respalda al instante de escribir
            usleep(22_000)
            var e = self.encargo(app)
            e.pedido = "\(self.numero)"
            do { _ = try Respaldo.respaldar(e) } catch let f as Respaldo.Falla where f.conTolera { e.comoHoy = true; _ = try Respaldo.respaldar(e) }
            try Respaldo.confirmar(self.respaldos, app: app, pedido: e.pedido!, grupos: self.conGrupo.contains(app) ? [Self.grupo] : [])
            usleep(5_000)
        }
        
        func quita(_ app: String) throws
        {
            self.puestas.remove(app)
            try FileManager.default.removeItem(at: self.datos(app))
            self.carpetaDelGrupo()
        }
        
        func pon(_ app: String) throws
        {
            self.puestas.insert(app)
            for x in ["Documents", "Library"] { try FileManager.default.createDirectory(at: self.datos(app).appendingPathComponent(x), withIntermediateDirectories: true) }
            self.carpetaDelGrupo()
        }
        
        /// Como la operación de AleStore: el ayudante se puede cerrar a la mitad, y se vuelve a abrir con la misma orden. Devuelve si volvió.
        func restaura(_ app: String, activando: Bool, acepta: Bool, _ azar: inout Azar) throws -> Bool
        {
            let suyo = self.respaldos.appendingPathComponent(app), otras = self.usan(menos: app)
            /// Si cada parte tiene algo que la otra no, no hay forma de elegir sin preguntar.
            func chocan() -> Bool
            {
                let deCada = Self.archivos.map { x in (self.lee(suyo.appendingPathComponent(Self.grupo + "/" + x)), self.deHoy(x)) }
                return deCada.contains { !$0.subtracting($1).subtracting(self.borrado).isEmpty } && deCada.contains { !$1.subtracting($0).isEmpty }
            }
            let (antes, enElRespaldo) = (Dictionary(uniqueKeysWithValues: Self.archivos.map { ($0, self.deHoy($0)) }), Dictionary(uniqueKeysWithValues: Self.archivos.map { ($0, self.lee(suyo.appendingPathComponent(Self.grupo + "/" + $0))) }))
            let misDatos = self.lee(self.datos(app).appendingPathComponent("Documents/x")), guardados = self.lee(suyo.appendingPathComponent("App/Documents/x"))
            var comoHoy = false
            for vez in 1 ... 30
            {
                let corte = vez < 6 && Int.random(in: 0 ... 3, using: &azar) == 0 ? Int.random(in: 0 ... 30, using: &azar) : Int.max
                let quedan = Quedan(corte)
                // puede morir justo al apuntar de dónde viene lo que acaba de devolver
                defer { if quedan.n < 0 { self.cortes += 1 } }
                var e = self.encargo(app, quedan.disco)
                (e.noEstaba, e.gruposComoHoy, e.deOtras) = (activando, comoHoy, otras ? [Self.grupo] : [])
                do
                {
                    let v = try Respaldo.restaurar(e)
                    Respaldo.apuntarVuelta(self.respaldos, app: app, entera: !v.omitidos.contains { $0.necesario && $0.nuncaEstuvo != true })
                    if activando, otras, !comoHoy { self.calladas += 1 }
                    if v.entera { try Respaldo.quitar(self.respaldos, app: app) }
                    if !activando
                    {
                        // la persona pidió volver a aquel día: lo que su app tenía después se va con su permiso
                        self.escrito[app]?.subtract(misDatos.subtracting(guardados))
                        if !otras, self.conGrupo.contains(app)
                        {
                            for x in Self.archivos { self.escrito[x]?.subtract(antes[x]!.subtracting(enElRespaldo[x]!)) }
                            // con lo de aquel día, lo que se borró después ya no está borrado
                            (self.borrado, self.regresos) = ([], self.regresos + 1)
                        }
                    }
                    return true
                }
                catch let f as Respaldo.Falla where f.deOtra != nil
                {
                    self.preguntas += 1
                    // después de un corte no se sabe de dónde viene lo que hay, y si la persona volvió a otro día a propósito, eso no se cambia sin preguntar
                    if activando, self.cortes == 0, self.regresos == 0, !chocan() { self.deMas += 1; self.pasos.append("¡pregunta de más!") }
                    guard acepta else { return false }
                    self.aceptadas[app, default: 0] += 1
                    comoHoy = true
                }
                catch
                {
                    guard corte != Int.max else { throw error }
                    // o se cansa y la deja sin activar
                    if activando, Int.random(in: 0 ... 3, using: &azar) == 0 { return false }
                }
            }
            throw CocoaError(.fileReadUnknown)
        }
        
        /// Lo escrito que ya no está ni hoy ni en ningún respaldo.
        func perdido() -> [String: [Int]]
        {
            let todos = Self.apps.flatMap(self.respaldos(de:))
            return self.escrito.reduce(into: [:]) { sale, x in
                let hay = Self.apps.contains(x.key)
                    ? self.respaldos(de: x.key).reduce(into: self.lee(self.datos(x.key).appendingPathComponent("Documents/x"))) { $0.formUnion(self.lee($1.appendingPathComponent("App/Documents/x"))) }
                    : todos.reduce(into: self.deHoy(x.key)) { $0.formUnion(self.lee($1.appendingPathComponent(Self.grupo + "/" + x.key))) }
                if case let falta = x.value.subtracting(hay), !falta.isEmpty { sale[x.key] = falta.sorted() }
            }
        }
    }
    
    /// DIAS=400 HISTORIAS=2000 SEMILLA=7 corre otras, y más.
    @Test func nadaDeLoQueCompartenSePierdeSinDecirlo() throws
    {
        let deFuera = { (x: String) in ProcessInfo.processInfo.environment[x].flatMap(Int.init) }
        var azar = Azar(x: UInt64(deFuera("SEMILLA") ?? 20270103))
        var (preguntas, deMas, calladas, restauradas) = (0, 0, 0, 0)
        for historia in 1 ... (deFuera("HISTORIAS") ?? 80)
        {
            let c = try Casa()
            for x in Casa.apps { try c.pon(x) }
            for _ in 1 ... (deFuera("DIAS") ?? 25)
            {
                let app = Casa.apps.randomElement(using: &azar)!, corto = String(app.last!)
                let (puesta, hay, conGrupo) = (c.puestas.contains(app), Respaldo.hay(c.respaldos, app: app), c.conGrupo.contains(app))
                switch Int.random(in: 0 ... 11, using: &azar)
                {
                case 0 ... 3 where puesta && conGrupo:
                    let x = Casa.archivos.randomElement(using: &azar)!
                    try c.escribe(app, x)
                    c.pasos.append("\(corto) escribe \(c.numero) en \(x)")
                case 4 where puesta && conGrupo:
                    let x = Casa.archivos.randomElement(using: &azar)!
                    c.borra(x)
                    c.pasos.append("\(corto) borra \(x)")
                case 5 ... 7 where puesta:
                    try c.respalda(app)
                    try c.quita(app)
                    c.pasos.append("desactiva \(corto)")
                case 5 ... 8 where !puesta && hay:
                    let acepta = Int.random(in: 0 ... 3, using: &azar) > 0
                    try c.pon(app)
                    let volvio = try c.restaura(app, activando: true, acepta: acepta, &azar)
                    if !volvio { try c.quita(app) }
                    c.pasos.append("activa \(corto): \(volvio)")
                case 9 where puesta:
                    try c.respalda(app)
                    c.pasos.append("respalda \(corto)")
                case 10 where puesta && hay:
                    c.pasos.append("restaura \(corto): \(try c.restaura(app, activando: false, acepta: true, &azar))")
                    restauradas += 1
                case 11 where puesta && Int.random(in: 0 ... 2, using: &azar) == 0:
                    // una versión sin el grupo, o que vuelve a traerlo
                    if conGrupo { c.conGrupo.remove(app) } else { c.conGrupo.insert(app) }
                    c.carpetaDelGrupo()
                    c.pasos.append("\(corto) \(conGrupo ? "pierde" : "recupera") el grupo")
                default: continue
                }
                let perdido = c.perdido()
                #expect(perdido.isEmpty, "\(historia): se perdió \(perdido). \(c.pasos)")
                for x in Casa.apps { #expect(Respaldo.deAntes(c.respaldos, app: x).count <= (c.aceptadas[x] ?? 0) + c.pasos.filter { $0.hasSuffix("el grupo") }.count, "\(historia): \(Respaldo.deAntes(c.respaldos, app: x).count) de más. \(c.pasos)") }
                if !perdido.isEmpty { return }
            }
            if deFuera("CUENTA") != nil, c.deMas > 0 { print("\(historia): \(c.pasos)") }
            (preguntas, deMas, calladas) = (preguntas + c.preguntas, deMas + c.deMas, calladas + c.calladas)
        }
        if deFuera("HISTORIAS") != nil { print("preguntas \(preguntas), de más \(deMas), calladas \(calladas), restauradas \(restauradas)") }
        #expect(preguntas > 0 && calladas > 50 && restauradas > 5 && deMas == 0, "preguntas \(preguntas), de más \(deMas), calladas \(calladas), restauradas \(restauradas)")
    }
}
