import Foundation
import Testing
@testable import SideStore

/// El respaldo por dentro: qué guarda, cuándo se niega y qué queda si algo falla. Los datos son inventados y de usar y tirar.
@Suite(.serialized) struct RespaldoPruebas
{
    let app = "com.ejemplo.d.ABCDE12345"
    let sitio: URL
    var datos: URL { self.sitio.appendingPathComponent("datos") }
    var grupo: URL { self.sitio.appendingPathComponent("grupo") }
    var respaldos: URL { self.sitio.appendingPathComponent("Backups") }
    var suyo: URL { self.respaldos.appendingPathComponent(self.app) }
    var taller: URL { self.datos.appendingPathComponent("Library/.alestore-restauracion") }
    var raices: [(ruta: String, carpeta: URL)] { [("App/Documents", self.datos.appendingPathComponent("Documents")), ("App/Library", self.datos.appendingPathComponent("Library")), ("group.com.ejemplo", self.grupo)] }
    
    init() throws
    {
        self.sitio = FileManager.default.temporaryDirectory.appendingPathComponent("respaldo-\(UUID().uuidString)")
        for x in ["datos/Documents", "datos/Library", "grupo", "Backups"] { try FileManager.default.createDirectory(at: self.sitio.appendingPathComponent(x), withIntermediateDirectories: true) }
    }
    
    // MARK: Ayudas
    
