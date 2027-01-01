//
//  MaintenanceManager.swift
//  SideStore
//
//  Created by Magesh K on 22/08/26.
//  Copyright © 2026 SideStore. All rights reserved.
//

import Foundation
import CoreData
import SideSign

public final class MaintenanceManager {
    public static let shared = MaintenanceManager()

    // Increment this counter whenever you want to trigger another maintenance pass in future updates
    public static let currentMaintenanceCounter = 8

    public static let maintenanceCounterFileName = ".maintenance_counter"

    private var maintenanceCounterFileURL: URL? {
        FileManager.default.altstoreSharedDirectory?.appendingPathComponent(Self.maintenanceCounterFileName)
    }

    private static let defaultsKey = "SideStore.maintenanceCounter"

    /// Stored in the shared container file and mirrored in UserDefaults. Passes 1 and 2 sign the user out,
    /// so a counter that reads as 0 after an update (container file missing or unreadable) would sign them
    /// out on every update. The larger of the two copies wins.
    private var completedCounter: Int {
        get {
            var fileValue = 0
            if let url = maintenanceCounterFileURL,
               let str = try? String(contentsOf: url, encoding: .utf8),
               let val = Int(str.trimmingCharacters(in: .whitespacesAndNewlines))
            {
                fileValue = val
            }
            let defaultsValue = UserDefaults.standard.integer(forKey: Self.defaultsKey)
            return max(fileValue, defaultsValue)
        }
        set {
            UserDefaults.standard.set(newValue, forKey: Self.defaultsKey)
            guard let url = maintenanceCounterFileURL else { return }
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? "\(newValue)".write(to: url, atomically: true, encoding: .utf8)
        }
    }

    private init() {}

    /// Las copias guardadas por la 0.1.7 y antes pueden llevar llaves dentro. Las limpia DatabaseManager al arrancar.
    var faltaLimpiarCopias: Bool { completedCounter < 8 }

    public func performDatabaseMigrationIfNeeded() async {
        // en cada arranque, y antes de que nadie use la carpeta temporal
        let restos = ArchivoParaCompartir.vaciarTemporales()
        if !restos.isEmpty { debugLog("[MaintenanceManager] Removed \(restos.count) leftover(s) from the temporary folder.") }

        let current = completedCounter
        guard current < Self.currentMaintenanceCounter else { return }

        for pass in (current + 1)...Self.currentMaintenanceCounter {
            switch pass {
            case 4:
                await migrateDatabaseFiles()
            default:
                break
            }
        }
    }

    public func performMaintenanceIfNeeded() async {
        let current = completedCounter
        guard current < Self.currentMaintenanceCounter else { return }

        for pass in (current + 1)...Self.currentMaintenanceCounter {
            debugLog("[MaintenanceManager] Running maintenance pass \(pass)...")
            switch pass {
            case 1:
                Keychain.shared.clearAll()
                await AuthManager.shared.signOut(keepCertificate: false, keepAnisetteData: false)
            case 2:
                AnisetteDataManager.shared.clearCache()
                await AuthManager.shared.signOut(keepCertificate: true, keepAnisetteData: false)
            case 3:
                UserDefaults.standard.tunnelOverridePeerIp = nil
            case 4:
                await migrateLegacyCachedAppBundles()
            case 5:
                await migrateLegacyCachedSigningCertificates()
            case 6:
                AnisetteConfigManager.shared.resetToDefaults()
                SideSignConfigManager.shared.resetToDefaults()
            case 7:
                PairingFileManager.shared.migratePairingFilesIfNeeded()
            case 8:
                quitarLoDeAntes()
            default:
                break
            }
        }

        completedCounter = Self.currentMaintenanceCounter
        debugLog("[MaintenanceManager] Maintenance up to counter \(Self.currentMaintenanceCounter) complete.")
    }

}

