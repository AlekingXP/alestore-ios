import Foundation
import Testing
@testable import SideSign
@testable import SideStore

/// Qué queda cuando algo falla: en cada paso de cada operación, y con el ayudante de respaldos en todas las formas de no contestar.
@Suite(.serialized) struct Cortes
{
    private static let corte = Telefono.Rechazo("InvalidVPN: broken pipe")
    private let id = "com.ejemplo.d.ABCDE12345"
    
    /// Una app con su widget, su grupo y datos de todas clases.
    private func puesta(_ m: Mundo) async throws -> InstalledApp
    {
        let grupo = [Firma.grupos: ["group.com.ejemplo.d"]]
        try await m.hacer(.install(m.app("com.ejemplo.d", grupo, [".widget": grupo])))
        for (ruta, que) in [("Documents/notas.txt", "hola"), ("Documents/.oculto", "también"), ("Library/Preferences/a.plist", "ajustes")] { try m.telefono.poner(ruta, que, en: self.id) }
        try m.telefono.poner("compartido.txt", "de los dos", en: self.id, grupo: true)
        return m.instaladas[0]
    }
    
    private func codigo(_ m: Mundo, _ op: AppOperation) async -> String?
    {
        do { try await m.hacer(op); return nil } catch { return (error as? Firma.NoSePudo)?.codigo ?? (error is CancellationError ? "cancelada" : "\(error)") }
    }
    
    private func quitarFirma(_ x: [String: String]) -> [String: String] { x.filter { !$0.key.contains(".alestore-restauracion") } }
    
    // MARK: Un corte en cada paso
    
    // cada una por separado: así se pueden correr a la vez
    @Test func cortesAlFirmar() async throws { try await self.unCorteEnCadaPaso(.firmar) }
    @Test func cortesAlRenovar() async throws { try await self.unCorteEnCadaPaso(.renovar) }
    @Test func cortesAlRespaldar() async throws { try await self.unCorteEnCadaPaso(.respaldar) }
    @Test func cortesAlRestaurar() async throws { try await self.unCorteEnCadaPaso(.restaurar) }
    @Test func cortesAlDesactivar() async throws { try await self.unCorteQuitandoOPoniendo(activa: false) }
    @Test func cortesAlActivar() async throws { try await self.unCorteQuitandoOPoniendo(activa: true) }
    
