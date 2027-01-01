import Foundation
import Testing
@testable import Firma

private let grupo = "group.com.prueba.app", conSufijo = grupo + ".ABCDE12345", widget = "PlugIns/W.appex"

/// Qué deja pasar la revisión y qué no, y con qué palabras.
@Suite struct Bloqueo
{
    private func encargo(_ t: Taller, pideLaApp: [String] = [grupo], pideElWidget: [String] = [grupo], da: [String] = [conSufijo]) throws -> Firma.Encargo
    {
        let original = try t.app("capacidades", "original.app"), copia = try t.app("capacidades")
        let suyos = [Firma.grupos: da]
        return Firma.Encargo(carpeta: copia, original: original, p12: Taller.buena.p12, perfiles: ["": try t.perfil("com.prueba.app", suyos), widget: try t.perfil("com.prueba.app.widget", suyos)],
                             pedidos: ["": [Firma.grupos: .textos(pideLaApp)], widget: [Firma.grupos: .textos(pideElWidget)]])
    }
    
    private func codigo(_ b: () throws -> Void) -> String? { do { try b(); return nil } catch { return (error as? Firma.NoSePudo)?.codigo ?? "\(error)" } }
    
    // MARK: Aprobar
    
    @Test func loQueSaleBienSeAprueba() throws
    {
        let t = try Taller(); defer { t.limpiar() }
        let e = try encargo(t), aprobada = try Firma.firmar(e).exigir(e.carpeta)
        try aprobada.comprobar(e.carpeta)
        // otra carpeta, aunque sea igual, no es la que se revisó
        let otra = t.sitio.appendingPathComponent("otra.app")
        try FileManager.default.copyItem(at: e.carpeta, to: otra)
        #expect(codigo { try aprobada.comprobar(otra) } == "VERIFY-003")
        // ni con un recurso tocado, que en el programa no se nota
        let recurso = e.carpeta.appendingPathComponent(widget + "/Info.plist"), suyo = try Data(contentsOf: recurso)
        try (suyo + Data(" ".utf8)).write(to: recurso)
        #expect(codigo { try aprobada.comprobar(e.carpeta) } == "VERIFY-003")
        try suyo.write(to: recurso)
        // ni la misma vuelta a firmar, con otro permiso o con otra cuenta
        var dos = e
        (dos.original, dos.pedidos[""]) = (nil, [:])
        _ = try Firma.firmar(dos)
        #expect(codigo { try aprobada.comprobar(e.carpeta) } == "VERIFY-003")
        try FileManager.default.removeItem(at: e.carpeta.appendingPathComponent("App"))
        #expect(codigo { try aprobada.comprobar(e.carpeta) } == "VERIFY-003")
    }
    
