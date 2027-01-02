import Foundation
import SideSign

/// Una persona con su cuenta de Apple, su iPhone y AleStore. Recorre los mismos pasos que la app, en su mismo orden (`PipelineStepDefinition`), con su misma
/// vuelta atrás (`Recorrido`) y con el código de la app en todos los que tocan la firma, los datos o lo que se manda al teléfono.
final class Mundo: @unchecked Sendable
{
    struct Cuenta
    {
        let equipo: ALTTeam
        let llave: Taller.Llave
        let certificado: ALTCertificate
        
        init(_ equipo: String, _ tipo: ALTTeamType, _ llave: Taller.Llave) throws
        {
            self.equipo = ALTTeam(identifier: equipo, name: "Prueba", type: tipo)
            self.llave = llave
            self.certificado = try ALTCertificate(p12Data: llave.p12)
        }
        
        func perfil(_ id: String, _ mas: [String: Any], dias: Double = 6, cabecera: [String: Any] = [:]) throws -> ALTProvisioningProfile
        {
            let t = try Taller()
            defer { t.limpiar() }
            return try ALTProvisioningProfile(data: t.perfil(id, mas, llave: self.llave, equipo: self.equipo.identifier, dias: dias, gratuito: self.equipo.type == .free, cabecera: cabecera).bytes)
        }
    }
    
    static let gratuita = try! Cuenta("ABCDE12345", .free, Taller.buena)
    static let otra = try! Cuenta("QQQQQ77777", .free, .nueva("QQQQQ77777"))
    static let dePago = try! Cuenta("PPPPP55555", .individual, .nueva("PPPPP55555"))
    /// El mismo equipo que la gratuita, con otro certificado.
    static let segunda = try! Cuenta("ABCDE12345", .free, .nueva("ABCDE12345"))
    static let cuentas = [gratuita, otra, dePago, segunda]
    
    nonisolated(unsafe) static var actual: Mundo!
    static let raiz = FileManager.default.temporaryDirectory.appendingPathComponent("flujo-\(ProcessInfo.processInfo.processIdentifier)")
    
    var cuenta: Cuenta
    /// Con qué está firmada la AleStore que corre. Casi ninguna prueba la instala: basta con saber su grupo.
    var (idDeAleStore, grupoDeAleStore): (String, String)
    let portal = Portal()
    let telefono = Telefono()
    private(set) var instaladas: [InstalledApp] = []
    private(set) var ayudante: URL!
    /// Las extensiones que la persona quita al instalar.
    var quita: (ALTApplication) -> Bool = { _ in false }
    /// Y si las firma todas con el perfil de la app, para gastar un solo identificador.
    var unSoloPerfil = false
    /// Lo que se le va diciendo a la persona mientras dura la última operación.
    var dichos: [String] = []
    /// Lo que se le pregunta por el camino y lo que contesta: si acepta perder algo de lo que la app pide (nada, si AleStore trabaja sin nadie delante), y si
    /// sigue sin los archivos que no se dejan copiar.
    var (acepta, sigueSinArchivos): (Bool?, Bool) = (true, false)
    /// Y si devuelve un respaldo que AleStore no reconoce.
    var aceptaDeFuera = false
    private(set) var preguntas: [String] = []
    /// Con qué identificador sigue si el paquete no es el que anunciaba la fuente, y si quita las partes que no se pueden instalar. Nada: no hay a quién preguntar.
    var (decideFuente, quitaLoQueNoSirve): (SourceMismatchDecision?, Bool?) = (.usePackageID, true)
    private let candado = NSLock()
    func pregunta(_ x: String) { self.candado.withLock { self.preguntas.append(x) } }
    func olvidarPreguntas() { self.candado.withLock { self.preguntas = [] } }
    /// Lo que pasa justo antes de un paso, con cuántas veces va ya: ahí se corta la conexión, se cancela o se estropea algo.
    var antesDe: (PipelineStep, Int, InstallAppOperationContext) async throws -> Void = { _, _, _ in }
    /// Los ajustes de mandar un IPA y de guardar copia de lo firmado, y si la base de datos no se deja guardar.
    var (mandaIPA, exporta, noGuarda) = (false, false, false)
    private var manejador: Manejador!
    
