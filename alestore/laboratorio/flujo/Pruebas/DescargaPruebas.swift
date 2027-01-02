import Foundation
import Testing
@testable import SideSign
@testable import SideStore

/// Un servidor en esta máquina que también sabe portarse mal. Apunta lo que se le pide.
private final class Servidor
{
    private static let guion = """
    import http.server, sys
    class S(http.server.SimpleHTTPRequestHandler):
        def do_GET(self):
            open('pedidos.txt', 'a').write(self.path + '\\n')
            que = self.path.split('/')
            if que[1] == 'estado':
                self.send_response(int(que[2])); self.end_headers(); self.wfile.write(b'<html>no</html>')
            elif que[1] in ('corta', 'enorme'):
                mide = 5 << 30 if que[1] == 'enorme' else 1 << 20
                self.send_response(200); self.send_header('Content-Length', str(mide)); self.end_headers(); self.wfile.write(b'PK' * 2000)
            else: super().do_GET()
        def log_message(self, *x): pass
    s = http.server.ThreadingHTTPServer(('127.0.0.1', 0), S)
    print(s.server_port, flush=True)
    s.serve_forever()
    """
    private let proceso = Process()
    let sitio = Mundo.raiz.appendingPathComponent("llegan/servidor")
    private let puerto: String
    
