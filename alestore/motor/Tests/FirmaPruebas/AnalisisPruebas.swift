import Foundation
import Testing
@testable import Firma

private func escribe(_ app: URL, _ ruta: String, _ x: Data) throws
{
    let u = app.appendingPathComponent(ruta)
    try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
    try x.write(to: u)
}

private func lista(_ x: [String: Any]) -> Data { try! PropertyListSerialization.data(fromPropertyList: x, format: .binary, options: 0) }

/// Lo que se sabe de una app antes de pedirle nada a Apple.
@Suite struct Analizar
{
    private let widget = "PlugIns/W.appex"
    
    /// Una app inventada con su widget, y lo que se le cambie.
    private func mira(iOS: String? = nil, _ app: ProgramaInventado = .init(clase: 2), info: [String: Any] = [:], _ cambia: (URL) throws -> Void = { _ in }) throws -> Firma.Analisis
    {
        let t = try Taller(); defer { t.limpiar() }
        let a = t.sitio.appendingPathComponent("App.app")
        try escribe(a, "Info.plist", lista(["CFBundleIdentifier": "com.prueba.app", "CFBundleExecutable": "A", "CFBundleDisplayName": "Prueba", "MinimumOSVersion": "15.0", "CFBundleSupportedPlatforms": ["iPhoneOS"]].merging(info) { $1 }))
        try escribe(a, "A", app.bytes)
        try extension_(a, widget)
        try cambia(a)
        return Firma.analizar(a, iOS: iOS)
    }
    
    private func extension_(_ a: URL, _ ruta: String, id: String = "com.prueba.app.widget", _ x: ProgramaInventado = .init(clase: 2)) throws
    {
        try escribe(a, ruta + "/Info.plist", lista(["CFBundleIdentifier": id, "CFBundleExecutable": "W", "CFBundleName": "Widget", "NSExtension": ["NSExtensionPointIdentifier": "com.apple.widgetkit-extension"]]))
        try escribe(a, ruta + "/W", x.bytes)
    }
    
    private func biblioteca(_ a: URL, _ nombre: String, _ x: ProgramaInventado = .init()) throws
    {
        try escribe(a, "Frameworks/\(nombre).framework/Info.plist", lista(["CFBundleIdentifier": "com.prueba.\(nombre)", "CFBundleExecutable": nombre]))
        try escribe(a, "Frameworks/\(nombre).framework/\(nombre)", x.bytes)
    }
    
    @Test func unaNormalNoTieneNadaQueDecir() throws
    {
        let a = try mira { try biblioteca($0, "F") }
        #expect(a.clasificacion == .compatible && a.hallazgos.isEmpty && a.impide == nil && a.sobrantes.isEmpty)
        #expect(a.partes.map(\.ruta) == ["", "Frameworks/F.framework", widget] && a.partes.map(\.tipo) == ["app", "biblioteca", "extension"] && a.partes.map(\.nombre) == ["Prueba", "F", "Widget"])
        #expect(a.partes[2].punto == "com.apple.widgetkit-extension" && a.partes[2].minimo == "15.0" && a.partes[2].programa?.delIphone?.plataformas == [2])
    }
    
    @Test func laQueNoAbreSeSabeAntes() throws
    {
        #expect(try mira(.init(clase: 2, cifrado: true)).impide?.codigo == "IPA-007")
        #expect(try mira(.init(clase: 2, plataforma: 7)).impide?.codigo == "IPA-011", "del simulador")
        #expect(try mira(.init(cpu: ProgramaInventado.x86, clase: 2)).impide?.codigo == "IPA-011", "sin arm64")
        #expect(try mira(info: ["CFBundleSupportedPlatforms": ["iPhoneSimulator"]]).impide?.codigo == "IPA-011")
        #expect(try mira(info: ["CFBundleIdentifier": "$(PRODUCT_BUNDLE_IDENTIFIER)"]).impide?.codigo == "IPA-013")
        #expect(try mira(info: ["CFBundleIdentifier": ""]).impide?.codigo == "IPA-001" && mira(info: ["CFBundleIdentifier": "com.prueba/app"]).impide?.codigo == "IPA-001")
        #expect(try mira { try FileManager.default.removeItem(at: $0.appendingPathComponent("A")) }.impide?.codigo == "IPA-001")
        #expect(try mira { try escribe($0, "A", Data(count: 5000)) }.impide?.codigo == "IPA-006")
        #expect(try mira { try escribe($0, "Info.plist", Data("nada".utf8)) }.impide?.codigo == "IPA-001")
        #expect(try mira { try biblioteca($0, "F", .init(cifrado: true)) }.impide?.codigo == "IPA-007", "una biblioteca no se puede quitar")
        // un programa viejo que no dice para qué es pasa: así son muchos
        #expect(try mira(.init(clase: 2, plataforma: nil)).hallazgos.isEmpty)
        #expect(try mira(.init(clase: 2, cifrado: true)).clasificacion == .incompatible)
    }
    
