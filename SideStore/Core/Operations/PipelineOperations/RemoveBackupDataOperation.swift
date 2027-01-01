//
//  RemoveBackupDataOperation.swift
//  AltStore
//
//  Created by Riley Testut on 5/13/20.
//  Copyright © 2020 Riley Testut. All rights reserved.
//

import Foundation

final class RemoveBackupDataOperation: BasePipelineOperation<InstallAppOperationContext, Bool>, @unchecked Sendable
{
    private let coordinator = NSFileCoordinator()
    private let coordinatorQueue = OperationQueue()
    
    override func execute(parentProgress: Progress?) async throws -> Bool {
        let startTime = CFAbsoluteTimeGetCurrent()
        debugLog("[RemoveBackupDataOperation] execute() started")
        defer {
            let elapsed = CFAbsoluteTimeGetCurrent() - startTime
            debugLog("[RemoveBackupDataOperation] execute() took: \(String(format: "%.3fs", elapsed))")
        }
        try await super.executePreconditionCheck(parentProgress: parentProgress)
        self.setProgress(10)
        
        guard let installedApp = self.context.installedApp else {
            throw OperationError.invalidParameters("RemoveBackupDataOperation.main: self.context.installedApp is nil")
        }
        
        self.setProgress(30)
        let app = await installedApp.managedObjectContext?.perform { installedApp.resignedBundleIdentifier }
        guard let app, let backups = FileManager.default.appBackupsDirectory else {
            throw OperationError.missingAppGroup(name: installedApp.bundleIdentifier)
        }
        
        let afterRestoring = self.context.pipelineSteps.contains { $0.step == .restoreAppData }
        if afterRestoring {
            // solo si esta misma operación devolvió todo lo que traía. Lo que no volvió no está en ningún otro sitio
            guard var vuelta = self.context.vuelta else {
                // la app ya está puesta: entró sin sus datos, y en la pantalla no se distingue de un fallo suyo
                self.context.anotarSinRespaldo(app: app)
                self.setProgress(100)
                return false
            }
            // al ayudante sí le cupo, pero si la app no lleva ese grupo en su firma el iPhone borra su carpeta al irse él
            let sinDueno = self.context.sinDueno(en: Respaldo.lugar(backups, app))
            if !sinDueno.isEmpty { (vuelta.sinSitio, vuelta.entera) = (Set(vuelta.sinSitio + sinDueno).sorted(), false) }
            self.context.anotarVuelta(vuelta, app: app)
            guard vuelta.entera == true else {
                debugLog("[RemoveBackupDataOperation] No volvió todo a \(app). Su respaldo se conserva.")
                self.setProgress(100)
                return false
            }
        }
        
        self.setProgress(60)
        let intent = NSFileAccessIntent.writingIntent(with: Respaldo.lugar(backups, app), options: [.forDeleting])
        try await self.coordinator.coordinate(with: [intent], queue: self.coordinatorQueue)
        
        // el que la persona tenía antes de importar otro se va solo cuando quita la app
        try Respaldo.quitar(backups, app: app, tambienElDeAntes: !afterRestoring)
        self.setProgress(100)
        return true
    }
}
