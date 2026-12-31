import Foundation
import Testing
@testable import SideSign
@testable import SideStore

/// Qué sale de AleStore hacia el teléfono o hacia un archivo, y qué se le pregunta a la persona antes.
@Suite(.serialized) struct Salida
{
    private let id = "com.ejemplo.d.ABCDE12345", avisos = "aps-environment", salud = "com.apple.developer.healthkit"
    
    private func app(_ m: Mundo, _ mas: [String: Any] = [:]) throws -> ALTApplication
    {
        let grupo = [Firma.grupos: ["group.com.ejemplo.d"]]
        return try m.app("com.ejemplo.d", mas.merging(grupo) { $1 }, [".widget": grupo])
    }
    private func codigo(_ m: Mundo, _ op: AppOperation) async -> String?
    {
        do { try await m.hacer(op); return nil } catch { return (error as? Firma.NoSePudo)?.codigo ?? (error is CancellationError || "\(error)".contains("cancelled") ? "cancelada" : "\(error)") }
    }
    private func arbol(_ x: URL) throws -> [String: Data]
    {
        return try Firma.archivos(de: x).reduce(into: [:]) { $0[$1] = try Data(contentsOf: x.appendingPathComponent($1)) }
    }
    
    /// Un paso que toque la app después de revisarla deja de mandar lo que dice el informe. Da igual cuál, y qué toque.
    @Test func loQueCambiaDespuesDeRevisarNoSale() async throws
    {
        let toques: [(String, (URL) throws -> Void)] = [
            ("un archivo de más", { try Data("x".utf8).write(to: $0.appendingPathComponent("intruso.txt")) }),
            ("un recurso", { x in try (Data(contentsOf: x.appendingPathComponent("PlugIns/widget.appex/Info.plist")) + Data(" ".utf8)).write(to: x.appendingPathComponent("PlugIns/widget.appex/Info.plist")) }),
            ("un archivo de menos", { try FileManager.default.removeItem(at: $0.appendingPathComponent("PlugIns/widget.appex/embedded.mobileprovision")) }),
            ("otra firma entera", { try Firma.sellar($0, p12: Taller.otra.p12, permisos: [:]) }),
        ]
        for paso in [PipelineStep.createIPA, .exportResignedIPA, .sendApp, .installApp]
        {
            for (que, toca) in toques
            {
                let m = try Mundo()
                (m.mandaIPA, m.exporta) = (true, true)
                m.antesDe = { x, _, c in if x == paso { try toca(c.resignedAppBundle!.fileURL) } }
                #expect(await self.codigo(m, .install(try self.app(m))) == "VERIFY-003", "\(paso), \(que)")
                #expect(m.telefono.intentos == 0 && m.temporales.isEmpty && m.instaladas.isEmpty, "\(paso), \(que)")
                #expect(Firma.informes.intentos.uno(self.id)?.resumen == .bloqueado && Firma.informes.uno(self.id) == nil, "\(paso), \(que)")
            }
        }
    }
    
    /// Con el ajuste de mandar un IPA, y guardando copia: dentro va lo mismo que se revisó, archivo por archivo.
    @Test func elIPAEsLoQueSeReviso() async throws
    {
        let m = try Mundo()
        (m.mandaIPA, m.exporta) = (true, true)
        var firmada: [String: Data] = [:]
        m.antesDe = { x, _, c in if x == .sendApp, !c.ayudantePuesto { firmada = try self.arbol(c.resignedAppBundle!.fileURL) } }
        try await m.hacer(.install(self.app(m)))
        try m.telefono.abrir(self.id)
        #expect(try self.arbol(m.telefono.carpetas[self.id]!) == firmada && firmada.count > 5)
        let guardadas = FileManager.default.documentsDirectory.appendingPathComponent("ResignedApps")
        let suya = try #require(try FileManager.default.contentsOfDirectory(at: guardadas, includingPropertiesForKeys: nil).first { $0.pathExtension == "ipa" })
        let t = try Taller(); defer { t.limpiar() }
        _ = try Taller.corre(["unzip", "-q", suya.path, "-d", t.sitio.path])
        #expect(try self.arbol(t.sitio.appendingPathComponent("Payload")).map { ($0.key.split(separator: "/").dropFirst().joined(separator: "/"), $0.value) }.reduce(into: [:]) { $0[$1.0] = $1.1 } == firmada)
        // el ayudante y la app van cada uno en el suyo
        try m.telefono.escribir(3, desde: self.id)
        for op in [AppOperation.backup(m.instaladas[0]), .deactivate(m.instaladas[0]), .activate(m.instaladas[0])] { try await m.hacer(op) }
        #expect(m.telefono.leen(self.id) == [3] && !m.telefono.esElAyudante(self.id) && m.temporales.isEmpty)
        try FileManager.default.removeItem(at: guardadas)
    }
    
    /// La persona sabe qué pierde antes de que la app llegue al teléfono. Si dice que no, no pasa nada.
    @Test func siNoAceptaPerderAlgoNoSeInstala() async throws
    {
        let m = try Mundo()
        m.acepta = false
        #expect(await self.codigo(m, .install(try self.app(m, [self.avisos: "production"]))) == "cancelada")
        #expect(m.telefono.intentos == 0 && m.instaladas.isEmpty && Firma.informes.intentos.todos().isEmpty)
        #expect(m.preguntas.filter { $0.hasPrefix("pierde:") }.count == 1 && m.preguntas.last?.contains("Push Notifications") == true, "\(m.preguntas)")
        // sin nada que perder ni se pregunta
        try await m.hacer(.install(self.app(m)))
        #expect(m.preguntas.filter { $0.hasPrefix("pierde:") }.count == 1)
    }
    
