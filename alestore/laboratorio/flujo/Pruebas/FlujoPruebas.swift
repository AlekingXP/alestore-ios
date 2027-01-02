import Foundation
import Testing
@testable import SideSign
@testable import SideStore

private let salud = "com.apple.developer.healthkit", casa = "com.apple.developer.homekit", proteccion = "com.apple.developer.default-data-protection"

/// Van de una en una: comparten la carpeta de AleStore, el portal y el iPhone.
@Suite(.serialized) struct Flujo
{
    /// Una app con su widget y un grupo que comparten.
    private func conWidget(_ m: Mundo, _ id: String = "com.ejemplo.d", grupo: String = "group.com.ejemplo.d", _ mas: [String: Any] = [:]) throws -> ALTApplication
    {
        return try m.app(id, [Firma.grupos: [grupo]].merging(mas) { $1 }, [".widget": [Firma.grupos: [grupo]]])
    }
    
    private func codigos(_ c: InstallAppOperationContext) -> [String] { c.informeDeFirma?.hallazgos.map(\.codigo) ?? [] }
    
    /// Con qué código se detiene. Nada si no se detiene.
    private func seDetiene(_ m: Mundo, _ op: AppOperation, _ decide: @escaping (InstallAppOperationContext) -> Void = { _ in }) async -> String?
    {
        do { try await m.hacer(op, decide: decide); return nil } catch { return (error as? Firma.NoSePudo)?.codigo ?? "\(error)" }
    }
    
    // MARK: Una app con su widget
    
    @Test func laAppYSuWidgetComparten() async throws
    {
        let m = try Mundo()
        let c = try await m.hacer(.install(conWidget(m)))
        let id = "com.ejemplo.d.ABCDE12345"
        #expect(m.telefono.grupos(id) == [["group.com.ejemplo.d.ABCDE12345"], ["group.com.ejemplo.d.ABCDE12345"]])
        try m.telefono.escribir(7, desde: id)
        #expect(m.telefono.leen(id) == [7])
        // el grupo se registra una vez, aunque lo pidan dos partes, y se dice que cambió de nombre
        #expect(m.portal.pedidos().filter { $0.hasPrefix("grupo ") } == ["grupo group.com.ejemplo.d.ABCDE12345"])
        #expect(codigos(c).contains("GROUP-006") && c.informeDeFirma?.instalada == true && c.informeDeFirma?.firmoCon == "alestore")
    }
    
    @Test func volverAFirmarYRenovarNoPierdenNada() async throws
    {
        let m = try Mundo()
        try await m.hacer(.install(conWidget(m, "com.ejemplo.d", [salud: true, casa: true])))
        let app = m.instaladas[0], id = app.resignedBundleIdentifier, llevaba = m.telefono.permisos(id).keys.sorted()
        try m.telefono.escribir(3, desde: id)
        _ = m.portal.pedidos()
        for paso in [AppOperation.resign(app), .refresh(app), .resign(app), .refresh(app)]
        {
            try await m.hacer(paso)
            try m.telefono.abrir(id)
            #expect(m.telefono.leen(id) == [3] && m.telefono.permisos(id).keys.sorted() == llevaba, "\(paso)")
        }
        #expect(m.instaladas.count == 1 && m.instaladas[0].resignedBundleIdentifier == id)
        // no se registra nada nuevo: ni identificadores ni grupos
        #expect(!m.portal.pedidos().contains { $0.hasPrefix("id ") || $0.hasPrefix("grupo ") })
    }
    
    @Test func respaldarYDesactivarConservanLoCompartido() async throws
    {
        let m = try Mundo()
        try await m.hacer(.install(conWidget(m)))
        let app = m.instaladas[0], id = app.resignedBundleIdentifier
        try m.telefono.escribir(5, desde: id)
        try await m.hacer(.backup(app))
        try m.telefono.abrir(id)
        #expect(m.telefono.leen(id) == [5])
        
        try await m.hacer(.deactivate(app))
        #expect(m.telefono.apps[id] == nil && m.telefono.compartido.isEmpty)
        try await m.hacer(.activate(app))
        try m.telefono.abrir(id)
        #expect(m.telefono.leen(id) == [5] && m.telefono.grupos(id) == [["group.com.ejemplo.d.ABCDE12345"], ["group.com.ejemplo.d.ABCDE12345"]])
    }
    
    // MARK: Los respaldos son la única copia de lo que tenía una app desactivada
    
    @Test func vaciarLaCacheNoBorraRespaldos() async throws
    {
        let m = try Mundo()
        try await m.hacer(.install(conWidget(m)))
        let app = m.instaladas[0], id = app.resignedBundleIdentifier
        try m.telefono.escribir(5, desde: id)
        try m.telefono.guardar(6, en: id)
        try await m.hacer(.deactivate(app))
        let deNadie = m.respaldo("com.vieja.QQQQQ77777/App")
        try FileManager.default.createDirectory(at: deNadie, withIntermediateDirectories: true)
        try await m.vaciarCache()
        #expect(!FileManager.default.fileExists(atPath: deNadie.path)) // el de una app que ya no está sí sobra
        try await m.hacer(.activate(app))
        try m.telefono.abrir(id)
        #expect(m.telefono.leen(id) == [5] && m.telefono.guardado(id) == 6)
        #expect(!FileManager.default.fileExists(atPath: m.respaldo(id).path)) // ya restaurado, se borra
    }
    
    /// Si a alguien ya se le borró, la app entra sin datos, pero entra.
    @Test func sinRespaldoLaAppSeActivaIgual() async throws
    {
        let m = try Mundo()
        try await m.hacer(.install(conWidget(m)))
        let app = m.instaladas[0]
        try await m.hacer(.deactivate(app))
        try FileManager.default.removeItem(at: m.respaldo(app.resignedBundleIdentifier))
        try await m.hacer(.activate(app))
        try m.telefono.abrir(app.resignedBundleIdentifier)
        // entra vacía, y eso queda dicho sin dar por mala su firma
        let x = try #require(Firma.informes.uno(app.resignedBundleIdentifier))
        #expect(x.hallazgos.first { $0.codigo == "BACKUP-010" }?.gravedad == "aviso" && x.resumen == .advertencias && x.instalada == true)
        #expect(x.etapas.first { $0.id == "firmada" }?.si == true && Firma.Lectura(x).avisos.first { $0.codigo == "BACKUP-010" }?.bloquea == false)
        #expect(TextosDeRespaldo.sinRespaldo("Notas").mensaje.contains("BACKUP-010"))
        // con su respaldo no se dice nada
        try await m.hacer(.deactivate(app))
        try await m.hacer(.activate(app))
        #expect(Firma.informes.uno(app.resignedBundleIdentifier)?.hallazgos.contains { $0.codigo == "BACKUP-010" } == false)
    }
    