    @Test func elIOSQuePide() throws
    {
        #expect(try mira(iOS: "14.8").impide?.codigo == "IPA-003" && mira(iOS: "15.0").impide == nil && mira(iOS: "26.1").impide == nil && mira(info: ["MinimumOSVersion": "18.2"], { _ in }).impide == nil)
        #expect(Firma.esMenor("15", que: "15.1") && !Firma.esMenor("15.0.0", que: "15") && !Firma.esMenor("18.10", que: "18.9"))
        // el de una extensión se dice, y no impide nada: en un iPhone más viejo solo falta esa parte
        let a = try mira(iOS: "15.0") { try self.extension_($0, widget, .init(clase: 2, minimo: (18, 0))) }
        #expect(a.impide == nil && a.partes.first { $0.ruta == widget }?.minimo == "18.0")
        #expect(a.hallazgos.map(\.codigo) == ["IPA-017"] && a.hallazgos[0].parte == widget && a.hallazgos[0].detalle.contains("pide iOS 18.0 y este tiene iOS 15.0") && a.clasificacion == .compatible)
        #expect(try mira(iOS: "18.0") { try self.extension_($0, widget, .init(clase: 2, minimo: (18, 0))) }.hallazgos.isEmpty)
    }
    
    /// Una extensión que estorba se puede quitar, y el resto de la app sirve.
    @Test func unaParteQueSePuedeQuitar() throws
    {
        func casos(_ que: String, _ codigo: String, _ cambia: (URL) throws -> Void) throws
        {
            let a = try mira { try cambia($0) }
            #expect(a.impide == nil && a.clasificacion == .parcial, "\(que)")
            #expect(a.sobrantes.map(\.parte.ruta) == [widget] && a.sobrantes.first?.motivos.contains { $0.codigo == codigo } == true, "\(que): \(a.hallazgos.map(\.codigo))")
        }
        try casos("cifrada", "IPA-007") { try self.extension_($0, widget, .init(clase: 2, cifrado: true)) }
        try casos("del simulador", "IPA-011") { try self.extension_($0, widget, .init(clase: 2, plataforma: 7)) }
        try casos("ajena", "IPA-002") { try self.extension_($0, widget, id: "com.otra.widget") }
        try casos("igual que otra", "IPA-018") { try self.extension_($0, "PlugIns/V.appex") }
        try casos("con un hueco", "IPA-013") { try self.extension_($0, widget, id: "com.prueba.app.${NOMBRE}") }
        try casos("sin programa", "IPA-006") { try FileManager.default.removeItem(at: $0.appendingPathComponent(widget + "/W")) }
        try casos("sin lista", "IPA-006") { try escribe($0, widget + "/Info.plist", Data("nada".utf8)) }
        try casos("con una biblioteca suya dañada", "IPA-006") {
            try escribe($0, widget + "/Frameworks/X.framework/Info.plist", lista(["CFBundleIdentifier": "x", "CFBundleExecutable": "X"]))
        }
    }
    
    /// Una app de reloj no lleva código de iPhone, y no tiene por qué. Necesitaría un perfil suyo: se instala sin ella, igual que dice la tienda.
    @Test func otraAppDentro() throws
    {
        func reloj(_ a: URL, _ x: ProgramaInventado) throws
        {
            try escribe(a, "Watch/R.app/Info.plist", lista(["CFBundleIdentifier": "com.prueba.app.reloj", "CFBundleExecutable": "R", "CFBundleSupportedPlatforms": ["WatchOS"]]))
            try escribe(a, "Watch/R.app/R", x.bytes)
            try extension_(a, "Watch/R.app/PlugIns/C.appex", id: "com.prueba.app.reloj.c", x)
        }
        var a = try mira { try reloj($0, .init(cpu: (0x0200_000c, 1), clase: 2, plataforma: 4)) }
        #expect(a.hallazgos.map(\.codigo) == ["ENT-008"] && a.sobrantes.map(\.parte.ruta) == ["Watch/R.app"] && a.impide == nil && a.clasificacion == .parcial)
        a = try mira { try reloj($0, .init(cpu: (0x0200_000c, 1), clase: 2, plataforma: 4, cifrado: true)) }
        #expect(a.sobrantes.map(\.parte.ruta) == ["Watch/R.app"] && a.impide == nil)
        #expect(Firma.parteQuitable("Watch/R.app/PlugIns/C.appex/C") == "Watch/R.app" && Firma.parteQuitable("Frameworks/F.framework") == nil && Firma.parteQuitable("") == nil)
    }
    