    /// Cada cosa que se puede estropear entre firmar y mandar, y con qué código se detiene. Ninguna se aprueba.
    @Test func loRotoNoSeAprueba() throws
    {
        func toca(_ x: URL, _ b: (inout Data) -> Void) throws { var d = try Data(contentsOf: x); b(&d); try d.write(to: x) }
        let t2 = try Taller(); defer { t2.limpiar() }
        let casos: [(String, String, (URL) throws -> Void)] = [
            ("un byte del programa", "VERIFY-004", { try toca($0.appendingPathComponent("App")) { $0[5000] ^= 1 } }),
            ("un byte del widget", "VERIFY-004", { try toca($0.appendingPathComponent(widget + "/W")) { $0[5000] ^= 1 } }),
            ("un archivo de más", "VERIFY-004", { try Data("x".utf8).write(to: $0.appendingPathComponent("intruso.txt")) }),
            ("sin la lista de recursos", "VERIFY-004", { try FileManager.default.removeItem(at: $0.appendingPathComponent("_CodeSignature")) }),
            ("sin perfil en el widget", "VERIFY-004", { try FileManager.default.removeItem(at: $0.appendingPathComponent(widget + "/embedded.mobileprovision")) }),
            ("con el perfil de otra", "VERIFY-005", { try t2.perfil("com.otra.app").bytes.write(to: $0.appendingPathComponent("embedded.mobileprovision")) }),
            ("con uno vencido", "VERIFY-005", { try t2.perfil("com.prueba.app", [Firma.grupos: [conSufijo]], dias: -1).bytes.write(to: $0.appendingPathComponent("embedded.mobileprovision")) }),
            ("con uno de otro certificado", "VERIFY-005", { try t2.perfil("com.prueba.app", [Firma.grupos: [conSufijo]], llave: Taller.otra).bytes.write(to: $0.appendingPathComponent("embedded.mobileprovision")) }),
            ("con uno sin el grupo", "VERIFY-004", { try t2.perfil("com.prueba.app").bytes.write(to: $0.appendingPathComponent("embedded.mobileprovision")) }),
            ("con un permiso que su perfil no trae", "ENT-003", { x in
                var permisos = [String: [String: Firma.Valor]]()
                for (ruta, programa) in [("", "App"), (widget, widget + "/W")] { permisos[ruta] = Firma.Programa(Firma.leer(x, programa)!, comprobar: false)!.permisos }
                permisos[""]?["com.apple.developer.healthkit"] = .booleano(true)
                try Firma.sellar(x, p12: Taller.buena.p12, permisos: permisos)
            }),
            ("sin el widget", "VERIFY-004", { try FileManager.default.removeItem(at: $0.appendingPathComponent("PlugIns")) }),
        ]
        for (que, espera, estropea) in casos
        {
            let t = try Taller(); defer { t.limpiar() }
            let e = try encargo(t), plan = try Firma.planear(e)
            _ = try Firma.firmar(e)
            #expect(codigo { _ = try Firma.comprobar(e, plan: plan).exigir(e.carpeta) } == nil, "\(que)")
            try estropea(e.carpeta)
            let r = Firma.comprobar(e, plan: plan)
            #expect(!r.bien && codigo { _ = try r.exigir(e.carpeta) } == espera, "\(que): \(r.hallazgos.map(\.codigo))")
        }
    }
    
    /// Un aviso no detiene nada: la app se firma sin algo, y se dice.
    @Test func unAvisoNoBloquea() throws
    {
        let t = try Taller(); defer { t.limpiar() }
        var e = try encargo(t)
        e.pedidos[""]?["aps-environment"] = .texto("production")
        let r = try Firma.firmar(e)
        #expect(r.hallazgos.contains { $0.codigo == "ENT-010" } && codigo { _ = try r.exigir(e.carpeta) } == nil)
    }
    
    @Test func unFalloSinCodigoTambienDetiene()
    {
        let vacio = Firma.Resultado(filas: [], hallazgos: [], partes: [], bien: false)
        #expect(codigo { _ = try vacio.exigir(URL(fileURLWithPath: "/")) } == "VERIFY-001")
        // y uno que dice que está bien, pero no encontró la app
        #expect(codigo { _ = try Firma.Resultado(filas: [], hallazgos: [], partes: [], bien: true).exigir(URL(fileURLWithPath: "/")) } == "VERIFY-001")
        #expect(Firma.NoSePudo.alFirmar(CocoaError(.fileWriteOutOfSpace)).codigo == "SIGN-002")
        #expect(Firma.NoSePudo.alFirmar(NSError(domain: "x", code: 1, userInfo: [NSUnderlyingErrorKey: NSError(domain: NSPOSIXErrorDomain, code: Int(ENOSPC))])).codigo == "SIGN-002")
        #expect(Firma.NoSePudo.alFirmar(CocoaError(.fileReadCorruptFile)).codigo == "SIGN-001")
        #expect(Firma.NoSePudo.alFirmar(Firma.NoSePudo(codigo: "IPA-006", detalle: "")).codigo == "IPA-006")
    }
    
    // MARK: Previsto y leído
    
