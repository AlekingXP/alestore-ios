import Foundation
import SideSign

// Lo que los pasos de firmar toman de iOS, de la base de datos o de pantallas. Los nombres son los de la app; por dentro van a `Mundo`.

extension FileManager
{
    var applicationSupportDirectory: URL { Mundo.raiz.appendingPathComponent("AleStore") }
    /// La carpeta de un grupo, para AleStore: solo la del suyo.
    func containerURL(forSecurityApplicationGroupIdentifier g: String) -> URL? { g == Mundo.actual.grupoDeAleStore ? Mundo.actual.telefono.carpeta(delGrupo: g) : nil }
    var documentsDirectory: URL { Mundo.raiz.appendingPathComponent("Documentos") }
    func uniqueTemporaryURL() -> URL { Mundo.raiz.appendingPathComponent("tmp").appendingPathComponent(UUID().uuidString) }
    
    /// Un IPA de verdad, con el zip del sistema.
    enum Compresion { case none }
    func zipAppBundle(at app: URL, compressionLevel: Compresion) throws -> URL
    {
        let carga = app.deletingLastPathComponent().appendingPathComponent("ipa-\(UUID().uuidString)/Payload")
        try self.createDirectory(at: carga, withIntermediateDirectories: true)
        try self.copyItem(at: app, to: carga.appendingPathComponent(app.lastPathComponent))
        let ipa = carga.deletingLastPathComponent().appendingPathComponent("App.ipa")
        _ = try Taller.corre(["sh", "-c", "cd \"$1\" && zip -qry \"$2\" Payload", "sh", carga.deletingLastPathComponent().path, ipa.path])
        return ipa
    }
    
    func copyItem(at a: URL, to b: URL, shouldReplace: Bool) throws
    {
        if shouldReplace { try? self.removeItem(at: b) }
        try self.copyItem(at: a, to: b)
    }
    
    /// El ayudante de respaldos ya está abierto en una carpeta: basta con copiarlo.
    func unzipAppBundle(at ayudante: URL, toDirectory sitio: URL) throws -> URL
    {
        let x = sitio.appendingPathComponent("SideBackup.app")
        try self.copyItem(at: ayudante, to: x)
        return x
    }
}

extension NSDictionary { func write(to sitio: URL) throws { _ = self.write(to: sitio, atomically: true) } }
extension ALTApplication
{
    var icon: UIImage? { nil }
    var isAltStoreApp: Bool { self.bundleIdentifier.isAltStoreAppID }
}

extension Bundle
{
    static let baseAltStoreAppGroupID = "group." + Info.appbundleIdentifier
    var altstoreAppGroup: String? { Mundo.actual.grupoDeAleStore }
    
    enum Info
    {
        static let appbundleIdentifier = "net.ale-king-xp.alestore"
        /// La propia AleStore, tal como está instalada.
        private static var laInstalada: (id: String, sitio: URL)? { Mundo.actual.telefono.carpetas.first { $0.key == Mundo.actual.idDeAleStore }.map { ($0.key, $0.value) } }
        static var activeBundleIdentifier: String { Self.laInstalada?.id ?? "" }
        static var activeBundleURL: URL { Self.laInstalada?.sitio ?? URL(fileURLWithPath: "/") }
        static let (certificateID, urlTypes, exportedUTIs) = ("ALTCertificateID", "CFBundleURLTypes", "UTExportedTypeDeclarations")
    }
    
    func url(forResource nombre: String, withExtension ext: String) -> URL? { Mundo.actual.ayudante }
}

extension Team { static var maximumFreeAppIDs: Int { 10 } }

extension UserDefaults
{
    var autoFixAppGroupIDs: Bool { true }
    var isClearCustomizationsOnUninstallEnabled: Bool { true }
    var isLegacyDeactivationSupported: Bool { false }
    var preferResignedIPA: Bool { Mundo.actual.mandaIPA }
    var isExportResignedAppEnabled: Bool { Mundo.actual.exporta }
    var customizeAppExtensions: AppExtensionCustomization { .promptUser }
}

public enum AppConstants { public static let mandatoryFeatures: Set<ALTFeature> = [.appGroups] }
public enum CertificateStatus: Equatable, Sendable { case valid(isCrossSigned: Bool), revoked, expired }
enum PermissionReviewMode { case none, all, added }
enum OperationsLoggingControl { static func isLoggingEnabled(for: Any.Type) -> Bool { false } }
func getOperationsLogTag(level: String) -> String { "" }

public struct InfoPlistTarget: Sendable {}
public struct EntitlementsTarget: Sendable {}

