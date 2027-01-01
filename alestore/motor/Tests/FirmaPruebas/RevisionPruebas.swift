import CodeSignKit
import Foundation
import Testing
@testable import Firma

private let widget = "PlugIns/W.appex"

private func escribe(_ app: URL, _ ruta: String, _ x: Data) throws
{
    let u = app.appendingPathComponent(ruta)
    try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
    try x.write(to: u)
}

private func lista(_ x: [String: Any]) -> Data { try! PropertyListSerialization.data(fromPropertyList: x, format: .xml, options: 0) }

/// La app y el widget de muestra, sin nada que pedir, con lo que se les añada antes de firmar.
private func encargo(_ t: Taller, _ mas: (URL) throws -> Void = { _ in }) throws -> Firma.Encargo
{
    let original = try t.app("capacidades", "original.app")
    try mas(original)
    let copia = t.sitio.appendingPathComponent("A.app")
    try FileManager.default.copyItem(at: original, to: copia)
    return Firma.Encargo(carpeta: copia, original: original, p12: Taller.buena.p12, perfiles: ["": try t.perfil("com.prueba.app"), widget: try t.perfil("com.prueba.app.widget")], pedidos: ["": [:], widget: [:]])
}

private func ponBiblioteca(_ app: URL, _ nombre: String, _ programa: Data?) throws
{
    try escribe(app, "Frameworks/\(nombre).framework/Info.plist", lista(["CFBundleIdentifier": "com.prueba.\(nombre)", "CFBundleExecutable": nombre]))
    if let programa { try escribe(app, "Frameworks/\(nombre).framework/\(nombre)", programa) }
}

/// Lo que un programa dice de sí mismo, y el que está dañado.
@Suite struct LeerProgramas
{
    @Test func loQueDiceSuCabecera() throws
    {
        var x = ProgramaInventado(clase: 2, minimo: (16, 4), cifrado: true, bibliotecas: [("@rpath/A.framework/A", false), ("@rpath/B.framework/B", true)], rutas: ["@executable_path/Frameworks"])
        var c = try #require(Firma.Programa(x.bytes, comprobar: false)?.delIphone)
        #expect(c.cpu == "arm64" && c.plataformas == [2] && c.minimo == "16.4" && c.cifrado)
        #expect(c.bibliotecas == [.init(ruta: "@rpath/A.framework/A", opcional: false), .init(ruta: "@rpath/B.framework/B", opcional: true)] && c.rutas == ["@executable_path/Frameworks"])
        #expect(Firma.Programa.porQueNoSeFirma(x.bytes) == nil)
        
        (x.cpu, x.cifrado) = (ProgramaInventado.x86, false)
        #expect(Firma.Programa(x.bytes, comprobar: false)?.delIphone == nil)
        // de varias, cuenta la del iPhone: la otra puede ser la del simulador
        let dos = ProgramaInventado.juntos([ProgramaInventado(cpu: ProgramaInventado.x86, plataforma: 7), ProgramaInventado()])
        c = try #require(Firma.Programa(dos, comprobar: false)?.delIphone)
        #expect(c.plataformas == [2] && Firma.Programa(dos, comprobar: false)?.arquitecturas == ["arm64", "x86_64"])
        // saber qué es no cuesta leerlo entero
        #expect(Firma.Programa(dos, comprobar: false, resumir: false)?.contenido == "")
    }
    