    /// En cada paso se corta la conexión, y en otra vuelta se cancela. Al final, la app abre con todo lo suyo, el ayudante no se queda, no sobran temporales y se
    /// puede volver a intentar.
    private func unCorteEnCadaPaso(_ cual: AppOperation.Prueba) async throws
    {
        let pasos = PipelineStepDefinition.steps(for: cual.op(InstalledApp())).map(\.step)
        for cancela in [false, true]
        {
            let m = try Mundo()
            let app = try await self.puesta(m)
            if cual == .restaurar { try await m.hacer(.backup(app)) }
            let datos = m.telefono.todo(self.id)
            for n in pasos.indices
            {
                let (paso, vez) = (pasos[n], pasos[...n].filter { $0 == pasos[n] }.count)
                m.antesDe = { x, v, _ in
                    guard x == paso, v == vez else { return }
                    if cancela { throw CancellationError() }
                    throw Self.corte
                }
                let dice = await self.codigo(m, cual.op(app)), donde = "\(cual), paso \(n) \(paso), cancela: \(cancela), dice \(dice ?? "nada")"
                #expect(dice != nil && dice != "BACKUP-008", "\(donde)")
                #expect(throws: Never.self, "\(donde)") { try m.telefono.abrir(self.id) }
                #expect(!m.telefono.esElAyudante(self.id) && app.isActive && UserDefaults.standard.ayudantesPuestos.isEmpty, "\(donde)")
                #expect(m.telefono.todo(self.id) == datos, "\(donde)")
                #expect(m.temporales.isEmpty, "\(donde): \(m.temporales)")
                if cual == .restaurar
                {
                    // solo se borra cuando ya volvió todo, y eso es lo penúltimo
                    let hay = FileManager.default.fileExists(atPath: m.respaldo(self.id).path)
                    #expect(hay || paso == .cleanStagedApp, "\(donde)")
                    m.antesDe = { _, _, _ in }
                    if hay { #expect(throws: Never.self, "\(donde)") { try Respaldo.comprobar(m.respaldo(self.id), app: self.id) } } else { try await m.hacer(.backup(app)) }
                }
                #expect(Firma.informes.uno(self.id)?.instalada == true, "\(donde)")
            }
            m.antesDe = { _, _, _ in }
            try await m.hacer(cual.op(app))
            #expect(m.telefono.todo(self.id) == datos && !m.telefono.esElAyudante(self.id))
        }
    }
    
    /// Desactivar y activar quitan y ponen la app: nunca puede faltar a la vez de los dos sitios, el teléfono y su respaldo.
    private func unCorteQuitandoOPoniendo(activa: Bool) async throws
    {
        let pasos = (activa ? PipelineStepDefinition.activate : PipelineStepDefinition.deactivate).map(\.step)
        let m = try Mundo()
        let app = try await self.puesta(m)
        let datos = m.telefono.todo(self.id)
        if activa { try await m.hacer(.deactivate(app)) }
        for n in pasos.indices
        {
            let (paso, vez) = (pasos[n], pasos[...n].filter { $0 == pasos[n] }.count)
            m.antesDe = { x, v, _ in if x == paso, v == vez { throw Self.corte } }
            let dice = await self.codigo(m, activa ? .activate(app) : .deactivate(app)), donde = "activa: \(activa), paso \(n) \(paso), dice \(dice ?? "nada")"
            #expect(dice != nil && dice != "BACKUP-008" && !m.telefono.esElAyudante(self.id) && UserDefaults.standard.ayudantesPuestos.isEmpty, "\(donde)")
            #expect(m.temporales.isEmpty, "\(donde)")
            if m.telefono.apps[self.id] != nil { #expect(m.telefono.todo(self.id) == datos && app.isActive, "\(donde)") }
            else { #expect(throws: Never.self, "\(donde)") { try Respaldo.comprobar(m.respaldo(self.id), app: self.id) } }
            // se deja como estaba para el paso siguiente
            m.antesDe = { _, _, _ in }
            if activa, m.telefono.apps[self.id] != nil { try await m.hacer(.deactivate(app)) }
            if !activa, m.telefono.apps[self.id] == nil { try await m.hacer(.activate(app)) }
        }
        try await m.hacer(activa ? .activate(app) : .deactivate(app))
        if !activa { try await m.hacer(.activate(app)) }
        #expect(m.telefono.todo(self.id) == datos)
    }
    
    /// Con la app ya en el teléfono, un fallo al guardar algo no la saca de la lista. Y si no llegó a entrar, no aparece.
    @Test func laQueYaEntroSeQuedaEnLaLista() async throws
    {
        for (paso, esta) in [(PipelineStep.installApp, false), (.cacheSigningCert, true), (.cleanStagedApp, true)]
        {
            let m = try Mundo()
            m.antesDe = { x, _, _ in if x == paso { throw Self.corte } }
            #expect(await self.codigo(m, .install(try m.app("com.ejemplo.d", [:]))) != nil)
            #expect(m.instaladas.map(\.resignedBundleIdentifier) == (esta ? [self.id] : []) && (m.telefono.apps[self.id] != nil) == esta, "\(paso)")
        }
    }
    
    // MARK: Cancelar de verdad
    
    /// Por dónde se cancela: la tarea entera, o la barra de la app, que es lo que toca el botón de «Mis apps».
    private enum Freno { case tarea, barra }
    private final class Vista: @unchecked Sendable { var (tarea, pasos): (Task<Void, Error>?, [PipelineStep]) = (nil, []) }
    
    @Test func cancelarLaTareaEnCadaPaso() async throws { try await self.cancelarEnCadaPaso(.tarea) }
    @Test func cancelarConElBotonEnCadaPaso() async throws { try await self.cancelarEnCadaPaso(.barra) }
    
    /// Antes de que entre el ayudante se detiene ahí mismo, sin tocar el teléfono. Después no se queda a medias: termina, o lo deshace, y la app acaba puesta.
    private func cancelarEnCadaPaso(_ freno: Freno) async throws
    {
        for cual in AppOperation.Prueba.allCases
        {
            let pasos = PipelineStepDefinition.steps(for: cual.op(InstalledApp())).map(\.step)
            let m = try Mundo(), app = try await self.puesta(m)
            if cual == .restaurar { try await m.hacer(.backup(app)) }
            let datos = m.telefono.todo(self.id), toca = pasos.firstIndex { [.sendApp, .refreshApp].contains($0) }!
            for n in pasos.indices
            {
                let (paso, vez, v) = (pasos[n], pasos[...n].filter { $0 == pasos[n] }.count, Vista())
                let entraElAyudante = pasos.firstIndex(of: .useBackupApp) ?? pasos.endIndex, intentos = m.telefono.intentos
                m.antesDe = { x, van, _ in
                    v.pasos.append(x)
                    guard x == paso, van == vez else { return }
                    while v.tarea == nil { await Task.yield() }
                    if freno == .tarea { v.tarea!.cancel() } else { m.encargado.progress(for: cual.op(app))!.cancel() }
                }
                v.tarea = Task { try await m.hacer(cual.op(app)) }
                let salio = await v.tarea!.result, donde = "\(cual), \(freno), paso \(n) \(paso): \(salio), \(v.pasos.dropFirst(n))"
                if n < entraElAyudante, n + 1 < pasos.count
                {
                    #expect(throws: CancellationError.self, "\(donde)") { try salio.get() }
                    #expect(v.pasos.count == n + 1 && (n >= toca || m.telefono.intentos == intentos), "\(donde)")
                }
                if n >= entraElAyudante, freno == .tarea
                {
                    #expect(throws: Never.self, "\(donde)") { try salio.get() }
                    #expect(v.pasos == pasos, "\(donde)")
                }
                #expect(throws: Never.self, "\(donde)") { try m.telefono.abrir(self.id) }
                #expect(!m.telefono.esElAyudante(self.id) && app.isActive && UserDefaults.standard.ayudantesPuestos.isEmpty, "\(donde)")
                #expect(m.telefono.todo(self.id) == datos && m.temporales.isEmpty, "\(donde)")
                m.antesDe = { _, _, _ in }
                if cual == .restaurar, !Respaldo.existe(m.respaldo(self.id)) { try await m.hacer(.backup(app)) }
            }
        }
    }
    
    /// Si la app ni siquiera se puede volver a firmar, se sabe antes de tocar el teléfono: no se manda nada.
    @Test func siLaAppNoSePuedeFirmarElAyudanteNiEntra() async throws
    {
        let m = try Mundo()
        let app = try await self.puesta(m)
        let antes = m.telefono.intentos
        // su copia guardada se estropeó: a su widget le falta la lista
        try Data("roto".utf8).write(to: app.fileURL.appendingPathComponent("PlugIns/widget.appex/Info.plist"))
        for op in [AppOperation.backup(app), .deactivate(app)] { #expect(await self.codigo(m, op) != nil) }
        #expect(m.telefono.intentos == antes)
        try m.telefono.abrir(self.id)
    }
    
    // MARK: El ayudante que no contesta
    
    @Test func elEnlaceDeVueltaSePuedePerder() async throws
    {
        let m = try Mundo()
        let app = try await self.puesta(m)
        let datos = m.telefono.todo(self.id)
        m.telefono.ayudante = .pierdeElEnlace
        for op in [AppOperation.backup(app), .deactivate(app), .activate(app)] { try await m.hacer(op) }
        #expect(m.telefono.todo(self.id) == datos)
    }
    
    @Test func siLoCierranAMitadSeVuelveAAbrir() async throws
    {
        let m = try Mundo()
        let app = try await self.puesta(m)
        let datos = m.telefono.todo(self.id)
        for op in [AppOperation.backup(app), .restore(app), .deactivate(app), .activate(app)]
        {
            (m.telefono.ayudante) = .muereUnaVez
            let antes = m.telefono.aperturas
            try await m.hacer(op)
            #expect(m.telefono.aperturas == antes + 2, "\(op)")
        }
        #expect(m.telefono.todo(self.id) == datos)
    }
    
    /// No contesta nunca: ni se da por hecho el respaldo ni se quita la app, que vuelve a su sitio.
    @Test func siNoContestaNuncaLaAppVuelve() async throws
    {
        let m = try Mundo()
        let app = try await self.puesta(m)
        let datos = m.telefono.todo(self.id)
        m.telefono.ayudante = .noHaceNada
        for op in [AppOperation.backup(app), .deactivate(app)]
        {
            #expect(await self.codigo(m, op) == "BACKUP-004", "\(op)")
            #expect(m.telefono.todo(self.id) == datos && !m.telefono.esElAyudante(self.id) && app.isActive, "\(op)")
        }
        // sin haber empezado a devolver nada, también se puede quitar
        m.telefono.ayudante = .contesta
        try await m.hacer(.backup(app))
        m.telefono.ayudante = .noHaceNada
        #expect(await self.codigo(m, .restore(app)) == "BACKUP-005")
        #expect(m.telefono.todo(self.id) == datos && !m.telefono.esElAyudante(self.id))
    }
    
    /// Muere devolviendo los datos: solo él puede dejarlos enteros. Se queda, se dice, y la siguiente restauración lo termina.
    @Test func siMuereRestaurandoSeQuedaHastaTerminar() async throws
    {
        let m = try Mundo()
        let app = try await self.puesta(m)
        let datos = m.telefono.todo(self.id)
        try await m.hacer(.backup(app))
        m.telefono.ayudante = .muereSiempre
        #expect(await self.codigo(m, .restore(app)) == "BACKUP-008")
        #expect(m.telefono.esElAyudante(self.id) && UserDefaults.standard.ayudantesPuestos == [self.id: "restaurar"])
        try Respaldo.comprobar(m.respaldo(self.id), app: self.id)
        m.telefono.ayudante = .contesta
        try await m.hacer(.restore(app))
        #expect(m.telefono.todo(self.id) == datos && !m.telefono.esElAyudante(self.id) && UserDefaults.standard.ayudantesPuestos.isEmpty)
    }
    
    /// Si tampoco se puede volver a poner, se dice qué pasó y qué hacer, y volver a firmarla lo arregla.
    @Test func siTampocoVuelveSeDiceYSeArreglaDespues() async throws
    {
        let m = try Mundo()
        let app = try await self.puesta(m)
        let datos = m.telefono.todo(self.id)
        m.antesDe = { paso, _, c in if c.ayudantePuesto, paso == .sendApp { throw Self.corte } }
        #expect(await self.codigo(m, .backup(app)) == "BACKUP-008")
        #expect(m.telefono.esElAyudante(self.id) && UserDefaults.standard.ayudantesPuestos == [self.id: "respaldar"])
        #expect(Firma.informes.intentos.uno(self.id)?.hallazgos.contains { $0.codigo == "BACKUP-008" } == true)
        m.antesDe = { _, _, _ in }
        try await m.hacer(.resign(app))
        #expect(m.telefono.todo(self.id) == datos && !m.telefono.esElAyudante(self.id) && UserDefaults.standard.ayudantesPuestos.isEmpty)
    }
    
    /// Después de un respaldo la app vuelve igual: con las extensiones que tenía y con los mismos perfiles, sin preguntar otra vez.
    @Test func laAppVuelveConSusExtensionesYNadaMas() async throws
    {
        for unSoloPerfil in [false, true]
        {
            let m = try Mundo()
            let grupo = [Firma.grupos: ["group.com.ejemplo.d"]]
            m.unSoloPerfil = unSoloPerfil
            m.quita = { !unSoloPerfil && $0.bundleIdentifier.hasSuffix(".aviso") }
            try await m.hacer(.install(m.app("com.ejemplo.d", grupo, [".widget": grupo, ".aviso": [:]])))
            let (app, partes) = (m.instaladas[0], m.telefono.apps[self.id]!.map(\.id).sorted())
            #expect(partes.count == (unSoloPerfil ? 3 : 2))
            // en los ajustes de ahora se quitarían todas
            m.quita = { _ in true }
            let antes = m.preguntas.count
            for op in [AppOperation.backup(app), .restore(app), .deactivate(app), .activate(app)]
            {
                try await m.hacer(op)
                if m.telefono.apps[self.id] != nil { #expect(m.telefono.apps[self.id]!.map(\.id).sorted() == partes, "\(op), un solo perfil: \(unSoloPerfil)") }
            }
            #expect(!m.preguntas[antes...].contains("extensiones") && !m.portal.pedidos().contains { $0.hasSuffix(".aviso") })
            #expect(m.portal.ids(m.cuenta.equipo).count == (unSoloPerfil ? 1 : 2))
            #expect(unSoloPerfil || Firma.informes.uno(self.id)?.hallazgos.contains { $0.codigo == "IPA-004" && $0.detalle.contains("tampoco") } == true)
        }
    }
    
    // MARK: Quitar la app
    
    /// La conexión falla al quitarla: si el iPhone no hizo caso, sigue ahí con lo suyo. Si sí, está desactivada con su respaldo, y no se pone otra vez vacía.
    @Test func siSeCortaAlQuitarla() async throws
    {
        for corte in [Telefono.Corte.antes, .despues]
        {
            let m = try Mundo()
            let app = try await self.puesta(m)
            let datos = m.telefono.todo(self.id)
            m.telefono.seCorta = corte
            #expect((await self.codigo(m, .deactivate(app)) == nil) == (corte == .despues))
            m.telefono.seCorta = nil
            if corte == .antes { #expect(app.isActive && m.telefono.todo(self.id) == datos) }
            else
            {
                #expect(!app.isActive && m.telefono.apps[self.id] == nil)
                try await m.hacer(.activate(app))
                #expect(m.telefono.todo(self.id) == datos)
            }
        }
    }
    
    /// Si no se puede apuntar que está inactiva, no se quita.
    @Test func siLaBaseDeDatosNoGuardaNoSeQuita() async throws
    {
        let m = try Mundo()
        let app = try await self.puesta(m)
        let datos = m.telefono.todo(self.id)
        m.noGuarda = true
        #expect(await self.codigo(m, .deactivate(app)) != nil)
        #expect(m.telefono.todo(self.id) == datos && !m.telefono.esElAyudante(self.id))
    }
    
    /// Instalada otra vez sin sus datos, respaldarla guardaría la app vacía encima de lo único que queda de ellos.
    @Test func unaAppVaciaNoSeRespaldaEncimaDeSusDatos() async throws
    {
        let m = try Mundo()
        let app = try await self.puesta(m)
        let datos = m.telefono.todo(self.id)
        try await m.hacer(.deactivate(app))
        let grupo = [Firma.grupos: ["group.com.ejemplo.d"]]
        try await m.hacer(.install(m.app("com.ejemplo.d", grupo, [".widget": grupo])))
        #expect(app.isActive && m.telefono.todo(self.id) != datos)
        m.acepta = false
        for op in [AppOperation.backup(app), .deactivate(app)] { #expect(await self.codigo(m, op) == "BACKUP-007" && m.preguntas.last == "tiene sus datos") }
        m.acepta = true
        try await m.hacer(.restore(app))
        #expect(m.telefono.todo(self.id) == datos)
        try await m.hacer(.backup(app))
    }
    
    /// Una app desactivada con la 0.1.7: su respaldo no trae lista y nadie dejó la marca. Al abrir la versión nueva se marca, y entonces está igual de protegida.
    @Test func lasDesactivadasConUnaVersionViejaSeMarcanAlAbrir() async throws
    {
        let m = try Mundo()
        let app = try await self.puesta(m)
        let (datos, respaldos) = (m.telefono.todo(self.id), m.respaldo(self.id).deletingLastPathComponent())
        try await m.hacer(.deactivate(app))
        Respaldo.quitarMarca(respaldos, app: self.id)
        try FileManager.default.removeItem(at: m.respaldo(self.id).appendingPathComponent(Respaldo.archivoDelManifiesto))
        Keychain.shared.sellos = [:]
        
        FileManager.default.marcarDesactivadas(m.instaladas)
        #expect(Respaldo.sinDevolver(respaldos, app: self.id))
        let grupo = [Firma.grupos: ["group.com.ejemplo.d"]]
        try await m.hacer(.install(m.app("com.ejemplo.d", grupo, [".widget": grupo])))
        m.acepta = nil // nadie delante
        for op in [AppOperation.backup(app), .deactivate(app)] { #expect(await self.codigo(m, op) == "BACKUP-007", "\(op)") }
        m.acepta = true
        // vale, y se dice que es de antes
        try await m.hacer(.restore(app))
        #expect(m.telefono.todo(self.id) == datos && m.preguntas.last == "respaldo: viejo")
        
        // una que está puesta tiene sus datos, y marcarla no la dejaría respaldar
        #expect(Respaldo.hay(respaldos, app: self.id))
        for activa in [true, false]
        {
            app.isActive = activa
            FileManager.default.marcarDesactivadas(m.instaladas)
            #expect(!Respaldo.sinDevolver(respaldos, app: self.id), "activa: \(activa)")
        }
    }
    
    /// Y si ya la habían vuelto a firmar vacía con la versión vieja, no hay marca que valga: lo que no se puede es borrar el único bueno.
    @Test func elRespaldoViejoDeUnaAppVaciaSeGuarda() async throws
    {
        let m = try Mundo()
        let app = try await self.puesta(m)
        try await m.hacer(.backup(app))
        try FileManager.default.removeItem(at: m.respaldo(self.id).appendingPathComponent(Respaldo.archivoDelManifiesto))
        try FileManager.default.removeItem(at: m.telefono.sitio("Documents/notas.txt", de: self.id))
        for op in [AppOperation.backup(app), .backup(app), .deactivate(app), .activate(app)] { try await m.hacer(op) }
        let bak = Respaldo.lugarDelDeAntes(m.respaldo(self.id).deletingLastPathComponent(), self.id)
        #expect((try? String(contentsOf: bak.appendingPathComponent("App/Documents/notas.txt"), encoding: .utf8)) == "hola")
    }
    
    /// La marca se escribe antes de mandar quitar la app: si AleStore muere ahí, al volver se sabe que entraría vacía. Si al final no se quitó, no queda.
    @Test func laMarcaSeEscribeAntesDeQuitarLaApp() async throws
    {
        let m = try Mundo()
        let app = try await self.puesta(m)
        let (datos, respaldos) = (m.telefono.todo(self.id), m.respaldo(self.id).deletingLastPathComponent())
        final class Vista: @unchecked Sendable { var estaba: [Bool] = [] }
        let v = Vista()
        m.telefono.alQuitar = { v.estaba.append(Respaldo.sinDevolver(respaldos, app: $0)) }
        m.telefono.seCorta = .antes
        #expect(await self.codigo(m, .deactivate(app)) != nil)
        #expect(v.estaba == [true] && !Respaldo.sinDevolver(respaldos, app: self.id) && m.telefono.todo(self.id) == datos)
        try await m.hacer(.backup(app))
        
        // se cerró justo después de quitarla: sigue apuntado que el ayudante estaba puesto
        m.telefono.seCorta = nil
        try await m.hacer(.deactivate(app))
        UserDefaults.standard.ayudantesPuestos = [self.id: "desactivar"]
        #expect(v.estaba == [true, true] && LoPendiente(haciendo: UserDefaults.standard.ayudantesPuestos[self.id], app: self.id, en: respaldos) == .activar)
        try await m.hacer(.activate(app))
        #expect(m.telefono.todo(self.id) == datos && UserDefaults.standard.ayudantesPuestos.isEmpty && !Respaldo.sinDevolver(respaldos, app: self.id))
    }
    
    /// El ayudante se quedó en el lugar de la app al desactivarla. Sin la marca no se llegó a quitar, y sus datos son más nuevos que los del respaldo que haya.
    @Test func loQueSeQuedoAMediasSeTerminaSinPerderDatos() async throws
    {
        for conMarca in [false, true]
        {
            let m = try Mundo()
            let app = try await self.puesta(m)
            let respaldos = m.respaldo(self.id).deletingLastPathComponent()
            try await m.hacer(.backup(app))
            try m.telefono.poner("Documents/notas.txt", "de hoy", en: self.id)
            let datos = m.telefono.todo(self.id)
            m.telefono.seCorta = .antes
            m.antesDe = { paso, _, c in if c.ayudantePuesto, paso == .sendApp { throw Self.corte } }
            #expect(await self.codigo(m, .deactivate(app)) == "BACKUP-008" && m.telefono.esElAyudante(self.id))
            (m.telefono.seCorta, m.antesDe) = (nil, { _, _, _ in })
            if conMarca { try Respaldo.marcarSinDevolver(respaldos, app: self.id) }
            let como = LoPendiente(haciendo: UserDefaults.standard.ayudantesPuestos[self.id], app: self.id, en: respaldos)
            #expect(como == (conMarca ? .activar : .firmar))
            try await m.hacer(como == .activar ? .activate(app) : .resign(app))
            #expect(m.telefono.todo(self.id) == datos && !m.telefono.esElAyudante(self.id) && UserDefaults.standard.ayudantesPuestos.isEmpty, "con marca: \(conMarca)")
        }
        let (nada, con) = (Mundo.raiz.appendingPathComponent("nada"), Mundo.raiz.appendingPathComponent("con"))
        try FileManager.default.createDirectory(at: Respaldo.lugar(con, self.id).appendingPathComponent(GruposDeRespaldo.deLaApp), withIntermediateDirectories: true)
        for (haciendo, sinRespaldo, conRespaldo) in [("restaurar", LoPendiente.firmar, LoPendiente.restaurar), ("activar", .activar, .activar), ("respaldar", .firmar, .firmar), ("desactivar", .firmar, .firmar)]
        {
            #expect(LoPendiente(haciendo: haciendo, app: self.id, en: nada) == sinRespaldo && LoPendiente(haciendo: haciendo, app: self.id, en: con) == conRespaldo, "\(haciendo)")
        }
    }
    
    // MARK: De dónde viene el respaldo
    
    /// Cambiado y vuelto a sellar está entero, pero no es el que AleStore confirmó.
    @Test func unRespaldoCambiadoYVueltoASellarSePregunta() async throws
    {
        let m = try Mundo()
        let app = try await self.puesta(m)
        let datos = m.telefono.todo(self.id)
        try await m.hacer(.backup(app))
        try await m.hacer(.restore(app))
        #expect(!m.preguntas.contains { $0.hasPrefix("respaldo:") })
        try await m.hacer(.backup(app))
        let suyo = m.respaldo(self.id), notas = suyo.appendingPathComponent("App/Documents/notas.txt")
        var x = try #require(try Respaldo.manifiesto(de: suyo))
        try Data("otra cosa".utf8).write(to: notas)
        let i = try #require(x.fichas.firstIndex { $0.ruta == "App/Documents/notas.txt" })
        (x.fichas[i].sha256, x.fichas[i].bytes) = try Respaldo.resumen(notas)
        x.sello = x.suSello()
        try JSONEncoder().encode(x).write(to: suyo.appendingPathComponent(Respaldo.archivoDelManifiesto))
        try Respaldo.comprobar(suyo, app: self.id)
        
        let antes = m.telefono.intentos
        #expect(await self.codigo(m, .restore(app)) == "cancelada")
        #expect(m.preguntas.last == "respaldo: deFuera" && m.telefono.intentos == antes && m.telefono.todo(self.id) == datos && Respaldo.existe(notas))
        m.aceptaDeFuera = true
        try await m.hacer(.restore(app))
        #expect(m.telefono.todo(self.id)["app/Documents/notas.txt"] == "otra cosa")
    }
    
    /// Uno que llega de fuera se pregunta aunque AleStore nunca hubiera guardado ninguno de esa app. El suyo, exportado y vuelto a traer, no.
    @Test func elZipVaYVuelveYSeSabeDeQuienEs() async throws
    {
        let m = try Mundo()
        let app = try await self.puesta(m)
        try m.telefono.poner("Documents/grande.bin", String(repeating: "no se repite ", count: 50_000), en: self.id)
        try FileManager.default.createSymbolicLink(atPath: m.telefono.sitio("Documents/acceso", de: self.id).path, withDestinationPath: "grande.bin")
        try await m.hacer(.backup(app))
        let hecho = try Respaldo.comprobar(m.respaldo(self.id), app: self.id)
        let zip = try FileManager.default.comprimirRespaldo(de: self.id, nombre: "Notas / 2")
        // el enlace va como enlace, y lo que señala solo una vez
        let resumen = try Firma.Paquete.revisar(zip, deApp: false)
        #expect(zip.lastPathComponent == "Notas - 2 Backup.zip" && resumen.enlaces == ["App/Documents/acceso"] && resumen.descomprimido < hecho.bytes + 20_000)
        
        #expect(try FileManager.default.importarRespaldo(zip, de: self.id))
        #expect(try Respaldo.comprobar(m.respaldo(self.id), app: self.id) == hecho && FileManager.default.origenDelRespaldo(self.id) == .suyo)
        // en un iPhone que no lo conoce
        Keychain.shared.sellos = [:]
        #expect(try FileManager.default.origenDelRespaldo(self.id) == .viejo)
        #expect(try FileManager.default.importarRespaldo(zip, de: self.id) && FileManager.default.origenDelRespaldo(self.id) == .deFuera)
        #expect(m.temporales.isEmpty)
    }
    
    /// Antes de abrirlo: una bomba, uno que se sale de su carpeta y uno que no es un ZIP no llegan a tocar nada.
    @Test func unZipPeligrosoNoSeAbre() async throws
    {
        let m = try Mundo()
        let app = try await self.puesta(m)
        try await m.hacer(.backup(app))
        let t = Mundo.raiz.appendingPathComponent("zips/dentro/App")
        try FileManager.default.createDirectory(at: t, withIntermediateDirectories: true)
        try Data("fuera".utf8).write(to: Mundo.raiz.appendingPathComponent("zips/fuera.txt"))
        _ = try Taller.corre(["sh", "-c", "cd \"$1\" && truncate -s 100M App/ceros && zip -qr ../bomba.zip App && zip -q ../sale.zip ../fuera.txt && echo hola > ../roto.zip", "sh", t.deletingLastPathComponent().path])
        Keychain.shared.sellos = [:]
        for (nombre, espera) in [("bomba", "IPA-009"), ("sale", "IPA-008"), ("roto", "IPA-010")]
        {
            let x = #expect(throws: (any Error).self) { try FileManager.default.importarRespaldo(Mundo.raiz.appendingPathComponent("zips/\(nombre).zip"), de: self.id) }
            #expect((x as? Firma.NoSePudo)?.codigo == espera, "\(nombre): \(String(describing: x))")
        }
        try Respaldo.comprobar(m.respaldo(self.id), app: self.id)
        #expect(!Respaldo.existe(Respaldo.lugarDelDeAntes(m.respaldo(self.id).deletingLastPathComponent(), self.id)) && m.temporales.isEmpty)
        // uno que no entró no cambia lo que se sabe del que hay
        #expect(try FileManager.default.origenDelRespaldo(self.id) == .viejo)
    }
    
    @Test func restaurarSinRespaldoSeDiceAntesDeTocarNada() async throws
    {
        let m = try Mundo()
        let app = try await self.puesta(m)
        let antes = m.telefono.intentos
        #expect(await self.codigo(m, .restore(app)) == "BACKUP-006" && m.telefono.intentos == antes)
    }
    
    // MARK: Lo que no se deja copiar
    
    /// Un archivo que iOS no deja leer. Al desactivar no se pregunta: la app se queda. Al respaldar decide la persona, con su nombre delante.
    @Test func unArchivoQueNoSeDejaLeer() async throws
    {
        let m = try Mundo()
        let app = try await self.puesta(m)
        try m.telefono.poner("Documents/cerrado/a.bin", "x", en: self.id)
        m.telefono.cerrados = ["a.bin"]
        defer { m.telefono.cerrados = [] }
        #expect(await self.codigo(m, .deactivate(app)) == "BACKUP-001" && app.isActive && m.preguntas.allSatisfy { !$0.hasPrefix("guarda sin") })
        #expect(await self.codigo(m, .backup(app)) == "BACKUP-001" && m.preguntas.last?.contains("cerrado") == true)
        m.sigueSinArchivos = true
        try await m.hacer(.backup(app))
        #expect(Firma.informes.uno(self.id)?.hallazgos.contains { $0.codigo == "BACKUP-009" && $0.detalle.contains("cerrado") } == true)
    }
    
    /// Un respaldo con un byte cambiado: se dice cuál, y se puede recuperar lo demás sin que el respaldo se borre.
    @Test func unRespaldoDanadoDevuelveLoDemas() async throws
    {
        let m = try Mundo()
        let app = try await self.puesta(m)
        let datos = m.telefono.todo(self.id)
        try await m.hacer(.backup(app))
        try Data("holA".utf8).write(to: m.respaldo(self.id).appendingPathComponent("App/Documents/notas.txt"))
        #expect(await self.codigo(m, .restore(app)) == "BACKUP-002" && m.telefono.todo(self.id) == datos && m.preguntas.last?.contains("notas.txt") == true)
        try m.telefono.poner("Library/Preferences/a.plist", "de ahora", en: self.id)
        m.sigueSinArchivos = true
        try await m.hacer(.restore(app))
        #expect(m.telefono.todo(self.id)["app/Library/Preferences/a.plist"] == "ajustes" && FileManager.default.fileExists(atPath: m.respaldo(self.id).path))
        #expect(Firma.informes.uno(self.id)?.hallazgos.contains { $0.codigo == "BACKUP-009" } == true)
    }
    
    // MARK: La firma del ayudante
    
    /// Demuestra que el hueco con que sale compilado no llega a ninguna firma, y que solo lleva los grupos de la app y el de AleStore.
    @Test func elAyudanteFirmadoNoLlevaHuecosNiGruposDeMas() async throws
    {
        #expect(try Mundo().ayudante.path.isEmpty == false)
        for anterior in [false, true]
        {
            let m = try Mundo()
            let suyo = try #require(ALTApplication(fileURL: Firma.abrir(m.ayudante, en: Mundo.raiz.appendingPathComponent("ayudante-abierto"))))
            #expect(suyo.entitlements[.appGroups] as? [String] == ["group.$(APP_GROUP_IDENTIFIER)"])
            UserDefaults.standard.usaMotorAnterior = anterior
            let app = try await self.puesta(m)
            for op in [AppOperation.backup(app), .restore(app), .deactivate(app), .activate(app)] { try await m.hacer(op) }
            #expect(m.telefono.ayudantes.count == 4)
            for permisos in m.telefono.ayudantes
            {
                #expect(Set(permisos["com.apple.security.application-groups"] as? [String] ?? []) == ["group.com.ejemplo.d.ABCDE12345", m.grupoDeAleStore])
                #expect(!"\(permisos)".contains("$(") && !"\(permisos)".contains("${"))
                #expect(Set(permisos.keys).isSubset(of: ["application-identifier", "com.apple.developer.team-identifier", "com.apple.security.application-groups", "get-task-allow", "keychain-access-groups"]))
            }
            let informe = try #require(Firma.informes.ayudantes.uno(self.id))
            #expect(informe.bien == true && informe.archivos?.inesperados.isEmpty == true && !informe.hallazgos.contains { Firma.bloquea($0.codigo) })
            #expect(!m.portal.pedidos().contains { $0.contains("$") })
        }
    }
    
    /// Al ayudante le falta uno de los grupos de la app: lo que comparte ahí no entraría en el respaldo. Se sabe antes de que entre.
    @Test func sinUnGrupoDeLaAppElAyudanteNoEntra() async throws
    {
        let m = try Mundo()
        let app = try await self.puesta(m)
        let (datos, antes) = (m.telefono.todo(self.id), m.telefono.intentos)
        m.portal.callaGrupos = ["group.com.ejemplo.d.ABCDE12345"]
        for op in [AppOperation.backup(app), .deactivate(app)] { #expect(await self.codigo(m, op) == "GROUP-010") }
        #expect(m.telefono.intentos == antes && m.telefono.todo(self.id) == datos)
    }
}

extension AppOperation
{
    /// Las que se hacen sobre una app que se queda puesta.
    enum Prueba: CaseIterable
    {
        case firmar, renovar, respaldar, restaurar
        func op(_ x: InstalledApp) -> AppOperation
        {
            switch self
            {
            case .firmar: return .resign(x)
            case .renovar: return .refresh(x)
            case .respaldar: return .backup(x)
            case .restaurar: return .restore(x)
            }
        }
    }
}