final class AuthManager: @unchecked Sendable
{
    static let shared = AuthManager()
    func getAuthenticatedTeam() async throws -> ALTTeam { Mundo.actual.cuenta.equipo }
}

/// Las llaves con que se ha firmado en este iPhone se quedan guardadas.
final class CertificateManager: @unchecked Sendable
{
    static let shared = CertificateManager()
    var activeCertificate: ALTCertificate? { Mundo.actual.cuenta.certificado }
    func getSignableCertificate(for serie: String) -> ALTCertificate? { Mundo.cuentas.map(\.certificado).first { $0.serialNumber == serie } }
}

final class ProfileManager: @unchecked Sendable
{
    static let shared = ProfileManager()
    /// Los que la persona puso a mano, y de qué app es cada uno.
    var (guardados, asignados): ([UUID: ALTProvisioningProfile], [String: UUID]) = ([:], [:])
    
    func getAssignedProfile(for app: String) -> ALTProvisioningProfile? { self.asignados[app].flatMap { self.guardados[$0] } }
    func setAssignedProfile(_ x: ALTProvisioningProfile?, for app: String) { self.asignados[app] = x?.uuid }
    func getMatchingCertificate(for x: ALTProvisioningProfile) -> ALTCertificate? { Mundo.cuentas.map(\.certificado).first { c in x.certificates.contains { $0.serialNumber == c.serialNumber } } }
}

final class DatabaseManager: @unchecked Sendable
{
    struct Contenedor { func performBackgroundTask<T>(_ b: @escaping (NSManagedObjectContext) throws -> T) async rethrows -> T { try b(NSManagedObjectContext()) } }
    static let shared = DatabaseManager()
    let persistentContainer = Contenedor()
}

final class AppManager: @unchecked Sendable
{
    static let shared = AppManager()
    func isActivelyManagingApp(withBundleID: String) -> Bool { false }
}

final class DataCache { func removeAll() {} }
struct ImagePipeline { let configuration = (dataCache: DataCache() as Any?, 0); static var shared: Self { .init() } }

enum AppDelegate
{
    static let appBackupDidFinish = Notification.Name("appBackupDidFinish")
    static let appBackupResultKey = "result"
    static func dumpSideBackupLogsIfNeeded() async {}
}

/// Abrir otra app. La única que contesta es el ayudante de respaldos.
final class UIApplication: @unchecked Sendable
{
    static let shared = UIApplication()
    static let willEnterForegroundNotification = Notification.Name("willEnterForeground")
    
    func open(_ url: URL, options: [String: Any], completionHandler seAbrio: @escaping (Bool) -> Void)
    {
        let telefono = Mundo.actual.telefono
        guard let id = telefono.quienAbre(url) else { return seAbrio(false) }
        seAbrio(true)
        Task {
            guard telefono.contesta(url, en: id) else { return }
            let result: Result<Void, Error>
            // el ayudante contesta con un enlace: del error solo llegan su dominio, su número y su texto
            do { result = .success(try await telefono.atender(url, en: id)) }
            catch { result = .failure(NSError(domain: (error as NSError).domain, code: (error as NSError).code, userInfo: [NSLocalizedDescriptionKey: error.localizedDescription])) }
            if telefono.ayudante == .pierdeElEnlace { return }
            NotificationCenter.default.post(name: AppDelegate.appBackupDidFinish, object: nil, userInfo: [AppDelegate.appBackupResultKey: result])
        }
    }
}

extension NSError { func withLocalizedFailure(_ x: String) -> NSError { NSError(domain: self.domain, code: self.code, userInfo: self.userInfo.merging([NSLocalizedDescriptionKey: "\(x) \(self.localizedDescription)"]) { $1 }) } }

final class CellularRefreshManager: @unchecked Sendable
{
    static let shared = CellularRefreshManager()
    func turnOffDataIfNeeded() async {}
    func turnOnDataIfNeeded() async {}
}

func installProvisioningProfiles(_ datos: Data) async throws { try Mundo.actual.telefono.instalarPerfil(ALTProvisioningProfile(data: datos)) }
func removeApp(_ id: String) async throws { try Mundo.actual.telefono.quitar(id) }
func sendAppBundleAfc(_ id: String, at carpeta: URL) async throws { try Mundo.actual.telefono.recibir(carpeta, de: id) }
func sendIpaAfc(_ id: String, _ ipa: Data) async throws { try Mundo.actual.telefono.recibir(ipa: ipa, de: id) }

// MARK: - Lo que la app guarda de cada app instalada

