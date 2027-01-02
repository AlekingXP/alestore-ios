import Foundation
import Testing
@testable import SideSign
@testable import SideStore

/// Los caminos por los que los datos de una app podían perderse sin que nadie lo dijera, con la operación entera.
@Suite(.serialized) struct Perdidas
{
    private static let corte = Telefono.Rechazo("InvalidVPN: broken pipe")
    private let id = "com.ejemplo.d.ABCDE12345"
    
    private func paquete(_ m: Mundo) throws -> ALTApplication
    {
        let grupo = [Firma.grupos: ["group.com.ejemplo.d"]]
        return try m.app("com.ejemplo.d", grupo, [".widget": grupo])
    }
    private func puesta(_ m: Mundo) async throws -> InstalledApp
    {
        try await m.hacer(.install(self.paquete(m)))
        for (ruta, que) in [("Documents/notas.txt", "hola"), ("Documents/.oculto", "también"), ("Library/Preferences/a.plist", "ajustes")] { try m.telefono.poner(ruta, que, en: self.id) }
        try m.telefono.poner("compartido.txt", "de los dos", en: self.id, grupo: true)
        return m.instaladas[0]
    }
    private func codigo(_ m: Mundo, _ op: AppOperation) async -> String?
    {
        do { try await m.hacer(op); return nil } catch { return (error as? Firma.NoSePudo)?.codigo ?? (error is CancellationError ? "cancelada" : "\(error)") }
    }
    private func respaldos(_ m: Mundo) -> URL { m.respaldo(self.id).deletingLastPathComponent() }
    private func lee(_ x: URL) -> String? { try? String(contentsOf: x, encoding: .utf8) }
    
    /// Una restauración que se corta de verdad: cambia tres cosas de sitio y el disco deja de contestar, también para deshacerlo. Devuelve dónde quedó su plan.
    private func cortarLaRestauracion(_ m: Mundo) throws -> URL
    {
        let sitio = { m.telefono.sitio($0, de: self.id) }, taller = sitio("Library/" + Respaldo.carpetaDeTrabajo)
        final class Veces: @unchecked Sendable { var n = 0 }
        let v = Veces()
        var e = Respaldo.Encargo(app: self.id, raices: [("App/Documents", sitio("Documents")), ("App/Library", sitio("Library"))], respaldos: self.respaldos(m), taller: taller)
        e.disco.mover = { de, a in
            v.n += 1
            if v.n > 3 { throw CocoaError(.fileWriteUnknown) }
            try FileManager.default.moveItem(at: de, to: a)
        }
        #expect(throws: (any Error).self) { try Respaldo.restaurar(e) }
        try #require(Respaldo.existe(taller))
        return taller
    }
    
    /// Un archivo con un nombre que empieza por lo que queda de un emoji: desactivar y activar no lo pueden perder.
    @Test func unNombreRaroSobreviveADesactivar() async throws
    {
        let m = try Mundo()
        let app = try await self.puesta(m)
        try m.telefono.poner("Documents/\u{FE0F} Mi lista.txt", "pan, leche", en: self.id)
        try m.telefono.poner("\u{301}del grupo/\u{200D}a.txt", "de los dos", en: self.id, grupo: true)
        let datos = m.telefono.todo(self.id)
        for op in [AppOperation.deactivate(app), .activate(app)] { try await m.hacer(op) }
        #expect(m.telefono.todo(self.id) == datos && datos.values.contains("pan, leche"))
    }
    
