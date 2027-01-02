//
//  BackupRestoreAppOperation.swift
//  AltStore
//
//  Created by Riley Testut on 5/12/20.
//  Copyright © 2020 Riley Testut. All rights reserved.
//

@preconcurrency import UIKit
import Foundation
import SideSign

extension PerformBackupRestoreOperation {
    enum Action: String {
        case backup
        case restore
    }
    
    /// Cuánto se espera sin noticias del ayudante, con AleStore delante, antes de volver a abrirlo, y cuántas veces se intenta.
    struct Patience: Sendable {
        var silence: TimeInterval = 12
        var step: TimeInterval = 0.5
        var attempts = 3
        nonisolated(unsafe) static var current = Patience()
    }
    
    /// Lo que llega de fuera mientras se espera: el enlace con que vuelve el ayudante, y cuándo volvió la persona a AleStore.
    private final class Inbox: @unchecked Sendable {
        private let lock = NSLock()
        private var answer: Result<Void, Error>?
        private var returned = Date.distantPast
        
        func deliver(_ x: Result<Void, Error>) { self.lock.withLock { self.answer = x } }
        func comeBack() { self.lock.withLock { self.returned = Date() } }
        var link: Result<Void, Error>? { self.lock.withLock { self.answer } }
        var lastReturn: Date { self.lock.withLock { self.returned } }
    }
}

/// Le pide al ayudante que guarde o devuelva los datos de la app, y espera a que lo deje dicho. El resultado se lee de la carpeta compartida: el enlace con que
/// vuelve puede perderse, y en él no caben los nombres de los archivos.
final class PerformBackupRestoreOperation: BasePipelineOperation<InstallAppOperationContext, URL>, @unchecked Sendable {
    let action: Action
    
    init(action: Action, context: InstallAppOperationContext) throws {
        self.action = action
        try super.init(context: context)
    }
    