    @Test func unaTablaDeArquitecturasImposible()
    {
        let dos = [ProgramaInventado(), ProgramaInventado(cpu: ProgramaInventado.x86)]
        #expect(Firma.Programa.porQueNoSeFirma(ProgramaInventado.juntos(dos)) == nil)
        // con 255 el firmador divide entre cero, y se cae la app entera
        for n in [16, 63, 64, 255] { #expect(Firma.Programa.porQueNoSeFirma(ProgramaInventado.juntos(dos, alineado: n)) != nil, "\(n)") }
        // las dos en los mismos bytes
        var b = ProgramaInventado.juntos(dos)
        b.replaceSubrange(36 ..< 40, with: b[16 ..< 20])
        #expect(Firma.Programa.porQueNoSeFirma(b) != nil)
    }
    
    @Test func loQueSoloSeParece()
    {
        let java = Data([0xca, 0xfe, 0xba, 0xbe, 0, 0, 0, 52]) + Data(count: 100), compilar = Data([0xca, 0xfe, 0xba, 0xbe, 0, 0, 0, 1]) + Data([1, 0, 0, 12, 0, 0, 0, 0, 0, 0, 0, 28, 0, 0, 0, 16, 0, 0, 0, 2]) + Data("!<arch>\nxxxxxxxx".utf8)
        #expect(!Firma.Programa.pareceUno(java) && Firma.Programa.pareceUno(compilar) && Firma.Programa.esParaCompilar(compilar))
        #expect(!Firma.Programa.pareceUno(Data("hola".utf8)) && !Firma.Programa.pareceUno(Data()) && !Firma.Programa.pareceUno(Data([0xca, 0xfe, 0xba, 0xbe])))
        // uno de varias arquitecturas cortado es un programa dañado, no uno de Java
        let cortado = Data(ProgramaInventado.juntos([ProgramaInventado()]).prefix(100))
        #expect(Firma.Programa.pareceUno(cortado) && !Firma.Programa.esParaCompilar(cortado) && Firma.Programa(cortado, comprobar: false) == nil)
    }
    
    /// Un programa sin su final, o con una firma que apunta a la cabecera, haría que el firmador escribiera donde no hay nada.
    @Test func unaFirmaDentroDeLaCabecera()
    {
        var b = ProgramaInventado().bytes
        // se cambia la orden de la versión, de 24 bytes, por una de firma que apunta al principio
        let sitio = b.range(of: Data([0x32, 0, 0, 0, 24, 0, 0, 0]))!.lowerBound
        b.replaceSubrange(sitio ..< sitio + 16, with: Data([0x1d, 0, 0, 0, 24, 0, 0, 0, 10, 0, 0, 0, 4, 0, 0, 0]))
        #expect(Firma.Programa.porQueNoSeFirma(b) != nil)
        // y lo mismo sin decir cuál es su último trozo
        b.replaceSubrange(b.range(of: Data("__LINKEDIT".utf8))!, with: Data("__OTRACOSA".utf8))
        #expect(Firma.Programa.porQueNoSeFirma(b) != nil)
    }
    
    /// Con la cabecera estropeada, uno de varias arquitecturas se firma o se rechaza, pero no puede tumbar AleStore.
    @Test func unaCabeceraEstropeadaNoTumbaLaApp() throws
    {
        let t = try Taller(); defer { t.limpiar() }
        let e = try encargo(t) { try escribe($0, "varias.dylib", ProgramaInventado.juntos([ProgramaInventado(), ProgramaInventado(cpu: ProgramaInventado.x86)])) }
        let sitio = e.carpeta.appendingPathComponent("varias.dylib"), bueno = try Data(contentsOf: sitio)
        var (firmadas, rechazadas) = (0, 0)
        for i in Array(0 ..< 48) + Array(0x4000 ..< 0x4000 + 32)
        {
            for x in [UInt8(0x01), 0x10, 0x80, 0xff]
            {
                var d = bueno
                d[i] ^= x
                try d.write(to: sitio)
                do { try Firma.sellar(e.carpeta, p12: e.p12, permisos: [:]); firmadas += 1 } catch { rechazadas += 1 }
                _ = Firma.fichas(de: e.carpeta, comprobar: true)
            }
        }
        #expect(firmadas > 0 && rechazadas > 0)
    }
}

/// Un paquete al que le falta su programa, o que lo trae dañado.
@Suite struct PartesDanadas
{
    @Test func seDicenAntesDeTocarNada() throws
    {
        let cero = Data(count: 4) + ProgramaInventado().bytes.dropFirst(4), tabla = ProgramaInventado.juntos([ProgramaInventado()]).prefix(0x4100)
        for (que, programa) in [("la marca a cero", cero), ("la tabla rota", Data(tabla)), ("vacío", Data()), ("cortado", Data(ProgramaInventado().bytes.prefix(60)))] as [(String, Data)]
        {
            for sitio in ["Frameworks/F.framework/F", widget + "/W"]
            {
                let t = try Taller(); defer { t.limpiar() }
                let e = try encargo(t) { if sitio.hasPrefix("Fr") { try ponBiblioteca($0, "F", programa) } else { try escribe($0, sitio, programa) } }
                let antes = Firma.huella(carpeta: e.carpeta)
                #expect(Firma.danada(e.carpeta)?.codigo == "IPA-006", "\(sitio): \(que)")
                #expect(throws: Firma.NoSePudo.self) { try Firma.sellar(e.carpeta, p12: e.p12, permisos: [:]) }
                #expect(Firma.huella(carpeta: e.carpeta) == antes, "se queda como estaba")
            }
        }
    }
    