    /// El ayudante se firma con la cuenta que está dentro. Si AleStore es de otra, deja el respaldo donde ella no lo ve, y desactivar borraba la app.
    @Test func conAleStoreDeOtraCuentaNoSeQuitaLaApp() async throws
    {
        for anterior in [false, true]
        {
            let m = try Mundo()
            m.grupoDeAleStore = "group.net.ale-king-xp.alestore.QQQQQ77777"
            _ = try m.portal.registrar(grupo: m.grupoDeAleStore, nombre: "x", Mundo.otra.equipo) // un grupo es de una sola cuenta
            UserDefaults.standard.usaMotorAnterior = anterior
            try await m.hacer(.install(conWidget(m)))
            let app = m.instaladas[0], id = app.resignedBundleIdentifier
            try m.telefono.escribir(5, desde: id)
            for op in [AppOperation.deactivate(app), .backup(app)]
            {
                #expect(await seDetiene(m, op) == "GROUP-010", "motor anterior: \(anterior)")
                try m.telefono.abrir(id)
                #expect(app.isActive && !m.telefono.esElAyudante(id) && m.telefono.leen(id) == [5])
            }
        }
    }
    
    @Test func unPerfilPuestoAManoSinElGrupoDeAleStoreNoDejaElAyudanteEnLugarDeLaApp() async throws
    {
        let m = try Mundo()
        let suyo = try m.cuenta.perfil("com.ejemplo.d", [Firma.grupos: ["group.com.ejemplo.d"]])
        try await m.hacer(.install(m.app("com.ejemplo.d", [Firma.grupos: ["group.com.ejemplo.d"]]))) { $0.overrideProvisioningProfile = suyo }
        let app = m.instaladas[0], id = app.resignedBundleIdentifier
        try m.telefono.guardar(4, en: id)
        #expect(await seDetiene(m, .deactivate(app)) == "GROUP-010")
        #expect(!m.telefono.esElAyudante(id) && m.telefono.guardado(id) == 4)
    }
    
    /// Entre desactivarla y activarla, la persona dice que la app es suya y el grupo pasa a llamarse como al principio.
    @Test func siElGrupoCambiaDeNombreSeRestauraIgual() async throws
    {
        let m = try Mundo()
        try await m.hacer(.install(conWidget(m)))
        let app = m.instaladas[0], id = app.resignedBundleIdentifier
        try m.telefono.escribir(7, desde: id)
        try await m.hacer(.deactivate(app))
        // lo que hay instalado ya no manda: la app se quitó, y su nombre original está libre
        try FileManager.default.removeItem(at: InstalledApp.appsDirectoryURL.appendingPathComponent(id).appendingPathComponent("Entitlements"))
        try Firma.guardar(Firma.Decisiones(partes: [:], gruposOriginales: true), app: id)
        _ = try m.portal.registrar(grupo: "group.com.ejemplo.d", nombre: "x", m.cuenta.equipo)
        try await m.hacer(.activate(app))
        try m.telefono.abrir(id)
        #expect(m.telefono.grupos(id) == [["group.com.ejemplo.d"], ["group.com.ejemplo.d"]] && m.telefono.leen(id) == [7])
    }
    
    /// Al activarla, la app ya no tiene su grupo: porque Apple no lo pone en su perfil, o porque la persona se lo quitó. Lo que tenía ahí sigue en el respaldo,
    /// y su informe lo dice.
    @Test func loQueNoTieneDondeVolverSigueEnElRespaldo() async throws
    {
        for loQuita in [false, true]
        {
            let m = try Mundo()
            try await m.hacer(.install(conWidget(m)))
            let app = m.instaladas[0], id = app.resignedBundleIdentifier
            try m.telefono.escribir(8, desde: id)
            try m.telefono.guardar(9, en: id)
            let antes = m.telefono.compartido
            try await m.hacer(.deactivate(app))
            let suyos: [String: Firma.Valor] = [Firma.grupos: .textos(["group.com.ejemplo.d"])], sin = Firma.AMano(de: suyos, a: [:])
            if loQuita { try Firma.guardar(Firma.Decisiones(partes: ["com.ejemplo.d": sin, "com.ejemplo.d.widget": sin]), app: id) } else { m.portal.callaGrupos = ["group.com.ejemplo.d.ABCDE12345"] }
            try await m.hacer(.activate(app))
            #expect(m.telefono.guardado(id) == 9 && m.telefono.compartido.isEmpty && FileManager.default.fileExists(atPath: m.respaldo(id).path), "\(loQuita)")
            #expect(Firma.informes.uno(id)?.hallazgos.contains { $0.codigo == "GROUP-018" && $0.detalle.contains("group.com.ejemplo.d") } == true)
            // cuando lo recupera, «Restaurar respaldo» lo devuelve, y entonces sí se borra
            m.portal.callaGrupos = []
            try Firma.guardar(Firma.Decisiones(), app: id)
            try await m.hacer(.resign(app))
            try await m.hacer(.restore(app))
            #expect(m.telefono.compartido == antes && !FileManager.default.fileExists(atPath: m.respaldo(id).path), "\(loQuita)")
        }
    }
    
    // MARK: Un grupo que la app no declara
    
    @Test func elGrupoAnadidoAManoEntraYSeRespalda() async throws
    {
        let m = try Mundo()
        let primera = try await m.hacer(.install(m.appSinFirma()))
        let informe = try #require(primera.informeDeFirma), app = m.instaladas[0], id = app.resignedBundleIdentifier
        #expect(codigos(primera).contains("GROUP-009") && codigos(primera).contains("ENT-001") && m.telefono.grupos(id) == [[]])
        let escrito = try #require(informe.gruposEscritos[""]?.first)
        
        // «Añadir el grupo y volver a firmar», desde su informe
        try Firma.apuntarGrupos(de: informe, originales: false)
        try await m.hacer(.resign(app))
        #expect(m.telefono.grupos(id)[0].contains(escrito + ".ABCDE12345"))
        try m.telefono.escribir(8, desde: id)
        let antes = m.telefono.compartido
        try await m.hacer(.deactivate(app))
        try await m.hacer(.activate(app))
        #expect(m.telefono.compartido == antes)
        // y sigue ahí en la siguiente firma, sin volver a preguntarlo
        try await m.hacer(.resign(app))
        try await m.hacer(.refresh(app))
        try m.telefono.abrir(id)
        #expect(m.telefono.compartido == antes)
    }
    
