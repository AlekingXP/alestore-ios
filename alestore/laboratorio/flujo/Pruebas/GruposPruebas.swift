import Foundation
import Testing
@testable import SideSign
@testable import SideStore

/// Por qué se pierde un App Group: cada causa con su código, el nombre del grupo y el paso en que se quedó.
@Suite(.serialized) struct Grupos
{
    private let id = "com.ejemplo.d.ABCDE12345", suyo = "group.com.ejemplo.d", conSufijo = "group.com.ejemplo.d.ABCDE12345"
    
    private func app(_ m: Mundo, _ grupos: [String], widget: [String]? = nil, equipo: String = "ZZZZZ99999") throws -> ALTApplication
    {
        return try m.app("com.ejemplo.d", [Firma.grupos: grupos], [".widget": [Firma.grupos: widget ?? grupos]], equipo: equipo)
    }
    private func codigo(_ m: Mundo, _ op: AppOperation, _ decide: @escaping (InstallAppOperationContext) -> Void = { _ in }) async -> String?
    {
        do { try await m.hacer(op, decide: decide); return nil } catch { return (error as? Firma.NoSePudo)?.codigo ?? "\(error)" }
    }
    private func hallazgo(_ c: String, _ x: Firma.Informe?, parte: String = "") -> Firma.Hallazgo? { x?.hallazgos.first { $0.codigo == c && $0.parte == parte } }
    private func camino(_ g: String, _ x: Firma.Informe?, parte: String = "") -> Firma.Informe.RutaDeGrupo? { x?.grupos?.first { $0.pedido == g && $0.parte == parte } }
    
    // MARK: 1. No existe, y Apple no deja crearlo
    
    @Test func unGrupoQueAppleNoDejaRegistrar() async throws
    {
        let m = try Mundo()
        m.portal.ajenos = [self.conSufijo]
        let c = try await m.hacer(.install(self.app(m, [self.suyo, "group.com.ejemplo.otro"])))
        let x = try #require(c.informeDeFirma)
        #expect(hallazgo("GROUP-011", x)?.detalle.contains(self.conSufijo) == true && x.clasificacion == .parcial)
        // el otro sí entra, y se dice cuál se quedó y dónde
        #expect(m.telefono.grupos(self.id) == [["group.com.ejemplo.otro.ABCDE12345"], ["group.com.ejemplo.otro.ABCDE12345"]])
        #expect(camino(self.suyo, x)?.enLaCuenta == false && camino(self.suyo, x)?.codigo == "GROUP-011" && camino("group.com.ejemplo.otro", x)?.enLaFirma == true)
        // y la persona lo supo antes de instalarla
        #expect(m.preguntas.contains { $0.hasPrefix("pierde:") && $0.contains("App Groups") })
    }
    
    /// La misma causa en una app que ya está puesta con ese grupo: instalar sin él haría que el iPhone borrara su carpeta.
    @Test func siLaQueEstaPuestaLoTieneNoSeSustituye() async throws
    {
        let m = try Mundo()
        try await m.hacer(.install(self.app(m, [self.suyo])))
        try m.telefono.escribir(5, desde: self.id)
        for quita in [{ m.portal.callaGrupos = [self.conSufijo] }, { m.portal.borrar(grupo: self.conSufijo, m.cuenta.equipo); m.portal.ajenos = [self.conSufijo] }]
        {
            quita()
            #expect(await self.codigo(m, .resign(m.instaladas[0])) == "GROUP-015")
            #expect(await self.codigo(m, .update(try self.app(m, [self.suyo]))) == "GROUP-015")
            #expect(m.telefono.leen(self.id) == [5] && Firma.informes.intentos.uno(self.id)?.resumen == .bloqueado && Firma.informes.uno(self.id)?.resumen != .bloqueado)
            m.portal.callaGrupos = []
        }
        // si es su autor quien lo quitó de la versión nueva, no es cosa nuestra
        try await m.hacer(.update(self.app(m, ["group.com.ejemplo.nuevo"])))
        #expect(m.telefono.grupos(self.id)[0] == ["group.com.ejemplo.nuevo.ABCDE12345"])
    }
    
