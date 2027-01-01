import Foundation
import SideSign
import Testing
@testable import SideStore

/// Lo que lee la persona en el aviso que salta cuando algo falla, pasando por lo mismo que en la app: el error, su título y ErrorProcessing.
private func dice(_ error: any Error) -> String
{
    return ErrorProcessing(.localizedDescription).getDescription(error: (error as NSError).withLocalizedTitle("No se pudo instalar Contador"))
}

// solo puede haber un mundo de mentira a la vez: las que lo usan van en la misma fila que las demás del flujo
extension Flujo
{
    @Test func siElIPhoneLaRechazaSaleLaExplicacionYNoElTextoTecnico() async throws
    {
        let m = try Mundo()
        m.telefono.rechaza = "ApplicationVerificationFailed: 0xe8008012 (This provisioning profile cannot be installed on this device.)"
        let error = try #require(await #expect(throws: (any Error).self) { try await m.hacer(.install(m.app("com.ejemplo.d", [:]))) })
        let texto = dice(error)
        let hacer = try #require(Firma.Contrato.errores["PROFILE-006"]).recomendacion
        #expect(texto.contains("Ese iPhone no está en el perfil.") && texto.contains("PROFILE-006") && texto.contains(hacer))
        #expect(texto.contains("De quién es: El certificado o el perfil."))
        #expect(!texto.contains("ApplicationVerificationFailed") && !texto.contains("cannot be installed"))
    }
}

@Suite struct LoQueDiceElAviso
{
    
    /// Aunque nadie lo haya explicado por el camino.
    @Test func elMensajeCrudoSeExplicaAlLlegar()
    {
        let texto = dice(MinimuxerError.installApp("ApplicationVerificationFailed: 0xe8008015 (A valid provisioning profile for this executable was not found.)"))
        #expect(texto.contains("No hay un perfil que sirva para esta app.") && !texto.contains("InstallApp") && !texto.contains("executable"))
        // y si AleStore no conoce lo que contestó, no lo enseña en crudo: dice dónde está entero
        let raro = ErrorProcessing.connectionFailure(MinimuxerError.installApp("SomethingNew(42)"))
        #expect(raro?.contains("SomethingNew") == false && raro?.contains("Settings › Errors") == true)
    }
    
    @Test func losDelMotorDicenQueHacer()
    {
        let error = Firma.NoSePudo(codigo: "PROFILE-003", detalle: "Es el que se eligió para esta app.")
        let texto = dice(error)
        #expect(texto.contains("El perfil está vencido. Es el que se eligió para esta app.") && texto.contains(error.recoverySuggestion!) && texto.contains("De quién es:"))
    }
    