public class ReleaseTrack: NSManagedObject {}
public class AppVersion: NSManagedObject { public var app: StoreApp?; public var (appBundleID, version, downloadURL) = ("", "", URL(fileURLWithPath: "/")) }
public class StoreApp: NSManagedObject { public var (name, bundleIdentifier) = ("", ""); public var latestAvailableVersion: AppVersion? }
enum AppsApuntadas { static func estaPuesta(_ id: String) async -> Bool { Mundo.actual.instaladas.contains { $0.resignedBundleIdentifier == id && ($0.isActive || $0.isOnDevice) } } }
public class LoggedError: NSManagedObject { public enum Operation: String { case install, update, refresh, activate, deactivate, backup, restore, sideload, signIn, resign, remove, unknown } }

public protocol OptionalProtocol { associatedtype Wrapped; static var none: Self { get } }
extension Optional: OptionalProtocol {}

public protocol InstalledAppProtocol: AnyObject
{
    var bundleIdentifier: String { get }
    var resignedBundleIdentifier: String { get }
}

extension InstalledAppProtocol
{
    public var directoryURL: URL { InstalledApp.appsDirectoryURL.appendingPathComponent(self.resignedBundleIdentifier) }
    
    private func guardado(_ carpeta: String) -> URL?
    {
        let x = self.directoryURL.appendingPathComponent(carpeta).appendingPathComponent("\(self.resignedBundleIdentifier).plist")
        return FileManager.default.fileExists(atPath: x.path) ? x : nil
    }
    public var signingCertificateURL: URL { self.directoryURL.appendingPathComponent("Certificates/certificate.der") }
    var customInfoPlistURL: URL? { self.guardado("Info.plist") }
    var customEntitlements: [String: any Sendable]? { self.guardado("Entitlements").flatMap { try? InfoPlistParser(plistURL: $0) }?.rawDictionary }
}

public class InstalledExtension: NSManagedObject, InstalledAppProtocol
{
    public var (bundleIdentifier, resignedBundleIdentifier) = ("", "")
    var expirationDate = Date.distantPast
    func update(provisioningProfile x: ALTProvisioningProfile) { self.expirationDate = x.expirationDate }
}

public class InstalledApp: NSManagedObject, InstalledAppProtocol
{
    public var (name, bundleIdentifier, resignedBundleIdentifier) = ("", "", "")
    public var (customBundleIdentifier, appBundleFingerprint, certificateSerialNumber): (String?, String?, String?) = (nil, nil, nil)
    public var (isActive, hasAlternateIcon, useMainProfile) = (true, false, false)
    public var certificateStatus = CertificateStatus.valid(isCrossSigned: false)
    public var appExtensions: Set<InstalledExtension> = []
    public var storeApp: StoreApp?
    public var team: ALTTeam?
    var expirationDate = Date.distantPast
    
    public var fileURL: URL { Self.payloadURL(forSignature: self.appBundleFingerprint ?? "") }
    public var alternateIconURL: URL { self.directoryURL.appendingPathComponent("icono.png") }
    public var installedBackupAppUTI: String { "io.altstore.InstalledBackup." + self.resignedBundleIdentifier }
    var isOnDevice: Bool { Mundo.actual.telefono.apps[self.resignedBundleIdentifier] != nil }
    public var openAppURL: URL { Self.openAppURL(targetBundleIdentifier: self.resignedBundleIdentifier) }
    class func all(in: NSManagedObjectContext) -> [InstalledApp] { Mundo.actual.instaladas }
    func update(provisioningProfile x: ALTProvisioningProfile) { self.expirationDate = x.expirationDate }
    
    class var appsDirectoryURL: URL { FileManager.default.applicationSupportDirectory.appendingPathComponent("Apps") }
    class func payloadURL(forSignature x: String) -> URL { Self.appsDirectoryURL.appendingPathComponent("Payloads").appendingPathComponent(x).appendingPathComponent("App.app") }
    class func openAppURL(targetBundleIdentifier: String) -> URL { URL(string: "alestore-\(targetBundleIdentifier)://")! }
    class func installedAppUTI(forBundleIdentifier x: String) -> String { "io.altstore.Installed." + x }
}

// MARK: - Los pasos que no firman: aquí solo están sus nombres

final class CleanStagedAppOperation {}
final class DeactivateAppOperation {}
final class DownloadAppOperation {}
final class InstallAppOperation {}
final class ChangeAppIconOperation {}
final class PreflightChecksOperation {}
final class RemoveAppOperation {}
final class UserCustomizationOperation {}
final class VerifyAppOperation {}
final class VerifyCertificateOperation {}
final class EmbedSigningCertOperation {}
final class SignInOperation {}
final class BackgroundRefreshAppsOperation {}
final class EnableJITOperation {}
final class SyncAppIDsOperation {}
final class FetchSourceOperation {}
final class ScheduleExpirationWarningNotificationOperation {}