    init(_ cuenta: Cuenta = Mundo.gratuita) throws
    {
        self.cuenta = cuenta
        (self.idDeAleStore, self.grupoDeAleStore) = ("net.ale-king-xp.alestore." + cuenta.equipo.identifier, "group.net.ale-king-xp.alestore." + cuenta.equipo.identifier)
        (ProfileManager.shared.guardados, ProfileManager.shared.asignados) = ([:], [:])
        try? FileManager.default.removeItem(at: Self.raiz)
        try FileManager.default.createDirectory(at: Self.raiz.appendingPathComponent("tmp"), withIntermediateDirectories: true)
        Self.actual = self
        UserDefaults.standard.usaMotorAnterior = false
        Self.olvidar()
        UserDefaults.standard.ayudantesPuestos = [:]
        Keychain.shared.sellos = [:]
        PerformBackupRestoreOperation.Patience.current = .init(silence: 0.4, step: 0.01, attempts: 3)
        self.manejador = Manejador()
        // como sale de Xcode: el grupo todavía no tiene nombre
        self.ayudante = try FileManager.default.zipAppBundle(at: self.app("net.ale-king-xp.alestore.SideBackup", [Firma.grupos: ["group.$(APP_GROUP_IDENTIFIER)"]]).fileURL)
    }
    
    /// Una app como llega: firmada por quien la hizo, con otra cuenta y con los permisos que le puso. Las extensiones, por el final de su identificador. `ids`: el
    /// de alguna que no empieza como el de la app.
    func app(_ id: String, _ permisos: [String: Any], _ extensiones: [String: [String: Any]] = [:], carpeta: String = "PlugIns", equipo: String = "ZZZZZ99999", ids: [String: String] = [:]) throws -> ALTApplication
    {
        let x = Self.raiz.appendingPathComponent("llegan").appendingPathComponent(UUID().uuidString).appendingPathComponent("\(id.split(separator: ".").last!).app")
        try FileManager.default.createDirectory(at: x.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: Taller.muestras.appendingPathComponent("capacidades"), to: x)
        let widget = Self.raiz.appendingPathComponent("llegan/W.appex")
        try? FileManager.default.removeItem(at: widget)
        try FileManager.default.moveItem(at: x.appendingPathComponent("PlugIns/W.appex"), to: widget)
        try FileManager.default.removeItem(at: x.appendingPathComponent("PlugIns"))
        
        var sellos: [String: [String: Firma.Valor]] = [:]
        for (fin, pide) in [("", permisos)] + extensiones.sorted(by: { $0.key < $1.key })
        {
            let ruta = fin.isEmpty ? "" : "\(carpeta)/\(fin.dropFirst()).appex"
            let sitio = fin.isEmpty ? x : x.appendingPathComponent(ruta)
            if !fin.isEmpty
            {
                try FileManager.default.createDirectory(at: sitio.deletingLastPathComponent(), withIntermediateDirectories: true)
                try FileManager.default.copyItem(at: widget, to: sitio)
            }
            try ALTApplication(fileURL: sitio)!.updateInfoPlist(with: ["CFBundleIdentifier": (ids[fin] ?? id + fin)])
            // sus permisos van tal cual, también lo que no debería estar ahí
            sellos[ruta] = Firma.Valor.diccionario(pide.merging(["application-identifier": "\(equipo).\(id + fin)", "com.apple.developer.team-identifier": equipo]) { $1 })
        }
        try Firma.sellar(x, p12: Taller.otra.p12, permisos: sellos)
        return ALTApplication(fileURL: x)!
    }
    
