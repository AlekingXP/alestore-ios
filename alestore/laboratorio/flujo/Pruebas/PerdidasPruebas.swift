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
        for (ruta, que) in [("Documents/notas.txt", "hola"), ("Documents/.oculto", "también"), ("Documents/fotos/a.jpg", "foto a"), ("Library/Preferences/a.plist", "ajustes")] { try m.telefono.poner(ruta, que, en: self.id) }
        try m.telefono.poner("compartido.txt", "de los dos", en: self.id, grupo: true)
        return m.instaladas[0]
    }
    private func codigo(_ m: Mundo, _ op: AppOperation) async -> String?
    {
        do { try await m.hacer(op); return nil } catch { return (error as? Firma.NoSePudo)?.codigo ?? (error is CancellationError ? "cancelada" : "\(error)") }
    }
    private func respaldos(_ m: Mundo) -> URL { m.respaldo(self.id).deletingLastPathComponent() }
    private func lee(_ x: URL) -> String? { try? String(contentsOf: x, encoding: .utf8) }
    
    private func sitio(_ m: Mundo, _ ruta: String) -> URL { m.telefono.sitio(ruta, de: self.id) }
    private func elGrupo(_ m: Mundo) -> String { m.telefono.apps[self.id]![0].grupos.first { $0.contains("ejemplo") }! }
    
    /// El ayudante empieza a devolver los datos y lo matan justo después de poner `tras` en su sitio: ni sigue, ni deshace. Devuelve dónde quedó su plan.
    @discardableResult private func cortarLaRestauracion(_ m: Mundo, tras: String = "fotos") throws -> URL
    {
        final class Estado: @unchecked Sendable { var muerto = false }
        let (v, grupo) = (Estado(), self.elGrupo(m))
        var e = Respaldo.Encargo(app: self.id, raices: [("App/Documents", self.sitio(m, "Documents")), ("App/Library", self.sitio(m, "Library")), (grupo, m.telefono.carpeta(delGrupo: grupo))],
                                 respaldos: self.respaldos(m), taller: self.sitio(m, "Library/" + Respaldo.carpetaDeTrabajo))
        e.disco.mover = { de, a in
            if v.muerto { throw CocoaError(.fileWriteUnknown) }
            try FileManager.default.moveItem(at: de, to: a)
            if a.lastPathComponent == tras { v.muerto = true; throw CocoaError(.fileWriteUnknown) }
        }
        e.disco.borrar = { if v.muerto { throw CocoaError(.fileWriteUnknown) }; try FileManager.default.removeItem(at: $0) }
        #expect(throws: (any Error).self) { try Respaldo.restaurar(e) }
        try #require(v.muerto && Respaldo.existe(e.taller))
        return e.taller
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
        m.acepta = false
        for op in [AppOperation.backup(app), .deactivate(app)] { #expect(await self.codigo(m, op) == "BACKUP-007" && m.preguntas.last == "tiene sus datos", "\(op)") }
        m.acepta = true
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
        m.acepta = false
        for op in [AppOperation.backup(app), .deactivate(app)] { #expect(await self.codigo(m, op) == "BACKUP-007" && m.preguntas.last == "tiene sus datos", "\(op)") }
        m.acepta = true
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
        #expect(self.lee(Respaldo.lugarDelDeAntes(self.respaldos(m), self.id).appendingPathComponent("App/Documents/notas.txt")) == "hola")
        for op in [AppOperation.deactivate(app), .activate(app)] { try await m.hacer(op) }
        #expect(self.lee(notas) == "tres semanas de trabajo")
    }
    
    // MARK: Lo que encontró quien leyó los arreglos
    
    /// La app de verdad ya entró y AleStore no llegó a saberlo: se cortó la conexión justo entonces, o la cerraron. No hay nada a medias. Se usa tres semanas, y ni se
    /// bloquea ni se le cambia lo que tiene sin preguntar.
    @Test func laAppQueYaEntroNoEstaAMedias() async throws
    {
        for (activa, laCierran) in [(false, false), (false, true), (true, false), (true, true)]
        {
            let m = try Mundo(), donde = "\(activa ? "restaurar" : "activar"), \(laCierran ? "la cierran" : "se corta")"
            let app = try await self.puesta(m), guardado = Mundo.raiz.appendingPathComponent("guardado")
            try await m.hacer(activa ? .backup(app) : .deactivate(app))
            final class Estado: @unchecked Sendable { var cortado = false; var puestos: [String: String] = [:] }
            let v = Estado()
            m.telefono.yaPuesta = { _ in
                v.puestos = UserDefaults.standard.ayudantesPuestos
                try? FileManager.default.copyItem(at: self.respaldos(m), to: guardado)
                if !laCierran { v.cortado = true; throw Self.corte }
            }
            m.antesDe = { paso, _, _ in if v.cortado, [.sendApp, .uninstallApp].contains(paso) { throw Self.corte } }
            let dice = await self.codigo(m, activa ? .restore(app) : .activate(app))
            (m.telefono.yaPuesta, m.antesDe) = ({ _ in }, { _, _, _ in })
            if laCierran
            {
                // lo que había en el disco en ese momento
                try FileManager.default.removeItem(at: self.respaldos(m))
                try FileManager.default.moveItem(at: guardado, to: self.respaldos(m))
                (UserDefaults.standard.ayudantesPuestos, app.isActive) = (v.puestos, activa)
            }
            #expect(laCierran ? dice == nil && !v.puestos.isEmpty : dice != nil && dice != "BACKUP-008", "\(donde): \(dice ?? "nada")")
            #expect(m.telefono.apps[self.id] != nil && !m.telefono.esElAyudante(self.id) && Respaldo.hay(self.respaldos(m), app: self.id), "\(donde)")
            
            let notas = self.sitio(m, "Documents/notas.txt")
            try m.telefono.poner("Documents/notas.txt", "tres semanas de trabajo", en: self.id)
            if !app.isActive
            {
                m.acepta = false
                #expect(await self.codigo(m, .activate(app)) != nil && m.preguntas.last == "cambia los datos de hoy" && self.lee(notas) == "tres semanas de trabajo", "\(donde)")
                m.acepta = true
            }
            for op in [AppOperation.resign(app), .update(try self.paquete(m)), .backup(app), .deactivate(app), .activate(app)] { #expect(await self.codigo(m, op) == nil, "\(donde): \(op)") }
            #expect(self.lee(notas) == "tres semanas de trabajo" && UserDefaults.standard.ayudantesPuestos.isEmpty && !Respaldo.sinDevolver(self.respaldos(m), app: self.id), "\(donde)")
            // no se supo si volvió todo: el respaldo que se devolvía se guarda
            #expect(self.lee(Respaldo.lugarDelDeAntes(self.respaldos(m), self.id).appendingPathComponent("App/Documents/notas.txt")) == "hola", "\(donde)")
        }
    }
    
    /// Recién puesto, iOS puede tardar en anunciar al ayudante. Que todavía no aparezca no quiere decir que la app haya vuelto.
    @Test func siNoSeVioAlAyudanteNoSeDaPorIdo() async throws
    {
        let m = try Mundo()
        let app = try await self.puesta(m)
        UserDefaults.standard.ayudantesPuestos = [self.id: "restaurar"]
        AppsApuntadas.seAcabaDePoner(self.id)
        #expect(!FileManager.default.olvidarAyudanteSiYaNoEsta(self.id) && UserDefaults.standard.ayudantesPuestos == [self.id: "restaurar"])
        // en cuanto contesta y se le ve, lo que diga iOS vale
        UserDefaults.standard.ayudantesPuestos = [:]
        for op in [AppOperation.backup(app), .restore(app)] { try await m.hacer(op) }
        UserDefaults.standard.ayudantesPuestos = [self.id: "restaurar"]
        #expect(FileManager.default.olvidarAyudanteSiYaNoEsta(self.id) && UserDefaults.standard.ayudantesPuestos.isEmpty)
    }
    
    /// Dos cortes al restaurar, y entre ellos otra app con el mismo grupo escribe. Lo que la app tenía antes de empezar sigue ahí hasta que se termina.
    @Test func reintentarNoTiraLoQueHabiaAntes() async throws
    {
        for escribe in [false, true]
        {
            let m = try Mundo()
            let app = try await self.puesta(m)
            try await m.hacer(.backup(app))
            try m.telefono.poner("Documents/notas.txt", "de hoy", en: self.id)
            try m.telefono.poner("Documents/fotos/hoy.jpg", "foto de hoy", en: self.id)
            m.telefono.ayudante = .muereSiempre
            #expect(await self.codigo(m, .restore(app)) == "BACKUP-008")
            m.telefono.ayudante = .contesta
            try self.cortarLaRestauracion(m, tras: "compartido.txt")
            let compartido = m.telefono.carpeta(delGrupo: self.elGrupo(m)).appendingPathComponent("compartido.txt")
            if escribe
            {
                try Data("escrito por otra app".utf8).write(to: compartido)
                try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: 60)], ofItemAtPath: compartido.path)
            }
            try self.cortarLaRestauracion(m)
            // la persona se rinde: borra el respaldo y la vuelve a firmar
            try FileManager.default.deleteBackup(for: app)
            m.olvidarPreguntas()
            for op in [AppOperation.resign(app), .backup(app)] { try await m.hacer(op) }
            // lo de la app vuelve. Del grupo, si otra escribió ahí, se queda lo suyo y se pregunta
            #expect(m.preguntas == ["extensiones"] + (escribe ? ["guarda lo de hoy, y aquel respaldo ya no está"] : []), "escribe: \(escribe), \(m.preguntas)")
            #expect(self.lee(self.sitio(m, "Documents/notas.txt")) == "de hoy" && self.lee(self.sitio(m, "Documents/fotos/hoy.jpg")) == "foto de hoy", "escribe: \(escribe)")
            #expect(self.lee(compartido) == (escribe ? "escrito por otra app" : "de los dos"), "escribe: \(escribe)")
            #expect(try Respaldo.comprobar(m.respaldo(self.id), app: self.id).completo)
        }
    }
    
    /// La app volvió por otro camino con una restauración cortada, y lo nuevo trae fecha de antes: una foto copiada con la suya, o un archivo que cambió de nombre.
    @Test func loNuevoConFechaDeAntesTambienCuenta() async throws
    {
        for como in ["recién escrito", "copiado con su fecha", "cambiado de nombre", "con otro tamaño", "abierto con ella", "nada"]
        {
            let m = try Mundo()
            let app = try await self.puesta(m)
            try m.telefono.poner("Documents/Inbox/viejo.pdf", "un documento", en: self.id)
            try await m.hacer(.backup(app))
            m.telefono.ayudante = .muereSiempre
            _ = await self.codigo(m, .restore(app))
            m.telefono.ayudante = .contesta
            try self.cortarLaRestauracion(m)
            try FileManager.default.deleteBackup(for: app)
            try await m.hacer(.resign(app))
            let (foto, boda) = (self.sitio(m, "Documents/fotos/a.jpg"), self.sitio(m, "Documents/fotos/boda.jpg"))
            switch como
            {
            case "nada": break
            case "abierto con ella": try m.telefono.poner("Documents/Inbox/contrato.pdf", "el contrato", en: self.id)
            case "cambiado de nombre": try FileManager.default.moveItem(at: foto, to: boda)
            case "con otro tamaño":
                try Data("retocada".utf8).write(to: foto)
                try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -86400)], ofItemAtPath: foto.path)
            default:
                try m.telefono.poner("Documents/fotos/boda.jpg", "la boda", en: self.id)
                try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: como == "recién escrito" ? 3600 : -86400 * 300)], ofItemAtPath: boda.path)
            }
            let antes = m.telefono.todo(self.id).filter { $0.key.contains("fotos") || $0.key.contains("Inbox") }
            m.olvidarPreguntas()
            try await m.hacer(.backup(app))
            // el respaldo que se restauraba ya lo borró la persona, y la pregunta no dice que siga ahí
            #expect(m.preguntas == (como == "nada" ? [] : ["guarda lo de hoy, y aquel respaldo ya no está"]), "\(como): \(m.preguntas)")
            #expect(m.telefono.todo(self.id).filter { $0.key.contains("fotos") || $0.key.contains("Inbox") } == antes, "\(como)")
        }
    }
    
    /// La daban por quitada y seguía puesta. La persona hace lo que dice el aviso, volver a firmarla: la app queda sana, y el respaldo viejo, guardado.
    @Test func firmarUnaQueNuncaSeFueNoLaBloquea() async throws
    {
        let m = try Mundo()
        let app = try await self.puesta(m)
        try await m.hacer(.backup(app))
        try m.telefono.poner("Documents/notas.txt", "de hoy", en: self.id)
        #expect(FileManager.default.darPorQuitada(app) && !app.isActive && Respaldo.sinDevolver(self.respaldos(m), app: self.id))
        m.acepta = false
        #expect(await self.codigo(m, .activate(app)) != nil && m.preguntas.last == "cambia los datos de hoy")
        m.acepta = true
        m.olvidarPreguntas()
        for op in [AppOperation.resign(app), .backup(app), .deactivate(app), .activate(app)] { #expect(await self.codigo(m, op) == nil, "\(op)") }
        // si tiene sus datos solo lo sabe la persona, y se le pregunta una vez
        #expect(m.preguntas == ["extensiones", "tiene sus datos"] && self.lee(self.sitio(m, "Documents/notas.txt")) == "de hoy", "\(m.preguntas)")
        #expect(self.lee(Respaldo.lugarDelDeAntes(self.respaldos(m), self.id).appendingPathComponent("App/Documents/notas.txt")) == "hola")
    }
    
    /// Una app que se instaló vacía. El ayudante no llega a entrar para devolverle los datos, y se abre AleStore otra vez: no hay nada a medias, pero sus datos siguen solo
    /// en el respaldo. Lo mismo si quedó en la lista como desactivada y se vuelve a firmar.
    @Test func siElAyudanteNoEntroLaMarcaSigue() async throws
    {
        for firmandola in [false, true]
        {
            let m = try Mundo()
            let app = try await self.puesta(m)
            try await m.hacer(.deactivate(app))
            try await m.hacer(.install(self.paquete(m)))
            #expect(app.isActive && self.lee(self.sitio(m, "Documents/notas.txt")) == nil)
            if firmandola
            {
                app.isActive = false
                try await m.hacer(.resign(app))
            }
            else
            {
                m.telefono.rechaza = "InvalidVPN: broken pipe"
                #expect(await self.codigo(m, .restore(app)) == "BACKUP-008")
                m.telefono.rechaza = nil
                AppsApuntadas.alArrancar()
                #expect(FileManager.default.olvidarAyudanteSiYaNoEsta(self.id))
            }
            #expect(Respaldo.sinDevolver(self.respaldos(m), app: self.id) && UserDefaults.standard.ayudantesPuestos.isEmpty, "firmándola: \(firmandola)")
            m.acepta = false
            #expect(await self.codigo(m, .backup(app)) == "BACKUP-007")
            m.acepta = true
            try await m.hacer(.restore(app))
            #expect(self.lee(self.sitio(m, "Documents/notas.txt")) == "hola" && !Respaldo.sinDevolver(self.respaldos(m), app: self.id), "firmándola: \(firmandola)")
        }
    }
    
    /// Un archivo que iOS no deja leer, dentro de una carpeta. El respaldo se aceptó sin él: al restaurar se queda donde está, y no lo impide.
    @Test func unArchivoIlegibleNoImpideRestaurar() async throws
    {
        for ruta in ["Documents/bloqueado.db", "Documents/fotos/bloqueado.db"]
        {
            let m = try Mundo()
            let app = try await self.puesta(m)
            try m.telefono.poner(ruta, "cerrado", en: self.id)
            m.telefono.cerrados = ["bloqueado.db"]
            defer { m.telefono.cerrados = [] }
            m.sigueSinArchivos = true
            for vez in 1 ... 3
            {
                try m.telefono.poner("Documents/notas.txt", "hola", en: self.id)
                try await m.hacer(.backup(app))
                try m.telefono.poner("Documents/notas.txt", "de hoy", en: self.id)
                try await m.hacer(.restore(app))
                #expect(self.lee(self.sitio(m, "Documents/notas.txt")) == "hola" && self.lee(self.sitio(m, ruta)) == "cerrado", "\(ruta), \(vez)")
                // ese archivo nunca estuvo en el respaldo: no hay por qué guardar uno más cada vez
                #expect(Respaldo.deAntes(self.respaldos(m), app: self.id).isEmpty, "\(ruta), \(vez)")
            }
        }
    }
    
    /// El respaldo que tiene lo que no volvió a la app no se borra por importar otro, por quitar la app del iPhone ni por vaciar la caché, y se puede elegir.
    @Test func elQueTieneLoQueFaltaNoSePierde() async throws
    {
        let m = try Mundo()
        let app = try await self.puesta(m)
        func activarSinNotas() async throws
        {
            try await m.hacer(.deactivate(app))
            (m.telefono.cerrados, m.sigueSinArchivos) = (["notas.txt"], true)
            try await m.hacer(.activate(app))
            (m.telefono.cerrados, m.sigueSinArchivos) = ([], false)
        }
        func conNotas() -> [URL] { Respaldo.deAntes(self.respaldos(m), app: self.id).map(\.sitio).filter { self.lee($0.appendingPathComponent("App/Documents/notas.txt")) == "hola" } }
        try await activarSinNotas()
        try await m.hacer(.backup(app))
        #expect(conNotas().count == 1)
        // se importa otro, dos veces
        let zip = try FileManager.default.comprimirRespaldo(de: self.id, nombre: "D")
        for _ in 1 ... 2 { #expect(try FileManager.default.importarRespaldo(zip, de: self.id) && conNotas().count == 1) }
        // solo quedan los de antes, y la borra desde la pantalla de inicio
        for op in [AppOperation.deactivate(app), .activate(app)] { try await m.hacer(op) }
        #expect(!Respaldo.hay(self.respaldos(m), app: self.id) && conNotas().count == 1)
        m.telefono.desinstalar(self.id)
        #expect(FileManager.default.darPorQuitada(app) && !app.isActive && Respaldo.sinDevolver(self.respaldos(m), app: self.id))
        try await m.vaciarCache()
        // se elige ese, esté donde esté
        if let suyo = conNotas().first { try Respaldo.intercambiar(self.respaldos(m), app: self.id, con: suyo) }
        try await m.hacer(.activate(app))
        #expect(self.lee(self.sitio(m, "Documents/notas.txt")) == "hola")
    }
    
    /// Son dos preguntas: aceptar que se guarde como está hoy no es aceptar que falten archivos.
    @Test func guardarLoDeHoyNoAceptaQueFaltenArchivos() async throws
    {
        for acepta in [false, true]
        {
            let m = try Mundo()
            let app = try await self.puesta(m)
            try await m.hacer(.backup(app))
            m.telefono.ayudante = .muereSiempre
            _ = await self.codigo(m, .restore(app))
            m.telefono.ayudante = .contesta
            try self.cortarLaRestauracion(m)
            try FileManager.default.deleteBackup(for: app)
            try await m.hacer(.resign(app))
            try m.telefono.poner("Documents/fotos/tesis.doc", "la tesis", en: self.id)
            m.telefono.cerrados = ["tesis.doc"]
            defer { m.telefono.cerrados = [] }
            (m.acepta, m.sigueSinArchivos) = (true, acepta)
            m.olvidarPreguntas()
            #expect((await self.codigo(m, .backup(app)) == nil) == acepta)
            #expect(m.preguntas.contains { $0.hasPrefix("guarda lo de hoy") } && m.preguntas.contains { $0.contains("tesis.doc") }, "\(m.preguntas)")
            #expect(Respaldo.hay(self.respaldos(m), app: self.id) == acepta)
        }
    }
    
    /// El primero se quedó sin confirmar y el segundo intento no llegó a nada: el que hay sigue siendo suyo.
    @Test func unSegundoIntentoNoBorraDeQuienEsElPrimero() async throws
    {
        let m = try Mundo()
        let app = try await self.puesta(m)
        try await m.hacer(.backup(app))
        let antes = Keychain.shared.sellos
        try await m.hacer(.backup(app))
        let pedido = try #require(try Respaldo.manifiesto(de: m.respaldo(self.id))?.pedido)
        Keychain.shared.sellos = antes
        Respaldo.apuntarPedido(pedido, de: self.id)
        m.telefono.ayudante = .noHaceNada
        #expect(await self.codigo(m, .backup(app)) != nil)
        #expect(try FileManager.default.origenDelRespaldo(self.id) == .suyo)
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
    
    // MARK: Lo que comparte con otra app
    
    /// Otra app con el mismo grupo, puesta al lado. Devuelve cómo quedó y la carpeta que comparten.
    private func conOtra(_ m: Mundo) async throws -> (otra: InstalledApp, compartida: URL)
    {
        try await m.hacer(.install(m.app("com.ejemplo.e", [Firma.grupos: ["group.com.ejemplo.d"]])))
        let otra = try #require(m.instaladas.first { $0.resignedBundleIdentifier.hasPrefix("com.ejemplo.e") })
        try #require(m.telefono.grupos(otra.resignedBundleIdentifier) == [[self.elGrupo(m)]])
        return (otra, m.telefono.carpeta(delGrupo: self.elGrupo(m)))
    }
    private func escribe(_ que: [String: String], _ compartida: URL) throws
    {
        for (r, x) in que
        {
            try FileManager.default.createDirectory(at: compartida.appendingPathComponent(r).deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(x.utf8).write(to: compartida.appendingPathComponent(r))
        }
    }
    
    /// Con una cuenta gratuita se desactiva una para usar otra. Lo que la otra guardó mientras tanto en lo que comparten sigue ahí al activar la primera, sin preguntar.
    @Test func activarUnaNoBorraLoQueGuardoLaOtra() async throws
    {
        let m = try Mundo()
        let app = try await self.puesta(m), (_, compartida) = try await self.conOtra(m)
        try await m.hacer(.deactivate(app))
        try self.escribe(["compartido.txt": "de la otra", "fotos/nueva.jpg": "de la otra"], compartida)
        m.olvidarPreguntas()
        try await m.hacer(.activate(app))
        #expect(self.lee(compartida.appendingPathComponent("compartido.txt")) == "de la otra" && self.lee(compartida.appendingPathComponent("fotos/nueva.jpg")) == "de la otra")
        #expect(self.lee(self.sitio(m, "Documents/notas.txt")) == "hola" && m.preguntas.isEmpty && !Respaldo.hay(self.respaldos(m), app: self.id), "\(m.preguntas)")
    }
    
    /// Se turnan: al quitar las dos, iOS borra la carpeta. Entra primero la que se fue antes, con lo suyo, y después la que siguió más tiempo. Vuelve lo último, sin
    /// preguntar, y a ninguna le queda un respaldo de más.
    @Test func alTurnarseVuelveLoUltimo() async throws
    {
        let m = try Mundo()
        let app = try await self.puesta(m), (otra, compartida) = try await self.conOtra(m)
        for vez in 1 ... 2
        {
            try await m.hacer(.deactivate(app))
            try self.escribe(["compartido.txt": "lo último \(vez)"], compartida)
            try await m.hacer(.deactivate(otra))
            try #require(!FileManager.default.fileExists(atPath: compartida.path))
            m.olvidarPreguntas()
            try await m.hacer(.activate(app))
            #expect(self.lee(compartida.appendingPathComponent("compartido.txt")) == (vez == 1 ? "de los dos" : "lo último 1"))
            try await m.hacer(.activate(otra))
            #expect(self.lee(compartida.appendingPathComponent("compartido.txt")) == "lo último \(vez)" && m.preguntas.isEmpty, "\(vez): \(m.preguntas)")
            #expect(Respaldo.porApp(en: self.respaldos(m)).isEmpty, "\(vez): \(Respaldo.porApp(en: self.respaldos(m)).keys)")
        }
    }
    
    /// Cada parte tiene algo que la otra no: con cuál quedarse lo decide la persona. Pasa al activar si las dos siguieron por su cuenta, y al restaurar siempre que haya
    /// cambiado algo, porque ahí no se sabe quién lo cambió. Lo del respaldo no se borra.
    @Test(arguments: [true, false]) func loCompartidoQueCambioSePregunta(activando: Bool) async throws
    {
        let m = try Mundo()
        let app = try await self.puesta(m), (otra, compartida) = try await self.conOtra(m)
        if activando
        {
            try await m.hacer(.deactivate(otra))
            try self.escribe(["compartido.txt": "solo en el respaldo"], compartida)
            try await m.hacer(.deactivate(app))
            try await m.hacer(.activate(otra))
        }
        else
        {
            try await m.hacer(.backup(app))
            try m.telefono.poner("Documents/notas.txt", "de hoy", en: self.id)
            try self.escribe(["compartido.txt": "de hoy"], compartida)
        }
        try self.escribe(["fotos/nueva.jpg": "de la otra"], compartida)
        let op = activando ? AppOperation.activate(app) : .restore(app)
        
        m.olvidarPreguntas()
        m.acepta = false
        #expect(await self.codigo(m, op) == "BACKUP-005")
        #expect(m.preguntas.contains("comparte con: \(otra.name)") && Respaldo.hay(self.respaldos(m), app: self.id) && self.lee(compartida.appendingPathComponent("fotos/nueva.jpg")) == "de la otra", "\(m.preguntas)")
        #expect(activando ? m.telefono.apps[self.id] == nil : self.lee(self.sitio(m, "Documents/notas.txt")) == "de hoy")
        
        m.acepta = true
        try await m.hacer(op)
        #expect(self.lee(self.sitio(m, "Documents/notas.txt")) == "hola" && self.lee(compartida.appendingPathComponent("fotos/nueva.jpg")) == "de la otra")
        #expect(self.lee(compartida.appendingPathComponent("compartido.txt")) == (activando ? "de los dos" : "de hoy"))
        #expect(self.lee(m.respaldo(self.id).appendingPathComponent("\(self.elGrupo(m))/compartido.txt")) == (activando ? "solo en el respaldo" : "de los dos"))
        #expect(Firma.informes.uno(self.id)?.hallazgos.contains { $0.codigo == "BACKUP-009" && $0.detalle.contains(self.elGrupo(m)) } == true)
    }
    
    /// Con la app desactivada, la persona pide uno de sus días para recuperar algo que compartía y la otra estropeó. No es activarla: se pregunta, y ese respaldo no se borra.
    @Test func restaurarUnDiaConLaAppFueraPregunta() async throws
    {
        let m = try Mundo()
        let app = try await self.puesta(m), (otra, compartida) = try await self.conOtra(m), fuera = self.respaldos(m).deletingLastPathComponent().appendingPathComponent("exportado")
        try self.escribe(["compartido.txt": "el día que quiero"], compartida)
        try await m.hacer(.backup(app))
        try FileManager.default.copyItem(at: m.respaldo(self.id), to: fuera)
        try self.escribe(["compartido.txt": "semana 3"], compartida)
        let grupo = self.elGrupo(m)
        try await m.hacer(.deactivate(app))
        try Respaldo.importar(fuera, app: self.id, en: self.respaldos(m))
        try self.escribe(["compartido.txt": "la otra lo estropeó"], compartida)
        let guardado = { self.lee(m.respaldo(self.id).appendingPathComponent(grupo + "/compartido.txt")) }
        
        m.olvidarPreguntas()
        m.acepta = false
        #expect(await self.codigo(m, .restore(app)) == "BACKUP-005")
        #expect(m.preguntas.contains("comparte con: \(otra.name)") && m.telefono.apps[self.id] == nil && guardado() == "el día que quiero", "\(m.preguntas)")
        m.acepta = true
        try await m.hacer(.restore(app))
        #expect(self.lee(self.sitio(m, "Documents/notas.txt")) == "hola" && self.lee(compartida.appendingPathComponent("compartido.txt")) == "la otra lo estropeó" && guardado() == "el día que quiero")
    }
    
    /// Una activación se cortó con el ayudante puesto, que se anuncia con el nombre de la app. Al terminarla, ella sigue sin estar: no se pregunta por lo que la otra siguió
    /// usando, y si tampoco sale, no queda puesta y vacía.
    @Test(arguments: [true, false]) func terminarUnaActivacionCortadaNoPregunta(otraVezFalla: Bool) async throws
    {
        let m = try Mundo()
        let app = try await self.puesta(m), (_, compartida) = try await self.conOtra(m)
        try await m.hacer(.deactivate(app))
        try self.escribe(["compartido.txt": "de la otra"], compartida)
        m.telefono.ayudante = .muereSiempre
        #expect(await self.codigo(m, .activate(app)) == "BACKUP-008" && m.telefono.esElAyudante(self.id))
        m.telefono.ayudante = .contesta
        m.olvidarPreguntas()
        if otraVezFalla
        {
            m.antesDe = { paso, _, c in if c.ayudantePuesto, paso == .sendApp { throw CocoaError(.fileWriteUnknown) } }
            let dice = await self.codigo(m, .activate(app))
            #expect(dice != nil && dice != "BACKUP-008" && m.telefono.apps[self.id] == nil && Respaldo.hay(self.respaldos(m), app: self.id), "\(dice ?? "nada")")
            m.antesDe = { _, _, _ in }
        }
        try await m.hacer(.activate(app))
        #expect(m.preguntas.isEmpty && !m.telefono.esElAyudante(self.id) && self.lee(self.sitio(m, "Documents/notas.txt")) == "hola", "\(m.preguntas)")
        #expect(self.lee(compartida.appendingPathComponent("compartido.txt")) == "de la otra" && !Respaldo.hay(self.respaldos(m), app: self.id))
    }
    
    /// Lo que aconseja esa pregunta: con la otra desactivada, lo que compartían ese día vuelve con lo demás, sin preguntar. Da igual si la primera estaba puesta.
    @Test(arguments: [true, false]) func conLaOtraFueraVuelveLoQueCompartian(activando: Bool) async throws
    {
        let m = try Mundo()
        let app = try await self.puesta(m), (otra, compartida) = try await self.conOtra(m)
        try await m.hacer(activando ? .deactivate(app) : .backup(app))
        try FileManager.default.removeItem(at: compartida.appendingPathComponent("compartido.txt"))
        try self.escribe(["fotos/nueva.jpg": "de la otra"], compartida)
        try await m.hacer(.deactivate(otra))
        m.olvidarPreguntas()
        try await m.hacer(activando ? .activate(app) : .restore(app))
        #expect(self.lee(compartida.appendingPathComponent("compartido.txt")) == "de los dos" && m.preguntas.isEmpty && !Respaldo.hay(self.respaldos(m), app: self.id), "\(m.preguntas)")
        // y lo de la otra sigue en el suyo
        #expect(self.lee(m.respaldo(otra.resignedBundleIdentifier).appendingPathComponent("\(self.elGrupo(m))/fotos/nueva.jpg")) == "de la otra")
    }
    
    /// La app pasa por una versión sin su grupo, se respalda así, y vuelve a tenerlo con la carpeta vacía. Lo que guardaba ahí sigue en algún respaldo.
    @Test func unGrupoQueVuelveVacioNoPierdeLoQueGuardaba() async throws
    {
        let m = try Mundo()
        let app = try await self.puesta(m)
        try m.telefono.poner("partidas.db", "tres semanas", en: self.id, grupo: true)
        try await m.hacer(.deactivate(app))
        try await m.hacer(.install(m.app("com.ejemplo.d", [:])))
        try await m.hacer(.restore(m.instaladas[0]))
        #expect(Firma.informes.uno(self.id)?.hallazgos.contains { $0.codigo == "GROUP-018" } == true)
        try await m.hacer(.backup(m.instaladas[0]))
        try await m.hacer(.install(self.paquete(m)))
        try m.telefono.poner("partidas.db", "vacía", en: self.id, grupo: true)
        try await m.hacer(.backup(m.instaladas[0]))
        let guardadas = (try FileManager.default.subpathsOfDirectory(atPath: self.respaldos(m).path)).filter { $0.hasSuffix("partidas.db") }.map { self.lee(self.respaldos(m).appendingPathComponent($0)) }
        #expect(guardadas.contains("tres semanas") && guardadas.contains("vacía"), "\(guardadas)")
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
