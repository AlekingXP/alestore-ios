import Foundation
import SideSign

// Lo que PipelineRunner, PipelineExecutor, InstallAppOperation y VerifyAppOperation toman de pantallas, de la base de datos o de AppManager. Esos cuatro son los
// de la app, sin cambiar un paso: correr.sh solo les añade dónde avisan al mundo de mentira.

/// Lo que en la app hace AppManager mientras dura un encargo: guardar la barra de cada app, que es lo que se cancela en «Mis apps», y apuntar los errores.
final class Encargado: PipelineProgress, PipelineExecutionContext, PipelineErrorLogger, @unchecked Sendable
{
    let decide: (InstallAppOperationContext) -> Void
    /// Con qué se detuvo, antes de ponerle título para enseñarlo.
    private(set) var porQue: Error?
    private(set) var contexto: InstallAppOperationContext?
    private let candado = NSLock()
    private var barras: [String: Progress] = [:]
    private var van: [PipelineStep: Int] = [:]
    
    init(_ decide: @escaping (InstallAppOperationContext) -> Void) { self.decide = decide }
    
    var isActivelyManagingAnyApp: Bool { self.candado.withLock { !self.barras.isEmpty } }
    func progress(for operation: AppOperation) -> Progress? { self.candado.withLock { self.barras[operation.bundleIdentifier] } }
    func set(_ progress: Progress?, for operation: AppOperation) { self.candado.withLock { self.barras[operation.bundleIdentifier] = progress } }
    func log(_ error: Error, operation: LoggedError.Operation, app: AppProtocol) { self.candado.withLock { self.porQue = error } }
    func getMappedError(for operation: AppOperation, error: Error) -> Error { (error as NSError).withLocalizedTitle("\(operation)") }
    
    fileprivate func empieza(_ paso: PipelineStep, _ c: InstallAppOperationContext) -> Int
    {
        self.candado.withLock {
            self.contexto = c
            self.van[paso, default: 0] += 1
            return self.van[paso]!
        }
    }
}

extension Mundo
{
    /// Justo antes de cada paso, también de los de deshacer.
    func antesDelPaso(_ paso: PipelineStep, _ c: InstallAppOperationContext) async throws
    {
        try await self.antesDe(paso, (c.handler as! Manejador).encargado.empieza(paso, c), c)
    }
    func despuesDelPaso() { if self.vigila, self.enTemporales.isEmpty { self.enTemporales = self.conLlave(Self.raiz) } }
}

// MARK: - Los pasos que son una pantalla o una pregunta a Apple por los certificados

final class UserCustomizationOperation: BasePipelineOperation<InstallAppOperationContext, String?>, @unchecked Sendable
{
    override func execute(parentProgress: Progress?) async throws -> String?
    {
        try await super.executePreconditionCheck(parentProgress: parentProgress)
        (self.context.handler as! Manejador).encargado.decide(self.context)
        // el que se elige ahí ya está entre los que la persona trajo
        if let x = self.context.overrideProvisioningProfile { ProfileManager.shared.guardados[x.uuid] = x }
        return self.context.customBundleIdentifier
    }
}

final class VerifyCertificateOperation: BasePipelineOperation<InstallAppOperationContext, Void>, @unchecked Sendable
{
    init(context: InstallAppOperationContext, willResign: Bool) throws { try super.init(context: context) }
    override func execute(parentProgress: Progress?) async throws { try await super.executePreconditionCheck(parentProgress: parentProgress) }
}

final class ChangeAppIconOperation: BasePipelineOperation<InstallAppOperationContext, URL>, @unchecked Sendable
{
    override func execute(parentProgress: Progress?) async throws -> URL
    {
        try await super.executePreconditionCheck(parentProgress: parentProgress)
        return self.context.targetAppBundle!.fileURL
    }
}

final class ScheduleExpirationWarningNotificationOperation: BaseStandaloneOperation<StandaloneOperationContext, Void>, @unchecked Sendable
{
    init(installedApp: InstalledApp, context: StandaloneOperationContext) throws { try super.init(context: context) }
    override func execute(parentProgress: Progress?) async throws {}
}

// MARK: - iOS

struct UIBackgroundTaskIdentifier: Equatable { let n: Int; static let invalid = Self(n: 0) }

extension UIApplication
{
    var isIdleTimerDisabled: Bool { get { false } set {} }
    func beginBackgroundTask(withName: String, expirationHandler: (() -> Void)? = nil) -> UIBackgroundTaskIdentifier { .init(n: 1) }
    func endBackgroundTask(_: UIBackgroundTaskIdentifier) {}
}

enum BackgroundServiceManager { static func stop() {} }
enum WidgetDataManager { static func publishCurrentInstalledApps(in: NSManagedObjectContext) async {} }
extension AppConstants { enum Installation { static let selfInstallSuspendDelayNs: UInt64 = 0 } }

extension UserDefaults
{
    var isIdleTimeoutDisableEnabled: Bool { true }
    var isVerboseOperationsLoggingEnabled: Bool { false }
    var legacySideloadedApps: [String]? { get { nil } set {} }
    /// Como vienen de fábrica: se compara la versión con la de la fuente, y los permisos no.
    var isAppVersionVerificationEnabled: Bool { true }
    var permissionCheckingDisabled: Bool { true }
    var recommendedSources: [(identifier: String, sourceURL: URL?)]? { nil }
    var activeAppsLimit: Int? { nil }
}