    /// Una app sin firma, con el nombre de sus grupos escrito en su código.
    func appSinFirma() throws -> ALTApplication
    {
        let x = Self.raiz.appendingPathComponent("llegan/indicios.app")
        try FileManager.default.createDirectory(at: x.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: Taller.muestras.appendingPathComponent("indicios"), to: x)
        // en la muestra el nombre va pegado a la cabecera, donde la firma escribe la suya. En una app de verdad está más adentro
        let programa = x.appendingPathComponent("App")
        var d = try Data(contentsOf: programa)
        d.replaceSubrange(8192 ..< 8192 + 25, with: Data("group.com.prueba.indicios".utf8))
        try d.write(to: programa)
        return ALTApplication(fileURL: x)!
    }
    
    /// Hace una operación entera. `decide`: lo que la persona escribe en las pantallas de personalizar, antes de firmar.
    @discardableResult
    func hacer(_ op: AppOperation, comun: SharedPipelineContext = .init(), porLotes: Bool = false, decide: @escaping (InstallAppOperationContext) -> Void = { _ in }) async throws -> InstallAppOperationContext
    {
        // igual que PipelineRunner.runPipeline: antes de bajar nada
        _ = try await PreflightChecksOperation(operations: [op], handler: self.manejador, context: StandaloneOperationContext(steps: .preflightChecks, dbBackgroundContext: NSManagedObjectContext())).execute()
        // igual que PipelineRunner.performPipeline
        let pasos = PipelineStepDefinition.steps(for: op)
        let c = InstallAppOperationContext(pipelineSteps: pasos, bundleIdentifier: op.bundleIdentifier, dbBackgroundContext: NSManagedObjectContext(), sharedContext: comun,
                                           handler: self.manejador, activeSigningCertificate: self.cuenta.certificado)
        (c.operacion, c.isCellularRefreshGroup) = (op, porLotes)
        self.dichos = []
        c.onStep = { [weak self] in self?.dichos.append($0) }
        switch op
        {
        case .install(_, let suyo), .update(_, let suyo), .reinstall(_, let suyo): c.customBundleIdentifier = suyo
        case .refresh, .activate, .deactivate, .deleteApp, .backup, .restore, .resign, .removeApp, .removeDeactivatedApp: break
        }
        if let app = op.app as? InstalledApp
        {
            c.installedApp = app
            c.appBundleFingerprint = app.appBundleFingerprint
            c.useMainProfile = app.useMainProfile
            c.customBundleIdentifier = app.customBundleIdentifier
            c.targetAppBundle = ALTApplication(fileURL: app.fileURL)
        }
        
        let veces = Veces()
        var recorrido = Recorrido<InstalledApp>(c) { paso, _ in
            try await self.antesDe(paso, veces.otra(paso), c)
            defer { if self.vigila, self.enTemporales.isEmpty { self.enTemporales = self.conLlave(Self.raiz) } }
            return try await self.hacer(paso, op, c, decide)
        }
        recorrido.espera = 0.01
        do { _ = try await recorrido.hacer(pasos) }
        catch
        {
            self.ultimo = c
            throw error
        }
        self.ultimo = c
        if let x = self.llavesALaVista.first, !x.hasPrefix("iPhone/apps/\(self.idDeAleStore)") { throw Telefono.Rechazo("Hay una llave privada a la vista en \(x)") }
        return c
    }
    /// Lo que averiguó la última operación, también si falló.
    private(set) var ultimo: InstallAppOperationContext!
    
    private final class Veces: @unchecked Sendable
    {
        private let candado = NSLock()
        private var van: [PipelineStep: Int] = [:]
        func otra(_ x: PipelineStep) -> Int { self.candado.withLock { self.van[x, default: 0] += 1; return self.van[x]! } }
    }
    