    override func execute(parentProgress: Progress?) async throws -> URL {
        let startTime = CFAbsoluteTimeGetCurrent()
        self.debugLog("[BackupRestoreAppOperation] execute() started. Action: \(action.rawValue)")
        defer {
            let elapsed = CFAbsoluteTimeGetCurrent() - startTime
            self.debugLog("[BackupRestoreAppOperation] execute() took: \(String(format: "%.3fs", elapsed))")
        }
        try await super.executePreconditionCheck(parentProgress: parentProgress)
        guard let installedApp = context.installedApp else {
            self.debugLog("[BackupRestoreAppOperation] Error: context.installedApp is nil")
            throw OperationError.invalidParameters("BackupRestoreAppOperation.execute: context.installedApp is nil")
        }
        
        guard let dbContext = installedApp.managedObjectContext else {
            throw OperationError.invalidParameters("BackupRestoreAppOperation: installedApp.managedObjectContext is nil")
        }
        let (app, fileURL, name, openAppURL, others) = dbContext.performAndWait {
            (installedApp.resignedBundleIdentifier, installedApp.fileURL, installedApp.name, installedApp.openAppURL,
             InstalledApp.all(in: dbContext).filter { $0 != installedApp && ($0.isActive || $0.isOnDevice) }.map { (id: $0.resignedBundleIdentifier, name: $0.name) })
        }
        guard let backups = FileManager.default.appBackupsDirectory else {
            throw Firma.NoSePudo(codigo: "GROUP-017", detalle: Bundle.main.altstoreAppGroup ?? Bundle.baseAltStoreAppGroupID)
        }
        
        // al activar una app sin respaldo no hay nada que devolver: entra sin datos
        if self.action == .restore, !Respaldo.hay(backups, app: app) {
            self.debugLog("[BackupRestoreAppOperation] No hay respaldo de \(app).")
            return fileURL
        }
        defer { Task.detached { await AppDelegate.dumpSideBackupLogsIfNeeded() } }
        
        // en la carpeta de un grupo que también lleva otra app puesta hay cosas de las dos. El ayudante no puede saber cuáles son
        let shared = self.action == .restore ? self.sharedGroups(with: others) : [:]
        var accepted: Set<Acceptance> = []
        var (request, result) = try await self.ask(backups, app: app, name: name, openAppURL: openAppURL, accepted: accepted, shared: shared.keys.sorted())
        // Falta algo, pero se puede seguir sin ello: lo decide la persona, con los nombres delante. Al desactivar no: después se quita la app.
        while result.codigo != nil, result.conTolera || result.deOtra != nil, !self.isDeactivating {
            if let folders = result.deOtra {
                let names = Set(folders.flatMap { x in shared.filter { GruposDeRespaldo.sinEquipo($0.key) == GruposDeRespaldo.sinEquipo(x.grupo) }.flatMap(\.value) }).sorted()
                // uno traído de un ZIP y sin su lista lleva las fechas del día en que se trajo: no se dicen
                let isDated = (try? Respaldo.manifiesto(de: Respaldo.lugar(backups, app))) != nil || (try? FileManager.default.origenDelRespaldo(app)) != .deFuera
                let dates = [folders.compactMap(\.hoy).max(), isDated ? folders.compactMap(\.respaldo).max() : nil].map { $0.map { Date(timeIntervalSince1970: TimeInterval($0)) } }
                guard accepted.insert(.sharedAsToday).inserted, await self.context.handler.backupHandler.keepSharedFolders(appName: name, sharedWith: names, today: dates[0], backup: dates[1]) else { break }
                (request, result) = try await self.ask(backups, app: app, name: name, openAppURL: openAppURL, accepted: accepted, shared: shared.keys.sorted())
                continue
            }
            // al respaldar, lo que no volvió es de una restauración cortada de hace tiempo: no faltan archivos, hay que decir con cuál de los dos se queda. Son dos
            // preguntas: decir que sí a una no es decir que sí a la otra
            let (handler, isOldRestore) = (self.context.handler.backupHandler, self.action == .backup && result.codigo == Respaldo.Falla(motivo: .noVolvio).codigo)
            guard accepted.insert(isOldRestore ? .asItIsToday : .missingFiles).inserted else { break }
            guard isOldRestore ? await handler.saveAsItIsToday(appName: name, doubt: .unfinishedRestore(backupIsStillThere: Respaldo.hay(backups, app: app))) : await handler.continueWithoutFiles(Firma.lista(result.omitidos), appName: name, isRestoring: self.action == .restore) else { break }
            (request, result) = try await self.ask(backups, app: app, name: name, openAppURL: openAppURL, accepted: accepted, shared: shared.keys.sorted())
        }
        AppsApuntadas.yaContesto(app)
        if let codigo = result.codigo { throw Firma.NoSePudo(codigo: codigo, detalle: result.mensaje ?? "") }
        
        switch self.action {
        case .backup:
            // que el ayudante diga que sí no basta: el paso siguiente puede ser quitar la app
            let suyos = (self.context.resignedAppBundle?.entitlements[.appGroups] as? [String] ?? []).filter { $0 != Bundle.main.altstoreAppGroup }
            do {
                let confirmed = try Respaldo.confirmar(backups, app: app, pedido: request, grupos: suyos)
                self.context.respaldoConfirmado = confirmed
                Respaldo.apuntarSello(confirmed, en: Respaldo.lugar(backups, app))
            } catch let falla as Respaldo.Falla {
                throw Firma.NoSePudo(codigo: falla.codigo, detalle: falla.explicacion)
            }
            self.context.anotarFaltas(result.omitidos)
            Respaldo.quitarMarca(backups, app: app)
        case .restore:
            // la marca de «sin devolver» sigue hasta que la app de verdad esté puesta: si el iPhone la rechaza ahora, se quita el ayudante y los datos se van con él
            self.context.vuelta = result
        }
        self.setProgress(100)
        self.debugLog("[BackupRestoreAppOperation] execute() completed successfully.")
        return fileURL
    }
    