    @Test func sinSuPrograma() throws
    {
        let t = try Taller(); defer { t.limpiar() }
        let e = try encargo(t)
        try FileManager.default.removeItem(at: e.carpeta.appendingPathComponent(widget + "/W"))
        #expect(Firma.danada(e.carpeta)?.codigo == "IPA-006" && Firma.danada(e.carpeta)?.detalle.contains(widget + "/W") == true)
        
        try FileManager.default.copyItem(at: e.original!.appendingPathComponent(widget + "/W"), to: e.carpeta.appendingPathComponent(widget + "/W"))
        #expect(Firma.danada(e.carpeta) == nil)
        try ponBiblioteca(e.carpeta, "F", nil)
        #expect(Firma.danada(e.carpeta)?.codigo == "IPA-006")
        // la que solo trae recursos no promete ningún programa, y un .bundle lo promete muchas veces sin traerlo
        try escribe(e.carpeta, "Frameworks/F.framework/Info.plist", lista(["CFBundleIdentifier": "com.prueba.F"]))
        try escribe(e.carpeta, "R.bundle/Info.plist", lista(["CFBundleIdentifier": "com.prueba.R", "CFBundleExecutable": "R"]))
        #expect(Firma.danada(e.carpeta) == nil)
        try FileManager.default.removeItem(at: e.carpeta.appendingPathComponent("App"))
        #expect(Firma.danada(e.carpeta)?.codigo == "IPA-001", "sin el de la app no hay app")
    }
    
    /// Si algo así llegara a firmarse, la revisión lo ve: antes la parte ni salía en la lista.
    @Test func laRevisionLasVe() throws
    {
        let t = try Taller(); defer { t.limpiar() }
        let e = try encargo(t) { try ponBiblioteca($0, "F", ProgramaInventado().bytes) }
        #expect(try Firma.firmar(e).bien)
        for ruta in ["Frameworks/F.framework/F", widget + "/W"]
        {
            let sitio = e.carpeta.appendingPathComponent(ruta), bueno = try Data(contentsOf: sitio)
            for malo in [Data?.none, Data(count: 100)]
            {
                try FileManager.default.removeItem(at: sitio)
                try malo?.write(to: sitio)
                let r = Firma.revisar(Firma.fichas(de: e.carpeta, comprobar: true))
                #expect(!r.bien && r.partes.first { $0.ruta == ruta }?.estado == "falla", "\(ruta)")
                #expect(r.hallazgos.contains { $0.codigo == "VERIFY-004" && $0.parte == ruta })
                try? FileManager.default.removeItem(at: sitio)
                try bueno.write(to: sitio)
            }
        }
        #expect(Firma.revisar(Firma.fichas(de: e.carpeta, comprobar: true)).bien)
    }
}

/// La lista de recursos y lo que queda de otras firmas.
@Suite struct Recursos
{
    /// Se escribe aquí para no repetir trabajo, pero tiene que decir lo mismo que la de CodeSignKit.
    @Test func laListaEsLaDeSiempre() throws
    {
        let t = try Taller(); defer { t.limpiar() }
        let app = try t.app("capacidades")
        for x in ["es.lproj/Localizable.strings", "es.lproj/locversion.plist", "Base.lproj/Main.storyboardc/Info.plist", "Base.lproj/locversion.plist", "a/b/fr.lproj/x", ".DS_Store", "a/.DS_Store", "PkgInfo", "a/PkgInfo", "a/Info.plist",
                  "version.plist", "x.dSYM/y", "embedded.provisionprofile", ".oculto", "R & D <1>.txt", "Cámara.png", "raro.lproj", "lproj/x", "con espacios/y", "vacio/.guarda"]
        {
            try escribe(app, x, Data(x.utf8))
        }
        let suya = try CodeResourcesBuilder(bundleURL: app, executableName: "App").build(), rutas = Firma.archivos(de: app).filter { $0 != "App" }
        var resumenes = Firma.Resumenes(app)
        let mia = try Firma.listaDeRecursos(Array(zip(rutas, resumenes.de(rutas))))
        let leer = { (d: Data) in try PropertyListSerialization.propertyList(from: d, format: nil) as! NSDictionary }
        #expect(try leer(mia) == leer(suya))
        #expect(Firma.sellados(mia)?.count == (try leer(suya)["files2"] as? NSDictionary)?.count)
    }
    
