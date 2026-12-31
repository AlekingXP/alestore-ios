//
//  SideBackupApp.swift
//  SideBackup
//
//  Created by Magesh K on 2/7/26.
//  Copyright © 2026 SideStore. All rights reserved.
//

import SwiftUI
import Combine

extension Bundle {
    var appName: String? {
        let appName =
            Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ??
            Bundle.main.object(forInfoDictionaryKey: kCFBundleNameKey as String) as? String
        return appName
    }
}

class AppDelegate: NSObject, UIApplicationDelegate {
    fileprivate static let startNotification = Notification.Name("io.sidestore.StartBackup")
    fileprivate static let operationDidFinishNotification = Notification.Name("io.sidestore.BackupOperationFinished")

    fileprivate static let orderKey = "order"
    fileprivate static let operationResultKey = "result"

    /// Lo que AleStore pidió y todavía no tiene respuesta. Detrás, lo que pidió mientras tanto.
    private var pedido: (orden: BackupEngine.Orden, vuelta: URL)?
    private var siguiente: (orden: BackupEngine.Orden, vuelta: URL)?

    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        NotificationCenter.default.addObserver(self, selector: #selector(AppDelegate.operationDidFinish(_:)), name: AppDelegate.operationDidFinishNotification, object: nil)
        return true
    }
    
    func application(_ app: UIApplication, open url: URL, options: [UIApplication.OpenURLOptionsKey : Any] = [:]) -> Bool {
        return self.open(url)
    }
    
    func open(_ url: URL) -> Bool {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false), let orden = BackupEngine.Orden(components) else { return false }

        if let verboseValue = components.queryItems?.first(where: { $0.name == "verbose" })?.value {
            let isVerbose = (verboseValue.lowercased() == "true" || verboseValue == "1")
            ConsoleLog.setVerbose(isVerbose)
        }
        
        guard let returnString = components.queryItems?.first(where: { $0.name == "returnURL" })?.value, let returnURL = URL(string: returnString) else { return false }
        if let ya = self.pedido {
            // AleStore repite el enlace si cree que no llegó: con el mismo número no se empieza de nuevo. Otro número es otra operación, y espera su turno
            if ya.orden != orden { self.siguiente = (orden, returnURL) }
            return true
        }
        self.empezar(orden, returnURL)
        return true
    }

    private func empezar(_ orden: BackupEngine.Orden, _ vuelta: URL) {
        self.pedido = (orden, vuelta)
        NotificationCenter.default.post(name: AppDelegate.startNotification, object: nil, userInfo: [AppDelegate.orderKey: orden])
    }

    @objc func operationDidFinish(_ notification: Notification) {
        guard
            let pedido = self.pedido,
            let result = notification.userInfo?[AppDelegate.operationResultKey] as? Result<BackupEngine.Hecho, Error>
        else {
            return
        }
        self.pedido = nil
        if let otro = self.siguiente {
            self.siguiente = nil
            self.empezar(otro.orden, otro.vuelta)
            return
        }

        guard var components = URLComponents(url: pedido.vuelta, resolvingAgainstBaseURL: false) else {
            return      // This is ASSERTION Failure, ie RETURN URL needs to be valid. So ignoring (eating up) response is not the solution
        }
        
        switch result {
        case .success:
            components.path = "/success"
            
        case .failure(let error as NSError):
            components.path = "/failure"
            // sin quitar lo que ya trae el enlace: ahí va a qué AleStore hay que volver
            components.queryItems = (components.queryItems ?? []) + ["errorDomain": error.domain,
                                                                     "errorCode": String(error.code),
                                                                     "errorDescription": error.localizedDescription].map { URLQueryItem(name: $0, value: $1) }
        }
        
        guard let responseURL = components.url else { return }
        
        guard let scheme = responseURL.scheme, scheme.hasPrefix("alestore") else {
            if let logger = try? ConsoleLog.getConsoleLog() {
                debugLog(logger, "[SideBackup]: Error: responseURL scheme '\(responseURL.scheme ?? "nil")' does not start with 'sidestore'. Aborting launch.")
            }
            return
        }
        
        guard let bundleID = Bundle.main.bundleIdentifier else {
            if let logger = try? ConsoleLog.getConsoleLog() {
                debugLog(logger, "[SideBackup]: Error: Bundle.main.bundleIdentifier is nil. Aborting launch.")
            }
            return
        }
        
        let queryItems = components.queryItems?.reduce(into: [String: String]()) { $0[$1.name] = $1.value } ?? [:]
        
        let targetSideStoreBundleID: String
        if let queryTargetBundleID = queryItems["targetBundleID"] {
            targetSideStoreBundleID = queryTargetBundleID
        } else if scheme.hasPrefix("alestore-") {
            targetSideStoreBundleID = String(scheme.dropFirst("alestore-".count))
        } else {
            targetSideStoreBundleID = bundleID.hasSuffix(".SideBackup") 
                    ? (bundleID as NSString).deletingPathExtension 
                    : bundleID
        }
        
        Task { @MainActor in
            let logger = try? ConsoleLog.getConsoleLog()
            if let logger = logger {
                debugLog(logger, "[SideBackup]: Attempting to open target SideStore app '\(targetSideStoreBundleID)' via LSApplicationWorkspace with return URL: \(responseURL.absoluteString)")
            }
            
            let success = await withCheckedContinuation { continuation in
                SideBackupAppLauncher.openApplication(withBundleIdentifier: targetSideStoreBundleID, url: responseURL) { success, error in
                    continuation.resume(returning: success)
                }
            }
            
            if let logger = logger {
                debugLog(logger, "[SideBackup]: LSApplicationWorkspace launch completed with success: \(success)")
            }
            
            if !success {
                if let logger = logger {
                    debugLog(logger, "[SideBackup]: LSApplicationWorkspace launch failed. Falling back to UIApplication.shared.open...")
                }
                let fallbackSuccess = await UIApplication.shared.open(responseURL, options: [:])
                if let logger = logger {
                    debugLog(logger, "[SideBackup]: Fallback UIApplication.shared.open success: \(fallbackSuccess)")
                }
            }
        }
    }
}