    private var isDeactivating: Bool { if case .deactivate? = self.context.operacion { return true } else { return false } }
    
    /// Los grupos de esta app que también llevan en su firma otras que están puestas, con los nombres de esas.
    private func sharedGroups(with others: [(id: String, name: String)]) -> [String: [String]] {
        let ours = Set(self.context.resignedAppBundle?.entitlements[.appGroups] as? [String] ?? []).subtracting([Bundle.main.altstoreAppGroup].compactMap { $0 })
        return others.reduce(into: [:]) { found, other in
            for group in self.context.gruposInstalados(app: other.id) where ours.contains(group) { found[group, default: []].append(other.name) }
        }
    }
    
    /// Lo que la persona ya aceptó, con el nombre que lleva en el enlace.
    private enum Acceptance: String, CaseIterable { case missingFiles = "tolera", asItIsToday = "hoy", sharedAsToday = "grupos" }
    
    private func constructURL(request: String, name: String, openAppURL: URL, accepted: Set<Acceptance>, shared: [String]) throws -> URL {
        var returnURLComponents = URLComponents(string: Bundle.Info.urlScheme + "://")
        returnURLComponents?.host = "appBackupResponse"
        // con su número: cualquier app puede abrir un enlace de AleStore, y una respuesta inventada cortaría el respaldo
        returnURLComponents?.queryItems = [URLQueryItem(name: "targetBundleID", value: Bundle.Info.activeBundleIdentifier), URLQueryItem(name: "pedido", value: request)]
        guard let returnURL = returnURLComponents?.url else { throw OperationError.openAppFailed(name: name) }

        var queryItems = [URLQueryItem(name: "returnURL", value: returnURL.absoluteString), URLQueryItem(name: "pedido", value: request)]
        if OperationsLoggingControl.isLoggingEnabled(for: Self.self) {
            queryItems.append(URLQueryItem(name: "verbose", value: "true"))
        }
        queryItems += Acceptance.allCases.filter(accepted.contains).map { URLQueryItem(name: $0.rawValue, value: "1") }
        if !shared.isEmpty { queryItems.append(URLQueryItem(name: "compartidos", value: shared.joined(separator: ","))) }
        if self.action == .restore, !self.context.estabaPuesta { queryItems.append(URLQueryItem(name: "vacia", value: "1")) }
        if case .restore? = self.context.operacion { queryItems.append(URLQueryItem(name: "elegido", value: "1")) }

        var openURLComponents = URLComponents()
        openURLComponents.scheme = openAppURL.scheme
        openURLComponents.host = self.action.rawValue
        openURLComponents.queryItems = queryItems
        
        guard let openURL = openURLComponents.url else { throw OperationError.openAppFailed(name: name) }
        return openURL
    }

