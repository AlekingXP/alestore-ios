import Foundation
import Testing
@testable import SideSign
@testable import SideStore

private let deAleStore = "net.ale-king-xp.alestore", suGrupo = "group.net.ale-king-xp.alestore"

/// La llave privada de la cuenta y el lugar de AleStore: quién los recibe y quién no. Cada operación de este banco mira además, al terminar, que no haya una
/// llave a la vista en ningún sitio (`Mundo.hacer`).
extension Flujo
{
    private func aleStore(_ m: Mundo, marca: String = "") throws -> ALTApplication
    {
        let app = try m.app(deAleStore, [Firma.grupos: [suGrupo]], [".AltWidget": [Firma.grupos: [suGrupo]]])
        if !marca.isEmpty { try Data(marca.utf8).write(to: app.fileURL.appendingPathComponent("marca.txt")) }
        return app
    }
    
    /// Los archivos con nombre de llave que hay dentro de una app instalada.
    private func dentro(_ m: Mundo, _ id: String) -> [String] { Firma.archivos(de: m.telefono.carpetas[id]!).filter { $0.contains("ALTCertificate") } }
    private func guardadas() -> [String] { Firma.archivos(de: InstalledApp.appsDirectoryURL).filter { $0.contains("ALTCertificate") } }
    private func temporales() -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: Mundo.raiz.appendingPathComponent("tmp").path)) ?? []).filter { $0 != "W.appex" } }
    
    private func porQue(_ m: Mundo, _ op: AppOperation) async -> String?
    {
        do { try await m.hacer(op); return nil } catch { return (error as? Firma.NoSePudo)?.codigo ?? (error is CancellationError ? "cancelada" : "\(error)") }
    }
    
    /// Con los dos motores, y también en el IPA que se manda y en el que se exporta a Documentos.
    @Test func ningunaAppLlevaLaLlave() async throws
    {
        for anterior in [false, true]
        {
            let m = try Mundo()
            UserDefaults.standard.usaMotorAnterior = anterior
            (m.exporta, m.mandaIPA, m.vigila) = (true, true, true)
            let grupo = [Firma.grupos: ["group.com.ejemplo.d"]]
            try await m.hacer(.install(m.app("com.ejemplo.d", grupo, [".widget": grupo])))
            let app = m.instaladas[0], id = app.resignedBundleIdentifier
            for paso in [AppOperation.resign(app), .refresh(app), .backup(app), .deactivate(app), .activate(app), .backup(app), .restore(app), .resign(app)]
            {
                try await m.hacer(paso)
                #expect(m.llavesALaVista.isEmpty && m.enTemporales.isEmpty && self.guardadas().isEmpty && self.temporales().isEmpty, "\(paso), motor anterior \(anterior)")
                if case .deactivate = paso { continue }
                #expect(self.dentro(m, id).isEmpty, "\(paso), motor anterior \(anterior)")
            }
            // el ayudante de respaldos también se exportó
            let exportadas = try FileManager.default.contentsOfDirectory(atPath: Mundo.raiz.appendingPathComponent("Documentos/ResignedApps").path)
            #expect(exportadas.count == 2, "\(exportadas)")
        }
    }
    
    /// Llamarse como AleStore no da su llave ni su carpeta. LiveContainer tampoco la recibe: no la lee de ahí, la pide por un enlace.
    @Test func llamarseComoAleStoreNoDaNada() async throws
    {
        for anterior in [false, true]
        {
            for id in [deAleStore + ".extra", deAleStore + ".juego.AltWidget", deAleStore + "falsa", deAleStore + ".abcde12345", "com.kdt.livecontainer", "com.kdt.livecontainerfalsa"]
            {
                let m = try Mundo()
                UserDefaults.standard.usaMotorAnterior = anterior
                #expect(!id.isAltStoreAppID, "\(id)")
                try await m.hacer(.install(m.app(id, [:])))
                #expect(self.dentro(m, m.instaladas[0].resignedBundleIdentifier).isEmpty && m.telefono.grupos(m.instaladas[0].resignedBundleIdentifier) == [[]] && m.huellasPreguntadas.isEmpty, "\(id)")
                // ni al respaldarla: el ayudante entra en su lugar
                try await m.hacer(.backup(m.instaladas[0]))
            }
        }
        for id in [deAleStore, deAleStore + ".ABCDE12345", deAleStore + ".AltWidget", deAleStore + ".ABCDE12345.AltWidget"] { #expect(id.isAltStoreAppID, "\(id)") }
    }
    
    /// Una IPA que exportó la 0.1.7 trae la llave de quien la firmó. No entra al iPhone, se dice, y la revisión no la echa de menos.
    @Test func laLlaveQueTraiaElPaqueteSeQuitaYSeDice() async throws
    {
        for anterior in [false, true]
        {
            let m = try Mundo()
            UserDefaults.standard.usaMotorAnterior = anterior
            let app = try m.app("com.ejemplo.d", [:], [".widget": [:]])
            try Taller.otra.p12.write(to: app.fileURL.appendingPathComponent("ALTCertificate.p12"))
            try Taller.otra.der.write(to: app.fileURL.appendingPathComponent("PlugIns/widget.appex/ALTCertificate.der"))
            for op in [AppOperation.install(app), .resign(m.instaladas.first ?? InstalledApp())]
            {
                if case .resign(let x, _) = op, x.appBundleFingerprint == nil { continue }
                let c = try await m.hacer(op), informe = try #require(c.informeDeFirma)
                #expect(informe.bien == true && !informe.hallazgos.contains { $0.codigo == "VERIFY-006" }, "\(informe.hallazgos)")
                #expect(informe.hallazgos.filter { $0.codigo == "CERT-004" }.map(\.parte).sorted() == ["", "PlugIns/widget.appex"])
            }
            #expect(self.dentro(m, "com.ejemplo.d.ABCDE12345").isEmpty && self.guardadas().isEmpty && m.llavesALaVista.isEmpty)
            // la siguiente vez ya no hay nada que quitar ni que decir
            let c = try await m.hacer(.resign(m.instaladas[0]))
            #expect(c.informeDeFirma?.bien == true && c.informeDeFirma?.hallazgos.contains { $0.codigo == "CERT-004" } == false)
        }
    }
    
    /// Una copia que guardó una versión de antes, con la llave dentro: se limpia sola al arrancar, y si no se pudo, al volver a firmar.
    @Test func lasCopiasGuardadasSeLimpian() async throws
    {
        for alArrancar in [true, false]
        {
            let m = try Mundo()
            try await m.hacer(.install(m.app("com.ejemplo.d", [:])))
            let app = m.instaladas[0], limpia = app.appBundleFingerprint!
            try m.cuenta.llave.p12.write(to: app.fileURL.appendingPathComponent("ALTCertificate.p12"))
            app.appBundleFingerprint = AppBundleFingerprint.compute(for: app.fileURL)
            try FileManager.default.moveItem(at: InstalledApp.payloadURL(forSignature: limpia).deletingLastPathComponent(), to: app.fileURL.deletingLastPathComponent())
            #expect(!m.llavesALaVista.isEmpty && app.appBundleFingerprint != limpia)
            if alArrancar
            {
                let vieja = app.fileURL.deletingLastPathComponent(), sinCopia = InstalledApp()
                sinCopia.appBundleFingerprint = "no está"
                #expect(CacheAppOperation.quitarLlaves(deLasCopiasDe: [app, sinCopia, InstalledApp()]) == [vieja])
                // la vieja no se toca hasta que la huella nueva está guardada: si la base falla, la app no se queda sin su paquete
                #expect(app.appBundleFingerprint == limpia && sinCopia.appBundleFingerprint == "no está" && FileManager.default.fileExists(atPath: vieja.path))
                #expect(FileManager.default.fileExists(atPath: app.fileURL.path) && Firma.llaves(en: app.fileURL).isEmpty)
                try FileManager.default.removeItem(at: vieja)
                #expect(CacheAppOperation.quitarLlaves(deLasCopiasDe: [app]).isEmpty && self.temporales().isEmpty)
            }
            let c = try await m.hacer(.resign(app))
            #expect(c.informeDeFirma?.bien == true && c.informeDeFirma?.hallazgos.contains { $0.codigo == "VERIFY-006" } == false && m.llavesALaVista.isEmpty)
        }
    }
    
    // MARK: AleStore
    
    /// En su misma carpeta conserva el llavero: no le hace falta llave dentro. La que le puso la computadora se queda por el camino.
    @Test func aleStoreSeActualizaSinLlave() async throws
    {
        for anterior in [false, true]
        {
            let m = try Mundo(), app = try m.ponerAleStore(con: Mundo.gratuita, conLlave: true), id = app.resignedBundleIdentifier
            UserDefaults.standard.usaMotorAnterior = anterior
            #expect(self.dentro(m, id) == ["ALTCertificate.p12"] && self.guardadas().isEmpty)
            let c = try await m.hacer(.resign(app))
            #expect(self.dentro(m, id).isEmpty && m.llavesALaVista.isEmpty && c.esAleStoreDeVerdad && c.informeDeFirma?.bien == true)
            #expect(c.informeDeFirma?.hallazgos.contains { ["CERT-004", "VERIFY-006"].contains($0.codigo) } == false)
            // volver a instalarla desde su propia copia no es traerla de fuera
            for paso in [AppOperation.reinstall(app), .refresh(app)] { #expect(try await m.hacer(paso).esAleStoreDeVerdad, "\(paso)") }
            try m.telefono.abrir(id)
            #expect(m.huellasPreguntadas.isEmpty && self.dentro(m, id).isEmpty)
        }
    }
    
    /// Firmada para otra cuenta es otra app, con el llavero vacío. Se lleva la llave, y solo la abre quien entra en esa cuenta.
    @Test func aleStoreParaOtraCuentaLlevaSuLlaveCifrada() async throws
    {
        for anterior in [false, true]
        {
            let m = try Mundo(), app = try m.ponerAleStore(con: Mundo.gratuita)
            UserDefaults.standard.usaMotorAnterior = anterior
            m.cuenta = Mundo.otra
            let c = try await m.hacer(.resign(app)), id = deAleStore + ".QQQQQ77777"
            #expect(c.informeDeFirma?.bien == true && self.dentro(m, id) == ["ALTCertificate.p12"] && m.llavesALaVista.isEmpty)
            let p12 = try Data(contentsOf: m.telefono.carpetas[id]!.appendingPathComponent("ALTCertificate.p12")), suyo = Mundo.otra.certificado
            let abierto = try Firma.P12.abrir(p12, clave: "MAQUINA-" + suyo.serialNumber)
            #expect(abierto.certificado == suyo.data && abierto.llave == suyo.privateKey)
            // con este número busca su llave al entrar: el del certificado que la firmó, sea o no el de la cuenta que está dentro
            #expect(m.telefono.apps[id]?[0].info["ALTCertificateID"] as? String == suyo.serialNumber)
            // el número de serie va a la vista en la firma: hasta la 0.1.7 era la clave
            for mala in ["", suyo.serialNumber] { #expect(throws: Firma.P12.Falla.claveMala) { try Firma.P12.abrir(p12, clave: mala) } }
            // en la carpeta compartida no queda ni cifrada
            #expect(self.guardadas().isEmpty)
        }
        // sin el dato con que se cifra no se mete en claro: se queda fuera
        let m = try Mundo(), app = try m.ponerAleStore(con: Mundo.gratuita)
        (m.cuenta, m.sinMaquina) = (Mundo.otra, true)
        try await m.hacer(.resign(app))
        #expect(self.dentro(m, deAleStore + ".QQQQQ77777").isEmpty)
    }
    
    /// La app se firma con el certificado del perfil que la persona le puso, que puede no ser el que está activo en la cuenta.
    @Test func aleStoreSeApuntaElCertificadoConQueSeFirma() async throws
    {
        let m = try Mundo(), app = try m.ponerAleStore(con: Mundo.gratuita), id = app.resignedBundleIdentifier
        let otro = Mundo.segunda, suyo = try otro.perfil(id, [Firma.grupos: [m.grupoDeAleStore]])
        (ProfileManager.shared.guardados[suyo.uuid], ProfileManager.shared.asignados[app.bundleIdentifier], m.unSoloPerfil) = (suyo, suyo.uuid, true)
        let c = try await m.hacer(.resign(app))
        #expect(c.informeDeFirma?.bien == true && otro.certificado.serialNumber != m.cuenta.certificado.serialNumber)
        #expect(m.telefono.apps[id]?[0].info["ALTCertificateID"] as? String == otro.certificado.serialNumber)
    }
    
    /// Una IPA con el identificador de AleStore que no viene de donde se publica: iOS la tomaría por una actualización, con su llavero.
    @Test func unaAleStoreDeFueraSePregunta() async throws
    {
        let m = try Mundo(), suya = try m.ponerAleStore(con: Mundo.gratuita), id = suya.resignedBundleIdentifier, falsa = try self.aleStore(m, marca: "de fuera")
        let marca = { FileManager.default.fileExists(atPath: m.telefono.carpetas[id]!.appendingPathComponent("marca.txt").path) }
        let copias = { ((try? FileManager.default.contentsOfDirectory(atPath: InstalledApp.appsDirectoryURL.appendingPathComponent("Payloads").path)) ?? []).sorted() }
        let antes = copias()
        m.confirma = false
        #expect(await self.porQue(m, .install(falsa)) == "cancelada")
        // se pregunta con su huella, y hasta que se contesta no se ha pedido, guardado ni instalado nada
        #expect(m.huellasPreguntadas.count == 1 && m.huellasPreguntadas[0]?.count == 64 && m.portal.pedidos().isEmpty && copias() == antes && !marca() && self.temporales().isEmpty)
        
        m.confirma = true
        let c = try await m.hacer(.install(falsa))
        #expect(m.huellasPreguntadas.count == 2 && marca() && c.esAleStoreDeVerdad && c.origenDeAleStore == .confirmada && self.dentro(m, id).isEmpty)
    }
    
    @Test func laPublicadaNoPregunta() async throws
    {
        let sitio = AppConstants.Sources.aleStoreOwnDownloadsPrefix + "v0.1.8/AleStore-0.1.8.ipa"
        let casos = [(sitio, "la suya", 0), (sitio, String(repeating: "0", count: 64), 1), (sitio, nil, 1), ("https://malo.example/AleStore-0.1.8.ipa", "la suya", 1)]
        for (enlace, huella, preguntas) in casos
        {
            let m = try Mundo(), suya = try m.ponerAleStore(con: Mundo.gratuita), version = AppVersion()
            (version.downloadURL, version.sha256, m.version) = (URL(string: enlace)!, huella, version)
            let c = try await m.hacer(.update(self.aleStore(m)))
            #expect(m.huellasPreguntadas.count == preguntas && c.origenDeAleStore == (preguntas == 0 ? .publicada : .confirmada) && self.dentro(m, suya.resignedBundleIdentifier).isEmpty, "\(enlace) \(huella ?? "sin huella") \(m.huellasPreguntadas) \(String(describing: c.origenDeAleStore)) \(self.dentro(m, suya.resignedBundleIdentifier))")
        }
    }
    
    /// Con el identificador escrito a mano, con otras mayúsculas o con el ayudante de respaldos: nada que no sea ella termina en su sitio.
    @Test func nadieMasOcupaElLugarDeAleStore() async throws
    {
        for anterior in [false, true]
        {
            let m = try Mundo(), suya = try m.ponerAleStore(con: Mundo.gratuita), id = suya.resignedBundleIdentifier
            UserDefaults.standard.usaMotorAnterior = anterior
            try await m.hacer(.refresh(suya)) // con ella registrada en la cuenta, Apple contesta con su identificador
            let mala = try m.app("com.ejemplo.d", [:]), mayusculas = try m.app("net.ale-king-xp.AleStore", [:])
            for op in [AppOperation.install(mala, customBundleIdentifier: deAleStore), .install(mayusculas), .backup(suya)]
            {
                #expect(await self.porQue(m, op) == "SIGN-001", "\(op)")
                #expect(ALTApplication(fileURL: m.telefono.carpetas[id]!)?.name == "AleStore" || m.telefono.carpetas[id] != nil)
                #expect(!m.telefono.esElAyudante(id) && m.llavesALaVista.isEmpty && self.temporales().isEmpty, "\(op)")
            }
            try m.telefono.abrir(id)
        }
    }
    
    // MARK: Lo de antes, y lo que queda a medias
    
    /// La 0.1.7 metía la llave en todas y no lo dejaba apuntado. Renovar no la quita; volver a firmar sí.
    @Test func lasDeAntesSeSenalan() async throws
    {
        let m = try Mundo()
        for x in ["com.ejemplo.a", "com.ejemplo.b"] { try await m.hacer(.install(m.app(x, [:]))) }
        let (a, b) = (m.instaladas[0], m.instaladas[1]), ids = m.instaladas.map(\.resignedBundleIdentifier)
        #expect(Firma.conLlaveDeAntes(ids + [deAleStore + ".ABCDE12345"]).isEmpty)
        UserDefaults.standard.removeObject(forKey: "firmadasSinLlave") // como quedan al actualizar desde la 0.1.7
        #expect(Firma.conLlaveDeAntes(ids) == ids.sorted())
        try await m.hacer(.refresh(a))
        #expect(Firma.conLlaveDeAntes(ids) == ids.sorted())
        try await m.hacer(.resign(a))
        #expect(Firma.conLlaveDeAntes(ids) == [b.resignedBundleIdentifier])
        // si no llegó a instalarse, la que sigue en el iPhone es la de antes
        m.telefono.rechaza = "0xe8008015"
        #expect(await self.porQue(m, .resign(b)) != nil)
        #expect(Firma.conLlaveDeAntes(ids) == [b.resignedBundleIdentifier])
        m.telefono.rechaza = nil
        try await m.hacer(.backup(b))
        #expect(Firma.conLlaveDeAntes(ids).isEmpty)
    }
    
    /// Quien se pasó de la 0.1.7 a esta lleva la llave también dentro de AleStore. Va la última: al cambiarla, iOS la cierra.
    @Test func aleStoreTambienSeSenalaSiLaLlevaALaVista() async throws
    {
        let m = try Mundo(), suya = try m.ponerAleStore(con: Mundo.gratuita, conLlave: true), id = suya.resignedBundleIdentifier
        #expect(Firma.aleStoreTieneLaLlaveALaVista && Firma.conLlaveDeAntes([id, id + ".AltWidget", "com.z.otra"]) == ["com.z.otra", id])
        try await m.hacer(.resign(suya))
        #expect(!Firma.aleStoreTieneLaLlaveALaVista && Firma.conLlaveDeAntes([id]).isEmpty)
        // la que va para otra cuenta la lleva cifrada: no hay nada que avisar en ella
        let p12 = try Firma.P12.cifrar(certificado: Mundo.otra.certificado.data!, llave: Mundo.otra.certificado.privateKey, clave: "la de la máquina")
        try p12.write(to: m.telefono.carpetas[id]!.appendingPathComponent("ALTCertificate.p12"))
        #expect(!Firma.aleStoreTieneLaLlaveALaVista)
    }
    
    /// Un fallo de la red trae la dirección entera, y la de SideJITServer lleva el identificador del iPhone. El registro se comparte al pedir ayuda.
    @Test func elRegistroTapaElIdentificadorDelIPhone()
    {
        let (udid, servidor) = ("00008110-000A1B2C3D4E5F60", "http://192.168.1.20:8080/")
        let falla = "No se pudo: Error Domain=NSURLErrorDomain Code=-1004 \"Could not connect to the server.\" UserInfo={NSErrorFailingURLStringKey=\(servidor)\(udid)/com.ejemplo.app/, _kCFStreamErrorCodeKey=61}"
        for x in [falla, "SideJITServer response: 'Could not find device \(udid)'", "{\"udid\": \"\(String(repeating: "0a", count: 20))\"}"]
        {
            let sale = formatLogMessage(x)
            #expect(!sale.contains(udid) && !sale.contains(String(repeating: "0a", count: 20)) && sale.contains("…"), "\(sale)")
        }
        #expect(formatLogMessage(falla).contains("\(servidor)…5F60/com.ejemplo.app/"))
    }
    
    /// La identidad del aparato solo sirve con el número con que se registró. Sin él, en el iPhone nuevo se borraba al primer uso.
    @Test func laCuentaExportadaLlevaElNumeroDeSuIdentidad() throws
    {
        let cuenta = ImportedAccount(email: "persona@ejemplo.com", password: nil, certificateData: Data([1, 2]), certificatePassword: "x", anisetteIdentifier: "yo", anisetteAdiBlob: "adi", anisetteSerialNumber: "C02000000000")
        let vuelve = try JSONDecoder().decode(ImportedAccount.self, from: JSONEncoder().encode(cuenta))
        #expect(vuelve.anisetteSerialNumber == "C02000000000" && vuelve.anisetteAdiBlob == "adi" && vuelve.anisetteIdentifier == "yo" && vuelve.certificateType == .encrypted)
        // las de la 0.1.7 no lo llevan, y las de antes tienen otros nombres. Se siguen leyendo
        let deAntes = [#"{"version":"2.0","email":"a@b.c","certificateData":"AQI=","certType":"unencrypted","anisetteIdentifier":"yo","anisetteAdiBlob":"adi"}"#,
                       #"{"email":"a@b.c","password":"p","cert":"AQI=","certpass":"","local_user":"yo","adiPB":"adi"}"#]
        for x in deAntes
        {
            let y = try JSONDecoder().decode(ImportedAccount.self, from: Data(x.utf8))
            #expect(y.anisetteSerialNumber == nil && y.anisetteAdiBlob == "adi" && y.certificateData == Data([1, 2]) && y.certificateType == .unencrypted)
        }
    }
    
    /// Con una cuenta gratuita caben tres. La cuarta se dice antes de bajarla y de gastar un identificador, no cuando el iPhone la rechaza ya firmada.
    @Test func laCuartaAppSeDiceAntesDeFirmar() async throws
    {
        let m = try Mundo()
        for x in ["a", "b", "c"] { try await m.hacer(.install(m.app("com.ejemplo.\(x)", [:]))) }
        _ = m.portal.pedidos()
        let cuarta = try m.app("com.ejemplo.d", [:])
        #expect(await self.porQue(m, .install(cuarta)) == "ACCOUNT-002")
        #expect(m.portal.pedidos().isEmpty && m.instaladas.count == 3 && self.temporales().isEmpty)
        do { try await m.hacer(.install(cuarta)) } catch { #expect(error.localizedDescription.contains("caben 3") && error.localizedDescription.contains("ya hay 3")) }
        // otra copia de una que ya está ocupa otro sitio. Volver a poner la misma, no
        #expect(await self.porQue(m, .install(cuarta, customBundleIdentifier: "com.ejemplo.a.dos")) == "ACCOUNT-002")
        for paso in [AppOperation.install(try m.app("com.ejemplo.a", [:])), .resign(m.instaladas[0]), .refresh(m.instaladas[1])] { #expect(await self.porQue(m, paso) == nil, "\(paso)") }
        // al desactivar una queda sitio, y la desactivada sigue respaldada
        try await m.hacer(.deactivate(m.instaladas[2]))
        #expect(await self.porQue(m, .install(cuarta)) == nil && m.instaladas.count == 4)
        
        // con un perfil puesto a mano puede ser de una cuenta de pago: no se corta el paso
        let suya = Mundo.dePago
        let perfil = try suya.perfil("com.ejemplo.e", [:])
        (ProfileManager.shared.guardados[perfil.uuid], ProfileManager.shared.asignados["com.ejemplo.e"]) = (perfil, perfil.uuid)
        #expect(await self.porQue(m, .install(try m.app("com.ejemplo.e", [:]))) != "ACCOUNT-002")
    }
    
    /// Apple no dice un número para las cuentas de pago, así que AleStore tampoco lo inventa.
    @Test func laCuentaDePagoNoTieneEseTope() async throws
    {
        let m = try Mundo(Mundo.dePago)
        for x in ["a", "b", "c", "d"] { try await m.hacer(.install(m.app("com.ejemplo.\(x)", [:]))) }
        #expect(m.instaladas.count == 4)
    }
    
    /// Falle donde falle, en la carpeta temporal no se queda una copia de la app.
    @Test func laCarpetaTemporalQuedaVacia() async throws
    {
        let m = try Mundo(), app = try m.app("com.ejemplo.d", [:])
        try Taller.otra.p12.write(to: app.fileURL.appendingPathComponent("ALTCertificate.p12"))
        m.telefono.rechaza = "0xe8008015"
        #expect(await self.porQue(m, .install(app)) != nil)
        #expect(self.temporales().isEmpty && m.llavesALaVista.isEmpty)
        m.telefono.rechaza = nil
        try await m.hacer(.install(app))
        for paso in [AppOperation.refresh(m.instaladas[0]), .deactivate(m.instaladas[0])]
        {
            try await m.hacer(paso)
            #expect(self.temporales().isEmpty, "\(paso)")
        }
    }
}