    private func hacer(_ paso: PipelineStep, _ op: AppOperation, _ c: InstallAppOperationContext, _ decide: (InstallAppOperationContext) -> Void) async throws -> InstalledApp?
    {
        switch paso
        {
        case .downloadApp:
            c.targetAppBundle = try await DownloadAppOperation(app: op.app, destinationURL: c.temporaryDirectory.appendingPathComponent("App.app"), context: c).execute()
            try self.apuntarDescarga(op, c)
            try await c.revisarLoDescargado()
        case .analizarPaquete:             _ = try await AnalizarPaqueteOperation(context: c).execute()
        case .cacheApp:                    _ = try await CacheAppOperation(context: c).execute()
        case .stageApp:                    _ = try await StageAppOperation(context: c).execute()
        case .userCustomization:           decide(c)
        case .patchInfoPlist:              try await PatchInfoPlistOperation(context: c).execute()
        case .removeAppExtensions:         _ = try await RemoveAppExtensionsOperation(context: c, localAppExtensions: nil).execute()
        case .updateAppCertificate:        try await UpdateAppCertificateOperation(context: c).execute()
        case .fetchProvisioningProfiles:   c.provisioningProfiles = try await FetchProvisioningProfilesOperation(context: c).execute()
        case .prepareAppExtensionBundleIDs: try await PrepareAppExtensionBundleIDsOperation(context: c).execute()
        case .embedSigningCert:            try await EmbedSigningCertOperation(context: c).execute()
        case .cleanStagedApp:              try await CleanStagedAppOperation(context: c).execute()
        case .resignApp:
            c.resignedAppBundle = try await ResignAppOperation(context: c).execute()
            try self.segundaOpinion(c)
        case .createIPA:                   _ = try await CreateIpaOperation(context: c).execute()
        case .exportResignedIPA:           _ = try await ExportResignedIpaOperation(context: c).execute()
        case .setAsideSignedApp:           try await SwapSignedAppOperation(.setAside, context: c).execute()
        case .useBackupApp:                try await SwapSignedAppOperation(.use(.backupApp), context: c).execute()
        case .useSignedApp:                try await SwapSignedAppOperation(.use(.app), context: c).execute()
        case .sendApp:                     _ = try await SendAppOperation(context: c).execute()
        case .installApp:                  try await self.instalar(c)
        case .cacheSigningCert:            try await CacheSigningCertOperation(context: c).execute()
        case .cacheResignedMetadata:       try await CacheResignedMetadataOperation(context: c).execute()
        case .refreshApp:                  c.installedApp = try await RefreshAppOperation(context: c).execute()
        case .stageBackupApp:              c.installedApp = try await StageBackupAppOperation(app: op.app as? InstalledApp, context: c).execute()
        case .backupAppData:               _ = try await PerformBackupRestoreOperation(action: .backup, context: c).execute()
        case .restoreAppData:              _ = try await PerformBackupRestoreOperation(action: .restore, context: c).execute()
        case .removeBackupData:            _ = try await RemoveBackupDataOperation(context: c).execute()
        case .removeApp:                   self.instaladas.removeAll { $0 === op.app as? InstalledApp }
        case .uninstallApp:                c.installedApp = try await UninstallAppOperation(context: c).execute()
        case .markAppInactive:             c.installedApp = try await MarkAppInactiveOperation(context: c).execute()
        case .markAppActive:               c.installedApp = try await MarkAppInactiveOperation(active: true, context: c).execute()
        // lo que ni firma, ni manda, ni toca datos: preguntar a Apple por los certificados, el icono, los permisos en pantalla y borrar los temporales, que los borra
        // también el recorrido
        case .verifyCertificate, .changeAppIcon, .verifyApp, .deactivateApp, .preflightChecks: break
        }
        return nil
    }
    
    /// Lo que quedó en los temporales de AleStore. Tiene que ser nada, salga bien o salga mal.
    var temporales: [String] { (try? FileManager.default.contentsOfDirectory(atPath: Self.raiz.appendingPathComponent("tmp").path)) ?? [] }
    
