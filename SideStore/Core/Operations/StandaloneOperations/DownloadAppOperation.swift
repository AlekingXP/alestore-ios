//
//  DownloadAppOperation.swift
//  AltStore
//
//  Created by Riley Testut on 6/10/19.
//  Copyright © 2019 Riley Testut. All rights reserved.
//

import Foundation
import SideSign

final class DownloadAppOperation: BasePipelineOperation<InstallAppOperationContext, ALTApplication>, @unchecked Sendable {
    private(set) var app: AppProtocol

    private let appName: String
    private let bundleIdentifier: String
    private let destinationURL: URL

    private let temporaryDirectory = FileManager.default.uniqueTemporaryURL()
    private var activeDownloadTask: URLSessionDownloadTask?

    override func cancel() {
        super.cancel()
        self.activeDownloadTask?.cancel()
    }

    init(app: AppProtocol, destinationURL: URL, context: InstallAppOperationContext) throws {
        self.app = app

        self.appName = app.name
        self.bundleIdentifier = context.bundleIdentifier
        self.destinationURL = destinationURL

        try super.init(context: context)
    }

    override func execute(parentProgress: Progress?) async throws -> ALTApplication {
        let startTime = CFAbsoluteTimeGetCurrent()
        debugLog("[DownloadAppOperation] execute() started")
        defer {
            let elapsed = CFAbsoluteTimeGetCurrent() - startTime
            debugLog("[DownloadAppOperation] execute() took: \(String(format: "%.3fs", elapsed))")
        }
        try await super.executePreconditionCheck(parentProgress: parentProgress)
        
        defer {
            if FileManager.default.fileExists(atPath: self.temporaryDirectory.path) {
                do {
                    try FileManager.default.removeItem(at: self.temporaryDirectory)
                } catch {
                    debugLog("[DownloadAppOperation] Failed to remove DownloadAppOperation temporary directory: \(self.temporaryDirectory). \(error)")
                }
            }
        }
        
        if self.isCancelled { throw OperationError.cancelled }
        if let error = self.context.error { throw error }
        
        debugLog("[DownloadAppOperation] Downloading App: \(self.bundleIdentifier)")

        do {
            var appVersion: AppVersion?

            if let version = app as? AppVersion {
                appVersion = version
            } else if let storeApp = app as? StoreApp {
                guard let latestVersion = storeApp.latestAvailableVersion else {
                    throw OperationError.missingUpdate(appName: self.appName)
                }

                // Attempt to download latest _available_ version, and fall back to older versions if necessary.
                appVersion = latestVersion
            }

            if let appVersion {
                try self.verify(appVersion)
                
                // set release Track for install/update
                if let track = appVersion.releaseTrack {
                    self.context.releaseTrack = track
                }
            }

            return try await self.download(appVersion ?? app)
            
        } catch let error as VerificationError where error.code == .iOSVersionNotSupported {
            let handler = self.context.handler.unsupportedVersionHandler
            guard let storeApp = app.storeApp,
                  let latestSupportedVersion = storeApp.latestSupportedVersion,
                  case let version = latestSupportedVersion.version,
                  version != storeApp.installedApp?.version
            else {
                throw error
            }

            if let installedApp = storeApp.installedApp {
                // guard !installedApp.matches(latestSupportedVersion) else { return self.finish(.failure(error)) }
                guard installedApp.hasUpdate else {
                    throw error
                }
            }

            let localizedVersion = latestSupportedVersion.localizedVersion
            let shouldDownload = try await handler.resolveUnsupportediOSVersion(
                errorDescription: error.localizedDescription,
                appName: self.appName,
                compatibleVersion: localizedVersion
            )

            if shouldDownload {
                return try await self.download(latestSupportedVersion)
            } else {
                throw OperationError.cancelled
            }
        }
    }

