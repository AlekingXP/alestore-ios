import Foundation
import Testing
@testable import SideSign
@testable import SideStore

/// Lo que un iPhone mira antes de aceptar una app, dicho por AleStore antes de firmarla y de mandársela entera.
@Suite(.serialized) struct LoQueMiraElIPhone
{
    private let id = "com.ejemplo.d", firmada = "com.ejemplo.d.ABCDE12345", salud = "com.apple.developer.healthkit"
    private let deOtro: [String: Any] = ["ProvisionedDevices": ["00008110-000B"]]
    
    private func codigo(_ m: Mundo, _ op: AppOperation, con perfil: ALTProvisioningProfile? = nil) async -> String?
    {
        do { try await m.hacer(op) { $0.overrideProvisioningProfile = perfil }; return nil }
        catch { return (error as? Firma.NoSePudo)?.codigo ?? "\(error)" }
    }
    
    /// El iPhone lo diría igual (0xe8008012), pero después de recibir la app entera.
    @Test func unPerfilQueNoEsDeEsteIPhone() async throws
    {
        let m = try Mundo()
        let ajeno = try m.cuenta.perfil(self.id, [:], cabecera: self.deOtro)
        #expect(try await self.codigo(m, .install(m.app(self.id, [:])), con: ajeno) == "PROFILE-006")
        // ni uno de empresa, ni uno de la App Store, que no nombra ningún iPhone
        #expect(try await self.codigo(m, .install(m.app(self.id, [:])), con: m.cuenta.perfil(self.id, [:], cabecera: ["ProvisionsAllDevices": true])) == "PROFILE-004")
        #expect(try await self.codigo(m, .install(m.app(self.id, [:])), con: m.cuenta.perfil(self.id, [:], cabecera: ["ProvisionedDevices": [String]()])) == "PROFILE-004")
        #expect(m.telefono.intentos == 0 && m.instaladas.isEmpty && m.temporales.isEmpty)
        // entre varios, y escrito con otras mayúsculas
        let suyo = try m.cuenta.perfil(self.id, [:], cabecera: ["ProvisionedDevices": ["00008110-000B", "00008110-000a", m.telefono.identificador]])
        #expect(try await self.codigo(m, .install(m.app(self.id, [:])), con: suyo) == nil)
        try m.telefono.abrir(self.id)
    }
    
    /// Tras pasar una copia de seguridad a un iPhone nuevo, el identificador guardado es el del viejo. Manda el que está conectado; y si no contesta, no se
    /// inventa un fallo.
    @Test func elIdentificadorGuardadoPuedeSerDeOtroIPhone() async throws
    {
        let m = try Mundo()
        let suyo = try m.cuenta.perfil(self.id, [:])
        m.telefono.guardado = "00008110-000C"
        #expect(try await self.codigo(m, .install(m.app(self.id, [:])), con: suyo) == nil)
        for guardado in ["00008110-000C", nil] as [String?]
        {
            (m.telefono.guardado, m.telefono.contesta) = (guardado, false)
            #expect(try await self.codigo(m, .install(m.app("com.ejemplo.otra", [:])), con: m.cuenta.perfil("com.ejemplo.otra", [:])) == nil)
        }
    }
    
    /// Renovar con el perfil de otro iPhone la deja sin abrir el día que venza el de antes.
    @Test func renovarConElPerfilDeOtroIPhone() async throws
    {
        let m = try Mundo()
        #expect(try await self.codigo(m, .install(m.app(self.id, [:])), con: m.cuenta.perfil(self.id, [:])) == nil)
        let app = m.instaladas[0], ajeno = try m.cuenta.perfil(self.id, [:], cabecera: self.deOtro), antes = m.telefono.perfiles[self.id]?.uuid
        (ProfileManager.shared.guardados[ajeno.uuid], ProfileManager.shared.asignados[app.bundleIdentifier]) = (ajeno, ajeno.uuid)
        #expect(await self.codigo(m, .refresh(app)) == "PROFILE-006")
        #expect(m.telefono.perfiles[self.id]?.uuid == antes)
        try m.telefono.abrir(self.id)
    }
    
