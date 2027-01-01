import Foundation
import SideSign

/// Una persona con su cuenta de Apple, su iPhone y AleStore. Recorre los mismos pasos que la app, en su mismo orden (`PipelineStepDefinition`), con el
/// código de la app en todos los que tocan la firma. Bajar, empaquetar y mandar no la cambian: aquí se saltan.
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
        
        func perfil(_ id: String, _ mas: [String: Any], dias: Double = 6) throws -> ALTProvisioningProfile
        {
            let t = try Taller()
            defer { t.limpiar() }
            return try ALTProvisioningProfile(data: t.perfil(id, mas, llave: self.llave, equipo: self.equipo.identifier, dias: dias, gratuito: self.equipo.type == .free).bytes)
        }
    }
    
    static let gratuita = try! Cuenta("ABCDE12345", .free, Taller.buena)
    static let otra = try! Cuenta("QQQQQ77777", .free, .nueva("QQQQQ77777"))
    static let dePago = try! Cuenta("PPPPP55555", .individual, .nueva("PPPPP55555"))
    static let cuentas = [gratuita, otra, dePago]
    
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
        self.manejador = Manejador { [unowned self] in self.quita($0) }
        self.ayudante = try self.app("net.ale-king-xp.alestore.SideBackup", [Firma.grupos: ["group.net.ale-king-xp.alestore"]]).fileURL
    }
    
    /// Una app como llega: firmada por quien la hizo, con otra cuenta y con los permisos que le puso. Las extensiones, por el final de su identificador.
    func app(_ id: String, _ permisos: [String: Any], _ extensiones: [String: [String: Any]] = [:], carpeta: String = "PlugIns") throws -> ALTApplication
    {
        let x = Self.raiz.appendingPathComponent("llegan").appendingPathComponent(UUID().uuidString).appendingPathComponent("\(id.split(separator: ".").last!).app")
        try FileManager.default.createDirectory(at: x.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: Taller.muestras.appendingPathComponent("capacidades"), to: x)
        let widget = Self.raiz.appendingPathComponent("tmp/W.appex")
        try? FileManager.default.removeItem(at: widget)
        try FileManager.default.moveItem(at: x.appendingPathComponent("PlugIns/W.appex"), to: widget)
        try FileManager.default.removeItem(at: x.appendingPathComponent("PlugIns"))
        
        let suyo = Taller.otra
        let t = try Taller()
        defer { t.limpiar() }
        var e = Firma.Encargo(carpeta: x, original: nil, p12: suyo.p12, perfiles: [:], pedidos: [:])
        for (fin, pide) in [("", permisos)] + extensiones.sorted(by: { $0.key < $1.key })
        {
            let ruta = fin.isEmpty ? "" : "\(carpeta)/\(fin.dropFirst()).appex"
            let sitio = fin.isEmpty ? x : x.appendingPathComponent(ruta)
            if !fin.isEmpty
            {
                try FileManager.default.createDirectory(at: sitio.deletingLastPathComponent(), withIntermediateDirectories: true)
                try FileManager.default.copyItem(at: widget, to: sitio)
            }
            try ALTApplication(fileURL: sitio)!.updateInfoPlist(with: ["CFBundleIdentifier": id + fin])
            e.perfiles[ruta] = try t.perfil(id + fin, pide, llave: suyo, equipo: "ZZZZZ99999", gratuito: false)
            e.pedidos[ruta] = Firma.Valor.diccionario(pide)
        }
        _ = try Firma.firmar(e)
        for ruta in e.perfiles.keys
        {
            let sitio = ruta.isEmpty ? x : x.appendingPathComponent(ruta)
            try FileManager.default.removeItem(at: sitio.appendingPathComponent("embedded.mobileprovision"))
            // lo que nuestro motor deja anotado no lo trae una app de fuera
            let info = sitio.appendingPathComponent("Info.plist")
            var d = try PropertyListSerialization.propertyList(from: Data(contentsOf: info), options: [], format: nil) as! [String: Any]
            d["ALTAppGroups"] = nil
            try PropertyListSerialization.data(fromPropertyList: d, format: .binary, options: 0).write(to: info)
        }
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
    func hacer(_ op: AppOperation, comun: SharedPipelineContext = .init(), decide: (InstallAppOperationContext) -> Void = { _ in }) async throws -> InstallAppOperationContext
    {
        // igual que PipelineRunner.runPipeline: antes de bajar nada
        _ = try await PreflightChecksOperation(operations: [op], handler: self.manejador, context: StandaloneOperationContext(steps: .preflightChecks, dbBackgroundContext: NSManagedObjectContext())).execute()
        // igual que PipelineRunner.performPipeline
        let pasos = PipelineStepDefinition.steps(for: op)
        let c = InstallAppOperationContext(pipelineSteps: pasos, bundleIdentifier: op.bundleIdentifier, dbBackgroundContext: NSManagedObjectContext(), sharedContext: comun,
                                           handler: self.manejador, activeSigningCertificate: self.cuenta.certificado)
        // igual que PipelineExecutor.executePipeline: termine como termine, no queda nada a medias. Y ni entonces hay una llave a la vista
        defer { c.vaciarTemporal() }
        defer { if self.enTemporales.isEmpty { self.enTemporales = self.conLlave(Self.raiz) } }
        switch op
        {
        case .install(_, let suyo), .update(_, let suyo), .reinstall(_, let suyo): c.customBundleIdentifier = suyo
        default: break
        }
        if let app = op.app as? InstalledApp
        {
            c.installedApp = app
            c.appBundleFingerprint = app.appBundleFingerprint
            c.useMainProfile = app.useMainProfile
            c.customBundleIdentifier = app.customBundleIdentifier
            c.targetAppBundle = ALTApplication(fileURL: app.fileURL)
        }
        
        for paso in pasos
        {
            switch paso.step
            {
            case .downloadApp:
                let sitio = c.temporaryDirectory.appendingPathComponent("App.app")
                try FileManager.default.copyItem(at: op.app.url!, to: sitio)
                c.targetAppBundle = ALTApplication(fileURL: sitio)
                try self.apuntarDescarga(op, c)
                try await c.revisarLoDescargado()
            case .cacheApp:                    _ = try await CacheAppOperation(context: c).execute()
            case .stageApp:                    _ = try await StageAppOperation(context: c).execute()
            case .userCustomization:           decide(c)
            case .patchInfoPlist:              try await PatchInfoPlistOperation(context: c).execute()
            case .removeAppExtensions:         _ = try await RemoveAppExtensionsOperation(context: c, localAppExtensions: nil).execute()
            case .updateAppCertificate:        try await UpdateAppCertificateOperation(context: c).execute()
            case .fetchProvisioningProfiles:   c.provisioningProfiles = try await FetchProvisioningProfilesOperation(context: c).execute()
            case .prepareAppExtensionBundleIDs: try await PrepareAppExtensionBundleIDsOperation(context: c).execute()
            case .embedSigningCert:            try await EmbedSigningCertOperation(context: c).execute()
            case .resignApp:
                c.resignedAppBundle = try await ResignAppOperation(context: c).execute()
                try self.segundaOpinion(c)
            case .createIPA:                   _ = try await CreateIpaOperation(context: c).execute()
            case .exportResignedIPA:           _ = try await ExportResignedIpaOperation(context: c).execute()
            case .installApp:                  try self.instalar(c)
            case .cacheSigningCert:            try await CacheSigningCertOperation(context: c).execute()
            case .cleanStagedApp:              try await CleanStagedAppOperation(context: c).execute()
            case .cacheResignedMetadata:       try await CacheResignedMetadataOperation(context: c).execute()
            case .refreshApp:                  c.installedApp = try await RefreshAppOperation(context: c).execute()
            case .stageBackupApp:              c.installedApp = try await StageBackupAppOperation(app: op.app as? InstalledApp, context: c).execute()
            case .backupAppData:               _ = try await PerformBackupRestoreOperation(action: .backup, context: c).execute()
            case .restoreAppData:              _ = try await PerformBackupRestoreOperation(action: .restore, context: c).execute()
            case .removeBackupData:            _ = try await RemoveBackupDataOperation(context: c).execute()
            case .removeApp:                   self.instaladas.removeAll { $0 === op.app as? InstalledApp }
            case .uninstallApp:                self.telefono.desinstalar(c.installedApp!.resignedBundleIdentifier)
            case .markAppInactive:             c.installedApp!.isActive = false
            default: break
            }
        }
        if let x = self.llavesALaVista.first, !x.hasPrefix("iPhone/apps/\(self.idDeAleStore)") { throw Telefono.Rechazo("Hay una llave privada a la vista en \(x)") }
        return c
    }
    
    /// Ajustes, «Vaciar caché».
    func vaciarCache() async throws { _ = try await ClearAppCacheOperation(context: StandaloneOperationContext(steps: .clearAppCache, dbBackgroundContext: NSManagedObjectContext())).execute() }
    
    /// La carpeta donde AleStore busca el respaldo de una app.
    func respaldo(_ id: String) -> URL { self.telefono.carpeta(delGrupo: self.grupoDeAleStore).appendingPathComponent("Backups").appendingPathComponent(id) }
    
    /// AleStore puesta en el iPhone por otra herramienta: con el certificado y el perfil de esa cuenta, y sin nada apuntado.
    func ponerAleStore(con cuenta: Cuenta, _ permisos: [String: Any] = [:], dias: Double = 6, conLlave: Bool = false) throws -> InstalledApp
    {
        let id = Bundle.Info.appbundleIdentifier + "." + cuenta.equipo.identifier, grupo = [Firma.grupos: ["group." + id]]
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
        (self.idDeAleStore, self.grupoDeAleStore) = (id, "group." + id)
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
    
    /// Lo que hace InstallAppOperation: mandarla al iPhone, apuntarla y cerrar su informe.
    private func instalar(_ c: InstallAppOperationContext) throws
    {
        let nueva = c.resignedAppBundle!
        do { try self.telefono.instalar(nueva.fileURL) }
        catch
        {
            c.cerrarInforme(error: error)
            throw Firma.explicar(error)
        }
        let esElAyudante = ((nueva.infoPlist["UTExportedTypeDeclarations"] as? [[String: Any]])?.first?["UTTypeDescription"] as? String) == "SideStore Backup App"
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
        c.cerrarInforme(error: nil)
        if nueva.isAltStoreApp, !esElAyudante
        {
            (self.idDeAleStore, self.grupoDeAleStore) = (nueva.bundleIdentifier, "group.net.ale-king-xp.alestore." + self.cuenta.equipo.identifier)
            try self.arrancarAleStore(firmadaCon: c.targetSigningCertificate!)
        }
    }
    
    /// Al arrancar, AleStore guarda como paquete suyo el que está corriendo, con sus identificadores de antes, y apunta con qué certificado está firmada
    /// (DatabaseManager.prepareDatabase).
    private func arrancarAleStore(firmadaCon certificado: ALTCertificate) throws
    {
        guard let yo = ALTApplication(fileURL: Bundle.Info.activeBundleURL), let app = self.instaladas.first(where: { $0.resignedBundleIdentifier == yo.bundleIdentifier }) else { return }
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

/// Lo que contesta la persona. Todo menos quitar extensiones es dejarlo como está.
final class Manejador: PipelineExecutionHandler, PreflightChecksHandler, EntitlementsReviewHandler, ExtensionRemovalHandler, UnsupportedVersionHandler, InstallAppHandler, UserCustomizationHandler, @unchecked Sendable
{
    private let quita: (ALTApplication) -> Bool
    init(_ quita: @escaping (ALTApplication) -> Bool) { self.quita = quita }
    
    var preflightChecksHandler: PreflightChecksHandler { self }
    var entitlementsReviewHandler: EntitlementsReviewHandler { self }
    var extensionRemovalHandler: ExtensionRemovalHandler { self }
    var unsupportedVersionHandler: UnsupportedVersionHandler { self }
    var installAppHandler: InstallAppHandler { self }
    var userCustomizationHandler: UserCustomizationHandler { self }
    
    func selectAppExtensionsToRemove(appBundle: ALTApplication, localAppExtensions: [ALTApplication], excessExtensions: Set<ALTApplication>) async throws -> ExtensionRemovalDecision
    {
        let fuera = appBundle.appExtensions.filter(self.quita)
        return fuera.isEmpty ? .keepAll(useMainProfile: false) : .removeSelected(fuera)
    }
    
    var isResignActive: Bool { true }
    func resolveBundleIDMismatch(targetID: String, activeEffectiveID: String) async -> Bool { true }
    func confirmarAleStore(version: String, huella: String?) async -> Bool { Mundo.actual.confirmar(huella) }
    func reviewPermissions(_ permissions: [ALTEntitlement], for app: AppProtocol, mode: PermissionReviewMode) async throws {}
    func resolveUnsupportediOSVersion(errorDescription: String, appName: String, compatibleVersion: String) async throws -> Bool { true }
    func requestBackgroundSuspension() async {}
    func suspendToHomeScreen() async {}
    func isAppInForeground() async -> Bool { false }
    func resolveBundleIDOverride(initialBundleID: String) async throws -> (customID: String, appendTeamID: Bool)? { nil }
    func resolveInfoPlistCustomization(targets: [InfoPlistTarget], initialBundleID: String, appendTeamID: Bool, installedAppIdentities: [String: String], teamID: String) async throws -> (modifiedPlists: [String: [String: any Sendable]], appendTeamID: Bool)? { nil }
    func resolveInfoPlistCustomization(initialPlist: [String: any Sendable], initialBundleID: String, appendTeamID: Bool, installedAppIdentities: [String: String], teamID: String) async throws -> (modifiedPlist: [String: any Sendable], appendTeamID: Bool)? { nil }
    func resolveEntitlementsCustomization(targets: [EntitlementsTarget], teamType: ALTTeamType) async throws -> [String: [String: any Sendable]]? { nil }
    func resolveEntitlementsCustomization(initialEntitlements: [String: any Sendable], bundleID: String, teamType: ALTTeamType) async throws -> [String: any Sendable]? { nil }
    func resolveAppGroupMismatch(originalGroup: String, correctedGroup: String) async throws -> AppGroupResolution { .correctAndProceed(correctedGroup) }
    func resolveAppIconCustomization(appName: String) async throws -> URL? { nil }
    func resolveProvisioningProfileCustomization(appName: String, bundleID: String) async throws -> ProfileCustomizationChoice? { nil }
}
