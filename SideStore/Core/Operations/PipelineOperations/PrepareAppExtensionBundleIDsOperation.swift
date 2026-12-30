//
//  PrepareAppExtensionBundleIDsOperation.swift
//  SideStore
//
//  Created by Magesh K on 01/08/26.
//  Copyright © 2026 AltStore. All rights reserved.
//

import Foundation

final class PrepareAppExtensionBundleIDsOperation: BasePipelineOperation<InstallAppOperationContext, Void>, @unchecked Sendable {
    override func execute(parentProgress: Progress?) async throws {
        let startTime = CFAbsoluteTimeGetCurrent()
        debugLog("[PrepareAppExtensionBundleIDsOperation] execute() started")
        defer {
            let elapsed = CFAbsoluteTimeGetCurrent() - startTime
            debugLog("[PrepareAppExtensionBundleIDsOperation] execute() took: \(String(format: "%.3fs", elapsed))")
        }
        try await super.executePreconditionCheck(parentProgress: parentProgress)
        
        // Con un solo perfil para todo, cada extensión conserva su nombre detrás del de la app. Sin esto llevaría el mismo que ella.
        if self.context.useMainProfile || self.context.overrideProvisioningProfile != nil {
            let target = self.context.targetBundleIdentifier
            if let appBundle = self.context.targetAppBundle, let profile = self.context.provisioningProfiles?[target] {
                var appexBundleIds: [String: String] = [:]
                for appex in appBundle.appExtensions {
                    let id = appex.bundleIdentifier
                    let final = id.replacingOccurrences(of: appBundle.bundleIdentifier, with: profile.identificador(para: target))
                    appexBundleIds[id] = final
                    appexBundleIds[id.replacingOccurrences(of: appBundle.bundleIdentifier, with: target)] = final
                }
                self.context.appexBundleIds = appexBundleIds
            }
        }
        self.setProgress(100)
    }
}
