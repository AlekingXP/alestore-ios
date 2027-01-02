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
    
    // MARK: 2. Está en la cuenta y Apple no lo unió, o no lo puso en el perfil
    
    /// El grupo existe y falta el último paso: no es lo mismo que un nombre que no sirve para la cuenta, y el camino enseña dónde se quedó.
    @Test func registradoPeroAppleNoLoUne() async throws
    {
        let m = try Mundo()
        m.portal.noUne = [self.conSufijo]
        let x = try await m.hacer(.install(self.app(m, [self.suyo]))).informeDeFirma
        for parte in ["", "PlugIns/widget.appex"]
        {
            #expect(hallazgo("GROUP-019", x, parte: parte)?.detalle.contains(self.conSufijo) == true && hallazgo("GROUP-011", x, parte: parte) == nil)
            let c = try #require(camino(self.suyo, x, parte: parte))
            #expect(c.enLaCuenta == true && c.asignado == false && c.enElPerfil == false && c.codigo == "GROUP-019")
        }
        #expect(m.portal.grupos(m.cuenta.equipo).map(\.identifier) == [self.conSufijo] && m.telefono.grupos(self.id) == [[], []])
    }
    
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
            // y el camino dice por qué se perdió, aunque el perfil no traiga ningún grupo
            #expect(camino(self.suyo, x)?.codigo == espera && hallazgo(espera, x)?.detalle.contains(self.suyo) == true, "\(perfil)")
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
    
    /// La versión nueva llega de otro sitio, con el equipo de un tercero detrás de su grupo y firmada por otro más. Es el mismo grupo: lo compartido sigue ahí.
    @Test func elSufijoDeUnTerceroTampocoCambiaElGrupo() async throws
    {
        let m = try Mundo()
        try await m.hacer(.install(self.app(m, [self.suyo])))
        try m.telefono.escribir(7, desde: self.id)
        try await m.hacer(.update(self.app(m, [self.suyo + ".ZZZZZ99999"], equipo: "YYYYY88888")))
        #expect(m.telefono.leen(self.id) == [7] && m.telefono.grupos(self.id) == [[self.conSufijo], [self.conSufijo]] && m.portal.grupos(m.cuenta.equipo).count == 1)
        // un grupo que de verdad es otro, aunque termine en diez mayúsculas, no se queda con el que había
        try await m.hacer(.update(self.app(m, [self.suyo, self.suyo + ".PRODUCTION"])))
        #expect(Set(m.telefono.grupos(self.id)[0]) == [self.conSufijo, self.suyo + ".PRODUCTION.ABCDE12345"] && m.telefono.leen(self.id) == [7])
    }
    
    /// Al revés: la que está puesta venía de un tercero, con su equipo detrás del grupo, y la siguiente es la limpia de su autor. También es el mismo. Si no, no se
    /// podía actualizar nunca: el nombre nuevo sería otra carpeta, y la firma se detenía cada vez.
    @Test(arguments: [false, true]) func laLimpiaDeSuAutorDespuesDeLaDeUnTercero(unSoloPerfil: Bool) async throws
    {
        let m = try Mundo(), deTercero = self.suyo + ".ZZZZZ99999"
        m.unSoloPerfil = unSoloPerfil
        try await m.hacer(.install(self.app(m, [deTercero], equipo: "YYYYY88888")))
        #expect(m.telefono.grupos(self.id) == [[deTercero + ".ABCDE12345"], [deTercero + ".ABCDE12345"]])
        try m.telefono.escribir(7, desde: self.id)
        for pide in [self.suyo, deTercero, self.suyo]
        {
            try await m.hacer(.update(self.app(m, [pide], equipo: "YYYYY88888")))
            #expect(m.telefono.leen(self.id) == [7] && m.telefono.grupos(self.id) == [[deTercero + ".ABCDE12345"], [deTercero + ".ABCDE12345"]], "\(pide)")
        }
        // también si solo la app lo pide limpio: las dos partes lo tenían, y lo siguen compartiendo
        try await m.hacer(.update(self.app(m, [self.suyo], widget: [deTercero], equipo: "YYYYY88888")))
        #expect(m.telefono.leen(self.id) == [7] && m.telefono.grupos(self.id) == [[deTercero + ".ABCDE12345"], [deTercero + ".ABCDE12345"]])
        // si pide los dos, son dos: el suyo no se queda con la carpeta del otro
        try await m.hacer(.update(self.app(m, [self.suyo, deTercero], equipo: "YYYYY88888")))
        #expect(Set(m.telefono.grupos(self.id)[0]) == [deTercero + ".ABCDE12345", self.conSufijo])
    }
    
    /// La app cambia un grupo por otro que se le parece, y el widget pide los dos para pasar lo viejo a lo nuevo. Si un equipo son diez mayúsculas, «PRODUCTION» parece
    /// uno: al tomarlos por el mismo, las dos carpetas se volvían una sin que nadie lo dijera.
    @Test func siUnaParteLlevaLosDosSonDos() async throws
    {
        let m = try Mundo(), viejo = self.suyo + ".PRODUCTION"
        try await m.hacer(.install(self.app(m, [viejo], widget: [viejo])))
        try m.telefono.escribir(7, desde: self.id)
        try await m.hacer(.update(self.app(m, [self.suyo], widget: [self.suyo, viejo])))
        #expect(m.telefono.grupos(self.id) == [[self.conSufijo], [self.conSufijo, viejo + ".ABCDE12345"]])
        // el widget sigue encontrando lo viejo
        #expect(try String(contentsOf: m.telefono.carpeta(delGrupo: viejo + ".ABCDE12345").appendingPathComponent("numero"), encoding: .utf8) == "7")
    }
    
    /// El widget tiene un grupo que termina como si llevara un equipo detrás. La app pide por primera vez uno que se llama como su principio: son dos, y no comparten.
    @Test(arguments: [false, true]) func unGrupoNuevoDeLaAppNoEsElQueYaTeniaElWidget(unSoloPerfil: Bool) async throws
    {
        let (otro, delWidget) = ("group.com.ejemplo.otro", self.suyo + ".WIDGETDATA")
        // y al revés: el que lo estrena es el widget
        for (antes, despues) in [(([otro], [otro, delWidget]), ([otro, self.suyo], [otro, delWidget])), (([otro, self.suyo], [otro]), ([otro, self.suyo], [otro, delWidget]))]
        {
            let m = try Mundo()
            m.unSoloPerfil = unSoloPerfil
            try await m.hacer(.install(self.app(m, antes.0, widget: antes.1)))
            try await m.hacer(.update(self.app(m, despues.0, widget: despues.1)))
            #expect(m.telefono.grupos(self.id) == [[self.conSufijo, otro + ".ABCDE12345"], [delWidget + ".ABCDE12345", otro + ".ABCDE12345"]], "\(antes)")
        }
    }
    
    /// Uno que la persona le puso a mano a la app cuenta como los demás: el que estrena el widget se parece, pero no es ese.
    @Test(arguments: [false, true]) func elPuestoAManoTampocoSeUneAUnoNuevo(unSoloPerfil: Bool) async throws
    {
        let m = try Mundo(), aMano = self.suyo + ".DATOSVIEJO"
        m.unSoloPerfil = unSoloPerfil
        let suya = Firma.Decisiones(partes: ["com.ejemplo.d": Firma.AMano(de: [:], a: [Firma.grupos: .textos([aMano])])])
        try await m.hacer(.install(self.app(m, [], widget: []))) { $0.decisiones = suya }
        #expect(m.telefono.grupos(self.id) == [[aMano + ".ABCDE12345"], []])
        try await m.hacer(.update(self.app(m, [], widget: [self.suyo])))
        #expect(m.telefono.grupos(self.id) == [[aMano + ".ABCDE12345"], [self.conSufijo]])
    }
    
    /// Solo el widget tenía el grupo. En la versión nueva lo pide también la app, y cada uno lo trae escrito de una manera: limpio, o con el equipo de un tercero detrás.
    @Test(arguments: [false, true]) func elGrupoQueSoloTeniaElWidgetSigueSiendoElMismo(unSoloPerfil: Bool) async throws
    {
        let deTercero = self.suyo + ".ZZZZZ99999"
        for (tenia, app, widget) in [(self.suyo, self.suyo, deTercero), (deTercero, deTercero, self.suyo)]
        {
            let m = try Mundo()
            m.unSoloPerfil = unSoloPerfil
            try await m.hacer(.install(self.app(m, [], widget: [tenia], equipo: "YYYYY88888")))
            try await m.hacer(.update(self.app(m, [app], widget: [widget], equipo: "YYYYY88888")))
            #expect(m.telefono.grupos(self.id) == [[tenia + ".ABCDE12345"], [tenia + ".ABCDE12345"]], "\(tenia)")
        }
    }
    
    /// Una app propia que llegó firmada por otra cuenta: su nombre original es el de antes de ese sufijo. Se pregunta, y si se acepta, sigue pudiéndose firmar.
    @Test func elNombreOriginalDespuesDeInstalada() async throws
    {
        let m = try Mundo()
        let x = try await m.hacer(.install(self.app(m, ["group.com.ejemplo.d.ZZZZZ99999"]))).informeDeFirma
        try Firma.apuntarGrupos(de: try #require(x), originales: true)
        let app = m.instaladas[0]
        try await m.hacer(.resign(app))
        #expect(m.telefono.grupos(self.id) == [[self.suyo], [self.suyo]] && m.preguntas.contains { $0.contains("pasa a llamarse «\(self.suyo)»") })
        try m.telefono.escribir(3, desde: self.id)
        for op in [AppOperation.resign(app), .update(try self.app(m, ["group.com.ejemplo.d.ZZZZZ99999"])), .backup(app), .deactivate(app), .activate(app), .refresh(app)] { try await m.hacer(op) }
        #expect(m.telefono.leen(self.id) == [3] && m.telefono.grupos(self.id) == [[self.suyo], [self.suyo]])
    }
    
    /// La app y su widget piden grupos que solo cambian en las mayúsculas. Para iOS son dos: no comparten, y cada uno tiene que seguir con el suyo.
    @Test func losGruposQueSoloCambianEnLasMayusculasSiguenCadaUnoConElSuyo() async throws
    {
        // y si se llaman como la app, AleStore corrige las mayúsculas y los dos quedan con el mismo, pida quien pida el torcido
        for (uno, dos, cuantos) in [("group.com.ejemplo.Casa", "group.com.ejemplo.casa", 2), ("group.com.ejemplo.casa", "group.com.ejemplo.Casa", 2), ("group.com.ejemplo.D", self.suyo, 1), (self.suyo, "group.com.ejemplo.D", 1)]
        {
            let m = try Mundo()
            try await m.hacer(.install(self.app(m, [uno], widget: [dos])))
            let (app, eran) = (m.instaladas[0], m.telefono.grupos(self.id))
            #expect(Set(eran.joined()).count == cuantos, "\(uno): \(eran)")
            for op in [AppOperation.resign(app), .update(try self.app(m, [uno], widget: [dos])), .refresh(app), .backup(app), .deactivate(app), .activate(app)]
            {
                #expect(await self.codigo(m, op) == nil, "\(op), \(uno)")
                if case .deactivate = op { continue }
                #expect(m.telefono.grupos(self.id) == eran, "\(op), \(uno)")
            }
        }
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
    
    // MARK: Lo que no pide nada, y lo que pide una sola parte
    
    /// Xcode deja la lista vacía al activar una capacidad sin marcar nada. No se pierde nada: ni se pregunta, ni se dice, ni se le pide a Apple.
    @Test func unaListaVaciaNoEsUnaPerdida() async throws
    {
        let vacios: [String: Any] = [Firma.grupos: [String](), "com.apple.developer.icloud-container-identifiers": [String](), "com.apple.developer.associated-domains": [String](), "com.apple.developer.healthkit": false, "com.apple.developer.siri": false]
        for comodin in [false, true]
        {
            let m = try Mundo(), suyo = try m.cuenta.perfil("*", [:])
            let x = try #require(try await m.hacer(.install(m.app("com.ejemplo.d", vacios))) { if comodin { $0.overrideProvisioningProfile = suyo } }.informeDeFirma)
            #expect(m.preguntas.filter { $0.hasPrefix("pierde:") }.isEmpty && !x.hallazgos.contains { $0.codigo.hasPrefix("ENT-01") || $0.codigo.hasPrefix("GROUP-0") || $0.codigo == "ENT-002" }, "\(x.hallazgos)")
            // a la app le puede quedar su lista vacía, igual que se la pone Xcode; un permiso que no pidió, no
            let quedan = m.telefono.permisos(m.instaladas[0].resignedBundleIdentifier).filter { vacios[$0.key] != nil && ($0.value as? [String])?.isEmpty != true }
            #expect(quedan.isEmpty, "\(quedan)")
        }
    }
    
    /// Con un solo perfil para todo, el identificador de la app es el único que se registra: tiene que llevar también lo que solo pide el widget.
    @Test func conUnSoloPerfilSePideLoDeTodasLasPartes() async throws
    {
        let m = try Mundo(), salud = "com.apple.developer.healthkit"
        m.unSoloPerfil = true
        let app = try m.app("com.ejemplo.d", [Firma.grupos: [self.suyo]], [".widget": [Firma.grupos: [self.suyo, "group.com.ejemplo.widget"], salud: true]])
        let x = try await m.hacer(.install(app)).informeDeFirma
        #expect(m.telefono.grupos(self.id) == [[self.conSufijo], [self.conSufijo, "group.com.ejemplo.widget.ABCDE12345"]] && m.portal.ids(m.cuenta.equipo).count == 1)
        #expect(m.telefono.apps[self.id]?[1].permisos[salud] as? Bool == true && m.telefono.apps[self.id]?[0].permisos[salud] == nil && !x!.hallazgos.contains { ["GROUP-002", "ENT-002"].contains($0.codigo) })
        for op in [AppOperation.refresh(m.instaladas[0]), .resign(m.instaladas[0])] { try await m.hacer(op) }
        try m.telefono.abrir(self.id)
    }
    
    /// La app dice que no a una capacidad que su widget sí pide. Lo que se pide para los dos es que sí: si no, se preguntaba si perder algo que Apple da.
    @Test func conUnSoloPerfilElNoDeLaAppNoTapaElSiDelWidget() async throws
    {
        let m = try Mundo(), salud = "com.apple.developer.healthkit"
        m.unSoloPerfil = true
        try await m.hacer(.install(m.app("com.ejemplo.d", [salud: false], [".widget": [salud: true]])))
        #expect(m.telefono.apps[self.id]?[1].permisos[salud] as? Bool == true && !m.preguntas.contains { $0.hasPrefix("pierde:") })
    }
    
    /// Con un solo perfil para todo, el widget vive del de la app. Si al renovar el nuevo ya no le sirve, se dice: antes salía bien, y dejaba de abrir al vencer el viejo.
    @Test func conUnSoloPerfilRenovarMiraTambienElWidget() async throws
    {
        let m = try Mundo(), salud = "com.apple.developer.healthkit"
        m.unSoloPerfil = true
        try await m.hacer(.install(m.app("com.ejemplo.d", [Firma.grupos: [self.suyo]], [".widget": [Firma.grupos: [self.suyo, "group.com.ejemplo.widget"], salud: true]])))
        let app = m.instaladas[0], vence = app.expirationDate
        for (calla, grupos) in [(["HK421J6T7P"], []), ([], ["group.com.ejemplo.widget.ABCDE12345"])] as [(Set<String>, Set<String>)]
        {
            (m.portal.calla, m.portal.callaGrupos) = (calla, grupos)
            #expect(await self.codigo(m, .refresh(app)) == "PROFILE-008" && app.expirationDate == vence, "\(calla) \(grupos)")
            #expect(Firma.informes.intentos.uno(self.id)?.hallazgos.contains { $0.codigo == "PROFILE-008" && $0.detalle.contains(" en \(self.id).widget") } == true)
            try m.telefono.abrir(self.id)
        }
        (m.portal.calla, m.portal.callaGrupos) = ([], [])
        try await m.hacer(.refresh(app))
        try m.telefono.abrir(self.id)
    }
    
    /// La ficha dice si hay un solo perfil, y puede no ser verdad: la de una AleStore que se volvió a poner desde la computadora, con uno para cada parte, se quedaba como
    /// estaba, y ya no se podía renovar a sí misma. Al renovar manda lo que está puesto.
    @Test(arguments: [true, false]) func alRenovarMandaLoPuestoYNoLaFicha(esAleStore: Bool) async throws
    {
        let m = try Mundo(), app: InstalledApp
        if esAleStore { app = try m.ponerAleStore(con: Mundo.gratuita) }
        else
        {
            m.unSoloPerfil = true
            try await m.hacer(.install(self.app(m, [self.suyo])))
            app = m.instaladas[0]
        }
        let (id, vence, eraUno) = (app.resignedBundleIdentifier, app.expirationDate, app.useMainProfile)
        #expect(eraUno != esAleStore)
        app.useMainProfile.toggle()
        m.portal.dias = 6.5
        for _ in 1 ... 2 { try await m.hacer(.refresh(app)) }
        #expect(app.expirationDate > vence)
        try m.telefono.abrir(id)
        // el widget también queda con uno nuevo, el suyo o el de la app
        let suyo = try #require(m.telefono.perfiles[id + (esAleStore ? ".AltWidget" : "")])
        #expect(suyo.expirationDate > vence)
    }
    
    /// Un corte de un momento mientras Apple activa una capacidad no es que Apple diga que no: si se tomara por eso, la app entraría sin ella.
    @Test func unCorteDeUnMomentoNoEsUnaNegativa() async throws
    {
        let (salud, casa) = ("com.apple.developer.healthkit", "com.apple.developer.homekit")
        var cortes = 0
        for n in 0 ..< 40
        {
            let m = try Mundo()
            (m.portal.rechaza, m.portal.fallaSolo) = (["homeKit"], n)
            let dio = await self.codigo(m, .install(try m.app("com.ejemplo.d", [salud: true, casa: true])))
            if m.portal.fallaSolo != nil { break } // ya no se le pregunta tantas veces
            cortes += dio == nil ? 0 : 1
            #expect(dio != nil ? m.telefono.intentos == 0 : m.telefono.permisos(self.id)[salud] as? Bool == true, "corte \(n): \(dio ?? "salió")")
        }
        #expect(cortes > 4)
    }
    
    /// Con otra cuenta no se firma la misma app: queda otra al lado. Se dice antes de gastar un identificador, y sin nadie delante no se hace.
    @Test func volverAFirmarConOtraCuentaSePregunta() async throws
    {
        let m = try Mundo()
        try await m.hacer(.install(self.app(m, [self.suyo])))
        try m.telefono.escribir(4, desde: self.id)
        let app = m.instaladas[0]
        m.cuenta = Mundo.otra
        for (dice, espera) in [(nil, "ACCOUNT-003"), (false, "Cancellation")] as [(Bool?, String)]
        {
            m.acepta = dice
            #expect(await self.codigo(m, .resign(app))?.contains(espera) == true && m.portal.ids(Mundo.otra.equipo).isEmpty && m.telefono.apps.count == 1, "\(espera)")
        }
        m.acepta = true
        try await m.hacer(.resign(app))
        #expect(m.preguntas.contains { $0.hasPrefix("otra cuenta:") } && m.telefono.apps.count == 2 && m.telefono.leen(self.id) == [4])
        // con la de siempre no hay nada que preguntar
        m.olvidarPreguntas()
        m.cuenta = Mundo.gratuita
        try await m.hacer(.resign(app))
        #expect(!m.preguntas.contains { $0.hasPrefix("otra cuenta:") })
    }
    
    /// Actualizarla o instalarla otra vez, con otra cuenta, hace lo mismo que volver a firmarla. Y si la persona le había puesto un identificador, AleStore tomaba la
    /// nueva por la de antes: la primera seguía en el teléfono y desaparecía de la lista.
    @Test(arguments: [nil, "com.mia.sola"] as [String?]) func actualizarConOtraCuentaTambienSePregunta(propio: String?) async throws
    {
        let m = try Mundo(), id = (propio ?? "com.ejemplo.d") + ".ABCDE12345"
        try await m.hacer(.install(self.app(m, [self.suyo]), customBundleIdentifier: propio))
        try m.telefono.escribir(4, desde: id)
        m.cuenta = Mundo.otra
        for op in [AppOperation.update(try self.app(m, [self.suyo]), customBundleIdentifier: propio), .install(try self.app(m, [self.suyo]), customBundleIdentifier: propio)]
        {
            for (dice, espera) in [(nil, "ACCOUNT-003"), (false, "Cancellation")] as [(Bool?, String)]
            {
                m.acepta = dice
                #expect(await self.codigo(m, op)?.contains(espera) == true && m.portal.ids(Mundo.otra.equipo).isEmpty && m.telefono.apps.count == 1, "\(espera)")
            }
        }
        m.acepta = true
        try await m.hacer(.update(self.app(m, [self.suyo]), customBundleIdentifier: propio))
        // son dos, en el teléfono y en la lista, y la de siempre sigue con lo suyo
        #expect(Set(m.telefono.apps.keys) == Set(m.instaladas.map(\.resignedBundleIdentifier)) && m.instaladas.count == 2 && m.telefono.leen(id) == [4])
        m.olvidarPreguntas()
        for cuenta in [Mundo.otra, Mundo.gratuita]
        {
            // cada una se actualiza ya con la suya, sin preguntar
            m.cuenta = cuenta
            try await m.hacer(.update(self.app(m, [self.suyo]), customBundleIdentifier: propio))
        }
        #expect(!m.preguntas.contains { $0.hasPrefix("otra cuenta:") } && m.instaladas.count == 2 && m.telefono.leen(id) == [4])
    }
    
    // MARK: El de AleStore no es de nadie más
    
    /// En su carpeta están la cuenta y los respaldos de todas las apps. Una IPA que lo pida no lo recibe, con ninguno de los dos motores.
    @Test func unaAppAjenaNoEntraEnLosDatosDeAleStore() async throws
    {
        for anterior in [false, true]
        {
            for (nombre, equipo) in [("group.net.ale-king-xp.alestore", "ZZZZZ99999"), ("group.net.ale-king-xp.alestore.ABCDE12345", "ZZZZZ99999"), ("group.net.ale-king-xp.alestore.ZZZZZ99999", "ZZZZZ99999"),
                                     ("group.net.ale-king-xp.alestore.x", "x")] // quien firma se puede llamar como quiera: quitado de detrás, el nombre es el de AleStore
            {
                let m = try Mundo()
                UserDefaults.standard.usaMotorAnterior = anterior
                let pide: [String: Any] = [Firma.grupos: [nombre, self.suyo]]
                let x = try await m.hacer(.install(m.app("com.ejemplo.d", pide, [".widget": pide], equipo: equipo))).informeDeFirma
                if anterior, equipo == "x" { continue } // el motor anterior no quita el sufijo de quien la firmó: ese nombre le queda ajeno
                #expect(m.telefono.grupos(self.id) == [[self.conSufijo], [self.conSufijo]] && !m.portal.pedidos().contains { $0.contains("alestore") }, "\(nombre), \(anterior)")
                #expect(hallazgo("ENT-013", x)?.detalle.contains(nombre) == true, "\(nombre), \(anterior)")
            }
        }
    }
    
    /// En su llavero están las claves. El motor anterior copia el que la app declare, y no hay forma de decirle que no: con él, esa app no se instala.
    @Test func unaAppAjenaNoEntraEnElLlaveroDeAleStore() async throws
    {
        for (anterior, parte, suyo) in [(false, "", ""), (false, ".widget", ""), (true, "", ""), (true, ".widget", ""), (false, "", ".ABCDE12345")]
        {
            let m = try Mundo()
            UserDefaults.standard.usaMotorAnterior = anterior
            let malo: [String: Any] = [Firma.llavero: [(suyo.isEmpty ? "ZZZZZ99999." : "$(AppIdentifierPrefix)com.") + "net.ale-king-xp.alestore" + suyo, "ZZZZZ99999.com.ejemplo.d"]], bueno: [String: Any] = [Firma.llavero: ["ZZZZZ99999.com.ejemplo.d"]]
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
    
    /// Si ese grupo no sale en la lista de la cuenta, el ayudante tiene que usar igual el que lleva la AleStore que está corriendo: con otro nombre deja los
    /// respaldos en una carpeta que ella no ve.
    @Test func elAyudanteUsaElGrupoDeLaAleStoreQueCorre() async throws
    {
        let m = try Mundo(Mundo.dePago), suyo = "group.net.ale-king-xp.alestore"
        _ = try m.ponerAleStore(con: Mundo.dePago, grupo: suyo)
        #expect(m.portal.grupos(m.cuenta.equipo).isEmpty)
        try await m.hacer(.install(self.app(m, [self.suyo])))
        let app = try #require(m.instaladas.first { $0.bundleIdentifier == "com.ejemplo.d" })
        try m.telefono.escribir(6, desde: app.resignedBundleIdentifier)
        for op in [AppOperation.backup(app), .deactivate(app), .activate(app)]
        {
            try await m.hacer(op)
            #expect((m.telefono.ayudantes.last?[Firma.grupos] as? [String])?.contains(suyo) == true, "\(op): \(String(describing: m.telefono.ayudantes.last?[Firma.grupos]))")
        }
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
        // dentro de la de pruebas también hay una cuenta: se pregunta con su huella, y volver a firmarla desde la copia guardada no es traerla de fuera
        #expect(m.huellasPreguntadas.count == 1 && m.huellasPreguntadas[0]?.count == 64 && m.preguntas.contains("la otra AleStore") && !c.esAleStoreDeVerdad)
        try m.telefono.escribir(42, desde: beta + ".ABCDE12345")
        let otra = try await m.hacer(.resign(m.instaladas[0]))
        #expect(m.huellasPreguntadas.count == 1 && m.telefono.leen(beta + ".ABCDE12345") == [42], "\(m.telefono.grupos(beta + ".ABCDE12345")) \(m.telefono.compartido) \(otra.informeDeFirma?.hallazgos.map { "\($0.codigo) \($0.detalle)" } ?? [])")
        for op in [AppOperation.refresh(m.instaladas[0]), .backup(m.instaladas[0])] { try await m.hacer(op) }
        #expect(m.telefono.leen(beta + ".ABCDE12345") == [42] && m.telefono.grupos(beta + ".ABCDE12345") == [[grupo + ".ABCDE12345"], [grupo + ".ABCDE12345"]])
        m.confirma = false
        #expect(await self.codigo(m, .install(try m.app(beta, [Firma.grupos: [grupo]], equipo: "MALOO66666")))?.contains("Cancellation") == true)
        #expect(m.huellasPreguntadas.count == 2 && m.telefono.leen(beta + ".ABCDE12345") == [42], "\(m.huellasPreguntadas.count) \(m.telefono.leen(beta + ".ABCDE12345"))")
        
        for id in ["com.ejemplo.d", beta + ".otra", beta + ".ABCDE12345", "net.ale-king-xp.beta.alestorefalsa"]
        {
            let m = try Mundo()
            let c = try await m.hacer(.install(m.app(id, [Firma.grupos: [grupo, "group.net.ale-king-xp.alestore"]])))
            #expect(m.telefono.grupos(m.instaladas[0].resignedBundleIdentifier) == [[]] && c.informeDeFirma!.hallazgos.contains { $0.codigo == "ENT-013" }, "\(id)")
            #expect(!m.portal.pedidos().contains { $0.contains(grupo) }, "\(id): \(m.portal.pedidos())")
        }
    }
}