    /// Varias renovaciones con datos móviles: los perfiles se juntan y se mandan de una vez.
    func renovarPorLotes(_ apps: [InstalledApp]) async throws
    {
        let comun = SharedPipelineContext()
        for x in apps { try await self.hacer(.refresh(x), comun: comun, porLotes: true) }
        try await InjectBatchProfilesOperation(batches: Array(comun.pendingProfiles.values), context: StandaloneOperationContext(steps: .injectBatchProfiles, dbBackgroundContext: NSManagedObjectContext())).execute()
    }
    
    /// Ajustes, «Vaciar caché».
    func vaciarCache() async throws { _ = try await ClearAppCacheOperation(context: StandaloneOperationContext(steps: .clearAppCache, dbBackgroundContext: NSManagedObjectContext())).execute() }
    
    /// La carpeta donde AleStore busca el respaldo de una app.
    func respaldo(_ id: String) -> URL { self.telefono.carpeta(delGrupo: self.grupoDeAleStore).appendingPathComponent("Backups").appendingPathComponent(id) }
    
    /// AleStore puesta en el iPhone por otra herramienta: con el certificado y el perfil de esa cuenta, y sin nada apuntado. `grupo`: si no es el de siempre.
    func ponerAleStore(con cuenta: Cuenta, _ permisos: [String: Any] = [:], dias: Double = 6, grupo suyo: String? = nil, conLlave: Bool = false) throws -> InstalledApp
    {
        let id = Bundle.Info.appbundleIdentifier + "." + cuenta.equipo.identifier, grupo = [Firma.grupos: [suyo ?? "group." + id]]
        let app = try self.app(id, permisos.merging(grupo) { $1 }, [".AltWidget": grupo])
        if conLlave { try cuenta.llave.p12.write(to: app.fileURL.appendingPathComponent("ALTCertificate.p12")) }
        var e = Firma.Encargo(carpeta: app.fileURL, original: nil, p12: cuenta.llave.p12, perfiles: [:], pedidos: [:])
        for x in app.allAppBundles
        {
            let ruta = x.bundleIdentifier == id ? "" : "PlugIns/AltWidget.appex"
            e.perfiles[ruta] = Firma.Perfil(try cuenta.perfil(x.bundleIdentifier, ruta.isEmpty ? permisos.merging(grupo) { $1 } : grupo, dias: dias).data)
            e.pedidos[ruta] = Firma.Valor.diccionario(x.entitlements).filter { !["application-identifier", "com.apple.developer.team-identifier", "keychain-access-groups"].contains($0.key) }
        }
        _ = try Firma.firmar(e)
        try self.telefono.instalar(app.fileURL)
        (self.idDeAleStore, self.grupoDeAleStore) = (id, suyo ?? "group." + id)
        let suya = InstalledApp()
        (suya.name, suya.bundleIdentifier, suya.resignedBundleIdentifier) = ("AleStore", Bundle.Info.appbundleIdentifier, id)
        suya.appExtensions = [InstalledExtension()]
        for x in suya.appExtensions { (x.bundleIdentifier, x.resignedBundleIdentifier) = (Bundle.Info.appbundleIdentifier + ".AltWidget", id + ".AltWidget") }
        self.instaladas.append(suya)
        try self.arrancarAleStore(firmadaCon: cuenta.certificado)
        return suya
    }
    
