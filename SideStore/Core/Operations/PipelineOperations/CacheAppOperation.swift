//
//  CacheAppOperation.swift
//  SideStore
//
//  Created by Magesh K on 30/07/26.
//  Copyright © 2026 AltStore. All rights reserved.
//

import Foundation

final class CacheAppOperation: BasePipelineOperation<InstallAppOperationContext, URL?>, @unchecked Sendable {

    override func execute(parentProgress: Progress?) async throws -> URL? {
        let startTime = CFAbsoluteTimeGetCurrent()
        debugLog("[CacheAppOperation] execute() started")
        defer {
            let elapsed = CFAbsoluteTimeGetCurrent() - startTime
            debugLog("[CacheAppOperation] execute() took: \(String(format: "%.3fs", elapsed))")
        }
        try await super.executePreconditionCheck(parentProgress: parentProgress)
        self.setProgress(10)

        guard let appBundle = context.targetAppBundle else {
            debugLog("[CacheAppOperation] context.appBundle is nil")
            self.setProgress(100)
            return nil
        }

        self.setProgress(40)
        let (signature, targetFileURL) = try Self.cachePayload(for: appBundle.fileURL)
        self.context.copiaEnUso = CopiaEnUso(signature)
        self.context.appBundleFingerprint = signature
        self.setProgress(100)
        return targetFileURL
    }

    @discardableResult
    static func cachePayload(for bundleURL: URL) throws -> (signature: String, targetFileURL: URL) {
        guard let signature = AppBundleFingerprint.compute(for: bundleURL) else {
            throw OperationError.invalidApp(reason: "Failed to compute app bundle fingerprint for '\(bundleURL.lastPathComponent)'")
        }

        let targetFileURL = InstalledApp.payloadURL(forSignature: signature)
        if !FileManager.default.fileExists(atPath: targetFileURL.path) {
            let parentDir = targetFileURL.deletingLastPathComponent()
            // se copia al lado y se cambia de nombre: si AleStore se cierra a la mitad, no queda una copia incompleta con el nombre de la entera
            let halfway = parentDir.deletingLastPathComponent().appendingPathComponent(UUID().uuidString), enUso = CopiaEnUso(halfway.lastPathComponent)
            defer { withExtendedLifetime(enUso) { try? FileManager.default.removeItem(at: halfway) } }
            try FileManager.default.createDirectory(at: halfway, withIntermediateDirectories: true, attributes: nil)
            SideStore.debugLog("[CacheAppOperation] Caching app bundle for signature \(signature) to \(targetFileURL.path)")
            try FileManager.default.copyItem(at: bundleURL, to: halfway.appendingPathComponent(targetFileURL.lastPathComponent))
            try FileManager.default.moveItem(at: halfway, to: parentDir, shouldReplace: true)
        } else {
            SideStore.debugLog("[CacheAppOperation] Payload already cached for signature \(signature), skipping copy.")
        }

        return (signature, targetFileURL)
    }

    static func pruneUnusedCaches(activeSignatures: Set<String> = [], activeBundleIDs: Set<String>, isActivelyManaging: (String) -> Bool) {
        // 1. Prune unused payloads in Apps/Payloads/
        let payloadsDirectory = InstalledApp.appsDirectoryURL.appendingPathComponent("Payloads")
        if let cachedPayloadDirs = try? FileManager.default.contentsOfDirectory(
            at: payloadsDirectory,
            includingPropertiesForKeys: [.isDirectoryKey, .nameKey],
            options: [.skipsSubdirectoryDescendants, .skipsHiddenFiles]
        ) {
            for payloadDir in cachedPayloadDirs {
                do {
                    let resourceValues = try payloadDir.resourceValues(forKeys: [.isDirectoryKey, .nameKey])
                    guard let isDirectory = resourceValues.isDirectory, let signature = resourceValues.name else { continue }
                    if isDirectory && !activeSignatures.contains(signature) && !CopiaEnUso.hay(signature) {
                        SideStore.debugLog("[CacheAppOperation] DELETING UNUSED CACHED PAYLOAD: \(signature)")
                        try FileManager.default.removeItem(at: payloadDir)
                    }
                } catch {
                    SideStore.debugLog("[CacheAppOperation] Failed to remove cached payload directory: \(error)")
                }
            }
        }

        // 2. Prune unused instance directories in Apps/
        do {
            let cachedAppDirectories = try FileManager.default.contentsOfDirectory(
                at: InstalledApp.appsDirectoryURL,
                includingPropertiesForKeys: [.isDirectoryKey, .nameKey],
                options: [.skipsSubdirectoryDescendants, .skipsHiddenFiles]
            )
            for appDirectory in cachedAppDirectories {
                do {
                    let resourceValues = try appDirectory.resourceValues(forKeys: [.isDirectoryKey, .nameKey])
                    guard let isDirectory = resourceValues.isDirectory, let bundleID = resourceValues.name else { continue }
                    if bundleID == "Payloads" { continue }
                    
                    if isDirectory && !activeBundleIDs.contains(bundleID) && !isActivelyManaging(bundleID) {
                        SideStore.debugLog("[CacheAppOperation] DELETING CACHED APP: \(bundleID)")
                        try FileManager.default.removeItem(at: appDirectory)
                    }
                } catch {
                    SideStore.debugLog("[CacheAppOperation] Failed to remove cached app directory: \(error)")
                }
            }
        } catch {
            SideStore.debugLog("[CacheAppOperation] Failed to remove cached apps: \(error)")
        }
    }
}

/// Hasta que una app se instala, la base de datos no sabe que su copia guardada hace falta, y la limpieza se la llevaría. Mientras la operación la tenga, no.
final class CopiaEnUso: @unchecked Sendable {
    private static let candado = NSLock()
    nonisolated(unsafe) private static var todas: [String: Int] = [:]
    private let firma: String

    init(_ firma: String) {
        self.firma = firma
        Self.candado.withLock { Self.todas[firma, default: 0] += 1 }
    }

    deinit {
        Self.candado.withLock {
            let quedan = Self.todas[self.firma, default: 1] - 1
            Self.todas[self.firma] = quedan > 0 ? quedan : nil
        }
    }

    static func hay(_ firma: String) -> Bool { self.candado.withLock { self.todas[firma] != nil } }
}