    /// Una app puesta por una versión vieja no tiene informe, y no se sabe con certeza qué permisos lleva. Su identificador y su certificado sí: con un perfil
    /// de otra o sin su certificado, renovarla no sirve de nada, y decir que salió bien engaña.
    @Test func sinInformeTampocoSeRenuevaConElPerfilDeOtra() async throws
    {
        let m = try Mundo()
        #expect(try await self.codigo(m, .install(m.app(self.id, [:])), con: m.cuenta.perfil(self.id, [:])) == nil)
        let app = m.instaladas[0]
        let otraLlave = try Mundo.Cuenta("ABCDE12345", .free, .nueva("ABCDE12345"))
        for (perfil, espera) in [(try m.cuenta.perfil("com.ejemplo.otra", [:]), "PROFILE-001"), (try otraLlave.perfil(self.id, [:]), "PROFILE-002")]
        {
            Firma.informes.borrar(app.resignedBundleIdentifier)
            (ProfileManager.shared.guardados[perfil.uuid], ProfileManager.shared.asignados[app.bundleIdentifier]) = (perfil, perfil.uuid)
            #expect(await self.codigo(m, .refresh(app)) == espera)
            try m.telefono.abrir(self.id)
        }
    }
    
    /// Con una cuenta de pago el perfil dura un año, y el certificado puede vencer antes.
    @Test func elInformeDiceLoPrimeroQueVence() async throws
    {
        let m = try Mundo(Mundo.dePago)
        let c = try await m.hacer(.install(m.app(self.id, [:]))) { $0.overrideProvisioningProfile = try? Mundo.dePago.perfil(self.id, [:], dias: 300) }
        let certificado = try #require(Firma.Certificado(der: Mundo.dePago.llave.der)?.vence)
        #expect(c.informeDeFirma?.expira == certificado)
        // al renovar cambia el perfil, y el certificado sigue siendo el mismo
        ProfileManager.shared.guardados = [:]
        m.portal.dias = 200
        let app = m.instaladas[0]
        try FileManager.default.createDirectory(at: app.signingCertificateURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Mundo.dePago.llave.der.write(to: app.signingCertificateURL)
        try await m.hacer(.refresh(app))
        #expect(Firma.informes.uno(app.resignedBundleIdentifier)?.expira == certificado)
    }
    
    /// Una app de reloj o un App Clip necesitan un perfil suyo, que AleStore no le pide a Apple. Se dice antes de gastar nada, y se instala sin ella.
    @Test func otraAppDentroSeQuitaSiLaPersonaQuiere() async throws
    {
        func conReloj(_ m: Mundo) throws -> ALTApplication
        {
            let app = try m.app(self.id, [:]), reloj = app.fileURL.appendingPathComponent("Watch/Reloj.app")
            try FileManager.default.createDirectory(at: reloj, withIntermediateDirectories: true)
            let info: [String: Any] = ["CFBundleIdentifier": self.id + ".reloj", "CFBundleExecutable": "Reloj", "CFBundleName": "Reloj"]
            try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: reloj.appendingPathComponent("Info.plist"))
            try FileManager.default.copyItem(at: app.fileURL.appendingPathComponent("App"), to: reloj.appendingPathComponent("Reloj"))
            return ALTApplication(fileURL: app.fileURL)!
        }
        for (contesta, espera) in [(nil, "ENT-008"), (false, "cancelled"), (true, nil)] as [(Bool?, String?)]
        {
            let m = try Mundo()
            m.quitaLoQueNoSirve = contesta
            let dio = await self.codigo(m, .install(try conReloj(m)))
            #expect(espera.map { dio?.lowercased().contains($0.lowercased()) == true || (dio?.contains("Cancellation") == true && contesta == false) } ?? (dio == nil), "\(String(describing: dio))")
            #expect(m.preguntas == ["no sirve: Watch/Reloj.app ENT-008"])
            guard contesta == true else
            {
                #expect(m.portal.pedidos().isEmpty && m.telefono.intentos == 0)
                continue
            }
            let app = m.instaladas[0], x = try #require(Firma.informes.uno(self.firmada))
            #expect(x.hallazgos.contains { $0.codigo == "IPA-004" && $0.parte == "Watch/Reloj.app" && $0.detalle.contains("Reloj") } && !x.partes.contains { $0.ruta.hasPrefix("Watch/") })
            #expect(!FileManager.default.fileExists(atPath: m.telefono.carpetas[self.firmada]!.appendingPathComponent("Watch/Reloj.app").path))
            // y no vuelve al firmarla otra vez desde la copia guardada
            try await m.hacer(.resign(app))
            #expect(m.preguntas.count == 1)
            try m.telefono.abrir(self.firmada)
        }
    }
    