    /// Si está el programa de la tienda (ALESTORE_NUCLEO), revisa él también lo que firmó la app. Los dos motores tienen que decir lo mismo.
    private func segundaOpinion(_ c: InstallAppOperationContext) throws
    {
        guard let nucleo = ProcessInfo.processInfo.environment["ALESTORE_NUCLEO"], let informe = c.informeDeFirma, informe.firmoCon == "alestore", !c.firmaElRespaldo else { return }
        if c.useMainProfile { return } // la tienda nunca firma una extensión con el perfil de la app
        let t = try Taller()
        defer { t.limpiar() }
        for (nombre, x) in [("firmada", c.resignedAppBundle!.fileURL), ("original", c.appOriginal!)]
        {
            let carga = t.sitio.appendingPathComponent(nombre).appendingPathComponent("Payload")
            try FileManager.default.createDirectory(at: carga, withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: x, to: carga.appendingPathComponent("A.app"))
            _ = try Taller.corre(["sh", "-c", "cd \"$1\" && zip -qr \"$2\" Payload", "sh", carga.deletingLastPathComponent().path, t.sitio.appendingPathComponent(nombre + ".ipa").path])
        }
        let pedido = ["paquete": t.sitio.appendingPathComponent("firmada.ipa").path, "original": t.sitio.appendingPathComponent("original.ipa").path, "aparato": true] as [String: Any]
        let dice = try JSONSerialization.jsonObject(with: Taller.corre([nucleo, "verificar"], entrada: JSONSerialization.data(withJSONObject: pedido)).salida) as? [String: Any]
        guard dice?["bien"] as? Bool == true, informe.bien == true else { throw Telefono.Rechazo("De la misma firma, la tienda dice \(dice ?? [:]) y la app dice \(informe.bien as Any)") }
        Self.revisadas += 1
    }
    nonisolated(unsafe) static var revisadas = 0
    
    /// Lo que hace InstallAppOperation: pedir que se instale lo que se mandó, apuntarla y cerrar su informe.
    private func instalar(_ c: InstallAppOperationContext) async throws
    {
        let nueva = try c.exigirAprobada()
        let esElAyudante = ((nueva.infoPlist["UTExportedTypeDeclarations"] as? [[String: Any]])?.first?["UTTypeDescription"] as? String) == "SideStore Backup App"
        c.figurabaInactiva = self.instaladas.first { $0.resignedBundleIdentifier == nueva.bundleIdentifier }?.isActive == false
        try await c.ocupar(nueva.bundleIdentifier, conElAyudante: esElAyudante) { try self.telefono.instalarLoRecibido(c.targetBundleIdentifier, app: c.seMandaElIPA ? nil : nueva.fileURL.lastPathComponent) }
        if !esElAyudante
        {
            let target = c.targetBundleIdentifier
            let app = self.instaladas.first { $0.customBundleIdentifier == target || $0.resignedBundleIdentifier == nueva.bundleIdentifier } ?? InstalledApp()
            if !self.instaladas.contains(app)
            {
                app.bundleIdentifier = c.bundleIdentifier
                self.instaladas.append(app)
            }
            // AleStore con otro identificador es otra app: no toca lo que ya hay apuntado
            if !(nueva.isAltStoreApp && !app.resignedBundleIdentifier.isEmpty && app.resignedBundleIdentifier != nueva.bundleIdentifier)
            {
                (app.name, app.resignedBundleIdentifier, app.team) = (nueva.name, nueva.bundleIdentifier, self.cuenta.equipo)
                (app.customBundleIdentifier, app.useMainProfile, app.appBundleFingerprint) = (c.customBundleIdentifier, c.useMainProfile, c.appBundleFingerprint)
                app.certificateSerialNumber = c.overrideSigningCertificate?.serialNumber
                app.expirationDate = nueva.provisioningProfile!.expirationDate
                app.isActive = true
                if let x = c.overrideProvisioningProfile { (ProfileManager.shared.guardados[x.uuid], ProfileManager.shared.asignados[app.bundleIdentifier]) = (x, x.uuid) }
                let originales = Dictionary(uniqueKeysWithValues: c.targetAppBundle!.appExtensions.map { ($0.fileURL.lastPathComponent, $0.bundleIdentifier) })
                app.appExtensions = Set(nueva.appExtensions.map { x in
                    let e = app.appExtensions.first { $0.resignedBundleIdentifier == x.bundleIdentifier } ?? InstalledExtension()
                    (e.bundleIdentifier, e.resignedBundleIdentifier) = (originales[x.fileURL.lastPathComponent]!, x.bundleIdentifier)
                    return e
                })
            }
            c.installedApp = app
        }
        // al instalarse a sí misma, AleStore se cierra antes de saber cómo acabó
        if nueva.isAltStoreApp, !esElAyudante { try Firma.informes.intentos.guardar(c.informeDeFirma!) } else { c.cerrarInforme() }
        if nueva.isAltStoreApp, !esElAyudante
        {
            (self.idDeAleStore, self.grupoDeAleStore) = (nueva.bundleIdentifier, (nueva.entitlements[.appGroups] as? [String])?.first { $0.contains(Bundle.baseAltStoreAppGroupID) } ?? "")
            try self.arrancarAleStore(firmadaCon: c.targetSigningCertificate!)
        }
    }
    
