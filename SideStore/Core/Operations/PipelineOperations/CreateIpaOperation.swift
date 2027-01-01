//
//  CreateIpaOperation.swift
//  SideStore
//
//  Created by Magesh K on 9/9/26.
//  Copyright © 2026 SideStore. All rights reserved.
//

import Foundation
import SideSign

final class CreateIpaOperation: BasePipelineOperation<InstallAppOperationContext, URL?>, @unchecked Sendable {

    override func execute(parentProgress: Progress?) async throws -> URL? {
        let startTime = CFAbsoluteTimeGetCurrent()
        debugLog("[CreateIpaOperation] execute() started")
        defer {
            let elapsed = CFAbsoluteTimeGetCurrent() - startTime
            debugLog("[CreateIpaOperation] execute() took: \(String(format: "%.3fs", elapsed))")
        }
        try await super.executePreconditionCheck(parentProgress: parentProgress)
        self.setProgress(10)
        (self.context.ipaFirmado, self.context.seMandaElIPA) = (nil, false)

        guard UserDefaults.standard.preferResignedIPA || UserDefaults.standard.isExportResignedAppEnabled else {
            debugLog("[CreateIpaOperation] Skipping: preferResignedIPA and isExportResignedAppEnabled are disabled")
            self.setProgress(100)
            return nil
        }

        let resignedAppBundle = try self.context.exigirAprobada()

        let appURL = resignedAppBundle.fileURL
        debugLog("[CreateIpaOperation] Packaging app bundle at \(appURL.path)...")
        self.setProgress(30)

        // una más grande no cabe en un IPA de los que sabe hacer: va la carpeta
        guard Firma.Paquete.cabe(appURL) else {
            debugLog("[CreateIpaOperation] \(appURL.lastPathComponent) does not fit in an IPA: the folder will be sent instead.")
            self.setProgress(100)
            return nil
        }
        let ipaURL = try FileManager.default.zipAppBundle(at: appURL, compressionLevel: .none)
        self.setProgress(80)
        // lo que se revisó fue la carpeta
        try Firma.Paquete.comparar(ipaURL, con: appURL)
        (self.context.ipaFirmado, self.context.seMandaElIPA) = (ipaURL, UserDefaults.standard.preferResignedIPA)
        self.setProgress(100)
        debugLog("[CreateIpaOperation] Packaged IPA created at \(ipaURL.path)")
        return ipaURL
    }
}
