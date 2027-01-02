//
//  StageBackupAppOperation.swift
//  SideStore
//
//  Created by Magesh K on 30/07/26.
//  Copyright © 2026 AltStore. All rights reserved.
//

import Foundation
import SideSign

final class StageBackupAppOperation: BasePipelineOperation<InstallAppOperationContext, InstalledApp>, @unchecked Sendable {
    let targetApp: InstalledApp?

    init(app: InstalledApp?, context: InstallAppOperationContext) throws {
        self.targetApp = app
        try super.init(context: context)
    }

    override func execute(parentProgress: Progress?) async throws -> InstalledApp {
        let startTime = CFAbsoluteTimeGetCurrent()
        debugLog("[StageBackupAppOperation] execute() started")
        defer {
            let elapsed = CFAbsoluteTimeGetCurrent() - startTime
            debugLog("[StageBackupAppOperation] execute() took: \(String(format: "%.3fs", elapsed))")
        }
        try await super.executePreconditionCheck(parentProgress: parentProgress)
        self.setProgress(10)
        
        guard let targetApp = self.targetApp else {
            debugLog("[StageBackupAppOperation] Error: target app is nil")
            throw OperationError.invalidParameters("StageBackupAppOperation: target app is nil")
        }
        
        debugLog("[StageBackupAppOperation] Preparing backup app stage for '\(targetApp.name)' (\(targetApp.bundleIdentifier)), target bundleID: '\(context.targetBundleIdentifier)'")
        
        guard ALTApplication(fileURL: targetApp.fileURL) != nil else {
            debugLog("[StageBackupAppOperation] Error: ALTApplication invalid/not found at \(targetApp.fileURL.path)")
            throw OperationError.missingAppBundle(reason: "Could not find application bundle for '\(targetApp.name)' at '\(targetApp.fileURL.lastPathComponent)'")
        }
        try await self.checkBackups(of: targetApp)
        // el ayudante se anuncia también con el nombre de la app: que siga ahí de una activación cortada no quiere decir que ella esté
        self.context.estabaPuesta = targetApp.isActive || AppsApuntadas.enSuLugar(targetApp.resignedBundleIdentifier) == .laApp

        self.setProgress(20)
        let temporaryDirectoryURL = context.temporaryDirectory.appendingPathComponent("SideBackup-" + UUID().uuidString)
        debugLog("[StageBackupAppOperation] Creating temp directory at \(temporaryDirectoryURL.path)")
        try FileManager.default.createDirectory(at: temporaryDirectoryURL, withIntermediateDirectories: true, attributes: nil)

        guard let sidebackupFileURL = Bundle.main.url(forResource: "SideBackup", withExtension: "ipa") else {
            debugLog("[StageBackupAppOperation] Error: SideBackup.ipa resource not found in main bundle")
            throw OperationError.invalidParameters("Resource 'SideBackup.ipa' could not be found in the main bundle.")
        }
        debugLog("[StageBackupAppOperation] Found SideBackup.ipa at \(sidebackupFileURL.path)")

        self.setProgress(40)
        debugLog("[StageBackupAppOperation] Unzipping SideBackup.ipa...")
        let unzippedAppBundleURL = try FileManager.default.unzipAppBundle(at: sidebackupFileURL, toDirectory: temporaryDirectoryURL)
        debugLog("[StageBackupAppOperation] Unzipped SideBackup app bundle to \(unzippedAppBundleURL.path)")
        
        // como sale de AleStore, para comparar lo firmado con ella
        let untouchedURL = temporaryDirectoryURL.appendingPathComponent("original").appendingPathComponent(unzippedAppBundleURL.lastPathComponent)
        try FileManager.default.createDirectory(at: untouchedURL.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: nil)
        try FileManager.default.copyItem(at: unzippedAppBundleURL, to: untouchedURL)
        context.originalDelAyudante = untouchedURL
        
        guard let sideBackupBundle = ALTApplication(fileURL: unzippedAppBundleURL) else {
            debugLog("[StageBackupAppOperation] Error: Failed to instantiate ALTApplication at \(unzippedAppBundleURL.path)")
            throw OperationError.missingAppBundle(reason: "Unzipped bundle directory could not be located at '\(unzippedAppBundleURL.lastPathComponent)'")
        }

        self.setProgress(70)
        debugLog("[StageBackupAppOperation] Updating Info.plist: CFBundleDisplayName='\(targetApp.name)', CFBundleIdentifier='\(context.targetBundleIdentifier)'")
        var updates: [String: any Sendable] = [
            "CFBundleDisplayName": targetApp.name,
            kCFBundleIdentifierKey as String: context.targetBundleIdentifier
        ]

        // Los grupos que la app instalada lleva en su firma. La copia guardada solo dice los que pide, y le faltan los que se añadieron a mano:
        // sin ellos, lo que la app comparte con su widget no entra en el respaldo y se pierde al desactivarla.
        let instalados = context.gruposInstalados(app: targetApp.resignedBundleIdentifier)
        let targetAppBundle = ALTApplication(fileURL: targetApp.fileURL)
        var targetAppGroups = instalados.isEmpty ? (targetAppBundle?.entitlements[.appGroups] as? [String]) ?? [] : instalados
        // y el de AleStore, tal como se llama en la que está corriendo: es donde se deja el respaldo
        let backupsGroup = Bundle.main.altstoreAppGroup ?? Bundle.baseAltStoreAppGroupID
        targetAppGroups.removeAll { self.context.esDeOtraAleStore($0) || Firma.marcador($0, grupo: true) }
        targetAppGroups.append(backupsGroup)

        // replace sidebackup app's entitlements with target app's entilements (for appgroup!)
        context.permisosDeAntes = context.additionalEntitlements
        context.additionalEntitlements[.appGroups] = targetAppGroups

        let installedAppUTI: [String: any Sendable] = [
            "UTTypeConformsTo": [],
            "UTTypeDescription": "SideStore Backup App",
            "UTTypeIconFiles": [],
            "UTTypeIdentifier": targetApp.installedBackupAppUTI,
            "UTTypeTagSpecification": [:]
        ]

        var exportedUTIs = sideBackupBundle.infoPlist[Bundle.Info.exportedUTIs] as? [[String: any Sendable]] ?? []
        exportedUTIs.append(installedAppUTI)
        updates[Bundle.Info.exportedUTIs] = exportedUTIs

        if let cachedAppBundle = ALTApplication(fileURL: targetApp.fileURL),
           let icon = cachedAppBundle.icon?.resizing(to: CGSize(width: 180, height: 180)),
           let iconData = icon.pngData() {
            let iconFileURL = unzippedAppBundleURL.appendingPathComponent("AppIcon.png")
            try? iconData.write(to: iconFileURL, options: .atomic)
            updates["CFBundleIcons"] = ["CFBundlePrimaryIcon": ["CFBundleIconFiles": [iconFileURL.lastPathComponent]]]
            debugLog("[StageBackupAppOperation] Saved resized app icon to \(iconFileURL.path)")
        }

        try sideBackupBundle.updateInfoPlist(with: updates)
        debugLog("[StageBackupAppOperation] Updated Info.plist written via sideBackupBundle.updateInfoPlist")

        self.setProgress(90)
        guard let updatedBundle = ALTApplication(fileURL: unzippedAppBundleURL) else {
            debugLog("[StageBackupAppOperation] Error: Failed to reload ALTApplication for staged backup app at \(unzippedAppBundleURL.path)")
            throw OperationError.missingAppBundle(reason: "Failed to reload ALTApplication for staged backup app at '\(unzippedAppBundleURL.lastPathComponent)'")
        }
        context.targetAppBundle = updatedBundle
        debugLog("[StageBackupAppOperation] Successfully set context.appBundle to staged SideBackup app ('\(updatedBundle.bundleIdentifier)')")
        self.setProgress(100)
        return targetApp
    }
    