    /// Al arrancar, AleStore guarda como paquete suyo el que está corriendo, con sus identificadores de antes, y apunta con qué certificado está firmada
    /// (DatabaseManager.prepareDatabase).
    private func arrancarAleStore(firmadaCon certificado: ALTCertificate) throws
    {
        guard let yo = ALTApplication(fileURL: Bundle.Info.activeBundleURL), let app = self.instaladas.first(where: { $0.resignedBundleIdentifier == yo.bundleIdentifier }) else { return }
        Firma.cerrarElSuyo(instalada: true)
        app.appBundleFingerprint = try CacheAppOperation.guardarAleStore(yo.fileURL, ids: Dictionary(uniqueKeysWithValues: yo.allAppBundles.map { ($0.bundleIdentifier, $0.bundleIdentifier.replacingOccurrences(of: yo.bundleIdentifier, with: Bundle.Info.appbundleIdentifier)) }))
        app.certificateSerialNumber = certificado.serialNumber
        app.expirationDate = yo.provisioningProfile!.expirationDate
    }
    
    /// FetchProvisioningProfilesOperation.getPreferredBundleID, que en la app pregunta a la base de datos.
    func identificadorDeAntes(_ objetivo: String) -> String?
    {
        let app = self.instaladas.first { $0.customBundleIdentifier == objetivo || $0.resignedBundleIdentifier == objetivo }
        guard let app, app.team == nil || app.team?.identifier == self.cuenta.equipo.identifier, app.resignedBundleIdentifier.contains(self.cuenta.equipo.identifier) else { return nil }
        return app.resignedBundleIdentifier
    }
}

/// Lo que contesta la persona. Todo menos lo que diga `Mundo` es dejarlo como está.
final class Manejador: PipelineExecutionHandler, PreflightChecksHandler, EntitlementsReviewHandler, ExtensionRemovalHandler, UnsupportedVersionHandler, InstallAppHandler, UserCustomizationHandler, SigningHandler, BackupHandler, @unchecked Sendable
{
    var signingHandler: SigningHandler { self }
    var backupHandler: BackupHandler { self }
    
    func acceptLosses(_ losses: [String], appName: String) async -> Bool?
    {
        Mundo.actual.pregunta("pierde: " + losses.joined(separator: " | "))
        return Mundo.actual.acepta
    }
    
    func separateApp(appName: String) async -> Bool?
    {
        Mundo.actual.pregunta("otra cuenta: \(appName)")
        return Mundo.actual.acepta
    }
    
    func continueWithoutFiles(_ files: String, appName: String, isRestoring: Bool) async -> Bool
    {
        Mundo.actual.pregunta((isRestoring ? "devuelve sin: " : "guarda sin: ") + files)
        return Mundo.actual.sigueSinArchivos
    }
    
    func replaceCurrentData(appName: String) async -> Bool
    {
        Mundo.actual.pregunta("cambia los datos de hoy")
        return Mundo.actual.acepta == true
    }
    
    func saveAsItIsToday(appName: String) async -> Bool
    {
        Mundo.actual.pregunta("guarda lo de hoy")
        return Mundo.actual.acepta == true
    }
    
