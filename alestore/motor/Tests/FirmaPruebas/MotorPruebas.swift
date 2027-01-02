import Foundation
import Testing
@testable import Firma

private let grupo = "group.com.prueba.app"
private let conSufijo = grupo + ".ABCDE12345"
private let widget = "PlugIns/W.appex"

/// La app y el widget de muestra, los dos con el mismo grupo, y perfiles que lo traen con el nombre que le puso la cuenta.
private func encargo(_ t: Taller, grupos: [String] = [conSufijo]) throws -> Firma.Encargo
{
    let original = try t.app("capacidades", "original.app")
    let copia = try t.app("capacidades")
    let da = [Firma.grupos: grupos]
    return Firma.Encargo(carpeta: copia, original: original, p12: Taller.buena.p12,
                         perfiles: ["": try t.perfil("com.prueba.app", da), widget: try t.perfil("com.prueba.app.widget", da)],
                         pedidos: ["": permisos(original, "App"), widget: permisos(original, widget + "/W")])
}

private func permisos(_ app: URL, _ programa: String) -> [String: Firma.Valor]
{
    return Firma.leer(app, programa).flatMap { Firma.Programa($0, comprobar: false) }?.permisos ?? [:]
}

private func info(_ app: URL, _ parte: String = "") -> [String: Firma.Valor] { Firma.Valor.diccionario(plist: Firma.leer(app, (parte.isEmpty ? "" : parte + "/") + "Info.plist")!)! }

private func escribe(_ app: URL, _ ruta: String, _ x: Data) throws
{
    let u = app.appendingPathComponent(ruta)
    try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
    try x.write(to: u)
}

private func fallas(_ r: Firma.Resultado, _ ruta: String) -> [String] { r.partes.first { $0.ruta == ruta }?.revisiones?.filter { !$0.bien && $0.grave }.map(\.que) ?? ["no está"] }