    /// Lo que ya se sabe que no puede salir bien se dice antes de empezar.
    private func checkBackups(of targetApp: InstalledApp) async throws {
        guard let backups = FileManager.default.appBackupsDirectory else {
            throw Firma.NoSePudo(codigo: "GROUP-017", detalle: Bundle.main.altstoreAppGroup ?? Bundle.baseAltStoreAppGroupID)
        }
        let app = targetApp.resignedBundleIdentifier
        switch self.context.operacion {
        case .restore?, .activate?:
            if !Respaldo.enMarcha(backups, app: app) { Respaldo.recuperar(backups, app: app) }
            guard Respaldo.hay(backups, app: app) else {
                // la que está desactivada se activa igual, sin sus datos, y se dice al terminar: no tiene otra forma de volver
                if case .activate? = self.context.operacion { return }
                throw Firma.NoSePudo(codigo: "BACKUP-006", detalle: targetApp.name)
            }
            // figura como desactivada y sigue puesta: sus datos de hoy pueden ser más nuevos que los del respaldo. Al restaurar ya se avisa antes de empezar
            if case .activate? = self.context.operacion, AppsApuntadas.enSuLugar(app) == .laApp {
                guard await self.context.handler.backupHandler.replaceCurrentData(appName: targetApp.name) else { throw OperationError.cancelled }
            }
            // con la lista ilegible no hay nada que preguntar: el ayudante se detiene y dice que está dañado
            if let origin = try? FileManager.default.origenDelRespaldo(app), origin != .suyo {
                guard await self.context.handler.backupHandler.restoreUnknownBackup(origin, appName: targetApp.name) else { throw OperationError.cancelled }
            }
        case .backup?, .deactivate?:
            // guardar ahora puede ser guardar la app vacía encima de lo único que queda de sus datos. Si los tiene, lo sabe la persona, y el que hay se aparta
            if Respaldo.sinDevolver(backups, app: app) {
                guard await self.context.handler.backupHandler.saveAsItIsToday(appName: targetApp.name, doubt: .mayBeEmpty) else {
                    throw Firma.NoSePudo(codigo: "BACKUP-007", detalle: "Restaura primero el respaldo de \(targetApp.name), o bórralo si ya no lo quieres.")
                }
                Respaldo.apuntarVuelta(backups, app: app, entera: false)
            }
        default: break
        }
    }
}
