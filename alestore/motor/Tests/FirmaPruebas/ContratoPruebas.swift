import Crypto
import Foundation
import Testing
@testable import Firma

// Los casos de contrato/casos.json son los mismos que corre el motor de la tienda. Si los dos dejan de decidir igual, uno de los dos falla.

private let carpeta = Bundle.module.resourceURL!.appendingPathComponent("Contrato")
private let casos: [String: Firma.Valor] = {
    guard case .grupo(let x)? = try? JSONDecoder().decode(Firma.Valor.self, from: Data(contentsOf: carpeta.appendingPathComponent("casos.json"))) else { return [:] }
    return x
}()

private extension Firma.Valor
{
    subscript(_ k: String) -> Firma.Valor? { if case .grupo(let d) = self { return d[k] } else { return nil } }
    var elementos: [Firma.Valor] { if case .lista(let x) = self { return x } else { return [] } }
    var si: Bool { self == .booleano(true) }
}

private typealias Valor = Firma.Valor

private func cada(_ que: String, en raiz: [String: Firma.Valor] = casos) -> [Firma.Valor]
{
    let x = raiz[que]?.elementos ?? []
    #expect(!x.isEmpty, "no hay casos de \(que)")
    return x
}

@Test func elContratoEsElDeLaTienda() throws
{
    let bytes = try Data(contentsOf: carpeta.appendingPathComponent("firma.json"))
    #expect(Firma.Contrato.huella == SHA256.hash(data: bytes).hex, "Contrato.swift y firma.json no salieron juntos: correr «pnpm contrato» en la tienda")
    #expect(casos["contrato"] == .entero(Int64(Firma.Contrato.version)))
}