    @Test func losRestosDeOtraFirmaNoSonUnCambio() throws
    {
        let t = try Taller(); defer { t.limpiar() }
        let restos = ["CodeResources", "_MASReceipt/receipt", widget + "/CodeResources", widget + "/_MASReceipt/receipt", "_CodeSignature/CodeResources", "_CodeSignature/otro"]
        let e = try encargo(t) { a in for x in restos { try escribe(a, x, Data("viejo".utf8)) } }
        let r = try Firma.firmar(e)
        #expect(r.bien && r.archivos?.inesperados.isEmpty == true, "\(r.hallazgos)")
        #expect(Firma.archivos(de: e.carpeta).filter { $0.hasSuffix("CodeResources") || $0.contains("_MASReceipt") || $0.contains("otro") } == [widget + "/_CodeSignature/CodeResources", "_CodeSignature/CodeResources"])
        // con ese nombre en otra carpeta es un archivo de la app, y ahí sigue
        let otro = try Taller(); defer { otro.limpiar() }
        let f = try encargo(otro) { try escribe($0, "datos/CodeResources", Data("suyo".utf8)) }
        #expect(try Firma.firmar(f).bien && Firma.archivos(de: f.carpeta).contains("datos/CodeResources"))
        // y cualquier otro que falte sigue siendo un cambio
        try FileManager.default.removeItem(at: f.carpeta.appendingPathComponent("datos/CodeResources"))
        #expect(Firma.comprobar(f).archivos?.inesperados.map(\.ruta) == ["datos/CodeResources"])
    }
    
    @Test func lasPartesDeUnaRuta()
    {
        #expect("a/b.c/d.e.f".carpeta == "a/b.c" && "a/b.c/d.e.f".nombre == "d.e.f" && "a/b.c/d.e.f".tipo == "f" && "a/b.c/d.e.f".sinTipo == "d.e")
        #expect("A".carpeta == "" && "A".nombre == "A" && "A".tipo == "" && "A".sinTipo == "A" && "".nombre == "" && "".carpeta == "")
        #expect(".oculto".tipo == "" && ".oculto".sinTipo == ".oculto" && "a.b/c".tipo == "" && "W.appex".tipo == "appex" && "a.".tipo == "")
        // una tilde suelta detrás de la barra no la esconde
        #expect("a/\u{301}b".carpeta == "a" && "a/\u{301}b".nombre == "\u{301}b")
    }
    