    init() throws
    {
        try FileManager.default.createDirectory(at: self.sitio, withIntermediateDirectories: true)
        let sale = Pipe()
        self.proceso.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        (self.proceso.arguments, self.proceso.currentDirectoryURL, self.proceso.standardOutput) = (["python3", "-c", Self.guion], self.sitio, sale)
        // con la salida de errores de las pruebas en la mano, «swift test» lo esperaría para siempre
        self.proceso.standardError = FileHandle.nullDevice
        try self.proceso.run()
        self.puerto = String(decoding: sale.fileHandleForReading.availableData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }
    // el hilo que lo enciende puede tener bloqueada la señal de apagarse, y él la hereda: con `terminate()` algunos no se iban nunca
    deinit { kill(self.proceso.processIdentifier, SIGKILL) }
    
    func enlace(_ ruta: String) -> URL { URL(string: "http://127.0.0.1:\(self.puerto)/\(ruta)")! }
    var pedidos: [String] { ((try? String(contentsOf: self.sitio.appendingPathComponent("pedidos.txt"), encoding: .utf8)) ?? "").split(separator: "\n").map(String.init) }
    
    /// Pone una app a descargar, y devuelve su ficha como la daría una fuente. `suelta`: comprimida sin su carpeta Payload.
    func publica(_ app: ALTApplication, _ nombre: String, suelta: Bool = false) throws -> AppVersion
    {
        let sitio = self.sitio.appendingPathComponent(nombre)
        if suelta { #expect(try Taller.corre(["sh", "-c", "cd \"$1\" && zip -qry \"$2\" \"$3\"", "sh", app.fileURL.deletingLastPathComponent().path, sitio.path, app.fileURL.lastPathComponent]).bien) }
        else { try FileManager.default.moveItem(at: FileManager.default.zipAppBundle(at: app.fileURL, compressionLevel: .none), to: sitio) }
        let x = AppVersion()
        (x.appBundleID, x.version, x.downloadURL) = (app.bundleIdentifier, app.version, self.enlace(nombre))
        (x.sha256, x.size) = (Firma.sha256(sitio.path)!.hex, Int64(try Data(contentsOf: sitio).count))
        return x
    }
}

/// De un enlace a la carpeta que se firma, con el paso de verdad: lo que no es lo publicado, o no es un paquete, no llega a abrirse.
@Suite(.serialized) struct Descarga
{
    private let grupo: [String: Any] = [Firma.grupos: ["group.com.ejemplo.d"]]
    
    private func porQue(_ m: Mundo, _ op: AppOperation) async -> String?
    {
        do { try await m.hacer(op); return nil }
        catch let x as Firma.NoSePudo { return x.codigo }
        catch let x as VerificationError { return "\(x.code)" }
        catch let x as URLError { return "URLError \(x.code.rawValue)" }
        catch { return error is CancellationError || "\(error)".contains("cancelled") ? "cancelada" : "\((error as NSError).domain) \((error as NSError).code)" }
    }
    /// Cuántas veces se preguntó con qué identificador seguir.
    private func porLaFuente(_ m: Mundo) -> Int { m.preguntas.filter { $0.hasPrefix("fuente:") }.count }
    /// No quedó nada a medias, ni en el disco, ni en la cuenta, ni en el teléfono.
    private func limpio(_ m: Mundo) -> Bool
    {
        let tmp = (try? FileManager.default.contentsOfDirectory(atPath: Mundo.raiz.appendingPathComponent("tmp").path)) ?? []
        return m.temporales.isEmpty && tmp.isEmpty && m.portal.pedidos().isEmpty && m.telefono.intentos == 0 && m.instaladas.isEmpty
    }
    
    @Test func deUnaFuente() async throws
    {
        let m = try Mundo(), s = try Servidor()
        let x = try s.publica(m.app("com.ejemplo.d", self.grupo, [".widget": self.grupo]), "d.ipa")
        (m.miraElTamano, x.sha256) = (true, x.sha256!.uppercased()) // hay fuentes que la escriben en mayúsculas
        let c = try await m.hacer(.install(x))
        #expect(c.appVersion === x && m.instaladas.map(\.bundleIdentifier) == ["com.ejemplo.d"] && m.temporales.isEmpty && s.pedidos == ["/d.ipa"])
        try m.telefono.abrir(m.instaladas[0].resignedBundleIdentifier)
        // sin huella se instala igual, y su informe lo dice
        let avisa = { (c: InstallAppOperationContext) in c.informeDeFirma?.hallazgos.contains { $0.codigo == "IPA-017" && $0.detalle.contains("no publica la huella") } }
        #expect(avisa(c) == false)
        x.sha256 = nil
        #expect(try await avisa(m.hacer(.install(x))) == true)
    }
    
    /// Hay proyectos que publican la app comprimida sin su carpeta Payload. Otros instaladores la rechazan, y no le falta nada.
    @Test func unaAppSinSuCarpetaPayload() async throws
    {
        let m = try Mundo(), s = try Servidor()
        let c = try await m.hacer(.install(s.publica(m.app("com.ejemplo.d", self.grupo, [".widget": self.grupo]), "d.ipa", suelta: true)))
        #expect(c.informeDeFirma!.hallazgos.contains { $0.codigo == "IPA-017" && $0.detalle.contains("Payload") } && m.temporales.isEmpty)
        try m.telefono.abrir(m.instaladas[0].resignedBundleIdentifier)
        #expect(m.telefono.grupos(m.instaladas[0].resignedBundleIdentifier).count == 2, "con su widget")
    }
    
    /// La huella se mira antes de abrir nada: aquí el archivo ni siquiera es un ZIP, y el aviso es que no es el publicado.
    @Test func loQueNoEsLoPublicadoNoSeAbre() async throws
    {
        let m = try Mundo(), s = try Servidor(), x = try s.publica(m.app("com.ejemplo.d", self.grupo), "d.ipa")
        m.miraElTamano = true
        try Data("cualquier cosa".utf8).write(to: s.sitio.appendingPathComponent("d.ipa"))
        #expect(await self.porQue(m, .install(x)) == "mismatchedSize" && self.limpio(m))
        m.miraElTamano = false
        #expect(await self.porQue(m, .install(x)) == "mismatchedHash" && self.limpio(m))
        x.sha256 = nil // una fuente que no la dice
        #expect(await self.porQue(m, .install(x)) == "IPA-010" && self.limpio(m))
    }
    
    @Test func unErrorDelServidorNoEsUnPaqueteDanado() async throws
    {
        let m = try Mundo(), s = try Servidor(), x = try s.publica(m.app("com.ejemplo.d", self.grupo), "d.ipa")
        for (ruta, dice) in [("estado/500/d.ipa", "URLError \(URLError.badServerResponse.rawValue)"), ("estado/404/d.ipa", "NSCocoaErrorDomain 4"), ("estado/403/d.ipa", "URLError \(URLError.noPermissionsToReadFile.rawValue)"),
                             ("corta/d.ipa", "URLError"), ("enorme/d.ipa", "IPA-009")]
        {
            x.downloadURL = s.enlace(ruta)
            let sale = await self.porQue(m, .install(x))
            #expect(sale?.hasPrefix(dice) == true && self.limpio(m), "\(ruta): \(sale ?? "se instaló")")
        }
    }
    
    /// De un enlace suelto solo se sabe cómo se llama el archivo.
    @Test func deUnEnlaceElIdentificadorSaleDelPaquete() async throws
    {
        let m = try Mundo(), s = try Servidor()
        _ = try s.publica(m.app("com.ejemplo.d", self.grupo, [".widget": self.grupo]), "descarga-final-2.ipa")
        var x = AnyApp(name: "descarga-final-2", bundleIdentifier: "descarga-final-2", url: s.enlace("descarga-final-2.ipa"), storeApp: nil)
        x.identificadorSupuesto = true
        try await m.hacer(.install(x))
        #expect(m.instaladas.map(\.bundleIdentifier) == ["com.ejemplo.d"] && m.instaladas[0].resignedBundleIdentifier == "com.ejemplo.d.ABCDE12345" && self.porLaFuente(m) == 0)
        #expect(m.telefono.grupos("com.ejemplo.d.ABCDE12345").first == ["group.com.ejemplo.d.ABCDE12345"])
    }
    
    /// La fuente anuncia una app y el paquete es otra: lo decide la persona, con la misma regla para todas, y una sola vez.
    @Test func laFuenteAnunciaOtroIdentificador() async throws
    {
        for (decide, queda) in [(SourceMismatchDecision.keepSourceID, "org.fuente.d"), (.usePackageID, "com.ejemplo.d")]
        {
            let m = try Mundo(), s = try Servidor(), x = try s.publica(m.app("com.ejemplo.d", self.grupo, [".widget": self.grupo]), "d.ipa")
            x.appBundleID = "org.fuente.d"
            m.decideFuente = .cancel
            #expect(await self.porQue(m, .install(x)) == "cancelada" && self.limpio(m))
            m.decideFuente = nil // en segundo plano no hay a quién preguntar
            #expect(await self.porQue(m, .install(x)) == "IPA-001" && self.limpio(m))
            
            m.decideFuente = decide
            try await m.hacer(.install(x))
            #expect(m.instaladas.map(\.bundleIdentifier) == [queda] && m.telefono.apps.keys.sorted() == [queda + ".ABCDE12345"] && self.porLaFuente(m) == 3)
            try m.telefono.abrir(queda + ".ABCDE12345")
            
            // al actualizar desde la misma fuente ya se sabe
            let tienda = StoreApp()
            (tienda.installedApp, x.app, x.appBundleID) = (m.instaladas[0], tienda, queda)
            try await m.hacer(.update(x))
            #expect(m.instaladas.count == 1 && self.porLaFuente(m) == 3, "\(decide): \(m.preguntas)")
        }
    }
    
    /// La última versión pide un iOS que el teléfono no tiene: se ofrece la anterior, y la que se baja es esa.
    @Test func siLaUltimaNoSirveSeBajaLaQueSi() async throws
    {
        let m = try Mundo(), s = try Servidor(), app = try m.app("com.ejemplo.d", self.grupo)
        let (vieja, nueva, tienda) = (try s.publica(app, "vieja.ipa"), AppVersion(), StoreApp())
        (nueva.appBundleID, nueva.downloadURL, nueva.minOSVersion) = ("com.ejemplo.d", s.enlace("nueva.ipa"), OperatingSystemVersion(majorVersion: 999, minorVersion: 0, patchVersion: 0))
        (tienda.bundleIdentifier, tienda.latestAvailableVersion, tienda.latestSupportedVersion) = ("com.ejemplo.d", nueva, vieja)
        (vieja.app, nueva.app) = (tienda, tienda)
        let c = try await m.hacer(.install(tienda))
        #expect(s.pedidos == ["/vieja.ipa"] && c.appVersion === vieja && m.instaladas.count == 1)
    }
    
    /// La fuente anuncia una versión y el archivo trae otra: no es lo que la persona pidió.
    @Test func siLaVersionNoEsLaAnunciadaNoSeInstala() async throws
    {
        let m = try Mundo(), s = try Servidor(), x = try s.publica(m.app("com.ejemplo.d", self.grupo), "d.ipa")
        let suya = x.version
        x.version = "99.0"
        #expect(await self.porQue(m, .install(x)) == "mismatchedVersion" && self.limpio(m))
        x.version = suya
        try await m.hacer(.install(x))
    }
    
    /// AltStore bajaba bibliotecas de donde dijera el paquete. Aquí se instala lo que venía en él.
    @Test func noSeBajaNadaMasQueElPaquete() async throws
    {
        let m = try Mundo(), s = try Servidor(), app = try m.app("com.ejemplo.d", self.grupo)
        let pide: [String: Any] = ["ALTDependencies": [["downloadURL": s.enlace("biblioteca.dylib").absoluteString, "path": "../../fuera.dylib"]]]
        try PropertyListSerialization.data(fromPropertyList: pide, format: .xml, options: 0).write(to: app.fileURL.appendingPathComponent("AltStore.plist"))
        let c = try await m.hacer(.install(s.publica(app, "d.ipa")))
        #expect(s.pedidos == ["/d.ipa"] && c.informeDeFirma!.hallazgos.contains { $0.codigo == "IPA-012" })
    }
}