extension ALTCertificate { var certificate: ALTCertificate { self } }

// MARK: - El iPhone

func ensureMinimuxerReady() async throws {}
func installIPA(_ id: String) async throws { try Mundo.actual.instalada(id, app: nil) }
func installAppBundle(_ id: String, appName: String) async throws { try Mundo.actual.instalada(id, app: appName) }
func removeProvisioningProfile(_ id: String) async throws {}

// MARK: - La base de datos

/// «%K == %@», suelto o varios unidos con OR: es todo lo que pregunta InstallAppOperation.
struct NSPredicate
{
    let pares: [(de: String, es: String)]
    init(format: String, _ x: String...)
    {
        precondition(format.replacingOccurrences(of: "(%K == %@)", with: "%K == %@").components(separatedBy: " OR ").allSatisfy { $0 == "%K == %@" }, format)
        self.pares = stride(from: 0, to: x.count, by: 2).map { (String(x[$0].split(separator: ".").last!), x[$0 + 1]) }
    }
}

final class Peticion { var includesPendingChanges = true }

extension NSManagedObjectContext
{
    func delete(_ x: NSManagedObject) { Mundo.actual.instaladas.removeAll { $0 === x } }
    func processPendingChanges() {}
}

extension Team { static func first(satisfying p: NSPredicate, in: NSManagedObjectContext) -> ALTTeam? { Mundo.cuentas.map(\.equipo).first { $0.identifier == p.pares[0].es } } }

extension InstalledApp
{
    /// Si al final no se guarda, lo que se le cambie aquí no queda.
    class func first(satisfying p: NSPredicate, in contexto: NSManagedObjectContext) -> InstalledApp?
    {
        let app = Mundo.actual.instaladas.first { x in p.pares.contains { ["customBundleIdentifier": x.customBundleIdentifier, "resignedBundleIdentifier": x.resignedBundleIdentifier][$0.de] == $0.es } }
        if let app
        {
            let a = (app.name, app.version, app.resignedBundleIdentifier, app.customBundleIdentifier, app.appBundleFingerprint, app.certificateSerialNumber, app.expirationDate)
            let b = (app.isActive, app.useMainProfile, app.hasAlternateIcon, app.appExtensions, app.team, app.refreshedDate)
            contexto.sinGuardar.append {
                (app.name, app.version, app.resignedBundleIdentifier, app.customBundleIdentifier, app.appBundleFingerprint, app.certificateSerialNumber, app.expirationDate) = a
                (app.isActive, app.useMainProfile, app.hasAlternateIcon, app.appExtensions, app.team, app.refreshedDate) = b
            }
        }
        return app
    }
    
    convenience init(resignedAppBundle: ALTApplication, originalBundleIdentifier: String, certificateSerialNumber: String?, storeBuildVersion: String?, context: NSManagedObjectContext) throws
    {
        self.init()
        self.bundleIdentifier = originalBundleIdentifier
        self.update(resignedAppBundle: resignedAppBundle, certificateSerialNumber: certificateSerialNumber, storeBuildVersion: storeBuildVersion)
        Mundo.actual.instaladas.append(self)
        context.sinGuardar.append { Mundo.actual.instaladas.removeAll { $0 === self } }
    }
    
    func update(resignedAppBundle x: ALTApplication, certificateSerialNumber: String?, storeBuildVersion: String?)
    {
        (self.name, self.version, self.resignedBundleIdentifier, self.certificateSerialNumber) = (x.name, x.version, x.bundleIdentifier, certificateSerialNumber)
        if let suyo = x.provisioningProfile { self.update(provisioningProfile: suyo) }
    }
    
    var refreshedIPAURL: URL { self.directoryURL.appendingPathComponent("Refreshed.ipa") }
    enum Formato { case json }
    func serialize(format: Formato) -> Data? { nil }
    class func activeAppsFetchRequest() -> Peticion { Peticion() }
    class func fetch(_: Peticion, in: NSManagedObjectContext) -> [InstalledApp] { Mundo.actual.instaladas.filter(\.isActive) }
}

extension InstalledExtension
{
    convenience init(resignedAppExtensionBundle x: ALTApplication, originalBundleIdentifier: String, context: NSManagedObjectContext) throws
    {
        self.init()
        self.bundleIdentifier = originalBundleIdentifier
        self.update(resignedAppExtensionBundle: x)
    }
    func update(resignedAppExtensionBundle x: ALTApplication)
    {
        self.resignedBundleIdentifier = x.bundleIdentifier
        if let suyo = x.provisioningProfile { self.update(provisioningProfile: suyo) }
    }
}

extension ProfileManager { func assignProfile(uuid: UUID, for app: String) { self.asignados[app] = uuid } }

// MARK: - Lo que dice la fuente de una app

public class Source: NSManagedObject { var (identifier, sourceURL, isSourceAtLeastV2) = ("", URL(fileURLWithPath: "/"), true) }
public class AppPermission: NSManagedObject
{
    let permission: any ALTAppPermission
    init(_ x: any ALTAppPermission) { self.permission = x }
}

extension ALTAppPermissionType { var localizedName: String? { nil } }
extension ALTEntitlement: ALTAppPermission
{
    public var type: ALTAppPermissionType { .entitlement }
    public var localizedName: String? { nil }
}
extension ALTAppPrivacyPermission: ALTAppPermission
{
    public var type: ALTAppPermissionType { .privacy }
    public var localizedName: String? { nil }
}
