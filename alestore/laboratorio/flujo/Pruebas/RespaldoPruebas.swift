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
    
    private func disco(copiar: @escaping @Sendable (URL, URL) throws -> Void = { try FileManager.default.copyItem(at: $0, to: $1) }, mover: @escaping @Sendable (URL, URL) throws -> Void = { try FileManager.default.moveItem(at: $0, to: $1) },
                       libre: Int64? = nil, clona: Bool = false) -> Respaldo.Disco
    {
        var x = Respaldo.Disco()
        (x.copiar, x.mover, x.espera) = (copiar, mover, {})
        if let libre { x.libre = { _ in libre } }
        x.clona = { _ in clona }
        return x
    }
    
    @discardableResult private func respalda(tolera: Bool = false, _ disco: Respaldo.Disco? = nil) throws -> Respaldo.Manifiesto { try Respaldo.respaldar(app: self.app, raices: self.raices, en: self.respaldos, tolera: tolera, disco: disco ?? self.disco()) }
    @discardableResult private func restaura(tolera: Bool = false, _ disco: Respaldo.Disco? = nil) throws -> [Respaldo.Omitido] { try Respaldo.restaurar(app: self.app, de: self.respaldos, a: self.raices, taller: self.taller, tolera: tolera, disco: disco ?? self.disco()).omitidos }
    private func motivo(_ b: () throws -> Void) -> Respaldo.Falla.Motivo? { do { try b(); return nil } catch { return (error as? Respaldo.Falla)?.motivo } }
    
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
        #expect(Set(try FileManager.default.contentsOfDirectory(atPath: self.respaldos.path)).subtracting([".en-curso"]) == [self.app])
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
        // sin otro mejor, se guarda, pero consta que no está entero
        try FileManager.default.removeItem(at: self.suyo)
        #expect(try self.respalda(tolera: true, cerrado).completo == false)
        #expect(try Respaldo.comprobar(self.suyo, app: self.app).completo == false)
    }
    
    @Test func loPrescindibleNoDetieneElRespaldo() throws
    {
        try self.llenar()
        for x in ["Library/SplashBoard/Snapshots/a.ktx", "Documents/Inbox/b.pdf", "Library/Saved Application State/c"] { try self.pon(x, "x") }
        let m = try self.respalda(self.disco(copiar: { de, a in
            if ["a.tmp", "a.ktx", "b.pdf", "c"].contains(de.lastPathComponent) { throw NSError(domain: NSPOSIXErrorDomain, code: Int(EPERM)) }
            try FileManager.default.copyItem(at: de, to: a)
        }))
        #expect(m.completo && m.omitidos.count == 4 && m.omitidos.allSatisfy { !$0.necesario && $0.porque == "iOS no lo permite" })
        // un nombre parecido en otro sitio no es lo mismo
        for (x, si) in [("App/Library/Caches/x", true), ("group.a/Library/Caches/x", true), ("App/Documents/Caches/x", false), ("App/Documents/Library/Caches/x", false), ("App/Library/Caches", true), ("App/Documents/notas", false)] { #expect(Respaldo.prescindible(x) == si, "\(x)") }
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
        // y uno entero, pero de antes de la operación, no confirma nada
        try FileManager.default.removeItem(at: self.suyo)
        try FileManager.default.copyItem(at: bueno, to: self.suyo)
        #expect(self.motivo { try Respaldo.comprobar(self.suyo, app: self.app, desde: Date(timeIntervalSinceNow: 5)) } == .sinConfirmar)
    }
    
    /// Con uno dañado, la persona puede decidir recuperar lo que esté bien. Lo que falta se dice.
    @Test func deUnoDanadoSePuedeSacarLoBueno() throws
    {
        try self.llenar()
        try self.respalda()
        try self.pon("App/Documents/notas.txt", "hole", en: self.suyo)
        try FileManager.default.removeItem(at: self.datos.appendingPathComponent("Documents"))
        try FileManager.default.createDirectory(at: self.datos.appendingPathComponent("Documents"), withIntermediateDirectories: true)
        let faltan = try self.restaura(tolera: true)
        #expect(faltan.map(\.ruta) == ["App/Documents/notas.txt"] && faltan[0].necesario)
        #expect(self.lee("Documents/.oculto") == "también cuento" && self.lee("Documents/notas.txt") == nil)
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
        // el diario de la base de ahora estropearía la del respaldo. Lo demás que no estaba se conserva
        #expect(self.lee("Documents/base.sqlite-wal") == nil && self.lee("Documents/despues.txt") == "no estaba en el respaldo")
        #expect(!Respaldo.existe(self.taller))
    }
    
    /// Hay carpetas que iOS no deja mover, pero sí cambiar lo de dentro.
    @Test func siUnaCarpetaNoSeDejaMoverSeCambiaLoDeDentro() throws
    {
        try self.llenar()
        try self.respalda()
        try self.pon("Library/Preferences/com.ejemplo.plist", "otros")
        try self.pon("Library/Preferences/de-ahora.plist", "sigue")
        #expect(try self.restaura(self.disco(mover: { de, a in
            if de.lastPathComponent == "Preferences" || a.lastPathComponent == "Preferences" { throw CocoaError(.fileWriteNoPermission) }
            try FileManager.default.moveItem(at: de, to: a)
        })).isEmpty)
        #expect(self.lee("Library/Preferences/com.ejemplo.plist") == "ajustes" && self.lee("Library/Preferences/de-ahora.plist") == "sigue")
    }
    
    @Test func siAlgoNoVuelveTodoQuedaComoEstaba() throws
    {
        try self.llenar()
        try self.respalda()
        for x in ["Documents/notas.txt", "Library/Preferences/com.ejemplo.plist", "Documents/base.sqlite", "Documents/base.sqlite-wal"] { try self.pon(x, "de ahora") }
        try FileManager.default.removeItem(at: self.datos.appendingPathComponent("Documents/.oculto"))
        let (antes, bueno) = (self.foto(self.datos), self.foto(self.respaldos))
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
            #expect(self.foto(self.datos) == antes && self.foto(self.respaldos) == bueno)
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
        for x in ["Documents", "Library"] { try FileManager.default.removeItem(at: self.datos.appendingPathComponent(x)) }
        for x in ["Documents", "Library"] { try FileManager.default.createDirectory(at: self.datos.appendingPathComponent(x), withIntermediateDirectories: true) }
        #expect(try self.restaura().isEmpty)
        #expect(self.foto(self.datos) == antes)
        // para quitar una app no basta: no se sabe si estaba entero
        #expect(self.motivo { try Respaldo.confirmar(self.respaldos, app: self.app, desde: .distantPast) } == .sinConfirmar)
    }
    
    // MARK: Confirmar
    
    @Test func siAleStoreNoLoConfirmaVuelveElAnterior() throws
    {
        try self.llenar()
        try self.respalda()
        _ = try Respaldo.confirmar(self.respaldos, app: self.app, desde: .distantPast)
        let primero = self.foto(self.suyo)
        try self.pon("Documents/notas.txt", "segundo")
        try self.respalda()
        #expect(Respaldo.existe(self.respaldos.appendingPathComponent(".anterior." + self.app)))
        // algo lo estropea antes de que AleStore lo mire
        try self.pon("App/Documents/notas.txt", "roto", en: self.suyo)
        #expect(self.motivo { _ = try Respaldo.confirmar(self.respaldos, app: self.app, desde: .distantPast) } == .danado)
        #expect(self.foto(self.suyo) == primero && !Respaldo.existe(self.respaldos.appendingPathComponent(".anterior." + self.app)))
        
        try self.respalda()
        #expect(try Respaldo.confirmar(self.respaldos, app: self.app, desde: .distantPast).completo)
        #expect(!Respaldo.existe(self.respaldos.appendingPathComponent(".anterior." + self.app)) && self.lee("\(self.app)/App/Documents/notas.txt", en: self.respaldos) == "segundo")
        try Respaldo.quitar(self.respaldos, app: self.app)
        #expect(Respaldo.apps(en: self.respaldos).isEmpty)
    }
    
    @Test func elCambioDeUnoPorOtroNoDejaHuecos() throws
    {
        try self.llenar()
        try self.respalda()
        _ = try Respaldo.confirmar(self.respaldos, app: self.app, desde: .distantPast)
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
    private func corte(_ que: String, en cual: Int) throws -> (bien: Bool, dice: String)
    {
        let p = Process(), salida = Pipe()
        p.executableURL = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent().appendingPathComponent("corte")
        p.arguments = [que, self.app, self.datos.path, self.respaldos.path, "\(cual)"]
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
    
    @Test func unApagonAlRestaurarNoMezclaLosDatos() throws
    {
        try self.llenar()
        #expect(try self.corte("respaldar", en: 0).bien)
        for x in ["Documents/notas.txt", "Documents/base.sqlite", "Documents/base.sqlite-wal", "Library/Preferences/com.ejemplo.plist"] { try self.pon(x, "de ahora") }
        let (ahora, copia) = (self.foto(self.datos), self.foto(self.respaldos))
        var apagones = 0
        for cual in 1 ... 400
        {
            let x = try self.corte("restaurar", en: cual)
            #expect(self.foto(self.respaldos) == copia, "movimiento \(cual)")
            if x.bien { break }
            apagones += 1
            Respaldo.deshacer(self.taller, Dictionary(uniqueKeysWithValues: self.raices.map { ($0.ruta, $0.carpeta) }))
            #expect(self.foto(self.datos) == ahora, "movimiento \(cual)")
        }
        #expect(apagones > 20 && self.lee("Documents/notas.txt") == "hola" && self.lee("Documents/base.sqlite") == "tabla" && self.lee("Documents/base.sqlite-wal") == nil, "\(apagones)")
    }
}