/// Los códigos del contrato que nombra el código de la app.
private func losQueUsaLaApp() throws -> Set<String>
{
    let raiz = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../../SideStore").standardizedFileURL
    var usa = Set<String>()
    for carpeta in ["Core/Firma", "Core/Operations", "Core/Storage", "Handlers", "Views/Firma"]
    {
        for archivo in try FileManager.default.subpathsOfDirectory(atPath: raiz.appendingPathComponent(carpeta).path) where archivo.hasSuffix(".swift") && archivo != "Contrato.swift"
        {
            let texto = try String(contentsOf: raiz.appendingPathComponent(carpeta).appendingPathComponent(archivo), encoding: .utf8)
            usa.formUnion(texto.matches(of: #/"((?:ENT|GROUP|PROFILE|ACCOUNT|CERT|IPA|DEVICE|VERIFY|SIGN|BACKUP)-[0-9]{3})"/#).map { String($0.1) })
        }
    }
    return usa
}

/// Un código que la app usa y la tabla no le da sale en pantalla con las palabras del panel de la tienda, o sin ninguna.
@Test func losCodigosQueUsaLaAppSonSuyos() throws
{
    let usa = try losQueUsaLaApp()
    #expect(usa.count > 20)
    for codigo in usa.sorted() { #expect(["aparato", "ambos"].contains(Firma.Contrato.errores[codigo]?.motor ?? "no está"), "\(codigo)") }
}

/// Y al revés: lo que la tabla dice que la app detecta, lo detecta. O lo dice su código, o es lo que significa un mensaje del iPhone, o lo arma Respaldo.Falla
/// con el número de su motivo.
@Test func laAppDiceTodosLosCodigosQueSonSuyos() throws
{
    let dice = try losQueUsaLaApp().union(Firma.Contrato.mensajesDeIOS.map(\.codigo)).union((1 ... 3).map { "BACKUP-00\($0)" })
    for (codigo, x) in Firma.Contrato.errores.sorted(by: { $0.key < $1.key }) where ["aparato", "ambos"].contains(x.motor) { #expect(dice.contains(codigo), "\(codigo): \(x.usuario)") }
}

@Test func queQuedaDeCadaPermiso()
{
    for c in cada("resolver")
    {
        let que = Comment(rawValue: c["que"]?.comoTexto ?? "")
        let r = Firma.resolver(c["clave"]!.comoTexto!, pide: c["pide"]!, da: c["da"], prefijo: "ABCDE12345")
        #expect(r.juicio.rawValue == c["espera"]?["juicio"]?.comoTexto, que)
        #expect(r.valor == c["espera"]?["valor"], que)
        #expect(r.perdidos == c["espera"]?["perdidos"]?.textos, que)
        #expect(r.marcados == c["espera"]?["marcados"]?.textos ?? [], que)
    }
    for c in cada("autoriza") { #expect(Firma.autoriza(c["firmado"]!, da: c["da"]) == c["espera"]!.si, "\(c)") }
    for c in cada("reservada") { #expect(Firma.reservada(c["clave"]!.comoTexto!) == c["espera"]!.si, "\(c)") }
}

@Test func losGruposYLosIdentificadores()
{
    for c in cada("renombres") { #expect(Firma.renombres(c["perdidos"]!.textos!, pedidos: c["pedidos"]!.textos!, da: c["da"], equipo: "ABCDE12345", origen: c["origen"]?.comoTexto ?? "").map { [$0.pedido, $0.autorizado] } == c["espera"]!.elementos.map { $0.textos! }, "\(c)") }
    for c in cada("cubre") { #expect(Firma.cubre(c["patron"]!.comoTexto!, c["id"]!.comoTexto!) == c["espera"]!.si, "\(c)") }
    for c in cada("es_de") { #expect(Firma.esDe(c["id"]!.comoTexto!, app: c["app"]!.comoTexto!) == c["espera"]!.si, "\(c)") }
}

/// Con qué permisos quedaría una app entera y qué se diría de ellos.
@Test func laComposicionEntera() throws
{
    for c in cada("componer")
    {
        let que = Comment(rawValue: c["que"]!.comoTexto!)
        guard case .grupo(var permisos)? = c["perfil"], case .grupo(let pide)? = c["pide"], case .grupo(let queda)? = c["espera"]?["queda"] else { Issue.record(que); continue }
        if permisos["application-identifier"] == nil { permisos["application-identifier"] = .texto("ABCDE12345.com.x.app") }
        let bytes = Data(try Valor.xml(["Entitlements": .grupo(permisos), "TeamIdentifier": .textos(["ABCDE12345"]), "ProvisionedDevices": .textos(["00008110-000A"]), "LocalProvision": .booleano(c["gratuita"]?.si == true)]).utf8)
        let r = Firma.componer(ruta: "", id: "com.x.app", pide: pide, perfil: try #require(Firma.Perfil(bytes)), origen: c["origen"]?.comoTexto ?? "")
        #expect(r.permisos.filter { pide[$0.key] != nil } == queda, que)
        #expect(Set(r.hallazgos.map { [$0.codigo, $0.clave] }) == Set(c["espera"]!["dice"]!.elementos.map { $0.textos! }), que)
    }
}

@Test func loQueDiceElIPhoneYLosPermisosEnDER()
{
    for c in cada("mensajes") { #expect(Firma.Contrato.deMensaje(c["texto"]!.comoTexto!)?.codigo == c["codigo"]?.comoTexto, "\(c)") }
    for c in cada("der")
    {
        let hex = Array(c["hex"]!.comoTexto!)
        let bytes = Data(stride(from: 0, to: hex.count, by: 2).map { UInt8(String(hex[$0 ... $0 + 1]), radix: 16)! })
        let r = Firma.permisos(der: bytes)
        let que = Comment(rawValue: c["que"]!.comoTexto!)
        #expect(r?.formato == c["formato"]?.comoTexto, que)
        #expect(r.map { Firma.Valor.grupo($0.permisos) } == c["permisos"], que)
    }
}

@Test func conQueNombreSeRegistraUnGrupo()
{
    guard case .grupo(let g)? = casos["nombre_de_grupo"] else { Issue.record("faltan los casos"); return }
    for c in cada("casos", en: g)
    {
        let r = Firma.nombreDeGrupo(c["pedido"]!.comoTexto!, equipo: "ABCDE12345", origen: c["origen"]?.comoTexto ?? "", instalados: c["instalados"]!.textos!, registrados: c["registrados"]!.textos!, renueva: c["renueva"]!.si, quiereOriginal: c["quiere_original"]!.si, propio: c["propio"]!.si, otros: c["otros"]?.textos ?? [])
        #expect(r == Firma.NombreDeGrupo(nombre: c["espera"]!["nombre"]!.comoTexto!, codigo: c["espera"]!["codigo"]?.comoTexto, intentaOriginal: c["espera"]!["intenta_original"]!.si), Comment(rawValue: c["que"]!.comoTexto!))
    }
}

/// Contesta los casos al azar que prepara `contrato/azar.py`, en la tienda, para compararlos con lo que contesta el otro motor.
@Test(.enabled(if: ProcessInfo.processInfo.environment["ALESTORE_AZAR"] != nil)) func casosAlAzar() throws
{
    let sitio = ProcessInfo.processInfo.environment["ALESTORE_AZAR"]!
    let entra = try JSONDecoder().decode([Firma.Valor].self, from: Data(contentsOf: URL(fileURLWithPath: sitio)))
    let sale = entra.map { c -> Firma.Valor in
        let (a, b) = (c["a"] ?? .texto(""), c["b"])
        let bytes = { Data(a.elementos.map { if case .entero(let n) = $0 { return UInt8(n) } else { return 0 } }) }
        switch c["f"]!.comoTexto!
        {
        case "resolver":
            let r = Firma.resolver(c["clave"]!.comoTexto!, pide: a, da: b, prefijo: "ABCDE12345")
            return .lista([.texto(r.juicio.rawValue), r.valor ?? .texto("nada"), .textos(r.perdidos)])
        case "autoriza": return .booleano(Firma.autoriza(a, da: b))
        case "renombres": return .lista(Firma.renombres(a.textos!, pedidos: c["pedidos"]!.textos!, da: b, equipo: "ABCDE12345", origen: c["origen"]!.comoTexto!).map { .textos([$0.pedido, $0.autorizado]) })
        case "cubre": return .booleano(Firma.cubre(b!.comoTexto!, a.comoTexto!))
        case "es_de": return .booleano(Firma.esDe(a.comoTexto!, app: b!.comoTexto!))
        case "reservada": return .booleano(Firma.reservada(a.comoTexto!))
        case "mensaje": return .texto(Firma.Contrato.deMensaje(a.comoTexto!)?.codigo ?? "nada")
        case "programa": return .lista([.texto(Firma.Programa.porQueNoSeFirma(bytes()) ?? "nada"), .booleano(Firma.Programa.esObjeto(bytes()))])
        default:
            let r = Firma.permisos(der: bytes())
            return r.map { .lista([.texto($0.formato), .grupo($0.permisos)]) } ?? .texto("nada")
        }
    }
    try JSONEncoder().encode(sale).write(to: URL(fileURLWithPath: sitio + ".app"))
}

/// Volver a firmar diez veces no puede cambiarle el grupo a la app: con cada nombre nuevo pierde lo que comparte con su widget.
@Test func volverAFirmarNoCambiaElGrupo()
{
    var nombre = "group.com.x"
    for _ in 0 ..< 10 { nombre = Firma.nombreDeGrupo(nombre, equipo: "ABCDE12345", instalados: [], registrados: [], renueva: false).nombre }
    #expect(nombre == "group.com.x.ABCDE12345")
}

/// Qué detiene, qué se puede esperar de una app y con qué palabra se resume su firma: lo mismo en los dos motores.
@Test func laClasificacionYElEstado()
{
    for c in cada("clasificar")
    {
        let hay = c["hallazgos"]!.elementos.map { x in Firma.Hallazgo(x.elementos[0].comoTexto!, parte: x.elementos[1].comoTexto!, clave: x.elementos[2].comoTexto!) }
        #expect(Firma.clasificar(hay).rawValue == c["espera"]!.comoTexto!, Comment(rawValue: c["que"]!.comoTexto!))
    }
    for c in cada("estado")
    {
        let bien: Bool? = if case .booleano(let x)? = c["bien"] { x } else { nil }
        #expect(Firma.resumen(bien: bien, rechazada: c["rechazada"]!.si, codigos: c["codigos"]!.textos!).rawValue == c["espera"]!.comoTexto!, Comment(rawValue: c["que"]!.comoTexto!))
    }
    for c in cada("marcador") { #expect(Firma.marcador(c["valor"]!.comoTexto!, grupo: c["grupo"]!.si) == c["espera"]!.si, "\(c)") }
    #expect(Firma.Clasificacion.allCases.map(\.rawValue) == Firma.Contrato.clasificaciones.map(\.id))
    #expect(Firma.Resumen.allCases.map(\.rawValue) == Firma.Contrato.estados.map(\.id))
}

/// ZIP pequeños, buenos y malos (los arma contrato/paquetes.py, en la tienda). A cada uno se le da el mismo código en la tienda y en la app.
@Test func losPaquetesBuenosYLosMalos() throws
{
    for c in cada("paquetes")
    {
        let t = try Taller(); defer { t.limpiar() }
        let (ipa, abierta) = (t.sitio.appendingPathComponent("a.ipa"), t.sitio.appendingPathComponent("a"))
        try #require(Data(base64Encoded: c["zip"]!.comoTexto!)).write(to: ipa)
        var sale: String?
        do
        {
            // lo mismo que hace `Firma.abrir`: primero el paquete sin abrirlo, y después cada lista que trae
            let suya = try Firma.Paquete.revisar(ipa).app
            // «-o»: en el disco de un Mac, dos nombres que solo cambian en las mayúsculas son el mismo, y preguntaría
            #expect(try Taller.corre(["unzip", "-qqo", ipa.path, "-d", abierta.path]).bien)
            try Firma.revisarListas(de: abierta.appendingPathComponent(suya))
            #expect(Firma.leer(abierta, suya + "/Info.plist").flatMap(Firma.Valor.diccionario(plist:))?["CFBundleIdentifier"] == .texto("com.x.app"))
        }
        catch let x as Firma.NoSePudo { sale = x.codigo }
        #expect(sale == c["ref"]?.comoTexto, Comment(rawValue: c["que"]!.comoTexto!))
    }
}

/// Una biblioteca que se llama como la app, o dos extensiones iguales: ningún iPhone la instala.
@Test func dosPiezasQueSeLlamanIgual()
{
    for c in cada("repetidos")
    {
        let piezas = c["piezas"]!.elementos.map { (ruta: $0.elementos[0].comoTexto!, id: $0.elementos[1].comoTexto!) }
        #expect(Firma.repetidos(piezas).map(\.ruta) == c["espera"]!.textos!, Comment(rawValue: c["que"]!.comoTexto!))
    }
}

/// Programas con una firma armada a mano (contrato/firmas.py), cada uno con una sola trampa. Los dos motores tienen que verla, y decir lo mismo de ella.
@Test func lasFirmasArmadasAMano() throws
{
    for c in cada("firmas")
    {
        let que = Comment(rawValue: c["que"]!.comoTexto!), espera = c["espera"]!
        let t = try Taller(); defer { t.limpiar() }
        guard case .entero(let mide)? = c["mide"] else { Issue.record(que); continue }
        var b = try #require(Data(base64Encoded: c["programa"]!.comoTexto!))
        b.append(Data(count: Int(mide) - b.count))
        try b.write(to: t.sitio.appendingPathComponent("App"))
        try Data(c["info"]!.comoTexto!.utf8).write(to: t.sitio.appendingPathComponent("Info.plist"))
        
        let p = try #require(Firma.fichas(de: t.sitio, comprobar: true).partes.first { $0.ruta == "App" }), f = try #require(p.firma, que)
        #expect(p.firmado && f.alterado == espera["alterado"]?.comoTexto && p.recursos == espera["recursos"]!.textos!, "\(c["que"]!.comoTexto!): \(f.alterado ?? "bien"), \(p.recursos)")
        // de una que ni se puede leer no se dice nada más
        if !f.cdhash.isEmpty { #expect(f.derIgual == espera["der_igual"]!.si && f.casillasRotas.isEmpty, que) }
    }
}
