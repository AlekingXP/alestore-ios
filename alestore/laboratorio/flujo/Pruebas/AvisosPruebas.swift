import Foundation
import Testing
@testable import SideStore

/// Lo que lee la persona en el aviso que salta cuando algo falla, pasando por lo mismo que en la app: el error, su título y ErrorProcessing.
@Suite(.serialized) struct LoQueDiceElAviso
{
    private func dice(_ error: any Error) -> String
    {
        return ErrorProcessing(.localizedDescription).getDescription(error: (error as NSError).withLocalizedTitle("No se pudo instalar Contador"))
    }
    
    @Test func siElIPhoneLaRechazaSaleLaExplicacionYNoElTextoTecnico() async throws
    {
        let m = try Mundo()
        m.telefono.rechaza = "ApplicationVerificationFailed: 0xe8008012 (This provisioning profile cannot be installed on this device.)"
        let error = try #require(await #expect(throws: (any Error).self) { try await m.hacer(.install(m.app("com.ejemplo.d", [:]))) })
        let texto = self.dice(error)
        #expect(texto.contains("Ese iPhone no está en el perfil.") && texto.contains("PROFILE-006") && texto.contains(try #require(Firma.Contrato.errores["PROFILE-006"]).recomendacion))
        #expect(texto.contains("De quién es: El certificado o el perfil."))
        #expect(!texto.contains("ApplicationVerificationFailed") && !texto.contains("cannot be installed"))
    }
    
    /// Aunque nadie lo haya explicado por el camino.
    @Test func elMensajeCrudoSeExplicaAlLlegar()
    {
        let texto = self.dice(MinimuxerError.installApp("ApplicationVerificationFailed: 0xe8008015 (A valid provisioning profile for this executable was not found.)"))
        #expect(texto.contains("No hay un perfil que sirva para esta app.") && !texto.contains("InstallApp") && !texto.contains("executable"))
        // y si AleStore no conoce lo que contestó, no lo enseña en crudo: dice dónde está entero
        let raro = ErrorProcessing.connectionFailure(MinimuxerError.installApp("SomethingNew(42)"))
        #expect(raro?.contains("SomethingNew") == false && raro?.contains("Settings › Errors") == true)
    }
    
    @Test func losDelMotorDicenQueHacer()
    {
        let error = Firma.NoSePudo(codigo: "PROFILE-003", detalle: "Es el que se eligió para esta app.")
        let texto = self.dice(error)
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
        #expect(self.dice(NSError(domain: "raro", code: 7, userInfo: [NSUnderlyingErrorKey: dentro])).contains("Falta el archivo."))
        #expect(self.dice(NSError(domain: "raro", code: 7, userInfo: [NSLocalizedDescriptionKey: "No se pudo abrir.", NSUnderlyingErrorKey: dentro])) == "No se pudo abrir.")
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
