import Foundation
import Testing
@testable import Portal

/// Lo que esta cuenta inventada no quiere ver en un registro. La persona lo comparte entero para pedir ayuda.
private let secretos = [
    "correo": "alguien.inventado@ejemplo.com", "clave": "clave-de-la-cuenta-9", "token": "idms-SECRETO-0123456789abcdef", "token de Xcode": "xcode-SECRETO-0123456789abcdef",
    "código": "481516", "adsid": "000123-05-aaaabbbb-cccc-dddd", "llave de sesión": "llave-de-sesion-SECRETA", "teléfono": "+1 (555) 010-4477", "UDID": "00008110-000A1B2C3D4E5F60",
    "anisette de un uso": "un-solo-uso-SECRETO", "aparato": "APARATO-INVENTADO-0001", "enlace": "llave-del-enlace-1234567890"
]

/// Un Apple de mentira: contesta lo que toque, en orden.
private final class Apple: URLProtocol
{
    nonisolated(unsafe) static var contesta: [Data] = []
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading()
    {
        let datos = Self.contesta.isEmpty ? Data() : Self.contesta.removeFirst()
        self.client?.urlProtocol(self, didReceive: HTTPURLResponse(url: self.request.url!, statusCode: 200, httpVersion: nil, headerFields: ["x-apple-pe-token": "a"])!, cacheStoragePolicy: .notAllowed)
        self.client?.urlProtocol(self, didLoad: datos)
        self.client?.urlProtocolDidFinishLoading(self)
    }
}

@Suite(.serialized) struct Registro
{
    private func lista(_ x: [String: Any]) -> Data { try! PropertyListSerialization.data(fromPropertyList: x, format: .xml, options: 0) }
    private func json(_ x: Any) -> Data { try! JSONSerialization.data(withJSONObject: x) }
    
    private var anisette: AnisetteData
    {
        AnisetteData(machineID: "maquina-SECRETA-01234567890", oneTimePassword: secretos["anisette de un uso"]!, localUserID: "usuario-local-SECRETO-1", routingInfo: "17106176", deviceID: secretos["aparato"]!, serialNumber: "SERIE-INVENTADA-01",
                     clientInfo: "cliente", userAgent: "agente", clientTime: "2026-01-01", locale: "es", timeZone: "UTC")
    }
    private var portal: DeveloperPortal
    {
        let c = URLSessionConfiguration.ephemeral
        c.protocolClasses = [Apple.self]
        return DeveloperPortal(session: URLSession(configuration: c))
    }
    
    /// Las dos primeras respuestas de Apple al entrar. `dentro`: lo que va cifrado en la segunda.
    private func entrada(_ dentro: [String: Any], _ mas: [String: Any] = [:], estado: [String: Any] = [:]) -> [Data]
    {
        let bien = estado.merging(["ec": 0]) { a, _ in a }
        return [self.lista(["Response": ["Status": ["ec": 0], "c": "reto", "s": Data("sal".utf8), "i": 1000, "B": Data("su-clave".utf8), "sp": "s2k"]]),
                self.lista(["Response": mas.merging(["Status": bien, "spd": self.lista(dentro), "M2": Data("su-prueba".utf8)]) { a, _ in a }])]
    }
    private var cuenta: [String: Any] { ["adsid": secretos["adsid"]!, "GsIdmsToken": secretos["token"]!, "sk": Data(secretos["llave de sesión"]!.utf8), "c": Data("galleta-SECRETA".utf8), "acname": secretos["correo"]!] }
    private func token(_ x: [String: Any]) -> Data { self.lista(["Response": ["Status": ["ec": 0], "et": Data(count: 19) + self.lista(x) + Data(count: 16)]]) }
    
    /// Lo que se escribió en el registro mientras tanto, con el detallado encendido, y el error si lo hubo.
    private func escribe(_ contesta: [Data], _ que: (DeveloperPortal) async throws -> Void) async -> (registro: String, error: Error?)
    {
        let sitio = FileManager.default.temporaryDirectory.appendingPathComponent("registro-\(UUID().uuidString)")
        FileManager.default.createFile(atPath: sitio.path, contents: nil)
        defer { try? FileManager.default.removeItem(at: sitio) }
        fflush(nil)
        let (deAntes, archivo) = (dup(1), open(sitio.path, O_WRONLY))
        dup2(archivo, 1)
        SideSignLogging.setLogging(true)
        Apple.contesta = contesta
        var fallo: Error?
        do { try await que(self.portal) } catch { fallo = error }
        fflush(nil)
        dup2(deAntes, 1)
        close(archivo)
        close(deAntes)
        return ((try? String(contentsOf: sitio, encoding: .utf8)) ?? "", fallo)
    }
    