    @Test func loDeDentroDeUnaCarpeta()
    {
        let x = Firma.enOrden(["a", "a/b", "a/c/d", "a.b/c", "ab", "a/\u{301}x", "b/a"])
        #expect(Firma.dentro(de: "a", x) == Firma.enOrden(["b", "c/d", "\u{301}x"]) && Firma.dentro(de: "", x) == x && Firma.dentro(de: "z", x) == [])
    }
}

/// La huella con que se guarda una app.
@Suite struct Huellas
{
    @Test func dosDelMismoTamanoNoSeConfunden() throws
    {
        let t = try Taller(); defer { t.limpiar() }
        let a = try t.app("capacidades", "a.app"), b = try t.app("capacidades", "b.app")
        #expect(Firma.huella(carpeta: a) != nil && Firma.huella(carpeta: a) == Firma.huella(carpeta: b))
        var d = try Data(contentsOf: b.appendingPathComponent("App"))
        d[9000] ^= 1
        try escribe(b, "App", d)
        #expect(Firma.huella(carpeta: a) != Firma.huella(carpeta: b))
        // un oculto también cuenta, y el que se diga que no, no
        let c = try t.app("capacidades", "c.app")
        try escribe(c, ".oculto", Data("x".utf8))
        #expect(Firma.huella(carpeta: a) != Firma.huella(carpeta: c) && Firma.huella(carpeta: a) == Firma.huella(carpeta: c, menos: [".oculto"]))
        // ni el nombre de uno pegado al siguiente
        let (x, y) = (t.sitio.appendingPathComponent("x"), t.sitio.appendingPathComponent("y"))
        try escribe(x, "ab", Data()); try escribe(y, "a", Data())
        #expect(Firma.huella(carpeta: x) != Firma.huella(carpeta: y))
    }
}

/// Listas de propiedades que se inflan o se hunden al abrirlas.
@Suite struct ListasPeligrosas
{
    private func binaria(_ objetos: [[UInt8]], raiz: UInt8) -> Data
    {
        var (d, sitios): (Data, [UInt8]) = (Data("bplist00".utf8), [])
        for x in objetos { sitios.append(UInt8(d.count)); d += x }
        let tabla = UInt8(d.count)
        d += sitios
        return d + Data(count: 6) + [1, 1] + Data(count: 7) + [UInt8(objetos.count)] + Data(count: 7) + [raiz] + Data(count: 7) + [tabla]
    }
    
    @Test func unaQueSeInflaNoSeAbre()
    {
        // diez listas, cada una con diez veces la de antes: diez mil millones de unos
        let bomba = binaria([[0x10, 1]] + (0 ..< 10).map { n in [0xaa] + Array(repeating: UInt8(n), count: 10) } + [[0x51, 0x61], [0xd1, 11, 10]], raiz: 12)
        #expect(!Firma.Valor.sana(bomba) && Firma.Valor.diccionario(plist: bomba) == nil)
        // la misma repetida pocas veces no es ninguna bomba
        let buena = binaria([[0x10, 1], [0xa3, 0, 0, 0], [0x51, 0x61], [0xd1, 2, 1]], raiz: 3)
        #expect(Firma.Valor.diccionario(plist: buena) == ["a": .lista([.entero(1), .entero(1), .entero(1)])])
        // una lista que se contiene a sí misma no se acaba nunca
        #expect(!Firma.Valor.sana(binaria([[0xa1, 0], [0x51, 0x61], [0xd1, 1, 0]], raiz: 2)))
        // y números que se salen
        for i in buena.indices { for x in [UInt8(0x80), 0xff] { var b = buena; b[i] ^= x; _ = Firma.Valor.diccionario(plist: b) } }
    }
    