    private func verify(_ version: AppVersion) throws {
        if let minOSVersion = version.minOSVersion, !ProcessInfo.processInfo.isOperatingSystemAtLeast(minOSVersion) {
            throw VerificationError.iOSVersionNotSupported(app: version, requiredOSVersion: minOSVersion)
        } else if let maxOSVersion = version.maxOSVersion, ProcessInfo.processInfo.operatingSystemVersion > maxOSVersion {
            throw VerificationError.iOSVersionNotSupported(app: version, requiredOSVersion: maxOSVersion)
        }
    }
    
    private func download(@Managed _ app: AppProtocol) async throws -> ALTApplication {
        guard let sourceURL = $app.url else {
            throw OperationError.invalidParameters("Missing download URL for '\(self.appName)'.")
        }
        
        let archivo: URL
        if sourceURL.isFileURL {
            archivo = sourceURL
        } else {
            // en la carpeta de la operación, que se borra entera al terminar
            archivo = self.context.temporaryDirectory.appendingPathComponent("App.ipa")
            try await self.downloadFile(from: sourceURL, to: archivo)
        }
        self.setProgress(75)
        
        if let appVersion = app as? AppVersion {
            // All downloads go through this path, and `app` is
            // always an AppVersion if downloading from a source,
            // so context.appVersion != nil means downloading from source.
            self.context.appVersion = appVersion
            // antes de abrirlo: si no es lo que publicó la fuente, no hay nada que mirar dentro
            try await self.comprobar(archivo, es: appVersion)
        }
        
        let appBundle = try self.context.recibir(archivo, de: app, temporal: self.temporaryDirectory, en: self.destinationURL)
        self.setProgress(95)
        if UserDefaults.standard.isBundleIDVerificationEnabled {
            try await self.context.resolverIdentificador(appBundle, yaInstalada: $app.perform { Self.identificadorDeLaInstalada($0) })
        } else {
            debugLog("[DownloadAppOperation] Bundle ID verification disabled, skipping check.")
        }
        self.setProgress(100)
        return appBundle
    }
    
    /// El identificador que traía el paquete de la app ya instalada, antes de firmarla.
    private static func identificadorDeLaInstalada(_ app: AppProtocol) -> String? {
        guard let instalada = app as? InstalledApp ?? app.storeApp?.installedApp else { return nil }
        return ALTApplication(fileURL: instalada.fileURL)?.bundleIdentifier
    }
    
    /// Lo que la fuente dice del archivo: cuánto mide y su huella.
    private func comprobar(_ archivo: URL, @AsyncManaged es version: AppVersion) async throws {
        let ajustes = UserDefaults.standard
        guard !ajustes.appVerificationDisabled else { return }
        let (suya, mide) = await $version.perform { ($0.sha256?.lowercased(), $0.size) }
        
        if ajustes.isFileSizeVerificationEnabled, mide > 0 {
            let tiene = Int64(try archivo.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0)
            guard tiene == mide else { throw VerificationError.mismatchedSize(tiene, expectedSize: mide, app: version) }
        }
        guard ajustes.isChecksumVerificationEnabled else { return }
        guard let suya, !suya.isEmpty else {
            // se instala igual, y queda dicho en su informe
            self.context.registroDeFirma.anotar(Firma.Hallazgo("IPA-017", detalle: "La fuente no publica la huella de este archivo: AleStore no puede saber si llegó cambiado."))
            return
        }
        guard let huella = Firma.sha256(archivo.path)?.hex else { throw CocoaError(.fileReadUnknown) }
        verboseLog("[DownloadAppOperation] Comparing file hash (\(huella)) against expected hash (\(suya))...")
        guard huella == suya else { throw VerificationError.mismatchedHash(huella, expectedHash: suya, app: version) }
    }
    
    private func downloadFile(from downloadURL: URL, to destination: URL) async throws {
        debugLog("[DownloadAppOperation] download started: \(downloadURL)")
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let delegate = DownloadProgressDelegate(progress: self.progress, destination: destination) { result in
                continuation.resume(with: result)
            }
            let session = URLSession(configuration: .default, delegate: delegate, delegateQueue: nil)
            let task = session.downloadTask(with: downloadURL)
            self.activeDownloadTask = task
            task.resume()
        }
    }
}

