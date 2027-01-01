//
//  UninstallAppOperation.swift
//  SideStore
//
//  Created by Magesh K on 3/8/26.
//  Copyright © 2026 SideStore. All rights reserved.
//

import Foundation
import CoreData

final class UninstallAppOperation: BasePipelineOperation<InstallAppOperationContext, InstalledApp>, @unchecked Sendable {
    
    override func execute(parentProgress: Progress?) async throws -> InstalledApp {
        let startTime = CFAbsoluteTimeGetCurrent()
        debugLog("[UninstallAppOperation] execute() started")
        defer {
            let elapsed = CFAbsoluteTimeGetCurrent() - startTime
            debugLog("[UninstallAppOperation] execute() took: \(String(format: "%.3fs", elapsed))")
        }
        try await super.executePreconditionCheck(parentProgress: parentProgress)
        guard let installedApp = self.context.installedApp else {
            throw OperationError.invalidParameters("UninstallAppOperation.main: self.context.installedApp is nil")
        }
        
        
        let bundleID = await installedApp.managedObjectContext?.perform { installedApp.bundleIdentifier }
        if bundleID?.isAltStoreAppID == true {
            throw OperationError.invalidParameters("AleStore cannot delete itself.")
        }
        
        let resignedBundleIdentifier = await installedApp.managedObjectContext?.perform {
            self.resignedBundleIdentifier(for: installedApp)
        }
        guard let resignedBundleIdentifier else {
            throw OperationError.invalidParameters("UninstallAppOperation: installedApp.managedObjectContext is nil")
        }
        
        // al desactivar, con la app se van sus datos: tiene que haber un respaldo de esta misma operación, comprobado
        let isDeactivating = self.context.pipelineSteps.contains { $0.step == .backupAppData }
        if isDeactivating, self.context.respaldoConfirmado == nil {
            throw Firma.NoSePudo(codigo: "BACKUP-004", detalle: "La app no se ha quitado.")
        }
        // Desde que se quite y hasta que se restaure, lo único que queda de sus datos es ese respaldo. Se apunta antes: si AleStore se cierra aquí, al volver hay que
        // saber que la app entraría vacía. Sin poder apuntarlo, no se quita.
        let backups = isDeactivating ? FileManager.default.appBackupsDirectory : nil
        if let backups { try Respaldo.marcarSinDevolver(backups, app: resignedBundleIdentifier) }
        
        // send uninstall payload to device
        do {
            await CellularRefreshManager.shared.turnOffDataIfNeeded()
            try await removeApp(resignedBundleIdentifier)
            await CellularRefreshManager.shared.turnOnDataIfNeeded()
        } catch {
            await CellularRefreshManager.shared.turnOnDataIfNeeded()
            // la conexión puede cortarse con la app ya quitada: volver a ponerla la dejaría sin sus datos
            let isStillThere = await installedApp.managedObjectContext?.perform { installedApp.isOnDevice } ?? true
            guard !isStillThere else {
                if let backups { Respaldo.quitarMarca(backups, app: resignedBundleIdentifier) }
                throw error
            }
            debugLog("[UninstallAppOperation] \(resignedBundleIdentifier) ya no está, aunque la conexión falló: \(error)")
        }
        self.context.quitarAyudante(resignedBundleIdentifier)
        
        self.setProgress(100)
        return installedApp
    }
    
    private func resignedBundleIdentifier(for installedApp: InstalledApp) -> String {
        installedApp.resignedBundleIdentifier
    }
}