    @Test func unaAppPropiaConservaSuGrupo() async throws
    {
        let m = try Mundo()
        let primera = try await m.hacer(.install(conWidget(m)))
        let app = m.instaladas[0], id = app.resignedBundleIdentifier
        try Firma.apuntarGrupos(de: primera.informeDeFirma!, originales: true)
        // cambiarle el nombre a un grupo que ya usa deja su carpeta vacía: lo pidió la persona, pero se le dice antes
        m.acepta = false
        await #expect(throws: CancellationError.self) { try await m.hacer(.resign(app)) }
        #expect(m.telefono.grupos(id) == [["group.com.ejemplo.d.ABCDE12345"], ["group.com.ejemplo.d.ABCDE12345"]] && m.preguntas.last?.contains("pasa a llamarse «group.com.ejemplo.d»") == true)
        // quien dijo que no sigue con el nombre de antes, y puede volver a firmarla y actualizarla sin que se lo pidan otra vez
        try await m.hacer(.resign(app))
        #expect(m.telefono.grupos(id) == [["group.com.ejemplo.d.ABCDE12345"], ["group.com.ejemplo.d.ABCDE12345"]] && m.preguntas.filter { $0.contains("pasa a llamarse") }.count == 1)
        try Firma.apuntarGrupos(de: primera.informeDeFirma!, originales: true)
        // y sin nadie que lo lea no se hace: el iPhone borraría lo compartido
        try m.telefono.escribir(1, desde: id)
        m.acepta = nil
        #expect(await seDetiene(m, .resign(app)) == "GROUP-015" && m.telefono.leen(id) == [1])
        m.acepta = true
        let c = try await m.hacer(.resign(app))
        #expect(m.telefono.grupos(id) == [["group.com.ejemplo.d"], ["group.com.ejemplo.d"]] && codigos(c).contains("GROUP-007"))
        try m.telefono.escribir(2, desde: id)
        for anterior in [false, true]
        {
            // con el motor anterior también conserva el nombre: con otro, dejaría de ver lo suyo
            UserDefaults.standard.usaMotorAnterior = anterior
            for paso in [AppOperation.resign(app), .refresh(app), .backup(app), .deactivate(app), .activate(app)]
            {
                try await m.hacer(paso)
                if case .deactivate = paso { continue }
                try m.telefono.abrir(id)
                // ni siquiera después de un respaldo se queda con el grupo de AleStore, que es del ayudante
                #expect(m.telefono.leen(id) == [2] && m.telefono.grupos(id) == [["group.com.ejemplo.d"], ["group.com.ejemplo.d"]], "\(paso), motor anterior: \(anterior)")
            }
        }
    }
    
    /// Perder lo añadido a mano es uno de los defectos del motor anterior. Sigue ahí, pero ya no llega al teléfono: el iPhone borraría lo que la app comparte.
    @Test func elMotorAnteriorNoLeQuitaUnGrupoALaQueEstaPuesta() async throws
    {
        let m = try Mundo()
        let primera = try await m.hacer(.install(m.appSinFirma()))
        try Firma.apuntarGrupos(de: primera.informeDeFirma!, originales: false)
        let app = m.instaladas[0]
        try await m.hacer(.resign(app))
        #expect(m.telefono.grupos(app.resignedBundleIdentifier) == [["group.com.prueba.indicios.ABCDE12345"]])
        UserDefaults.standard.usaMotorAnterior = true
        #expect(await seDetiene(m, .resign(app)) == "GROUP-014") // el perfil lo trae, y su firma no
        #expect(m.telefono.grupos(app.resignedBundleIdentifier) == [["group.com.prueba.indicios.ABCDE12345"]])
        // y el intento dice qué grupo se pidió y dónde se perdió
        let x = try #require(Firma.informes.intentos.uno(app.resignedBundleIdentifier))
        #expect(x.resumen == .bloqueado && x.firmoCon == "anterior" && x.capacidades.contains { $0.clave == Firma.grupos && $0.pedido != nil && $0.queda == nil }, "\(x.hallazgos.map(\.codigo))")
        #expect(Firma.informes.uno(app.resignedBundleIdentifier)?.firmoCon == "alestore")
    }
    
    @Test func siElGrupoEsDeOtraPersonaSeDice() async throws
    {
        let m = try Mundo()
        let primera = try await m.hacer(.install(m.appSinFirma()))
        m.portal.ajenos = Set(primera.informeDeFirma!.gruposEscritos[""]!)
        try Firma.apuntarGrupos(de: primera.informeDeFirma!, originales: true)
        let c = try await m.hacer(.resign(m.instaladas[0]))
        #expect(codigos(c).contains("GROUP-008"))
        #expect(m.telefono.grupos(m.instaladas[0].resignedBundleIdentifier)[0].allSatisfy { $0.hasSuffix(".ABCDE12345") })
        try m.telefono.abrir(m.instaladas[0].resignedBundleIdentifier)
    }
    
    // MARK: Lo que Apple da y lo que no
    
    @Test func unaCuentaGratuitaRecibeLoSuyoYSeDiceLoQueNo() async throws
    {
        let m = try Mundo()
        let c = try await m.hacer(.install(conWidget(m, "com.ejemplo.d", [salud: true, casa: true, proteccion: "NSFileProtectionComplete", "aps-environment": "production", "com.apple.developer.icloud-services": ["CloudKit"]])))
        let id = m.instaladas[0].resignedBundleIdentifier, lleva = m.telefono.permisos(id)
        #expect(lleva[salud] as? Bool == true && lleva[casa] as? Bool == true && lleva[proteccion] as? String == "NSFileProtectionComplete")
        #expect(lleva["aps-environment"] == nil && lleva["com.apple.developer.icloud-services"] == nil)
        #expect(Set(c.informeDeFirma!.hallazgos.filter { $0.codigo == "ENT-010" }.compactMap(\.clave)) == ["aps-environment", "com.apple.developer.icloud-services"])
        try m.telefono.abrir(id)
    }
    
    @Test func unaCuentaDePagoRecibeLosAvisos() async throws
    {
        let m = try Mundo(Mundo.dePago)
        let c = try await m.hacer(.install(conWidget(m, "com.ejemplo.d", ["aps-environment": "production"])))
        #expect(m.telefono.permisos(m.instaladas[0].resignedBundleIdentifier)["aps-environment"] as? String == "development")
        #expect(!codigos(c).contains("ENT-010"))
    }
    
    @Test func siAppleRechazaUnaSeActivanLasDemas() async throws
    {
        let m = try Mundo()
        m.portal.rechaza = ["homeKit"]
        let c = try await m.hacer(.install(conWidget(m, "com.ejemplo.d", [salud: true, casa: true])))
        let lleva = m.telefono.permisos(m.instaladas[0].resignedBundleIdentifier)
        #expect(lleva[salud] as? Bool == true && lleva[casa] == nil)
        #expect(c.informeDeFirma!.hallazgos.contains { $0.codigo == "ENT-011" && $0.clave == casa })
    }
    
    @Test func activadaNoEsAutorizada() async throws
    {
        let m = try Mundo()
        m.portal.calla = ["HK421J6T7P"]
        let c = try await m.hacer(.install(conWidget(m, "com.ejemplo.d", [salud: true])))
        #expect(m.telefono.permisos(m.instaladas[0].resignedBundleIdentifier)[salud] == nil)
        #expect(c.informeDeFirma!.hallazgos.contains { $0.codigo == "ENT-011" && $0.clave == salud })
    }
    