    /// Un corte de la conexión no dice nada del grupo: se corta la operación, no se firma sin él. En cualquiera de las preguntas a Apple.
    @Test func sinRedNoSeFirmaSinElGrupo() async throws
    {
        let m = try Mundo()
        var cortes = 0
        for n in 0 ..< 60
        {
            m.portal.quedan = n
            guard let dice = await self.codigo(m, .install(try self.app(m, [self.suyo]))) else { break }
            cortes += 1
            #expect(!dice.contains("GROUP") && m.telefono.intentos == 0 && m.temporales.isEmpty, "corte \(n): \(dice)")
            #expect(Firma.informes.intentos.todos().first?.rechazo?.quien == "conexion", "corte \(n): \(dice)")
        }
        // y al volver la conexión, con lo que ya se había hecho en la cuenta, sale igual
        #expect(cortes > 5 && m.telefono.grupos(self.id) == [[self.conSufijo], [self.conSufijo]] && m.portal.grupos(m.cuenta.equipo).count == 1 && m.portal.ids(m.cuenta.equipo).count == 2, "\(cortes)")
    }
    
    /// Alguien lo borró en la página de Apple después de que AleStore leyera la lista: unirlo falla, y se vuelve a registrar.
    @Test func siLaListaEstabaViejaSeLeeOtraVez() async throws
    {
        let m = try Mundo()
        let comun = SharedPipelineContext()
        try await m.hacer(.install(self.app(m, [self.suyo])), comun: comun)
        try m.telefono.escribir(5, desde: self.id)
        m.portal.borrar(grupo: self.conSufijo, m.cuenta.equipo)
        try await m.hacer(.resign(m.instaladas[0]), comun: comun)
        #expect(m.telefono.leen(self.id) == [5] && m.portal.grupos(m.cuenta.equipo).map(\.identifier) == [self.conSufijo])
    }
    
    // MARK: 2. Está en la cuenta y Apple no lo puso en el perfil
    
    @Test func registradoYUnidoPeroFueraDelPerfil() async throws
    {
        let m = try Mundo()
        m.portal.callaGrupos = [self.conSufijo]
        let x = try await m.hacer(.install(self.app(m, [self.suyo, "group.com.ejemplo.otro"]))).informeDeFirma
        for parte in ["", "PlugIns/widget.appex"]
        {
            #expect(hallazgo("GROUP-012", x, parte: parte)?.detalle.contains(self.conSufijo) == true && hallazgo("GROUP-002", x, parte: parte) == nil)
            let c = try #require(camino(self.suyo, x, parte: parte))
            #expect(c.enLaCuenta == true && c.asignado == true && c.enElPerfil == false && c.enLaFirma == false && c.enElInfo == false && c.codigo == "GROUP-012")
        }
    }
    
    // MARK: 3 y 10. El perfil puesto a mano
    
    @Test func unPerfilAManoSinElGrupoYUnComodin() async throws
    {
        for (perfil, espera) in [("com.ejemplo.d", "GROUP-002"), ("*", "GROUP-013")]
        {
            let m = try Mundo()
            let suyo = try m.cuenta.perfil(perfil, [:])
            let x = try await m.hacer(.install(m.app("com.ejemplo.d", [Firma.grupos: [self.suyo]]))) { $0.overrideProvisioningProfile = suyo }.informeDeFirma
            #expect(hallazgo(espera, x) != nil && m.portal.pedidos().isEmpty, "\(perfil)")
            // con un perfil a mano no se le pregunta a Apple: de la cuenta no se sabe
            #expect(camino(self.suyo, x)?.enLaCuenta == nil && camino(self.suyo, x)?.asignado == nil && camino(self.suyo, x)?.enElPerfil == false)
        }
    }
    
    // MARK: 5. Nombres
    