    /// Al activar, el ayudante ya devolvió los datos y el iPhone rechaza la app de verdad. Se quita el ayudante y los datos se van con él: el respaldo vuelve a ser lo
    /// único que queda, y la marca tiene que seguir ahí para el que la vuelva a firmar.
    @Test func siElIPhoneLaRechazaAlActivarLaMarcaSigue() async throws
    {
        let m = try Mundo()
        let app = try await self.puesta(m)
        let datos = m.telefono.todo(self.id)
        try await m.hacer(.deactivate(app))
        m.antesDe = { paso, _, c in if paso == .sendApp, c.vuelta != nil { throw Self.corte } }
        #expect(await self.codigo(m, .activate(app)) != nil && m.telefono.apps[self.id] == nil && Respaldo.sinDevolver(self.respaldos(m), app: self.id))
        m.antesDe = { _, _, _ in }
        try await m.hacer(.resign(app))
        #expect(app.isActive && m.telefono.todo(self.id) != datos)
        for op in [AppOperation.backup(app), .deactivate(app)] { #expect(await self.codigo(m, op) == "BACKUP-007", "\(op)") }
        try await m.hacer(.restore(app))
        #expect(m.telefono.todo(self.id) == datos && !Respaldo.sinDevolver(self.respaldos(m), app: self.id))
        try await m.hacer(.backup(app))
    }
    
    /// La persona la borra desde la pantalla de inicio. Queda inactiva y con la marca: si entra vacía, otro respaldo no se guarda encima.
    @Test func laQueSeBorraPorFueraQuedaMarcada() async throws
    {
        let m = try Mundo()
        let app = try await self.puesta(m)
        let datos = m.telefono.todo(self.id)
        #expect(!FileManager.default.darPorQuitada(app) && app.isActive) // sin respaldo no hay nada que conservar
        try await m.hacer(.backup(app))
        m.telefono.desinstalar(self.id)
        #expect(FileManager.default.darPorQuitada(app) && !app.isActive && Respaldo.sinDevolver(self.respaldos(m), app: self.id))
        // en vez de activarla, la vuelve a firmar
        try await m.hacer(.resign(app))
        FileManager.default.marcarDesactivadas(m.instaladas)
        for op in [AppOperation.backup(app), .deactivate(app)] { #expect(await self.codigo(m, op) == "BACKUP-007", "\(op)") }
        try await m.hacer(.restore(app))
        #expect(m.telefono.todo(self.id) == datos)
    }
    
    /// Si no se puede escribir la marca, no se cambia nada: sigue apuntada como estaba.
    @Test func sinPoderMarcarlaNoSeDaPorQuitada() async throws
    {
        let m = try Mundo()
        let app = try await self.puesta(m)
        try await m.hacer(.backup(app))
        m.telefono.desinstalar(self.id)
        // una carpeta con el nombre de la marca: escribirla falla también para quien es root
        try FileManager.default.createDirectory(at: self.respaldos(m).appendingPathComponent(".sin-devolver." + self.id + "/x"), withIntermediateDirectories: true)
        #expect(FileManager.default.darPorQuitada(app) && app.isActive)
    }
    
    /// El ayudante murió a mitad de devolver los datos. Firmar o instalar encima dejaría la app con una mezcla, y un respaldo se guardaría en lugar del bueno: hasta que
    /// se termine, no se deja. Terminarla o quitar la app, sí.
    @Test func conUnaRestauracionAMediasNoSeFirmaEncima() async throws
    {
        let m = try Mundo()
        let app = try await self.puesta(m)
        try await m.hacer(.backup(app))
        let datos = m.telefono.todo(self.id), bueno = try Respaldo.comprobar(m.respaldo(self.id), app: self.id)
        m.telefono.ayudante = .muereSiempre
        #expect(await self.codigo(m, .restore(app)) == "BACKUP-008" && m.telefono.esElAyudante(self.id))
        m.telefono.ayudante = .contesta
        for op in [AppOperation.resign(app), .update(try self.paquete(m)), .install(try self.paquete(m)), .backup(app), .deactivate(app)]
        {
            #expect(await self.codigo(m, op) == "BACKUP-008", "\(op)")
            #expect(m.telefono.esElAyudante(self.id) && UserDefaults.standard.ayudantesPuestos == [self.id: "restaurar"], "\(op)")
            #expect(try Respaldo.comprobar(m.respaldo(self.id), app: self.id) == bueno, "\(op)")
        }
        try await m.hacer(.refresh(app))
        #expect(m.telefono.esElAyudante(self.id) && UserDefaults.standard.ayudantesPuestos == [self.id: "restaurar"])
        try await m.hacer(.restore(app))
        #expect(m.telefono.todo(self.id) == datos && !m.telefono.esElAyudante(self.id) && UserDefaults.standard.ayudantesPuestos.isEmpty)
        try await m.hacer(.resign(app))
    }
    
    /// Y si la persona borra el respaldo que se estaba devolviendo, no se queda sin salida: volver a firmarla trae la app, y el siguiente respaldo deshace antes lo
    /// que quedó a medias.
    @Test func sinElRespaldoNoSeQuedaAtrapada() async throws
    {
        let m = try Mundo()
        let app = try await self.puesta(m)
        try await m.hacer(.backup(app))
        try m.telefono.poner("Documents/notas.txt", "de hoy", en: self.id)
        let datos = m.telefono.todo(self.id)
        m.telefono.ayudante = .muereSiempre
        #expect(await self.codigo(m, .restore(app)) == "BACKUP-008")
        m.telefono.ayudante = .contesta
        let taller = try self.cortarLaRestauracion(m)
        #expect(m.telefono.todo(self.id).filter { !$0.key.contains(Respaldo.carpetaDeTrabajo) } != datos)
        try FileManager.default.deleteBackup(for: app)
        #expect(LoPendiente(haciendo: UserDefaults.standard.ayudantesPuestos[self.id], app: self.id, en: self.respaldos(m)) == .firmar)
        try await m.hacer(.resign(app))
        #expect(!m.telefono.esElAyudante(self.id) && UserDefaults.standard.ayudantesPuestos.isEmpty)
        try await m.hacer(.backup(app))
        #expect(m.telefono.todo(self.id) == datos && !Respaldo.existe(taller) && self.lee(m.respaldo(self.id).appendingPathComponent("App/Documents/notas.txt")) == "de hoy")
    }
    
    /// Una restauración cortada de hace tiempo, y la app que volvió por otro camino y siguió usándose. Lo de hoy no se cambia por lo de antes sin que la persona lo diga.
    @Test func unaRestauracionViejaSePreguntaAntesDeRespaldar() async throws
    {
        let m = try Mundo()
        let app = try await self.puesta(m)
        try await m.hacer(.backup(app))
        let notas = m.telefono.sitio("Documents/notas.txt", de: self.id)
        try m.telefono.poner("Documents/notas.txt", "antes de restaurar", en: self.id)
        let taller = try self.cortarLaRestauracion(m)
        try m.telefono.poner("Documents/notas.txt", "tres semanas de trabajo", en: self.id)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: 3600)], ofItemAtPath: notas.path)
        