    @Test func unaMuyHondaNoSeAbre()
    {
        let honda = { (n: Int) in Data(("<?xml version=\"1.0\"?><plist version=\"1.0\"><dict><key>a</key>" + String(repeating: "<array>", count: n) + String(repeating: "</array>", count: n) + "</dict></plist>").utf8) }
        #expect(Firma.Valor.diccionario(plist: honda(50)) != nil && Firma.Valor.diccionario(plist: honda(100_000)) == nil)
        #expect(!Firma.Valor.sana(Data((String(repeating: "(", count: 100_000)).utf8)))
        #expect(Firma.Valor.sana(Data(("<plist><dict>" + String(repeating: "<key>a</key><array/><dict/>", count: 5000) + "</dict></plist>").utf8)))
        #expect(Firma.Valor.diccionario(plist: Data()) == nil)
    }
}

/// El certificado y el perfil con que se firmó.
@Suite struct Credenciales
{
    private func conPerfil(_ cambia: (Taller) throws -> Firma.Perfil) throws -> (codigo: String?, bien: Bool)
    {
        let t = try Taller(); defer { t.limpiar() }
        let e = try encargo(t)
        #expect(try Firma.firmar(e).bien)
        try escribe(e.carpeta, "embedded.mobileprovision", try cambia(t).bytes)
        let suyos = { (id: String) in ["application-identifier": Firma.Valor.texto("ABCDE12345." + id), "com.apple.developer.team-identifier": .texto("ABCDE12345")] }
        try Firma.sellar(e.carpeta, p12: e.p12, permisos: ["": suyos("com.prueba.app"), widget: suyos("com.prueba.app.widget")])
        let r = Firma.revisar(Firma.fichas(de: e.carpeta, comprobar: true))
        return (r.hallazgos.first { $0.parte == "App" }?.codigo, r.bien)
    }
    
    /// El que Apple da para mandar avisos también trae su llave y su equipo, y con él saldría una firma que ningún iPhone acepta.
    @Test func unCertificadoQueNoEsParaFirmar() throws
    {
        func porQue(_ usos: String) throws -> String? { Firma.Certificado(der: try Taller.Llave.nueva("ABCDE12345", usos: usos).der)?.noFirma }
        #expect(try porQue("critical,codeSigning") == nil && porQue("clientAuth,codeSigning") == nil && porQue("anyExtendedKeyUsage") == nil)
        #expect(try porQue("serverAuth,clientAuth")?.contains("servidor") == true)
        let curva = try Taller.corre(["openssl", "req", "-x509", "-newkey", "ec", "-pkeyopt", "ec_paramgen_curve:prime256v1", "-nodes", "-keyout", "/dev/null", "-outform", "DER", "-subj", "/CN=x/OU=ABCDE12345", "-days", "2"]).salida
        #expect(Firma.Certificado(der: curva)?.noFirma?.contains("RSA") == true)
        
        let t = try Taller(); defer { t.limpiar() }
        let avisos = try Taller.Llave.nueva("ABCDE12345", usos: "clientAuth"), app = try t.app("capacidades")
        #expect { try Firma.sellar(app, p12: avisos.p12, permisos: [:]) } throws: { ($0 as? Firma.NoSePudo)?.codigo == "CERT-006" }
    }
    
    /// Con una cuenta de pago el certificado puede vencer antes que el perfil, y la app deja de abrir ese día.
    @Test func venceConLoPrimeroQueSeAcabe()
    {
        let (hoy, luego) = (Date(), Date(timeIntervalSinceNow: 86400))
        #expect(Firma.vence([luego, hoy], certificado: nil) == hoy && Firma.vence([luego], certificado: hoy) == hoy && Firma.vence([hoy], certificado: luego) == hoy && Firma.vence([nil], certificado: nil) == nil)
    }
    
    @Test func sinSitioSeDiceAntesDeCopiar() throws
    {
        try Firma.Paquete.exigirSitio(100, libre: 200)
        #expect { try Firma.Paquete.exigirSitio(100, libre: 199) } throws: { ($0 as? Firma.NoSePudo)?.codigo == "SIGN-002" }
        let t = try Taller(); defer { t.limpiar() }
        let app = try t.app("capacidades"), antes = Firma.Paquete.mide(app)
        try escribe(app, "Datos/uno.bin", Data(count: 1000))
        let ahora = Firma.Paquete.mide(app)
        #expect(ahora.bytes == antes.bytes + 1000 && ahora.entradas == antes.entradas + 2)
    }
    