enum BackupOperation {
    case backup
    case restore
}

@MainActor
class AppState: ObservableObject {
    @Published var currentOperation: BackupOperation? = nil
    /// Por qué no se pudo, para quien esté mirando la pantalla.
    @Published var failure: Error? = nil
    @Published var progressFraction: Double = 0.0
    @Published var progressText: String = ""
    
    private var cancellables = Set<AnyCancellable>()
    private let byteFormatter: ByteCountFormatter = {
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useMB, .useGB, .useKB]
        formatter.countStyle = .file
        return formatter
    }()
    
    init() {
        if let error = ConsoleLog.bootCheckError {
            NSLog("[SideBackup] Boot Check ERROR: %@", error.localizedDescription)
            self.failure = error
        }
        NotificationCenter.default.publisher(for: AppDelegate.startNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] notification in
                guard let self = self, let orden = notification.userInfo?[AppDelegate.orderKey] as? BackupEngine.Orden else { return }
                Task {
                    await self.work(orden)
                }
            }
            .store(in: &cancellables)
    }
    
    private func updateProgress(copied: Int64, total: Int64) {
        if total > 0 {
            self.progressFraction = Double(copied) / Double(total)
            let copiedStr = self.byteFormatter.string(fromByteCount: copied)
            let totalStr = self.byteFormatter.string(fromByteCount: total)
            let percent = Int(self.progressFraction * 100)
            self.progressText = "\(copiedStr) / \(totalStr) (\(percent)%)"
        } else {
            self.progressFraction = 0.0
            self.progressText = NSLocalizedString("Processing…", comment: "")
        }
    }

    private func work(_ orden: BackupEngine.Orden) async {
        if let error = ConsoleLog.bootCheckError {
            self.process(.failure(error))
            return
        }
        self.failure = nil
        self.currentOperation = orden.guarda ? .backup : .restore
        self.progressFraction = 0.0
        self.progressText = NSLocalizedString("Calculating size…", comment: "")

        // con la pantalla bloqueada iOS para la copia y cierra los archivos protegidos
        UIApplication.shared.isIdleTimerDisabled = true
        let tiempo = UIApplication.shared.beginBackgroundTask(withName: "respaldo")
        defer {
            UIApplication.shared.isIdleTimerDisabled = false
            if tiempo != .invalid { UIApplication.shared.endBackgroundTask(tiempo) }
        }

        let avance: Respaldo.Avance = { [weak self] copied, total in
            Task { @MainActor in
                self?.updateProgress(copied: copied, total: total)
            }
        }
        do {
            self.process(.success(try await BackupEngine.shared.atender(orden, avance: avance)))
        } catch {
            self.process(.failure(error))
        }
    }

    private func process(_ result: Result<BackupEngine.Hecho, Error>) {
        self.currentOperation = nil
        if case .failure(let error) = result {
            self.failure = error
        }
        NotificationCenter.default.post(
            name: AppDelegate.operationDidFinishNotification,
            object: nil,
            userInfo: [AppDelegate.operationResultKey: result]
        )
    }
}

@main
struct SideBackupApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    
    var body: some Scene {
        WindowGroup {
            ContentView()
                .onOpenURL { url in
                    _ = appDelegate.open(url)
                }
        }
    }
}
