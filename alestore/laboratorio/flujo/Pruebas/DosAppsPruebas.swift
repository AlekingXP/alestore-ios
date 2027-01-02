import Foundation
import Testing
@testable import SideStore

/// Dos o tres apps que comparten grupos, cada una con sus respaldos, muchos días al azar: se desactivan, vuelven, piden uno de antes, traen otro de fuera, pierden un
/// grupo, y el ayudante se cierra a mitad. Lo que una escribe lleva detrás las señas de todo lo que había antes, así que se puede saber si algo de lo escrito ya no
/// está en ningún sitio. Los datos son inventados y de usar y tirar.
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
            x.espera = {}
            return x
        }
    }
    
    /// Un iPhone con sus apps, las carpetas que comparten y los respaldos de AleStore.
    private final class Casa
    {
        enum Fin { case volvio, no, aMedias }
        static let apps = ["com.ejemplo.d", "com.ejemplo.e", "com.ejemplo.h"], grupos = ["group.uno", "group.dos"], sufijo = ".ABCDE12345", archivos = ["a", "base", "base-wal", "sub/c", "mudada/x"]
        let fm = FileManager.default
        let sitio = FileManager.default.temporaryDirectory.appendingPathComponent("respaldo-\(UUID().uuidString)")
        var puestas = Set<String>()
        /// Las que tienen al ayudante en su lugar, con una restauración a medias.
        var aMedias = Set<String>()
        /// Cómo llama cada app a cada uno de sus grupos: con el sufijo de la cuenta o sin él.
        var suyos = ["com.ejemplo.d": ["group.uno": "group.uno", "group.dos": "group.dos"], "com.ejemplo.e": ["group.uno": "group.uno", "group.dos": "group.dos"], "com.ejemplo.h": ["group.uno": "group.uno"]]
        var carpetas: [String: URL] = [:]
        var (numero, cuantas) = (0, 0)
        /// Lo que se escribió y nadie tiró a sabiendas, por archivo de un grupo o por app.
        var escrito: [String: Set<Int>] = [:]
        /// Los grupos en los que alguien borró algo desde la última vez que se les devolvió un respaldo.
        var conAlgoBorrado = Set<String>()
        var exportados: [String: [URL]] = [:]
        /// Por qué puede tener una app respaldos de antes: cada motivo deja uno, como mucho.
        var motivos: [String: Int] = [:]
        /// Después de un corte, o de volver a otro día, ya no se sabe de dónde viene todo, y preguntar está bien.
        var todoNormal = true
        var (preguntas, deMas, calladas) = (0, 0, 0)
        var pasos: [String] = []
        
        init() throws { try self.fm.createDirectory(at: self.respaldos, withIntermediateDirectories: true) }
        deinit { try? FileManager.default.removeItem(at: self.sitio) }
        
        var respaldos: URL { self.sitio.appendingPathComponent("Backups") }
        func datos(_ app: String) -> URL { self.sitio.appendingPathComponent(app) }
        func lee(_ x: URL) -> Set<Int> { Set(((try? String(contentsOf: x, encoding: .utf8)) ?? "").split(separator: " ").compactMap { Int($0) }) }
        func usan(_ nombre: String, menos app: String = "") -> Bool { self.puestas.contains { $0 != app && self.suyos[$0]!.values.contains(nombre) } }
        func carpeta(_ app: String, _ grupo: String) -> URL { self.carpetas[self.suyos[app]![grupo]!]! }
        /// Todos los respaldos de una app, con los de antes.
        func respaldos(de app: String) -> [URL] { ((try? self.fm.contentsOfDirectory(atPath: self.respaldos.path)) ?? []).filter { $0 == app || $0.hasPrefix(app + ".bak") || [".anterior.", ".cambiando."].contains($0.replacingOccurrences(of: app, with: "")) }.map(self.respaldos.appendingPathComponent) }
        func deHoy(_ grupo: String, _ archivo: String) -> Set<Int> { [grupo, grupo + Self.sufijo].compactMap { self.carpetas[$0] }.reduce(into: []) { $0.formUnion(self.lee($1.appendingPathComponent(archivo))) } }
        func guardado(_ grupo: String, _ archivo: String) -> Set<Int>
        {
            return Self.apps.flatMap(self.respaldos(de:)).flatMap { x in [grupo, grupo + Self.sufijo].map { x.appendingPathComponent($0 + "/" + archivo) } }.reduce(into: []) { $0.formUnion(self.lee($1)) }
        }
        func guardado(de app: String) -> Set<Int> { self.respaldos(de: app).reduce(into: []) { $0.formUnion(self.lee($1.appendingPathComponent("App/Documents/x"))) } }
        func motivo(_ app: String) { self.motivos[app, default: 0] += 1 }
        
        /// iOS le da una carpeta a un grupo cuando hace falta, y se la quita cuando ya no lo lleva ninguna app. La vieja se aparta, para que este disco no repita su
        /// número. `sinAvisar`: la app dejó el grupo sin que AleStore pudiera respaldarlo antes, y lo que no estaba guardado se lo lleva iOS.
        func repartir(sinAvisar: Bool = false)
        {
            for grupo in Self.grupos
            {
                for nombre in [grupo, grupo + Self.sufijo]
                {
                    if self.usan(nombre), self.carpetas[nombre] == nil
                    {
                        self.cuantas += 1
                        self.carpetas[nombre] = self.sitio.appendingPathComponent("carpeta \(self.cuantas)")
                        try! self.fm.createDirectory(at: self.carpetas[nombre]!, withIntermediateDirectories: true)
                    }
                    else if !self.usan(nombre), let vieja = self.carpetas[nombre]
                    {
                        let habia = Self.archivos.map { ($0, self.lee(vieja.appendingPathComponent($0))) }
                        try! self.fm.moveItem(at: vieja, to: vieja.appendingPathExtension("quitada"))
                        (self.carpetas[nombre], self.conAlgoBorrado) = (nil, self.conAlgoBorrado.subtracting([grupo]))
                        if sinAvisar { for (x, suyo) in habia { self.escrito[grupo + "/" + x]?.subtract(suyo.subtracting(self.guardado(grupo, x)).subtracting(self.deHoy(grupo, x))) } }
                    }
                }
            }
        }
        
        func pon(_ app: String) throws
        {
            self.puestas.insert(app)
            for x in ["Documents", "Library"] { try self.fm.createDirectory(at: self.datos(app).appendingPathComponent(x), withIntermediateDirectories: true) }
            self.repartir()
        }
        
        func quita(_ app: String) throws
        {
            self.puestas.remove(app)
            try self.fm.removeItem(at: self.datos(app))
            self.repartir()
        }
        
        func escribe(_ app: String, _ grupo: String, _ archivo: String, fecha: Date?) throws
        {
            self.numero += 1
            let (suyo, compartido) = (self.datos(app).appendingPathComponent("Documents/x"), self.carpeta(app, grupo).appendingPathComponent(archivo))
            for (x, de) in [(compartido, grupo + "/" + archivo), (suyo, app)]
            {
                let que = Data(self.lee(x).union([self.numero]).sorted().map(String.init).joined(separator: " ").utf8)
                self.escrito[de, default: []].insert(self.numero)
                if archivo == "mudada/x", x == compartido, !self.fm.fileExists(atPath: x.path)
                {
                    // una carpeta suya que se muda entera, con archivos de hace meses
                    let fuera = self.datos(app).appendingPathComponent("Documents/mudanza")
                    try self.fm.createDirectory(at: fuera, withIntermediateDirectories: true)
                    try que.write(to: fuera.appendingPathComponent("x"))
                    try self.fm.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_700_000_000)], ofItemAtPath: fuera.appendingPathComponent("x").path)
                    try self.fm.moveItem(at: fuera, to: x.deletingLastPathComponent())
                    continue
                }
                try self.fm.createDirectory(at: x.deletingLastPathComponent(), withIntermediateDirectories: true)
                try que.write(to: x)
                if let fecha { try self.fm.setAttributes([.modificationDate: fecha], ofItemAtPath: x.path) }
            }
        }
        
        func borra(_ app: String, _ grupo: String, _ archivo: String)
        {
            let x = self.carpeta(app, grupo).appendingPathComponent(archivo)
            self.escrito[grupo + "/" + archivo]?.subtract(self.lee(x))
            try? self.fm.removeItem(at: archivo.contains("/") ? x.deletingLastPathComponent() : x)
            self.conAlgoBorrado.insert(grupo)
        }
        
        /// `alVolver`: cada grupo va a la carpeta que tiene en el respaldo, aunque hoy se llame de otra forma.
        func encargo(_ app: String, alVolver: Bool, _ disco: Respaldo.Disco = .deVerdad) -> Respaldo.Encargo
        {
            let (x, nombres) = (self.datos(app), self.suyos[app]!.values.sorted())
            var e = Respaldo.Encargo(app: app, raices: [("App/Documents", x.appendingPathComponent("Documents")), ("App/Library", x.appendingPathComponent("Library"))], respaldos: self.respaldos, taller: x.appendingPathComponent("Library/" + Respaldo.carpetaDeTrabajo))
            let reparto = alVolver ? GruposDeRespaldo.reparto(nombres, (try? self.fm.contentsOfDirectory(atPath: self.respaldos.appendingPathComponent(app).path)) ?? []) : Dictionary(uniqueKeysWithValues: nombres.map { ($0, $0) })
            e.raices += reparto.sorted { $0.key < $1.key }.map { ($0.value, self.carpetas[$0.key]!) }
            e.deOtras = alVolver ? Set(reparto.filter { self.usan($0.key, menos: app) }.map(\.value)) : []
            (e.disco, e.disco.espera) = (disco, {})
            return e
        }
        
        func respalda(_ app: String, cuando: Date?) throws
        {
            self.numero += 1
            var e = self.encargo(app, alVolver: false)
            (e.pedido, e.cuando) = ("\(self.numero)", cuando ?? Date())
            do { _ = try Respaldo.respaldar(e) }
            catch let f as Respaldo.Falla where f.conTolera
            {
                e.comoHoy = true
                self.motivo(app)
                _ = try Respaldo.respaldar(e)
            }
            try Respaldo.confirmar(self.respaldos, app: app, pedido: e.pedido!, grupos: Array(self.suyos[app]!.values))
        }
        
        /// Como la operación de AleStore: el ayudante se puede cerrar a la mitad, y se vuelve a abrir con la misma orden. `deja`: la persona no vuelve a abrirlo.
        func restaura(_ app: String, activando: Bool, acepta: Bool, deja: Bool = false, _ azar: inout Azar) throws -> Fin
        {
            let suyo = self.respaldos.appendingPathComponent(app)
            var comoHoy = false
            for vez in 1 ... 30
            {
                let corte = deja || (vez < 6 && Int.random(in: 0 ... 3, using: &azar) == 0) ? Int.random(in: 0 ... 30, using: &azar) : Int.max
                let quedan = Quedan(corte)
                var e = self.encargo(app, alVolver: true, quedan.disco)
                (e.noEstaba, e.aEseDia, e.gruposComoHoy) = (activando, !activando, comoHoy)
                // lo que la persona deja ir al pedir otro día: lo que su app tiene hoy, y lo de los grupos que no usa nadie más
                let solos = e.raices.filter { !$0.ruta.hasPrefix("App/") && !e.deOtras.contains($0.ruta) }.flatMap { r in Self.archivos.map { (GruposDeRespaldo.sinEquipo(r.ruta), $0, self.lee(r.carpeta.appendingPathComponent($0))) } }
                let mios = self.lee(self.datos(app).appendingPathComponent("Documents/x"))
                defer
                {
                    if quedan.n < 0 { self.todoNormal = false }
                    // se va con su permiso solo lo que ya no está en ningún respaldo
                    if !activando
                    {
                        self.todoNormal = false
                        for (g, x, habia) in solos { self.escrito[g + "/" + x]?.subtract(habia.subtracting(self.guardado(g, x)).subtracting(self.deHoy(g, x))) }
                        self.escrito[app]?.subtract(mios.subtracting(self.guardado(de: app)).subtracting(self.lee(self.datos(app).appendingPathComponent("Documents/x"))))
                    }
                }
                do
                {
                    let v = try Respaldo.restaurar(e)
                    Respaldo.apuntarVuelta(self.respaldos, app: app, entera: !v.omitidos.contains { $0.necesario && $0.nuncaEstuvo != true })
                    if activando, !e.deOtras.isEmpty, !comoHoy { self.calladas += 1 }
                    if v.entera { try Respaldo.quitar(self.respaldos, app: app) } else { self.motivo(app) }
                    self.aMedias.remove(app)
                    return .volvio
                }
                catch let f as Respaldo.Falla where f.deOtra != nil
                {
                    self.preguntas += 1
                    // solo hay que elegir si cada parte tiene algo que la otra no, o si alguien borró algo y volvería
                    let hayQueElegir = f.deOtra!.contains { x in
                        let (g, aqui) = (GruposDeRespaldo.sinEquipo(x.grupo), e.raices.first { $0.ruta == x.grupo }!.carpeta)
                        let deCada = Self.archivos.map { (self.lee(suyo.appendingPathComponent(x.grupo + "/" + $0)).intersection(self.escrito[g + "/" + $0] ?? []), self.lee(aqui.appendingPathComponent($0))) }
                        return self.conAlgoBorrado.contains(g) || (deCada.contains { !$0.subtracting($1).isEmpty } && deCada.contains { !$1.subtracting($0).isEmpty })
                    }
                    if activando, self.todoNormal, !hayQueElegir { self.deMas += 1; self.pasos.append("¡pregunta de más!") }
                    guard acepta else { return .no }
                    comoHoy = true
                }
                catch
                {
                    guard corte != Int.max else { throw error }
                    if deja { self.aMedias.insert(app); return .aMedias }
                }
            }
            throw CocoaError(.fileReadUnknown)
        }
        
        /// Lo escrito que ya no está ni hoy ni en ningún respaldo.
        func perdido() -> [String: [Int]]
        {
            // lo que apartó una restauración a medias sigue guardado en la carpeta de su app
            let apartado = self.aMedias.flatMap { ((try? self.fm.subpathsOfDirectory(atPath: self.datos($0).path)) ?? []).map(self.datos($0).appendingPathComponent) }.reduce(into: Set<Int>()) { $0.formUnion(self.lee($1)) }
            return self.escrito.reduce(into: [:]) { sale, x in
                let (g, archivo) = (x.key.split(separator: "/").first.map(String.init) ?? "", x.key.split(separator: "/").dropFirst().joined(separator: "/"))
                let hay = archivo.isEmpty ? self.guardado(de: x.key).union(self.lee(self.datos(x.key).appendingPathComponent("Documents/x"))) : self.guardado(g, archivo).union(self.deHoy(g, archivo))
                if case let falta = x.value.subtracting(hay).subtracting(apartado), !falta.isEmpty { sale[x.key] = falta.sorted() }
            }
        }
        
        /// Un día de una app. Devuelve qué se hizo, o nada si no venía al caso.
        func dia(_ app: String, relojLoco: Bool, _ azar: inout Azar) throws -> String?
        {
            let (corto, puesta, hay, seUsa) = (String(app.last!), self.puestas.contains(app), Respaldo.hay(self.respaldos, app: app), self.puestas.contains(app) && !self.aMedias.contains(app))
            let (grupo, archivo) = (self.suyos[app]!.keys.sorted().randomElement(using: &azar), Self.archivos.randomElement(using: &azar)!)
            let hora = relojLoco && Bool.random(using: &azar) ? Date(timeIntervalSinceNow: Double.random(in: -100_000 ... 100_000, using: &azar)) : nil
            switch Int.random(in: 0 ... 19, using: &azar)
            {
            case 0 ... 4 where seUsa && grupo != nil:
                try self.escribe(app, grupo!, archivo, fecha: hora)
                return "\(corto) escribe \(self.numero) en \(grupo!)/\(archivo)"
            case 5 where seUsa && grupo != nil:
                self.borra(app, grupo!, archivo)
                return "\(corto) borra \(grupo!)/\(archivo)"
            case 6 ... 8 where seUsa:
                try self.respalda(app, cuando: hora)
                try self.quita(app)
                return "desactiva \(corto)"
            case 6 ... 11 where !puesta && hay:
                try self.pon(app)
                let fin = try self.restaura(app, activando: true, acepta: Int.random(in: 0 ... 3, using: &azar) > 0, &azar)
                if fin == .no { try self.quita(app) }
                return "activa \(corto): \(fin)"
            case 12 where seUsa:
                try self.respalda(app, cuando: hora)
                return "respalda \(corto)"
            case 13 where puesta && hay:
                return "restaura \(corto): \(try self.restaura(app, activando: false, acepta: true, deja: seUsa && Int.random(in: 0 ... 2, using: &azar) == 0, &azar))"
            case 14 where seUsa:
                // una versión sin ese grupo, o que vuelve a traerlo
                let g = Self.grupos.randomElement(using: &azar)!, lleva = self.suyos[app]![g] != nil
                self.suyos[app]![g] = lleva ? nil : g
                self.repartir(sinAvisar: true)
                self.motivo(app)
                self.todoNormal = false
                return "\(corto) \(lleva ? "pierde" : "recupera") \(g)"
            case 15 where seUsa && grupo != nil:
                self.suyos[app]![grupo!] = self.suyos[app]![grupo!] == grupo! ? grupo! + Self.sufijo : grupo!
                self.repartir(sinAvisar: true)
                self.motivo(app)
                self.todoNormal = false
                return "\(corto) llama \(self.suyos[app]![grupo!]!) a \(grupo!)"
            case 16 where hay:
                let fuera = self.sitio.appendingPathComponent("fuera \(self.exportados.values.joined().count)")
                try self.fm.copyItem(at: self.respaldos.appendingPathComponent(app), to: fuera)
                self.exportados[app, default: []].append(fuera)
                return "exporta \(corto)"
            case 17 where seUsa && self.exportados[app] != nil:
                _ = try Respaldo.importar(self.exportados[app]!.randomElement(using: &azar)!, app: app, en: self.respaldos)
                // el de antes se va con lo que tenía de la app, y eso se dice. Lo de un grupo, si es lo único que queda, no
                self.escrito[app]?.formIntersection(self.guardado(de: app).union(self.lee(self.datos(app).appendingPathComponent("Documents/x"))))
                // el que había, y una copia más de algo que quizá ya estaba
                for _ in 1 ... 2 { self.motivo(app) }
                self.todoNormal = false
                return "importa \(corto)"
            case 18 where seUsa:
                guard let cual = Respaldo.deAntes(self.respaldos, app: app).map(\.sitio).randomElement(using: &azar) else { return nil }
                try Respaldo.intercambiar(self.respaldos, app: app, con: cual)
                self.motivo(app)
                self.todoNormal = false
                // AleStore se puede cerrar antes de devolverlo
                if Int.random(in: 0 ... 2, using: &azar) == 0 { return "pide uno de antes de \(corto), y se corta" }
                return "vuelve uno de antes de \(corto): \(try self.restaura(app, activando: false, acepta: true, &azar))"
            case 19 where Int.random(in: 0 ... 4, using: &azar) == 0:
                try? self.fm.removeItem(at: self.respaldos.appendingPathComponent(".lineas.json"))
                Self.apps.forEach(self.motivo)
                self.todoNormal = false
                return "se pierde el registro"
            default: return nil
            }
        }
    }
    
    /// DIAS=400 HISTORIAS=2000 SEMILLA=7 corre otras, y más. Con el reloj loco, las horas no dicen nada: no se puede saber cuál de dos es más nuevo, y se guardan de más.
    @Test(arguments: [false, true]) func nadaDeLoQueCompartenSePierdeSinDecirlo(relojLoco: Bool) throws
    {
        let deFuera = { (x: String) in ProcessInfo.processInfo.environment[x].flatMap(Int.init) }
        var azar = Azar(x: UInt64(deFuera("SEMILLA") ?? 20270103))
        var (preguntas, deMas, calladas, restauradas) = (0, 0, 0, 0)
        for historia in 1 ... (deFuera("HISTORIAS") ?? 60)
        {
            let c = try Casa(), cuantas = Int.random(in: 2 ... 3, using: &azar)
            for x in Casa.apps.prefix(cuantas) { try c.pon(x) }
            for _ in 1 ... (deFuera("DIAS") ?? 40)
            {
                let app = Casa.apps.prefix(cuantas).randomElement(using: &azar)!
                guard let que = try c.dia(app, relojLoco: relojLoco, &azar) else { continue }
                c.pasos.append(que)
                if que.hasSuffix("volvio") { restauradas += 1 }
                let perdido = c.perdido()
                #expect(perdido.isEmpty, "\(historia): se perdió \(perdido). \(c.pasos)")
                if !relojLoco { for x in Casa.apps { #expect(Respaldo.deAntes(c.respaldos, app: x).count <= c.motivos[x] ?? 0, "\(historia): \(Respaldo.deAntes(c.respaldos, app: x).count) de \(x), y \(c.motivos[x] ?? 0) motivos. \(c.pasos)") } }
                if !perdido.isEmpty { return }
            }
            if deFuera("CUENTA") != nil, c.deMas > 0 { print("\(historia): \(c.pasos)") }
            (preguntas, deMas, calladas) = (preguntas + c.preguntas, deMas + c.deMas, calladas + c.calladas)
        }
        if deFuera("HISTORIAS") != nil { print("preguntas \(preguntas), de más \(deMas), calladas \(calladas), restauradas \(restauradas)") }
        #expect(preguntas > 0 && calladas > 20 && restauradas > 50 && (relojLoco || deMas == 0), "preguntas \(preguntas), de más \(deMas), calladas \(calladas), restauradas \(restauradas)")
    }
}