private extension MaintenanceManager {
    func migrateDatabaseFiles() async {
        let fileManager = FileManager.default
        let dbDir = PersistentContainer.defaultDirectoryURL()

        let extensions = ["", "-wal", "-shm"]
        let legacyName = AppConstants.Database.legacyFileName
        let targetName = AppConstants.Database.fileName

        let legacyTargetURL = dbDir.appendingPathComponent(legacyName)
        let newTargetURL = dbDir.appendingPathComponent(targetName)

        if fileManager.fileExists(atPath: legacyTargetURL.path) && !fileManager.fileExists(atPath: newTargetURL.path) {
            for ext in extensions {
                let src = dbDir.appendingPathComponent("\(legacyName)\(ext)")
                let dst = dbDir.appendingPathComponent("\(targetName)\(ext)")
                if fileManager.fileExists(atPath: src.path) {
                    do {
                        try fileManager.moveItem(at: src, to: dst)
                        debugLog("[MaintenanceManager] Migrated database file '\(src.lastPathComponent)' -> '\(dst.lastPathComponent)'")
                    } catch {
                        debugLog("[MaintenanceManager] Failed to move database file '\(src.lastPathComponent)': \(error)")
                    }
                }
            }
        }
    }

    // added in v0.7.0
    func migrateLegacyCachedAppBundles() async {
        let context = DatabaseManager.shared.viewContext
        await context.perform {
            let fetchRequest: NSFetchRequest<InstalledApp> = InstalledApp.fetchRequest()
            let installedApps = (try? context.fetch(fetchRequest)) ?? []
            let appsByBundleID = Dictionary(installedApps.map { ($0.resignedBundleIdentifier, $0) }, uniquingKeysWith: { first, _ in first })

            var didMutate = false
            let appsDir = InstalledApp.appsDirectoryURL
            guard let subdirectories = try? FileManager.default.contentsOfDirectory(
                at: appsDir,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            ) else {
                return
            }

            for directory in subdirectories {
                guard directory.lastPathComponent != "Payloads" else { continue }
                let legacyAppURL = directory.appendingPathComponent("App.app")
                guard FileManager.default.fileExists(atPath: legacyAppURL.path) else { continue }

                guard let signature = AppBundleFingerprint.compute(for: legacyAppURL) else {
                    debugLog("[MaintenanceManager] Failed to compute fingerprint for legacy app at '\(legacyAppURL.path)'")
                    continue
                }

                let targetFileURL = InstalledApp.payloadURL(forSignature: signature)
                let targetParentDir = targetFileURL.deletingLastPathComponent()

                do {
                    if !FileManager.default.fileExists(atPath: targetFileURL.path) {
                        try FileManager.default.createDirectory(at: targetParentDir, withIntermediateDirectories: true, attributes: nil)
                        try FileManager.default.moveItem(at: legacyAppURL, to: targetFileURL)
                    } else {
                        try FileManager.default.removeItem(at: legacyAppURL)
                    }

                    let bundleID = directory.lastPathComponent
                    if let app = appsByBundleID[bundleID] {
                        app.appBundleFingerprint = signature
                        didMutate = true
                    }
                    debugLog("[MaintenanceManager] Migrated legacy app bundle '\(bundleID)' to payload '\(signature)'.")
                } catch {
                    debugLog("[MaintenanceManager] Failed to move legacy app bundle at '\(legacyAppURL.path)': \(error)")
                }
            }

            if didMutate {
                try? context.save()
            }
        }
    }

    func migrateLegacyCachedSigningCertificates() async {
        let context = DatabaseManager.shared.viewContext
        await context.perform {
            let fetchRequest: NSFetchRequest<InstalledApp> = InstalledApp.fetchRequest()
            guard let installedApps = try? context.fetch(fetchRequest) else { return }
            let fileManager = FileManager.default
            let appsDir = InstalledApp.appsDirectoryURL

            for app in installedApps {
                guard app.bundleIdentifier != app.resignedBundleIdentifier else { continue }

                let legacyCertURL = appsDir.appendingPathComponent(app.bundleIdentifier).appendingPathComponent("signing_certificate.der")
                let targetCertURL = app.signingCertificateURL

                guard fileManager.fileExists(atPath: legacyCertURL.path) else { continue }

                do {
                    if !fileManager.fileExists(atPath: targetCertURL.path) {
                        let targetDir = targetCertURL.deletingLastPathComponent()
                        try fileManager.createDirectory(at: targetDir, withIntermediateDirectories: true, attributes: nil)
                        try fileManager.moveItem(at: legacyCertURL, to: targetCertURL)
                    } else {
                        try fileManager.removeItem(at: legacyCertURL)
                    }
                    debugLog("[MaintenanceManager] Migrated signing cert for '\(app.bundleIdentifier)' -> '\(app.resignedBundleIdentifier)'")
                } catch {
                    debugLog("[MaintenanceManager] Failed to migrate signing cert from '\(legacyCertURL.path)': \(error)")
                }
            }
        }
    }