    @Test func unaBibliotecaQueFalta() throws
    {
        let pide = { (x: [(String, Bool)]) in ProgramaInventado(clase: 2, bibliotecas: x.map { (ruta: $0.0, opcional: $0.1) }, rutas: ["@executable_path/Frameworks"]) }
        func faltan(_ x: [(String, Bool)], _ cambia: (URL) throws -> Void = { _ in }) throws -> [Firma.Hallazgo] { try mira(pide(x)) { try cambia($0) }.hallazgos.filter { $0.codigo == "IPA-012" } }
        
        #expect(try faltan([("@rpath/Falta.framework/Falta", false)]).map(\.parte) == [""])
        #expect(try faltan([("@rpath/Falta.framework/Falta", true)]).isEmpty, "sin una opcional abre igual")
        #expect(try faltan([("@rpath/F.framework/F", false), ("@executable_path/Frameworks/F.framework/F", false), ("@loader_path/Frameworks/F.framework/F", false)]) { try biblioteca($0, "F") }.isEmpty)
        #expect(try faltan([("/usr/lib/libSystem.B.dylib", false), ("/System/Library/Frameworks/UIKit.framework/UIKit", false)]).isEmpty, "las de iOS")
        #expect(try faltan([("@rpath/F.framework/F", false)]) { try biblioteca($0, "F", .init(plataforma: 7)) }.count == 1, "la del simulador no la carga")
        #expect(try faltan([("@rpath/libswiftCore.dylib", false)]).count == 1)
        #expect(try mira(.init(clase: 2, bibliotecas: [("@rpath/libswiftCore.dylib", false)], rutas: ["/usr/lib/swift"])).hallazgos.isEmpty, "las de Swift vienen con iOS")
        #expect(try mira(pide([("@rpath/Falta.framework/Falta", false)])).impide == nil, "se avisa, y no impide firmarla")
    }
    
    @Test func loQueExigeYLoQueTraeDentro() throws
    {
        #expect(try mira(info: ["UIRequiredDeviceCapabilities": ["arm64", "nfc", "arkit"]]).aparato == ["nfc", "arkit"])
        #expect(try mira(info: ["UIRequiredDeviceCapabilities": ["arm64": true, "nfc": true, "gps": false]]).hallazgos.map(\.codigo) == ["IPA-014"])
        #expect(try mira(info: ["UIRequiredDeviceCapabilities": ["arm64", "metal"]]).hallazgos.isEmpty, "eso lo tienen todos")
        let a = try mira { a in for x in ["ALTCertificate.p12", "ALTCertificate.der", "datos/B.mobiledevicepairing", "raiz.der"] { try escribe(a, x, Data("x".utf8)) } }
        #expect(a.llaves == ["ALTCertificate.der", "ALTCertificate.p12", "datos/B.mobiledevicepairing"] && a.clasificacion == .corregible && a.impide == nil)
    }
    
    /// Los permisos se leen sin el lector de CodeSignKit, y uno que se infla no se abre.
    @Test func losPermisosDeUnaCarpeta() throws
    {
        #expect(Firma.permisos(de: Taller.muestras.appendingPathComponent("capacidades"))["application-identifier"] != nil)
        #expect(Firma.permisos(de: Taller.muestras).isEmpty)
    }
}

/// Apps de verdad ya abiertas, si se dice dónde están los paquetes: ALESTORE_IPAS=carpeta. Lo que se dice de cada una se lee en la salida.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["ALESTORE_IPAS"] != nil)) struct AnalizarDeVerdad
{
    @Test func ningunaSeRechazaSinMotivo() throws
    {
        for x in PaquetesDeVerdad.todos
        {
            let t = try Taller(); defer { t.limpiar() }
            #expect(try Taller.corre(["unzip", "-q", x.path, "Payload/*", "-d", t.sitio.path]).bien)
            let payload = t.sitio.appendingPathComponent("Payload")
            let app = payload.appendingPathComponent(try FileManager.default.contentsOfDirectory(atPath: payload.path).first { $0.hasSuffix(".app") }!), ini = Date()
            let a = Firma.analizar(app)
            print("\(x.lastPathComponent): \(a.clasificacion.rawValue), \(a.partes.count) partes, \(String(format: "%.3f", Date().timeIntervalSince(ini))) s, \(a.hallazgos.map { "\($0.codigo) \($0.detalle)" })")
            #expect(a.impide == nil || x.lastPathComponent.contains("tvos"), "\(x.lastPathComponent)")
        }
    }
}