    @Test func unPermisoPerdidoAlFirmarSeDiceConSuNombre() throws
    {
        let t = try Taller(); defer { t.limpiar() }
        let e = try encargo(t), r = try Firma.firmar(e)
        var plan = try Firma.planear(e).permisos
        #expect(Firma.diferencias(plan, r.partes, exacto: true).isEmpty)
        plan["", default: [:]][Firma.grupos] = .textos([conSufijo, "group.otro"])
        plan[widget, default: [:]]["com.apple.developer.homekit"] = .booleano(true)
        let falta = Firma.diferencias(plan, r.partes, exacto: true)
        #expect(falta.map(\.codigo) == ["GROUP-014", "ENT-003"] && falta[0].detalle.contains("group.otro") && !falta[0].detalle.contains(conSufijo) && falta[1].clave == "com.apple.developer.homekit" && falta[1].parte == widget)
        // de más: en este motor es un error; el anterior copia del perfil lo que nadie pidió
        plan = try Firma.planear(e).permisos
        plan[""]?[Firma.grupos] = nil
        #expect(Firma.diferencias(plan, r.partes, exacto: true).map(\.codigo) == ["ENT-003"] && Firma.diferencias(plan, r.partes, exacto: false).map(\.codigo) == ["VERIFY-007"])
        plan["PlugIns/Otra.appex"] = plan[""]
        #expect(Firma.diferencias(plan, r.partes, exacto: false).contains { $0.codigo == "VERIFY-004" && $0.parte == "PlugIns/Otra.appex" })
    }
    
    /// Aunque el perfil lo autorice y la firma sea perfecta.
    @Test func loQueEsDeOtraAppNoPasa() throws
    {
        for (clave, valor) in [(Firma.grupos, "group.de.otra"), (Firma.llavero, "ABCDE12345.de.otra")]
        {
            let t = try Taller(); defer { t.limpiar() }
            var e = try encargo(t, da: [conSufijo, "group.de.otra"])
            e.pedidos[widget, default: [:]][clave] = .textos([valor])
            #expect(codigo { _ = try Firma.firmar(e).exigir(e.carpeta) } == nil)
            e.ajeno = { $0.hasSuffix("de.otra") }
            let r = Firma.comprobar(e)
            #expect(!r.bien && r.hallazgos.contains { $0.codigo == "ENT-003" && $0.parte == widget && $0.clave == clave && $0.detalle.contains(valor) }, "\(r.hallazgos)")
        }
    }
    
    /// La app lee en su Info.plist con qué nombre quedó su grupo. Uno que la firma no lleva es un «App Group missing» con un informe que dice que todo está bien.
    @Test func elInfoNoPuedeNombrarUnGrupoQueLaFirmaNoLleva() throws
    {
        let t = try Taller(); defer { t.limpiar() }
        let e = try encargo(t), info = e.carpeta.appendingPathComponent("Info.plist")
        var d = try PropertyListSerialization.propertyList(from: Data(contentsOf: info), options: [], format: nil) as! [String: Any]
        d[Firma.claveDeGrupos] = ["group.de.la.firma.anterior"]
        try PropertyListSerialization.data(fromPropertyList: d, format: .xml, options: 0).write(to: info)
        // el motor lo corrige
        #expect(try Firma.firmar(e).bien)
        // si firma otro y no lo hace, no pasa
        try PropertyListSerialization.data(fromPropertyList: d, format: .xml, options: 0).write(to: info)
        try Firma.sellar(e.carpeta, p12: e.p12, permisos: Firma.planear(e).permisos)
        let r = Firma.comprobar(e)
        #expect(!r.bien && r.hallazgos.contains { $0.codigo == "GROUP-014" && $0.detalle.contains("group.de.la.firma.anterior") })
    }
    