    private func pon(_ ruta: String, _ que: String, en: URL? = nil) throws
    {
        let x = (en ?? self.datos).appendingPathComponent(ruta)
        try FileManager.default.createDirectory(at: x.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(que.utf8).write(to: x)
    }
    private func lee(_ ruta: String, en: URL? = nil) -> String? { (try? Data(contentsOf: (en ?? self.datos).appendingPathComponent(ruta))).map { String(decoding: $0, as: UTF8.self) } }
    
    /// Lo de una app corriente: a la vista, oculto, vacío, grande, con enlaces y con nombres raros.
    private func llenar() throws
    {
        try self.pon("Documents/notas.txt", "hola")
        try self.pon("Documents/.oculto", "también cuento")
        try self.pon("Documents/.config/clave ñandú 100%.json", "{}")
        try self.pon("Documents/vacio", "")
        try self.pon("Documents/base.sqlite", "tabla")
        try self.pon("Library/Preferences/com.ejemplo.plist", "ajustes")
        try self.pon("Library/Application Support/grande.bin", String(repeating: "0123456789abcdef", count: 200_000))
        try self.pon("Library/Caches/a.tmp", "se puede perder")
        try FileManager.default.createDirectory(at: self.datos.appendingPathComponent("Library/Carpeta vacía"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: self.datos.appendingPathComponent("Documents/acceso").path, withDestinationPath: ".config/clave ñandú 100%.json")
        try self.pon("numero", "7", en: self.grupo)
        try self.pon(".com.apple.mobile_container_manager.metadata.plist", "identidad del grupo", en: self.grupo)
    }
    
    /// Todo lo que hay en una carpeta y lo que contiene, para comparar dos momentos.
    private func foto(_ x: URL) -> [String: String]
    {
        return ((try? FileManager.default.subpathsOfDirectory(atPath: x.path)) ?? []).reduce(into: [:]) { sale, r in
            let suyo = x.appendingPathComponent(r)
            let tipo = (try? FileManager.default.attributesOfItem(atPath: suyo.path))?[.type] as? FileAttributeType
            sale[r] = tipo == .typeSymbolicLink ? "-> " + ((try? FileManager.default.destinationOfSymbolicLink(atPath: suyo.path)) ?? "") : tipo == .typeDirectory ? "carpeta" : (try? Respaldo.resumen(suyo).sha256) ?? "?"
        }
    }
    
    /// Una carpeta como la que deja iOS a una app recién instalada.
    private func vaciar() throws
    {
        for x in ["Documents", "Library"]
        {
            try FileManager.default.removeItem(at: self.datos.appendingPathComponent(x))
            try FileManager.default.createDirectory(at: self.datos.appendingPathComponent(x), withIntermediateDirectories: true)
        }
    }
    
    private func disco(copiar: @escaping @Sendable (URL, URL) throws -> Void = { try FileManager.default.copyItem(at: $0, to: $1) }, mover: @escaping @Sendable (URL, URL) throws -> Void = { try FileManager.default.moveItem(at: $0, to: $1) },
                       borrar: @escaping @Sendable (URL) throws -> Void = { try FileManager.default.removeItem(at: $0) },
                       libre: Int64? = nil, clona: Bool = false) -> Respaldo.Disco
    {
        var x = Respaldo.Disco()
        (x.copiar, x.mover, x.borrar, x.espera) = (copiar, mover, borrar, {})
        if let libre { x.libre = { _ in libre } }
        x.clona = { _ in clona }
        return x
    }
    
    private func encargo(_ pedido: String = "uno", tolera: Bool = false, _ disco: Respaldo.Disco? = nil) -> Respaldo.Encargo { .init(app: self.app, raices: self.raices, respaldos: self.respaldos, taller: self.taller, pedido: pedido, tolera: tolera, disco: disco ?? self.disco()) }
    @discardableResult private func respalda(_ pedido: String = "uno", tolera: Bool = false, _ disco: Respaldo.Disco? = nil) throws -> Respaldo.Manifiesto { try Respaldo.respaldar(self.encargo(pedido, tolera: tolera, disco)) }
    @discardableResult private func respalda(_ disco: Respaldo.Disco) throws -> Respaldo.Manifiesto { try self.respalda("uno", disco) }
    @discardableResult private func restaura(tolera: Bool = false, _ disco: Respaldo.Disco? = nil) throws -> [Respaldo.Omitido] { try Respaldo.restaurar(self.encargo(tolera: tolera, disco)).omitidos }
    @discardableResult private func confirma(_ pedido: String = "uno", grupos: [String] = ["group.com.ejemplo"]) throws -> Respaldo.Manifiesto { try Respaldo.confirmar(self.respaldos, app: self.app, pedido: pedido, grupos: grupos) }
    @discardableResult private func deshace(_ disco: Respaldo.Disco = .deVerdad) -> (pendientes: [Respaldo.Omitido], despues: [Respaldo.Omitido]) { Respaldo.deshacer(self.taller, Dictionary(uniqueKeysWithValues: self.raices.map { ($0.ruta, $0.carpeta) }), disco: disco) }
    private func motivo(_ b: () throws -> Void) -> Respaldo.Falla.Motivo? { self.falla(b)?.motivo }
    private func falla(_ b: () throws -> Void) -> Respaldo.Falla? { do { try b(); return nil } catch { return error as? Respaldo.Falla } }
    /// Otra carpeta para el grupo, como la que da iOS si la app lo pierde y vuelve a tenerlo. La de antes se aparta: este disco podría repetirle el número a la nueva.
    private func otraCarpeta(_ trae: [String: String] = [:]) throws
    {
        try FileManager.default.moveItem(at: self.grupo, to: self.sitio.appendingPathComponent("grupo de antes \(UUID().uuidString)"))
        try FileManager.default.createDirectory(at: self.grupo, withIntermediateDirectories: true)
        for (r, que) in trae { try self.pon(r, que, en: self.grupo) }
    }
    /// Lo que hay en la carpeta de respaldos, sin el archivo que apunta de dónde viene lo de cada grupo: está siempre, y no es de ninguna app.
    private var enRespaldos: [String] { ((try? FileManager.default.contentsOfDirectory(atPath: self.respaldos.path)) ?? []).filter { $0 != ".lineas.json" }.sorted() }
    private var deAntes: [URL] { Respaldo.deAntes(self.respaldos, app: self.app).map(\.sitio) }
    /// El disco de siempre, menos para lo que diga `falla`.
    private func terco(alCopiar: @escaping @Sendable (URL) -> Bool = { _ in false }, alMover: @escaping @Sendable (URL, URL) -> Bool = { _, _ in false }) -> Respaldo.Disco
    {
        return self.disco(copiar: { de, a in
            if alCopiar(de) { throw CocoaError(.fileReadNoPermission) }
            try FileManager.default.copyItem(at: de, to: a)
        }, mover: { de, a in
            if alMover(de, a) { throw CocoaError(.fileWriteNoPermission) }
            try FileManager.default.moveItem(at: de, to: a)
        })
    }
    
    // MARK: Qué guarda
    
    @Test func guardaTodoTambienLoOculto() throws
    {
        try self.llenar()
        let m = try self.respalda()
        let rutas = Set(m.fichas.map(\.ruta))
        for x in ["App/Documents/.oculto", "App/Documents/.config/clave ñandú 100%.json", "App/Documents/vacio", "App/Library/Carpeta vacía", "App/Documents/acceso", "group.com.ejemplo/numero"] { #expect(rutas.contains(x), "\(x)") }
        // lo que identifica a la carpeta de un grupo es del sistema: no se lleva a otra
        #expect(!rutas.contains { $0.contains("mobile_container_manager") })
        #expect(m.completo && m.omitidos.isEmpty && m.fichas.first { $0.ruta.hasSuffix("grande.bin") }?.bytes == 3_200_000)
        try Respaldo.comprobar(self.suyo, app: self.app)
        // no deja nada a medias
        #expect(Set(self.enRespaldos).subtracting([".en-curso"]) == [self.app])
        #expect(try FileManager.default.contentsOfDirectory(atPath: self.respaldos.appendingPathComponent(".en-curso").path).isEmpty)
    }
    
    @Test func loQueVuelveEsLoQueHabia() throws
    {
        try self.llenar()
        let (antes, compartido) = (self.foto(self.datos), self.foto(self.grupo))
        try self.respalda()
        for x in [self.datos, self.grupo] { try FileManager.default.removeItem(at: x) }
        for x in ["Documents", "Library"] { try FileManager.default.createDirectory(at: self.datos.appendingPathComponent(x), withIntermediateDirectories: true) }
        try self.pon(".com.apple.mobile_container_manager.metadata.plist", "la de ahora", en: self.grupo)
        #expect(try self.restaura().isEmpty)
        #expect(self.foto(self.datos) == antes)
        #expect(Set(self.foto(self.grupo).keys) == Set(compartido.keys) && self.lee("numero", en: self.grupo) == "7")
        #expect(self.lee(".com.apple.mobile_container_manager.metadata.plist", en: self.grupo) == "la de ahora")
    }
    
    @Test func unEnlaceAOtraParteNoSeLleva() throws
    {
        try self.llenar()
        for (n, a) in [("fuera", "/etc/passwd"), ("sube", "../../../otra")] { try FileManager.default.createSymbolicLink(atPath: self.datos.appendingPathComponent("Library/\(n)").path, withDestinationPath: a) }
        #expect(mkfifo(self.datos.appendingPathComponent("Documents/tubo").path, 0o600) == 0)
        let m = try self.respalda()
        #expect(m.completo && Set(m.omitidos.map(\.ruta)) == ["App/Library/fuera", "App/Library/sube", "App/Documents/tubo"])
    }
    
    // MARK: Cuándo se niega
    
    @Test func siFaltaAlgoNecesarioElAnteriorSeQueda() throws
    {
        try self.llenar()
        try self.respalda()
        let bueno = self.foto(self.suyo)
        try self.pon("Documents/notas.txt", "más nuevo")
        let cerrado = self.disco(copiar: { de, a in
            if de.lastPathComponent == "notas.txt" { throw CocoaError(.fileReadNoPermission) }
            try FileManager.default.copyItem(at: de, to: a)
        })
        let e = #expect(throws: Respaldo.Falla.self) { try self.respalda(cerrado) }
        #expect(e?.motivo == .incompleto && e?.omitidos.map(\.ruta) == ["App/Documents/notas.txt"] && e?.localizedDescription.contains("notas.txt") == true)
        #expect(self.foto(self.suyo) == bueno)
        // aunque la persona acepte seguir, uno incompleto no ocupa el lugar de uno entero
        #expect(self.motivo { try self.respalda(tolera: true, cerrado) } == .incompleto)
        #expect(self.foto(self.suyo) == bueno)
        // ni el de uno de antes de los manifiestos, que puede estarlo y es el único que hay
        try FileManager.default.removeItem(at: self.suyo.appendingPathComponent(Respaldo.archivoDelManifiesto))
        let viejo = self.foto(self.suyo)
        let f = #expect(throws: Respaldo.Falla.self) { try self.respalda(tolera: true, cerrado) }
        #expect(f?.motivo == .incompleto && f?.conTolera == false && self.foto(self.suyo) == viejo)
        // sin otro mejor, se guarda, pero consta que no está entero
        try FileManager.default.removeItem(at: self.suyo)
        #expect(#expect(throws: Respaldo.Falla.self) { try self.respalda(cerrado) }?.conTolera == true)
        #expect(try self.respalda(tolera: true, cerrado).completo == false)
        #expect(try Respaldo.comprobar(self.suyo, app: self.app).completo == false)
        // y otro igual de incompleto sí puede ocupar su lugar
        try self.respalda(tolera: true, cerrado)
    }
    
    @Test func loPrescindibleNoDetieneElRespaldo() throws
    {
        try self.llenar()
        for x in ["Library/HTTPStorages/c", "Documents/Inbox/b.pdf", "Library/SplashBoard/Snapshots/a.ktx", "Library/Saved Application State/d"] { try self.pon(x, "x") }
        let m = try self.respalda(self.disco(copiar: { de, a in
            if ["a.tmp", "b.pdf", "c"].contains(de.lastPathComponent) { throw NSError(domain: NSPOSIXErrorDomain, code: Int(EPERM)) }
            try FileManager.default.copyItem(at: de, to: a)
        }))
        #expect(m.completo && m.omitidos.count == 3 && m.omitidos.allSatisfy { !$0.necesario && $0.porque == "iOS no lo permite" })
        // la foto de arranque es del ayudante, que es lo que está abierto: ni se copia ni se cuenta
        #expect(!m.fichas.contains { $0.ruta.contains("SplashBoard") || $0.ruta.contains("Saved Application State") })
        // un nombre parecido en otro sitio no es lo mismo
        for (x, si) in [("App/Library/Caches/x", true), ("group.a/Library/Caches/x", true), ("App/Documents/Caches/x", false), ("App/Documents/Library/Caches/x", false), ("App/Library/Caches", true), ("App/Documents/notas", false)] { #expect(Respaldo.prescindible(x) == si, "\(x)") }
    }
    
    /// Si solo falta sitio para lo que se vuelve a crear solo, el respaldo vale y dice qué dejó fuera.
    @Test func loPrescindibleEsLoUltimoQueSeCopia() throws
    {
        try self.llenar()
        try self.pon("Library/Caches/z.tmp", "tampoco hace falta")
        final class Orden: @unchecked Sendable { var van: [String] = [] }
        let orden = Orden()
        let m = try self.respalda(self.disco(copiar: { de, a in
            orden.van.append(de.path)
            if de.path.contains("/Caches/") { throw CocoaError(.fileWriteOutOfSpace) }
            try FileManager.default.copyItem(at: de, to: a)
        }))
        #expect(m.completo && Set(m.omitidos.map(\.ruta)) == ["App/Library/Caches/a.tmp", "App/Library/Caches/z.tmp"] && m.omitidos.allSatisfy { $0.porque == "no cabía" })
        // al primero que no cabe ya no se intenta el segundo
        #expect(orden.van.filter { $0.contains("/Caches/") }.count == 1 && orden.van.last?.contains("/Caches/") == true)
        try Respaldo.comprobar(self.suyo, app: self.app)
    }
    
    /// «Desapareció» solo se dice si es verdad. Un archivo que no se deja leer sigue ahí, y sin él el respaldo no está completo.
    @Test func noDejarseLeerNoEsHaberDesaparecido() throws
    {
        try self.llenar()
        #expect(self.motivo { try self.respalda(self.disco(copiar: { de, a in
            if de.lastPathComponent == "notas.txt" { throw CocoaError(.fileNoSuchFile) }
            try FileManager.default.copyItem(at: de, to: a)
        })) } == .incompleto)
    }
    
    /// Las carpetas se crean de nuevo en el respaldo y al volver: si no se anotan sus permisos, se pierden.
    @Test func lasCarpetasVuelvenConSusPermisos() throws
    {
        try self.llenar()
        let x = self.datos.appendingPathComponent("Documents/.config")
        try FileManager.default.setAttributes([.posixPermissions: 0o710], ofItemAtPath: x.path)
        #expect(try self.respalda().fichas.first { $0.ruta == "App/Documents/.config" }?.permisos == 0o710)
        try self.vaciar()
        try self.restaura()
        #expect((try FileManager.default.attributesOfItem(atPath: x.path)[.posixPermissions] as? NSNumber)?.intValue == 0o710)
    }
    
    @Test func sinSitioNoSeTocaElAnterior() throws
    {
        try self.llenar()
        try self.respalda()
        let bueno = self.foto(self.respaldos)
        // se sabe de antemano
        #expect(self.motivo { try self.respalda(self.disco(libre: 1 << 20)) } == .sinEspacio)
        // se llena por el camino
        #expect(self.motivo { try self.respalda(self.disco(copiar: { de, a in
            if de.lastPathComponent == "grande.bin" { throw CocoaError(.fileWriteOutOfSpace) }
            try FileManager.default.copyItem(at: de, to: a)
        })) } == .sinEspacio)
        #expect(self.foto(self.respaldos) == bueno)
        // con copias que no ocupan (las de un iPhone) no se exige el doble de sitio
        try self.respalda(self.disco(libre: 9 << 20, clona: true))
    }
    
    @Test func unArchivoQueCambiaMientrasSeCopiaSeVuelveACopiar() throws
    {
        try self.llenar()
        final class Veces: @unchecked Sendable { var n = 0 }
        let (v, notas) = (Veces(), self.datos.appendingPathComponent("Documents/notas.txt"))
        let m = try self.respalda(self.disco(copiar: { de, a in
            try FileManager.default.copyItem(at: de, to: a)
            if de.lastPathComponent == "notas.txt", v.n < 2 { v.n += 1; try Data("cambio \(v.n)".utf8).write(to: notas) }
        }))
        #expect(m.completo && self.lee("\(self.app)/App/Documents/notas.txt", en: self.respaldos) == "cambio 2")
        // si no para de cambiar, no se da por bueno
        #expect(self.motivo { try self.respalda(self.disco(copiar: { de, a in
            try FileManager.default.copyItem(at: de, to: a)
            if de.lastPathComponent == "notas.txt" { v.n += 1; try Data("cambio \(v.n)".utf8).write(to: notas) }
        })) } == .incompleto)
        // y si desaparece, ya no es de la app
        #expect(try self.respalda(self.disco(copiar: { de, a in
            if de.lastPathComponent == "vacio" { try FileManager.default.removeItem(at: de) }
            try FileManager.default.copyItem(at: de, to: a)
        })).completo)
    }
    
    // MARK: Si alguien lo cambia
    
    @Test func unRespaldoCambiadoNoSeRestaura() throws
    {
        try self.llenar()
        try self.respalda()
        let bueno = self.sitio.appendingPathComponent("bueno")
        try FileManager.default.copyItem(at: self.suyo, to: bueno)
        try self.pon("Documents/notas.txt", "lo de ahora")
        let ahora = self.foto(self.datos)
        
        let lista = Respaldo.archivoDelManifiesto
        func cambiaLista(_ b: (inout Respaldo.Manifiesto) -> Void, sellar: Bool = true) throws
        {
            let sitio = self.suyo.appendingPathComponent(lista)
            var m = try JSONDecoder().decode(Respaldo.Manifiesto.self, from: Data(contentsOf: sitio))
            b(&m)
            if sellar { m.sello = m.suSello() }
            try JSONEncoder().encode(m).write(to: sitio)
        }
        let trampas: [(String, () throws -> Void)] = [
            ("un byte", { try self.pon("App/Documents/notas.txt", "hole", en: self.suyo) }),
            ("más largo", { try self.pon("App/Documents/notas.txt", "hola!", en: self.suyo) }),
            ("falta uno", { try FileManager.default.removeItem(at: self.suyo.appendingPathComponent("App/Documents/.oculto")) }),
            ("sobra uno", { try self.pon("App/Documents/intruso", "x", en: self.suyo) }),
            ("un archivo pasa a enlace", {
                let x = self.suyo.appendingPathComponent("App/Documents/notas.txt")
                try FileManager.default.removeItem(at: x)
                try FileManager.default.createSymbolicLink(atPath: x.path, withDestinationPath: "/etc/hostname")
            }),
            ("la lista cortada", { try Data(contentsOf: self.suyo.appendingPathComponent(lista)).dropLast(20).write(to: self.suyo.appendingPathComponent(lista)) }),
            ("la lista sin sellar", { try cambiaLista({ $0.cuando += 1 }, sellar: false) }),
            ("de otra app", { try cambiaLista { $0.app = "com.otra" } }),
            ("una ruta que se sale", { try cambiaLista { $0.fichas.append(.init(ruta: "App/Documents/../../../fuera", clase: .carpeta)) } }),
            ("un enlace que se sale", {
                try FileManager.default.removeItem(at: self.suyo.appendingPathComponent("App/Documents/acceso"))
                try FileManager.default.createSymbolicLink(atPath: self.suyo.appendingPathComponent("App/Documents/acceso").path, withDestinationPath: "/tmp")
                try cambiaLista { m in m.fichas[m.fichas.firstIndex { $0.ruta.hasSuffix("acceso") }!].destino = "/tmp" }
            }),
            ("algo dentro de un enlace", { try cambiaLista { $0.fichas.append(.init(ruta: "App/Documents/acceso/x", clase: .carpeta)) } }),
        ]
        for (nombre, trampa) in trampas
        {
            try FileManager.default.removeItem(at: self.suyo)
            try FileManager.default.copyItem(at: bueno, to: self.suyo)
            try trampa()
            #expect(self.motivo { try Respaldo.comprobar(self.suyo, app: self.app) } == .danado, "\(nombre)")
            #expect(self.motivo { try self.restaura() } == .danado, "\(nombre)")
            #expect(self.foto(self.datos) == ahora, "\(nombre)")
        }
        // y uno entero, pero de otra operación, no confirma nada
        try FileManager.default.removeItem(at: self.suyo)
        try FileManager.default.copyItem(at: bueno, to: self.suyo)
        #expect(self.motivo { try self.confirma("otra") } == .sinConfirmar)
        #expect(try self.confirma().completo)
    }
    
    /// Con uno dañado, la persona puede decidir recuperar lo que esté bien. Lo que falta se dice.
    @Test func deUnoDanadoSePuedeSacarLoBueno() throws
    {
        try self.llenar()
        try self.respalda()
        try self.pon("App/Documents/notas.txt", "hole", en: self.suyo)
        #expect(#expect(throws: Respaldo.Falla.self) { try self.restaura() }?.conTolera == true)
        try self.vaciar()
        let faltan = try self.restaura(tolera: true)
        #expect(faltan.map(\.ruta) == ["App/Documents/notas.txt"] && faltan[0].necesario)
        #expect(self.lee("Documents/.oculto") == "también cuento" && self.lee("Documents/notas.txt") == nil)
        // sin una lista que se pueda leer no hay nada que elegir
        try Data("no es una lista".utf8).write(to: self.suyo.appendingPathComponent(Respaldo.archivoDelManifiesto))
        let e = #expect(throws: Respaldo.Falla.self) { try self.restaura(tolera: true) }
        #expect(e?.motivo == .danado && e?.conTolera == false)
    }
    
    // MARK: Restaurar sobre lo que ya hay
    
    @Test func restaurarSobreDatosMasNuevos() throws
    {
        try self.llenar()
        try self.respalda()
        try self.pon("Documents/base.sqlite", "tabla de ahora")
        try self.pon("Documents/base.sqlite-wal", "cambios de la de ahora")
        try self.pon("Documents/despues.txt", "no estaba en el respaldo")
        try self.pon("Library/Preferences/com.ejemplo.plist", "otros")
        #expect(try self.restaura().isEmpty)
        #expect(self.lee("Documents/base.sqlite") == "tabla" && self.lee("Library/Preferences/com.ejemplo.plist") == "ajustes")
        // queda lo de ese día, sin mezclar: el diario de la base de ahora estropearía la del respaldo, y un archivo suelto de después no casa con lo demás
        #expect(self.lee("Documents/base.sqlite-wal") == nil && self.lee("Documents/despues.txt") == nil)
        #expect(!Respaldo.existe(self.taller))
    }
    
    /// Lo que el respaldo dice que no pudo guardar no se borra de la app: es lo único que queda de ello.
    @Test func loQueNoSePudoGuardarSeQuedaEnLaApp() throws
    {
        try self.llenar()
        try self.pon("Documents/.config/llave.bin", "no se deja leer")
        try self.pon("Documents/cerrado.bin", "tampoco")
        try self.respalda(tolera: true, self.disco(copiar: { de, a in
            if ["llave.bin", "cerrado.bin"].contains(de.lastPathComponent) { throw CocoaError(.fileReadNoPermission) }
            try FileManager.default.copyItem(at: de, to: a)
        }))
        try self.pon("Documents/.config/despues.txt", "sobra")
        try self.restaura()
        #expect(self.lee("Documents/.config/llave.bin") == "no se deja leer" && self.lee("Documents/cerrado.bin") == "tampoco")
        #expect(self.lee("Documents/.config/despues.txt") == nil && self.lee("Documents/.config/clave ñandú 100%.json") == "{}")
    }
    
    /// Hay carpetas que iOS no deja mover, pero sí cambiar lo de dentro.
    @Test func siUnaCarpetaNoSeDejaMoverSeCambiaLoDeDentro() throws
    {
        try self.llenar()
        try self.respalda()
        try self.pon("Library/Preferences/com.ejemplo.plist", "otros")
        try self.pon("Library/Preferences/de-ahora.plist", "sobra")
        #expect(try self.restaura(self.disco(mover: { de, a in
            if de.lastPathComponent == "Preferences" || a.lastPathComponent == "Preferences" { throw CocoaError(.fileWriteNoPermission) }
            try FileManager.default.moveItem(at: de, to: a)
        })).isEmpty)
        #expect(self.lee("Library/Preferences/com.ejemplo.plist") == "ajustes" && self.lee("Library/Preferences/de-ahora.plist") == nil)
    }
    
    @Test func siAlgoNoVuelveTodoQuedaComoEstaba() throws
    {
        try self.llenar()
        try self.respalda()
        for x in ["Documents/notas.txt", "Library/Preferences/com.ejemplo.plist", "Documents/base.sqlite", "Documents/base.sqlite-wal"] { try self.pon(x, "de ahora") }
        try FileManager.default.removeItem(at: self.datos.appendingPathComponent("Documents/.oculto"))
        let losRespaldos = { self.foto(self.respaldos).filter { $0.key != ".lineas.json" } }
        let (antes, bueno) = (self.foto(self.datos), losRespaldos())
        // falla al copiar, o falla al ponerlo en su sitio
        let cerrados = [self.disco(copiar: { de, a in
            if de.lastPathComponent == "com.ejemplo.plist" { throw CocoaError(.fileWriteNoPermission) }
            try FileManager.default.copyItem(at: de, to: a)
        }), self.disco(mover: { de, a in
            if a.lastPathComponent == "notas.txt", de.path.contains("/nuevo/") { throw CocoaError(.fileWriteNoPermission) }
            try FileManager.default.moveItem(at: de, to: a)
        })]
        for x in cerrados
        {
            #expect(self.motivo { try self.restaura(x) } == .noVolvio)
            #expect(self.foto(self.datos) == antes && losRespaldos() == bueno)
        }
        #expect(self.motivo { try self.restaura(self.disco(libre: 1 << 20)) } == .sinEspacio)
        #expect(self.foto(self.datos) == antes)
    }
    
    /// Los de antes de los manifiestos son la única copia de lo que tenía esa app: tienen que seguir sirviendo.
    @Test func unRespaldoViejoSinListaTambienVuelve() throws
    {
        try self.llenar()
        let antes = self.foto(self.datos)
        try self.respalda()
        try FileManager.default.removeItem(at: self.suyo.appendingPathComponent(Respaldo.archivoDelManifiesto))
        try self.vaciar()
        let vuelta = try Respaldo.restaurar(self.encargo())
        #expect(vuelta.omitidos.isEmpty && self.foto(self.datos) == antes)
        // no se sabe si estaba entero: ni basta para quitar una app, ni se borra solo después de restaurarlo
        #expect(!vuelta.entera && self.motivo { try self.confirma() } == .sinConfirmar)
    }
    
    // MARK: Confirmar
    
    @Test func siAleStoreNoLoConfirmaVuelveElAnterior() throws
    {
        try self.llenar()
        try self.respalda()
        try self.confirma()
        let primero = self.foto(self.suyo)
        try self.pon("Documents/notas.txt", "segundo")
        try self.respalda("dos")
        #expect(Respaldo.existe(self.respaldos.appendingPathComponent(".anterior." + self.app)))
        // algo lo estropea antes de que AleStore lo mire
        try self.pon("App/Documents/notas.txt", "roto", en: self.suyo)
        #expect(self.motivo { try self.confirma("dos") } == .danado)
        #expect(self.foto(self.suyo) == primero && !Respaldo.existe(self.respaldos.appendingPathComponent(".anterior." + self.app)))
        
        // o le falta la carpeta de un grupo de la app: el ayudante no llevaba ese grupo en su firma
        try self.respalda("tres")
        #expect(self.motivo { try self.confirma("tres", grupos: ["group.com.ejemplo", "group.com.ejemplo.otro"]) } == .incompleto && self.foto(self.suyo) == primero)
        
        try self.respalda("cuatro")
        #expect(try self.confirma("cuatro").completo)
        #expect(!Respaldo.existe(self.respaldos.appendingPathComponent(".anterior." + self.app)) && self.lee("\(self.app)/App/Documents/notas.txt", en: self.respaldos) == "segundo")
    }
    
    /// Al quitar el respaldo de una app no queda nada suyo: ni un intento cortado, ni el anterior, ni las marcas. Los de otra con un nombre parecido, sí.
    @Test func quitarNoDejaRestos() throws
    {
        try self.llenar()
        try self.respalda()
        let otra = self.app + "2"
        for x in [".en-curso/\(self.app)~1/App/a", ".anterior.\(self.app)/App/a", "\(self.app).bak/App/a", ".en-curso/\(otra)~1/App/a", "\(otra)/App/a"] { try self.pon(x, "x", en: self.respaldos) }
        try Respaldo.marcarSinDevolver(self.respaldos, app: self.app)
        Respaldo.dejar(.init(pedido: "x"), self.respaldos, app: self.app)
        let hay = Respaldo.porApp(en: self.respaldos)
        #expect(Set(hay.keys) == [self.app, otra] && hay[self.app]?.count == 6 && hay[otra]?.count == 2)
        try Respaldo.quitar(self.respaldos, app: self.app)
        // el que la persona tenía antes de importar otro es de ella: hace falta pedirlo
        #expect(Respaldo.porApp(en: self.respaldos)[self.app]?.map(\.lastPathComponent) == [self.app + ".bak"])
        try Respaldo.quitar(self.respaldos, app: self.app, tambienElDeAntes: true)
        #expect(Set(Respaldo.porApp(en: self.respaldos).keys) == [otra])
    }
    
    // MARK: Lo que sigue cambiando mientras se copia
    
    /// La base se copió, y luego otra app con el mismo grupo escribió en ella: su diario es de otro momento. Las dos partes tienen que ser del mismo.
    @Test func laBaseYSuDiarioSonDelMismoMomento() throws
    {
        try self.llenar()
        try self.pon("base.sqlite", "uno", en: self.grupo)
        try self.pon("base.sqlite-wal", "uno", en: self.grupo)
        final class Veces: @unchecked Sendable { var n = 0 }
        let (v, base, diario) = (Veces(), self.grupo.appendingPathComponent("base.sqlite"), self.grupo.appendingPathComponent("base.sqlite-wal"))
        let disco = self.disco(copiar: { de, a in
            try FileManager.default.copyItem(at: de, to: a)
            // justo después de copiar la base y antes de copiar su diario
            if de == base, v.n == 0
            {
                v.n = 1
                for x in [base, diario] { try Data("dos, y más largo".utf8).write(to: x) }
            }
        })
        #expect(try self.respalda(disco).completo)
        #expect(self.lee("group.com.ejemplo/base.sqlite", en: self.suyo) == "dos, y más largo" && self.lee("group.com.ejemplo/base.sqlite-wal", en: self.suyo) == "dos, y más largo")
        // uno nuevo que aparece mientras tanto también entra, y uno que se va no queda
        v.n = 0
        let (nuevo, viejo) = (self.grupo.appendingPathComponent("nuevo"), self.grupo.appendingPathComponent("numero"))
        let m = try self.respalda(self.disco(copiar: { de, a in
            try FileManager.default.copyItem(at: de, to: a)
            if de.lastPathComponent == "notas.txt", v.n == 0 { v.n = 1; try Data("x".utf8).write(to: nuevo); try FileManager.default.removeItem(at: viejo) }
        }))
        #expect(m.completo && m.fichas.contains { $0.ruta == "group.com.ejemplo/nuevo" } && !m.fichas.contains { $0.ruta == "group.com.ejemplo/numero" })
        try Respaldo.comprobar(self.suyo, app: self.app)
    }
    
    // MARK: Grupos que la app ya no tiene
    
    /// Con otra cuenta, la app perdió un grupo. Lo que compartía ahí solo está en el respaldo: el siguiente se lo lleva.
    @Test func loDeUnGrupoPerdidoPasaAlSiguiente() throws
    {
        try self.llenar()
        try self.respalda()
        var sin = self.encargo("dos")
        sin.raices.removeAll { $0.ruta == "group.com.ejemplo" }
        let m = try Respaldo.respaldar(sin)
        #expect(m.heredadas == ["group.com.ejemplo"] && self.lee("group.com.ejemplo/numero", en: self.suyo) == "7")
        try Respaldo.comprobar(self.suyo, app: self.app)
        // al restaurar no tiene a dónde volver: se dice, y el respaldo no se da por devuelto
        let v = try Respaldo.restaurar(sin)
        #expect(v.sinSitio == ["group.com.ejemplo"] && !v.entera)
        // si el grupo vuelve con otro final, es el mismo: se guarda lo de ahora y no dos veces
        var con = self.encargo("tres")
        con.raices[2].ruta = "group.com.ejemplo.ABCDE12345"
        try self.pon("numero", "8", en: self.grupo)
        #expect(try Respaldo.respaldar(con).heredadas == nil && self.lee("group.com.ejemplo.ABCDE12345/numero", en: self.suyo) == "8" && self.lee("group.com.ejemplo/numero", en: self.suyo) == nil)
        #expect(try Respaldo.restaurar(con).entera)
    }
    
    // MARK: Cuando deshacer tampoco se puede
    
    @Test func loQueNoSePudoDeshacerNoSePierde() throws
    {
        try self.llenar()
        try self.respalda()
        for x in ["Documents/notas.txt", "Documents/base.sqlite"] { try self.pon(x, "de ahora") }
        let ahora = self.foto(self.datos)
        // el disco deja de contestar a mitad: ni termina ni se puede deshacer
        final class Veces: @unchecked Sendable { var n = 0 }
        let v = Veces()
        #expect(throws: (any Error).self) { try self.restaura(self.disco(mover: { de, a in
            v.n += 1
            if v.n > 5 { throw CocoaError(.fileWriteUnknown) }
            try FileManager.default.moveItem(at: de, to: a)
        })) }
        #expect(Respaldo.existe(self.taller))
        // guardar ahora sería guardar la mezcla. Mientras no se pueda deshacer, ni respaldo ni restauración
        let bueno = self.foto(self.suyo)
        let terco = self.disco(mover: { de, a in
            if de.path.contains("/antes/") { throw CocoaError(.fileWriteUnknown) }
            try FileManager.default.moveItem(at: de, to: a)
        })
        #expect(self.motivo { try self.respalda("dos", terco) } == .noVolvio && self.motivo { try self.restaura(terco) } == .noVolvio)
        #expect(self.foto(self.suyo) == bueno && Respaldo.existe(self.taller))
        // en cuanto se puede, vuelve todo
        #expect(self.deshace().pendientes.isEmpty)
        #expect(self.foto(self.datos) == ahora && !Respaldo.existe(self.taller))
    }
    
    // MARK: Traer uno de fuera
    
    @Test func traerUnoDeFueraNoTocaElQueHayHastaSaberSiSirve() throws
    {
        try self.llenar()
        try self.respalda()
        let (hay, fuera) = (self.foto(self.suyo), self.sitio.appendingPathComponent("fuera"))
        // el mismo respaldo, de otro día, pasado por un Mac
        try self.pon("Documents/notas.txt", "de otro día")
        try self.respalda("dos")
        try FileManager.default.moveItem(at: self.suyo, to: fuera)
        try self.pon("Documents/notas.txt", "hola")
        try self.respalda()
        for x in [".DS_Store", "__MACOSX/a", "._App"] { try self.pon(x, "de un Mac", en: fuera) }
        
        // dañado, o sin la carpeta de la app: nada cambia
        let malo = self.sitio.appendingPathComponent("malo")
        try FileManager.default.copyItem(at: fuera, to: malo)
        try self.pon("App/Documents/notas.txt", "de otro diA", en: malo)
        #expect(self.motivo { try Respaldo.importar(malo, app: self.app, en: self.respaldos) } == .danado)
        try FileManager.default.removeItem(at: malo.appendingPathComponent("App"))
        #expect(self.motivo { try Respaldo.importar(malo, app: self.app, en: self.respaldos) } == .noHay)
        #expect(self.motivo { try Respaldo.importar(fuera, app: "com.otra.ABCDE12345", en: self.respaldos) } == .danado)
        #expect(self.foto(self.suyo).keys.sorted() == hay.keys.sorted() && self.lee("App/Documents/notas.txt", en: self.suyo) == "hola")
        #expect(self.enRespaldos == [".en-curso", self.app])
        
        // un ZIP no trae los enlaces. Lo oculto entra igual
        try FileManager.default.removeItem(at: fuera.appendingPathComponent("App/Documents/acceso"))
        #expect(try Respaldo.importar(fuera, app: self.app, en: self.respaldos))
        try Respaldo.comprobar(self.suyo, app: self.app)
        #expect(self.lee("App/Documents/notas.txt", en: self.suyo) == "de otro día" && self.lee("App/Documents/.oculto", en: self.suyo) == "también cuento")
        // el que había se puede recuperar, y volver a cambiarlos
        let bak = Respaldo.lugarDelDeAntes(self.respaldos, self.app)
        #expect(self.lee("App/Documents/notas.txt", en: bak) == "hola")
        for espera in ["hola", "de otro día"]
        {
            try Respaldo.intercambiar(self.respaldos, app: self.app)
            #expect(self.lee("App/Documents/notas.txt", en: self.suyo) == espera && Respaldo.existe(bak))
            try Respaldo.comprobar(self.suyo, app: self.app)
        }
        // de la misma app firmada con otra cuenta
        #expect(try Respaldo.importar(self.suyo, app: "com.ejemplo.d.QQQQQ77777", en: self.respaldos))
        try Respaldo.comprobar(Respaldo.lugar(self.respaldos, "com.ejemplo.d.QQQQQ77777"), app: "com.ejemplo.d.QQQQQ77777")
    }
    
    /// Si el disco falla en cualquier momento, el que había sigue siendo el que hay, y el de antes también.
    @Test func traerUnoAMediasNoDejaHuecos() throws
    {
        try self.llenar()
        try self.respalda()
        let fuera = self.sitio.appendingPathComponent("fuera")
        try FileManager.default.copyItem(at: self.suyo, to: fuera)
        try Respaldo.importar(fuera, app: self.app, en: self.respaldos)
        try self.pon("Documents/notas.txt", "nuevo")
        try self.respalda("dos")
        try self.confirma("dos")
        let antes = self.foto(self.respaldos)
        final class Veces: @unchecked Sendable { var n = 0 }
        for cual in 1 ... 3
        {
            let v = Veces()
            let disco = self.disco(mover: { de, a in
                v.n += 1
                if v.n == cual { throw CocoaError(.fileWriteUnknown) }
                try FileManager.default.moveItem(at: de, to: a)
            })
            #expect(throws: (any Error).self) { try Respaldo.importar(fuera, app: self.app, en: self.respaldos, disco: disco) }
            #expect(self.foto(self.respaldos) == antes, "importar, movimiento \(cual)")
            // el que pone AleStore, y el que pide la persona
            for pedido in [nil, Respaldo.lugarDelDeAntes(self.respaldos, self.app)]
            {
                v.n = 0
                #expect(throws: (any Error).self) { try Respaldo.intercambiar(self.respaldos, app: self.app, con: pedido, disco: disco) }
                #expect(self.foto(self.respaldos) == antes, "intercambiar, movimiento \(cual), \(pedido == nil ? "el primero" : "el elegido")")
            }
        }
    }
    
    /// Quita la lista del que hay: así los hacían las versiones de antes.
    private func envejecer(_ x: URL) throws { try FileManager.default.removeItem(at: x.appendingPathComponent(Respaldo.archivoDelManifiesto)) }
    
    /// Uno sin lista puede ser lo único que queda de los datos de una app que se reinstaló vacía. Al confirmar otro se guarda, y el que ya estuviera guardado también.
    @Test func unoSinListaNoSeBorraAlConfirmarOtro() throws
    {
        try self.llenar()
        let notas = { (x: URL) in self.lee("App/Documents/notas.txt", en: x) }
        let bak = Respaldo.lugarDelDeAntes(self.respaldos, self.app), segundo = self.respaldos.appendingPathComponent(self.app + ".bak.2")
        for (vez, confirmado) in [("uno", true), ("dos", false)]
        {
            try self.pon("Documents/notas.txt", "viejo \(vez)")
            try self.respalda(vez)
            try self.confirma(vez)
            try self.envejecer(self.suyo)
            try self.pon("Documents/notas.txt", "después de \(vez)")
            try self.respalda("nuevo")
            // también si AleStore se cierra antes de confirmarlo y se recoge después
            if confirmado { try self.confirma("nuevo") } else { Respaldo.recuperar(self.respaldos, app: self.app) }
            #expect(notas(self.suyo) == "después de \(vez)" && notas(vez == "uno" ? bak : segundo) == "viejo \(vez)", "\(vez)")
        }
        #expect(notas(bak) == "viejo uno")
        // los que traen lista se siguen yendo: el nuevo tiene lo suyo
        try self.respalda("tres")
        try self.confirma("tres")
        #expect(try FileManager.default.contentsOfDirectory(atPath: self.respaldos.path).filter { $0.contains(self.app) }.sorted() == [self.app, self.app + ".bak", self.app + ".bak.2"])
        #expect(Set(Respaldo.porApp(en: self.respaldos).keys) == [self.app])
        // cuando el primero se va, el segundo ocupa su sitio, que es el que se puede pedir
        try FileManager.default.removeItem(at: bak)
        Respaldo.recuperar(self.respaldos, app: self.app)
        #expect(notas(bak) == "viejo dos" && !Respaldo.existe(segundo))
        try Respaldo.marcarSinDevolver(self.respaldos, app: self.app)
        try FileManager.default.copyItem(at: bak, to: segundo)
        try Respaldo.quitar(self.respaldos, app: self.app, tambienElDeAntes: true)
        #expect(self.enRespaldos == [".en-curso"])
    }
    
    /// Importar borra el de antes. Si alguno de los dos que hay no se puede comprobar, no se sabe cuál es el bueno: lo dice la persona.
    @Test func importarNoBorraElDeAntesSinPreguntar() throws
    {
        try self.llenar()
        try self.respalda()
        let fuera = self.sitio.appendingPathComponent("fuera"), bak = Respaldo.lugarDelDeAntes(self.respaldos, self.app)
        try FileManager.default.copyItem(at: self.suyo, to: fuera)
        let viejo = self.sitio.appendingPathComponent("viejo")
        try FileManager.default.copyItem(at: fuera, to: viejo)
        try self.envejecer(viejo)
        
        // el primero no borra nada. El segundo se llevaría el único que se puede comprobar
        #expect(try !Respaldo.importar(viejo, app: self.app, en: self.respaldos))
        try Respaldo.comprobar(bak, app: self.app)
        let antes = self.foto(self.respaldos)
        for x in [viejo, fuera]
        {
            let e = #expect(throws: Respaldo.Falla.self) { try Respaldo.importar(x, app: self.app, en: self.respaldos) }
            #expect(e?.conTolera == true && self.foto(self.respaldos) == antes)
        }
        #expect(try Respaldo.importar(fuera, app: self.app, en: self.respaldos, reemplaza: true))
        #expect(throws: (any Error).self) { try Respaldo.comprobar(bak, app: self.app) }
        // el de antes sin lista tampoco se borra callado
        #expect(throws: Respaldo.Falla.self) { try Respaldo.importar(fuera, app: self.app, en: self.respaldos) }
        #expect(try Respaldo.importar(fuera, app: self.app, en: self.respaldos, reemplaza: true))
        // con los dos enteros no hay nada que preguntar
        #expect(try Respaldo.importar(fuera, app: self.app, en: self.respaldos))
    }
    
    @Test func elSelloDiceDeQuienEs() throws
    {
        try self.llenar()
        let m = try self.respalda()
        #expect(Respaldo.origen(m, sellos: [m.sello]) == .suyo && Respaldo.origen(m, sellos: ["otro"]) == .deFuera && Respaldo.origen(m, sellos: []) == .deFuera)
        // de antes de guardar la lista, o el sello
        #expect(Respaldo.origen(m, sellos: nil) == .viejo && Respaldo.origen(nil, sellos: [m.sello]) == .viejo && Respaldo.origen(nil, sellos: nil) == .viejo)
    }
    
    /// Una carpeta que AleStore conoce y que ya no trae su lista no es de una versión de antes: alguien se la quitó.
    @Test func quitarLaListaNoLoConvierteEnUnoDeAntes() throws
    {
        try self.llenar()
        try self.respalda()
        let seña = try #require(Respaldo.seña(self.suyo))
        try FileManager.default.removeItem(at: self.suyo.appendingPathComponent(Respaldo.archivoDelManifiesto))
        #expect(Respaldo.origen(nil, sellos: ["x", seña], carpeta: self.suyo) == .deFuera && Respaldo.origen(nil, sellos: ["x"], carpeta: self.suyo) == .viejo && Respaldo.origen(nil, sellos: nil, carpeta: self.suyo) == .viejo)
        // se la reconoce aunque cambie de sitio
        let bak = Respaldo.lugarDelDeAntes(self.respaldos, self.app)
        try FileManager.default.moveItem(at: self.suyo, to: bak)
        #expect(Respaldo.seña(bak) == seña)
    }
    
    // MARK: Lo que encontró la segunda revisión
    
    /// Al quitar un emoji de un título queda delante un signo que se pega a la letra anterior, y a una barra también. Partidas por letras, esas rutas no se
    /// reconocían: el archivo no entraba, el respaldo decía estar entero y la app se quitaba.
    @Test func losNombresQueEmpiezanPorUnSignoPegadoTambienEntran() throws
    {
        try self.llenar()
        for (signo, nombre) in [("\u{FE0F}", "fe0f"), ("\u{301}", "0301"), ("\u{200D}", "200d")]
        {
            try self.pon("Documents/\(signo) Mi lista \(nombre).txt", nombre)
            try self.pon("Documents/\(signo)carpeta \(nombre)/\(signo)dentro.txt", nombre)
            try self.pon("Library/\(signo)\(nombre)", nombre)
            try self.pon("\(signo)del grupo \(nombre)", nombre, en: self.grupo)
        }
        try FileManager.default.createSymbolicLink(atPath: self.datos.appendingPathComponent("Documents/\u{FE0F}acceso").path, withDestinationPath: "\u{FE0F}carpeta fe0f/\u{FE0F}dentro.txt")
        let (antes, delGrupo) = (self.foto(self.datos), self.foto(self.grupo))
        let m = try self.respalda()
        try self.confirma()
        #expect(m.omitidos.isEmpty && m.fichas.filter { $0.ruta.utf8.contains(0xb8) || $0.ruta.unicodeScalars.contains("\u{301}") || $0.ruta.unicodeScalars.contains("\u{200D}") }.count == 16, "\(m.fichas.map(\.ruta))")
        try self.vaciar()
        try FileManager.default.removeItem(at: self.grupo)
        try FileManager.default.createDirectory(at: self.grupo, withIntermediateDirectories: true)
        #expect(try Respaldo.restaurar(self.encargo()).entera && self.foto(self.datos) == antes)
        #expect(self.foto(self.grupo).filter { !$0.key.hasPrefix(".com.apple") } == delGrupo.filter { !$0.key.hasPrefix(".com.apple") })
        // y una barra con un signo pegado sigue siendo una barra para quien quiera salirse
        #expect(!Respaldo.seQueda("/\u{FE0F}etc/passwd", desde: "App/Documents/x", raiz: "App/Documents") && !Respaldo.seQueda("a/\u{301}/../../../x", desde: "App/Documents/x", raiz: "App/Documents") && !Respaldo.segura("App/\u{FE0F}/../.."))
    }
    
    /// El respaldo anterior trae lo de un grupo que la app perdió, y a esa carpeta le pasó algo. Con un resumen nuevo parecería entera: se dice qué falta, y el
    /// anterior se guarda. Lo que ya se sabía no se guarda otra vez en cada respaldo.
    @Test func loHeredadoSeComparaConSuLista() throws
    {
        try self.llenar()
        for x in ["cambiado.txt", "borrado.txt"] { try self.pon(x, "del grupo", en: self.grupo) }
        try self.respalda()
        try self.confirma()
        try self.pon("group.com.ejemplo/cambiado.txt", "de otro ", en: self.suyo)
        try FileManager.default.removeItem(at: self.suyo.appendingPathComponent("group.com.ejemplo/borrado.txt"))
        for vez in ["dos", "tres"]
        {
            var sin = self.encargo(vez)
            sin.raices.removeAll { $0.ruta == "group.com.ejemplo" }
            sin.disco.espera = {}
            let m = try Respaldo.respaldar(sin)
            #expect(m.completo && m.omitidos.map(\.ruta) == ["group.com.ejemplo/borrado.txt", "group.com.ejemplo/cambiado.txt"] && m.fichas.contains { $0.ruta == "group.com.ejemplo/numero" }, "\(vez): \(m.omitidos)")
            try self.confirma(vez, grupos: [])
            #expect(self.enRespaldos == [".a-medias." + self.app, ".en-curso", self.app, self.app + ".bak"], "\(vez)")
        }
        // y si no se deja leer, no se hace otro: sería el que lo borra
        let bueno = self.foto(self.suyo), tubo = self.suyo.appendingPathComponent("group.com.ejemplo/tubo")
        try #require(mkfifo(tubo.path, 0o644) == 0)
        var sin = self.encargo("cuatro")
        sin.raices.removeAll { $0.ruta == "group.com.ejemplo" }
        #expect(self.motivo { _ = try Respaldo.respaldar(sin) } == .incompleto)
        try FileManager.default.removeItem(at: tubo)
        #expect(self.foto(self.suyo) == bueno)
    }
    
    /// Algo no volvió a la app, y la persona siguió sin ello porque el respaldo se conserva. Tiene que ser verdad también después del siguiente.
    @Test func elQueNoVolvioEnteroSeGuardaAlHacerOtro() throws
    {
        try self.llenar()
        try self.respalda()
        try self.confirma()
        try Respaldo.marcarSinDevolver(self.respaldos, app: self.app)
        Respaldo.apuntarVuelta(self.respaldos, app: self.app, entera: false)
        #expect(!Respaldo.sinDevolver(self.respaldos, app: self.app) && Set(Respaldo.porApp(en: self.respaldos).keys) == [self.app])
        try FileManager.default.removeItem(at: self.datos.appendingPathComponent("Documents/notas.txt"))
        let bak = Respaldo.lugarDelDeAntes(self.respaldos, self.app)
        for vez in ["dos", "tres"]
        {
            try self.respalda(vez)
            try self.confirma(vez)
            #expect(self.lee("App/Documents/notas.txt", en: bak) == "hola" && self.lee("App/Documents/notas.txt", en: self.suyo) == nil, "\(vez)")
        }
        let (lista, curso) = (".a-medias." + self.app, ".en-curso")
        #expect(self.enRespaldos == [lista, curso, self.app, self.app + ".bak"])
        // el de ahora volvió entero: se va al hacer el siguiente, y el que sigue teniendo lo que falta, no
        for entera in [false, true] { Respaldo.apuntarVuelta(self.respaldos, app: self.app, entera: entera) }
        try self.respalda("cuatro")
        try self.confirma("cuatro")
        #expect(self.enRespaldos == [lista, curso, self.app, self.app + ".bak"] && self.lee("App/Documents/notas.txt", en: bak) == "hola")
        // cuando ya no está, no queda nada apuntado
        try FileManager.default.removeItem(at: bak)
        Respaldo.apuntarVuelta(self.respaldos, app: self.app, entera: true)
        #expect(self.enRespaldos == [curso, self.app])
    }
    
    /// Un apagón a mitad de borrar el respaldo anterior. Lo que queda no trae su lista y le faltan archivos: no se puede ofrecer como uno de antes.
    @Test func unApagonAMitadDeUnBorradoNoDejaUnoAMedias() throws
    {
        try self.llenar()
        let aMitad = self.disco(borrar: { x in
            try FileManager.default.removeItem(at: x.appendingPathComponent(Respaldo.archivoDelManifiesto))
            try FileManager.default.removeItem(at: x.appendingPathComponent("App/Documents/notas.txt"))
            throw CocoaError(.fileWriteUnknown)
        })
        try self.respalda()
        try self.confirma()
        try self.respalda("dos")
        _ = try Respaldo.confirmar(self.respaldos, app: self.app, pedido: "dos", grupos: [], disco: aMitad)
        Respaldo.recuperar(self.respaldos, app: self.app)
        #expect(try self.enRespaldos == [".en-curso", self.app] && FileManager.default.contentsOfDirectory(atPath: self.respaldos.appendingPathComponent(".en-curso").path).isEmpty)
        #expect(throws: (any Error).self) { try Respaldo.quitar(self.respaldos, app: self.app, disco: aMitad) }
        #expect(!Respaldo.hay(self.respaldos, app: self.app))
        Respaldo.recuperar(self.respaldos, app: self.app)
        #expect(!Respaldo.hay(self.respaldos, app: self.app) && Respaldo.porApp(en: self.respaldos).isEmpty)
    }
    
    /// Una restauración que se cortó, y la app que vuelve y se usa tres semanas. Deshacerla entonces pondría lo viejo encima de lo nuevo, y el respaldo lo guardaría.
    @Test func unaRestauracionCortadaNoSeDeshaceEncimaDeLoNuevo() throws
    {
        for termina in ["respaldar", "restaurar"]
        {
            try self.vaciar()
            try self.llenar()
            try self.respalda()
            try self.confirma()
            for x in ["Documents/notas.txt", "Documents/base.sqlite"] { try self.pon(x, "antes de restaurar") }
            final class Veces: @unchecked Sendable { var n = 0 }
            let v = Veces()
            #expect(throws: (any Error).self) { try self.restaura(self.disco(mover: { de, a in
                v.n += 1
                if v.n > 5 { throw CocoaError(.fileWriteUnknown) }
                try FileManager.default.moveItem(at: de, to: a)
            })) }
            #expect(Respaldo.existe(self.taller))
            let notas = self.datos.appendingPathComponent("Documents/notas.txt")
            try self.pon("Documents/notas.txt", "tres semanas de trabajo")
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: 3600)], ofItemAtPath: notas.path)
            if termina == "restaurar"
            {
                // restaurar lo cambia todo, y de eso ya se avisó. Si falla, todo se queda como estaba hoy
                let hoy = self.foto(self.datos).filter { !$0.key.contains(".alestore") }
                #expect(throws: (any Error).self) { try self.restaura(self.disco(mover: { de, a in
                    if a.path.contains("/antes/") || de.path.contains("/nuevo/") { throw CocoaError(.fileWriteUnknown) }
                    try FileManager.default.moveItem(at: de, to: a)
                })) }
                #expect(self.lee("Documents/notas.txt") == "tres semanas de trabajo" && self.foto(self.datos).filter { !$0.key.contains(".alestore") } == hoy)
                // lo que queda es parte de un día y parte de otro: el siguiente respaldo no lo guarda callado en lugar del bueno, aunque restaurar falle antes de empezar
                let bueno = self.foto(self.suyo)
                for _ in 1 ... 2
                {
                    let e = #expect(throws: Respaldo.Falla.self) { try self.respalda("dos") }
                    #expect(e?.motivo == .noVolvio && e?.conTolera == true && self.foto(self.suyo) == bueno)
                    #expect(self.motivo { try self.restaura(self.disco(libre: 1)) } == .sinEspacio)
                }
                try self.restaura()
                #expect(self.lee("Documents/notas.txt") == "hola" && !Respaldo.existe(self.taller))
                try self.respalda("dos")
                continue
            }
            let bueno = self.foto(self.suyo)
            let e = #expect(throws: Respaldo.Falla.self) { try self.respalda("dos") }
            #expect(e?.motivo == .noVolvio && e?.conTolera == true && e?.omitidos.isEmpty == false && self.lee("Documents/notas.txt") == "tres semanas de trabajo" && self.foto(self.suyo) == bueno)
            #expect(self.motivo { try self.respalda("dos", tolera: true) } == .noVolvio, "aceptar que falten archivos es otra cosa")
            var hoy = self.encargo("dos")
            hoy.comoHoy = true
            _ = try Respaldo.respaldar(hoy)
            #expect(self.lee("App/Documents/notas.txt", en: self.suyo) == "tres semanas de trabajo" && self.lee("Documents/notas.txt") == "tres semanas de trabajo" && !Respaldo.existe(self.taller))
            // el que se estaba devolviendo aquel día no se pierde
            try self.confirma("dos")
            #expect(self.lee("App/Documents/notas.txt", en: Respaldo.lugarDelDeAntes(self.respaldos, self.app)) == "hola")
        }
    }
    
    /// Un disco que se apaga justo antes de su paso número `en`, contando lo que mueve, borra y escribe.
    private final class Apagon: @unchecked Sendable
    {
        private var quedan: Int
        private(set) var muerto = false
        init(en: Int) { self.quedan = en }
        private func paso() throws
        {
            self.quedan -= 1
            if self.quedan < 0 { self.muerto = true }
            if self.muerto { throw CocoaError(.fileWriteUnknown) }
        }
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
    
    /// Se apaga en cualquier paso de una restauración, y otra vez en cualquier paso de deshacerla. Los datos de la app quedan como al principio, y los del grupo también.
    /// Si entre medias escribió ahí otra app, el grupo se queda entero como ella lo dejó: ni un archivo de un día con otro de otro. Lo que el respaldo no tiene no se
    /// mueve en ningún momento.
    @Test func dosApagonesNoDejanNadaAtascado() throws
    {
        for otraEscribe in [false, true]
        {
            var (casos, preguntas) = (0, 0)
            restaurando: for uno in 0 ... 200
            {
                for dos in 0 ... 200
                {
                    for x in [self.respaldos, self.grupo] { try? FileManager.default.removeItem(at: x); try FileManager.default.createDirectory(at: x, withIntermediateDirectories: true) }
                    try self.vaciar()
                    for (r, que) in [("Documents/notas.txt", "hola"), ("Documents/libros/a.txt", "a"), ("Documents/libros/cerrado", "solo está aquí"), ("Library/Preferences/p.plist", "ajustes")] { try self.pon(r, que) }
                    for (r, que) in [("datos/hoy.txt", "viejo"), ("datos/base.sqlite", "tablas del día 1"), ("datos/base.sqlite-wal", "diario del día 1")] { try self.pon(r, que, en: self.grupo) }
                    try self.respalda(tolera: true, self.disco(copiar: { de, a in
                        if de.lastPathComponent == "cerrado" { throw CocoaError(.fileReadNoPermission) }
                        try FileManager.default.copyItem(at: de, to: a)
                    }))
                    try self.pon("Documents/notas.txt", "de hoy")
                    for (r, que) in [("datos/hoy.txt", "trabajo de hoy"), ("datos/otro.txt", "creado hoy"), ("datos/base.sqlite", "tablas de hoy"), ("datos/base.sqlite-wal", "diario de hoy")] { try self.pon(r, que, en: self.grupo) }
                    let (ahora, compartido) = (self.foto(self.datos), self.foto(self.grupo))
                    
                    let primero = Apagon(en: uno)
                    let volvio = (try? self.restaura(primero.disco)) != nil
                    guard primero.muerto else { break restaurando }
                    #expect(self.lee("Documents/libros/cerrado") == "solo está aquí", "\(uno)")
                    // con su diario puesto, una base cambia en el diario y no en el archivo principal
                    if otraEscribe { try self.pon("datos/base.sqlite-wal", "lo que escribió la otra app", en: self.grupo) }
                    let conLoSuyo = self.foto(self.grupo)
                    let segundo = Apagon(en: dos)
                    self.deshace(segundo.disco)
                    let sale = self.deshace()
                    #expect(sale.pendientes.isEmpty && self.lee("Documents/libros/cerrado") == "solo está aquí", "\(uno), \(dos)")
                    if volvio { #expect(self.lee("Documents/notas.txt") == "hola" && !Respaldo.existe(self.taller), "\(uno), \(dos)") }
                    else { #expect(self.foto(self.datos).filter { !$0.key.contains(".alestore") } == ahora, "\(uno), \(dos)") }
                    if otraEscribe { #expect(self.foto(self.grupo) == conLoSuyo, "\(uno), \(dos)") } else if !volvio { #expect(self.foto(self.grupo) == compartido, "\(uno), \(dos)") }
                    // solo se pregunta si al grupo ya se le había cambiado algo
                    #expect(sale.despues.isEmpty != Respaldo.existe(self.taller) && (sale.despues.isEmpty || sale.despues.map(\.ruta) == ["group.com.ejemplo/datos/base.sqlite-wal"]), "\(uno), \(dos): \(sale.despues)")
                    if !sale.despues.isEmpty { preguntas += 1 }
                    casos += 1
                    if !segundo.muerto { break }
                }
            }
            #expect(casos > 40 && (preguntas > 0) == otraEscribe, "\(casos), \(preguntas)")
        }
    }
    
    /// La app volvió y se usó con una restauración cortada, y la siguiente también se corta, en cualquier paso. Queda lo que había al empezar la segunda, y lo que se
    /// apartó en la primera sigue guardado hasta que la persona diga.
    @Test func otraEncimaNoTiraLoDeHoy() throws
    {
        var casos = 0
        for paso in 0 ... 200
        {
            for x in [self.respaldos, self.grupo] { try? FileManager.default.removeItem(at: x); try FileManager.default.createDirectory(at: x, withIntermediateDirectories: true) }
            try self.vaciar()
            try self.llenar()
            try self.respalda()
            try self.confirma()
            try self.pon("Documents/notas.txt", "antes de restaurar")
            let primero = Apagon(en: 9)
            _ = try? self.restaura(primero.disco)
            try #require(primero.muerto && Respaldo.existe(self.taller))
            // lo que escribe: algo que ya estaba, a veces sin que cambie de tamaño, o solo algo nuevo, con su fecha de antes
            if paso % 2 == 0 { try self.pon("Documents/base.sqlite", paso % 4 == 0 ? "TABLA" : "y su base") }
            else
            {
                try self.pon("Documents/nuevo.txt", "recién hecho")
                try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -86400)], ofItemAtPath: self.datos.appendingPathComponent("Documents/nuevo.txt").path)
            }
            let sinTaller = { self.foto(self.datos).filter { !$0.key.contains(".alestore") } }, hoy = sinTaller()
            
            let segundo = Apagon(en: paso)
            _ = try? self.restaura(segundo.disco)
            if !segundo.muerto
            {
                #expect(self.lee("Documents/notas.txt") == "hola" && !Respaldo.existe(self.taller))
                break
            }
            let sale = self.deshace()
            #expect(sale.pendientes.isEmpty, "\(paso)")
            // se apagó cuando ya había terminado y solo quedaba recoger
            if sale.despues.isEmpty { #expect(self.lee("Documents/notas.txt") == "hola" && !Respaldo.existe(self.taller), "\(paso)"); continue }
            #expect(sinTaller() == hoy, "\(paso)")
            #expect(self.motivo { try self.respalda("dos") } == .noVolvio, "\(paso)")
            var acepta = self.encargo("dos")
            acepta.comoHoy = true
            _ = try Respaldo.respaldar(acepta)
            #expect(sinTaller() == hoy && !Respaldo.existe(self.taller) && self.lee(paso % 2 == 0 ? "App/Documents/base.sqlite" : "App/Documents/nuevo.txt", en: self.suyo) != nil, "\(paso)")
            casos += 1
        }
        #expect(casos > 10, "\(casos)")
    }
    
    /// iOS no deja mover una carpeta, y se cambia lo de dentro. Lo que el respaldo no pudo guardar vuelve igual de la que sí se movió.
    @Test func loRescatadoSaleDeLaCarpetaQueSiSeMovio() throws
    {
        try self.llenar()
        try self.pon("Library/Fija/sub/a.txt", "a")
        try self.pon("Library/Fija/sub/cerrado", "solo está aquí")
        try self.respalda(tolera: true, self.disco(copiar: { de, a in
            if de.lastPathComponent == "cerrado" { throw CocoaError(.fileReadNoPermission) }
            try FileManager.default.copyItem(at: de, to: a)
        }))
        try self.pon("Library/Fija/sub/a.txt", "de hoy")
        try self.restaura(self.disco(mover: { de, a in
            if de.lastPathComponent == "Fija" || a.lastPathComponent == "Fija" { throw CocoaError(.fileWriteNoPermission) }
            try FileManager.default.moveItem(at: de, to: a)
        }))
        #expect(self.lee("Library/Fija/sub/a.txt") == "a" && self.lee("Library/Fija/sub/cerrado") == "solo está aquí" && !Respaldo.existe(self.taller))
    }
    
    /// Con la marca, el que hay es lo único que queda de los datos. Se importa otro, y otro más: el primero no se borra.
    @Test func importarNoBorraElUnicoQueTieneLosDatos() throws
    {
        try self.llenar()
        try self.respalda()
        let fuera = self.sitio.appendingPathComponent("fuera")
        try FileManager.default.copyItem(at: self.suyo, to: fuera)
        try self.pon("Documents/notas.txt", "los únicos datos")
        try self.respalda("dos")
        try self.confirma("dos")
        try Respaldo.marcarSinDevolver(self.respaldos, app: self.app)
        for _ in 1 ... 3
        {
            try Respaldo.importar(fuera, app: self.app, en: self.respaldos)
            let deAntes = Respaldo.deAntes(self.respaldos, app: self.app)
            // se guarda ese, y no uno más por cada vez que se importa
            #expect(deAntes.contains { self.lee("App/Documents/notas.txt", en: $0.sitio) == "los únicos datos" } && deAntes.count <= 2, "\(deAntes.count)")
        }
    }
    
    /// La 0.1.7 se saltaba lo oculto sin decirlo. Al restaurar uno suyo, lo oculto de la app no sobra: ese respaldo no sabe nada de ello.
    @Test func unoViejoNoQuitaLoOcultoQueNuncaGuardo() throws
    {
        try self.llenar()
        try self.respalda()
        try self.envejecer(self.suyo)
        for x in [".oculto", ".config"] { try FileManager.default.removeItem(at: self.suyo.appendingPathComponent("App/Documents/" + x)) }
        try self.pon("App/Documents/libros/uno", "del respaldo", en: self.suyo)
        try self.pon("Documents/libros/uno", "de hoy")
        try self.pon("Documents/libros/.indice", "índice de hoy")
        try self.pon("Documents/de hoy.txt", "creado después")
        let omitidos = try self.restaura()
        #expect(self.lee("Documents/.oculto") == "también cuento" && self.lee("Documents/.config/clave ñandú 100%.json") == "{}" && self.lee("Documents/libros/.indice") == "índice de hoy")
        #expect(self.lee("Documents/libros/uno") == "del respaldo" && self.lee("Documents/de hoy.txt") == nil)
        #expect(Set(omitidos.map(\.ruta)).isSuperset(of: ["App/Documents/.oculto", "App/Documents/libros/.indice"]) && !omitidos.contains(where: \.necesario), "\(omitidos)")
    }
    
    /// Lo que el respaldo no tiene solo está en la app: un archivo que no se dejó leer, y lo oculto de una carpeta nueva con uno de la 0.1.7, que no lo guardaba. Se
    /// apaga en cada paso, la app escribe, y se restaura otra vez. Nunca se mueve de su sitio, así que no hay de dónde perderlo.
    @Test func loQueElRespaldoNoTieneNiSeMueve() throws
    {
        for sinLista in [false, true]
        {
            var casos = 0
            for paso in 0 ... 200
            {
                try? FileManager.default.removeItem(at: self.respaldos)
                try FileManager.default.createDirectory(at: self.respaldos, withIntermediateDirectories: true)
                try self.vaciar()
                try self.llenar()
                try self.pon("Documents/libros/a.txt", "a")
                try self.pon("Documents/libros/cerrado", "solo está aquí")
                try self.respalda(tolera: true, self.disco(copiar: { de, a in
                    if de.lastPathComponent == "cerrado" { throw CocoaError(.fileReadNoPermission) }
                    try FileManager.default.copyItem(at: de, to: a)
                }))
                if sinLista { try self.envejecer(self.suyo) }
                let suya = sinLista ? "Documents/juegos/nueva/.partida" : "Documents/libros/cerrado"
                try self.pon("Documents/juegos/nueva/.partida", "nivel 9")
                try self.pon("Documents/juegos/nueva/a la vista.txt", "sobra")
                try self.pon("Documents/libros/a.txt", "de hoy")
                let (unico, v) = (self.lee(suya), Apagon(en: paso))
                _ = try? self.restaura(v.disco)
                #expect(self.lee(suya) == unico, "\(paso), sin lista: \(sinLista)")
                if !v.muerto { break }
                // otra cosa cambia, y la siguiente va encima
                try self.pon("Documents/otra.txt", "después del corte")
                try self.restaura()
                #expect(self.lee(suya) == unico && self.lee("Documents/libros/a.txt") == "a" && self.lee("Documents/otra.txt") == nil && !Respaldo.existe(self.taller), "\(paso), sin lista: \(sinLista)")
                #expect(self.lee("Documents/juegos/nueva/a la vista.txt") == nil, "\(paso), sin lista: \(sinLista)")
                casos += 1
            }
            #expect(casos > 10, "\(casos)")
        }
    }
    
    /// Se acepta que falte algo, y un archivo del respaldo no se deja poner ni deja volver al de hoy. El de hoy solo está en lo apartado: no se da por terminado.
    @Test func elDeHoyNoSeQuedaEnLoApartado() throws
    {
        try self.llenar()
        try self.respalda()
        try self.pon("Documents/notas.txt", "de hoy")
        let ahora = self.foto(self.datos)
        #expect(throws: (any Error).self) { try self.restaura(tolera: true, self.disco(mover: { de, a in
            if a.lastPathComponent == "notas.txt" { throw CocoaError(.fileWriteUnknown) }
            try FileManager.default.moveItem(at: de, to: a)
        })) }
        #expect(self.deshace().pendientes.isEmpty && self.foto(self.datos) == ahora && !Respaldo.existe(self.taller))
    }
    
    /// Dos restauraciones cortadas, y la segunda no se deja deshacer entera. La primera no se toca: deshacerla antes revolvería las dos.
    @Test func lasCortadasSeDeshacenEnOrden() throws
    {
        try self.llenar()
        try self.respalda()
        for (r, que) in [("Documents/notas.txt", "al empezar"), ("Documents/base.sqlite", "al empezar")] { try self.pon(r, que) }
        let primera = Apagon(en: 16)
        _ = try? self.restaura(primera.disco)
        try self.pon("Documents/notas.txt", "entre las dos")
        let hoy = self.foto(self.datos).filter { !$0.key.contains(".alestore") }, segunda = Apagon(en: 16)
        _ = try? self.restaura(segunda.disco)
        try #require(primera.muerto && segunda.muerto && Respaldo.existe(self.taller.appendingPathComponent("2/plan.json")))
        let terco = self.deshace(self.disco(mover: { de, a in
            if de.path.contains("/2/antes/"), a.lastPathComponent == "notas.txt" { throw CocoaError(.fileWriteUnknown) }
            try FileManager.default.moveItem(at: de, to: a)
        }))
        #expect(!terco.pendientes.isEmpty && Respaldo.existe(self.taller.appendingPathComponent("1/plan.json")))
        // en cuanto se deja, queda lo que había entre las dos, y se pregunta por eso
        let sale = self.deshace()
        #expect(sale.pendientes.isEmpty && sale.despues.map(\.ruta) == ["App/Documents/notas.txt"] && self.foto(self.datos).filter { !$0.key.contains(".alestore") } == hoy, "\(sale)")
    }
    
    private struct Azar: RandomNumberGenerator
    {
        var x: UInt64
        mutating func next() -> UInt64 { self.x = self.x &* 6364136223846793005 &+ 1442695040888963407; return self.x ^ (self.x >> 29) }
    }
    
    /// Historias al azar: restauraciones que se cortan en cualquier paso, la app o otra de su grupo que escriben entre medias, y vueltas atrás que también se cortan. Al
    /// terminar cada una, los datos de la app y los del grupo están como los dejó quien escribió el último, o como el respaldo si la restauración terminó. En una de
    /// cada tres AleStore sabe que el grupo es también de otra app: ahí nunca cambia nada.
    /// HISTORIAS=3000 SEMILLA=7 corre otras, y más.
    @Test func cualquierHistoriaTerminaSinMezclas() throws
    {
        let deFuera = { (x: String) in ProcessInfo.processInfo.environment[x].flatMap(Int.init) }
        var (azar, cuenta) = (Azar(x: UInt64(deFuera("SEMILLA") ?? 20270102)), [String: Int]())
        for (r, que) in [("Documents/a.txt", "a0"), ("Documents/sub/b.txt", "b0"), ("Documents/sub/cerrado", "solo está aquí"), ("Documents/sub/hondo/c.txt", "c0"), ("Library/Preferences/p.plist", "p0")] { try self.pon(r, que) }
        for (r, que) in [("base.sqlite", "t0"), ("base.sqlite-wal", "d0"), ("otros/x.txt", "x0")] { try self.pon(r, que, en: self.grupo) }
        try self.respalda(tolera: true, self.disco(copiar: { de, a in
            if de.lastPathComponent == "cerrado" { throw CocoaError(.fileReadNoPermission) }
            try FileManager.default.copyItem(at: de, to: a)
        }))
        let suyos = { [self.foto(self.datos), self.foto(self.grupo)].map { $0.filter { $0.value != "carpeta" && !$0.key.contains(".alestore") } } }
        let delRespaldo = suyos()
        for historia in 1 ... (deFuera("HISTORIAS") ?? 400)
        {
            try self.vaciar()
            try FileManager.default.removeItem(at: self.grupo)
            for (r, que) in [("Documents/a.txt", "a1"), ("Documents/nuevo/n.txt", "n1"), ("Documents/sub/cerrado", "solo está aquí"), ("Documents/sub/hondo/c.txt", "c1"), ("Library/Preferences/p.plist", "p1")] { try self.pon(r, que) }
            for (r, que) in [("base.sqlite", "t1"), ("base.sqlite-wal", "d1"), ("otros/y.txt", "y1")] { try self.pon(r, que, en: self.grupo) }
            var (espera, pasos) = (suyos(), [String]())
            let deDos = historia % 3 == 0
            // dos cosas que se escriben a la vez y miden igual no se distinguen sin abrirlas
            var largo = 20
            func restaura(_ disco: Respaldo.Disco? = nil) throws
            {
                var e = self.encargo(tolera: true, disco)
                if deDos { (e.deOtras, e.gruposComoHoy) = (["group.com.ejemplo"], true) }
                _ = try Respaldo.restaurar(e)
                espera = [delRespaldo[0], deDos ? espera[1] : delRespaldo[1]]
            }
            for vez in 1 ... Int.random(in: 1 ... 4, using: &azar)
            {
                let corte = Apagon(en: Int.random(in: 0 ... 34, using: &azar))
                pasos.append("restaurar \((try? restaura(corte.disco)) != nil)\(deDos ? ", grupo de dos" : "")")
                for quien in [0, 1] where Int.random(in: 0 ... 2, using: &azar) == 0
                {
                    let (donde, hay) = ([self.datos, self.grupo][quien], suyos()[quien].keys.filter { !$0.hasSuffix("cerrado") }.sorted())
                    let uno = hay.randomElement(using: &azar) ?? "Documents/otro.txt"
                    largo += 1
                    switch Int.random(in: 0 ... 2, using: &azar)
                    {
                    case 0: try self.pon(uno, String(repeating: "z", count: largo), en: donde)
                    case 1: try self.pon((quien == 0 ? "Documents/" : "") + "creado \(vez)/z.txt", String(repeating: "n", count: largo), en: donde)
                    default:
                        guard Respaldo.existe(donde.appendingPathComponent(uno)) else { continue }
                        try FileManager.default.moveItem(at: donde.appendingPathComponent(uno), to: donde.appendingPathComponent(uno + "-movido\(vez)"))
                    }
                    espera[quien] = suyos()[quien]
                    pasos.append(["escribe la app", "escribe otra"][quien])
                }
                if Bool.random(using: &azar) { self.deshace(Apagon(en: Int.random(in: 0 ... 20, using: &azar)).disco); pasos.append("deshacer, cortado") }
                #expect(self.lee("Documents/sub/cerrado") == "solo está aquí", "\(historia): \(pasos)")
            }
            let sale = self.deshace()
            #expect(sale.pendientes.isEmpty && suyos() == espera, "\(historia): \(pasos)")
            cuenta[sale.despues.isEmpty ? "sin preguntar" : "preguntando", default: 0] += 1
            // y nunca queda atascada: se guarda como está hoy, o se restaura
            if historia % 2 == 0
            {
                if !sale.despues.isEmpty { #expect(self.motivo { try self.respalda("dos", tolera: true) } == .noVolvio, "\(historia): \(pasos)") }
                try restaura()
            }
            else
            {
                let aparte = self.sitio.appendingPathComponent("otro sitio")
                try FileManager.default.createDirectory(at: aparte, withIntermediateDirectories: true)
                var e = self.encargo("dos", tolera: true)
                (e.comoHoy, e.respaldos) = (true, aparte)
                _ = try Respaldo.respaldar(e)
                try FileManager.default.removeItem(at: aparte)
            }
            #expect(suyos() == espera && !Respaldo.existe(self.taller), "\(historia): \(pasos)")
        }
        #expect(cuenta.values.allSatisfy { $0 > 50 } && cuenta.count == 2, "\(cuenta)")
    }
    
    // MARK: Lo que la app comparte con otra
    
    /// En la carpeta de un grupo también escribe otra app, y lo que guardó después no está en el respaldo de esta: devolverla se lo quitaría.
    @Test func loDeOtraAppNoSeTocaAlRestaurar() throws
    {
        try self.llenar()
        try self.pon("chats", "de aquel día", en: self.grupo)
        try self.respalda()
        var e = self.encargo()
        e.deOtras = ["group.com.ejemplo"]
        // mientras esté como en el respaldo, no hay nada que preguntar
        #expect(try Respaldo.restaurar(e).entera)
        for (r, que) in [("chats", "de hoy"), ("foto", "nueva")] { try self.pon(r, que, en: self.grupo) }
        try self.pon("Documents/notas.txt", "de hoy")
        let (datos, grupo) = (self.foto(self.datos), self.foto(self.grupo))
        let falla = self.falla { _ = try Respaldo.restaurar(e) }
        #expect(falla?.motivo == .noVolvio && falla?.deOtra?.map(\.grupo) == ["group.com.ejemplo"] && falla?.conTolera == false)
        #expect(self.foto(self.datos) == datos && self.foto(self.grupo) == grupo && !Respaldo.existe(self.taller))
        // aceptar que falten archivos no es aceptar esto
        e.tolera = true
        #expect(self.falla { _ = try Respaldo.restaurar(e) }?.deOtra != nil)
        (e.tolera, e.gruposComoHoy) = (false, true)
        let v = try Respaldo.restaurar(e)
        #expect(self.lee("Documents/notas.txt") == "hola" && self.foto(self.grupo) == grupo)
        #expect(!v.entera && v.omitidos.filter(\.necesario).map(\.ruta) == ["group.com.ejemplo"])
    }
    
    /// Otra app, com.ejemplo.e, que usa la misma carpeta y tiene sus propios respaldos.
    private func laOtra(_ pedido: String = "otra") throws -> Respaldo.Encargo
    {
        let suya = self.sitio.appendingPathComponent("la otra")
        for x in ["Documents", "Library"] { try FileManager.default.createDirectory(at: suya.appendingPathComponent(x), withIntermediateDirectories: true) }
        return .init(app: "com.ejemplo.e", raices: [("App/Documents", suya.appendingPathComponent("Documents")), ("App/Library", suya.appendingPathComponent("Library")), ("group.com.ejemplo", self.grupo)],
                     respaldos: self.respaldos, taller: suya.appendingPathComponent("Library/" + Respaldo.carpetaDeTrabajo), pedido: pedido)
    }
    private func guardaLaOtra(_ pedido: String) throws
    {
        _ = try Respaldo.respaldar(self.laOtra(pedido))
        try Respaldo.confirmar(self.respaldos, app: "com.ejemplo.e", pedido: pedido, grupos: ["group.com.ejemplo"])
    }
    
    /// La app no estaba puesta, y la otra siguió usando la carpeta. Lo de hoy continúa lo que ella dejó, también si la otra borró algo: es como si no se hubiera ido.
    @Test func alActivarLoCompartidoSigueComoLoTieneLaOtra() throws
    {
        try self.llenar()
        try self.pon("ajustes.plist", "de aquel día", en: self.grupo)
        try self.respalda()
        try self.vaciar()
        for (r, que) in [("ajustes.plist", "de la otra"), ("foto", "nueva")] { try self.pon(r, que, en: self.grupo) }
        try FileManager.default.removeItem(at: self.grupo.appendingPathComponent("numero"))
        let deHoy = self.foto(self.grupo)
        var e = self.encargo()
        e.noEstaba = true
        #expect(try Respaldo.restaurar(e).entera && self.foto(self.grupo) == deHoy && self.lee("Documents/notas.txt") == "hola")
    }
    
    /// Si lo de hoy no viene de lo que ella dejó, algo puede estar solo en su respaldo, y se pregunta. Se dice además de cuándo es cada cosa.
    @Test func siLoCompartidoNoVieneDeAhiSePregunta() throws
    {
        try self.llenar()
        for (x, que) in [("ajustes.plist", "al principio"), ("numero", "7")]
        {
            try self.pon(x, que, en: self.grupo)
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -3600)], ofItemAtPath: self.grupo.appendingPathComponent(x).path)
        }
        try self.guardaLaOtra("de la otra, viejo")
        try self.pon("ajustes.plist", "lo último", en: self.grupo)
        try self.respalda()
        var e = self.encargo()
        e.noEstaba = true
        try self.vaciar()
        // la otra vuelve a un respaldo suyo de antes: la carpeta es la misma, y los nombres también
        #expect(try Respaldo.restaurar(self.laOtra()).entera && self.lee("ajustes.plist", en: self.grupo) == "al principio")
        let suya = self.falla { _ = try Respaldo.restaurar(e) }?.deOtra?.first
        #expect(suya?.grupo == "group.com.ejemplo" && suya?.hoy ?? .max < suya?.respaldo ?? 0, "\(String(describing: suya))")
        // otra carpeta, con los mismos nombres
        try self.otraCarpeta(["ajustes.plist": "de la otra", "numero": "9"])
        #expect(self.falla { _ = try Respaldo.restaurar(e) }?.deOtra?.map(\.grupo) == ["group.com.ejemplo"] && self.lee("numero", en: self.grupo) == "9")
        // la que iOS le da si no la tiene nadie más entra vacía: ahí vuelve lo suyo
        try self.otraCarpeta()
        #expect(try Respaldo.restaurar(e).entera && self.lee("ajustes.plist", en: self.grupo) == "lo último")
    }
    
    /// Es el respaldo el que tiene todo lo de hoy, y más: la otra siguió cuando esta ya no estaba, y esta entró antes. Vuelve lo de la otra, y nadie pierde nada.
    @Test func siElRespaldoContinuaLoDeHoyVuelve() throws
    {
        try self.llenar()
        try self.respalda()
        try self.pon("numero", "8", en: self.grupo)
        try self.pon("foto", "de la otra", en: self.grupo)
        try self.guardaLaOtra("más nuevo")
        try self.vaciar()
        try self.otraCarpeta()
        var (esta, otra) = (self.encargo(), try self.laOtra())
        (esta.noEstaba, otra.noEstaba, otra.deOtras) = (true, true, ["group.com.ejemplo"])
        #expect(try Respaldo.restaurar(esta).entera && self.lee("numero", en: self.grupo) == "7")
        #expect(try Respaldo.restaurar(otra).entera && self.lee("numero", en: self.grupo) == "8" && self.lee("foto", en: self.grupo) == "de la otra")
        // si mientras se copia alguien escribe en lo de hoy, eso ya no está en el respaldo. También si hoy no había nada
        for vacia in [true, false]
        {
            try self.otraCarpeta()
            if !vacia { #expect(try Respaldo.restaurar(esta).entera) }
            otra.disco = self.disco(copiar: { [grupo] de, a in
                try FileManager.default.copyItem(at: de, to: a)
                try Data("justo ahora".utf8).write(to: grupo.appendingPathComponent("del widget"))
            })
            #expect(self.falla { _ = try Respaldo.restaurar(otra) }?.deOtra?.map(\.grupo) == ["group.com.ejemplo"] && self.lee("del widget", en: self.grupo) == "justo ahora" && self.lee("numero", en: self.grupo) == (vacia ? nil : "7"), "\(vacia)")
        }
        otra.disco = .deVerdad
        // y si hoy hay algo que el respaldo no tiene, tampoco
        try self.otraCarpeta()
        #expect(try Respaldo.restaurar(esta).entera)
        try self.pon("de hoy", "x", en: self.grupo)
        #expect(self.falla { _ = try Respaldo.restaurar(otra) }?.deOtra?.map(\.grupo) == ["group.com.ejemplo"] && self.lee("numero", en: self.grupo) == "7")
    }
    
    /// La devolución falla a la mitad y se deshace: lo del grupo vuelve a estar como estaba, y sigue viniendo de donde venía. Al intentarlo otra vez no se pregunta.
    @Test func unaQueSeDeshizoNoHaceDudarALaSiguiente() throws
    {
        try self.llenar()
        try self.respalda()
        try self.pon("numero", "8", en: self.grupo)
        try self.guardaLaOtra("más nuevo")
        try self.vaciar()
        try self.otraCarpeta()
        var (esta, otra) = (self.encargo(), try self.laOtra())
        (esta.noEstaba, otra.noEstaba, otra.deOtras) = (true, true, ["group.com.ejemplo"])
        #expect(try Respaldo.restaurar(esta).entera)
        let suyo = self.grupo.appendingPathComponent("numero")
        otra.disco = self.terco(alMover: { de, a in a == suyo && de.path.contains("/nuevo/") })
        #expect(self.motivo { _ = try Respaldo.restaurar(otra) } == .noVolvio && self.lee("numero", en: self.grupo) == "7")
        otra.disco = .deVerdad
        #expect(self.falla { _ = try Respaldo.restaurar(otra) } == nil && self.lee("numero", en: self.grupo) == "8")
    }
    
    /// Con una cuenta gratuita se turnan: se quitan las dos, iOS borra la carpeta, y cada día entra primero una. Mientras cada una continúe lo de la otra, ni se pregunta ni
    /// se acumulan respaldos.
    @Test(arguments: [true, false]) func turnarseNoPreguntaNiAcumula(seQuitanLasDos: Bool) throws
    {
        try self.llenar()
        try self.base("base.sqlite", "día 0", en: self.grupo)
        try self.respalda("0")
        try self.confirma("0")
        try self.guardaLaOtra("0")
        for dia in 1 ... 5
        {
            try self.vaciar()
            if seQuitanLasDos
            {
                // la otra entra primero: le devuelve al grupo lo que tenía
                try self.otraCarpeta()
                var otra = try self.laOtra()
                otra.noEstaba = true
                #expect(try Respaldo.restaurar(otra).entera, "día \(dia)")
                try Respaldo.quitar(self.respaldos, app: "com.ejemplo.e")
            }
            // la abre y la cierra: su diario se junta con ella y desaparece
            try self.pon("base.sqlite", "día \(dia), la otra", en: self.grupo)
            for x in ["-wal", "-shm"] { try? FileManager.default.removeItem(at: self.grupo.appendingPathComponent("base.sqlite" + x)) }
            var e = self.encargo()
            (e.noEstaba, e.deOtras) = (true, ["group.com.ejemplo"])
            let v = try Respaldo.restaurar(e)
            #expect(v.entera && self.lee("base.sqlite", en: self.grupo) == "día \(dia), la otra", "día \(dia)")
            Respaldo.apuntarVuelta(self.respaldos, app: self.app, entera: true)
            try Respaldo.quitar(self.respaldos, app: self.app)
            try self.base("base.sqlite", "día \(dia), esta", en: self.grupo)
            if seQuitanLasDos { try self.guardaLaOtra("\(dia)") }
            try self.respalda("\(dia)")
            try self.confirma("\(dia)")
            #expect(self.deAntes.isEmpty && Respaldo.deAntes(self.respaldos, app: "com.ejemplo.e").isEmpty, "día \(dia)")
        }
    }
    
    /// Una activación se cortó con lo del grupo a medio poner, y la persona la dejó. Lo de hoy tiene una parte de lo suyo, y eso no es continuarlo: vuelve entero, o se
    /// pregunta si otra app escribió después.
    @Test(arguments: [true, false]) func loQueQuedoAMedioPonerNoCuentaComoDevuelto(otraEscribio: Bool) throws
    {
        try self.llenar()
        for x in ["a", "b", "c"] { try self.pon(x, "de aquel día", en: self.grupo) }
        try self.respalda()
        // la otra lo borró todo: la carpeta es la misma, y está vacía
        for x in ["a", "b", "c", "numero"] { try FileManager.default.removeItem(at: self.grupo.appendingPathComponent(x)) }
        try self.vaciar()
        var e = self.encargo()
        e.noEstaba = true
        final class Apagado: @unchecked Sendable { var ya = false }
        let (apagado, primero) = (Apagado(), self.grupo.appendingPathComponent("a"))
        e.disco = self.disco(mover: { de, a in
            if apagado.ya { throw CocoaError(.fileWriteUnknown) }
            try FileManager.default.moveItem(at: de, to: a)
            if a == primero { apagado.ya = true; throw CocoaError(.fileWriteUnknown) }
        }, borrar: { if apagado.ya { throw CocoaError(.fileWriteUnknown) }; try FileManager.default.removeItem(at: $0) })
        #expect(throws: (any Error).self) { try Respaldo.restaurar(e) }
        try #require(apagado.ya && self.lee("a", en: self.grupo) != nil && self.lee("b", en: self.grupo) == nil)
        // se quita el ayudante, y con él lo que dejó en la carpeta de la app
        try self.vaciar()
        e.disco = .deVerdad
        if otraEscribio { try self.pon("de la otra", "x", en: self.grupo) }
        let falla = self.falla { _ = try Respaldo.restaurar(e) }
        #expect(otraEscribio ? falla?.deOtra?.map(\.grupo) == ["group.com.ejemplo"] : falla == nil && ["a", "b", "c"].allSatisfy { self.lee($0, en: self.grupo) == "de aquel día" })
    }
    
    /// Ese día la app no guardaba nada en el grupo: no hay nada que devolverle, y lo que tiene hoy es de la otra.
    @Test func sinNadaSuyoElGrupoSeQuedaComoEsta() throws
    {
        try self.pon("Documents/notas.txt", "hola")
        try self.respalda()
        try self.pon("foto", "de la otra", en: self.grupo)
        for puesta in [false, true]
        {
            try self.otraCarpeta(["foto": "de la otra"])
            var e = self.encargo()
            (e.noEstaba, e.deOtras) = (!puesta, ["group.com.ejemplo"])
            #expect(try Respaldo.restaurar(e).entera && self.lee("foto", en: self.grupo) == "de la otra", "\(puesta)")
        }
    }
    
    /// Cuando se guardó no había nada en el grupo, porque alguien lo había borrado todo, y la otra app ha vuelto con lo suyo. Un respaldo vacío no vacía la carpeta.
    @Test func unRespaldoSinNadaDelGrupoNoSeLlevaLoDeLaOtra() throws
    {
        try self.llenar()
        try self.guardaLaOtra("con algo")
        try FileManager.default.removeItem(at: self.grupo.appendingPathComponent("numero"))
        try self.respalda()
        try self.vaciar()
        try self.otraCarpeta()
        var (esta, otra) = (self.encargo(), try self.laOtra())
        (esta.noEstaba, esta.deOtras, otra.noEstaba) = (true, ["group.com.ejemplo"], true)
        #expect(try Respaldo.restaurar(otra).entera && Respaldo.restaurar(esta).entera && self.lee("numero", en: self.grupo) == "7")
    }
    
    /// Lo que la app borró a propósito no es algo que solo tenga su respaldo de ayer. Tampoco si la otra entra con la carpeta vacía y no trae nada.
    @Test func loBorradoAPropositoNoDejaUnoDeMas() throws
    {
        try self.llenar()
        try FileManager.default.removeItem(at: self.grupo.appendingPathComponent("numero"))
        try self.guardaLaOtra("sin nada en el grupo")
        try self.pon("numero", "7", en: self.grupo)
        try self.respalda()
        try self.confirma()
        try FileManager.default.removeItem(at: self.grupo.appendingPathComponent("numero"))
        var otra = try self.laOtra()
        (otra.noEstaba, otra.deOtras) = (true, ["group.com.ejemplo"])
        #expect(try Respaldo.restaurar(otra).entera)
        try self.respalda("dos")
        try self.confirma("dos")
        #expect(self.deAntes.isEmpty)
    }
    
    /// La app perdió un grupo y ha vuelto a tenerlo: su carpeta entra vacía, y lo que guardaba solo está en un respaldo. Hacer otro no se lo lleva por delante.
    @Test(arguments: [true, false]) func unGrupoQueVuelveVacioNoCuestaLoDeAntes(conOtroEntreMedias: Bool) throws
    {
        try self.llenar()
        try self.pon("partidas.db", "tres semanas", en: self.grupo)
        try self.respalda()
        try self.confirma()
        if conOtroEntreMedias
        {
            var sin = self.encargo("sin el grupo")
            sin.raices.removeAll { $0.ruta == "group.com.ejemplo" }
            #expect(try Respaldo.respaldar(sin).heredadas == ["group.com.ejemplo"])
            try self.confirma("sin el grupo", grupos: [])
            #expect(self.deAntes.isEmpty)
        }
        // la app ya lo estrenó: el archivo se llama igual
        try self.otraCarpeta(["partidas.db": "vacía"])
        try self.respalda("dos")
        try self.confirma("dos")
        try #require(self.deAntes.count == 1)
        #expect(self.lee("group.com.ejemplo/partidas.db", en: self.deAntes[0]) == "tres semanas")
        // y los que vengan después no van dejando más
        try self.pon("partidas.db", "otra semana", en: self.grupo)
        try self.respalda("tres")
        try self.confirma("tres")
        #expect(self.deAntes.count == 1)
    }
    
    /// Con «usar el nombre original», el grupo pierde el sufijo de la cuenta y su carpeta empieza de cero. Es el mismo grupo: lo que guardaba solo está en el respaldo.
    @Test(arguments: [true, false]) func unGrupoQueCambiaDeNombreNoCuestaLoDeAntes(antesSeRestaura: Bool) throws
    {
        try self.llenar()
        try self.pon("partidas.db", "tres semanas", en: self.grupo)
        func respalda(_ pedido: String, _ nombre: String) throws
        {
            var e = self.encargo(pedido)
            e.raices[2].ruta = nombre
            #expect(try Respaldo.respaldar(e).heredadas == nil)
            try self.confirma(pedido, grupos: [nombre])
        }
        try respalda("uno", "group.com.ejemplo.ABCDE12345")
        try self.otraCarpeta(antesSeRestaura ? [:] : ["partidas.db": "vacía"])
        if antesSeRestaura
        {
            // el ayudante pone lo de esa carpeta del respaldo en la que el grupo tiene hoy
            var e = self.encargo()
            e.raices[2].ruta = "group.com.ejemplo.ABCDE12345"
            #expect(try Respaldo.restaurar(e).entera)
            try self.pon("partidas.db", "cuatro semanas", en: self.grupo)
        }
        try respalda("dos", "group.com.ejemplo")
        #expect(self.deAntes.count == (antesSeRestaura ? 0 : 1))
        if let suyo = self.deAntes.first { #expect(self.lee("group.com.ejemplo.ABCDE12345/partidas.db", en: suyo) == "tres semanas") }
    }
    
    /// La app perdió un grupo y conserva otro, que es solo suyo: cada vez que se quita, iOS borra su carpeta. Lo del perdido sigue en el respaldo de cada día, y el de ayer no
    /// guarda nada que no esté en el de hoy.
    @Test func conUnGrupoPerdidoTampocoSeAcumulan() throws
    {
        try self.llenar()
        let perdido = self.sitio.appendingPathComponent("perdido")
        try self.pon("unico", "solo está aquí", en: perdido)
        var con = self.encargo("0")
        con.raices.append(("group.com.perdido", perdido))
        _ = try Respaldo.respaldar(con)
        try self.confirma("0")
        for dia in 1 ... 5
        {
            try self.vaciar()
            try self.otraCarpeta()
            var e = self.encargo()
            e.noEstaba = true
            let v = try Respaldo.restaurar(e)
            #expect(v.sinSitio == ["group.com.perdido"] && !v.entera)
            Respaldo.apuntarVuelta(self.respaldos, app: self.app, entera: true)
            try self.pon("numero", "día \(dia)", en: self.grupo)
            try self.respalda("\(dia)")
            try self.confirma("\(dia)")
            #expect(self.deAntes.isEmpty && self.lee("group.com.perdido/unico", en: self.suyo) == "solo está aquí", "día \(dia)")
        }
    }
    
    /// Si lo del grupo ya volvió, el respaldo que lo traía no guarda nada único. Tampoco cuando la app siguió cambiándolo después.
    @Test(arguments: [true, false]) func loHeredadoQueYaVolvioNoSeGuardaDosVeces(cambia: Bool) throws
    {
        try self.llenar()
        try self.respalda()
        try self.confirma()
        var sin = self.encargo("sin el grupo")
        sin.raices.removeAll { $0.ruta == "group.com.ejemplo" }
        #expect(try Respaldo.respaldar(sin).heredadas == ["group.com.ejemplo"])
        try self.confirma("sin el grupo", grupos: [])
        try self.otraCarpeta()
        try self.restaura()
        if cambia { try self.pon("numero", "9", en: self.grupo) }
        try self.respalda("dos")
        try self.confirma("dos")
        #expect(self.deAntes.isEmpty && self.lee("group.com.ejemplo/numero", en: self.suyo) == (cambia ? "9" : "7"))
    }
    
    /// En un iPhone recién pasado desde otro, la carpeta es otra y lo de dentro es lo mismo. El respaldo de antes no guarda nada que no esté en el nuevo.
    @Test func otraCarpetaConLoMismoNoDejaUnoDeMas() throws
    {
        try self.llenar()
        try self.respalda()
        try self.confirma()
        try self.otraCarpeta(["numero": "7"])
        try self.respalda("dos")
        try self.confirma("dos")
        #expect(self.deAntes.isEmpty)
    }
    
    /// La última copia de un archivo que esta app no pudo guardar está en el respaldo de la otra. Lo de hoy viene de un respaldo sin él, así que no lo tiene todo.
    @Test(arguments: [true, false]) func loQueFaltabaEnUnoEstaEnElDeLaOtra(siguio: Bool) throws
    {
        try self.llenar()
        try self.pon("cerrado", "solo lo tiene la otra", en: self.grupo)
        try self.guardaLaOtra("bueno")
        if siguio { try self.pon("numero", "8", en: self.grupo) }
        try self.respalda(tolera: true, self.terco(alCopiar: { $0.lastPathComponent == "cerrado" }))
        try self.vaciar()
        try self.otraCarpeta()
        var (esta, otra) = (self.encargo(), try self.laOtra())
        (esta.noEstaba, otra.noEstaba) = (true, true)
        _ = try Respaldo.restaurar(esta)
        #expect(self.lee("cerrado", en: self.grupo) == nil)
        // si la primera no cambió nada más, el respaldo de la otra lo tiene todo, y vuelve. Si cambió algo, hay que elegir
        let falla = self.falla { _ = try Respaldo.restaurar(otra) }
        #expect(siguio ? falla?.deOtra?.map(\.grupo) == ["group.com.ejemplo"] : falla == nil && self.lee("cerrado", en: self.grupo) == "solo lo tiene la otra")
    }
    
    /// Sin el registro de entonces no se sabe de dónde viene lo de hoy, y no se da nada por bueno. Tampoco cuando otra app ya empezó uno nuevo.
    @Test(arguments: ["borrado", "cortado"], [false, true]) func sinPoderCompararNoSeDaPorBueno(como: String, otroYaEmpezo: Bool) throws
    {
        let registro = self.respaldos.appendingPathComponent(".lineas.json")
        try self.llenar()
        try self.respalda()
        try self.confirma()
        try self.pon("numero", "8", en: self.grupo)
        if como == "borrado" { try FileManager.default.removeItem(at: registro) } else { try Data().write(to: registro) }
        if otroYaEmpezo { try self.guardaLaOtra("después") }
        var e = self.encargo()
        e.noEstaba = true
        #expect(self.falla { _ = try Respaldo.restaurar(e) }?.deOtra?.map(\.grupo) == ["group.com.ejemplo"])
        try self.respalda("dos")
        try self.confirma("dos")
        #expect(self.deAntes.count == 1)
        // y desde ahí se vuelve a poder
        try self.pon("numero", "9", en: self.grupo)
        try self.respalda("tres")
        try self.confirma("tres")
        try self.pon("numero", "10", en: self.grupo)
        #expect(try Respaldo.restaurar(e).entera && self.deAntes.count == 1 && self.lee("numero", en: self.grupo) == "10")
    }
    
    /// Una app que se actualiza puede mudar una carpeta entera al grupo, con archivos de hace meses. Nadie escribió nada, y aun así lo de hoy ya no es lo de antes.
    @Test(arguments: [true, false]) func mudarUnaCarpetaAlGrupoEsUnCambio(alActivar: Bool) throws
    {
        let fuera = self.sitio.appendingPathComponent("Store")
        try self.llenar()
        try self.pon("base", "lo de esta, de hace meses", en: fuera)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_700_000_000)], ofItemAtPath: fuera.appendingPathComponent("base").path)
        try self.respalda()
        try self.confirma()
        try self.pon("numero", "8", en: self.grupo)
        try self.guardaLaOtra("más nuevo")
        if alActivar
        {
            try self.vaciar()
            try self.otraCarpeta()
            var e = self.encargo()
            e.noEstaba = true
            #expect(try Respaldo.restaurar(e).entera)
        }
        try FileManager.default.moveItem(at: fuera, to: self.grupo.appendingPathComponent("Store"))
        var otra = try self.laOtra()
        (otra.noEstaba, otra.deOtras) = (alActivar, ["group.com.ejemplo"])
        #expect(alActivar == (self.falla { _ = try Respaldo.restaurar(otra) }?.deOtra?.map(\.grupo) == ["group.com.ejemplo"]))
        #expect(self.lee("Store/base", en: self.grupo) == "lo de esta, de hace meses")
    }
    
    /// Hay quien adelanta el reloj para saltarse la espera de un juego. Un respaldo hecho así no tiene lo que la otra app escribió después, aunque su hora sea posterior.
    @Test(arguments: [3600.0, -3600]) func laHoraDelTelefonoNoDecideNada(desfase: Double) throws
    {
        try self.llenar()
        let numero = self.grupo.appendingPathComponent("numero"), falsa = Date(timeIntervalSinceNow: desfase)
        try FileManager.default.setAttributes([.modificationDate: falsa], ofItemAtPath: numero.path)
        var e = self.encargo()
        e.cuando = falsa
        _ = try Respaldo.respaldar(e)
        try self.confirma()
        try self.pon("numero", "lo de la otra, con el reloj bien", en: self.grupo)
        try self.guardaLaOtra("después")
        try self.vaciar()
        try self.otraCarpeta()
        e.noEstaba = true
        #expect(try Respaldo.restaurar(e).entera && self.lee("numero", en: self.grupo) == "7")
        var otra = try self.laOtra()
        (otra.noEstaba, otra.deOtras) = (true, ["group.com.ejemplo"])
        #expect(try Respaldo.restaurar(otra).entera && self.lee("numero", en: self.grupo) == "lo de la otra, con el reloj bien")
    }
    
    /// Lo que un día no se pudo guardar, o no volvió, falta en lo de ese día, no en lo que venga después. Ni se acumulan, ni se pregunta cada vez.
    @Test(arguments: [true, false]) func unHuecoNoEsParaSiempre(alGuardar: Bool) throws
    {
        try self.llenar()
        try self.pon("cerrado", "no se deja", en: self.grupo)
        let terco = self.terco(alCopiar: { $0.lastPathComponent == "cerrado" })
        try self.respalda(tolera: true, alGuardar ? terco : .deVerdad)
        try self.confirma()
        #expect(try self.restaura(tolera: true, alGuardar ? .deVerdad : terco).contains { $0.ruta.hasSuffix("cerrado") })
        for dia in 1 ... 4
        {
            for x in ["cerrado", "numero"] { try self.pon(x, "día \(dia)", en: self.grupo) }
            try self.respalda("\(dia)")
            try self.confirma("\(dia)")
            #expect(self.deAntes.count <= 1, "día \(dia): \(self.deAntes.count)")
        }
        for dia in 5 ... 8
        {
            for x in ["cerrado", "numero"] { try self.pon(x, "de la otra, día \(dia)", en: self.grupo) }
            var e = self.encargo()
            (e.noEstaba, e.deOtras) = (true, ["group.com.ejemplo"])
            #expect(try Respaldo.restaurar(e).entera, "día \(dia)")
            try self.respalda("\(dia)")
            try self.confirma("\(dia)")
        }
        #expect(self.deAntes.count <= 1)
    }
    
    /// Mientras el ayudante recoge lo que apartó, otra app escribe en el grupo. Eso no lo puso él, y el siguiente que entra no se lo puede llevar.
    @Test func loQueEscribeOtraMientrasSeRecogeEsUnCambio() throws
    {
        try self.llenar()
        try self.respalda()
        try self.confirma()
        try self.pon("numero", "8", en: self.grupo)
        try self.guardaLaOtra("más nuevo")
        try self.vaciar()
        try self.otraCarpeta()
        try self.pon("Documents/notas.txt", "de hoy")
        var e = self.encargo()
        e.noEstaba = true
        e.disco = self.disco(borrar: { [grupo] x in
            try Data("lo de una tercera".utf8).write(to: grupo.appendingPathComponent("del widget"))
            try FileManager.default.removeItem(at: x)
        })
        #expect(try Respaldo.restaurar(e).entera && self.lee("del widget", en: self.grupo) != nil)
        var otra = try self.laOtra()
        (otra.noEstaba, otra.deOtras) = (true, ["group.com.ejemplo"])
        #expect(self.falla { _ = try Respaldo.restaurar(otra) }?.deOtra?.map(\.grupo) == ["group.com.ejemplo"] && self.lee("del widget", en: self.grupo) == "lo de una tercera")
    }
    
    /// Dos ayudantes a la vez, cada uno con su grupo. El que termina el último no borra lo que apuntó el otro.
    @Test func dosAyudantesALaVezNoSePisan() throws
    {
        let (suGrupo, suApp) = (self.sitio.appendingPathComponent("grupo de x"), self.sitio.appendingPathComponent("x"))
        func laTercera(_ pedido: String) throws -> Respaldo.Encargo
        {
            for x in ["Documents", "Library"] { try FileManager.default.createDirectory(at: suApp.appendingPathComponent(x), withIntermediateDirectories: true) }
            return Respaldo.Encargo(app: "com.ejemplo.x", raices: [("App/Documents", suApp.appendingPathComponent("Documents")), ("App/Library", suApp.appendingPathComponent("Library")), ("group.com.x", suGrupo)], respaldos: self.respaldos, taller: suApp.appendingPathComponent("Library/.alestore-restauracion"), pedido: pedido)
        }
        try self.llenar()
        try self.pon("numero", "semana 1", en: self.grupo)
        try self.guardaLaOtra("semana 1")
        try self.pon("numero", "semana 4", en: self.grupo)
        try self.respalda()
        try self.confirma()
        try self.pon("cosa", "x1", en: suGrupo)
        _ = try Respaldo.respaldar(laTercera("x"))
        try self.pon("cosa", "x2", en: suGrupo)
        // en mitad de la de x, la otra vuelve a la semana 1
        final class Una: @unchecked Sendable { var ya = false }
        let (una, otra) = (Una(), try self.laOtra())
        var x = try laTercera("x")
        x.disco = self.disco(mover: { de, a in
            try FileManager.default.moveItem(at: de, to: a)
            if !una.ya, a.lastPathComponent == "cosa" { una.ya = true; _ = try Respaldo.restaurar(otra) }
        })
        _ = try Respaldo.restaurar(x)
        try #require(una.ya && self.lee("numero", en: self.grupo) == "semana 1")
        var e = self.encargo()
        (e.noEstaba, e.deOtras) = (true, ["group.com.ejemplo"])
        #expect(self.falla { _ = try Respaldo.restaurar(e) }?.deOtra?.map(\.grupo) == ["group.com.ejemplo"])
    }
    
    /// Si al respaldar no se pudo apuntar el turno, el siguiente usa el mismo. Ese respaldo no puede decir que tiene lo que la otra escribió después.
    @Test func siNoSePudoApuntarNoSeDaPorBueno() throws
    {
        try self.llenar()
        try self.guardaLaOtra("la primera")
        var e = self.encargo()
        e.disco.escribir = { if $1.lastPathComponent == ".lineas.json" { throw CocoaError(.fileWriteNoPermission) }; try $0.write(to: $1, options: .atomic) }
        _ = try Respaldo.respaldar(e)
        try self.confirma()
        try self.pon("numero", "lo de la otra", en: self.grupo)
        try self.guardaLaOtra("después")
        try self.vaciar()
        try self.otraCarpeta()
        (e.disco, e.noEstaba) = (.deVerdad, true)
        #expect(try Respaldo.restaurar(e).entera && self.lee("numero", en: self.grupo) == "7")
        var otra = try self.laOtra()
        (otra.noEstaba, otra.deOtras) = (true, ["group.com.ejemplo"])
        #expect(self.falla { _ = try Respaldo.restaurar(otra) }?.deOtra?.map(\.grupo) == ["group.com.ejemplo"])
    }
    
    /// El registro no crece sin fin: se olvida de la carpeta que hace más que no se mira. De esa ya no dice que lo tiene todo.
    @Test func deLoQueSeOlvidaNoSeAseguraNada() throws
    {
        let registro = self.respaldos.appendingPathComponent(".lineas.json")
        try self.llenar()
        try self.pon("numero", "semana 1", en: self.grupo)
        try self.guardaLaOtra("semana 1")
        try self.pon("numero", "semana 4", en: self.grupo)
        try self.respalda()
        try self.confirma()
        // la otra vuelve a la semana 1, y después pasan casi trescientas carpetas
        _ = try Respaldo.restaurar(self.laOtra())
        var x = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: registro)) as? [String: Any]), vistas = try #require(x["vistas"] as? [String: [String: Any]])
        let (suya, turno) = (try #require(vistas.values.first), try #require(x["turno"] as? Int))
        for i in 1 ... 299 { vistas["otra \(i)"] = suya.merging(["turno": turno + i]) { _, b in b } }
        (x["vistas"], x["turno"]) = (vistas, turno + 299)
        try JSONSerialization.data(withJSONObject: x).write(to: registro)
        // una tercera, que no tiene que ver, hace que se olvide la más vieja
        let (suGrupo, suApp) = (self.sitio.appendingPathComponent("grupo de x"), self.sitio.appendingPathComponent("x"))
        for y in [suGrupo, suApp] { try FileManager.default.createDirectory(at: y, withIntermediateDirectories: true) }
        _ = try Respaldo.respaldar(.init(app: "com.ejemplo.x", raices: [("App/Documents", suApp), ("group.com.x", suGrupo)], respaldos: self.respaldos, taller: suApp.appendingPathComponent("taller")))
        x = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: registro)) as? [String: Any])
        #expect((x["vistas"] as? [String: Any])?.count == 300)
        var e = self.encargo()
        (e.noEstaba, e.deOtras) = (true, ["group.com.ejemplo"])
        #expect(self.falla { _ = try Respaldo.restaurar(e) }?.deOtra?.map(\.grupo) == ["group.com.ejemplo"])
    }
    
    /// Un archivo cambiado por otro del mismo tamaño y con la misma fecha es otro archivo.
    @Test func cambiarUnArchivoPorOtroIgualDeGrandeSeNota() throws
    {
        try self.llenar()
        try self.respalda()
        try self.confirma()
        try self.pon("numero", "8", en: self.grupo)
        try self.guardaLaOtra("más nuevo")
        try self.vaciar()
        try self.otraCarpeta()
        var e = self.encargo()
        e.noEstaba = true
        #expect(try Respaldo.restaurar(e).entera)
        let (numero, otro) = (self.grupo.appendingPathComponent("numero"), self.sitio.appendingPathComponent("otro"))
        let fecha = try #require(FileManager.default.attributesOfItem(atPath: numero.path)[.modificationDate] as? Date)
        try Data("9".utf8).write(to: otro)
        try FileManager.default.setAttributes([.modificationDate: fecha], ofItemAtPath: otro.path)
        #expect(rename(otro.path, numero.path) == 0)
        var suya = try self.laOtra()
        (suya.noEstaba, suya.deOtras) = (true, ["group.com.ejemplo"])
        #expect(self.falla { _ = try Respaldo.restaurar(suya) }?.deOtra?.map(\.grupo) == ["group.com.ejemplo"] && self.lee("numero", en: self.grupo) == "9")
    }
    
    /// Una AleStore de antes copia encima y no apunta nada. Parece que la otra app siguió, pero lo de hoy es más viejo que lo del respaldo: se queda, y el respaldo también.
    @Test func siLoDeHoyEsMasViejoElRespaldoSeConserva() throws
    {
        try self.llenar()
        let numero = self.grupo.appendingPathComponent("numero")
        try self.respalda()
        try self.confirma()
        try self.pon("numero", "semana 1", en: self.grupo)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -86400)], ofItemAtPath: numero.path)
        var e = self.encargo()
        (e.noEstaba, e.deOtras) = (true, ["group.com.ejemplo"])
        let v = try Respaldo.restaurar(e)
        #expect(!v.entera && v.omitidos.filter(\.necesario).map(\.ruta) == ["group.com.ejemplo/numero"] && self.lee("numero", en: self.grupo) == "semana 1")
    }
    
    /// Esta deja un archivo para la otra, que lo recoge y lo borra. Lo que queda es más viejo que lo del respaldo, y no falta nada: ni se dice, ni se guarda otro cada día.
    /// Solo si alguno está cambiado y es más viejo queda la duda, y de esos respaldos se guarda uno: el último.
    @Test(arguments: [false, true]) func loQueRecogeLaOtraNoDejaUnoCadaDia(tambienCambiaUno: Bool) throws
    {
        try self.llenar()
        for dia in 1 ... 5
        {
            try self.pon("Documents/notas.txt", "día \(dia)")
            try self.pon("cola/\(dia)", "para la otra", en: self.grupo)
            try self.respalda("\(dia)")
            try self.confirma("\(dia)")
            try self.vaciar()
            try FileManager.default.removeItem(at: self.grupo.appendingPathComponent("cola/\(dia)"))
            let numero = self.grupo.appendingPathComponent("numero")
            if tambienCambiaUno { try self.pon("numero", "uno de hace \(dia) días", en: self.grupo) }
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -Double(dia) * 86400)], ofItemAtPath: numero.path)
            var e = self.encargo()
            (e.noEstaba, e.deOtras) = (true, ["group.com.ejemplo"])
            let v = try Respaldo.restaurar(e)
            Respaldo.apuntarVuelta(self.respaldos, app: self.app, omitidos: v.omitidos)
            if v.entera { try Respaldo.quitar(self.respaldos, app: self.app) }
            let hay = self.deAntes.map { self.lee("App/Documents/notas.txt", en: $0) }
            #expect(v.entera != tambienCambiaUno && hay == (tambienCambiaUno && dia > 1 ? ["día \(dia - 1)"] : []), "\(dia): \(hay)")
        }
    }
    
    /// Dos dudas que no tienen que ver: quien no lleva estas cuentas devolvió una partida vieja, y otro día es un avatar. La segunda no se lleva el respaldo que tiene la
    /// partida buena. Si es el mismo archivo el que hace dudar, sí basta el último.
    @Test func unaDudaNoSeLlevaLoDeOtra() throws
    {
        try self.llenar()
        for (dia, archivo) in [("1", "partida"), ("2", "avatar"), ("3", "avatar"), ("4", "ninguno")]
        {
            for x in ["partida", "avatar"] where x != "partida" || dia == "1" { try self.pon(x, "\(x) del día \(dia)", en: self.grupo) }
            try self.pon("Documents/notas.txt", "día \(dia)")
            try self.respalda(dia)
            try self.confirma(dia)
            try self.vaciar()
            if archivo != "ninguno"
            {
                try self.pon(archivo, "\(archivo) de hace un mes", en: self.grupo)
                try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -30 * 86400)], ofItemAtPath: self.grupo.appendingPathComponent(archivo).path)
            }
            var e = self.encargo()
            (e.noEstaba, e.deOtras) = (true, ["group.com.ejemplo"])
            let v = try Respaldo.restaurar(e)
            #expect(v.omitidos.filter(\.necesario).map(\.ruta) == (archivo == "ninguno" ? [] : ["group.com.ejemplo/\(archivo)"]), "\(dia): \(v.omitidos)")
            Respaldo.apuntarVuelta(self.respaldos, app: self.app, omitidos: v.omitidos)
            if v.entera { try Respaldo.quitar(self.respaldos, app: self.app) }
        }
        let hay = self.deAntes.map { [self.lee("group.com.ejemplo/partida", en: $0), self.lee("group.com.ejemplo/avatar", en: $0)] }
        #expect(hay.count == 2 && hay.contains(["partida del día 1", "avatar del día 1"]) && hay.contains(["partida de hace un mes", "avatar del día 3"]), "\(hay)")
    }
    
    /// Con la app fuera, la persona pide uno de sus días. Que lo de hoy continúe aquello es lo de menos: quiere lo de aquel día, y eso se pregunta.
    @Test func volverAUnDiaConLaAppFueraNoEsActivarla() throws
    {
        try self.llenar()
        try self.pon("foto", "la que se borró sin querer", en: self.grupo)
        try self.respalda()
        try self.confirma()
        try FileManager.default.removeItem(at: self.grupo.appendingPathComponent("foto"))
        try self.pon("numero", "8", en: self.grupo)
        try self.vaciar()
        var e = self.encargo()
        (e.noEstaba, e.aEseDia, e.deOtras) = (true, true, ["group.com.ejemplo"])
        #expect(self.falla { _ = try Respaldo.restaurar(e) }?.deOtra?.map(\.grupo) == ["group.com.ejemplo"])
        // si acepta que se quede como hoy, la vuelta no es entera, y ese respaldo sigue
        e.gruposComoHoy = true
        #expect(try !Respaldo.restaurar(e).entera && self.lee("numero", en: self.grupo) == "8")
        (e.gruposComoHoy, e.aEseDia) = (false, false)
        #expect(try Respaldo.restaurar(e).entera)
    }
    
    /// Antes de preguntar se compara: si todo lo de uno está igual en el otro, no hay nada que elegir, venga de donde venga.
    @Test func siUnoTieneTodoLoDelOtroNoSePregunta() throws
    {
        try self.llenar()
        try self.pon("foto", "de los dos", en: self.grupo)
        try self.respalda()
        var e = self.encargo()
        for (hoy, queda) in [(["numero": "7", "foto": "de los dos", "de más": "x"], "x"), (["numero": "7"], nil)] as [([String: String], String?)]
        {
            for (noEstaba, aEseDia) in [(true, false), (true, true), (false, true)]
            {
                try self.otraCarpeta(hoy)
                (e.noEstaba, e.aEseDia, e.deOtras) = (noEstaba, aEseDia, ["group.com.ejemplo"])
                #expect(try Respaldo.restaurar(e).entera && self.lee("foto", en: self.grupo) == "de los dos" && self.lee("de más", en: self.grupo) == queda, "\(hoy), \(noEstaba), \(aEseDia)")
            }
        }
        // con que uno solo sea distinto ya hay que elegir
        try self.otraCarpeta(["numero": "8", "foto": "de los dos"])
        #expect(self.falla { _ = try Respaldo.restaurar(e) }?.deOtra?.map(\.grupo) == ["group.com.ejemplo"])
    }
    
    /// Al abrir un ZIP cada archivo se escribe de nuevo, con la fecha de ese día. Lo del respaldo no puede ser posterior a cuando se hizo.
    @Test func laFechaDeUnoTraidoDeFueraEsLaSuya() throws
    {
        try self.llenar()
        let haceDias = { (n: Double) in Date(timeIntervalSinceNow: -n * 86400) }
        var e = self.encargo()
        e.cuando = haceDias(50)
        _ = try Respaldo.respaldar(e)
        try self.confirma()
        let traido = self.sitio.appendingPathComponent("del zip")
        for r in try FileManager.default.subpathsOfDirectory(atPath: self.suyo.path).sorted()
        {
            let (de, a) = (self.suyo.appendingPathComponent(r), traido.appendingPathComponent(r))
            guard (try FileManager.default.attributesOfItem(atPath: de.path)[.type] as? FileAttributeType) == .typeRegular else { continue }
            try FileManager.default.createDirectory(at: a.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(contentsOf: de).write(to: a)
        }
        try Respaldo.importar(traido, app: self.app, en: self.respaldos)
        try self.pon("numero", "8", en: self.grupo)
        try FileManager.default.setAttributes([.modificationDate: haceDias(10)], ofItemAtPath: self.grupo.appendingPathComponent("numero").path)
        e.deOtras = ["group.com.ejemplo"]
        let suya = try #require(self.falla { _ = try Respaldo.restaurar(e) }?.deOtra?.first)
        #expect(suya.hoy.map { abs($0 - Int64(haceDias(10).timeIntervalSince1970)) < 60 } == true && suya.respaldo.map { abs($0 - Int64(haceDias(50).timeIntervalSince1970)) < 60 } == true, "\(suya)")
    }
    
    /// La persona trae uno, se equivoca y trae otro. El suyo es el único que guarda lo de un grupo que la app ya no lleva: no se va con el segundo.
    @Test func traerDosSeguidosNoSeLlevaLoUnico() throws
    {
        try self.llenar()
        try self.pon("partidas.db", "tres semanas", en: self.grupo)
        try self.respalda()
        try self.confirma()
        var sin = self.encargo("sin el grupo")
        sin.raices.removeAll { $0.ruta == "group.com.ejemplo" }
        _ = try Respaldo.respaldar(sin)
        try self.confirma("sin el grupo", grupos: [])
        for que in ["el que no era", "el bueno"]
        {
            let otro = self.sitio.appendingPathComponent("otro iPhone, \(que)")
            try self.pon("Documents/notas.txt", que, en: otro)
            _ = try Respaldo.respaldar(.init(app: self.app, raices: [("App/Documents", otro.appendingPathComponent("Documents"))], respaldos: otro.appendingPathComponent("Backups"), taller: otro.appendingPathComponent("taller")))
            try Respaldo.importar(Respaldo.lugar(otro.appendingPathComponent("Backups"), self.app), app: self.app, en: self.respaldos)
            #expect(self.deAntes.contains { self.lee("group.com.ejemplo/partidas.db", en: $0) == "tres semanas" }, "\(que): \(self.enRespaldos)")
        }
        #expect(self.lee("App/Documents/notas.txt", en: self.suyo) == "el bueno")
    }
    
    /// La app perdió un grupo, y lo último suyo está en el respaldo de antes. El de ahora también trae ese grupo, pero de otro día: salió de uno que se trajo de fuera.
    /// Traer otro no se lleva lo último.
    @Test func loHeredadoDeOtroDiaNoEsLoMismo() throws
    {
        func sinElGrupo(_ pedido: String) throws
        {
            var e = self.encargo(pedido)
            e.raices.removeAll { $0.ruta == "group.com.ejemplo" }
            _ = try Respaldo.respaldar(e)
            try self.confirma(pedido, grupos: [])
        }
        try self.llenar()
        try self.pon("partidas.db", "semana 1", en: self.grupo)
        try self.respalda("1")
        try self.confirma("1")
        let semana1 = self.sitio.appendingPathComponent("semana 1")
        try FileManager.default.copyItem(at: self.suyo, to: semana1)
        try self.pon("partidas.db", "semana 4", en: self.grupo)
        try self.respalda("4")
        try self.confirma("4")
        try sinElGrupo("ya no lo lleva")
        for vez in 1 ... 4
        {
            try Respaldo.importar(semana1, app: self.app, en: self.respaldos)
            try sinElGrupo("vez \(vez)")
            let hay = self.deAntes.map { self.lee("group.com.ejemplo/partidas.db", en: $0) }
            // ese, el que trajo y no ha devuelto, y el que había antes de traerlo otra vez
            #expect(hay.contains("semana 4") && hay.count <= 3 && self.lee("group.com.ejemplo/partidas.db", en: self.suyo) == "semana 1", "\(vez): \(hay)")
        }
    }
    
    /// Con la app desactivada, su último respaldo es lo único que queda de ella. Si la persona pide uno más viejo, ese no se borra solo: ni aunque el viejo vuelva y
    /// después se traigan otros, ni si se corta antes de que vuelva.
    @Test(arguments: [true, false]) func loUltimoDeUnaAppDesactivadaNoSeVaPorPedirOtro(llegaAVolver: Bool) throws
    {
        try self.llenar()
        try self.pon("Documents/notas.txt", "lunes")
        try self.respalda("lunes")
        try self.confirma("lunes")
        let lunes = self.sitio.appendingPathComponent("lunes")
        try FileManager.default.copyItem(at: self.suyo, to: lunes)
        try Respaldo.importar(lunes, app: self.app, en: self.respaldos)
        try self.pon("Documents/notas.txt", "viernes, lo último")
        try self.respalda("viernes")
        try self.confirma("viernes")
        try Respaldo.marcarSinDevolver(self.respaldos, app: self.app)
        try self.vaciar()
        // se arrepiente, y todo queda como estaba. Después lo pide otra vez
        let pedido = try Respaldo.intercambiar(self.respaldos, app: self.app, con: #require(self.deAntes.first))
        try Respaldo.desistir(pedido, self.respaldos, app: self.app)
        #expect(self.lee("App/Documents/notas.txt", en: self.suyo) == "viernes, lo último" && self.deAntes.map { self.lee("App/Documents/notas.txt", en: $0) } == ["lunes"])
        try Respaldo.intercambiar(self.respaldos, app: self.app, con: #require(self.deAntes.first))
        if llegaAVolver
        {
            var e = self.encargo()
            (e.noEstaba, e.aEseDia) = (true, true)
            let v = try Respaldo.restaurar(e)
            #expect(v.entera && self.lee("Documents/notas.txt") == "lunes")
            Respaldo.apuntarVuelta(self.respaldos, app: self.app, omitidos: v.omitidos)
            try Respaldo.quitar(self.respaldos, app: self.app)
            try self.respalda("sábado")
            try self.confirma("sábado")
        }
        for vez in 1 ... 3
        {
            try Respaldo.importar(lunes, app: self.app, en: self.respaldos)
            let hay = self.deAntes.map { self.lee("App/Documents/notas.txt", en: $0) }
            #expect(hay.contains("viernes, lo último") && hay.count <= 3, "\(vez): \(hay)")
        }
    }
    
    /// Uno que se guardaba por si acaso deja de serlo cuando la persona vuelve a otro día: es lo que tenía antes. Los siguientes que se guarden así no se lo llevan.
    @Test(arguments: [true, false]) func elDeAntesDeVolverAOtroDiaNoSeVaConLosDudosos(loTrajo: Bool) throws
    {
        func otroDudoso(_ dia: String) throws
        {
            try self.pon("Documents/notas.txt", dia)
            try self.pon("numero", "de \(dia)", en: self.grupo)
            try self.respalda(dia)
            try self.confirma(dia)
            try self.vaciar()
            try self.pon("numero", "más viejo que \(dia)", en: self.grupo)
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -86400)], ofItemAtPath: self.grupo.appendingPathComponent("numero").path)
            var e = self.encargo()
            (e.noEstaba, e.deOtras) = (true, ["group.com.ejemplo"])
            let v = try Respaldo.restaurar(e)
            Respaldo.apuntarVuelta(self.respaldos, app: self.app, omitidos: v.omitidos)
            #expect(!v.entera && self.lee("Documents/notas.txt") == dia)
        }
        try self.llenar()
        try self.pon("Documents/notas.txt", "enero")
        try self.respalda("enero")
        try self.confirma("enero")
        let enero = self.sitio.appendingPathComponent("enero")
        try FileManager.default.copyItem(at: self.suyo, to: enero)
        if !loTrajo { try FileManager.default.copyItem(at: enero, to: Respaldo.lugarDelDeAntes(self.respaldos, self.app)) }
        try otroDudoso("marzo")
        // vuelve a enero, traído de fuera o de los de antes: lo de marzo ya solo está en su respaldo
        if loTrajo { try Respaldo.importar(enero, app: self.app, en: self.respaldos) } else { try Respaldo.intercambiar(self.respaldos, app: self.app, con: #require(self.deAntes.first)) }
        var e = self.encargo()
        (e.aEseDia, e.deOtras, e.gruposComoHoy) = (true, ["group.com.ejemplo"], true)
        Respaldo.apuntarVuelta(self.respaldos, app: self.app, omitidos: try Respaldo.restaurar(e).omitidos)
        #expect(self.lee("Documents/notas.txt") == "enero")
        for dia in ["abril", "mayo", "junio"]
        {
            try otroDudoso(dia)
            let hay = self.deAntes.map { self.lee("App/Documents/notas.txt", en: $0) }
            #expect(hay.contains("marzo") && hay.count <= 3, "\(dia): \(hay)")
        }
    }
    
    /// Con la app fuera pide uno de sus días, AleStore se cierra antes de devolverlo, y después la activa. Está terminando lo que pidió: se pregunta igual, y lo que solo
    /// tiene ese día no se da por devuelto.
    @Test func activarDespuesDePedirUnDiaEsTerminarDePedirlo() throws
    {
        try self.llenar()
        try self.pon("foto", "la que se borró sin querer", en: self.grupo)
        try self.respalda("lunes")
        try self.confirma("lunes")
        let lunes = self.sitio.appendingPathComponent("lunes")
        try FileManager.default.copyItem(at: self.suyo, to: lunes)
        try Respaldo.importar(lunes, app: self.app, en: self.respaldos)
        try FileManager.default.removeItem(at: self.grupo.appendingPathComponent("foto"))
        try self.pon("numero", "8", en: self.grupo)
        try self.respalda("viernes")
        try self.confirma("viernes")
        try Respaldo.marcarSinDevolver(self.respaldos, app: self.app)
        try self.vaciar()
        var e = self.encargo()
        (e.noEstaba, e.deOtras) = (true, ["group.com.ejemplo"])
        // sin pedir ninguno, lo de hoy es lo suyo y no hay nada que preguntar
        #expect(try Respaldo.restaurar(e).entera && self.lee("numero", en: self.grupo) == "8")
        try self.vaciar()
        try Respaldo.intercambiar(self.respaldos, app: self.app, con: #require(self.deAntes.first { self.lee("group.com.ejemplo/foto", en: $0) != nil }))
        #expect(self.falla { _ = try Respaldo.restaurar(e) }?.deOtra?.map(\.grupo) == ["group.com.ejemplo"])
        // si acepta que se quede como hoy, ese día se guarda, y ya no está pendiente
        e.gruposComoHoy = true
        let v = try Respaldo.restaurar(e)
        Respaldo.apuntarVuelta(self.respaldos, app: self.app, omitidos: v.omitidos)
        #expect(!v.entera && self.lee("foto", en: self.grupo) == nil)
        e.gruposComoHoy = false
        #expect(try Respaldo.restaurar(e).entera)
        try self.respalda("sábado")
        try self.confirma("sábado")
        #expect(self.deAntes.contains { self.lee("group.com.ejemplo/foto", en: $0) != nil })
    }
    
    /// Si solo queda uno de antes, AleStore lo pone en su lugar por su cuenta. Nadie pidió ese día: al activar la app, lo que comparte sigue como está. Pero si la persona
    /// ya lo había pedido, o lo había traído, y no llegó a volver, sigue pedido, y se pregunta.
    @Test(arguments: ["nadie", "lo pidió", "lo trajo"]) func elQuePoneAleStoreNoLoEligioNadie(quien: String) throws
    {
        func sin(_ cual: String) -> Respaldo.Disco
        {
            return self.disco(copiar: { de, a in
                if de.lastPathComponent == cual { throw CocoaError(.fileReadNoPermission) }
                try FileManager.default.copyItem(at: de, to: a)
            })
        }
        try self.llenar()
        for x in ["uno", "dos"] { try self.pon("Documents/\(x)", "no siempre se deja leer") }
        try self.respalda(tolera: quien == "lo trajo", quien == "lo trajo" ? sin("uno") : nil)
        try self.confirma()
        let fuera = self.sitio.appendingPathComponent("fuera")
        try FileManager.default.copyItem(at: self.suyo, to: fuera)
        try FileManager.default.moveItem(at: self.suyo, to: Respaldo.lugarDelDeAntes(self.respaldos, self.app))
        if quien == "lo trajo"
        {
            // a ese le falta un archivo, y al que hace antes de devolverlo le falta otro: el que trajo se guarda detrás. Y después quita el nuevo
            try Respaldo.importar(fuera, app: self.app, en: self.respaldos)
            try self.respalda("otro", tolera: true, sin("dos"))
            try self.confirma("otro")
            try Respaldo.quitar(self.respaldos, app: self.app)
            #expect(self.deAntes.count == 1)
        }
        try self.vaciar()
        try self.pon("numero", "8", en: self.grupo)
        if quien == "lo pidió"
        {
            // lo pide, se corta, y después pide otro y ese sí vuelve
            try Respaldo.intercambiar(self.respaldos, app: self.app, con: #require(self.deAntes.first))
            try FileManager.default.moveItem(at: self.suyo, to: Respaldo.lugarDelDeAntes(self.respaldos, self.app))
        }
        try Respaldo.intercambiar(self.respaldos, app: self.app)
        var e = self.encargo()
        (e.noEstaba, e.deOtras, e.tolera) = (true, ["group.com.ejemplo"], quien == "lo trajo")
        if quien != "nadie" { #expect(self.falla { _ = try Respaldo.restaurar(e) }?.deOtra?.map(\.grupo) == ["group.com.ejemplo"]); return }
        #expect(try Respaldo.restaurar(e).entera && self.lee("numero", en: self.grupo) == "8" && self.lee("Documents/notas.txt") == "hola")
    }
    
    /// Trae uno de fuera y, antes de devolverlo, desactiva la app o hace otro respaldo. El que trajo puede ser lo único que le queda de aquello: se guarda. Traer el
    /// mismo otra vez no deja otro igual, y cuando vuelve a la app ya no hace falta.
    @Test func elQueTrajoNoSeVaSinHaberVuelto() throws
    {
        try self.llenar()
        try self.pon("Documents/notas.txt", "del otro iPhone")
        try self.respalda("otro")
        try self.confirma("otro")
        let fuera = self.sitio.appendingPathComponent("fuera")
        try FileManager.default.moveItem(at: self.suyo, to: fuera)
        for vez in 1 ... 3
        {
            try Respaldo.importar(fuera, app: self.app, en: self.respaldos)
            try self.pon("Documents/notas.txt", "nueva, vez \(vez)")
            try self.respalda("\(vez)")
            try self.confirma("\(vez)")
            let hay = self.deAntes.map { self.lee("App/Documents/notas.txt", en: $0) }
            #expect(hay.filter { $0 == "del otro iPhone" }.count == 1 && hay.count <= 2 && self.lee("App/Documents/notas.txt", en: self.suyo) == "nueva, vez \(vez)", "\(vez): \(hay)")
        }
        try Respaldo.quitar(self.respaldos, app: self.app, tambienElDeAntes: true)
        try Respaldo.importar(fuera, app: self.app, en: self.respaldos)
        Respaldo.apuntarVuelta(self.respaldos, app: self.app, omitidos: try self.restaura())
        #expect(self.lee("Documents/notas.txt") == "del otro iPhone")
        try self.respalda("después")
        try self.confirma("después")
        #expect(self.deAntes.isEmpty)
    }
    
    /// Trae el del lunes para recuperar una foto que se borró de lo compartido, y antes de devolverlo quita la app desde la pantalla de inicio. Para una app quitada
    /// solo está «Activar»: devolver ese respaldo sigue siendo volver al lunes, y se pregunta. También si entre medias desactivó y activó, y si venía de otro iPhone.
    @Test(arguments: [(false, false), (true, false), (true, true)]) func activarDespuesDeTraerUnoEsTerminarDeTraerlo(antesDesactiva: Bool, deOtroIPhone: Bool) throws
    {
        try self.llenar()
        try self.pon("foto", "la que se borró sin querer", en: self.grupo)
        try self.respalda("lunes")
        try self.confirma("lunes")
        let lunes = self.sitio.appendingPathComponent("lunes")
        try FileManager.default.moveItem(at: self.suyo, to: lunes)
        try FileManager.default.removeItem(at: self.grupo.appendingPathComponent("foto"))
        try self.pon("numero", "8", en: self.grupo)
        // el otro lleva su propia cuenta de quién ha tenido cada carpeta
        if deOtroIPhone { try FileManager.default.removeItem(at: self.respaldos.appendingPathComponent(".lineas.json")) }
        try Respaldo.importar(lunes, app: self.app, en: self.respaldos)
        var e = self.encargo()
        (e.noEstaba, e.deOtras) = (true, ["group.com.ejemplo"])
        if antesDesactiva
        {
            try self.respalda("martes")
            try self.confirma("martes")
            try self.vaciar()
            Respaldo.apuntarVuelta(self.respaldos, app: self.app, omitidos: try Respaldo.restaurar(e).omitidos)
            try Respaldo.quitar(self.respaldos, app: self.app)
            try Respaldo.intercambiar(self.respaldos, app: self.app)
        }
        try Respaldo.marcarSinDevolver(self.respaldos, app: self.app)
        try self.vaciar()
        #expect(self.falla { _ = try Respaldo.restaurar(e) }?.deOtra?.map(\.grupo) == ["group.com.ejemplo"])
        // dice que siga como está: lo del lunes se guarda, y otro respaldo no se lo lleva
        e.gruposComoHoy = true
        Respaldo.apuntarVuelta(self.respaldos, app: self.app, omitidos: try Respaldo.restaurar(e).omitidos)
        try self.respalda("miércoles")
        try self.confirma("miércoles")
        #expect(self.deAntes.contains { self.lee("group.com.ejemplo/foto", en: $0) != nil })
    }
    
    /// El que trajo ya estaba guardado de antes. Basta uno, pero tiene que ser uno entero y que no se vaya solo: el que había podía estar sin señalar, guardado por si
    /// acaso, o dañado, y por eso lo trajo otra vez. Si el que se daña es el recién traído, se quedan los dos.
    @Test(arguments: ["sin señalar", "por si acaso", "dañado", "entero, y el nuevo no"]) func elMismoTraidoOtraVezSeQuedaEnteroYSeguro(elOtro: String) throws
    {
        try self.llenar()
        func guarda(_ dia: String) throws { try self.pon("Documents/notas.txt", dia); try self.respalda(dia); try self.confirma(dia) }
        func deDia(_ dia: String) -> [URL] { self.deAntes.filter { self.lee("App/Documents/notas.txt", en: $0) == dia } }
        try guarda("de otro iPhone")
        let (otro, lunes) = (self.sitio.appendingPathComponent("otro"), self.sitio.appendingPathComponent("lunes"))
        try FileManager.default.moveItem(at: self.suyo, to: otro)
        if elOtro == "por si acaso" { try self.dejaUnoPorSiAcaso("lunes") } else { try guarda("lunes") }
        try FileManager.default.copyItem(at: self.suyo, to: lunes)
        if elOtro != "sin señalar"
        {
            if elOtro != "por si acaso" { try FileManager.default.removeItem(at: self.suyo); try Respaldo.importar(lunes, app: self.app, en: self.respaldos) }
            try guarda("martes")
            #expect(deDia("lunes").count == 1)
            if elOtro == "dañado" { try self.pon("App/Documents/notas.txt", "roto!", en: #require(deDia("lunes").first)) }
        }
        try Respaldo.importar(lunes, app: self.app, en: self.respaldos)
        if elOtro == "entero, y el nuevo no" { try self.pon("App/Documents/notas.txt", "roto!", en: self.suyo) }
        try guarda("miércoles")
        #expect(deDia("lunes").count == 1 && deDia("roto!").isEmpty == (elOtro != "entero, y el nuevo no"))
        #expect(throws: Never.self) { try Respaldo.comprobar(#require(deDia("lunes").first), app: self.app) }
        // ni otro que llega de fuera, ni otros dos que se guardan por el mismo archivo, se lo llevan
        try Respaldo.importar(otro, app: self.app, en: self.respaldos)
        for dia in ["jueves", "viernes"] { try self.dejaUnoPorSiAcaso(dia) }
        #expect(deDia("lunes").count == 1)
    }
    
    /// Deja un respaldo de los que se guardan por si acaso: al activar la app, lo que otra dejó en el grupo es distinto y tiene una fecha más vieja.
    private func dejaUnoPorSiAcaso(_ dia: String) throws
    {
        try self.pon("Documents/notas.txt", dia)
        try self.pon("numero", "de \(dia)", en: self.grupo)
        try self.respalda(dia)
        try self.confirma(dia)
        try self.vaciar()
        try self.pon("numero", "más viejo que \(dia)", en: self.grupo)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -864_000)], ofItemAtPath: self.grupo.appendingPathComponent("numero").path)
        var e = self.encargo()
        (e.noEstaba, e.deOtras) = (true, ["group.com.ejemplo"])
        let v = try Respaldo.restaurar(e)
        #expect(!v.entera && v.omitidos.filter(\.necesario).allSatisfy { $0.porSiAcaso == true })
        Respaldo.apuntarVuelta(self.respaldos, app: self.app, omitidos: v.omitidos)
    }
    
    /// Trae uno, y antes de devolverlo trae otro. Si AleStore se cierra en cualquiera de sus cuatro movimientos, el primero sigue sin poder irse solo. Si el segundo
    /// entra del todo, la persona ya dijo que no era el primero.
    @Test(arguments: [1, 2, 3, 4, 5]) func unCorteAlTraerOtroNoDesprotegeElQueTrajo(corte: Int) throws
    {
        try self.llenar()
        func uno(_ n: String) throws -> URL
        {
            try self.pon("Documents/notas.txt", n)
            try self.respalda(n)
            try self.confirma(n)
            let x = self.sitio.appendingPathComponent(n)
            try FileManager.default.moveItem(at: self.suyo, to: x)
            return x
        }
        let (a, b, mio, lista) = (try uno("A"), try uno("B"), try uno("el mío"), self.respaldos.appendingPathComponent(".a-medias." + self.app))
        try FileManager.default.moveItem(at: mio, to: self.suyo)
        try Respaldo.importar(a, app: self.app, en: self.respaldos)
        // un cierre no deshace nada: la lista se queda como estaba justo en ese movimiento
        final class Van: @unchecked Sendable { var (n, lista) = (0, Data?.none) }
        let van = Van()
        _ = try? Respaldo.importar(b, app: self.app, en: self.respaldos, disco: self.disco(mover: { de, a in
            van.n += 1
            if van.n == corte { van.lista = try? Data(contentsOf: lista) }
            if van.n >= corte { throw CocoaError(.fileWriteNoPermission) }
            try FileManager.default.moveItem(at: de, to: a)
        }))
        #expect((van.n >= corte) == (corte <= 4))
        if corte <= 4 { try #require(van.lista).write(to: lista) }
        Respaldo.recuperar(self.respaldos, app: self.app)
        #expect(self.lee("App/Documents/notas.txt", en: self.suyo) == (corte <= 3 ? "A" : "B"))
        try self.pon("Documents/notas.txt", "nueva")
        try self.respalda("nueva")
        try self.confirma("nueva")
        try Respaldo.importar(b, app: self.app, en: self.respaldos)
        try Respaldo.importar(b, app: self.app, en: self.respaldos)
        #expect(self.deAntes.contains { self.lee("App/Documents/notas.txt", en: $0) == "A" } == (corte <= 4), "\(corte): \(self.enRespaldos)")
    }
    
    /// Pide volver a uno de antes y dice que no, o la firma falla. Todo queda como si no lo hubiera pedido: si no, cada vez que se arrepiente se guarda otro para siempre.
    @Test func arrepentirseDejaLoQueHabiaApuntado() throws
    {
        try self.llenar()
        try self.pon("Documents/notas.txt", "lunes")
        try self.respalda("lunes")
        try self.confirma("lunes")
        try FileManager.default.moveItem(at: self.suyo, to: Respaldo.lugarDelDeAntes(self.respaldos, self.app))
        // el orden en que se escribe cambia solo: se compara letra por letra, ordenadas
        let lista = { String(decoding: (try? Data(contentsOf: self.respaldos.appendingPathComponent(".a-medias." + self.app))) ?? Data(), as: UTF8.self).sorted() }
        for vez in 1 ... 5
        {
            try self.dejaUnoPorSiAcaso("día \(vez)")
            let (antes, lunes) = (lista(), try #require(self.deAntes.first { self.lee("App/Documents/notas.txt", en: $0) == "lunes" }))
            let pedido = try Respaldo.intercambiar(self.respaldos, app: self.app, con: lunes)
            #expect(self.lee("App/Documents/notas.txt", en: self.suyo) == "lunes" && lista() != antes)
            try Respaldo.desistir(pedido, self.respaldos, app: self.app)
            #expect(self.lee("App/Documents/notas.txt", en: self.suyo) == "día \(vez)" && lista() == antes, "\(vez)")
        }
        #expect(self.deAntes.count <= 2, "\(self.enRespaldos)")
        // la desactiva, pide otra vez el lunes, y esos datos sí llegan: lo que falla es algo de después. El viernes ya solo está en su respaldo, y no se le quita la protección
        try self.pon("Documents/notas.txt", "viernes")
        try self.respalda("viernes")
        try self.confirma("viernes")
        try Respaldo.marcarSinDevolver(self.respaldos, app: self.app)
        try self.vaciar()
        let pedido = try Respaldo.intercambiar(self.respaldos, app: self.app, con: #require(self.deAntes.first { self.lee("App/Documents/notas.txt", en: $0) == "lunes" }))
        var e = self.encargo()
        (e.noEstaba, e.aEseDia, e.gruposComoHoy) = (true, true, true)
        Respaldo.apuntarVuelta(self.respaldos, app: self.app, omitidos: try Respaldo.restaurar(e).omitidos)
        try Respaldo.desistir(pedido, self.respaldos, app: self.app)
        for dia in ["sábado", "domingo"]
        {
            try self.pon("Documents/notas.txt", dia)
            try self.respalda(dia)
            try self.confirma(dia)
        }
        #expect(self.deAntes.contains { self.lee("App/Documents/notas.txt", en: $0) == "viernes" }, "\(self.enRespaldos)")
    }
    
    /// Con el iPhone lleno no cabe ni la lista de los que se conservan. Entonces no se mueve ninguno: el que pidió o trajo quedaría en su lugar sin que nada diga que lo
    /// espera, y el siguiente respaldo se lo llevaría.
    @Test func sinPoderApuntarloNoSeMueveNinguno() throws
    {
        try self.llenar()
        try self.respalda()
        try self.confirma()
        let fuera = self.sitio.appendingPathComponent("fuera"), lista = self.respaldos.appendingPathComponent(".a-medias." + self.app)
        try FileManager.default.copyItem(at: self.suyo, to: fuera)
        func noSePuede(_ que: String, _ hace: () throws -> Void) throws
        {
            // una carpeta con algo dentro donde va la lista: escribirla falla, como con el disco lleno
            try? FileManager.default.removeItem(at: lista)
            try FileManager.default.createDirectory(at: lista.appendingPathComponent("x"), withIntermediateDirectories: true)
            let foto = { self.foto(self.respaldos).filter { x in ![".a-medias.", ".en-curso"].contains { x.key.hasPrefix($0) } } }
            let antes = foto()
            #expect(throws: (any Error).self, "\(que)") { try hace() }
            #expect(foto() == antes, "\(que)")
            try? FileManager.default.removeItem(at: lista)
        }
        try noSePuede("traer uno, con uno puesto") { _ = try Respaldo.importar(fuera, app: self.app, en: self.respaldos) }
        #expect(try Respaldo.importar(fuera, app: self.app, en: self.respaldos))
        for cual in [nil, self.deAntes.first] { try noSePuede("volver a uno, con uno puesto") { _ = try Respaldo.intercambiar(self.respaldos, app: self.app, con: cual) } }
        try FileManager.default.removeItem(at: self.suyo)
        for cual in [nil, self.deAntes.first] { try noSePuede("volver a uno, sin ninguno puesto") { _ = try Respaldo.intercambiar(self.respaldos, app: self.app, con: cual) } }
        try FileManager.default.removeItem(at: Respaldo.lugarDelDeAntes(self.respaldos, self.app))
        try noSePuede("traer uno, sin ninguno") { _ = try Respaldo.importar(fuera, app: self.app, en: self.respaldos) }
    }
    
    /// Guarda un día como lo hace la app, y lo confirma.
    private func guarda(_ dia: String) throws
    {
        try self.pon("Documents/notas.txt", dia)
        try self.respalda(dia)
        try self.confirma(dia)
    }
    
    /// Lo de siempre después de restaurar: el que volvió se borró, y solo queda uno de antes, de los que se guardan por si acaso. Lo pide y se arrepiente, cinco veces.
    /// Si se quedara en su lugar, como si lo siguiera esperando, cada vez se guardaría otro para siempre.
    @Test func arrepentirseSinOtroEnSuLugarTampocoDejaRastro() throws
    {
        try self.llenar()
        for vez in 1 ... 5
        {
            try self.dejaUnoPorSiAcaso("dudoso \(vez)")
            try self.guarda("normal \(vez)")
            var e = self.encargo()
            e.aEseDia = true
            let v = try Respaldo.restaurar(e)
            Respaldo.apuntarVuelta(self.respaldos, app: self.app, omitidos: v.omitidos)
            try Respaldo.quitar(self.respaldos, app: self.app)
            #expect(v.entera && !Respaldo.hay(self.respaldos, app: self.app))
            let dudoso = try #require(self.deAntes.first { self.lee("App/Documents/notas.txt", en: $0) == "dudoso \(vez)" })
            try Respaldo.desistir(Respaldo.intercambiar(self.respaldos, app: self.app, con: dudoso), self.respaldos, app: self.app)
            #expect(!Respaldo.hay(self.respaldos, app: self.app), "\(vez)")
        }
        #expect(self.deAntes.count <= 2, "\(self.enRespaldos)")
    }
    
    /// Pide el lunes, y vuelve. Después falla otra cosa, como la conexión al despedirse del ayudante. El martes ya solo está en su respaldo: si volviera a su lugar, el
    /// siguiente se lo llevaría sin decirlo.
    @Test(arguments: [false, true]) func siLoPedidoLlegoNoSeMueveAunqueFalleAlgoDespues(falla: Bool) throws
    {
        try self.llenar()
        try self.guarda("lunes")
        let lunes = self.sitio.appendingPathComponent("lunes")
        try FileManager.default.copyItem(at: self.suyo, to: lunes)
        try self.guarda("martes")
        try FileManager.default.copyItem(at: lunes, to: Respaldo.lugarDelDeAntes(self.respaldos, self.app))
        let pedido = try Respaldo.intercambiar(self.respaldos, app: self.app, con: #require(self.deAntes.first))
        var e = self.encargo()
        e.aEseDia = true
        Respaldo.apuntarVuelta(self.respaldos, app: self.app, omitidos: try Respaldo.restaurar(e).omitidos)
        if falla { try Respaldo.desistir(pedido, self.respaldos, app: self.app) } else { try Respaldo.quitar(self.respaldos, app: self.app) }
        #expect(self.lee("Documents/notas.txt") == "lunes")
        try self.guarda("miércoles")
        #expect(self.deAntes.map { self.lee("App/Documents/notas.txt", en: $0) } == ["martes"], "\(self.enRespaldos)")
    }
    
    /// Pidió volver a uno de antes, y AleStore se cerró sin llegar a devolverlo. El siguiente respaldo no se lleva el que había elegido.
    @Test(arguments: [true, false]) func elQueSeEligioNoSePierdeSiNoLlegoAVolver(conOtro: Bool) throws
    {
        try self.llenar()
        var e = self.encargo("lunes")
        e.cuando = Date(timeIntervalSinceNow: -5 * 86400)
        try self.pon("Documents/notas.txt", "lunes")
        _ = try Respaldo.respaldar(e)
        try self.confirma("lunes")
        let lunes = self.sitio.appendingPathComponent("lunes")
        try FileManager.default.copyItem(at: self.suyo, to: lunes)
        try self.pon("Documents/notas.txt", "martes")
        (e.pedido, e.cuando) = ("martes", Date(timeIntervalSinceNow: -4 * 86400))
        _ = try Respaldo.respaldar(e)
        try self.confirma("martes")
        // el del lunes se trae de fuera, y el del martes queda como el de antes
        try Respaldo.importar(lunes, app: self.app, en: self.respaldos)
        try Respaldo.intercambiar(self.respaldos, app: self.app)
        #expect(self.deAntes.map { self.lee("App/Documents/notas.txt", en: $0) } == ["lunes"])
        // ahora pide el del lunes, y ahí se corta. También si ya no había otro con el que cambiarlo
        if !conOtro { try Respaldo.quitar(self.respaldos, app: self.app) }
        #expect(Respaldo.hay(self.respaldos, app: self.app) == conOtro)
        try Respaldo.intercambiar(self.respaldos, app: self.app)
        for dia in ["miércoles", "jueves"]
        {
            try self.pon("Documents/notas.txt", dia)
            try self.respalda(dia)
            try self.confirma(dia)
            #expect(Set(self.deAntes.map { self.lee("App/Documents/notas.txt", en: $0) }) == (conOtro ? ["lunes", "martes"] : ["lunes"]) && self.lee("App/Documents/notas.txt", en: self.suyo) == dia, "\(dia): \(self.enRespaldos)")
        }
    }
    
    /// La fecha de un archivo dice cuál de dos es más nuevo, y hay apps que ordenan por ella. Va y vuelve con él.
    @Test func losArchivosVuelvenConSuFecha() throws
    {
        try self.llenar()
        let (notas, ayer) = (self.datos.appendingPathComponent("Documents/notas.txt"), Date(timeIntervalSince1970: 1_700_000_000))
        try FileManager.default.setAttributes([.modificationDate: ayer], ofItemAtPath: notas.path)
        try self.respalda()
        try self.vaciar()
        try self.restaura()
        #expect(try FileManager.default.attributesOfItem(atPath: notas.path)[.modificationDate] as? Date == ayer)
    }
    
    /// Un archivo que nunca se deja leer no le quita la protección a los demás: si a este respaldo le falta otro que el anterior sí tiene, el anterior se guarda.
    @Test func unoIncompletoNoTiraElQueTieneLoQueLeFalta() throws
    {
        for (r, que) in [("Documents/raro", "no se lee"), ("Documents/tesis", "tres años"), ("Documents/fotos/a.jpg", "foto")] { try self.pon(r, que) }
        try self.respalda(tolera: true, self.terco(alCopiar: { $0.lastPathComponent == "raro" }))
        try self.confirma()
        // le falta lo mismo de siempre: no se guarda nada de más
        try self.respalda("dos", tolera: true, self.terco(alCopiar: { $0.lastPathComponent == "raro" }))
        try self.confirma("dos")
        #expect(self.deAntes.isEmpty)
        try self.respalda("tres", tolera: true, self.terco(alCopiar: { ["raro", "tesis"].contains($0.lastPathComponent) }))
        try self.confirma("tres")
        try #require(self.deAntes.count == 1)
        #expect(self.lee("App/Documents/tesis", en: self.deAntes[0]) == "tres años" && self.lee("App/Documents/tesis", en: self.suyo) == nil)
    }
    
    // MARK: Una base de datos son varios archivos
    
    private static let partes = ["", "-wal", "-shm"]
    private func base(_ ruta: String, _ que: String, en: URL? = nil) throws { for x in Self.partes { try self.pon(ruta + x, que, en: en) } }
    private func lasDe(_ ruta: String, en: URL? = nil) -> [String?] { Self.partes.map { self.lee(ruta + $0, en: en) } }
    
    /// El respaldo no tiene bien el diario, porque otra app no dejó de escribir en él o porque se dañó. Con el de hoy, la base de aquel día se rompe: se quedan todos los de
    /// hoy, y se dicen todos.
    @Test(arguments: [true, false]) func unaBaseNoVuelveConElDiarioDeHoy(danado: Bool) throws
    {
        try self.llenar()
        try self.base("base.sqlite", "aquel día", en: self.grupo)
        final class Veces: @unchecked Sendable { var n = 0 }
        let (v, base, diario) = (Veces(), self.grupo.appendingPathComponent("base.sqlite"), self.grupo.appendingPathComponent("base.sqlite-wal"))
        // mientras se copia la base, su diario crece: en cada vuelta vuelve a ser otro
        let m = try self.respalda(tolera: !danado, danado ? nil : self.disco(copiar: { de, a in
            try FileManager.default.copyItem(at: de, to: a)
            if de == base { v.n += 1; try Data(String(repeating: "x", count: 20 + v.n).utf8).write(to: diario) }
        }))
        #expect(m.omitidos.map(\.ruta) == (danado ? [] : ["group.com.ejemplo/base.sqlite-wal"]))
        if danado { try self.pon("group.com.ejemplo/base.sqlite-wal", "otra cosa", en: self.suyo) }
        
        try self.base("base.sqlite", "hoy", en: self.grupo)
        try self.pon("numero", "8", en: self.grupo)
        let (datos, grupo) = (self.foto(self.datos), self.foto(self.grupo))
        let falla = self.falla { try self.restaura() }
        #expect(falla?.conTolera == true && Set(falla?.omitidos.map(\.ruta) ?? []).isSuperset(of: ["group.com.ejemplo/base.sqlite", "group.com.ejemplo/base.sqlite-shm"]), "\(falla?.explicacion ?? "")")
        #expect(self.foto(self.datos) == datos && self.foto(self.grupo) == grupo)
        let faltan = try self.restaura(tolera: true).filter(\.necesario).map(\.ruta)
        #expect(self.lasDe("base.sqlite", en: self.grupo) == ["hoy", "hoy", "hoy"] && self.lee("numero", en: self.grupo) == "7")
        #expect(Set(faltan) == Set(Self.partes.map { "group.com.ejemplo/base.sqlite" + $0 }) && faltan.count == 3, "\(faltan)")
        
        // en una app recién puesta no hay con qué mezclarla: vuelve lo que se tenga de ella
        try self.vaciar()
        try self.otraCarpeta()
        try self.restaura(tolera: true)
        let vuelta = self.lasDe("base.sqlite", en: self.grupo)
        #expect(vuelta[0] == "aquel día" && vuelta[2] == "aquel día" && (danado ? vuelta[1] == nil : vuelta[1]?.hasPrefix("x") == true), "\(vuelta)")
    }
    
    /// Quien la tenía abierta la cierra mientras se copia: su diario se junta con ella y desaparece. Al respaldo no le falta nada, y vuelve sin el de hoy.
    @Test func unDiarioQueDesapareceMientrasSeCopiaNoFalta() throws
    {
        try self.llenar()
        try self.base("base.sqlite", "abierta", en: self.grupo)
        final class Veces: @unchecked Sendable { var n = 0 }
        let (v, grupo) = (Veces(), self.grupo)
        let m = try self.respalda(self.disco(copiar: { de, a in
            try FileManager.default.copyItem(at: de, to: a)
            guard de == grupo.appendingPathComponent("base.sqlite"), v.n == 0 else { return }
            v.n = 1
            try Data("cerrada, con todo".utf8).write(to: de)
            for x in ["-wal", "-shm"] { try FileManager.default.removeItem(at: grupo.appendingPathComponent("base.sqlite" + x)) }
        }))
        #expect(m.omitidos.isEmpty && v.n == 1, "\(m.omitidos)")
        try self.base("base.sqlite", "hoy", en: self.grupo)
        let (faltan, vuelta) = (try self.restaura(), self.lasDe("base.sqlite", en: self.grupo))
        #expect(faltan.isEmpty && vuelta == ["cerrada, con todo", nil, nil], "\(faltan) \(vuelta)")
    }
    
    /// iOS no deja mover la base: su diario, que ya había cambiado, vuelve a ser el de hoy.
    @Test func unaBaseQueNoSeDejaMoverNoQuedaConOtroDiario() throws
    {
        try self.llenar()
        try self.base("Documents/base.sqlite", "aquel día")
        try self.pon("Documents/raro", "no se lee")
        // con algo que no está en el respaldo, Documents no cambia de una vez
        try self.respalda(tolera: true, self.terco(alCopiar: { $0.lastPathComponent == "raro" }))
        for cual in Self.partes
        {
            try self.base("Documents/base.sqlite", "hoy")
            try self.pon("Documents/notas.txt", "hoy")
            let disco = self.terco(alMover: { de, _ in de.path.hasSuffix("Documents/base.sqlite" + cual) && !de.path.contains("/nuevo/") })
            let datos = self.foto(self.datos)
            #expect(self.falla { try self.restaura(disco) }?.conTolera == true && self.foto(self.datos) == datos)
            let faltan = try self.restaura(tolera: true, disco).filter { $0.nuncaEstuvo != true }.map(\.ruta)
            #expect(self.lasDe("Documents/base.sqlite") == ["hoy", "hoy", "hoy"] && self.lee("Documents/notas.txt") == "hola", "\(cual)")
            #expect(Set(faltan) == Set(Self.partes.map { "App/Documents/base.sqlite" + $0 }), "\(cual): \(faltan)")
        }
    }
    
    /// En las cachés se queda lo que no estaba ese día. El diario de una base que sí vuelve, no.
    @Test func enLasCachesTampocoQuedaElDiarioDeOtraBase() throws
    {
        for (r, que) in [("Library/Caches/c.db", "aquel día"), ("Library/Caches/raro", "no se lee")] { try self.pon(r, que) }
        try self.respalda(self.terco(alCopiar: { $0.lastPathComponent == "raro" }))
        try self.base("Library/Caches/c.db", "hoy")
        try self.pon("Library/Caches/nueva.tmp", "hoy")
        try self.restaura()
        #expect(self.lasDe("Library/Caches/c.db") == ["aquel día", nil, nil] && self.lee("Library/Caches/nueva.tmp") == "hoy" && self.lee("Library/Caches/raro") == "no se lee")
    }
    
    // MARK: Lo que no se está quieto
    
    /// Otra app reescribe dos archivos en cada vuelta, y a la última uno no se deja leer. Falta ese, y se dice: no es que el respaldo esté dañado. Si ya no está, no
    /// falta nada.
    @Test(arguments: [true, false]) func unArchivoQueNoParaYDesapareceNoLoEstropea(desaparece: Bool) throws
    {
        try self.llenar()
        final class Veces: @unchecked Sendable { var n = 0 }
        let (v, diario, otro) = (Veces(), self.grupo.appendingPathComponent("j-journal"), self.grupo.appendingPathComponent("zz"))
        for x in [diario, otro] { try Data("0".utf8).write(to: x) }
        // cada uno cambia mientras se copia el otro: su copia es buena, y a la vuelta siguiente ya es otro
        let disco = self.disco(copiar: { de, a in
            if de == diario { v.n += 1 }
            if de == diario, v.n > 3
            {
                if desaparece { try? FileManager.default.removeItem(at: diario) }
                throw CocoaError(.fileReadNoPermission)
            }
            try FileManager.default.copyItem(at: de, to: a)
            if de == diario || (de == otro && !(desaparece && v.n > 3)) { try Data(String(repeating: "x", count: 30 + v.n * 2 + (de == otro ? 1 : 0)).utf8).write(to: de == diario ? otro : diario) }
        })
        var m: Respaldo.Manifiesto?
        let falla = self.falla { m = try self.respalda(disco) }
        #expect(v.n > 3)
        if desaparece { #expect(m?.omitidos.isEmpty == true && m?.fichas.contains { $0.ruta.hasSuffix("j-journal") } == false && self.lee("group.com.ejemplo/zz", en: self.suyo) != nil, "\(falla?.explicacion ?? "") \(m?.omitidos ?? [])") }
        else { #expect(falla?.motivo == .incompleto && falla?.conTolera == true && falla?.omitidos.filter(\.necesario).map(\.ruta) == ["group.com.ejemplo/j-journal"], "\(falla?.explicacion ?? "")") }
    }
    
    /// Otra app aparta un archivo un momento, justo cuando le toca, y lo vuelve a poner con su fecha de antes. Parece que no cambió nada, pero no se había copiado.
    @Test func unoQueSeFueYVolvioTambienEntra() throws
    {
        try self.llenar()
        final class Veces: @unchecked Sendable { var n = 0 }
        let (v, suyo, aparte) = (Veces(), self.grupo.appendingPathComponent("numero"), self.sitio.appendingPathComponent("aparte"))
        let m = try self.respalda(self.disco(copiar: { de, a in
            if de == suyo, v.n == 0 { v.n = 1; try FileManager.default.moveItem(at: suyo, to: aparte) }
            if de == suyo, !Respaldo.existe(suyo) { throw CocoaError(.fileNoSuchFile) }
            try FileManager.default.copyItem(at: de, to: a)
            if v.n == 1, de.lastPathComponent == "a.tmp" { v.n = 2; try FileManager.default.moveItem(at: aparte, to: suyo) }
        }))
        #expect(v.n == 2 && m.omitidos.isEmpty && self.lee("group.com.ejemplo/numero", en: self.suyo) == "7", "\(m.omitidos)")
    }
    
    // MARK: Lo que detenía sin motivo
    
    /// Mirar el respaldo en un ordenador deja archivos suyos en cada carpeta. Los que la app tuviera de verdad siguen siendo de ella.
    @Test func loQueDejaUnOrdenadorNoEstropeaUnRespaldo() throws
    {
        try self.llenar()
        try self.pon("Documents/.config/.DS_Store", "este es de la app")
        try self.respalda()
        let copia = self.sitio.appendingPathComponent("en el Mac")
        try FileManager.default.copyItem(at: self.suyo, to: copia)
        for x in [".DS_Store", "App/.DS_Store", "App/Documents/._notas.txt", "App/Documents/Thumbs.db", "App/Library/desktop.ini", "group.com.ejemplo/.DS_Store", "App/__MACOSX/algo"] { try self.pon(x, "del ordenador", en: copia) }
        try Respaldo.quitar(self.respaldos, app: self.app)
        #expect(try Respaldo.importar(copia, app: self.app, en: self.respaldos))
        #expect(self.lee("App/Documents/.config/.DS_Store", en: self.suyo) == "este es de la app" && !Respaldo.existe(self.suyo.appendingPathComponent("App/Documents/Thumbs.db")))
        // lo demás que sobre sigue siendo un respaldo cambiado
        try self.pon("App/Documents/otra.txt", "no es de nadie", en: copia)
        #expect(self.motivo { try Respaldo.importar(copia, app: self.app, en: self.respaldos) } == .danado)
    }
    
    /// Un programa que no guarda enlaces ni carpetas vacías: la que solo tenía un enlace se rehace antes que él.
    @Test func unaCarpetaConSoloUnEnlaceSeRehace() throws
    {
        try self.pon("Documents/n.txt", "hola")
        try FileManager.default.createDirectory(at: self.datos.appendingPathComponent("Documents/solo"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: self.datos.appendingPathComponent("Documents/solo/l").path, withDestinationPath: "../n.txt")
        try self.respalda()
        let copia = self.sitio.appendingPathComponent("rehecho")
        try FileManager.default.copyItem(at: self.suyo, to: copia)
        try FileManager.default.removeItem(at: copia.appendingPathComponent("App/Documents/solo"))
        #expect(try Respaldo.importar(copia, app: self.app, en: self.respaldos) && self.lee("App/Documents/solo/l", en: self.suyo) == "hola")
    }
    
    /// Quedó algo por deshacer en un grupo, y la app ya no lo tiene. Nunca habrá dónde devolverlo: se pregunta una vez, y se puede seguir.
    @Test func unGrupoQueYaNoEstaNoLaDejaAtascada() throws
    {
        try self.llenar()
        try self.respalda()
        try self.pon("numero", "8", en: self.grupo)
        // se corta justo después de cambiar lo del grupo
        final class Apagado: @unchecked Sendable { var ya = false }
        let (apagado, numero) = (Apagado(), self.grupo.appendingPathComponent("numero"))
        _ = try? self.restaura(self.disco(mover: { de, a in
            if apagado.ya { throw CocoaError(.fileWriteUnknown) }
            try FileManager.default.moveItem(at: de, to: a)
            if a == numero { apagado.ya = true; throw CocoaError(.fileWriteUnknown) }
        }, borrar: { if apagado.ya { throw CocoaError(.fileWriteUnknown) }; try FileManager.default.removeItem(at: $0) }))
        try #require(apagado.ya && Respaldo.existe(self.taller))
        try self.pon("de la otra", "x", en: self.grupo)
        try FileManager.default.removeItem(at: self.grupo)
        var sin = self.encargo("dos")
        sin.raices.removeAll { $0.ruta == "group.com.ejemplo" }
        #expect(self.falla { _ = try Respaldo.respaldar(sin) }?.conTolera == true)
        sin.comoHoy = true
        #expect(try Respaldo.respaldar(sin).completo && !Respaldo.existe(self.taller))
    }
    
    /// A una carpeta de solo lectura el disco no la deja cambiar de sitio.
    @Test func unaCarpetaDeSoloLecturaTambienVuelve() throws
    {
        try self.pon("Documents/paquete/a", "aquel día")
        try self.pon("Documents/raro", "no se lee")
        try self.respalda(tolera: true, self.terco(alCopiar: { $0.lastPathComponent == "raro" }))
        try self.pon("Documents/paquete/a", "hoy")
        let paquete = self.datos.appendingPathComponent("Documents/paquete")
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: paquete.path)
        // las pruebas corren como administrador, que sí podría. A los demás el disco no les deja mover una carpeta así, ni sacar o meter nada en ella
        let cerrada = { @Sendable (x: URL) in ((try? FileManager.default.attributesOfItem(atPath: x.path))?[.posixPermissions] as? NSNumber)?.intValue == 0o555 }
        let noDeja = { @Sendable (de: URL, a: URL) in [de, de.deletingLastPathComponent(), a.deletingLastPathComponent()].contains(where: cerrada) }
        // si algo falla después, vuelve con sus permisos
        try self.pon("Library/otra.txt", "hoy")
        #expect(throws: (any Error).self) { try self.restaura(self.terco(alMover: { de, a in de.lastPathComponent == "otra.txt" || noDeja(de, a) })) }
        #expect(self.lee("Documents/paquete/a") == "hoy" && cerrada(paquete))
        try self.restaura(self.terco(alMover: noDeja))
        #expect(self.lee("Documents/paquete/a") == "aquel día" && !Respaldo.existe(self.taller))
    }
    
    /// Deja el respaldo como si ese día iOS no hubiera dejado mirar Documents: la carpeta está, sin nada dentro. Al administrador no se le niega ninguna.
    private func sinPoderMirarDocuments() throws
    {
        var m = try #require(try Respaldo.manifiesto(de: self.suyo))
        m.fichas.removeAll { $0.ruta.hasPrefix("App/Documents/") }
        m.omitidos.append(.init(ruta: "App/Documents", porque: "iOS no lo permite", necesario: true))
        m.sello = m.suSello()
        let guardada = self.suyo.appendingPathComponent("App/Documents")
        try FileManager.default.removeItem(at: guardada)
        try FileManager.default.createDirectory(at: guardada, withIntermediateDirectories: true)
        try JSONEncoder().encode(m).write(to: self.suyo.appendingPathComponent(Respaldo.archivoDelManifiesto))
    }
    
    /// Lo que había dentro solo está en el respaldo anterior.
    @Test func siNoSeDejoMirarUnaCarpetaSeGuardaElAnterior() throws
    {
        try self.llenar()
        try self.respalda()
        try self.confirma()
        try self.respalda("dos")
        try self.sinPoderMirarDocuments()
        try self.confirma("dos")
        try #require(self.deAntes.count == 1)
        #expect(self.lee("App/Documents/notas.txt", en: self.deAntes[0]) == "hola")
    }
    
    /// El día del respaldo no se dejó mirar Documents, y la persona lo aceptó así. Al restaurar se queda la de hoy, no una vacía.
    @Test func unaCarpetaQueNuncaSePudoMirarSeQuedaEntera() throws
    {
        try self.llenar()
        try self.respalda()
        try self.sinPoderMirarDocuments()
        try self.pon("Documents/notas.txt", "de hoy")
        try self.pon("Library/Preferences/com.ejemplo.plist", "de hoy")
        let documentos = self.foto(self.datos.appendingPathComponent("Documents"))
        let faltaron = try self.restaura()
        #expect(self.foto(self.datos.appendingPathComponent("Documents")) == documentos && self.lee("Library/Preferences/com.ejemplo.plist") == "ajustes")
        #expect(faltaron.contains { $0.ruta == "App/Documents" && $0.nuncaEstuvo == true })
    }
    
    /// Donde la app tiene una carpeta con algo que el respaldo no tiene, el respaldo trae un archivo. Se queda la carpeta, y se dice.
    @Test func unArchivoNoQuitaUnaCarpetaConAlgoUnico() throws
    {
        try self.llenar()
        try self.pon("Documents/cosa", "era un archivo")
        try self.respalda()
        try self.envejecer(self.suyo)
        try FileManager.default.removeItem(at: self.datos.appendingPathComponent("Documents/cosa"))
        try self.pon("Documents/cosa/.llave", "solo está aquí")
        let ahora = self.foto(self.datos)
        let e = #expect(throws: Respaldo.Falla.self) { try self.restaura() }
        #expect(e?.motivo == .noVolvio && e?.conTolera == true && e?.omitidos.contains { $0.ruta == "App/Documents/cosa" && $0.necesario } == true && self.foto(self.datos) == ahora)
        try self.restaura(tolera: true)
        #expect(self.lee("Documents/cosa/.llave") == "solo está aquí" && self.lee("Documents/notas.txt") == "hola")
    }
    
    /// Algo falla, y justo entonces el plan no se deja leer. Lo apartado es lo único que queda de hoy: no se borra, y se dice que no se sabe.
    @Test func conElPlanIlegibleNoSeBorraNada() throws
    {
        try self.llenar()
        try self.respalda()
        try self.pon("Documents/notas.txt", "de hoy")
        final class Veces: @unchecked Sendable { var n = 0 }
        let (v, plan) = (Veces(), self.taller.appendingPathComponent("1/plan.json"))
        #expect(throws: (any Error).self) { try self.restaura(self.disco(mover: { de, a in
            v.n += 1
            if v.n >= 7
            {
                try Data("{".utf8).write(to: plan)
                throw CocoaError(.fileWriteUnknown)
            }
            try FileManager.default.moveItem(at: de, to: a)
        })) }
        let apartado = { self.foto(self.taller).filter { $0.key.contains("/antes/") } }, habia = apartado()
        let sale = self.deshace()
        #expect(!habia.isEmpty && sale.despues.map(\.ruta) == ["App"] && apartado() == habia, "\(habia.count), \(sale)")
        // un respaldo lo pregunta, y otra restauración va encima
        #expect(self.motivo { try self.respalda("dos") } == .noVolvio && apartado() == habia)
        try self.restaura()
        #expect(self.lee("Documents/notas.txt") == "hola" && !Respaldo.existe(self.taller))
    }
    
    /// Nadie tocó nada después del corte. Un archivo con fecha de mañana, o lo que quedara de una compilación de prueba con el plan suelto, no lo pueden confundir.
    @Test func laHoraNoDiceSiAlguienEscribio() throws
    {
        for paso in 4 ... 14
        {
            try self.vaciar()
            try self.llenar()
            try self.respalda()
            try self.pon("Documents/notas.txt", "de hoy")
            for (r, horas) in [("Library/Application Support/partida.sav", 24.0), ("Documents/notas.txt", -24 * 365)]
            {
                try self.pon(r, "de hoy")
                try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: 3600 * horas)], ofItemAtPath: self.datos.appendingPathComponent(r).path)
            }
            let ahora = self.foto(self.datos), v = Apagon(en: paso)
            _ = try? self.restaura(v.disco)
            try #require(v.muerto)
            let sale = self.deshace()
            #expect(sale.pendientes.isEmpty && sale.despues.isEmpty && self.foto(self.datos) == ahora, "\(paso): \(sale.despues)")
        }
        try self.pon("Library/.alestore-restauracion/plan.json", "{}")
        try self.pon("Library/.alestore-restauracion/antes/0/notas.txt", "lo único que queda")
        #expect(!self.deshace().despues.isEmpty && self.lee("Library/.alestore-restauracion/antes/0/notas.txt") == "lo único que queda")
    }
    
    /// Con varios guardados se elige cualquiera, haya o no uno de ahora, y falte o no el primero de los de antes. Nunca se pierde ninguno.
    @Test func seEligeCualquieraDeLosDeAntes() throws
    {
        for conActual in [true, false]
        {
            for conPrimero in [true, false]
            {
                for elegido in 1 ... 3
                {
                    try? FileManager.default.removeItem(at: self.respaldos)
                    func pon(_ nombre: String, _ que: String) throws
                    {
                        let x = self.respaldos.appendingPathComponent(nombre + "/App")
                        try FileManager.default.createDirectory(at: x, withIntermediateDirectories: true)
                        try Data(que.utf8).write(to: x.appendingPathComponent("cual"))
                    }
                    func enOrden() -> [String?] { self.deAntes.map { self.lee("App/cual", en: $0) } }
                    func hay() -> [String] { ((try? FileManager.default.contentsOfDirectory(at: self.respaldos, includingPropertiesForKeys: nil)) ?? []).compactMap { try? String(contentsOf: $0.appendingPathComponent("App/cual"), encoding: .utf8) }.sorted() }
                    if conActual { try pon(self.app, "el de ahora") }
                    for n in (conPrimero ? 1 : 2) ... 4 { try pon(self.app + (n == 1 ? ".bak" : ".bak.\(n)"), "el \(n)") }
                    let (antes, orden, los) = (hay(), enOrden(), Respaldo.deAntes(self.respaldos, app: self.app).map(\.sitio))
                    let cual = try String(contentsOf: los[elegido - 1].appendingPathComponent("App/cual"), encoding: .utf8)
                    let caso = "\(conActual) \(conPrimero) \(elegido)"
                    let pedido = try Respaldo.intercambiar(self.respaldos, app: self.app, con: los[elegido - 1])
                    #expect(self.lee("App/cual", en: self.suyo) == cual && hay() == antes, "\(caso)")
                    // si se arrepiente, cada uno vuelve a su sitio. Sin uno de ahora puede cambiar el orden de los que esperan detrás, pero no cuál es el primero
                    try Respaldo.desistir(pedido, self.respaldos, app: self.app)
                    #expect(self.lee("App/cual", en: self.suyo) == (conActual ? "el de ahora" : nil) && hay() == antes, "\(caso)")
                    #expect(conActual ? enOrden() == orden : enOrden().first == orden.first, "\(caso): \(enOrden())")
                    try Respaldo.intercambiar(self.respaldos, app: self.app, con: #require(self.deAntes.first { self.lee("App/cual", en: $0) == cual }))
                    guard conActual else { continue }
                    try Respaldo.intercambiar(self.respaldos, app: self.app)
                    #expect(self.lee("App/cual", en: self.suyo) == "el de ahora" && hay() == antes, "\(caso)")
                }
            }
        }
    }
    
    /// Para elegir uno de antes se enseña el día en que se hizo, también si se trajo hoy de fuera.
    @Test func elDiaEsElDeCuandoSeHizo() throws
    {
        try self.llenar()
        var e = self.encargo()
        e.cuando = Date(timeIntervalSince1970: 1_700_000_000)
        _ = try Respaldo.respaldar(e)
        let fuera = self.sitio.appendingPathComponent("fuera")
        try FileManager.default.copyItem(at: self.suyo, to: fuera)
        for _ in 1 ... 2 { try Respaldo.importar(fuera, app: self.app, en: self.respaldos) }
        #expect(Respaldo.deAntes(self.respaldos, app: self.app).map(\.dia) == [e.cuando])
        // uno de antes de las listas: el de su carpeta
        let bak = Respaldo.lugarDelDeAntes(self.respaldos, self.app)
        for x in try FileManager.default.contentsOfDirectory(atPath: bak.path) where x != "App" { try FileManager.default.removeItem(at: bak.appendingPathComponent(x)) }
        #expect(Respaldo.deAntes(self.respaldos, app: self.app).first?.dia.map { $0 > Date(timeIntervalSinceNow: -3600) } == true)
    }
    
    // MARK: Lo que se podía quitar sin que nadie lo notara
    
    /// Un disco que dice que copió y escribió otra cosa.
    @Test func laCopiaSeComparaConElOriginal() throws
    {
        try self.llenar()
        let e = #expect(throws: Respaldo.Falla.self) { try self.respalda(self.disco(copiar: { de, a in
            if de.lastPathComponent == "notas.txt" { try Data("hol?".utf8).write(to: a) } else { try FileManager.default.copyItem(at: de, to: a) }
        })) }
        #expect(e?.motivo == .incompleto && e?.omitidos.map(\.ruta) == ["App/Documents/notas.txt"])
    }
    
    /// Entre copiar y terminar, algo cambia en el disco. El respaldo se vuelve a leer antes de darlo por hecho.
    @Test func antesDeDarloPorHechoSeVuelveALeer() throws
    {
        try self.llenar()
        try self.respalda()
        let bueno = self.foto(self.suyo)
        var malo = self.disco()
        malo.escribir = { d, x in
            try Data("roto".utf8).write(to: x.deletingLastPathComponent().appendingPathComponent("App/Documents/notas.txt"))
            try d.write(to: x)
        }
        #expect(self.motivo { try self.respalda("dos", malo) } != nil && self.foto(self.suyo) == bueno)
    }
    
    /// Un disco que dice que movió un archivo y no lo movió.
    @Test func alRestaurarSeMiraQueTodoEsteEnSuSitio() throws
    {
        try self.llenar()
        try self.respalda()
        try self.pon("Documents/base.sqlite", "de hoy")
        let ahora = self.foto(self.datos)
        #expect(self.motivo { try self.restaura(self.disco(mover: { de, a in
            if de.path.contains("/nuevo/"), de.lastPathComponent == "base.sqlite" { return }
            try FileManager.default.moveItem(at: de, to: a)
        })) } == .noVolvio)
        #expect(self.foto(self.datos) == ahora)
    }
    
    @Test func unoSinListaTampocoMeteEnlacesQueSeSalen() throws
    {
        try self.llenar()
        try self.respalda()
        try self.envejecer(self.suyo)
        for (nombre, a) in [("fuera", "/etc"), ("arriba", "../../../../etc"), ("dentro", "notas.txt")] { try FileManager.default.createSymbolicLink(atPath: self.suyo.appendingPathComponent("App/Documents/" + nombre).path, withDestinationPath: a) }
        try self.restaura()
        let hay = self.foto(self.datos.appendingPathComponent("Documents"))
        #expect(hay["dentro"] == "-> notas.txt" && hay["fuera"] == nil && hay["arriba"] == nil)
    }
    
    /// Terminar es un solo paso: cuando se empieza a borrar lo apartado ya no hay plan que deshacer, y lo que no se deje borrar no detiene lo que sigue.
    @Test func terminarEsUnSoloPaso() throws
    {
        try self.llenar()
        try self.respalda()
        for vuelta in 1 ... 3
        {
            try self.pon("Documents/notas.txt", "de la vuelta \(vuelta)")
            // lo apartado no se deja borrar, como una carpeta de solo lectura
            try self.restaura(self.disco(borrar: { x in
                #expect(!Respaldo.existe(self.taller))
                throw CocoaError(.fileWriteNoPermission)
            }))
            let quedan = try FileManager.default.contentsOfDirectory(atPath: self.datos.appendingPathComponent("Library").path).filter { $0.hasPrefix(".alestore") }
            #expect(self.lee("Documents/notas.txt") == "hola" && quedan.count == vuelta, "\(quedan)")
        }
        // no entran en el respaldo, y en cuanto se puede se van
        let m = try self.respalda("dos")
        #expect(m.completo && !m.fichas.contains { $0.ruta.contains(".alestore") })
        #expect(try FileManager.default.contentsOfDirectory(atPath: self.datos.appendingPathComponent("Library").path).filter { $0.hasPrefix(".alestore") }.isEmpty)
    }
    
    // MARK: Lo que el ayudante deja dicho
    
    @Test func elLatidoDiceSiSigueVivo() async throws
    {
        #expect(!Respaldo.enMarcha(self.respaldos, app: self.app))
        let l = Respaldo.Latido(pedido: "uno", self.respaldos, app: self.app, cada: 0.02)
        l.avanza(3, 10)
        try await Task.sleep(nanoseconds: 200_000_000)
        let va = try #require(Respaldo.resultado(self.respaldos, app: self.app))
        #expect(va.pedido == "uno" && !va.terminado && va.hechos == 3 && va.total == 10 && Respaldo.enMarcha(self.respaldos, app: self.app))
        l.termina(codigo: "BACKUP-001", mensaje: "falta", omitidos: [.init(ruta: "a", porque: "b", necesario: true)], conTolera: true)
        try await Task.sleep(nanoseconds: 100_000_000)
        // después de terminar no vuelve a latir encima
        let fin = try #require(Respaldo.resultado(self.respaldos, app: self.app))
        #expect(fin.terminado && fin.codigo == "BACKUP-001" && fin.conTolera && fin.omitidos.count == 1 && !Respaldo.enMarcha(self.respaldos, app: self.app))
        // uno que dejó de latir hace rato está muerto, no trabajando
        var x = Respaldo.Resultado(pedido: "dos", terminado: false)
        x.latido -= 60
        Respaldo.dejar(x, self.respaldos, app: self.app)
        #expect(!Respaldo.enMarcha(self.respaldos, app: self.app))
    }
    
    /// Una app desactivada que se instala de nuevo sin pasar por «Activar» entra vacía. Respaldarla ahora guardaría esa app vacía sobre lo único que queda.
    @Test func laMarcaDeSinDevolverSoloValeConRespaldo() throws
    {
        try Respaldo.marcarSinDevolver(self.respaldos, app: self.app)
        #expect(!Respaldo.sinDevolver(self.respaldos, app: self.app))
        try self.llenar()
        try self.respalda()
        #expect(Respaldo.sinDevolver(self.respaldos, app: self.app))
        Respaldo.quitarMarca(self.respaldos, app: self.app)
        #expect(!Respaldo.sinDevolver(self.respaldos, app: self.app))
    }
    
    @Test func elCambioDeUnoPorOtroNoDejaHuecos() throws
    {
        try self.llenar()
        try self.respalda()
        try self.confirma()
        let bueno = self.foto(self.suyo)
        for cual in 1 ... 2
        {
            final class Veces: @unchecked Sendable { var n = 0 }
            let v = Veces()
            #expect(throws: (any Error).self) { try self.respalda(self.disco(mover: { de, a in
                v.n += 1
                if v.n == cual { throw CocoaError(.fileWriteUnknown) }
                try FileManager.default.moveItem(at: de, to: a)
            })) }
            #expect(self.foto(self.suyo) == bueno, "movimiento \(cual)")
        }
    }
    
    // MARK: Apagones de verdad: otro proceso que se mata a sí mismo
    
    /// Lanza el programa que se apaga en un movimiento. Devuelve si llegó al final.
    private func corte(_ que: String, en cual: Int, datos: URL? = nil) throws -> (bien: Bool, dice: String)
    {
        let p = Process(), salida = Pipe()
        p.executableURL = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent().appendingPathComponent("corte")
        p.arguments = [que, self.app, (datos ?? self.datos).path, self.respaldos.path, "\(cual)"]
        p.standardOutput = salida
        try p.run()
        let dice = String(decoding: salida.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        p.waitUntilExit()
        return (p.terminationReason == .exit && p.terminationStatus == 0, dice)
    }
    
    @Test func unApagonAlRespaldarNuncaDejaSinRespaldo() throws
    {
        try self.llenar()
        let primero = try self.corte("respaldar", en: 0)
        #expect(primero.bien)
        var apagones = 0
        for cual in 1 ... 200
        {
            let viejo = try #require(self.lee("\(self.app)/App/Documents/notas.txt", en: self.respaldos))
            try self.pon("Documents/notas.txt", "vez \(cual)")
            let x = try self.corte("respaldar", en: cual)
            apagones += x.bien ? 0 : 1
            // al arrancar otra vez se arregla solo, y hay uno entero: el de antes o el nuevo
            Respaldo.recuperar(self.respaldos, app: self.app)
            try Respaldo.comprobar(self.suyo, app: self.app)
            #expect([viejo, "vez \(cual)"].contains(self.lee("\(self.app)/App/Documents/notas.txt", en: self.respaldos)), "movimiento \(cual)")
            if x.bien { break }
        }
        #expect(apagones >= 20, "\(apagones)")
        #expect(try FileManager.default.contentsOfDirectory(atPath: self.respaldos.appendingPathComponent(".en-curso").path).isEmpty)
    }
    
    /// Cambiar el que hay por el de antes, o traer uno de fuera, son varios cambios de nombre. Se apague donde se apague, al volver están los dos que había, o los dos
    /// que tenía que haber.
    @Test func unApagonAlIntercambiarOImportarNoCuestaNinguno() throws
    {
        try self.llenar()
        let fuera = self.sitio.appendingPathComponent("fuera"), bak = Respaldo.lugarDelDeAntes(self.respaldos, self.app), (inicio, copia) = (self.sitio.appendingPathComponent("inicio"), self.sitio.appendingPathComponent("copia"))
        for x in ["traído", "de antes", "el que hay"]
        {
            try self.pon("Documents/notas.txt", x)
            try self.respalda(x)
            try self.confirma(x)
            if x == "traído" { try FileManager.default.moveItem(at: self.suyo, to: fuera) }
            if x == "de antes" { try FileManager.default.moveItem(at: self.suyo, to: bak) }
        }
        func cambia(_ a: URL, por b: URL) throws
        {
            if Respaldo.existe(a) { try FileManager.default.removeItem(at: a) }
            try FileManager.default.copyItem(at: b, to: a)
        }
        try cambia(inicio, por: self.respaldos)
        let notas = { [self.suyo, bak].map { self.lee("App/Documents/notas.txt", en: $0) ?? "nada" } }
        for (que, conLista) in [("intercambiar", true), ("intercambiar", false), ("importar", true)]
        {
            try cambia(self.respaldos, por: inicio)
            // uno viejo no se puede comprobar, y antes se tomaba por un cambio a medias y se borraba
            if !conLista { try self.envejecer(bak) }
            let (antes, despues) = (["el que hay", "de antes"], que == "importar" ? ["traído", "el que hay"] : ["de antes", "el que hay"])
            try cambia(copia, por: self.respaldos)
            var (apagones, vistos) = (0, Set<[String]>())
            for cual in 1 ... 100
            {
                let x = try self.corte(que, en: cual, datos: fuera)
                Respaldo.recuperar(self.respaldos, app: self.app)
                vistos.insert(notas())
                #expect([antes, despues].contains(notas()), "\(que), movimiento \(cual): \(notas())")
                #expect(Set(self.enRespaldos).subtracting([".a-medias." + self.app]) == [".en-curso", self.app, self.app + ".bak"], "\(que), movimiento \(cual)")
                // y si el que entra ya está en su lugar, también está apuntado que no se puede ir solo
                #expect(notas() == antes || self.lee(".a-medias." + self.app, en: self.respaldos)?.contains(que == "importar" ? "traido" : "falta") == true, "\(que), movimiento \(cual)")
                for y in [self.suyo, bak] where conLista { #expect(throws: Never.self, "\(que), movimiento \(cual)") { try Respaldo.comprobar(y, app: self.app) } }
                try cambia(self.respaldos, por: copia)
                if x.bien { break }
                apagones += 1
            }
            #expect(apagones >= 6 && vistos == [antes, despues], "\(que): \(apagones), \(vistos)")
        }
    }
    
    @Test func unApagonAlRestaurarNoMezclaLosDatos() throws
    {
        try self.llenar()
        #expect(try self.corte("respaldar", en: 0).bien)
        let deAhora = { for x in ["Documents/notas.txt", "Documents/base.sqlite", "Documents/base.sqlite-wal", "Library/Preferences/com.ejemplo.plist"] { try self.pon(x, "de ahora") } }
        try deAhora()
        let (ahora, copia) = (self.foto(self.datos), self.foto(self.respaldos))
        var (apagones, otras) = (0, [Int: [String: String]]())
        for cual in 1 ... 400
        {
            let x = try self.corte("restaurar", en: cual)
            #expect(self.foto(self.respaldos) == copia, "movimiento \(cual)")
            if x.bien { break }
            apagones += 1
            self.deshace()
            if self.foto(self.datos) != ahora
            {
                otras[cual] = self.foto(self.datos)
                try deAhora()
                #expect(self.foto(self.datos) == ahora, "movimiento \(cual)")
            }
        }
        // o como estaba, o todo restaurado (si se apagó cuando solo faltaba recoger). Nunca una mezcla
        let vuelta = self.foto(self.datos)
        #expect(!otras.isEmpty && otras.count < 10 && otras.values.allSatisfy { $0 == vuelta }, "\(otras.keys.sorted())")
        #expect(apagones > 20 && self.lee("Documents/notas.txt") == "hola" && self.lee("Documents/base.sqlite") == "tabla" && self.lee("Documents/base.sqlite-wal") == nil, "\(apagones)")
    }
    
    /// Se apagó restaurando, y lo siguiente que se pide es otro respaldo: primero se deshace lo que quedó a medias. Guardar la mezcla sería perder las dos cosas.
    @Test func respaldarDeshaceAntesUnaRestauracionCortada() throws
    {
        try self.llenar()
        #expect(try self.corte("respaldar", en: 0).bien)
        let guardado = self.foto(self.datos)
        var mezclas = 0
        for cual in stride(from: 1, to: 200, by: 3)
        {
            for x in ["Documents/notas.txt", "Documents/base.sqlite", "Library/Preferences/com.ejemplo.plist"] { try self.pon(x, "de ahora") }
            let ahora = self.foto(self.datos)
            if try self.corte("restaurar", en: cual).bien { break }
            if ![ahora, guardado].contains(self.foto(self.datos)) { mezclas += 1 }
            try self.respalda("despues \(cual)")
            #expect([ahora, guardado].contains(self.foto(self.datos)) && !FileManager.default.fileExists(atPath: self.taller.path), "movimiento \(cual)")
            let hecho = try Respaldo.comprobar(self.suyo, app: self.app)
            #expect(hecho.pedido == "despues \(cual)", "movimiento \(cual)")
            // y se vuelve al respaldo del principio para el corte siguiente
            try self.confirma("despues \(cual)")
            try self.vaciar()
            try self.llenar()
            #expect(try self.corte("respaldar", en: 0).bien)
        }
        #expect(mezclas > 3, "\(mezclas)")
    }
}
