import Foundation
import Testing
@testable import SideStore

/// Dos o tres apps que comparten grupos, cada una con sus respaldos, muchos días al azar: se desactivan, vuelven, piden uno de antes, traen otro de fuera, pierden un
/// grupo, las borran desde la pantalla de inicio, un archivo no se deja copiar, y el ayudante se cierra a mitad. Lo que una escribe lleva detrás las señas de todo lo
/// que había antes, así que se puede saber si algo de lo escrito ya no está en ningún sitio. La foto no: cada una tapa la de antes, y solo se puede pedir con su día.
/// Los datos son inventados y de usar y tirar.
@Suite(.serialized) struct DosApps
{
    private struct Azar: RandomNumberGenerator
    {
        var x: UInt64
        mutating func next() -> UInt64 { self.x = self.x &* 6364136223846793005 &+ 1442695040888963407; return self.x ^ (self.x >> 29) }
    }
    
    /// Un disco que deja de contestar después de tantos pasos, o que nunca deja poner un archivo en su sitio.
    private final class Quedan: @unchecked Sendable
    {
        private(set) var n: Int
        let terco: String?
        init(_ n: Int, terco: URL?) { (self.n, self.terco) = (n, terco?.path) }
        private func paso() throws { self.n -= 1; if self.n < 0 { throw CocoaError(.fileWriteUnknown) } }
        var disco: Respaldo.Disco
        {
            var x = Respaldo.Disco()
            x.mover = { de, a in
                try self.paso()
                if a.path == self.terco, de.path.contains("/nuevo/") { throw CocoaError(.fileWriteNoPermission) }
                try FileManager.default.moveItem(at: de, to: a)
            }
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
        static let apps = ["com.ejemplo.d", "com.ejemplo.e", "com.ejemplo.h"], grupos = ["group.uno", "group.dos"], sufijo = ".ABCDE12345", archivos = ["a", "base", "base-wal", "sub/c", "mudada/x", "foto"]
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
        /// Los grupos en los que alguien borró algo. Desde entonces puede haber un respaldo que lo tenga, y que vuelva es algo que se elige.
        var conAlgoBorrado = Set<String>()
        var exportados: [String: [URL]] = [:]
        /// Los días que pidió la persona y todavía no han vuelto, con lo que trae cada uno.
        var pedidos: [String: [[String: String]]] = [:]
        /// Los que trajo de fuera y todavía no han vuelto: también tienen que seguir enteros.
        var traidos: [String: [[String: String]]] = [:]
        /// Lo que tenía una app cada vez que se desactivó, mientras no vuelva a ella. Eso no se puede ir ni con su permiso.
        var ultimo: [String: [Set<Int>]] = [:]
        /// Por qué puede tener una app respaldos de antes: cada motivo deja uno, como mucho. De los que se guardan por si acaso, uno por cada archivo que hizo dudar.
        var motivos: [String: Int] = [:]
        var dudas: [String: Set<String>] = [:]
        /// Lo que hace más de la cuenta en esta historia, para llegar a lo que pasa pocas veces. O lo contrario: solo el uso de siempre, donde no puede sobrar nada.
        var (manias, tranquila, nadieBorra) = ([Int](), false, false)
        /// Los que usan en esta historia. Con pocos, se cruzan más.
        var cuales = Casa.archivos
        var faltaDeUnDia: [String] = []
        /// Después de un corte, o de volver a otro día, ya no se sabe de dónde viene todo, y preguntar está bien.
        var todoNormal = true
        var (preguntas, deMas, calladas) = (0, 0, 0)
        var pasos: [String] = []
        
        init() throws { try self.fm.createDirectory(at: self.respaldos, withIntermediateDirectories: true) }
        deinit { try? FileManager.default.removeItem(at: self.sitio) }
        
        var respaldos: URL { self.sitio.appendingPathComponent("Backups") }
        func datos(_ app: String) -> URL { self.sitio.appendingPathComponent(app) }
        func texto(_ x: URL) -> String? { try? String(contentsOf: x, encoding: .utf8) }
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
        /// Lo que trae un respaldo, archivo por archivo. Un grupo es el mismo con el sufijo y sin él.
        func contenido(_ respaldo: URL) -> [String: String]
        {
            var sale: [String: String] = [:]
            func mira(_ carpeta: String, _ archivo: String, como: String) { if let que = self.texto(respaldo.appendingPathComponent(carpeta + "/" + archivo)) { sale[como + "/" + archivo] = que } }
            mira("App/Documents", "x", como: "App")
            for g in Self.grupos { for x in Self.archivos { for suya in [g, g + Self.sufijo] { mira(suya, x, como: g) } } }
            return sale
        }
        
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
                        self.carpetas[nombre] = nil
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
        
        func quita(_ app: String, sinAvisar: Bool = false) throws
        {
            self.puestas.remove(app)
            try self.fm.removeItem(at: self.datos(app))
            self.repartir(sinAvisar: sinAvisar)
        }
        
        func escribe(_ app: String, _ grupo: String, _ archivo: String, fecha: Date) throws
        {
            self.numero += 1
            let (suyo, compartido) = (self.datos(app).appendingPathComponent("Documents/x"), self.carpeta(app, grupo).appendingPathComponent(archivo))
            for (x, de) in [(compartido, grupo + "/" + archivo), (suyo, app)]
            {
                let tapa = archivo == "foto" && x == compartido
                if tapa { self.escrito[de]?.subtract(self.lee(x)) }
                let que = Data((tapa ? [] : self.lee(x)).union([self.numero]).sorted().map(String.init).joined(separator: " ").utf8)
                self.escrito[de, default: []].insert(self.numero)
                if archivo == "mudada/x", x == compartido, !self.fm.fileExists(atPath: x.deletingLastPathComponent().path)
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
                try self.fm.setAttributes([.modificationDate: fecha], ofItemAtPath: x.path)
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
        
        /// `terco`: un archivo que no se deja copiar. Sin otro respaldo entero, la persona acepta que falte; con otro, no se hace. Devuelve si se hizo.
        func respalda(_ app: String, cuando: Date, terco: URL?) throws -> Bool
        {
            self.numero += 1
            var e = self.encargo(app, alVolver: false)
            (e.pedido, e.cuando) = ("\(self.numero)", cuando)
            let suyo = terco?.path
            e.disco.copiar = { if $0.path == suyo { throw CocoaError(.fileReadNoPermission) }; try FileManager.default.copyItem(at: $0, to: $1) }
            // la app entró sin sus datos, y la persona dice que se guarde como está
            if Respaldo.sinDevolver(self.respaldos, app: app) { self.motivo(app); Respaldo.apuntarVuelta(self.respaldos, app: app, entera: false) }
            for _ in 1 ... 3
            {
                do { _ = try Respaldo.respaldar(e); break }
                catch let f as Respaldo.Falla where f.motivo == .incompleto && terco != nil
                {
                    guard f.conTolera else { return false }
                    (e.tolera, self.todoNormal) = (true, false)
                    self.motivo(app)
                }
                catch let f as Respaldo.Falla where f.conTolera && !e.comoHoy
                {
                    e.comoHoy = true
                    self.motivo(app)
                }
            }
            try Respaldo.confirmar(self.respaldos, app: app, pedido: e.pedido!, grupos: Array(self.suyos[app]!.values))
            Respaldo.quitarMarca(self.respaldos, app: app)
            return true
        }
        
        /// Como la operación de AleStore: el ayudante se puede cerrar a la mitad, y se vuelve a abrir con la misma orden. `vacia`: la app no estaba, y acaba de entrar.
        /// `elige`: la persona pidió ese día, y no solo activarla. `deja`: no vuelve a abrir el ayudante.
        func restaura(_ app: String, vacia: Bool, elige: Bool, acepta: Bool, deja: Bool = false, terco: URL? = nil, _ azar: inout Azar) throws -> Fin
        {
            let suyo = self.respaldos.appendingPathComponent(app), trae = self.contenido(suyo)
            var (comoHoy, tolera, cortada) = (false, false, false)
            for vez in 1 ... 30
            {
                let corte = deja || (vez < 6 && !self.tranquila && Int.random(in: 0 ... 3, using: &azar) == 0) ? Int.random(in: 0 ... 30, using: &azar) : Int.max
                let quedan = Quedan(corte, terco: terco)
                var e = self.encargo(app, alVolver: true, quedan.disco)
                (e.noEstaba, e.aEseDia, e.gruposComoHoy, e.tolera) = (vacia, elige, comoHoy, tolera)
                // lo que la persona deja ir al pedir otro día: lo que su app tiene hoy, y lo de los grupos que no usa nadie más
                let solos = e.raices.filter { !$0.ruta.hasPrefix("App/") && !e.deOtras.contains($0.ruta) }.flatMap { r in Self.archivos.map { (GruposDeRespaldo.sinEquipo(r.ruta), $0, self.lee(r.carpeta.appendingPathComponent($0))) } }
                let mios = self.lee(self.datos(app).appendingPathComponent("Documents/x"))
                defer
                {
                    if quedan.n < 0 { self.todoNormal = false }
                    // de lo que se cortó ya no se sabe de dónde viene: cada app que lo comparte puede guardar uno más
                    if quedan.n < 0, !cortada { cortada = true; Self.apps.forEach(self.motivo) }
                    // se va con su permiso solo lo que ya no está en ningún respaldo
                    if elige
                    {
                        self.todoNormal = false
                        for (g, x, habia) in solos { self.escrito[g + "/" + x]?.subtract(habia.subtracting(self.guardado(g, x)).subtracting(self.deHoy(g, x))) }
                        self.escrito[app]?.subtract(mios.subtracting(self.guardado(de: app)).subtracting(self.lee(self.datos(app).appendingPathComponent("Documents/x"))))
                    }
                }
                do
                {
                    let v = try Respaldo.restaurar(e)
                    Respaldo.apuntarVuelta(self.respaldos, app: app, omitidos: v.omitidos)
                    if vacia, !elige, !e.deOtras.isEmpty, !comoHoy { self.calladas += 1 }
                    self.dudas[app, default: []].formUnion(v.omitidos.filter { $0.porSiAcaso == true }.map(\.ruta))
                    if comoHoy || tolera { self.motivo(app) }
                    if v.entera { try Respaldo.quitar(self.respaldos, app: app) }
                    self.aMedias.remove(app)
                    let suyos = self.lee(self.datos(app).appendingPathComponent("Documents/x"))
                    self.ultimo[app]?.removeAll { $0.isSubset(of: suyos) }
                    if self.pedidos[app]?.contains(trae) == true || self.traidos[app]?.contains(trae) == true
                    {
                        // ya volvió: cada cosa de ese día está en la app o sigue en un respaldo suyo
                        for lista in [\Casa.pedidos, \Casa.traidos] { self[keyPath: lista][app]?.removeAll { $0 == trae } }
                        var hoy = ["App/x": self.texto(self.datos(app).appendingPathComponent("Documents/x"))]
                        for r in e.raices where !r.ruta.hasPrefix("App/") { for x in Self.archivos { hoy[GruposDeRespaldo.sinEquipo(r.ruta) + "/" + x] = self.texto(r.carpeta.appendingPathComponent(x)) } }
                        let guardados = self.respaldos(de: app).map(self.contenido)
                        self.faltaDeUnDia += trae.filter { x in hoy[x.key] != x.value && !guardados.contains { $0[x.key] == x.value } }.map { "\(app): \($0.key) = \($0.value)" }
                    }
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
                    if vacia, !elige, self.todoNormal, !hayQueElegir { self.deMas += 1; self.pasos.append("¡pregunta de más!") }
                    guard acepta else { return .no }
                    comoHoy = true
                }
                catch let f as Respaldo.Falla where f.conTolera && !tolera && quedan.n >= 0
                {
                    (tolera, self.todoNormal) = (true, false)
                }
                catch
                {
                    guard corte != Int.max else { throw error }
                    if deja { self.aMedias.insert(app); return .aMedias }
                }
            }
            throw CocoaError(.fileReadUnknown)
        }
        
        /// Lo escrito que ya no está ni hoy ni en ningún respaldo, y lo que le falte a un día que la persona pidió.
        func perdido() -> [String: [Int]]
        {
            for (app, dias) in self.pedidos.merging(self.traidos, uniquingKeysWith: +)
            {
                let guardados = self.respaldos(de: app).map(self.contenido)
                self.faltaDeUnDia += dias.filter { !guardados.contains($0) }.map { "\(app): el día entero, \($0)" }
            }
            guard self.faltaDeUnDia.isEmpty else { return [self.faltaDeUnDia.joined(separator: "; "): []] }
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
            let (grupo, archivo) = (self.suyos[app]!.keys.sorted().randomElement(using: &azar), self.cuales.randomElement(using: &azar)!)
            // cada cosa, unos segundos después de la anterior: así el resultado no depende de lo rápido que vaya esta máquina
            let ahora = 1_760_000_000 + Double(self.numero) * 10
            let hora = Date(timeIntervalSince1970: relojLoco && Bool.random(using: &azar) ? ahora + Double.random(in: -100_000 ... 100_000, using: &azar) : ahora)
            let terco = puesta && grupo != nil && !self.tranquila && Int.random(in: 0 ... 9, using: &azar) == 0 ? self.carpeta(app, grupo!).appendingPathComponent(archivo) : nil
            let (azarosa, insiste) = (Int.random(in: 0 ... (self.tranquila ? 12 : 21), using: &azar), Int.random(in: 0 ... 3, using: &azar) == 0)
            let que = insiste ? self.manias.randomElement(using: &azar) ?? azarosa : azarosa == 5 && self.nadieBorra ? 0 : azarosa
            // para traer uno de fuera, antes hay que haberlo sacado
            switch que == 17 && self.exportados[app] == nil ? 16 : que
            {
            case 0 ... 4 where seUsa && grupo != nil:
                try self.escribe(app, grupo!, archivo, fecha: hora)
                return "\(corto) escribe \(self.numero) en \(grupo!)/\(archivo)"
            case 5 where seUsa && grupo != nil:
                self.borra(app, grupo!, archivo)
                return "\(corto) borra \(grupo!)/\(archivo)"
            case 6 ... 8 where seUsa:
                guard try self.respalda(app, cuando: hora, terco: terco) else { return "desactiva \(corto): no, le faltaría algo" }
                try Respaldo.marcarSinDevolver(self.respaldos, app: app)
                self.ultimo[app, default: []].append(self.lee(self.datos(app).appendingPathComponent("Documents/x")))
                // lo que aceptó que faltara se va si nadie más lo usa
                try self.quita(app, sinAvisar: terco != nil)
                return "desactiva \(corto)" + (terco == nil ? "" : ", sin \(grupo!)/\(archivo)")
            case 6 ... 11 where !puesta && hay:
                try self.pon(app)
                let fin = try self.restaura(app, vacia: true, elige: false, acepta: Int.random(in: 0 ... 3, using: &azar) > 0, &azar)
                if fin == .no { try self.quita(app) }
                return "activa \(corto): \(fin)"
            case 12 where seUsa:
                return "respalda \(corto)" + (terco == nil ? "" : ", sin \(grupo!)/\(archivo)") + (try self.respalda(app, cuando: hora, terco: terco) ? "" : ": no, le faltaría algo")
            case 13 where puesta && hay:
                return "restaura \(corto): \(try self.restaura(app, vacia: false, elige: true, acepta: true, deja: seUsa && Int.random(in: 0 ... 2, using: &azar) == 0, terco: terco, &azar))"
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
            case 17 where (seUsa || !puesta) && self.exportados[app] != nil:
                let suyo = Respaldo.lugar(self.respaldos, app), habia = self.contenido(suyo)
                let esLoUltimo = self.texto(self.respaldos.appendingPathComponent(".sin-devolver." + app)).map { $0 == Respaldo.seña(suyo) } == true
                _ = try Respaldo.importar(self.exportados[app]!.randomElement(using: &azar)!, app: app, en: self.respaldos)
                // si cambia uno traído por otro, ya dijo que no era ese, a no ser que fuera lo último que queda de la app
                if !esLoUltimo { self.traidos[app]?.removeAll { $0 == habia } }
                self.traidos[app, default: []].append(self.contenido(suyo))
                // el de antes se va con lo que tenía de la app, y eso se dice. Lo de un grupo, si es lo único que queda, no; ni lo último de una app que se desactivó
                self.escrito[app]?.formIntersection(self.guardado(de: app).union(self.lee(self.datos(app).appendingPathComponent("Documents/x"))).union((self.ultimo[app] ?? []).joined()))
                // el que había, y una copia más de algo que quizá ya estaba
                for _ in 1 ... 2 { self.motivo(app) }
                self.todoNormal = false
                return "importa \(corto)"
            case 18 where seUsa || !puesta:
                // con la app puesta o sin ella. El día que elige tiene que seguir entero hasta que vuelva
                guard let cual = Respaldo.deAntes(self.respaldos, app: app).map(\.sitio).randomElement(using: &azar) else { return nil }
                let suyo = self.contenido(cual)
                if self.pedidos[app]?.contains(suyo) != true { self.pedidos[app, default: []].append(suyo) }
                let pedido = try Respaldo.intercambiar(self.respaldos, app: app, con: cual)
                self.motivo(app)
                self.todoNormal = false
                // AleStore se puede cerrar antes de devolverlo
                if Int.random(in: 0 ... 2, using: &azar) == 0 { return "pide uno de antes de \(corto), y se corta" }
                if !puesta { try self.pon(app) }
                let fin = try self.restaura(app, vacia: !puesta, elige: true, acepta: Int.random(in: 0 ... 3, using: &azar) > 0, &azar)
                if fin == .no
                {
                    // dijo que no: cada uno vuelve a su sitio, y ese día ya no está pedido
                    self.pedidos[app]!.removeAll { $0 == suyo }
                    if !puesta { try self.quita(app) }
                    try Respaldo.desistir(pedido, self.respaldos, app: app)
                    self.motivos[app]! -= 1
                }
                return "vuelve uno de antes de \(corto)\(puesta ? "" : ", que no estaba"): \(fin)"
            case 19 where Int.random(in: 0 ... 4, using: &azar) == 0:
                try? self.fm.removeItem(at: self.respaldos.appendingPathComponent(".lineas.json"))
                Self.apps.forEach(self.motivo)
                self.todoNormal = false
                return "se pierde el registro"
            case 20 where seUsa:
                // la persona la borra desde la pantalla de inicio. Lo que no estaba guardado se va con ella, y lo último que queda es su respaldo
                let mios = self.lee(self.datos(app).appendingPathComponent("Documents/x"))
                try self.quita(app, sinAvisar: true)
                self.escrito[app]?.subtract(mios.subtracting(self.guardado(de: app)))
                self.todoNormal = false
                if !hay { _ = try? Respaldo.intercambiar(self.respaldos, app: app) }
                guard Respaldo.hay(self.respaldos, app: app) else { return "borran \(corto), sin respaldo" }
                try Respaldo.marcarSinDevolver(self.respaldos, app: app)
                self.ultimo[app, default: []].append(self.lee(self.respaldos.appendingPathComponent(app + "/App/Documents/x")))
                return "borran \(corto) desde el inicio"
            case 20 ... 21 where !puesta:
                // la vuelven a firmar en vez de activarla: entra vacía, y la marca sigue ahí
                try self.pon(app)
                self.motivo(app)
                self.todoNormal = false
                return "firman otra vez \(corto)"
            default: return nil
            }
        }
    }
    
    /// DIAS=400 HISTORIAS=2000 SEMILLA=7 corre otras, y más. Con el reloj loco, las horas no dicen nada: no se puede saber cuál de dos es más nuevo, y se guarda alguno más.
    @Test(arguments: [false, true]) func nadaDeLoQueCompartenSePierdeSinDecirlo(relojLoco: Bool) throws
    {
        let deFuera = { (x: String) in ProcessInfo.processInfo.environment[x].flatMap(Int.init) }
        var azar = Azar(x: UInt64(deFuera("SEMILLA") ?? 20270103))
        var (preguntas, deMas, calladas, restauradas) = (0, 0, 0, 0)
        for historia in 1 ... (deFuera("HISTORIAS") ?? 200)
        {
            let c = try Casa(), cuantas = Int.random(in: 2 ... 3, using: &azar)
            // a veces comparten los dos grupos, y a veces uno es solo de una
            if Bool.random(using: &azar) { for x in Casa.apps { c.suyos[x] = Casa.grupos.filter { _ in Int.random(in: 0 ... 2, using: &azar) > 0 }.reduce(into: [:]) { $0[$1] = $1 } } }
            for x in Casa.apps.prefix(cuantas) { try c.pon(x) }
            (c.tranquila, c.nadieBorra) = (Int.random(in: 0 ... 3, using: &azar) == 0, Bool.random(using: &azar))
            if !c.tranquila { c.manias = Array([5, 12, 13, 14, 15, 17, 17, 18, 18, 20].shuffled(using: &azar).prefix(Int.random(in: 0 ... 3, using: &azar))) }
            c.cuales = Array(Casa.archivos.shuffled(using: &azar).prefix(Int.random(in: 1 ... 6, using: &azar)))
            // a una le pasan más cosas que a las otras: en los mismos días llega más lejos
            let principal = Casa.apps.prefix(cuantas).randomElement(using: &azar)!
            for _ in 1 ... (deFuera("DIAS") ?? 50)
            {
                let app = Bool.random(using: &azar) ? principal : Casa.apps.prefix(cuantas).randomElement(using: &azar)!
                guard let que = try c.dia(app, relojLoco: relojLoco, &azar) else { continue }
                c.pasos.append(que)
                if que.hasSuffix("volvio") { restauradas += 1 }
                let perdido = c.perdido()
                let sobran = Casa.apps.compactMap { x -> String? in
                    let (hay, tope) = (Respaldo.deAntes(c.respaldos, app: x).count, (c.motivos[x] ?? 0) + (c.dudas[x]?.count ?? 0))
                    return hay <= tope ? nil : "\(hay) de \(x), y \(tope) motivos"
                }
                // con un reloj como es debido solo hace dudar lo que alguien mudó con su fecha de hace meses, y lo que uno borró y otro devolvió más viejo
                let dudas = relojLoco ? [] : c.dudas.values.joined().filter { x in !x.hasSuffix("/mudada/x") && !c.conAlgoBorrado.contains { x.hasPrefix($0) } }
                guard perdido.isEmpty, sobran.isEmpty, c.deMas == 0, dudas.isEmpty else
                {
                    Issue.record("\(historia): se perdió \(perdido), sobran \(sobran), dudas \(dudas), \(c.deMas) preguntas de más. \(c.pasos)")
                    return
                }
            }
            (preguntas, deMas, calladas) = (preguntas + c.preguntas, deMas + c.deMas, calladas + c.calladas)
        }
        if deFuera("HISTORIAS") != nil { print("preguntas \(preguntas), de más \(deMas), calladas \(calladas), restauradas \(restauradas)") }
        #expect(preguntas > 0 && calladas > 20 && restauradas > 50, "preguntas \(preguntas), calladas \(calladas), restauradas \(restauradas)")
    }
}