    /// Los dos grupos están autorizados y la firma está bien, pero el widget no va a ver lo de la app: ya venía así.
    @Test func gruposDistintosDesdeElOrigenSeAvisan() throws
    {
        for (app, suyo, espera) in [(["group.a"], ["group.b"], true), (["group.a"], ["group.A"], true), (["group.a", "group.b"], ["group.b"], false), ([], ["group.b"], true), (["group.a"], [], false)] as [([String], [String], Bool)]
        {
            let t = try Taller(); defer { t.limpiar() }
            let r = try Firma.firmar(encargo(t, pideLaApp: app, pideElWidget: suyo, da: ["group.a", "group.b", "group.A"]))
            #expect(r.hallazgos.contains { $0.codigo == "GROUP-016" && $0.parte == widget } == espera && r.bien, "\(app) \(suyo)")
            let dice = r.hallazgos.first { $0.codigo == "GROUP-016" }?.detalle
            if suyo == ["group.A"] { #expect(dice?.contains("mayúsculas") == true) }
            if app.isEmpty { #expect(dice == "La app no pide ninguno y esta parte pide group.b.") }
        }
        // de una app que llega sin firma no se sabe qué pide: se dice que no se sabe, y no que no pida ninguno
        let t = try Taller(); defer { t.limpiar() }
        var e = try encargo(t, pideLaApp: [], pideElWidget: ["group.b"], da: ["group.b"])
        e.sinDeclarar = [""]
        let codigos = try Firma.firmar(e).hallazgos.map(\.codigo)
        #expect(codigos.contains("ENT-001") && !codigos.contains("GROUP-016"))
    }
    
    // MARK: Quién lo dijo
    
    private struct Suelto: Error, CustomStringConvertible { let description: String }
    
    @Test func unCorteDeLaConexionNoEsUnRechazoDelIPhone() throws
    {
        for (texto, quien) in [("InvalidVPN: broken pipe", "conexion"), ("NoConnection", "conexion"), ("The request timed out.", "conexion"), ("installApp(ApplicationVerificationFailed: 0xe8008012)", "iphone"),
                               ("installApp(DeviceOSVersionTooLow)", "iphone"), ("installApp(connection reset) 0xe8008001", "iphone"), ("no se sabe", "sin_saber")]
        {
            #expect(Firma.quienLoDijo(Suelto(description: texto)) == quien, "\(texto)")
        }
        #expect(Firma.quienLoDijo(CancellationError()) == "cancelada")
        
        var x = Firma.Informe(version: "1", cuando: Date(), operacion: "instalar", cuenta: "gratuita", equipo: "ABCDE12345", app: .init(nombre: "A", version: "1", identificador: "a", identificadorFirmado: "a.b", firmada: true), bien: true)
        x.anotar(rechazo: "InvalidVPN: broken pipe", quien: "conexion")
        #expect(x.resumen == .verificado && x.instalada == nil && x.etapas.first { $0.id == "firmada" }?.si == true && x.etapas.first { $0.id == "instalada" }?.si == nil)
        x.anotar(rechazo: "0xe8008012")
        #expect(x.resumen == .bloqueado && x.instalada == false && x.hallazgos.map(\.codigo) == ["PROFILE-006"])
        // un informe de antes no dice quién: era siempre el iPhone
        x.rechazo?.quien = nil
        #expect(x.laRechazoElIPhone)
    }
    
    // MARK: Lo que la persona cambió a mano
    
    @Test func unaListaCambiadaAManoNoTapaLoNuevo() throws
    {
        let antes: [String: Firma.Valor] = [Firma.grupos: .textos(["group.a", "group.b"])]
        let cambio = Firma.AMano(de: antes, a: [Firma.grupos: .textos(["group.b", "group.mio"])])
        #expect(cambio.anade == [Firma.grupos: ["group.mio"]] && cambio.saca == [Firma.grupos: ["group.a"]] && cambio.pone.isEmpty && cambio.quita.isEmpty)
        // la versión siguiente pide uno más: entra, y lo que se sacó sigue fuera
        #expect(cambio.aplicar(a: [Firma.grupos: .textos(["group.a", "group.b", "group.nuevo"])]) == [Firma.grupos: .textos(["group.b", "group.nuevo", "group.mio"])])
        #expect(cambio.aplicar(a: [:]) == [Firma.grupos: .textos(["group.mio"])])
        #expect(Firma.AMano(de: antes, a: [:]).aplicar(a: antes).isEmpty && Firma.AMano(de: antes, a: antes).vacio)
        #expect(try JSONDecoder().decode(Firma.AMano.self, from: JSONEncoder().encode(cambio)) == cambio)
        // lo guardado por una versión anterior se sigue leyendo, y hace lo que hacía
        let viejo = try JSONDecoder().decode(Firma.Decisiones.self, from: Data(#"{"partes":{"a":{"pone":{"com.apple.security.application-groups":["group.x"]},"quita":[]}},"gruposOriginales":false}"#.utf8))
        #expect(viejo.partes["a"]?.aplicar(a: antes) == [Firma.grupos: .textos(["group.x"])] && !viejo.vacias && viejo.aceptadas == nil)
    }
}