    /// Uno de antes se acepta siempre: solo se dice.
    func restoreUnknownBackup(_ origin: Respaldo.Origen, appName: String) async -> Bool
    {
        Mundo.actual.pregunta("respaldo: \(origin.rawValue)")
        return origin == .viejo || Mundo.actual.aceptaDeFuera
    }
    
    var preflightChecksHandler: PreflightChecksHandler { self }
    var entitlementsReviewHandler: EntitlementsReviewHandler { self }
    var extensionRemovalHandler: ExtensionRemovalHandler { self }
    var unsupportedVersionHandler: UnsupportedVersionHandler { self }
    var installAppHandler: InstallAppHandler { self }
    var userCustomizationHandler: UserCustomizationHandler { self }
    
    func selectAppExtensionsToRemove(appBundle: ALTApplication, localAppExtensions: [ALTApplication], excessExtensions: Set<ALTApplication>) async throws -> ExtensionRemovalDecision
    {
        Mundo.actual.pregunta("extensiones")
        let fuera = appBundle.appExtensions.filter(Mundo.actual.quita)
        return fuera.isEmpty ? .keepAll(useMainProfile: Mundo.actual.unSoloPerfil) : .removeSelected(fuera)
    }
    
    var isResignActive: Bool { true }
    func resolveBundleIDMismatch(targetID: String, activeEffectiveID: String) async -> Bool { true }
    func confirmarAleStore(version: String, huella: String?, otra: Bool) async -> Bool
    {
        if otra { Mundo.actual.pregunta("la otra AleStore") }
        return Mundo.actual.confirmar(huella)
    }
    func resolveSourceMismatch(sourceID: String, packageID: String, appName: String) async -> SourceMismatchDecision?
    {
        Mundo.actual.pregunta("fuente: \(sourceID), paquete: \(packageID)")
        return Mundo.actual.decideFuente
    }
    func removeUnusableParts(_ parts: [Firma.Analisis.Sobrante], from appName: String) async -> Bool?
    {
        Mundo.actual.pregunta("no sirve: " + parts.map { "\($0.parte.ruta) \($0.motivos.map(\.codigo).joined(separator: ","))" }.joined(separator: " | "))
        return Mundo.actual.quitaLoQueNoSirve
    }
    func reviewPermissions(_ permissions: [ALTEntitlement], for app: AppProtocol, mode: PermissionReviewMode) async throws {}
    func resolveUnsupportediOSVersion(errorDescription: String, appName: String, compatibleVersion: String) async throws -> Bool { true }
    func requestBackgroundSuspension() async {}
    func suspendToHomeScreen() async {}
    func isAppInForeground() async -> Bool { true }
    func resolveBundleIDOverride(initialBundleID: String) async throws -> (customID: String, appendTeamID: Bool)? { nil }
    func resolveInfoPlistCustomization(targets: [InfoPlistTarget], initialBundleID: String, appendTeamID: Bool, installedAppIdentities: [String: String], teamID: String) async throws -> (modifiedPlists: [String: [String: any Sendable]], appendTeamID: Bool)? { nil }
    func resolveInfoPlistCustomization(initialPlist: [String: any Sendable], initialBundleID: String, appendTeamID: Bool, installedAppIdentities: [String: String], teamID: String) async throws -> (modifiedPlist: [String: any Sendable], appendTeamID: Bool)? { nil }
    func resolveEntitlementsCustomization(targets: [EntitlementsTarget], teamType: ALTTeamType) async throws -> [String: [String: any Sendable]]? { nil }
    func resolveEntitlementsCustomization(initialEntitlements: [String: any Sendable], bundleID: String, teamType: ALTTeamType) async throws -> [String: any Sendable]? { nil }
    func resolveAppGroupMismatch(originalGroup: String, correctedGroup: String) async throws -> AppGroupResolution { .correctAndProceed(correctedGroup) }
    func resolveAppIconCustomization(appName: String) async throws -> URL? { nil }
    func resolveProvisioningProfileCustomization(appName: String, bundleID: String) async throws -> ProfileCustomizationChoice? { nil }
}