    // MARK: Renovar
    
    @Test func unaRenovacionQueLaDejariaSinAbrirSeDetiene() async throws
    {
        let m = try Mundo()
        try await m.hacer(.install(conWidget(m, "com.ejemplo.d", [salud: true])))
        let app = m.instaladas[0], id = app.resignedBundleIdentifier
        m.portal.calla = ["HK421J6T7P"]
        await #expect(throws: Firma.NoSePudo.self) { try await m.hacer(.refresh(app)) }
        try m.telefono.abrir(id) // sigue con el perfil de antes
        #expect(Firma.informes.intentos.uno(id)?.hallazgos.contains { $0.codigo == "PROFILE-008" } == true)
        
        m.portal.calla = []
        try await m.hacer(.refresh(app))
        try m.telefono.abrir(id)
        #expect(Firma.informes.intentos.uno(id) == nil && Firma.informes.uno(id)?.renovada != nil)
    }
    
    /// Con otra cuenta, Apple da un perfil para una app que no es la instalada. Darlo por bueno la dejaba sin abrir a los pocos días.
    @Test func renovarConOtraCuentaNoSeDaPorBueno() async throws
    {
        let m = try Mundo()
        try await m.hacer(.install(conWidget(m)))
        let app = m.instaladas[0], vence = app.expirationDate
        try m.telefono.escribir(5, desde: app.resignedBundleIdentifier)
        _ = m.portal.pedidos()
        m.cuenta = Mundo.otra
        for op in [AppOperation.refresh(app), .backup(app), .deactivate(app)] { #expect(await seDetiene(m, op) == "ACCOUNT-003", "\(op)") }
        #expect(app.expirationDate == vence && m.portal.pedidos().isEmpty)
        try m.telefono.abrir(app.resignedBundleIdentifier)
        #expect(m.telefono.leen(app.resignedBundleIdentifier) == [5] && !m.telefono.esElAyudante(app.resignedBundleIdentifier))
        
        (m.cuenta, m.portal.dias) = (Mundo.gratuita, 7)
        try await m.hacer(.refresh(app))
        #expect(app.expirationDate > vence)
    }
    
    @Test func conElIdentificadorSinElEquipoSigueSiendoLaMisma() async throws
    {
        let m = try Mundo()
        try await m.hacer(.install(conWidget(m), customBundleIdentifier: "com.mia.sola")) { $0.appendTeamID = false }
        let app = m.instaladas[0], id = "com.mia.sola"
        #expect(app.resignedBundleIdentifier == id)
        try m.telefono.escribir(3, desde: id)
        for op in [AppOperation.refresh(app), .resign(app), .backup(app), .deactivate(app), .activate(app), .refresh(app)]
        {
            let vence = app.expirationDate
            m.portal.dias += 1
            try await m.hacer(op)
            #expect(m.instaladas.count == 1 && app.resignedBundleIdentifier == id && Set(m.telefono.apps.keys).isSubset(of: [id]), "\(op)")
            if case .refresh = op { #expect(app.expirationDate > vence) }
            if app.isActive { #expect(m.telefono.leen(id) == [3], "\(op)") }
        }
    }
    
    /// En «Editar Info.plist» la persona puede cambiarle el identificador. Entonces sí es otra app, y la primera se queda como estaba.
    @Test func conUnIdentificadorNuevoAlVolverAFirmarSonDos() async throws
    {
        let m = try Mundo()
        try await m.hacer(.install(conWidget(m)))
        let app = m.instaladas[0], id = app.resignedBundleIdentifier
        try m.telefono.escribir(5, desde: id)
        let guardado = app.directoryURL.appendingPathComponent("Info.plist/\(id).plist")
        var info = try PropertyListSerialization.propertyList(from: Data(contentsOf: guardado), options: [], format: nil) as! [String: Any]
        info["CFBundleIdentifier"] = "com.mia.copia"
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: guardado)
        try await m.hacer(.resign(app))
        #expect(Set(m.telefono.apps.keys) == [id, "com.mia.copia.ABCDE12345"] && m.instaladas.count == 2)
        for x in m.telefono.apps.keys { try m.telefono.abrir(x) }
        #expect(m.telefono.leen(id) == [5])
    }
    
    /// Una app firmada con un certificado que dura meses, cuando su perfil ya no está guardado: no hay nada que renovar, ni que estropear.
    @Test func conUnCertificadoDeFueraSoloSeAvisaSiEstaPorVencer() async throws
    {
        for (dias, codigo) in [(200.0, nil), (3.0, "ACCOUNT-003")] as [(Double, String?)]
        {
            let m = try Mundo()
            let suyo = try Mundo.dePago.perfil("com.ejemplo.d", [Firma.grupos: ["group.com.ejemplo.d"]], dias: dias)
            try await m.hacer(.install(m.app("com.ejemplo.d", [Firma.grupos: ["group.com.ejemplo.d"]]))) { $0.overrideProvisioningProfile = suyo }
            let app = m.instaladas[0]
            #expect(m.telefono.permisos("com.ejemplo.d")["com.apple.developer.team-identifier"] as? String == "PPPPP55555")
            ProfileManager.shared.guardados = [:]
            #expect(await seDetiene(m, .refresh(app)) == codigo)
            #expect(app.expirationDate == suyo.expirationDate && m.portal.pedidos().isEmpty)
            try m.telefono.abrir("com.ejemplo.d")
        }
    }
    
    /// El que se elige a mano no pasa por el portal: hay que mirarlo igual antes de renovar con él.
    @Test func renovarConUnPerfilPuestoAMano() async throws
    {
        let m = try Mundo()
        let bueno = try m.cuenta.perfil("com.ejemplo.d", [salud: true]), pobre = try m.cuenta.perfil("com.ejemplo.d", [:]), ajeno = try m.cuenta.perfil("com.ejemplo.otra", [salud: true])
        let vencido = try m.cuenta.perfil("com.ejemplo.d", [salud: true], dias: -1)
        try await m.hacer(.install(m.app("com.ejemplo.d", [salud: true]))) { $0.overrideProvisioningProfile = bueno }
        let app = m.instaladas[0]
        for (perfil, codigo) in [(bueno, nil), (pobre, "PROFILE-008"), (ajeno, "PROFILE-001"), (vencido, "PROFILE-003"), (bueno, nil)] as [(ALTProvisioningProfile, String?)]
        {
            (ProfileManager.shared.guardados[perfil.uuid], ProfileManager.shared.asignados[app.bundleIdentifier]) = (perfil, perfil.uuid)
            #expect(await seDetiene(m, .refresh(app)) == codigo)
            try m.telefono.abrir("com.ejemplo.d")
        }
        #expect(Firma.informes.uno("com.ejemplo.d")?.hallazgos.contains { $0.codigo.hasPrefix("PROFILE-008") || $0.codigo == "PROFILE-001" } == false)
    }
    
    @Test func siElGrupoSeBorroDeLaCuentaRenovarLoRepone() async throws
    {
        let m = try Mundo()
        try await m.hacer(.install(conWidget(m)))
        let app = m.instaladas[0], id = app.resignedBundleIdentifier
        try m.telefono.escribir(4, desde: id)
        m.portal.borrar(grupo: "group.com.ejemplo.d.ABCDE12345", m.cuenta.equipo)
        try await m.hacer(.refresh(app))
        try m.telefono.abrir(id)
        #expect(m.telefono.leen(id) == [4])
    }
    
    @Test func renovarNoPideNadaPorUnaExtensionQuitada() async throws
    {
        let m = try Mundo()
        let app = try m.app("com.ejemplo.d", [Firma.grupos: ["group.com.ejemplo.d"]], [".widget": [Firma.grupos: ["group.com.ejemplo.d"]], ".aviso": [:]])
        m.quita = { $0.bundleIdentifier.hasSuffix(".aviso") }
        let c = try await m.hacer(.install(app))
        #expect(c.informeDeFirma!.hallazgos.contains { $0.codigo == "IPA-004" && $0.parte.contains("aviso") })
        #expect(!m.portal.pedidos().contains { $0.hasSuffix(".aviso") })
        try await m.hacer(.refresh(m.instaladas[0]))
        #expect(!m.portal.pedidos().contains { $0.hasSuffix(".aviso") })
        try m.telefono.abrir(m.instaladas[0].resignedBundleIdentifier)
    }
    
    @Test func renovarlasTodasALaVez() async throws
    {
        let m = try Mundo(Mundo.dePago) // son cuatro, y con una cuenta gratuita caben tres
        for n in 1 ... 4 { try await m.hacer(.install(conWidget(m, "com.ejemplo.a\(n)", grupo: "group.com.ejemplo.comun", [salud: true]))) }
        try m.telefono.escribir(5, desde: m.instaladas[0].resignedBundleIdentifier)
        let comun = SharedPipelineContext()
        for _ in 0 ..< 3
        {
            try await withThrowingTaskGroup(of: Void.self) { g in
                for app in m.instaladas { g.addTask { try await m.hacer(.refresh(app), comun: comun) } }
                try await g.waitForAll()
            }
        }
        for app in m.instaladas
        {
            try m.telefono.abrir(app.resignedBundleIdentifier)
            #expect(m.telefono.leen(app.resignedBundleIdentifier) == [5]) // las cuatro usan el mismo grupo
        }
    }
    
    @Test func siElIPhoneLaRechazaElInformeDiceQueContesto() async throws
    {
        let m = try Mundo()
        m.telefono.rechaza = "ApplicationVerificationFailed: 0xe8008012 (This provisioning profile cannot be installed on this device.)"
        let error = await #expect(throws: (any Error).self) { try await m.hacer(.install(conWidget(m))) }
        #expect(error?.localizedDescription.contains("PROFILE-006") == true)
        let x = Firma.informes.intentos.uno("com.ejemplo.d.ABCDE12345")
        #expect(x?.instalada == false && x?.rechazo?.quien == "iphone" && x?.hallazgos.contains { $0.codigo == "PROFILE-006" } == true)
        // no hay informe de una app que no está
        #expect(Firma.informes.uno("com.ejemplo.d.ABCDE12345") == nil)
    }
    
    /// Con algo dentro que no se deja leer, el motor no puede ni preparar la firma. Antes la hacía el anterior, sin revisar: ahora se detiene y se dice.
    @Test func siElMotorNoPuedeSeDetieneYNoFirmaElAnterior() async throws
    {
        let m = try Mundo()
        let app = try conWidget(m)
        // se estropea después de analizarla: si ya llega así, se dice antes (unaParteRotaSeQuitaSiLaPersonaQuiere)
        m.antesDe = { paso, _, c in
            guard paso == .resignApp else { return }
            let rota = c.targetAppBundle!.fileURL.appendingPathComponent("PlugIns/rota.appex")
            try FileManager.default.createDirectory(at: rota, withIntermediateDirectories: true)
            try Data("no es una lista".utf8).write(to: rota.appendingPathComponent("Info.plist"))
        }
        #expect(await seDetiene(m, .install(app)) == "IPA-001")
        let x = try #require(Firma.informes.intentos.uno(m.ultimo.informeDeFirma!.id))
        #expect(x.firmoCon == "alestore" && x.resumen == .bloqueado && !x.hallazgos.contains { $0.codigo == "VERIFY-007" })
        #expect(m.telefono.intentos == 0 && m.temporales.isEmpty)
    }
    
    // MARK: El mismo nombre de grupo para todas las partes
    
    @Test func muchasExtensionesALaVezQuedanConElMismoGrupo() async throws
    {
        for _ in 0 ..< 5
        {
            let m = try Mundo()
            let grupo = [Firma.grupos: ["group.com.ejemplo.d", "group.com.ejemplo.d.otro"]]
            try await m.hacer(.install(m.app("com.ejemplo.d", grupo, Dictionary(uniqueKeysWithValues: (1 ... 6).map { (".e\($0)", grupo) }))))
            let grupos = m.telefono.grupos(m.instaladas[0].resignedBundleIdentifier)
            #expect(grupos.count == 7 && Set(grupos) == [["group.com.ejemplo.d.ABCDE12345", "group.com.ejemplo.d.otro.ABCDE12345"]])
            #expect(m.portal.pedidos().filter { $0.hasPrefix("grupo ") }.count == 2)
        }
    }
    
    @Test func unaExtensionNuevaAlActualizarQuedaConElGrupoDeLaApp() async throws
    {
        let m = try Mundo()
        try await m.hacer(.install(conWidget(m, "com.Ejemplo.D", grupo: "group.com.ejemplo.d"))) // solo cambian las mayúsculas: se le corrige el nombre
        let app = m.instaladas[0], id = app.resignedBundleIdentifier
        try m.telefono.escribir(6, desde: id)
        let grupo = [Firma.grupos: ["group.com.ejemplo.d"]]
        try await m.hacer(.update(m.app("com.Ejemplo.D", grupo, [".widget": grupo, ".nueva": grupo])))
        #expect(m.instaladas.count == 1 && Set(m.telefono.grupos(id)).count == 1 && m.telefono.leen(id) == [6, 6])
    }
    
    @Test func unaExtensionEnExtensionsTambienTieneSuPerfil() async throws
    {
        let m = try Mundo()
        let grupo = [Firma.grupos: ["group.com.ejemplo.d"]]
        try await m.hacer(.install(m.app("com.ejemplo.d", grupo, [".ajustes": grupo], carpeta: "Extensions")))
        let id = m.instaladas[0].resignedBundleIdentifier
        try m.telefono.escribir(1, desde: id)
        #expect(m.telefono.leen(id) == [1])
    }
    
    // MARK: Lo que la persona decide al instalar
    
    @Test func loQueQuitaAManoNoVuelveNiSePide() async throws
    {
        let m = try Mundo()
        let app = try conWidget(m, "com.ejemplo.d", [salud: true, casa: true])
        try await m.hacer(.install(app)) { c in
            let suyos = Firma.Valor.diccionario(c.targetAppBundle!.entitlements)
            c.decisiones = Firma.Decisiones(partes: ["com.ejemplo.d": Firma.AMano(de: suyos, a: suyos.filter { $0.key != casa })])
        }
        let instalada = m.instaladas[0], id = instalada.resignedBundleIdentifier
        for paso in [AppOperation.resign(instalada), .refresh(instalada), .backup(instalada)] { try await m.hacer(paso) }
        #expect(m.telefono.permisos(id)[casa] == nil && m.telefono.permisos(id)[salud] as? Bool == true)
        #expect(!m.portal.pedidos().contains { $0.contains("homeKit=true") })
    }
    
    @Test func conOtroIdentificadorTodoVaJunto() async throws
    {
        let m = try Mundo()
        try await m.hacer(.install(conWidget(m), customBundleIdentifier: "com.mia.copia"))
        let app = m.instaladas[0], id = app.resignedBundleIdentifier
        #expect(id == "com.mia.copia.ABCDE12345" && app.appExtensions.map(\.resignedBundleIdentifier) == ["com.mia.copia.ABCDE12345.widget"])
        try m.telefono.escribir(1, desde: id)
        for paso in [AppOperation.resign(app), .refresh(app), .backup(app), .refresh(app)]
        {
            try await m.hacer(paso)
            try m.telefono.abrir(id)
            #expect(m.telefono.leen(id) == [1], "\(paso)")
        }
    }
    
    @Test func conUnPerfilComodinPuestoAMano() async throws
    {
        let m = try Mundo()
        let comodin = try m.cuenta.perfil("*", [Firma.grupos: ["group.com.ejemplo.d"]])
        try await m.hacer(.install(conWidget(m))) { $0.overrideProvisioningProfile = comodin }
        try m.telefono.escribir(1, desde: "com.ejemplo.d")
        #expect(m.telefono.leen("com.ejemplo.d") == [1] && m.portal.pedidos().isEmpty)
    }
    
    @Test func elLlaveroCompartidoPasaALaCuentaNueva() async throws
    {
        let m = try Mundo()
        let llavero = ["keychain-access-groups": ["ZZZZZ99999.com.ejemplo.d", "ZZZZZ99999.com.ejemplo.comun"]]
        try await m.hacer(.install(m.app("com.ejemplo.d", llavero, [".widget": llavero])))
        #expect(m.telefono.permisos("com.ejemplo.d.ABCDE12345")["keychain-access-groups"] as? [String] == ["ABCDE12345.com.ejemplo.d", "ABCDE12345.com.ejemplo.comun"])
    }
    
    // MARK: Quien ya tenía apps instaladas con la AleStore de antes
    
    /// Aquella versión guardaba los permisos del perfil, no los de la firma, y no dejaba informe.
    @Test func lasAppsDeLaVersionAnteriorSiguenIgual() async throws
    {
        for primero in ["renovar", "firmar", "respaldar"]
        {
            let m = try Mundo()
            UserDefaults.standard.usaMotorAnterior = true
            try await m.hacer(.install(conWidget(m)))
            let app = m.instaladas[0], id = app.resignedBundleIdentifier
            for p in m.telefono.apps[id]!
            {
                let sitio = app.directoryURL.appendingPathComponent("Entitlements/\(p.id).plist")
                try PropertyListSerialization.data(fromPropertyList: p.perfil.entitlements, format: .xml, options: 0).write(to: sitio)
            }
            Firma.informes.borrar(id)
            try m.telefono.escribir(7, desde: id)
            
            UserDefaults.standard.usaMotorAnterior = false
            for paso in [primero == "renovar" ? AppOperation.refresh(app) : primero == "firmar" ? .resign(app) : .backup(app), .refresh(app), .resign(app), .refresh(app)]
            {
                try await m.hacer(paso)
                try m.telefono.abrir(id)
                #expect(m.telefono.leen(id) == [7], "\(primero), \(paso)")
            }
            #expect(m.portal.pedidos().filter { $0.hasPrefix("grupo group.com") }.count == 1)
        }
    }
    
    /// De una app sin informe no se sabe qué lleva su firma: renovarla no se detiene, pero queda dicho, y con informe ya se compara.
    @Test func renovarUnaSinInformeLoDejaDicho() async throws
    {
        let m = try Mundo()
        try await m.hacer(.install(conWidget(m)))
        let app = m.instaladas[0], id = app.resignedBundleIdentifier
        Firma.informes.borrar(id)
        try await m.hacer(.refresh(app))
        #expect(!Firma.informes.hay(id)) // salió como siempre: no hay nada que contar
        m.portal.calla = ["APG3427HIY"]
        try await m.hacer(.refresh(app))
        let x = try #require(Firma.informes.uno(id))
        #expect(x.instalada == true && x.firmoCon == "anterior" && x.renovada != nil && x.hallazgos.contains { $0.codigo == "ENT-002" && $0.detalle.contains("vuelve a firmarla") }, "\(x.hallazgos)")
        #expect(await seDetiene(m, .refresh(app)) == "PROFILE-008")
        #expect(Firma.informes.uno(id)?.renovada == x.renovada)
    }
    
    /// La conexión se cae a mitad de renovar, en cualquiera de las preguntas a Apple: ni un informe nuevo, ni un perfil cambiado, y a la siguiente sale.
    @Test func renovarSinConexionNoCambiaNada() async throws
    {
        let m = try Mundo()
        try await m.hacer(.install(conWidget(m)))
        let app = m.instaladas[0], id = app.resignedBundleIdentifier, antes = [id, id + ".widget"].map { m.telefono.perfiles[$0]?.uuid }
        var cortes = 0
        for n in 0 ..< 40
        {
            m.portal.quedan = n
            do { try await m.hacer(.refresh(app)); break } catch { #expect(error is URLError, "corte \(n): \(error)") }
            cortes += 1
            #expect([id, id + ".widget"].map { m.telefono.perfiles[$0]?.uuid } == antes && Firma.informes.uno(id)?.renovada == nil && Firma.informes.intentos.todos().isEmpty && m.temporales.isEmpty, "corte \(n)")
            try m.telefono.abrir(id)
        }
        #expect(cortes > 4 && m.telefono.perfiles[id]?.uuid != antes[0] && Firma.informes.uno(id)?.renovada != nil, "\(cortes)")
    }
    
    /// Firmar muchas veces no puede ir engordando el Info.plist de la app.
    @Test func firmarMuchasVecesNoEngordaLaApp() async throws
    {
        let m = try Mundo()
        try await m.hacer(.install(conWidget(m)))
        let app = m.instaladas[0]
        func declarados() -> Int { (ALTApplication(fileURL: m.telefono.carpetas[app.resignedBundleIdentifier]!)?.infoPlist["UTExportedTypeDeclarations"] as? [Any])?.count ?? 0 }
        let antes = declarados()
        for _ in 0 ..< 3 { try await m.hacer(.resign(app)) }
        #expect(declarados() == antes)
    }
    
    // MARK: AleStore
    
    @Test func aleStoreConOtraCuentaConservaUnGrupoSuyo() async throws
    {
        let m = try Mundo(Mundo.otra)
        let grupo = [Firma.grupos: ["group.net.ale-king-xp.alestore.ABCDE12345"]] // la copia de quien la tenía firmada con otra cuenta
        try await m.hacer(.install(m.app("net.ale-king-xp.alestore", grupo, [".AltWidget": grupo])))
        let id = "net.ale-king-xp.alestore.QQQQQ77777"
        try m.telefono.abrir(id)
        #expect(Set(m.telefono.grupos(id)) == [["group.net.ale-king-xp.alestore.QQQQQ77777"]])
    }
    
    @Test func aleStoreSeActualizaYSeRenueva() async throws
    {
        let m = try Mundo()
        let grupo = [Firma.grupos: ["group.net.ale-king-xp.alestore"]]
        let paquete = try m.app("net.ale-king-xp.alestore", [Firma.grupos: grupo[Firma.grupos]!, salud: true], [".AltWidget": grupo])
        for _ in 0 ..< 2 { try await m.hacer(.install(paquete)) }
        let app = m.instaladas[0], id = app.resignedBundleIdentifier
        #expect(m.instaladas.count == 1)
        for paso in [AppOperation.refresh(app), .resign(app), .refresh(app)] { try await m.hacer(paso); try m.telefono.abrir(id) }
        UserDefaults.standard.usaMotorAnterior = true
        for paso in [AppOperation.resign(app), .refresh(app)] { try await m.hacer(paso); try m.telefono.abrir(id) }
    }
    
    @Test func aleStoreSinSuGrupoNoSeInstala() async throws
    {
        let m = try Mundo()
        let grupo = [Firma.grupos: ["group.net.ale-king-xp.alestore"]]
        try await m.hacer(.install(m.app("net.ale-king-xp.alestore", grupo)))
        m.portal.calla = ["APG3427HIY"]
        // lo dice el motor antes de firmar nada, y no otro control más adelante
        #expect(await seDetiene(m, .install(try m.app("net.ale-king-xp.alestore", grupo))) == "GROUP-002")
        try m.telefono.abrir("net.ale-king-xp.alestore.ABCDE12345") // sigue la de antes
    }
    
    /// Un paquete de AleStore sin firma no declara nada. Sin su grupo, ni ella ni su widget encuentran las apps.
    @Test func aleStoreSinFirmaRecibeSuGrupo() async throws
    {
        let m = try Mundo(Mundo.otra)
        let app = try m.app("net.ale-king-xp.alestore", [:], [".AltWidget": [:]])
        try await m.hacer(.install(app))
        let id = "net.ale-king-xp.alestore.QQQQQ77777"
        try m.telefono.abrir(id)
        #expect(m.telefono.grupos(id) == [["group.net.ale-king-xp.alestore.QQQQQ77777"], ["group.net.ale-king-xp.alestore.QQQQQ77777"]])
    }
    
    @Test func aleStorePuestaPorOtraHerramienta() async throws
    {
        // con la misma cuenta: se renueva, y si Apple deja de dar algo que lleva, se dice aunque no haya informe suyo
        let m = try Mundo()
        let app = try m.ponerAleStore(con: Mundo.gratuita, [salud: true]), id = app.resignedBundleIdentifier
        let vence = app.expirationDate
        m.portal.dias = 7
        try await m.hacer(.refresh(app))
        try m.telefono.abrir(id)
        #expect(app.expirationDate > vence)
        m.portal.calla = ["HK421J6T7P"]
        #expect(await seDetiene(m, .refresh(app)) == "PROFILE-008")
        try m.telefono.abrir(id)
        
        // con el certificado de otra, que dura meses: no hay nada que renovar, y su fecha sigue siendo la suya
        let n = try Mundo()
        let deFuera = try n.ponerAleStore(con: Mundo.dePago, dias: 200), suya = deFuera.expirationDate
        try await n.hacer(.refresh(deFuera))
        #expect(deFuera.expirationDate == suya && n.portal.pedidos().isEmpty)
    }
    
    /// AleStore apunta sola el certificado con que está firmada. Al volver a firmarla con otra cuenta, el viejo no vale: los perfiles son de la nueva.
    @Test func aleStoreSeVuelveAFirmarConLaCuentaNueva() async throws
    {
        let m = try Mundo()
        let app = try m.ponerAleStore(con: Mundo.gratuita)
        m.cuenta = Mundo.otra
        let c = try await m.hacer(.resign(app)), id = "net.ale-king-xp.alestore.QQQQQ77777"
        #expect(c.informeDeFirma?.bien == true)
        try m.telefono.abrir(id)
        #expect(m.telefono.permisos(id)["com.apple.developer.team-identifier"] as? String == "QQQQQ77777")
    }
    
    /// Con que su identificador contenga el de AleStore no basta: a esa app se le ponía dentro la llave con que se firma.
    @Test func unaAppConUnNombreParecidoNoEsAleStore() async throws
    {
        let m = try Mundo()
        for id in ["com.otra.net.ale-king-xp.alestore", "net.ale-king-xp.alestorefalsa"]
        {
            try await m.hacer(.install(m.app(id, [:])))
            let suya = id + ".ABCDE12345"
            #expect(m.telefono.grupos(suya) == [[]] && !FileManager.default.fileExists(atPath: m.telefono.carpetas[suya]!.appendingPathComponent("ALTCertificate.p12").path), "\(id)")
        }
    }
    
    // MARK: Cambiar de cuenta, y volver al motor anterior
    
    @Test func alEntrarConOtraCuentaSeVuelveAFirmarParaElla() async throws
    {
        let m = try Mundo()
        try await m.hacer(.install(conWidget(m)))
        m.cuenta = Mundo.otra
        try await m.hacer(.install(conWidget(m)))
        let id = "com.ejemplo.d.QQQQQ77777"
        try m.telefono.escribir(9, desde: id)
        #expect(m.telefono.leen(id) == [9])
    }
    
    @Test func conElMotorAnteriorTodoSigueAbriendo() async throws
    {
        let m = try Mundo()
        try await m.hacer(.install(conWidget(m, "com.ejemplo.d", [salud: true])))
        let app = m.instaladas[0], id = app.resignedBundleIdentifier
        try m.telefono.escribir(3, desde: id)
        UserDefaults.standard.usaMotorAnterior = true
        // renovar no firma: el perfil tiene que traer lo que la app ya lleva, HealthKit incluido
        try await m.hacer(.refresh(app))
        try m.telefono.abrir(id)
        for paso in [AppOperation.backup(app), .resign(app), .refresh(app), .deactivate(app), .activate(app)]
        {
            let c = try await m.hacer(paso)
            if case .deactivate = paso { continue }
            try m.telefono.abrir(id)
            #expect(m.telefono.leen(id) == [3], "\(paso)")
            if case .resign = paso { #expect(c.informeDeFirma?.firmoCon == "anterior") }
        }
        // y de vuelta
        UserDefaults.standard.usaMotorAnterior = false
        try await m.hacer(.resign(app))
        #expect(m.telefono.leen(id) == [3])
    }
    
    /// Un paquete de verdad por todos los pasos: ALESTORE_IPA_REAL=ruta. La cuenta, el portal y el iPhone siguen siendo de mentira.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["ALESTORE_IPA_REAL"] != nil)) func unPaqueteDeVerdad() async throws
    {
        let m = try Mundo()
        let sitio = Mundo.raiz.appendingPathComponent("llegan/real")
        #expect(try Taller.corre(["unzip", "-q", ProcessInfo.processInfo.environment["ALESTORE_IPA_REAL"]!, "Payload/*", "-d", sitio.path]).bien)
        let carpeta = sitio.appendingPathComponent("Payload")
        let app = ALTApplication(fileURL: carpeta.appendingPathComponent(try FileManager.default.contentsOfDirectory(atPath: carpeta.path).first { $0.hasSuffix(".app") }!))!
        let c = try await m.hacer(.install(app))
        let instalada = m.instaladas[0], id = instalada.resignedBundleIdentifier, grupos = m.telefono.grupos(id)
        print("\(app.name) \(app.version): \(grupos.count) partes con perfil, \(c.informeDeFirma!.partes.count) programas, \(codigos(c))")
        var pasos = [AppOperation.resign(instalada), .refresh(instalada), .resign(instalada)]
        if !app.isAltStoreApp { pasos += [.backup(instalada), .deactivate(instalada), .activate(instalada), .refresh(instalada)] }
        for paso in pasos
        {
            try await m.hacer(paso)
            if case .deactivate = paso { continue }
            try m.telefono.abrir(id)
            #expect(m.telefono.grupos(id) == grupos, "\(paso)")
        }
    }
    
    /// Guarda informes de cada clase, para mirar con ellos las pantallas (`laboratorio/pantallas`): ALESTORE_INFORMES=carpeta. Sin decir cuál, en una que se tira.
    @Test func informesParaLasPantallas() async throws
    {
        let pedida = ProcessInfo.processInfo.environment["ALESTORE_INFORMES"].map { URL(fileURLWithPath: $0) }
        let sitio = pedida ?? FileManager.default.temporaryDirectory.appendingPathComponent("informes-" + UUID().uuidString)
        defer { if pedida == nil { try? FileManager.default.removeItem(at: sitio) } }
        // igual que en la app: lo que no llegó a instalarse va en su propia carpeta
        try FileManager.default.createDirectory(at: sitio.appendingPathComponent("intentos"), withIntermediateDirectories: true)
        func guarda(_ archivo: String, _ nombre: String, _ id: String) throws
        {
            var x = try #require((archivo.hasPrefix("intentos/") ? Firma.informes.intentos : Firma.informes).uno(id))
            x.app.nombre = nombre
            // la fecha de siempre, para que volver a hacerlos no los cambie
            x.cuando = Date(timeIntervalSince1970: 1_798_700_000)
            try Firma.Informe.codificador.encode(x).write(to: sitio.appendingPathComponent(archivo + ".json"))
        }
        var m = try Mundo(Mundo.dePago)
        try await m.hacer(.install(m.app("com.ejemplo.notas", ["get-task-allow": true])))
        try guarda("1-bien", "Notas", m.instaladas[0].resignedBundleIdentifier)
        m = try Mundo()
        try await m.hacer(.install(conWidget(m, "com.ejemplo.contador", grupo: "group.com.ejemplo.contador")))
        try guarda("2-grupo-con-otro-nombre", "Contador", m.instaladas[0].resignedBundleIdentifier)
        m = try Mundo()
        try await m.hacer(.install(m.appSinFirma()))
        try guarda("3-sin-firma", "Recetario de la abuela", m.instaladas[0].resignedBundleIdentifier)
        m = try Mundo()
        m.portal.rechaza = ["homeKit"]
        try await m.hacer(.install(conWidget(m, "com.ejemplo.rutas", grupo: "group.com.ejemplo.rutas", [salud: true, casa: true, "aps-environment": "production", "com.apple.developer.icloud-services": ["CloudKit"]])))
        try guarda("4-lo-que-no-da-la-cuenta", "Rutas y caminos", m.instaladas[0].resignedBundleIdentifier)
        m = try Mundo()
        m.telefono.rechaza = "ApplicationVerificationFailed: 0xe8008012 (This provisioning profile cannot be installed on this device.)"
        _ = await seDetiene(m, .install(try conWidget(m, "com.ejemplo.agenda", grupo: "group.com.ejemplo.agenda")))
        try guarda("intentos/5-la-rechazo-el-iphone", "Agenda", "com.ejemplo.agenda.ABCDE12345")
    }
    
    /// La última: cada firma de las de antes la revisó también el motor de la tienda. Donde no dijeran lo mismo, esa prueba ya habría fallado.
    @Test func losDosMotoresDijeronLoMismo()
    {
        print("Firmas de la app revisadas también por el motor de la tienda: \(Mundo.revisadas)")
        #expect(ProcessInfo.processInfo.environment["ALESTORE_NUCLEO"] == nil || Mundo.revisadas > 0)
    }
    
    /// Cualquier app puede abrir `alestore://appBackupResponse/failure`. Sin el número de este pedido no cuenta, y el respaldo sigue.
    @Test func unaRespuestaInventadaNoCortaElRespaldo() async throws
    {
        let m = try Mundo()
        try await m.hacer(.install(conWidget(m)))
        let app = m.instaladas[0]
        try m.telefono.escribir(5, desde: app.resignedBundleIdentifier)
        let pesada = Task.detached {
            while !Task.isCancelled
            {
                let result: Result<Void, Error> = .failure(CocoaError(.fileNoSuchFile))
                NotificationCenter.default.post(name: AppDelegate.appBackupDidFinish, object: nil, userInfo: [AppDelegate.appBackupResultKey: result, AppDelegate.appBackupRequestKey: UUID().uuidString])
                try? await Task.sleep(nanoseconds: 1_000_000)
            }
        }
        defer { pesada.cancel() }
        try await m.hacer(.backup(app))
        try await m.hacer(.restore(app))
        #expect(m.telefono.leen(app.resignedBundleIdentifier).first == 5)
    }
}