        #expect(await self.codigo(m, .deactivate(app)) == "BACKUP-005" && !m.preguntas.contains("guarda lo de hoy") && app.isActive)
        m.acepta = false
        #expect(await self.codigo(m, .backup(app)) == "BACKUP-005" && m.preguntas.last == "guarda lo de hoy" && self.lee(notas) == "tres semanas de trabajo" && Respaldo.existe(taller))
        m.acepta = true
        try await m.hacer(.backup(app))
        #expect(self.lee(m.respaldo(self.id).appendingPathComponent("App/Documents/notas.txt")) == "tres semanas de trabajo" && self.lee(notas) == "tres semanas de trabajo" && !Respaldo.existe(taller))
        for op in [AppOperation.deactivate(app), .activate(app)] { try await m.hacer(op) }
        #expect(self.lee(notas) == "tres semanas de trabajo")
    }
    
    /// Figura como desactivada y sigue en el iPhone, con datos de hoy. Activarla los cambiaría por los del respaldo: se pregunta, y sin nadie delante no se hace.
    @Test func activarUnaQueSiguePuestaPregunta() async throws
    {
        let m = try Mundo()
        let app = try await self.puesta(m)
        try await m.hacer(.backup(app))
        try m.telefono.poner("Documents/notas.txt", "de hoy", en: self.id)
        app.isActive = false
        for dice in [nil, false]
        {
            m.acepta = dice
            #expect(await self.codigo(m, .activate(app)) != nil && self.lee(m.telefono.sitio("Documents/notas.txt", de: self.id)) == "de hoy" && m.preguntas.last == "cambia los datos de hoy")
        }
        #expect(m.telefono.ayudantes.count == 1)
        m.acepta = true
        try await m.hacer(.activate(app))
        #expect(self.lee(m.telefono.sitio("Documents/notas.txt", de: self.id)) == "hola" && app.isActive)
        // una desactivada de verdad no tiene nada que perder
        m.olvidarPreguntas()
        for op in [AppOperation.deactivate(app), .activate(app)] { try await m.hacer(op) }
        #expect(!m.preguntas.contains("cambia los datos de hoy"))
    }
    
    /// Con un archivo que no volvió, el respaldo que lo tiene no se borra al hacer el siguiente.
    @Test func loQueNoVolvioSigueEnSuRespaldo() async throws
    {
        let m = try Mundo()
        let app = try await self.puesta(m)
        try await m.hacer(.deactivate(app))
        let notas = m.respaldo(self.id).appendingPathComponent("App/Documents/notas.txt")
        try Data("holA".utf8).write(to: notas)
        m.sigueSinArchivos = true
        try await m.hacer(.activate(app))
        #expect(self.lee(m.telefono.sitio("Documents/notas.txt", de: self.id)) == nil && self.lee(m.telefono.sitio("Documents/.oculto", de: self.id)) == "también")
        m.sigueSinArchivos = false
        for op in [AppOperation.backup(app), .deactivate(app), .activate(app)] { try await m.hacer(op) }
        #expect(self.lee(Respaldo.lugarDelDeAntes(self.respaldos(m), self.id).appendingPathComponent("App/Documents/notas.txt")) == "holA")
    }
    
    // MARK: De quién es un respaldo
    
    /// Uno que llega de fuera sin su lista, o uno de AleStore al que se la quitaron, no pasa por uno de antes: se pregunta.
    @Test func sinSuListaNoPasaPorUnoViejo() async throws
    {
        let m = try Mundo()
        let app = try await self.puesta(m)
        try await m.hacer(.backup(app))
        let fuera = Mundo.raiz.appendingPathComponent("fuera")
        try FileManager.default.copyItem(at: m.respaldo(self.id), to: fuera)
        try FileManager.default.removeItem(at: fuera.appendingPathComponent(Respaldo.archivoDelManifiesto))
        try Data("cambiado por otro".utf8).write(to: fuera.appendingPathComponent("App/Documents/notas.txt"))
        // el suyo, sin la lista que AleStore confirmó
        try FileManager.default.removeItem(at: m.respaldo(self.id).appendingPathComponent(Respaldo.archivoDelManifiesto))
        #expect(try FileManager.default.origenDelRespaldo(self.id) == .deFuera)
        // y el que se importa
        #expect(try !FileManager.default.importarRespaldo(fuera, de: self.id) && FileManager.default.origenDelRespaldo(self.id) == .deFuera)
        m.aceptaDeFuera = false
        #expect(await self.codigo(m, .restore(app)) != nil && m.preguntas.last == "respaldo: deFuera" && self.lee(m.telefono.sitio("Documents/notas.txt", de: self.id)) == "hola")
        // en un iPhone que nunca guardó ninguno, el que ya estaba en la carpeta sí es de antes
        Keychain.shared.sellos = [:]
        #expect(try FileManager.default.origenDelRespaldo(self.id) == .viejo)
    }
    
    /// AleStore se cierra antes de confirmar su propio respaldo. Está entero y trae el número que ella pidió: es suyo. Uno cambiado, no.
    @Test func elQueNoLlegoAConfirmarTambienEsSuyo() async throws
    {
        for cambiado in [false, true]
        {
            let m = try Mundo()
            let app = try await self.puesta(m)
            try await m.hacer(.backup(app))
            let antes = Keychain.shared.sellos
            try m.telefono.poner("Documents/notas.txt", "segunda", en: self.id)
            try await m.hacer(.backup(app))
            let pedido = try #require(try Respaldo.manifiesto(de: m.respaldo(self.id))?.pedido)
            Keychain.shared.sellos = antes
            Respaldo.apuntarPedido(pedido, de: self.id)
            if cambiado { try Data("otra".utf8).write(to: m.respaldo(self.id).appendingPathComponent("App/Documents/notas.txt")) }
            #expect(try FileManager.default.origenDelRespaldo(self.id) == (cambiado ? .deFuera : .suyo) && FileManager.default.origenDelRespaldo(self.id) == (cambiado ? .deFuera : .suyo), "\(cambiado)")
            #expect(Keychain.shared.sellos[self.id]?.contains { $0.hasPrefix("?") } == cambiado)
        }
    }
    
    /// Lo que AleStore mete en un ZIP lo tiene que poder leer ella. Para los datos de una app, una barra invertida es una letra más y un Info.plist es un archivo cualquiera.
    @Test func elZipQueSaleTambienEntra() async throws
    {
        let m = try Mundo()
        let app = try await self.puesta(m)
        try m.telefono.poner("Documents/a\\b.txt", "con barra", en: self.id)
        try FileManager.default.createSymbolicLink(atPath: m.telefono.sitio("Documents/enlace\\1", de: self.id).path, withDestinationPath: "a\\b.txt")
        try #require(FileHandle(forReadingAtPath: "/dev/urandom")).readData(ofLength: 33 << 20).write(to: m.telefono.sitio("Documents/Info.plist", de: self.id))
        try await m.hacer(.backup(app))
        let hecho = try Respaldo.comprobar(m.respaldo(self.id), app: self.id)
        #expect(hecho.fichas.contains { $0.ruta == "App/Documents/Info.plist" && $0.bytes > 32 << 20 } && hecho.fichas.contains { $0.ruta == "App/Documents/a\\b.txt" })
        let zip = try FileManager.default.comprimirRespaldo(de: self.id, nombre: "D")
        #expect(try FileManager.default.importarRespaldo(zip, de: self.id) && Respaldo.comprobar(m.respaldo(self.id), app: self.id) == hecho)
        // en una app siguen sin entrar
        #expect(Firma.Paquete.partes("Payload/A.app/a\\b") == nil)
    }
    
    // MARK: Segundas barreras
    
    /// La app no se quita si en esta operación no hay un respaldo confirmado, aunque un fallo nuevo llegara hasta ahí.
    @Test func sinRespaldoConfirmadoNoSeQuita() async throws
    {
        let m = try Mundo()
        let app = try await self.puesta(m)
        let datos = m.telefono.todo(self.id)
        m.antesDe = { paso, _, c in if paso == .uninstallApp { c.respaldoConfirmado = nil } }
        #expect(await self.codigo(m, .deactivate(app)) == "BACKUP-004" && m.telefono.todo(self.id) == datos && !m.telefono.esElAyudante(self.id))
    }
    
    /// Mientras el ayudante trabaja con los de una app, AleStore no los borra ni recoge lo que tiene a medias.
    @Test func mientrasElAyudanteTrabajaNoSeTocanLosSuyos() async throws
    {
        let m = try Mundo()
        let app = try await self.puesta(m)
        try await m.hacer(.backup(app))
        let aMedias = self.respaldos(m).appendingPathComponent(".en-curso/\(self.id)~1/App")
        try FileManager.default.createDirectory(at: aMedias, withIntermediateDirectories: true)
        Respaldo.dejar(.init(pedido: "x", terminado: false), self.respaldos(m), app: self.id)
        #expect(Respaldo.enMarcha(self.respaldos(m), app: self.id))
        #expect((#expect(throws: (any Error).self) { try FileManager.default.deleteBackup(for: app) } as? Firma.NoSePudo)?.codigo == "BACKUP-004" && Respaldo.hay(self.respaldos(m), app: self.id))
        m.antesDe = { paso, _, _ in if paso == .useBackupApp { throw Self.corte } }
        #expect(await self.codigo(m, .restore(app)) != nil && Respaldo.existe(aMedias))
    }
}