    /// Los fallos de conexión también dicen de quién son, y el detalle técnico no sale. Van sin pasar por NSError: en Linux se pierde de qué tipo eran, y en
    /// un iPhone no.
    @Test func losDeConexionDicenQueHacerYDeQuienSon() throws
    {
        let casos: [any Error] = [OperationError.noVPN(reason: "utun5 down"), OperationError.noDevice(reason: "Broken pipe (os error 32)"), OperationError.noConnection(reason: "nw_path"), OperationError.invalidPairingFile(reason: "bad plist"),
                                  MinimuxerError.noDevice("utun5 down"), MinimuxerError.rwAfc("Connection reset by peer (os error 54)")]
        for x in casos
        {
            let texto = try #require(ErrorProcessing.connectionFailure(x))
            #expect(texto.contains("Whose problem it is: the device") && texto.split(separator: "\n").count == 3, "\(texto)")
            for tecnico in ["utun", "os error", "nw_path", "bad plist", "RwAfc", "Detail"] { #expect(!texto.contains(tecnico), "\(texto)") }
        }
    }
    
    @Test func losQueNoSonDeConexionNoSeCuentanComoTales()
    {
        #expect(ErrorProcessing.connectionFailure(OperationError.notAuthenticated) == nil && ErrorProcessing.connectionFailure(OperationError.invalidApp(reason: "x")) == nil)
        #expect(ErrorProcessing.connectionFailure(Firma.NoSePudo(codigo: "IPA-001", detalle: "")) == nil)
        // esta la explica la tabla del contrato
        #expect(ErrorProcessing.connectionFailure(MinimuxerError.installApp("0xe8008015")) == nil)
    }
    
    /// Uno que no se explica solo sigue enseñando el de dentro, y los que traen varios los enseñan todos.
    @Test func losDemasSiguenComoEstaban()
    {
        let dentro = NSError(domain: "otro", code: 1, userInfo: [NSLocalizedDescriptionKey: "Falta el archivo."])
        #expect(dice(NSError(domain: "raro", code: 7, userInfo: [NSUnderlyingErrorKey: dentro])).contains("Falta el archivo."))
        #expect(dice(NSError(domain: "raro", code: 7, userInfo: [NSLocalizedDescriptionKey: "No se pudo abrir.", NSUnderlyingErrorKey: dentro])) == "No se pudo abrir.")
    }
    
    /// Lo que contesta Apple al pedirle algo para la cuenta: qué pasó, qué hacer, su razón si hace falta y de quién es.
    @Test func loQueContestaAppleSaleExplicado() throws
    {
        let contesta = { (x: any Error) in ErrorProcessing.portalFailure(x) }
        let limite = try #require(contesta(DeveloperPortalError.maximumAppIDLimitReached(cause: "Your maximum App ID limit has been reached.")))
        #expect(limite.contains("límite de identificadores de app") && limite.contains("(ACCOUNT-001)") && limite.contains("De quién es: La cuenta de Apple.") && !limite.contains("maximum"))
        
        // el código 35 sirve para muchas cosas: la razón de Apple va citada
        let ocupado = try #require(contesta(DeveloperPortalError.bundleIdentifierUnavailable(cause: "An App ID with Identifier 'com.ejemplo.a' is not available.")))
        #expect(ocupado.contains("“An App ID with Identifier 'com.ejemplo.a' is not available.”") && ocupado.contains("belongs to another account") && ocupado.contains("Whose problem it is: the Apple account."))
        let grupo = try #require(contesta(ServerError.underlyingError(code: 9401, message: "An Application Group with Identifier 'group.com.ejemplo' is not available.")))
        #expect(grupo.hasPrefix("Apple didn't accept it.") && grupo.contains("is not available") && !grupo.contains("9401"))
        
        // lo que no se entiende no se enseña en crudo
        let raro = try #require(contesta(ServerError.invalidResponseFormat(rawPayload: "<html>ana@ejemplo.com</html>")))
        #expect(!raro.contains("html") && !raro.contains("ana@"))
        let anisette = try #require(contesta(DeveloperPortalError.invalidAnisetteData(cause: "HTTP 500")))
        #expect(anisette.contains("Whose problem it is: AleStore.") && !anisette.contains("HTTP"))
        
        #expect(contesta(OperationError.notAuthenticated) == nil && contesta(CancellationError()) == nil && contesta(MinimuxerError.noDevice("x")) == nil)
    }
    
    /// Ninguno se queda sin decir qué pasó, y los que no llevan la razón de Apple no la dejan escapar.
    @Test func todosLosErroresDelPortalDicenAlgo() throws
    {
        let x = "zzz"
        let todos: [DeveloperPortalError] = [
            .unknown(cause: nil), .unknown(cause: x), .invalidParameters(cause: x), .incorrectCredentials(cause: x), .noTeams, .appSpecificPasswordRequired(cause: x), .invalidDeviceID(x), .deviceAlreadyRegistered(cause: x),
            .invalidCertificateRequest(cause: x), .certificateDoesNotExist(serial: x), .invalidAppIDName(x), .invalidBundleIdentifier(x), .bundleIdentifierUnavailable(cause: x), .appIDDoesNotExist(identifier: x), .maximumAppIDLimitReached(cause: x),
            .invalidAppGroup(x), .appGroupDoesNotExist(x), .invalidProvisioningProfileIdentifier(x), .provisioningProfileDoesNotExist(identifier: x), .requiresTwoFactorAuthentication, .userCancelled, .incorrectVerificationCode(cause: x),
            .authenticationHandshakeFailed(cause: x), .invalidAnisetteData(cause: x), .tooManyCertificates(cause: x), .tooManyAttempts(cause: x), .accountRepairRequired(url: nil, message: x), .invalid2FAResponse(cause: x)
        ]
        for e in todos
        {
            let texto = try #require(ErrorProcessing.portalFailure(e))
            #expect(!texto.isEmpty && !texto.contains("““") && !texto.contains("“”"), "\(e): \(texto)")
            if texto.contains(x) { #expect(texto.contains("“zzz”"), "\(e): \(texto)") }
        }
        #expect(ErrorProcessing.portalFailure(DeveloperPortalError.incorrectCredentials(cause: x))?.contains(x) == false)
    }
}

/// Lo que se le dice de un respaldo: antes de hacerlo, y cuando algo se quedó fuera.
@Suite struct LoQueDiceElRespaldo
{
    private func manifiesto(_ omitidos: [Respaldo.Omitido]) -> Respaldo.Manifiesto
    {
        return .init(app: "com.ejemplo.notas", cuando: 0, fichas: [.init(ruta: "App", clase: .carpeta), .init(ruta: "App/Documents/a.txt", clase: .archivo, bytes: 2_000), .init(ruta: "App/Documents/b.txt", clase: .archivo, bytes: 3_000)], omitidos: omitidos)
    }
    
    @Test func antesDeDesactivarDiceQueSeGuardaYQueNo()
    {
        let x = TextosDeRespaldo.antesDeDesactivar("Notas")
        #expect(x.titulo.contains("Notas") && x.mensaje.contains("removes the app"))
        for y in ["Saved:", "Not saved:", "keychain", "iCloud", "widget", "unlocked"] { #expect(x.mensaje.contains(y) && TextosDeRespaldo.antesDeRespaldar.contains(y), "\(y)") }
        // lo que se abre es el ayudante, no AleStore, y no se promete que vuelva todo
        #expect(x.mensaje.contains("helper") && !x.mensaje.contains("all its data") && !x.mensaje.contains("all their data"))
    }
    
    /// Con 40 archivos saltados, la persona veía lo mismo que con ninguno.
    @Test func cuarentaArchivosFueraNoEsLoMismoQueNinguno()
    {
        let entero = TextosDeRespaldo.alTerminar("Notas", self.manifiesto([]))
        #expect(!entero.incompleto && entero.mensaje.contains("2 files went in") && !entero.mensaje.contains("left out"))
        
        let faltan = (1 ... 40).map { Respaldo.Omitido(ruta: "App/Documents/\($0).db", porque: "iOS no lo permite", necesario: true) }
        let x = TextosDeRespaldo.alTerminar("Notas", self.manifiesto(faltan))
        #expect(x.incompleto && x.titulo.contains("not complete") && x.mensaje.contains("40 files could not be copied") && x.mensaje.contains("App/Documents/1.db (iOS no lo permite)") && x.mensaje.contains("and 34 more"))
        #expect(!x.mensaje.contains("App/Documents/7.db"))
        
        // lo que la app no necesita se cuenta, y no asusta
        let y = TextosDeRespaldo.alTerminar("Notas", self.manifiesto([.init(ruta: "App/Library/Caches/x", porque: "no se puede leer", necesario: false)]))
        #expect(!y.incompleto && y.mensaje.contains("1 file the app doesn't need was left out."))
    }
}