    /// Una app que ya firmó otra cuenta gratuita trae su sufijo. No es parte del nombre: se cambia, no se encadena.
    @Test func elSufijoDeOtraCuentaNoSeEncadena() async throws
    {
        let m = try Mundo()
        let x = try await m.hacer(.install(self.app(m, ["group.com.ejemplo.d.ZZZZZ99999", "group.com.ejemplo.PRODUCTION"]))).informeDeFirma
        #expect(m.telefono.grupos(self.id)[0] == ["group.com.ejemplo.PRODUCTION.ABCDE12345", self.conSufijo])
        try m.telefono.escribir(1, desde: self.id)
        for op in [AppOperation.resign(m.instaladas[0]), .refresh(m.instaladas[0]), .backup(m.instaladas[0])] { try await m.hacer(op) }
        #expect(m.telefono.grupos(self.id)[0] == ["group.com.ejemplo.PRODUCTION.ABCDE12345", self.conSufijo] && m.telefono.leen(self.id) == [1])
        #expect(camino("group.com.ejemplo.d.ZZZZZ99999", x)?.nombre == self.conSufijo)
    }
    
    /// «Es mi app: usar el nombre original» pide el original de verdad, no el de la cuenta anterior.
    @Test func elNombreOriginalEsElSuyoYNoElDeLaOtraCuenta() async throws
    {
        let m = try Mundo()
        let app = try self.app(m, ["group.com.ejemplo.d.ZZZZZ99999"])
        try await m.hacer(.install(app)) { $0.decisiones = Firma.Decisiones(gruposOriginales: true) }
        #expect(m.telefono.grupos(self.id)[0] == [self.suyo] && !m.portal.pedidos().contains { $0.contains("ZZZZZ99999") })
    }
    
    // MARK: 6. Cambia de nombre al renovar
    