    /// El paso que compara los permisos con los de la fuente los lee con CodeSignKit, que con un programa dañado cierra AleStore. El análisis va antes.
    @Test func elPaqueteSeAnalizaAntesDeLeerSusPermisos() throws
    {
        let pasos = PipelineStepDefinition.install.map(\.step)
        let analiza = try #require(pasos.firstIndex(of: .analizarPaquete)), compara = try #require(pasos.firstIndex(of: .verifyApp)), perfiles = try #require(pasos.firstIndex(of: .fetchProvisioningProfiles))
        #expect(analiza < compara && compara < perfiles)
    }
    
    // MARK: Sin nadie delante
    
    /// Una app nueva se instala sin lo que su cuenta no da, y queda dicho en su informe. Como nadie lo vio, se pregunta la próxima vez que haya a quién.
    @Test func sinNadieDelanteSeSigueYQuedaDicho() async throws
    {
        let m = try Mundo()
        let pierden = { m.preguntas.filter { $0.hasPrefix("pierde:") }.count }
        m.acepta = nil
        let c = try await m.hacer(.install(m.app(self.id, ["aps-environment": "production"])))
        #expect(c.informeDeFirma?.hallazgos.contains { $0.clave == "aps-environment" } == true && pierden() == 1)
        m.acepta = true
        for _ in 1 ... 2 { try await m.hacer(.resign(m.instaladas[0])) }
        #expect(pierden() == 2)
    }
    
    /// Quitarle a la app instalada algo que tenía no lo decide AleStore sola: se detiene, y la app sigue como estaba.
    @Test func sinNadieDelanteNoSePierdeLoQueYaTenia() async throws
    {
        let m = try Mundo()
        try await m.hacer(.install(m.app(self.id, [self.salud: true])))
        let app = m.instaladas[0], intentos = m.telefono.intentos
        m.portal.calla = ["HK421J6T7P"]
        m.acepta = nil
        // también al actualizar, que es cuando la pantalla que preguntaría puede haberse cerrado ya
        for op in [AppOperation.resign(app), .update(try m.app(self.id, [self.salud: true]))]
        {
            let dio = await self.codigo(m, op)
            #expect(dio?.hasPrefix("ENT-") == true, "\(op): \(String(describing: dio))")
            #expect(m.telefono.intentos == intentos && m.telefono.permisos(self.firmada)[self.salud] as? Bool == true, "\(op)")
            try m.telefono.abrir(self.firmada)
        }
        m.acepta = true
        try await m.hacer(.resign(app))
        #expect(m.telefono.permisos(self.firmada)[self.salud] == nil)
    }
    
    // MARK: Lo que se dice mientras tanto
    
    /// Firmar y revisar una app grande tarda, y una barra quieta sin una palabra parece un fallo.
    @Test func seDiceEnQueVa() async throws
    {
        let m = try Mundo()
        try await m.hacer(.install(m.app(self.id, [:])))
        let (firma, revisa, manda) = (PipelineStep.resignApp.title!, PipelineStep.checkingTitle, PipelineStep.sendApp.title!)
        #expect(m.dichos.filter { [firma, revisa, manda].contains($0) } == [firma, revisa, manda] && m.dichos.last == PipelineStep.installApp.title, "\(m.dichos)")
        try await m.hacer(.refresh(m.instaladas[0]))
        #expect(!m.dichos.contains(firma) && m.dichos.last == PipelineStep.refreshApp.title, "\(m.dichos)")
    }
    
    // MARK: Sitio y certificado
    
    /// Firmar otra vez hace copias de la app entera. Sin sitio se dice antes de empezar, y no a la mitad.
    @Test func sinSitioNoSeEmpiezaAFirmarOtraVez() async throws
    {
        let m = try Mundo()
        try await m.hacer(.install(m.app(self.id, [:])))
        let app = m.instaladas[0], enorme = app.fileURL.appendingPathComponent("enorme.bin")
        // mide un terabyte y no ocupa nada: es un archivo con un hueco
        #expect(FileManager.default.createFile(atPath: enorme.path, contents: nil) && truncate(enorme.path, 1 << 40) == 0)
        #expect(await self.codigo(m, .resign(app)) == "SIGN-002")
        #expect(m.temporales.isEmpty)
        try FileManager.default.removeItem(at: enorme)
        #expect(await self.codigo(m, .resign(app)) == nil)
    }
}