private final class DownloadProgressDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    let progress: Progress
    private let destination: URL
    private var lastLoggedPercent: Int = -1
    private var lastLogTime: CFAbsoluteTime = 0
    private var continuation: ((Result<Void, Error>) -> Void)?
    private var hasResumed = false
    private let lock = NSLock()
    
    init(progress: Progress, destination: URL, completion: @escaping (Result<Void, Error>) -> Void) {
        self.progress = progress
        self.destination = destination
        self.continuation = completion
        super.init()
    }
    
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        // no hace falta llenar el disco para saber que no se va a aceptar
        let limit = Firma.Limites().maxPaquete
        if max(totalBytesWritten, totalBytesExpectedToWrite) > limit {
            finish(with: .failure(Firma.NoSePudo(codigo: "IPA-009", detalle: "El archivo mide más de \(Firma.megas(limit)), que es el tope.")))
            session.invalidateAndCancel()
            return
        }
        if totalBytesExpectedToWrite > 0 {
            let fraction = Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)
            self.progress.completedUnitCount = Int64(fraction * 75.0)
            let percent = Int(fraction * 100.0)
            let now = CFAbsoluteTimeGetCurrent()
            if percent != self.lastLoggedPercent && (now - self.lastLogTime >= 0.3 || percent == 100) {
                self.lastLoggedPercent = percent
                self.lastLogTime = now
                debugLog("[DownloadAppOperation] Download transfer: \(percent)% (\(ByteCountFormatter.string(fromByteCount: totalBytesWritten, countStyle: .file)) / \(ByteCountFormatter.string(fromByteCount: totalBytesExpectedToWrite, countStyle: .file)))")
            }
        } else {
            let mbWritten = Double(totalBytesWritten) / (1024.0 * 1024.0)
            let estimatedFraction = min(0.95, mbWritten / 100.0)
            self.progress.completedUnitCount = Int64(estimatedFraction * 75.0)
            let percent = Int(estimatedFraction * 100.0)
            let now = CFAbsoluteTimeGetCurrent()
            if percent != self.lastLoggedPercent && (now - self.lastLogTime >= 0.3 || percent == 100) {
                self.lastLoggedPercent = percent
                self.lastLogTime = now
                debugLog("[DownloadAppOperation] Download transfer: \(percent)% (\(ByteCountFormatter.string(fromByteCount: totalBytesWritten, countStyle: .file)) / \(ByteCountFormatter.string(fromByteCount: totalBytesExpectedToWrite, countStyle: .file)))")
            }
        }
    }
    
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        defer { session.finishTasksAndInvalidate() }
        if let resp = downloadTask.response as? HTTPURLResponse {
            debugLog("[DownloadAppOperation] downloadFile: completed with status \(resp.statusCode) at \(location.path)")
            if resp.statusCode == 403 {
                finish(with: .failure(URLError(.noPermissionsToReadFile)))
                return
            }
            if resp.statusCode == 404 {
                let error = CocoaError(.fileNoSuchFile, userInfo: [NSURLErrorKey: downloadTask.originalRequest?.url ?? location])
                finish(with: .failure(error))
                return
            }
            // una página de error no es un paquete dañado
            guard (200 ..< 300).contains(resp.statusCode) else {
                let reason = "\(downloadTask.originalRequest?.url?.host ?? "") \(resp.statusCode) \(HTTPURLResponse.localizedString(forStatusCode: resp.statusCode))"
                finish(with: .failure(URLError(.badServerResponse, userInfo: [NSLocalizedFailureReasonErrorKey: reason])))
                return
            }
        }
        do {
            try FileManager.default.moveItem(at: location, to: self.destination)
            finish(with: .success(()))
        } catch {
            finish(with: .failure(error))
        }
    }
    
    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error = error {
            session.invalidateAndCancel()
            finish(with: .failure(error))
        }
    }
    
    private func finish(with result: Result<Void, Error>) {
        lock.lock()
        defer { lock.unlock() }
        guard !hasResumed else { return }
        hasResumed = true
        continuation?(result)
        continuation = nil
    }
}