    /// Un perfil con lo que se le ponga encima, firmado de verdad.
    static func perfil(_ t: Taller, _ mas: [String: Any], llave: Taller.Llave = Taller.buena) throws -> Firma.Perfil
    {
        var d = try PropertyListSerialization.propertyList(from: t.perfil("com.prueba.app").contenido, format: nil) as! [String: Any]
        d.merge(mas) { $1 }
        let cms = try Taller.corre(["openssl", "cms", "-sign", "-binary", "-nodetach", "-outform", "DER", "-signer", llave.cert.path, "-inkey", llave.clave.path], entrada: lista(d))
        return Firma.Perfil(cms.salida)!
    }
    
    @Test func unPerfilQueNoVale() throws
    {
        #expect(try conPerfil { try $0.perfil("com.prueba.app") }.bien)
        #expect(try conPerfil { try Self.perfil($0, ["ProvisionsAllDevices": true]) }.codigo == "PROFILE-004", "de empresa")
        #expect(try conPerfil { try Self.perfil($0, ["ExpirationDate": Date(timeIntervalSinceNow: -60)]) }.codigo == "PROFILE-003", "vencido")
        #expect(try conPerfil { t in
            var b = try t.perfil("com.prueba.app").bytes
            b[b.range(of: Data("<string>Prueba</string>".utf8))!.lowerBound + 8] = UInt8(ascii: "X")
            return try #require(Firma.Perfil(b))
        }.codigo == "PROFILE-005", "con un byte cambiado")
        #expect(try conPerfil { t in try #require(Firma.Perfil(t.perfil("com.prueba.app").contenido)) }.codigo == "PROFILE-005", "sin el mensaje que lo envuelve")
        // otra lista delante de la que se firmó: la que se lee es la primera
        #expect(try conPerfil { t in try #require(Firma.Perfil(t.perfil("com.prueba.app").contenido + t.perfil("com.otra").bytes)) }.codigo == "PROFILE-005")
    }
    
    @Test func elMensajeDeUnPerfilSeLeeEntero() throws
    {
        let t = try Taller(); defer { t.limpiar() }
        // con SHA-256 y con SHA-1, que es con el que firma Apple los suyos
        for con in ["sha256", "sha1"]
        {
            let cms = try Taller.corre(["openssl", "cms", "-sign", "-binary", "-nodetach", "-md", con, "-outform", "DER", "-signer", Taller.buena.cert.path, "-inkey", Taller.buena.clave.path], entrada: t.perfil("com.prueba.app").contenido)
            #expect(cms.bien && Firma.Perfil(cms.salida)?.alterado == nil && Firma.Perfil(cms.salida) != nil, "\(con)")
        }
        // un byte cambiado en lo que dice se nota esté donde esté; en lo de alrededor, al menos no tumba nada
        let bueno = try t.perfil("com.prueba.app").bytes, dice = bueno.range(of: Data("<?xml".utf8))!.lowerBound ..< bueno.range(of: Data("</plist>".utf8))!.upperBound
        for i in stride(from: 0, to: bueno.count, by: 23)
        {
            var b = bueno
            b[i] ^= 0x01
            let x = Firma.Perfil(b)
            #expect(!dice.contains(i) || x == nil || x?.alterado != nil, "\(i)")
        }
    }
    
    @Test func unCertificadoVencido() throws
    {
        let t = try Taller(); defer { t.limpiar() }
        let vencida = try Taller.Llave.nueva("ABCDE12345", vencida: true)
        var e = try encargo(t)
        let antes = Firma.huella(carpeta: e.carpeta)
        e.p12 = vencida.p12
        #expect { try Firma.sellar(e.carpeta, p12: e.p12, permisos: [:]) } throws: { ($0 as? Firma.NoSePudo)?.codigo == "CERT-001" }
        #expect(Firma.huella(carpeta: e.carpeta) == antes)
        
        // y en una que ya estaba firmada con él: cuenta como falla, y se dice una vez
        e.p12 = Taller.buena.p12
        #expect(try Firma.firmar(e).bien)
        var f = Firma.fichas(de: e.carpeta, comprobar: true)
        for i in f.partes.indices { f.partes[i].certificado?.vencido = true }
        let r = Firma.revisar(f)
        #expect(!r.bien && r.hallazgos.map(\.codigo) == ["CERT-001"] && r.partes.allSatisfy { $0.estado == "falla" })
    }
}