    private func sinSecretos(_ texto: String, _ donde: String)
    {
        for (que, x) in secretos
        {
            // también en base64, que es como sale un dato en una lista
            for forma in [x, Data(x.utf8).base64EncodedString()] { #expect(!texto.contains(forma), "\(donde): el \(que) va entero") }
        }
        #expect(!texto.contains("SECRET"), "\(donde)")
        #expect(!texto.contains(secretos["código"]!.suffix(4)), "\(donde): del código no va ni una parte")
    }
    
    private func entra(_ p: DeveloperPortal) async throws
    {
        _ = try await p.authenticate(appleID: secretos["correo"]!, password: secretos["clave"]!, anisetteData: self.anisette, xcodeVersion: "26", accountRepairHandler: { _, _ in .proceed }) { pide in
            pide.mode == .trustedDevice ? .requestSMS(phoneID: "1") : .verificationCode(secretos["código"]!)
        }
    }
    
    @Test func entrarConElCodigoNoDejaNadaEnElRegistro() async throws
    {
        let telefonos: [String: Any] = ["trustedPhoneNumbers": [["id": 1, "numberWithDialCode": secretos["teléfono"]!]]]
        let sms: [String: Any] = ["phoneNumber": ["id": 1, "numberWithDialCode": secretos["teléfono"]!], "trustedPhoneNumbers": telefonos["trustedPhoneNumbers"]!]
        let suyo = ["t": ["com.apple.gs.xcode.auth": ["token": secretos["token de Xcode"]!, "duration": 3600]], "otro": secretos["token"]!] as [String: Any]
        let persona: [String: Any] = ["resultCode": 0, "developer": ["developerId": "D1", "personId": 1, "email": secretos["correo"]!, "firstName": "Alguien", "lastName": "Inventado", "dsFirstName": "Alguien", "dsLastName": "Inventado"]]
        let contesta = self.entrada(self.cuenta, telefonos, estado: ["au": "trustedDeviceSecondaryAuth"]) + [self.json(sms), self.lista(["ec": 0])] + self.entrada(self.cuenta) + [self.token(suyo), self.lista(persona)]
        let (registro, error) = await self.escribe(contesta) { try await self.entra($0) }
        #expect(error == nil && Apple.contesta.isEmpty, "\(String(describing: error))")
        self.sinSecretos(registro, "al entrar")
        // y sigue sirviendo para saber qué pasó
        #expect(registro.contains("a…@ejemplo.com") && registro.contains("2FA code verified") && registro.contains("GsIdmsToken") == false)
        #expect(registro.contains("t: {com.apple.gs.xcode.auth: {duration: number, token: text(") && registro.contains("resultCode: 0"))
    }
    
    /// Un error acaba en la pantalla, en el registro y en la base de datos de errores.
    @Test func unErrorDeEntradaNoEnsenaLaRespuesta() async throws
    {
        var sinToken = self.cuenta; sinToken["GsIdmsToken"] = nil; sinToken["otro"] = secretos["token"]!
        var sinLlave = self.cuenta; sinLlave["sk"] = nil
        var sinNombre = self.cuenta; sinNombre["adsid"] = nil
        let casos: [(String, [Data])] = [
            ("sin token", self.entrada(sinToken)), ("sin llave", self.entrada(sinLlave)), ("sin adsid", self.entrada(sinNombre)),
            ("sin M2", [self.entrada(self.cuenta)[0], self.lista(["Response": ["Status": ["ec": 0], "spd": Data(secretos["token"]!.utf8), "otro": secretos["correo"]!]])]),
            ("sin Status", [self.lista(["t": secretos["token"]!])]),
            ("ni lista ni JSON", [Data("<html>\(secretos["token"]!) \(secretos["correo"]!)</html>".utf8)]),
            ("sin el token de Xcode", self.entrada(self.cuenta) + [self.token(["t": ["otra.app": ["token": secretos["token de Xcode"]!]]])]),
            ("arreglar la cuenta", self.entrada(sinLlave, ["repairUrl": "https://appleid.apple.com/arregla?k=" + secretos["enlace"]!], estado: ["au": "repair", "em": "Revisa tu cuenta."]))
        ]
        for (caso, contesta) in casos
        {
            let (registro, error) = await self.escribe(contesta) { try await self.entra($0) }
            let e = try #require(error, "\(caso)")
            for (donde, texto) in [("el registro", registro), ("el texto", e.localizedDescription), ("la descripción", "\(e)"), ("la depuración", String(reflecting: e)), ("lo que se guarda", "\((e as NSError).userInfo)")] { self.sinSecretos(texto, "\(caso), \(donde)") }
        }
    }
    
    @Test func losAparatosDeLaCuentaVanTapados() async throws
    {
        let sesion = Session(dsid: secretos["adsid"]!, authToken: secretos["token de Xcode"]!, anisetteData: self.anisette, xcodeVersion: "26")
        let equipo = Team(identifier: "ABCDE12345", name: "Prueba", type: .free)
        let suyos: [String: Any] = ["resultCode": 0, "devices": [["deviceId": "X1", "name": "iPhone", "deviceNumber": secretos["UDID"]!, "deviceClass": "iphone", "status": "c"]]]
        let (registro, error) = await self.escribe([self.lista(suyos)]) { p in
            let aparatos = try await p.fetchDevices(for: equipo, types: .all, session: sesion)
            #expect(aparatos.map(\.identifier) == [secretos["UDID"]!])
        }
        #expect(error == nil, "\(String(describing: error))")
        self.sinSecretos(registro, "los aparatos")
        #expect(registro.contains("…5F60"))
    }
}