@Suite struct Firmar
{
    @Test func laAppYSuWidgetQuedanConElMismoGrupo() throws
    {
        let t = try Taller(); defer { t.limpiar() }
        let e = try encargo(t)
        let r = try Firma.firmar(e)
        
        #expect(r.bien)
        #expect(r.partes.map(\.ruta) == ["App", widget + "/W"])
        for p in r.partes { #expect(p.estado == "bien" && p.permisos?[Firma.grupos] == .textos([conSufijo]), "\(p.ruta)") }
        // se dice que el grupo lleva otro nombre, y la app puede leerlo en su Info.plist
        #expect(r.hallazgos.filter { $0.codigo == "GROUP-006" }.map(\.parte) == ["", widget])
        #expect(!r.hallazgos.contains { $0.codigo == "GROUP-003" })
        #expect(info(e.carpeta)[Firma.claveDeGrupos] == .textos([conSufijo]) && info(e.carpeta, widget)[Firma.claveDeGrupos] == .textos([conSufijo]))
        // y nada más cambió
        let a = try #require(r.archivos), c = try #require(r.comparacion)
        #expect(a.inesperados.isEmpty && a.programasFirmados == 2 && a.infoEditado.map(\.claves) == [[Firma.claveDeGrupos], [Firma.claveDeGrupos]])
        #expect(c.cuenta["con_codigo_cambiado"] == 0 && c.cuenta["firmadas"] == 2)
        // los avisos los pide la app y una cuenta gratuita no los da: tiene que constar
        #expect(r.filas.contains { $0.clave == "aps-environment" && $0.resultado == "incompatible" && $0.codigo == "ENT-010" })
        #expect(c.partes[0].permisos.contains { $0.clave == "aps-environment" && $0.clase == "quitada" })
    }
    
    @Test func conElNombreOriginalNoHayNadaQueAvisar() throws
    {
        let t = try Taller(); defer { t.limpiar() }
        let r = try Firma.firmar(encargo(t, grupos: [grupo]))
        #expect(r.bien && r.partes.allSatisfy { $0.permisos?[Firma.grupos] == .textos([grupo]) })
        #expect(!r.hallazgos.contains { $0.codigo.hasPrefix("GROUP") })
    }
    
    /// La app firmada solo lleva los grupos que pidió, aunque su perfil traiga más.
    @Test func noSeConcedeLoQueNadiePidio() throws
    {
        let t = try Taller(); defer { t.limpiar() }
        var e = try encargo(t, grupos: [grupo, "group.de.otra"])
        e.perfiles[""] = try t.perfil("com.prueba.app", [Firma.grupos: [grupo, "group.de.otra"], "com.apple.developer.homekit": true])
        let r = try Firma.firmar(e)
        #expect(r.partes[0].permisos?[Firma.grupos] == .textos([grupo]) && r.partes[0].permisos?["com.apple.developer.homekit"] == nil)
    }
    
    /// Un permiso añadido a mano a una app que no declara nada llega a la firma. Con el motor heredado se registraba en Apple y se perdía aquí.
    @Test func loAnadidoAManoQuedaEnLaFirma() throws
    {
        let t = try Taller(); defer { t.limpiar() }
        let app = try t.app("indicios")
        #expect(permisos(app, "App").isEmpty)
        let r = try Firma.firmar(Firma.Encargo(carpeta: app, p12: Taller.buena.p12, perfiles: ["": try t.perfil("com.prueba.indicios", [Firma.grupos: ["group.com.prueba.indicios"]])],
                                               pedidos: ["": [Firma.grupos: .textos(["group.com.prueba.indicios"])]]))
        #expect(r.bien && r.partes[0].permisos?[Firma.grupos] == .textos(["group.com.prueba.indicios"]))
    }
    
    /// Llegar sin permisos no es lo mismo que no necesitarlos. La tienda dice «sin verificar», y este motor no puede decir que todo salió bien.
    @Test func laQueNoDeclaraNadaNoQuedaPorBuena() throws
    {
        let t = try Taller(); defer { t.limpiar() }
        let e = Firma.Encargo(carpeta: try t.app("indicios", "B.app"), p12: Taller.buena.p12, perfiles: ["": try t.perfil("com.prueba.indicios")], pedidos: ["": [:]], sinDeclarar: [""])
        let r = try Firma.firmar(e)
        #expect(r.bien && r.hallazgos.map(\.codigo) == ["ENT-001"])
        #expect(try !Firma.firmar(encargo(t)).hallazgos.contains { $0.codigo == "ENT-001" })
    }
    
    /// AleStore firmada para otra cuenta: pide el grupo con el sufijo de la anterior y la cuenta nueva le puso el suyo. Solo se sabe que es el mismo
    /// porque se anotó al registrarlo.
    @Test func elNombreConQueSeRegistroManda() throws
    {
        let t = try Taller(); defer { t.limpiar() }
        var e = try encargo(t, grupos: ["group.de.tienda.ABCDE12345"])
        for ruta in ["", widget] { e.pedidos[ruta]?[Firma.grupos] = .textos(["group.de.tienda.ZZZZZ99999"]) }
        #expect(try Firma.firmar(e).partes.allSatisfy { $0.permisos?[Firma.grupos] == nil })
        
        e.nombres = ["group.de.tienda.ZZZZZ99999": "group.de.tienda.ABCDE12345"]
        let r = try Firma.firmar(e)
        #expect(r.bien && r.partes.allSatisfy { $0.permisos?[Firma.grupos] == .textos(["group.de.tienda.ABCDE12345"]) })
        #expect(r.hallazgos.filter { $0.codigo == "GROUP-006" }.map(\.parte) == ["", widget])
        // un nombre que el perfil no trae no vale, se haya registrado o no
        #expect(Firma.renombres(["group.x"], pedidos: ["group.x"], da: .textos(["group.otro"]), equipo: "ABCDE12345", sabidos: ["group.x": "group.y"]).isEmpty)
    }
    
    /// Sin su grupo, AleStore no abre: antes que instalarla así, no se firma ni se toca.
    @Test func sinSuGrupoImprescindibleNoSeFirma() throws
    {
        let t = try Taller(); defer { t.limpiar() }
        var e = try encargo(t, grupos: ["group.otra.cosa"])
        e.imprescindible = grupo
        let antes = Firma.archivos(de: e.carpeta).map { Firma.leer(e.carpeta, $0) }
        #expect(throws: Firma.NoSePudo.self) { try Firma.firmar(e) }
        #expect(Firma.archivos(de: e.carpeta).map { Firma.leer(e.carpeta, $0) } == antes)
        
        // llega firmada para otra cuenta y no se sabe con qué nombre se registró: vale el que autoriza su perfil
        for ruta in ["", widget]
        {
            e.pedidos[ruta]?[Firma.grupos] = .textos([grupo + ".ZZZZZ99999"])
            e.perfiles[ruta] = try t.perfil(ruta.isEmpty ? "com.prueba.app" : "com.prueba.app.widget", [Firma.grupos: ["group.antes", conSufijo]])
        }
        let r = try Firma.firmar(e)
        #expect(r.bien && r.partes.allSatisfy { $0.permisos?[Firma.grupos] == .textos([conSufijo]) })
    }
    
    /// Dos extensiones que se preparan a la vez piden el mismo grupo: el nombre lo pone la primera y las dos quedan con él.
    @Test func elPrimeroQuePideUnGrupoDecideSuNombre()
    {
        let r = Firma.Registro()
        #expect(r.nombrar("group.x", "group.x.ABCDE12345") == "group.x.ABCDE12345")
        #expect(r.nombrar("group.x", "group.x") == "group.x.ABCDE12345")
        #expect(r.nombres == ["group.x": "group.x.ABCDE12345"])
    }
    
    @Test func losPermisosVanSoloEnLaAppYSusExtensiones() throws
    {
        let t = try Taller(); defer { t.limpiar() }
        var e = try encargo(t)
        let programa = try Data(contentsOf: Taller.muestras.appendingPathComponent("indicios/App"))
        // una biblioteca dentro del widget, otra que se llama como él, y un programa suelto
        for (ruta, nombre) in [(widget + "/Frameworks/Dentro.framework", "Dentro"), ("Frameworks/W.framework", "W")]
        {
            // una sola vez para las dos: escrito dos veces, el orden de sus claves puede cambiar
            let info = try PropertyListSerialization.data(fromPropertyList: ["CFBundleExecutable": nombre, "CFBundleIdentifier": "org.lib.\(nombre)"], format: .binary, options: 0)
            for x in [e.carpeta, e.original!]
            {
                try escribe(x, "\(ruta)/\(nombre)", programa)
                try escribe(x, "\(ruta)/Info.plist", info)
            }
        }
        for x in [e.carpeta, e.original!] { try escribe(x, "Frameworks/libsuelta.dylib", programa) }
        e.pedidos[""]?["aps-environment"] = nil
        
        let r = try Firma.firmar(e)
        #expect(r.bien, "\(r.hallazgos.map(\.detalle))")
        #expect(r.partes.count == 5)
        for p in r.partes where !["app", "extension"].contains(p.tipo) { #expect(p.permisos?.isEmpty ?? true, "\(p.ruta) lleva permisos") }
    }
    
    @Test func unaExtensionFueraDePlugInsTambienCuenta() throws
    {
        let t = try Taller(); defer { t.limpiar() }
        var e = try encargo(t)
        for x in [e.carpeta, e.original!]
        {
            try FileManager.default.createDirectory(at: x.appendingPathComponent("Extensions"), withIntermediateDirectories: true)
            try FileManager.default.moveItem(at: x.appendingPathComponent(widget), to: x.appendingPathComponent("Extensions/W.appex"))
        }
        e.perfiles["Extensions/W.appex"] = e.perfiles.removeValue(forKey: widget)
        e.pedidos["Extensions/W.appex"] = e.pedidos.removeValue(forKey: widget)
        let r = try Firma.firmar(e)
        #expect(r.bien && r.partes.contains { $0.ruta == "Extensions/W.appex/W" && $0.tipo == "extension" && $0.permisos?[Firma.grupos] == .textos([conSufijo]) })
    }
    
    /// Un .class de Java empieza con los mismos cuatro bytes que un programa de varias arquitecturas. El motor heredado se detiene ahí.
    @Test func unArchivoDeJavaNoDetieneLaFirma() throws
    {
        let t = try Taller(); defer { t.limpiar() }
        let e = try encargo(t)
        let clase = Data([0xca, 0xfe, 0xba, 0xbe, 0, 0, 0, 0x34, 0, 9]) + Data(repeating: 7, count: 300)
        for x in [e.carpeta, e.original!] { try escribe(x, "java/Hola.class", clase) }
        let r = try Firma.firmar(e)
        #expect(r.bien && r.archivos?.inesperados.isEmpty == true)
        #expect(Firma.leer(e.carpeta, "java/Hola.class") == clase)
    }
    
    @Test func unComodinDelPerfilNoVaEnLaFirma() throws
    {
        let t = try Taller(); defer { t.limpiar() }
        var e = try encargo(t)
        e.perfiles = try ["": t.perfil("*", ["com.apple.developer.associated-domains": "*"]), widget: t.perfil("*")]
        e.pedidos[""] = ["com.apple.developer.associated-domains": .textos(["applinks:ejemplo.com"])]
        let r = try Firma.firmar(e)
        #expect(r.bien)
        #expect(r.partes[0].permisos?["application-identifier"] == .texto("ABCDE12345.com.prueba.app"))
        #expect(r.partes[1].permisos?["application-identifier"] == .texto("ABCDE12345.com.prueba.app.widget"))
        #expect(r.partes[0].permisos?["com.apple.developer.associated-domains"] == .textos(["applinks:ejemplo.com"]))
    }
    
    @Test func lasExtensionesConElPerfilDeLaAppNoSonUnaFalla() throws
    {
        let t = try Taller(); defer { t.limpiar() }
        var e = try encargo(t)
        e.perfiles[widget] = e.perfiles[""]
        let sinDecirlo = try Firma.firmar(e)
        #expect(!sinDecirlo.bien && fallas(sinDecirlo, widget + "/W") == ["identidad"] && sinDecirlo.hallazgos.contains { $0.codigo == "VERIFY-005" })
        e.conPerfilDeLaApp = true
        #expect(try Firma.firmar(e).bien)
    }
    
    @Test func siLaExtensionSeQuedaSinElGrupoSeDice() throws
    {
        let t = try Taller(); defer { t.limpiar() }
        var e = try encargo(t)
        e.perfiles[widget] = try t.perfil("com.prueba.app.widget")
        let r = try Firma.firmar(e)
        #expect(r.hallazgos.contains { $0.codigo == "GROUP-002" && $0.parte == widget } && r.hallazgos.contains { $0.codigo == "GROUP-003" && $0.parte == widget })
    }
    
    /// Si ya se sabe por qué falta algo, el informe lo dice con ese código y no con el general.
    @Test func laRazonDeUnaFaltaLlegaAlInforme() throws
    {
        let t = try Taller(); defer { t.limpiar() }
        var e = try encargo(t)
        e.faltas = ["aps-environment": Firma.Falta(codigo: "ENT-010", detalle: "Una cuenta gratuita no la activa.")]
        let r = try Firma.firmar(e)
        #expect(r.filas.contains { $0.clave == "aps-environment" && $0.codigo == "ENT-010" && $0.nota == "Una cuenta gratuita no la activa." })
    }
    
    /// Lo que la persona cambió a mano se aplica también a la versión siguiente, sin tapar lo que esa pida de nuevo.
    @Test func losCambiosAManoPasanALaVersionSiguiente() throws
    {
        let antes: [String: Firma.Valor] = ["application-identifier": .texto("X.a"), Firma.grupos: .textos(["group.a.b"]), "aps-environment": .texto("production")]
        let cambio = Firma.AMano(de: antes, a: ["application-identifier": .texto("OTRO"), Firma.grupos: .textos(["group.a.b", "group.mio.x"]), "inter-app-audio": .booleano(true)])
        #expect(cambio.pone.keys.sorted() == ["inter-app-audio"] && cambio.quita == ["aps-environment"] && cambio.anade == [Firma.grupos: ["group.mio.x"]])
        let nueva = cambio.aplicar(a: ["aps-environment": .texto("production"), "com.apple.developer.homekit": .booleano(true), Firma.grupos: .textos(["group.a.b", "group.a.nuevo"])])
        #expect(nueva == [Firma.grupos: .textos(["group.a.b", "group.a.nuevo", "group.mio.x"]), "inter-app-audio": .booleano(true), "com.apple.developer.homekit": .booleano(true)])
        #expect(Firma.AMano(de: antes, a: antes).vacio)
        #expect(try JSONDecoder().decode(Firma.AMano.self, from: JSONEncoder().encode(cambio)) == cambio)
    }
    
    @Test func firmarDosVecesDejaLoMismo() throws
    {
        let t = try Taller(); defer { t.limpiar() }
        let e = try encargo(t)
        _ = try Firma.firmar(e)
        var otra = e
        otra.original = nil
        let r = try Firma.firmar(otra)
        #expect(r.bien && r.partes.allSatisfy { $0.permisos?[Firma.grupos] == .textos([conSufijo]) })
    }
}

/// Cada prueba estropea una app bien firmada de una manera, y la revisión tiene que verlo.
@Suite struct Revisar
{
    private func dañada(_ que: (URL, Taller) throws -> Void) throws -> (partes: [Firma.Parte], hallazgos: [Firma.Hallazgo], bien: Bool)
    {
        let t = try Taller(); defer { t.limpiar() }
        let e = try encargo(t)
        for x in [e.carpeta, e.original!] { try escribe(x, "recurso.txt", Data("hola".utf8)) }
        #expect(try Firma.firmar(e).bien)
        try que(e.carpeta, t)
        return Firma.revisar(Firma.fichas(de: e.carpeta, comprobar: true))
    }
    
    private func ve(_ r: (partes: [Firma.Parte], hallazgos: [Firma.Hallazgo], bien: Bool), _ ruta: String, _ que: String, _ codigo: String) -> Bool
    {
        let p = r.partes.first { $0.ruta == ruta }
        return !r.bien && p?.estado == "falla" && p?.revisiones?.contains { $0.que == que && !$0.bien && $0.grave } == true && r.hallazgos.contains { $0.codigo == codigo && $0.parte == ruta }
    }
    
    @Test func unRecursoCambiadoAgregadoOQuitado() throws
    {
        #expect(ve(try dañada { a, _ in try escribe(a, "recurso.txt", Data("otra cosa".utf8)) }, "App", "integridad", "VERIFY-004"))
        #expect(ve(try dañada { a, _ in try escribe(a, "nuevo.txt", Data("x".utf8)) }, "App", "integridad", "VERIFY-004"))
        #expect(ve(try dañada { a, _ in try FileManager.default.removeItem(at: a.appendingPathComponent("recurso.txt")) }, "App", "integridad", "VERIFY-004"))
    }
    
    @Test func elInfoPlistCambiadoDespuesDeFirmar() throws
    {
        #expect(ve(try dañada { a, _ in
            var d = try PropertyListSerialization.propertyList(from: Data(contentsOf: a.appendingPathComponent("Info.plist")), format: nil) as! [String: Any]
            d["CFBundleName"] = "Otra"
            try escribe(a, "Info.plist", PropertyListSerialization.data(fromPropertyList: d, format: .xml, options: 0))
        }, "App", "integridad", "VERIFY-004"))
    }
    
    @Test func unByteDelProgramaOLosPermisosCambiados() throws
    {
        #expect(ve(try dañada { a, _ in
            var b = try Data(contentsOf: a.appendingPathComponent("App"))
            b[9000] ^= 1
            try escribe(a, "App", b)
        }, "App", "integridad", "VERIFY-004"))
        #expect(ve(try dañada { a, _ in
            var b = try Data(contentsOf: a.appendingPathComponent("App"))
            let r = try #require(b.range(of: Data("<string>\(conSufijo)".utf8)))
            b[r.upperBound - 1] = UInt8(ascii: "6")
            try escribe(a, "App", b)
        }, "App", "permisos_en_der", "VERIFY-004"))
    }
    
    /// En la propia firma, las páginas del programa siguen cuadrando: lo que ya no cuadra es quién la firmó y sobre qué.
    @Test func unByteDeLaFirmaSeNota() throws
    {
        // el identificador, dentro del directorio de código; el equipo, dentro del certificado; y el último byte del sello
        let sitios: [(String, (Data) throws -> Int)] = [
            ("directorio", { b in try #require(b.range(of: Data("com.prueba.app\0".utf8), options: .backwards)).lowerBound }),
            ("certificado", { b in try #require(b.range(of: Data("ABCDE12345".utf8), options: .backwards)).lowerBound }),
            ("sello", { b in b.count - 1 - b.reversed().prefix { $0 == 0 }.count })
        ]
        for (que, donde) in sitios
        {
            let r = try dañada { a, _ in
                var b = try Data(contentsOf: a.appendingPathComponent("App"))
                b[try donde(b)] ^= 1
                try escribe(a, "App", b)
            }
            #expect(!r.bien && r.partes.first { $0.ruta == "App" }?.estado == "falla", "\(que)")
        }
    }
    
    @Test func unPerfilQueNoSirve() throws
    {
        for (que, revision, codigo) in [("vencido", "perfil", "PROFILE-003"), ("otro certificado", "perfil", "VERIFY-005"), ("otro identificador", "identidad", "VERIFY-005"), ("falta", "perfil", "VERIFY-005")]
        {
            let t = try Taller(); defer { t.limpiar() }
            var e = try encargo(t)
            switch que
            {
            case "vencido": e.perfiles[""] = try t.perfil("com.prueba.app", [Firma.grupos: [conSufijo]], dias: -1)
            case "otro certificado": e.perfiles[""] = try t.perfil("com.prueba.app", [Firma.grupos: [conSufijo]], llave: Taller.otra)
            case "otro identificador": e.perfiles[""] = try t.perfil("com.otra.cosa", [Firma.grupos: [conSufijo]])
            default: e.perfiles[""] = nil
            }
            let r = try Firma.firmar(e)
            #expect(!r.bien && fallas(r, "App").contains(revision) && r.hallazgos.contains { $0.codigo == codigo && $0.parte == "App" }, "\(que): \(fallas(r, "App"))")
        }
    }
    
    /// Es el rechazo más común de un iPhone (0xe8008016): la firma pide algo que el perfil de dentro no trae.
    @Test func unPermisoQueElPerfilNoAutoriza() throws
    {
        #expect(ve(try dañada { a, t in try escribe(a, "embedded.mobileprovision", t.perfil("com.prueba.app").bytes)
            try Firma.sellar(a, p12: Taller.buena.p12, permisos: ["": permisos(a, "App"), widget: permisos(a, widget + "/W")])
        }, "App", "autorizados", "ENT-003"))
    }
    
    @Test func unaExtensionQueNoEsDeLaApp() throws
    {
        let t = try Taller(); defer { t.limpiar() }
        var e = try encargo(t)
        var d = try PropertyListSerialization.propertyList(from: Data(contentsOf: e.carpeta.appendingPathComponent(widget + "/Info.plist")), format: nil) as! [String: Any]
        d["CFBundleIdentifier"] = "com.ajena.widget"
        try escribe(e.carpeta, widget + "/Info.plist", PropertyListSerialization.data(fromPropertyList: d, format: .xml, options: 0))
        e.perfiles[widget] = try t.perfil("com.ajena.widget")
        #expect(fallas(try Firma.firmar(e), widget + "/W") == ["prefijo_de_la_app"])
    }
    
    /// Si no caben todos se quedan fuera bibliotecas, nunca la app. Su programa puede ir el último por orden de letras.
    @Test func siNoCabenTodosSeQuedanFueraBibliotecas()
    {
        let r = (0 ..< 9).map { "Frameworks/L\($0).framework/L\($0)" } + ["PlugIns/W.appex/Frameworks/Z.framework/Z", "PlugIns/W.appex/W", "Zeta"]
        let (caben, fuera) = Firma.lasQueCaben(r, tope: 4)
        #expect(caben == ["Frameworks/L0.framework/L0", "Frameworks/L1.framework/L1", "PlugIns/W.appex/W", "Zeta"])
        #expect(fuera.count == 8 && Set(caben + fuera) == Set(r))
        #expect(Firma.lasQueCaben(r).caben == r && Firma.lasQueCaben(r).fuera.isEmpty)
    }
    
    /// Un .class de Java empieza igual que un programa. Una app con cientos no puede dejar sin revisar una biblioteca que no quedó firmada.
    @Test func losClassDeJavaNoGastanElTope() throws
    {
        let t = try Taller(); defer { t.limpiar() }
        let e = try encargo(t)
        let clase = Data([0xca, 0xfe, 0xba, 0xbe, 0, 0, 0, 0x34, 0, 0x10, 7, 0, 2, 1, 0, 1])
        let suelta = try Data(contentsOf: e.carpeta.appendingPathComponent(widget + "/W"))
        for donde in [e.carpeta, try #require(e.original)]
        {
            for i in 0 ..< 450 { try escribe(donde, "Clases/C\(i).class", clase) }
            try escribe(donde, "zz/suelta.dylib", suelta)
        }
        let r = try Firma.firmar(e)
        #expect(r.bien && r.partes.map(\.ruta) == ["App", widget + "/W", "zz/suelta.dylib"])
    }
    
    /// Un .o de los que traen las apps para programar es un dato: ni se firma ni impide firmar la app.
    @Test func unObjetoNoEsUnPrograma() throws
    {
        let t = try Taller(); defer { t.limpiar() }
        let e = try encargo(t)
        var objeto = try Data(contentsOf: e.carpeta.appendingPathComponent("App"))
        objeto[12] = 1
        for donde in [e.carpeta, try #require(e.original)] { try escribe(donde, "lib/crt1.o", objeto) }
        let r = try Firma.firmar(e)
        #expect(r.bien && !r.partes.contains { $0.ruta == "lib/crt1.o" })
        #expect(try Data(contentsOf: e.carpeta.appendingPathComponent("lib/crt1.o")) == objeto)
    }
    
    /// Un programa sin firma y sin hueco en la cabecera: ponérsela escribiría encima de su código.
    @Test func sinSitioEnLaCabeceraNoSeFirma() throws
    {
        let t = try Taller(); defer { t.limpiar() }
        let e = try encargo(t)
        let programa = e.carpeta.appendingPathComponent("App")
        var d = try Data(contentsOf: programa)
        // la muestra ya viene firmada: su orden de firma pasa a ser otra del mismo largo
        d[try #require(d.range(of: Data([0x1d, 0, 0, 0, 0x10, 0, 0, 0]))).lowerBound] = 0x2b
        let marca = Data("__text".utf8), aqui = try #require(d.range(of: marca)).lowerBound
        #expect(Firma.Programa.porQueNoSeFirma(d) == nil)
        // el código, pegado a la cabecera
        let ocupan = d[d.startIndex + 20 ..< d.startIndex + 24].reversed().reduce(0) { $0 << 8 | UInt32($1) }
        d.replaceSubrange(aqui + 48 ..< aqui + 52, with: withUnsafeBytes(of: (32 + ocupan + 8).littleEndian) { Data($0) })
        #expect(Firma.Programa.porQueNoSeFirma(d) == "en su cabecera no queda sitio para la firma")
        try d.write(to: programa)
        #expect { try Firma.firmar(e) } throws: { ($0 as? Firma.NoSePudo)?.codigo == "IPA-006" }
    }
    
    /// La comparación va por trozos de un mega: el cambio puede estar en el borde de uno, o en el largo.
    @Test func losArchivosGrandesSeComparanEnteros() throws
    {
        let t = try Taller(); defer { t.limpiar() }
        let mega = 1 << 20
        let casos: [(String, Int, (inout Data) -> Void)] = [
            ("igual", 2 * mega, { _ in }), ("vacio", 0, { _ in }), ("ultimo", 2 * mega, { $0[2 * mega - 1] ^= 1 }), ("borde", 2 * mega + 7, { $0[mega] ^= 1 }), ("largo", 2 * mega, { $0.append(0) })
        ]
        for (carpeta, cambia) in [("a", false), ("b", true)]
        {
            for (nombre, largo, cambio) in casos
            {
                var d = Data((0 ..< largo).map { UInt8(truncatingIfNeeded: $0 &* 31) })
                if cambia { cambio(&d) }
                try escribe(t.sitio.appendingPathComponent(carpeta), nombre, d)
            }
        }
        let r = Firma.archivos(antes: t.sitio.appendingPathComponent("a"), despues: t.sitio.appendingPathComponent("b"))
        #expect(r.iguales == 2 && r.inesperados.map(\.ruta) == ["borde", "largo", "ultimo"])
    }
    
    @Test func loQueTraeLaMuestraNoValeParaInstalar() throws
    {
        // firma local, sin certificado
        let r = Firma.revisar(Firma.fichas(de: Taller.muestras.appendingPathComponent("capacidades"), comprobar: true))
        #expect(!r.bien && r.partes.allSatisfy { $0.revisiones?.first?.que == "firma" && $0.revisiones?.first?.bien == false })
    }
    
    @Test func unaBibliotecaFirmadaPorOtroEquipo() throws
    {
        let t = try Taller(); defer { t.limpiar() }
        let e = try encargo(t)
        #expect(try Firma.firmar(e).bien)
        // el widget, firmado aparte con otro certificado
        let aparte = t.sitio.appendingPathComponent("B.app")
        try FileManager.default.copyItem(at: e.carpeta.appendingPathComponent(widget), to: aparte)
        try Firma.sellar(aparte, p12: Taller.otra.p12, permisos: [:])
        try escribe(e.carpeta, widget + "/W", Data(contentsOf: aparte.appendingPathComponent("W")))
        let r = Firma.revisar(Firma.fichas(de: e.carpeta, comprobar: true))
        #expect(r.partes.first { $0.tipo == "extension" }?.revisiones?.contains { $0.que == "mismo_firmante" && !$0.bien } == true)
    }
}

@Suite struct Informes
{
    private func uno(_ t: Taller) throws -> Firma.Informe
    {
        let r = try Firma.firmar(encargo(t))
        return Firma.Informe(version: "0.1.7", cuando: Date(timeIntervalSince1970: 1_798_000_000), operacion: "instalar", cuenta: "gratuita", equipo: "ABCDE12345",
                             app: .init(nombre: "Prueba", version: "1.2", identificador: "com.prueba.app", identificadorFirmado: "com.prueba.app.ABCDE12345", firmada: true),
                             capacidades: r.filas, partes: r.partes, comparacion: r.comparacion, archivos: r.archivos, hallazgos: r.hallazgos, bien: r.bien, instalada: true)
    }
    
    @Test func seGuardaYSeLeeIgual() throws
    {
        let t = try Taller(); defer { t.limpiar() }
        let x = try uno(t)
        let a = Firma.Archivador(carpeta: t.sitio.appendingPathComponent("informes"))
        #expect(a.todos().isEmpty)
        try a.guardar(x)
        let y = try #require(a.uno(x.id))
        #expect(try Firma.Informe.codificador.encode(y) == Firma.Informe.codificador.encode(x))
        #expect(a.todos().count == 1)
        a.borrar(x.id)
        #expect(a.uno(x.id) == nil)
    }
    
    /// Un informe es para enseñarlo. No puede llevar la cuenta de nadie.
    @Test func elQueSeCompartNoLlevaLaCuenta() throws
    {
        let t = try Taller(); defer { t.limpiar() }
        let x = try uno(t).compartido()
        let texto = String(decoding: x.json, as: UTF8.self)
        #expect(!texto.contains("ABCDE12345") && !texto.contains("Apple Development: Prueba") && !x.texto.contains("ABCDE12345"))
        #expect(texto.contains("group.com.prueba.app.<equipo que firma>") && texto.contains("<titular que firma>"))
        // y se puede leer: es el mismo informe
        #expect(try Firma.Informe.lector.decode(Firma.Informe.self, from: x.json).partes.count == 2)
    }
    
    @Test func loQueDiceElIPhoneTieneCodigo() throws
    {
        let t = try Taller(); defer { t.limpiar() }
        var x = try uno(t)
        #expect(x.resumen == .advertencias) // pide avisos y esta cuenta no los da: la firma está bien, y hay que decirlo
        x.hallazgos = []
        #expect(x.resumen == .verificado)
        x.hallazgos = [.init("ENT-001"), .init("PROFILE-007")]
        #expect(x.resumen == .pendiente)
        x.hallazgos.append(.init("GROUP-009"))
        #expect(x.resumen == .advertencias)
        x.anotar(rechazo: "ApplicationVerificationFailed: 0xe8008015 (A valid provisioning profile for this executable was not found.)")
        #expect(x.rechazo?.codigo == "PROFILE-001" && x.resumen == .bloqueado && x.instalada == false)
    }
    
    @Test func losGruposEscritosEnElPrograma() throws
    {
        #expect(Firma.Programa.gruposEscritos(en: try Data(contentsOf: Taller.muestras.appendingPathComponent("indicios/App"))) == ["group.com.prueba.indicios"])
        #expect(Firma.Programa.gruposEscritos(en: Data("xgroup.a.b group. group.solo group.a..b migroup.c.d group.uno.dos.\u{0}group.x.y-z_1".utf8)) == ["group.uno.dos", "group.x.y-z_1"])
    }
}

@Suite struct Pedir
{
    /// Qué se le pide a Apple, y por qué no lo que no se pide. Con SideSign sabiendo solo dos nombres del portal.
    private func pide(_ x: [String: Firma.Valor], gratuita: Bool) -> (piden: [String: String], faltas: [String: String])
    {
        let r = Firma.activaciones(x, gratuita: gratuita) { [Firma.grupos: "APG3427HIY", "com.apple.developer.icloud-services": "iCloud"][$0] }
        return (Dictionary(uniqueKeysWithValues: r.piden.map { ($0.clave, $0.valor) }), r.faltas.mapValues(\.codigo))
    }
    
    @Test func unaCuentaGratuitaPideLoQueAppleLeDaYDiceElResto()
    {
        let app: [String: Firma.Valor] = [
            Firma.grupos: .textos(["group.x"]), "com.apple.developer.healthkit": .booleano(true), "aps-environment": .texto("production"),
            "com.apple.developer.applesignin": .textos(["Default"]), "com.apple.developer.icloud-services": .textos(["CloudKit"]), "algo.que.nadie.conoce": .booleano(true),
            "beta-reports-active": .booleano(true), "get-task-allow": .booleano(false), "com.apple.developer.homekit": .booleano(false)
        ]
        let gratis = pide(app, gratuita: true)
        #expect(gratis.piden.keys.sorted() == ["com.apple.developer.healthkit", Firma.grupos])
        // también las que el portal no tiene en la tabla: antes salían como si el perfil estuviera mal hecho
        #expect(gratis.faltas == ["aps-environment": "ENT-010", "com.apple.developer.applesignin": "ENT-010", "com.apple.developer.icloud-services": "ENT-010"])
        
        let dePago = pide(app, gratuita: false)
        #expect(dePago.faltas.isEmpty && dePago.piden.keys.contains("aps-environment") && !dePago.piden.keys.contains("algo.que.nadie.conoce"))
    }
}

/// Lo firma este motor y lo revisa el de la tienda. Hace falta su programa: ALESTORE_NUCLEO=…/alestore-nucleo swift test
@Suite(.enabled(if: ProcessInfo.processInfo.environment["ALESTORE_NUCLEO"] != nil)) struct Cruzada
{
    fileprivate struct Respuesta: Decodable
    {
        let bien: Bool
        let partes: [Firma.Parte]
        let archivos: Firma.Archivos
    }
    
    fileprivate func verifica(_ e: Firma.Encargo, _ t: Taller) throws -> Respuesta
    {
        for (nombre, x) in [("firmada", e.carpeta), ("original", e.original!)]
        {
            let raiz = t.sitio.appendingPathComponent(nombre)
            try FileManager.default.createDirectory(at: raiz.appendingPathComponent("Payload"), withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: x, to: raiz.appendingPathComponent("Payload/A.app"))
            #expect(try Taller.corre(["sh", "-c", "cd \"$1\" && zip -qr \"$2\" Payload", "sh", raiz.path, t.sitio.appendingPathComponent(nombre + ".ipa").path]).bien)
        }
        let pedido = try JSONSerialization.data(withJSONObject: ["paquete": t.sitio.appendingPathComponent("firmada.ipa").path, "original": t.sitio.appendingPathComponent("original.ipa").path, "aparato": true])
        let sale = try Taller.corre([ProcessInfo.processInfo.environment["ALESTORE_NUCLEO"]!, "verificar"], entrada: pedido).salida
        let lector = JSONDecoder()
        lector.keyDecodingStrategy = .convertFromSnakeCase
        return try lector.decode(Respuesta.self, from: sale)
    }
    
    @Test func losDosMotoresVenLoMismo() throws
    {
        let t = try Taller(); defer { t.limpiar() }
        let e = try encargo(t)
        let mio = try Firma.firmar(e)
        let suyo = try verifica(e, t)
        #expect(suyo.bien && mio.bien)
        #expect(suyo.archivos.inesperados.isEmpty && suyo.archivos.iguales == mio.archivos?.iguales)
        #expect(suyo.partes.count == mio.partes.count)
        for (a, b) in zip(mio.partes, suyo.partes)
        {
            #expect(a.ruta == b.ruta && a.tipo == b.tipo && a.estado == b.estado && a.identificador == b.identificador && a.arquitecturas == b.arquitecturas)
            #expect(a.permisos == b.permisos, "\(a.ruta)")
            #expect(a.contenido == b.contenido, "\(a.ruta)")
            #expect(a.firma?.cdhash == b.firma?.cdhash && a.firma?.equipo == b.firma?.equipo && a.firma?.derFormato == b.firma?.derFormato && a.firma?.version == b.firma?.version)
            // la app mira además si el certificado venció. Una tienda que todavía no lo mire no discrepa: no lo dice
            let suyas = b.revisiones ?? [], mias = (a.revisiones ?? []).filter { x in x.que != "certificado" || suyas.contains { $0.que == x.que } }
            #expect(mias == suyas, "\(a.ruta): \(a.revisiones ?? []) / \(suyas)")
}
    }
    
    /// Un programa con datos pegados detrás, y paquetes en carpetas con un final cualquiera: lo que la app da por bueno, la tienda también.
    @Test func loRaroTambienLoVenIgual() throws
    {
        let t = try Taller(); defer { t.limpiar() }
        let e = try encargo(t), info = try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": "com.prueba.motor", "CFBundleExecutable": "Motor"], format: .binary, options: 0)
        let sinNombrar = try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": "com.prueba.motor"], format: .binary, options: 0), cola = Data("CONTENIDO PEGADO".utf8)
        for x in [e.carpeta, e.original!]
        {
            try escribe(x, "App", Data(contentsOf: x.appendingPathComponent("App")) + cola)
            try escribe(x, "pegado.dylib", ProgramaInventado().bytes + cola)
            for (ruta, i) in [("Cosas/Motor.component", info), ("Cosas/Motor", info), ("Otras/Motor.driver", sinNombrar), ("Otras/Motor", sinNombrar)]
            {
                try escribe(x, ruta + "/Info.plist", i)
                try escribe(x, ruta + "/Motor", ProgramaInventado().bytes)
            }
        }
        let mio = try Firma.firmar(e), suyo = try verifica(e, t)
        #expect(mio.bien && suyo.bien, "\(mio.hallazgos.map(\.detalle)) / \(suyo.partes.filter { $0.estado != "bien" }.map { ($0.ruta, $0.revisiones ?? []) })")
        for x in ["App", "pegado.dylib"] { #expect(Firma.leer(e.carpeta, x)?.range(of: cola) != nil) }
    }
}

/// Firmas estropeadas al azar, ALESTORE_ESTROPEA=cuántas. Los dos motores leen la firma con código distinto: donde uno la dé por buena y el otro no, uno
/// de los dos se salta algo que iOS sí mira.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["ALESTORE_ESTROPEA"] != nil && ProcessInfo.processInfo.environment["ALESTORE_NUCLEO"] != nil)) struct Estropeadas
{
    private struct Azar: RandomNumberGenerator
    {
        var x: UInt64
        mutating func next() -> UInt64
        {
            x &+= 0x9E37_79B9_7F4A_7C15
            var z = x
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }
    
    @Test func losDosNotanLoMismo() throws
    {
        let base = try Taller(); defer { base.limpiar() }
        let e = try encargo(base)
        let marcoInfo = try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": "com.prueba.b", "CFBundleExecutable": "B", "CFBundlePackageType": "FMWK"], format: .binary, options: 0)
        for app in [e.original!, e.carpeta]
        {
            for (ruta, x) in [("datos.bin", 300), ("es.lproj/Localizable.strings", 40), ("PlugIns/W.appex/imagen.png", 90)] { try escribe(app, ruta, Data((0 ..< x).map { UInt8(truncatingIfNeeded: $0) })) }
            // una biblioteca, con el mismo programa del widget
            let marco = app.appendingPathComponent("Frameworks/B.framework")
            try FileManager.default.createDirectory(at: marco, withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: Taller.muestras.appendingPathComponent("capacidades/PlugIns/W.appex/W"), to: marco.appendingPathComponent("B"))
            try marcoInfo.write(to: marco.appendingPathComponent("Info.plist"))
        }
        let buena = try Firma.firmar(e)
        #expect(buena.bien, "\(buena.hallazgos)")
        let programas = ["App", "PlugIns/W.appex/W", "Frameworks/B.framework/B"], archivos = Firma.archivos(de: e.carpeta)
        
        var azar = Azar(x: UInt64(ProcessInfo.processInfo.environment["ALESTORE_SEMILLA"] ?? "1")!), cuenta: [String: Int] = [:]
        for n in 0 ..< Int(ProcessInfo.processInfo.environment["ALESTORE_ESTROPEA"]!)!
        {
            let t = try Taller(); defer { t.limpiar() }
            var suya = e
            suya.carpeta = t.sitio.appendingPathComponent("A.app")
            try FileManager.default.copyItem(at: e.carpeta, to: suya.carpeta)
            var hecho: [String] = []
            for _ in 0 ..< Int.random(in: 1 ... 3, using: &azar)
            {
                let ruta = Bool.random(using: &azar) ? programas.randomElement(using: &azar)! : archivos.randomElement(using: &azar)!
                let sitio = suya.carpeta.appendingPathComponent(ruta)
                guard var d = try? Data(contentsOf: sitio), !d.isEmpty else { continue }
                // en un programa, la firma está al final: la mitad de las veces se toca ahí
                let i = programas.contains(ruta) && Bool.random(using: &azar) ? Int.random(in: d.count - min(d.count, 9000) ..< d.count, using: &azar) : Int.random(in: 0 ..< d.count, using: &azar)
                let que = ["cambia", "cambia", "cambia", "cambia", "corta", "sobra", "borra", "añade", "copia"].randomElement(using: &azar)!
                switch que
                {
                case "cambia": d[i] ^= UInt8.random(in: 1 ... 255, using: &azar)
                case "corta": d = d.prefix(i)
                case "sobra": d.append(contentsOf: [1, 2, 3])
                case "borra": try FileManager.default.removeItem(at: sitio)
                case "añade": try escribe(suya.carpeta, ["nuevo.txt", "PlugIns/W.appex/nuevo.txt", "Frameworks/suelto.dylib"].randomElement(using: &azar)!, d)
                default: d = try Data(contentsOf: e.carpeta.appendingPathComponent(archivos.randomElement(using: &azar)!))
                }
                if !["borra", "añade"].contains(que) { try d.write(to: sitio) }
                hecho.append("\(que) \(ruta) \(i)")
            }
            let mia = Firma.comprobar(suya)
            // la tienda no acepta un paquete que no puede ni leer: también es un no
            guard let otra = try? Cruzada().verifica(suya, t) else
            {
                #expect(!mia.bien, "\(n): \(hecho). La tienda no lo pudo leer")
                cuenta["sin leer en la tienda", default: 0] += 1
                continue
            }
            let dice = { (p: Firma.Parte) in "\(p.ruta): \(p.estado ?? "")" }
            #expect(mia.bien == otra.bien, "\(n): \(hecho). App: \(mia.bien) \(mia.partes.map(dice)). Tienda: \(otra.bien) \(otra.partes.map(dice))")
            cuenta[mia.bien ? "bien" : "mal", default: 0] += 1
            // con una parte rota, de cuál es la culpa puede variar: lo demás se compara con ella
            if mia.partes.map(dice) != otra.partes.map(dice) { cuenta["mal, con distinta culpable", default: 0] += 1 }
        }
        print("Firmas estropeadas al azar: \(cuenta)")
    }
}

/// Cambia uno por uno los bytes de un programa firmado: ninguno de los que dicen algo se puede cambiar sin que se note. El de la tienda es `cada_byte.rs`.
@Suite struct CadaByte
{
    /// Con ALESTORE_PROGRAMA=ruta se mira ese, con tres cambios en cada byte, y se dejan escritos los que no se notan.
    @Test func queBytesNoSeNotan() throws
    {
        let t = try Taller(); defer { t.limpiar() }
        let e = try encargo(t), ruta = ProcessInfo.processInfo.environment["ALESTORE_PROGRAMA"]
        if ruta == nil { #expect(try Firma.firmar(e).bien) }
        let bueno = try Data(contentsOf: ruta.map { URL(fileURLWithPath: $0) } ?? e.carpeta.appendingPathComponent("App"))
        let queDice = { @Sendable (d: Data) -> String? in
            guard let p = Firma.Programa(d, comprobar: true, resumir: false), p.firmado, p.alterado == nil, p.casillasRotas.isEmpty else { return nil }
            return "\(p.certificado?.der.hex ?? "") \(p.local)"
        }
        let deVerdad = try #require(queDice(bueno)), cambios: [UInt8] = ruta == nil ? [0xff] : [0x10, 0x80, 0xff]
        let firma = try #require(bueno.range(of: Data([0xfa, 0xde, 0x0c, 0xc0]), options: .backwards)).lowerBound, acaba = firma + bueno[firma + 4 ..< firma + 8].reduce(0) { $0 << 8 | Int($1) }
        // el código va por páginas, y detrás de la firma solo hay relleno: con mirar un byte de cada tantos basta
        let sitios = ruta != nil ? Array(bueno.indices) : bueno.indices.filter { $0 < 1024 || (firma ..< acaba).contains($0) || $0 % 256 == 0 }
        let callados = zip(sitios, Firma.aLaVez(sitios.count) { n in
            var d = bueno
            return cambios.contains { x in
                d[sitios[n]] = bueno[sitios[n]] ^ x
                return queDice(d) == deVerdad
            }
        }).filter(\.1).map(\.0)
        if let ruta { try JSONEncoder().encode(callados).write(to: URL(fileURLWithPath: ruta + ".app")) }
        // los parámetros vacíos de un algoritmo (05 00) no los lee nadie, y si la firma dice medir más, lo de más es relleno
        let raros = callados.filter { $0 < acaba && !(firma + 4 ..< firma + 8).contains($0) && bueno[$0 ..< $0 + 2] != Data([5, 0]) }.map { "\($0) (\($0 - firma) desde la firma): \(bueno[max($0 - 6, 0) ..< $0 + 6].hex)" }
        #expect(raros.isEmpty, "se cambian sin que nada lo note: \(raros)")
    }
    
    /// Una app que llega con la cabecera de su programa estropeada se firma o se rechaza, pero no puede tumbar AleStore.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["ALESTORE_PROGRAMA"] != nil)) func firmarUnaEstropeadaNoTumbaLaApp() throws
    {
        let t = try Taller(); defer { t.limpiar() }
        let e = try encargo(t)
        let programa = e.carpeta.appendingPathComponent("App"), bueno = try Data(contentsOf: programa)
        var (firmadas, rechazadas) = (0, 0)
        for i in 0 ..< 1024
        {
            for x in [UInt8(0x10), 0x80, 0xff]
            {
                var d = bueno
                d[i] ^= x
                try d.write(to: programa)
                do
                {
                    _ = try Firma.firmar(e)
                    firmadas += 1
                }
                catch { rechazadas += 1 }
            }
        }
        print("Con la cabecera estropeada: \(firmadas) se firmaron y \(rechazadas) se rechazaron")
    }
}

/// Una app de verdad, con certificado y perfiles inventados: ALESTORE_IPA_REAL=ruta. Si además está el programa de la tienda, la revisan los dos.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["ALESTORE_IPA_REAL"] != nil)) struct Real
{
    @Test func seFirmaEnteraYNadaMasCambia() throws
    {
        let t = try Taller(); defer { t.limpiar() }
        let ipa = ProcessInfo.processInfo.environment["ALESTORE_IPA_REAL"]!
        #expect(try Taller.corre(["unzip", "-q", ipa, "Payload/*", "-d", t.sitio.path]).bien)
        let payload = t.sitio.appendingPathComponent("Payload")
        let app = payload.appendingPathComponent(try FileManager.default.contentsOfDirectory(atPath: payload.path).first { $0.hasSuffix(".app") }!)
        let original = t.sitio.appendingPathComponent("original.app")
        try FileManager.default.copyItem(at: app, to: original)
        
        var e = Firma.Encargo(carpeta: app, original: original, p12: Taller.buena.p12, perfiles: [:], pedidos: [:])
        for p in Firma.fichas(de: original, comprobar: false).partes where ["app", "extension"].contains(p.tipo) && !p.ruta.contains(".app/")
        {
            e.pedidos[p.paquete] = p.permisos ?? [:]
            if p.permisos?.isEmpty ?? true { e.sinDeclarar.insert(p.paquete) }
            e.perfiles[p.paquete] = try t.perfil(p.identificador!, [Firma.grupos: (p.permisos?[Firma.grupos]?.textos ?? []).map { $0 + ".ABCDE12345" }])
        }
        let antes = Date()
        let r = try Firma.firmar(e)
        print("\(app.lastPathComponent): \(r.partes.count) partes, \(r.archivos!.iguales) archivos iguales, \(r.archivos!.programasFirmados) programas firmados, \(String(format: "%.1f", Date().timeIntervalSince(antes))) s, \(r.hallazgos.map { "\($0.codigo) \($0.parte)" })")
        #expect(r.bien, "\(r.partes.filter { $0.estado != "bien" }.map { ($0.ruta, $0.revisiones ?? []) })")
        #expect(r.archivos?.inesperados.isEmpty == true && r.comparacion?.cuenta["con_codigo_cambiado"] == 0)
        if ProcessInfo.processInfo.environment["ALESTORE_NUCLEO"] != nil
        {
            let suyo = try Cruzada().verifica(e, t)
            #expect(suyo.bien && suyo.partes.map(\.ruta) == r.partes.map(\.ruta) && zip(suyo.partes, r.partes).allSatisfy { $0.contenido == $1.contenido && $0.permisos == $1.permisos && $0.firma?.cdhash == $1.firma?.cdhash })
        }
    }
}

/// Deja en una carpeta una app firmada por este motor y su certificado, para que la miren las herramientas de Apple (alestore/laboratorio/codesign.sh).
@Suite(.enabled(if: ProcessInfo.processInfo.environment["ALESTORE_GUARDA"] != nil)) struct Muestra
{
    @Test func dejaUnaAppFirmada() throws
    {
        let t = try Taller(); defer { t.limpiar() }
        let e = try encargo(t)
        #expect(try Firma.firmar(e).bien)
        let sitio = URL(fileURLWithPath: ProcessInfo.processInfo.environment["ALESTORE_GUARDA"]!)
        try FileManager.default.createDirectory(at: sitio, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: e.carpeta, to: sitio.appendingPathComponent("A.app"))
        try Data(contentsOf: Taller.buena.cert).write(to: sitio.appendingPathComponent("c.pem"))
        try Data(contentsOf: Taller.buena.clave).write(to: sitio.appendingPathComponent("k.pem"))
    }
}