    @MainActor
    private func openApp(url: URL) async -> Bool {
        self.debugLog("[BackupRestoreAppOperation] openApp() called with URL: \(url.absoluteString)")
        return await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            UIApplication.shared.open(url, options: [:]) { success in
                self.debugLog("[BackupRestoreAppOperation] openApp() completion handler success: \(success)")
                continuation.resume(returning: success)
            }
        }
    }
    
    /// Abre al ayudante y espera su respuesta. Mientras diga que sigue, se espera lo que haga falta; si se calla con AleStore delante, se le vuelve a abrir con el
    /// mismo número: si seguía, no empieza de nuevo, y si lo cerraron a mitad, primero deshace lo que dejó.
    private func ask(_ backups: URL, app: String, name: String, openAppURL: URL, accepted: Set<Acceptance>, shared: [String]) async throws -> (request: String, result: Respaldo.Resultado) {
        let (request, patience, inbox) = (UUID().uuidString, Patience.current, Inbox())
        if self.action == .backup { Respaldo.apuntarPedido(request, de: app) }
        let url = try self.constructURL(request: request, name: name, openAppURL: openAppURL, accepted: accepted, shared: shared)
        let observers = [
            NotificationCenter.default.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: nil) { _ in inbox.comeBack() },
            NotificationCenter.default.addObserver(forName: AppDelegate.appBackupDidFinish, object: nil, queue: nil) { notification in
                guard notification.userInfo?[AppDelegate.appBackupRequestKey] as? String == request else { return }
                inbox.deliver(notification.userInfo?[AppDelegate.appBackupResultKey] as? Result<Void, Error> ?? .failure(OperationError.unknownResult))
            }
        ]
        defer { observers.forEach(NotificationCenter.default.removeObserver) }
        
        // recién instalado, el sistema tarda un momento en saber que existe
        var opened = 0
        for attempt in 1 ... patience.attempts where opened == 0 {
            await self.pause(patience.step * Double(attempt))
            if await self.openApp(url: url) { opened = 1 }
        }
        guard opened > 0 else { throw OperationError.openAppFailed(name: name) }
        
        var lastSign = Date()
        while true {
            await self.pause(patience.step)
            // primero el enlace: el ayudante lo manda después de escribir cómo terminó, así que si ya llegó, lo que se lee ahora es lo último
            let link = inbox.link
            let result = Respaldo.resultado(backups, app: app).flatMap { $0.pedido == request ? $0 : nil }
            if let result {
                if result.terminado { return (request, result) }
                if result.total > 0 { self.setProgress(Int64(Double(result.hechos) / Double(result.total) * 95)) }
                if result.sigueVivo { lastSign = Date(); continue }
            } else if let link {
                // volvió por el enlace sin dejar nada escrito: no alcanza la carpeta de AleStore
                switch link {
                case .success: throw Firma.NoSePudo(codigo: "GROUP-010", detalle: "El ayudante no dejó nada donde AleStore lo ve.")
                case .failure(let error): throw self.explain(error)
                }
            }
            
            // en segundo plano el silencio no dice nada: iOS puede tener parada a cualquiera de las dos
            guard await self.context.handler.installAppHandler.isAppInForeground(), Date().timeIntervalSince(max(lastSign, inbox.lastReturn)) > patience.silence else { continue }
            guard opened < patience.attempts else {
                // si murió devolviendo los datos, solo él puede dejarlos enteros
                self.context.restauracionAMedias = self.action == .restore && result != nil
                throw Firma.NoSePudo(codigo: self.action == .backup ? "BACKUP-004" : "BACKUP-005", detalle: "El ayudante dejó de contestar.")
            }
            self.debugLog("[BackupRestoreAppOperation] El ayudante no contesta. Se abre otra vez.")
            if await self.openApp(url: url) { opened += 1 }
            lastSign = Date()
        }
    }
    
    /// Sin mirar si cancelaron: con el ayudante puesto hay que esperar a que acabe.
    private func pause(_ seconds: TimeInterval) async {
        await withCheckedContinuation { continuation in DispatchQueue.global().asyncAfter(deadline: .now() + seconds) { continuation.resume() } }
    }
    
    /// El ayudante manda por el enlace el dominio, el número y el texto de su error.
    private func explain(_ error: Error) -> Error {
        let e = error as NSError
        if e.domain == "com.sidestore.BackupError", e.code == 1 { return Firma.NoSePudo(codigo: "GROUP-017", detalle: e.localizedDescription) }
        if e.domain == Respaldo.Falla.errorDomain, let motivo = Respaldo.Falla.Motivo(rawValue: e.code) { return Firma.NoSePudo(codigo: Respaldo.Falla(motivo: motivo).codigo, detalle: "") }
        return Firma.NoSePudo(codigo: self.action == .backup ? "BACKUP-004" : "BACKUP-005", detalle: e.localizedDescription)
    }
}