    /// Lo aceptado no se vuelve a preguntar al firmarla otra vez, ni en un respaldo. Si pierde otra cosa, sí.
    @Test func loAceptadoSePreguntaUnaSolaVez() async throws
    {
        let m = try Mundo()
        let cuantas = { m.preguntas.filter { $0.hasPrefix("pierde:") }.count }
        try await m.hacer(.install(self.app(m, [self.avisos: "production"])))
        #expect(cuantas() == 1)
        let app = m.instaladas[0]
        for op in [AppOperation.resign(app), .backup(app), .deactivate(app), .activate(app), .refresh(app), .update(try self.app(m, [self.avisos: "production"]))] { try await m.hacer(op) }
        #expect(cuantas() == 1, "\(m.preguntas)")
        try await m.hacer(.update(self.app(m, [self.avisos: "production", "com.apple.developer.networking.networkextension": ["packet-tunnel-provider"]])))
        #expect(cuantas() == 2 && m.preguntas.last?.contains("Push Notifications") == false, "\(m.preguntas)")
    }
    
    /// Con datos móviles se juntan los perfiles de varias apps y se mandan de una vez.
    @Test func renovarPorLotes() async throws
    {
        let m = try Mundo()
        for n in 1 ... 2 { try await m.hacer(.install(m.app("com.ejemplo.a\(n)", [Firma.grupos: ["group.com.ejemplo.a\(n)"]], [".widget": [Firma.grupos: ["group.com.ejemplo.a\(n)"]]]))) }
        let antes = m.instaladas.map { m.telefono.perfiles[$0.resignedBundleIdentifier]!.uuid }
        try await m.renovarPorLotes(m.instaladas)
        for (app, viejo) in zip(m.instaladas, antes)
        {
            try m.telefono.abrir(app.resignedBundleIdentifier)
            #expect(app.expirationDate == m.telefono.perfiles[app.resignedBundleIdentifier]?.expirationDate) // si no, la vuelve a renovar cada día
            #expect(m.telefono.perfiles[app.resignedBundleIdentifier]?.uuid != viejo && Firma.informes.uno(app.resignedBundleIdentifier)?.renovada != nil)
        }
        // si a una le falta un grupo en el perfil nuevo, esa no entra, y las demás sí
        m.portal.callaGrupos = ["group.com.ejemplo.a1.ABCDE12345"]
        await #expect(throws: (any Error).self) { try await m.renovarPorLotes([m.instaladas[0]]) }
        try await m.renovarPorLotes([m.instaladas[1]])
        for app in m.instaladas { try m.telefono.abrir(app.resignedBundleIdentifier) }
        #expect(Firma.informes.intentos.uno(m.instaladas[0].resignedBundleIdentifier)?.hallazgos.contains { $0.codigo == "PROFILE-008" } == true)
    }
    
    /// La app instalada está firmada con un certificado que ya no viene en el perfil nuevo: renovarla la dejaría sin abrir.
    @Test func renovarConUnPerfilDeOtroCertificadoSeDetiene() async throws
    {
        let m = try Mundo()
        let bueno = try m.cuenta.perfil("com.ejemplo.d", [Firma.grupos: ["group.com.ejemplo.d"]])
        try await m.hacer(.install(m.app("com.ejemplo.d", [Firma.grupos: ["group.com.ejemplo.d"]]))) { $0.overrideProvisioningProfile = bueno }
        let t = try Taller(); defer { t.limpiar() }
        let otro = try ALTProvisioningProfile(data: t.perfil("com.ejemplo.d", [Firma.grupos: ["group.com.ejemplo.d"]], llave: Taller.otra).bytes)
        (ProfileManager.shared.guardados[otro.uuid], ProfileManager.shared.asignados["com.ejemplo.d"]) = (otro, otro.uuid)
        #expect(await self.codigo(m, .refresh(m.instaladas[0])) == "PROFILE-002")
        try m.telefono.abrir("com.ejemplo.d")
        // ni se firma con él
        let dice = await self.codigo(m, .resign(m.instaladas[0]))
        #expect(dice == "PROFILE-002" && m.telefono.intentos == 1)
    }
    
    /// AleStore se cierra mientras se instala a sí misma. Al abrirse sabe si entró.
    @Test func elInformeDeAleStoreSeCierraAlVolverAAbrirse() async throws
    {
        let m = try Mundo()
        let suya = try m.ponerAleStore(con: m.cuenta), id = suya.resignedBundleIdentifier
        try await m.hacer(.resign(suya))
        #expect(Firma.informes.uno(id)?.instalada == true && Firma.informes.intentos.uno(id) == nil)
        // la siguiente no llega a terminar
        var x = try #require(Firma.informes.uno(id))
        (x.instalada, x.cuando) = (nil, Date())
        try Firma.informes.intentos.guardar(x)
        Firma.cerrarElSuyo(instalada: false)
        #expect(Firma.informes.intentos.uno(id)?.rechazo?.quien == "sin_saber" && Firma.informes.uno(id)?.instalada == true)
    }
}