    /// AleStore 0.1.8. Lo que dejaron las versiones de antes: los registros a la vista en Archivos, con llaves y emparejamientos enteros, las copias de la base
    /// de datos que se exportaban ahí, con el correo de la cuenta, y los ajustes con que se dejaba de contar el tope de apps. No toca ninguna app instalada.
    func quitarLoDeAntes() {
        try? FileManager.default.removeItem(at: ConsoleLog.directorioDeAntes)
        try? FileManager.default.removeItem(at: FileManager.default.documentsDirectory.appendingPathComponent("ExportedCoreDataStores"))
        for clave in ["isAppLimitDisabled", "isCowExploitSupported", "patchedApps"] { UserDefaults.standard.removeObject(forKey: clave) }
    }
}

extension MaintenanceManager {
    /// Quien viene de la 0.1.7 puede tener más apps activas de las que su cuenta admite. Se le dice una vez, y otra solo si sobran más. Elige la persona: aquí no
    /// se desactiva nada.
    @MainActor
    func avisoDeApps() -> (titulo: String, mensaje: String)? {
        let clave = "avisadasDeMas"
        guard let team = DatabaseManager.shared.activeTeam(in: DatabaseManager.shared.viewContext) else { return nil }
        let limites = LimitesDeCuenta.de(gratuita: team.type == .free)
        let ocupan = InstalledApp.fetchActiveApps(in: DatabaseManager.shared.viewContext).filter { $0.team?.type == .free }.map(\.requiredActiveSlots).reduce(0, +)
        let sobran = limites.sobran(ocupan: ocupan), dicho = UserDefaults.standard.integer(forKey: clave)
        UserDefaults.standard.set(sobran, forKey: clave)
        guard let tope = limites.appsActivas, sobran > dicho else { return nil }
        return (
            String(format: NSLocalizedString("You have %1$d active apps, and your account allows %2$d", comment: ""), ocupan, tope),
            NSLocalizedString("AleStore 0.1.7 did not always count them. iOS may refuse to install or refresh the ones over the limit. In My Apps you can choose which ones to deactivate: AleStore backs them up first, and they come back with their data when you activate them again. Nothing is deactivated on its own.", comment: "")
        )
    }
    /// Lo que quien viene de la 0.1.7 tiene repartido y solo puede quitar él: su llave de firma dentro de las apps y los emparejamientos a la vista en Archivos.
    /// Se dice una vez, y otra solo si hay más.
    @MainActor
    func avisoDeLlaves() -> (titulo: String, mensaje: String)? {
        let clave = "avisadasConLlave"
        let activas = InstalledApp.fetchActiveApps(in: DatabaseManager.shared.viewContext).map(\.resignedBundleIdentifier)
        let (apps, emparejamientos) = (Firma.conLlaveDeAntes(activas).count, PairingFileManager.shared.forgottenWirelessFiles.count)
        let hay = apps + emparejamientos, dicho = UserDefaults.standard.integer(forKey: clave)
        UserDefaults.standard.set(hay, forKey: clave)
        guard hay > dicho else { return nil }
        var mensajes: [String] = []
        if apps > 0 {
            mensajes.append(String(format: NSLocalizedString("Apps with a copy of your signing key inside: %d. To take it out, sign them again from Settings, in Certificates. They keep their data.", comment: ""), apps))
        }
        if emparejamientos > 0 {
            mensajes.append(String(format: NSLocalizedString("Pairing files in the Files app: %d. Whoever gets one can control this device over the network. You can delete them from Settings, in Pairing File.", comment: ""), emparejamientos))
        }
        return (NSLocalizedString("AleStore 0.1.7 left copies of your keys", comment: ""), mensajes.joined(separator: "\n\n"))
    }
}