/// Lo que no se miró no se da por bueno, y quien espera sabe que la revisión avanza.
@Suite struct CuantoSeRevisa
{
    @Test func siAlgoQuedaSinMirarSeDice() throws
    {
        let t = try Taller(); defer { t.limpiar() }
        let e = try encargo(t) { a in for i in 0 ..< 5 { try escribe(a, "l\(i).dylib", ProgramaInventado().bytes) } }
        #expect(try Firma.firmar(e).bien)
        let todo = Firma.revisar(Firma.fichas(de: e.carpeta, comprobar: true))
        #expect(todo.bien && todo.partes.count == 7 && todo.hallazgos.isEmpty)
        
        let f = Firma.fichas(de: e.carpeta, comprobar: true, tope: 4), r = Firma.revisar(f)
        #expect(f.partes.count == 4 && f.sinMirar == ["l2.dylib", "l3.dylib", "l4.dylib"])
        #expect(r.hallazgos.map(\.codigo) == ["VERIFY-008"] && r.hallazgos[0].detalle.contains("4 programas de 7"))
        #expect(Firma.resumen(bien: r.bien, rechazada: false, codigos: r.hallazgos.map(\.codigo)) == .pendiente)
    }
    
    /// Más de los 400 que se miraban antes, y el último de todos sin firma.
    @Test func laUltimaDeCuatrocientasCincuenta() throws
    {
        let t = try Taller(); defer { t.limpiar() }
        let e = try encargo(t) { a in for i in 0 ..< 450 { try escribe(a, "l/\(1000 + i).dylib", ProgramaInventado().bytes) } }
        #expect(try Firma.firmar(e).bien)
        try escribe(e.carpeta, "l/1449.dylib", ProgramaInventado().bytes)
        let r = Firma.revisar(Firma.fichas(de: e.carpeta, comprobar: true))
        #expect(!r.bien && r.partes.count == 452 && r.partes.first { $0.ruta == "l/1449.dylib" }?.estado == "falla")
    }
    
    @Test func elAvanceSeMueveYNoRetrocede() throws
    {
        let t = try Taller(); defer { t.limpiar() }
        let e = try encargo(t) { a in for i in 0 ..< 700 { try escribe(a, "r/\(i).txt", Data("\(i)".utf8)) } }
        for mide in [{ (a: (Double) -> Void) in _ = Firma.fichas(de: e.carpeta, comprobar: true, avance: a) }, { a in _ = Firma.archivos(antes: e.original!, despues: e.carpeta, avance: a) }]
        {
            var pasos: [Double] = []
            mide { pasos.append($0) }
            #expect(pasos.count > 1 && pasos == pasos.sorted() && pasos.last! <= 1.0001 && pasos.last! > 0.99, "\(pasos)")
        }
    }
}

/// Perfiles de verdad, si se dice dónde están: ALESTORE_PERFILES=carpeta. El lector no puede dar por malo uno que Apple firmó.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["ALESTORE_PERFILES"] != nil)) struct PerfilesDeVerdad
{
    @Test func ningunoEstaAlterado() throws
    {
        let d = URL(fileURLWithPath: ProcessInfo.processInfo.environment["ALESTORE_PERFILES"]!), todos = Firma.archivos(de: d).filter { $0.hasSuffix(".mobileprovision") }
        #expect(!todos.isEmpty)
        for x in todos
        {
            let p = try #require(Firma.Perfil(Data(contentsOf: d.appendingPathComponent(x))))
            #expect(p.alterado == nil, "\(x)")
            print("\(x): \(p.tipo), \(p.alterado ?? "tal como lo firmó Apple")")
        }
    }
}
