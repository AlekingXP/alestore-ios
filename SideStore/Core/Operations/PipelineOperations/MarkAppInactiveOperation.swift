//
//  MarkAppInactiveOperation.swift
//  SideStore
//
//  Created by Magesh K on 3/8/26.
//  Copyright © 2026 SideStore. All rights reserved.
//

import Foundation
import CoreData

final class MarkAppInactiveOperation: BasePipelineOperation<InstallAppOperationContext, InstalledApp>, @unchecked Sendable {
    /// Con `true`, la deja como estaba: al final no se quitó.
    let active: Bool
    
    init(active: Bool = false, context: InstallAppOperationContext) throws {
        self.active = active
        try super.init(context: context)
    }
    
    override func execute(parentProgress: Progress?) async throws -> InstalledApp {
        let startTime = CFAbsoluteTimeGetCurrent()
        debugLog("[MarkAppInactiveOperation] execute() started")
        defer {
            let elapsed = CFAbsoluteTimeGetCurrent() - startTime
            debugLog("[MarkAppInactiveOperation] execute() took: \(String(format: "%.3fs", elapsed))")
        }
        try await super.executePreconditionCheck(parentProgress: parentProgress)
        guard let installedApp = self.context.installedApp else {
            throw OperationError.invalidParameters("MarkAppInactiveOperation: self.context.installedApp is nil")
        }
        
        let backgroundContext = self.context.dbBackgroundContext
        
        let result = try await backgroundContext.perform {
            let installedAppInContext = backgroundContext.object(with: installedApp.objectID) as! InstalledApp
            installedAppInContext.isActive = self.active
            // guardado ya: el paso siguiente la quita del teléfono, y si AleStore se cierra ahí tiene que seguir en la lista con su respaldo
            if backgroundContext.hasChanges { try backgroundContext.save() }
            return installedAppInContext
        }
        
        self.setProgress(100)
        return result
    }
}
