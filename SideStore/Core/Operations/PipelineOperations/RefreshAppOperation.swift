//
//  RefreshAppOperation.swift
//  AltStore
//
//  Created by Riley Testut on 2/27/20.
//  Copyright © 2020 Riley Testut. All rights reserved.
//

import Foundation
import CoreData
import SideSign

final class RefreshAppOperation: BasePipelineOperation<InstallAppOperationContext, InstalledApp>, @unchecked Sendable {
    
    override func execute(parentProgress: Progress?) async throws -> InstalledApp {
        let startTime = CFAbsoluteTimeGetCurrent()
        debugLog("[RefreshAppOperation] execute() started")
        defer {
            let elapsed = CFAbsoluteTimeGetCurrent() - startTime
            debugLog("[RefreshAppOperation] execute() took: \(String(format: "%.3fs", elapsed))")
        }
        try await super.executePreconditionCheck(parentProgress: parentProgress)
        
        guard let profiles = self.context.provisioningProfiles else {
            throw OperationError.invalidParameters("RefreshAppOperation.execute: self.context.provisioningProfiles is nil")
        }
        
        guard let appBundle = self.context.targetAppBundle else {
            throw OperationError.invalidParameters("RefreshAppOperation: context.targetAppBundle is nil")
        }
        self.setProgress(10)
        
        if self.context.isCellularRefreshGroup {
            debugLog("[RefreshAppOperation] Queueing \(self.context.bundleIdentifier) into batch profile injection (isCellularRefreshGroup = true)")
            self.context.sharedContext.addPendingProfileBatch(PendingProfileBatch(
                bundleID: self.context.bundleIdentifier,
                targetBundleID: self.context.targetBundleIdentifier,
                profiles: profiles,
                app: self.context.installedApp,
                certStatus: self.context.targetCertStatus,
                onRenewed: { [context = self.context!] in await context.anotarRenovacion(app: $0, perfiles: $1) }
            ))
            self.setProgress(85)
            guard let app = self.context.installedApp else {
                throw OperationError.invalidParameters("RefreshAppOperation: context.installedApp is nil")
            }
            return app
        }
        
        do {
            await CellularRefreshManager.shared.turnOffDataIfNeeded()
            for p in profiles {
                try await installProvisioningProfiles(p.value.data)
            }
            await CellularRefreshManager.shared.turnOnDataIfNeeded()
        } catch {
            await CellularRefreshManager.shared.turnOnDataIfNeeded()
            throw error
        }
        
        self.setProgress(80)
        let dbContext = self.context.dbBackgroundContext
        
        let (installedApp, app) = try await dbContext.perform {
            let installedApp = try self.updateInstalledApp(for: appBundle, profiles: profiles, in: dbContext)
            return (installedApp, installedApp.resignedBundleIdentifier)
        }
        await self.context.anotarRenovacion(app: app, perfiles: profiles.values.map(\.data))
        
        self.setProgress(100)
        return installedApp
    }
    
    private func updateInstalledApp(for appBundle: ALTApplication, profiles: [String: ALTProvisioningProfile], in dbContext: NSManagedObjectContext) throws -> InstalledApp {
        self.setProgress(self.progress.completedUnitCount + 1)
        
        guard let mainApp = self.context.installedApp,
              let installedApp = dbContext.object(with: mainApp.objectID) as? InstalledApp else {
            throw OperationError.invalidParameters("Could not find installed database record for '\(appBundle.name)'")
        }
        installedApp.renew(with: profiles, targetBundleID: self.context.targetBundleIdentifier, certStatus: self.context.targetCertStatus)
        return installedApp
    }
}

extension InstalledApp {
    /// La fecha de la app es la de su perfil, no la del de una de sus extensiones. También cuando varias se renuevan juntas con datos móviles.
    func renew(with profiles: [String: ALTProvisioningProfile], targetBundleID: String, certStatus: CertificateStatus?) {
        if let suyo = profiles[targetBundleID] ?? profiles.values.first { self.update(provisioningProfile: suyo) }
        if let certStatus { self.certificateStatus = certStatus }
        for installedExtension in self.appExtensions {
            guard let provisioningProfile = profiles[installedExtension.bundleIdentifier] else { continue }
            installedExtension.update(provisioningProfile: provisioningProfile)
        }
    }
}