    @Test func unGrupoQueCambiaDeNombreAlRenovar() async throws
    {
        let m = try Mundo()
        let bueno = try m.cuenta.perfil("com.ejemplo.d", [Firma.grupos: [self.conSufijo]]), otro = try m.cuenta.perfil("com.ejemplo.d", [Firma.grupos: [self.suyo]])
        try await m.hacer(.install(m.app("com.ejemplo.d", [Firma.grupos: [self.suyo]]))) { $0.overrideProvisioningProfile = bueno }
        try m.telefono.escribir(4, desde: "com.ejemplo.d")
        (ProfileManager.shared.guardados[otro.uuid], ProfileManager.shared.asignados["com.ejemplo.d"]) = (otro, otro.uuid)
        do { try await m.hacer(.refresh(m.instaladas[0])); Issue.record("se dio por buena") }
        catch { #expect((error as? Firma.NoSePudo)?.codigo == "GROUP-015" && error.localizedDescription.contains("Era «\(self.conSufijo)», y ahora sería «\(self.suyo)»")) }
        try m.telefono.abrir("com.ejemplo.d")
        // y volver a firmarla con él también se detiene
        #expect(await self.codigo(m, .resign(m.instaladas[0])) == "GROUP-015")
        #expect(m.telefono.compartido == [self.conSufijo: 4])
    }
    
    // MARK: 7 y 8. Las extensiones
    
    @Test func elWidgetPideOtroGrupo() async throws
    {
        let m = try Mundo()
        let x = try await m.hacer(.install(self.app(m, [self.suyo], widget: ["group.com.ejemplo.widget"]))).informeDeFirma
        #expect(hallazgo("GROUP-016", x, parte: "PlugIns/widget.appex")?.detalle.contains("group.com.ejemplo.widget") == true && x?.bien == true)
    }
    
    /// El widget nombra en su código el grupo de la app y no lo declara: es el widget que sale vacío.
    @Test func elWidgetNombraElGrupoYNoLoDeclara() async throws
    {
        let m = try Mundo()
        let app = try self.app(m, [self.suyo], widget: [])
        #expect(try await m.hacer(.install(app)).informeDeFirma?.hallazgos.contains { $0.codigo == "GROUP-009" } == false)
        let otra = try Mundo(), suya = try self.app(otra, [self.suyo], widget: []), programa = suya.fileURL.appendingPathComponent("PlugIns/widget.appex/W")
        var d = try Data(contentsOf: programa)
        d.replaceSubrange(6000 ..< 6000 + self.suyo.utf8.count + 2, with: [0] + Data(self.suyo.utf8) + [0])
        try d.write(to: programa)
        let x = try await otra.hacer(.install(suya)).informeDeFirma
        #expect(hallazgo("GROUP-009", x, parte: "PlugIns/widget.appex")?.detalle == self.suyo && hallazgo("GROUP-009", x) == nil)
    }
    
    @Test func unaExtensionAjenaYOtraConOtrasMayusculas() async throws
    {
        let m = try Mundo()
        let grupo = [Firma.grupos: [self.suyo]]
        // sin nadie a quien preguntar si se instala sin ella, no se instala
        m.quitaLoQueNoSirve = nil
        #expect(await self.codigo(m, .install(try m.app("com.ejemplo.d", grupo, [".widget": grupo], ids: [".widget": "com.otra.widget"]))) == "IPA-002")
        #expect(m.telefono.intentos == 0 && m.portal.pedidos().isEmpty)
        try await m.hacer(.install(m.app("com.ejemplo.d", grupo, [".widget": grupo], ids: [".widget": "com.Ejemplo.D.widget"])))
        try m.telefono.escribir(2, desde: self.id)
        #expect(m.telefono.leen(self.id) == [2])
    }
    
    /// Una extensión que ofrece archivos dice en su Info.plist en qué grupo están. Tiene que ser el que quedó en su firma, y no uno que se le parezca.
    @Test func laExtensionDeArchivosApuntaASuGrupo() async throws
    {
        for anterior in [false, true]
        {
            let m = try Mundo()
            UserDefaults.standard.usaMotorAnterior = anterior
            let app = try self.app(m, ["group.com.ejemplo.d.otro", self.suyo])
            let info = app.fileURL.appendingPathComponent("PlugIns/widget.appex/Info.plist")
            var d = try PropertyListSerialization.propertyList(from: Data(contentsOf: info), options: [], format: nil) as! [String: Any]
            d["NSExtension"] = ["NSExtensionPointIdentifier": "com.apple.fileprovider-nonui", "NSExtensionFileProviderDocumentGroup": self.suyo]
            try PropertyListSerialization.data(fromPropertyList: d, format: .binary, options: 0).write(to: info)
            try await m.hacer(.install(app))
            for _ in 0 ..< 2
            {
                let suya = m.telefono.apps[self.id]![1].info["NSExtension"] as? [String: Any]
                #expect(suya?["NSExtensionFileProviderDocumentGroup"] as? String == self.conSufijo, "\(anterior)")
                try await m.hacer(.resign(m.instaladas[0]))
            }
        }
    }
    
    // MARK: 9. La cuenta
    
    @Test func conDiezIdentificadoresSeDiceCuandoSeLibera() async throws
    {
        let m = try Mundo()
        for n in 1 ... 9 { _ = try m.portal.registrar(id: "com.ya.a\(n)", nombre: "x", m.cuenta.equipo) }
        do { try await m.hacer(.install(self.app(m, [self.suyo]))); Issue.record("cupo") }
        catch
        {
            #expect((error as? Firma.NoSePudo)?.codigo == "ACCOUNT-001" && error.localizedDescription.contains("El primero se libera el"), "\(error.localizedDescription)")
        }
        #expect(m.telefono.intentos == 0 && Firma.informes.intentos.todos().first?.hallazgos.contains { $0.codigo == "ACCOUNT-001" } == true)
    }
    
    // MARK: 11. El iPhone no abre la carpeta
    
    @Test func siElIPhoneNoAbreLaCarpetaDeUnGrupo() async throws
    {
        let m = try Mundo()
        try await m.hacer(.install(self.app(m, [self.suyo])))
        try m.telefono.escribir(3, desde: self.id)
        m.telefono.noAbre = self.conSufijo
        #expect(await self.codigo(m, .deactivate(m.instaladas[0])) == "GROUP-017")
        #expect(m.telefono.leen(self.id) == [3] && !m.telefono.esElAyudante(self.id))
        // sin el de AleStore ni siquiera puede dejarlo dicho: llega por el enlace
        m.telefono.noAbre = m.grupoDeAleStore
        #expect(await self.codigo(m, .backup(m.instaladas[0])) == "GROUP-017")
        #expect(m.telefono.leen(self.id) == [3] && !m.telefono.esElAyudante(self.id))
    }
    
    // MARK: 12. Huecos sin rellenar
    
    @Test func unHuecoNoSeLePideAApple() async throws
    {
        for anterior in [false, true]
        {
            let m = try Mundo()
            UserDefaults.standard.usaMotorAnterior = anterior
            let huecos = ["group.${X}", "group.$(PRODUCT_BUNDLE_IDENTIFIER)", "group.TEAMID.com.ejemplo"]
            let x = try await m.hacer(.install(self.app(m, [self.suyo] + huecos))).informeDeFirma
            #expect(!m.portal.pedidos().contains { p in p.contains("$") || p.contains("TEAMID") } && m.telefono.grupos(self.id)[0] == [self.conSufijo], "\(anterior)")
            #expect(huecos.allSatisfy { hallazgo("ENT-012", x)?.detalle.contains($0) == true }, "\(anterior)")
        }
        // y si no hay más que huecos, la app entra sin grupos, y se dice
        let m = try Mundo()
        let x = try await m.hacer(.install(self.app(m, ["group.$(APP_GROUP_IDENTIFIER)"]))).informeDeFirma
        #expect(m.telefono.grupos(self.id) == [[], []] && hallazgo("ENT-012", x) != nil && hallazgo("ENT-011", x) == nil && !m.portal.pedidos().contains { $0.hasPrefix("grupo ") })
    }
    
    // MARK: El de AleStore no es de nadie más
    
    /// En su carpeta están la cuenta y los respaldos de todas las apps. Una IPA que lo pida no lo recibe, con ninguno de los dos motores.
    @Test func unaAppAjenaNoEntraEnLosDatosDeAleStore() async throws
    {
        for anterior in [false, true]
        {
            for nombre in ["group.net.ale-king-xp.alestore", "group.net.ale-king-xp.alestore.ABCDE12345", "group.net.ale-king-xp.alestore.ZZZZZ99999"]
            {
                let m = try Mundo()
                UserDefaults.standard.usaMotorAnterior = anterior
                let pide: [String: Any] = [Firma.grupos: [nombre, self.suyo]]
                let x = try await m.hacer(.install(m.app("com.ejemplo.d", pide, [".widget": pide]))).informeDeFirma
                #expect(m.telefono.grupos(self.id) == [[self.conSufijo], [self.conSufijo]] && !m.portal.pedidos().contains { $0.contains("alestore") }, "\(nombre), \(anterior)")
                #expect(hallazgo("ENT-013", x)?.detalle.contains(nombre) == true, "\(nombre), \(anterior)")
            }
        }
    }
    
    /// En su llavero están las claves. El motor anterior copia el que la app declare, y no hay forma de decirle que no: con él, esa app no se instala.
    @Test func unaAppAjenaNoEntraEnElLlaveroDeAleStore() async throws
    {
        for (anterior, parte) in [(false, ""), (false, ".widget"), (true, ""), (true, ".widget")]
        {
            let m = try Mundo()
            UserDefaults.standard.usaMotorAnterior = anterior
            let malo: [String: Any] = [Firma.llavero: ["ZZZZZ99999.net.ale-king-xp.alestore", "ZZZZZ99999.com.ejemplo.d"]], bueno: [String: Any] = [Firma.llavero: ["ZZZZZ99999.com.ejemplo.d"]]
            let app = try m.app("com.ejemplo.d", parte.isEmpty ? malo : bueno, [".widget": parte.isEmpty ? bueno : malo])
            if anterior
            {
                #expect(await self.codigo(m, .install(app)) == "ENT-003" && m.telefono.intentos == 0, "\(parte)")
                continue
            }
            let x = try await m.hacer(.install(app)).informeDeFirma
            #expect(m.telefono.apps[self.id]!.allSatisfy { ($0.permisos[Firma.llavero] as? [String]) == ["ABCDE12345.com.ejemplo.d"] } && x?.hallazgos.contains { $0.codigo == "ENT-013" } == true, "\(parte)")
        }
    }
    
    /// Con su propio perfil, su grupo puede no llevar sufijo. Renovarla o volver a firmarla no puede cambiárselo: ahí está su base de datos.
    @Test func aleStoreConservaElNombreDeSuGrupo() async throws
    {
        let m = try Mundo(Mundo.dePago)
        let suya = try m.ponerAleStore(con: Mundo.dePago, grupo: "group.net.ale-king-xp.alestore")
        _ = try m.portal.registrar(grupo: "group.net.ale-king-xp.alestore", nombre: "x", m.cuenta.equipo)
        for op in [AppOperation.refresh(suya), .resign(suya), .refresh(suya)]
        {
            try await m.hacer(op)
            #expect(m.telefono.grupos(suya.resignedBundleIdentifier) == [["group.net.ale-king-xp.alestore"], ["group.net.ale-king-xp.alestore"]], "\(op)")
            try m.telefono.abrir(suya.resignedBundleIdentifier)
        }
        // y el ayudante deja ahí los respaldos
        try await m.hacer(.install(self.app(m, [self.suyo])))
        let app = try #require(m.instaladas.first { $0 !== suya })
        try m.telefono.escribir(6, desde: app.resignedBundleIdentifier)
        for op in [AppOperation.deactivate(app), .activate(app)] { try await m.hacer(op) }
        #expect(m.telefono.leen(app.resignedBundleIdentifier) == [6])
    }
    
    /// Dos grupos con «AltStore» en el nombre: borrar mientras se recorre quitaba el que no era, o cerraba la app.
    @Test func losGruposViejosDeAltStoreSeQuitanTodos() async throws
    {
        let m = try Mundo()
        let grupos = ["group.com.rileytestut.AltStore", "group.com.AltStore.dos", "group.net.ale-king-xp.alestore"]
        try await m.hacer(.install(m.app("net.ale-king-xp.alestore", [Firma.grupos: grupos], [".AltWidget": [Firma.grupos: grupos]])))
        #expect(m.telefono.grupos("net.ale-king-xp.alestore.ABCDE12345") == [["group.net.ale-king-xp.alestore.ABCDE12345"], ["group.net.ale-king-xp.alestore.ABCDE12345"]])
    }
    
    // MARK: Lo que se añade a mano
    
    /// El grupo se añadió desde el informe de la versión 1. La 2 declara otro más: entran los dos.
    @Test func loAnadidoAManoNoTapaLoQuePideLaVersionSiguiente() async throws
    {
        let m = try Mundo()
        let primera = try await m.hacer(.install(self.app(m, ["group.com.ejemplo.uno"])))
        var d = Firma.Decisiones()
        var suyo = Firma.AMano(de: [:], a: [:])
        suyo.anadir(["group.com.ejemplo.mio"], a: Firma.grupos)
        d.partes["com.ejemplo.d"] = suyo
        try Firma.guardar(d, app: primera.informeDeFirma!.id)
        try await m.hacer(.update(self.app(m, ["group.com.ejemplo.uno", "group.com.ejemplo.dos"])))
        #expect(m.telefono.grupos(self.id)[0] == ["group.com.ejemplo.dos.ABCDE12345", "group.com.ejemplo.mio.ABCDE12345", "group.com.ejemplo.uno.ABCDE12345"])
    }
    
    /// La AleStore de pruebas se instala desde la de siempre: lleva su propio grupo, y no el de la que la firma. Con solo parecerse en el nombre, nadie lo recibe.
    /// Una app puede llamar a su grupo como quiera detrás del nombre de AleStore. Buscarlo por «contiene» la dejaba sin poder respaldarse.
    @Test func unGrupoQueEmpiezaComoElDeAleStoreNoEsElSuyo() async throws
    {
        let base = "group.net.ale-king-xp.alestore", suyo = base + ".ABCDE12345"
        #expect(GruposDeRespaldo.elDeAleStore(base, entre: [base + ".contador", base + ".contador.ABCDE12345", "group.otra." + base, base + ".abcde12345", suyo]) == suyo)
        #expect(GruposDeRespaldo.elDeAleStore(base, entre: [base + ".contador", "group.net.ale-king-xp.beta.alestore"]) == nil && GruposDeRespaldo.elDeAleStore(base, entre: [base]) == base)
        
        let (siempre, pruebas) = ("net.ale-king-xp.alestore", "net.ale-king-xp.beta.alestore")
        for id in [siempre, pruebas]
        {
            for x in ["group.\(id)", "group.\(id).ABCDE12345", "ZZZZZ99999.\(id)", "ZZZZZ99999.\(id).ABCDE12345", "$(AppIdentifierPrefix)\(id)", "${TeamIdentifierPrefix}\(id)", id, "GROUP.\(id.uppercased())", "ZZZZZ99999.group.\(id)", "group.\(id).$(DEVELOPMENT_TEAM)"]
            {
                #expect(Firma.esDeAleStore(x) == id, "\(x)")
            }
            for x in ["group.\(id).contador", "group.\(id)falsa", "group.\(id).contador.ABCDE12345", "group.com.ejemplo.\(id)", "group.\(id).ABCDE1234", "group.x\(id)"] { #expect(Firma.esDeAleStore(x) == nil, "\(x)") }
        }
        
        let m = try Mundo()
        let pide: [String: Any] = [Firma.grupos: [base + ".contador"]]
        try await m.hacer(.install(m.app("com.ejemplo.d", pide, [".widget": pide])))
        let app = m.instaladas[0]
        #expect(m.telefono.grupos(self.id) == [[base + ".contador.ABCDE12345"], [base + ".contador.ABCDE12345"]])
        try m.telefono.escribir(7, desde: self.id)
        let datos = m.telefono.todo(self.id)
        for op in [AppOperation.backup(app), .deactivate(app), .activate(app)] { try await m.hacer(op) }
        #expect(m.telefono.todo(self.id) == datos && datos.values.contains("7"))
    }
    
    @Test func laAleStoreDePruebasLlevaSuGrupoYNadieMas() async throws
    {
        let (beta, grupo) = ("net.ale-king-xp.beta.alestore", "group.net.ale-king-xp.beta.alestore")
        let m = try Mundo()
        let c = try await m.hacer(.install(m.app(beta, [Firma.grupos: [grupo]], [".AltWidget": [Firma.grupos: [grupo]]])))
        #expect(m.telefono.grupos(beta + ".ABCDE12345") == [[grupo + ".ABCDE12345"], [grupo + ".ABCDE12345"]] && !c.informeDeFirma!.hallazgos.contains { $0.codigo == "ENT-013" })
        #expect(m.huellasPreguntadas.isEmpty && !c.esAleStoreDeVerdad)
        
        for id in ["com.ejemplo.d", beta + ".otra", beta + ".ABCDE12345", "net.ale-king-xp.beta.alestorefalsa"]
        {
            let m = try Mundo()
            let c = try await m.hacer(.install(m.app(id, [Firma.grupos: [grupo, "group.net.ale-king-xp.alestore"]])))
            #expect(m.telefono.grupos(m.instaladas[0].resignedBundleIdentifier) == [[]] && c.informeDeFirma!.hallazgos.contains { $0.codigo == "ENT-013" }, "\(id)")
            #expect(!m.portal.pedidos().contains { $0.contains(grupo) }, "\(id): \(m.portal.pedidos())")
        }
    }
}
