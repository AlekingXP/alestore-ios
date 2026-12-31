//
//  BackupEngine.swift
//  SideBackup
//
//  Created by Magesh K on 2/7/26.
//  Copyright © 2026 SideStore. All rights reserved.
//

import Foundation

extension ErrorUserInfoKey {
    static let sourceFile: String = "alt_sourceFile"
    static let sourceFileLine: String = "alt_sourceFileLine"
}

extension Error {
    var sourceDescription: String? {
        guard let sourceFile = (self as NSError).userInfo[ErrorUserInfoKey.sourceFile] as? String,
              let sourceFileLine = (self as NSError).userInfo[ErrorUserInfoKey.sourceFileLine] else {
            return nil
        }
        return "(\((sourceFile as NSString).lastPathComponent), Line \(sourceFileLine))"
    }
}

struct BackupErrorLocalizer {
    static func description(for context: BackupError.Context) -> String {
        switch context {
        case .createBackup:
            return NSLocalizedString("Unable to create backup directory.", comment: "")
        case .createGroupBackup:
            return NSLocalizedString("Unable to create app group backup directory.", comment: "")
        case .accessBackup:
            return NSLocalizedString("Unable to access backup.", comment: "")
        case .readGroupBackup:
            return NSLocalizedString("Unable to read app group backup.", comment: "")
        }
    }
    
    static func failureReason(for code: BackupError.Code) -> String {
        switch code {
        case .invalidBundleID:
            return NSLocalizedString("The bundle identifier is invalid.", comment: "")
        case .backupNotFound:
            return NSLocalizedString("No se encontró el respaldo de esta app donde lo guarda AleStore.", comment: "")
        case .appGroupNotFound(let appGroup):
            if let appGroup = appGroup {
                return String(format: NSLocalizedString("The app group “%@” could not be found.", comment: ""), appGroup)
            } else {
                return NSLocalizedString("The AltStore app group could not be found.", comment: "")
            }
        case .randomError:
            return NSLocalizedString("A random error occurred.", comment: "")
        }
    }
}

struct BackupError: ALTLocalizedError {
    enum Code: ALTErrorEnum, RawRepresentable {
        case invalidBundleID
        case appGroupNotFound(String?)
        case randomError // Used for debugging.
        case backupNotFound
        
        var errorFailureReason: String {
            return BackupErrorLocalizer.failureReason(for: self)
        }
        
        static let errorDomain: String = "com.sidestore.BackupError"
        
        var rawValue: Int {
            switch self {
            case .invalidBundleID: return 0
            case .appGroupNotFound: return 1
            case .randomError: return 2
            case .backupNotFound: return 3
            }
        }
        
        init?(rawValue: Int) {
            switch rawValue {
            case 0: self = .invalidBundleID
            case 1: self = .appGroupNotFound(nil)
            case 2: self = .randomError
            case 3: self = .backupNotFound
            default: return nil
            }
        }
    }
    
    enum Context {
        case createBackup
        case createGroupBackup
        case accessBackup
        case readGroupBackup
    }
    
    let code: Code
    let sourceFile: String
    let sourceFileLine: Int
    var failure: String?

    var errorTitle: String?
    var errorFailure: String?

    var failureReason: String? {
        return BackupErrorLocalizer.failureReason(for: self.code)
    }
    
    var errorUserInfo: [String : Any] {
        let userInfo: [String: Any?] = [
            NSLocalizedDescriptionKey: self.errorDescription,
            NSLocalizedFailureReasonErrorKey: self.failureReason,
            NSLocalizedFailureErrorKey: self.failure,
            ErrorUserInfoKey.sourceFile: self.sourceFile,
            ErrorUserInfoKey.sourceFileLine: self.sourceFileLine
        ]
        return userInfo.compactMapValues { $0 }
    }
    
    var description: String {
        return "\(errorTitle ?? "Unknown Error"): \(failureReason ?? "No reason available")"
    }

    init(_ code: Code, context: Context, file: String = #file, line: Int = #line) {
        self.code = code
        self.failure = BackupErrorLocalizer.description(for: context)
        self.sourceFile = file
        self.sourceFileLine = line
        self.errorTitle = NSLocalizedString("Backup Error", comment: "")
        self.errorFailure = self.failure
    }
}

/// Pone en marcha `Respaldo` con lo que sabe este ayudante: a qué app sustituye, qué grupos lleva en su firma y dónde guarda AleStore los respaldos.
final class BackupEngine: NSObject, Sendable {
    static let shared = BackupEngine()
    private let operationQueue: OperationQueue = {
        let queue = OperationQueue()
        queue.name = "SideBackup-BackupQueue"
        return queue
    }()
    
    private struct Lugares: Sendable {
        let app: String
        let respaldos: URL
        let propias: [(ruta: String, carpeta: URL)]
        let taller: URL
        /// Los de la app. El de AleStore solo está para dejar aquí el respaldo.
        let grupos: [String]
    }
    
    private override init() {
        super.init()
    }
    
    /// Dónde guarda AleStore los respaldos, si este ayudante lleva su grupo en la firma.
    static func carpetaDeRespaldos(context: BackupError.Context = .accessBackup) throws -> URL {
        guard
            let altstoreAppGroup = Bundle.main.altstoreAppGroup,
            let sharedDirectoryURL = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: altstoreAppGroup)
        else {
            throw BackupError(.appGroupNotFound(nil), context: context)
        }
        return sharedDirectoryURL.appendingPathComponent("Backups")
    }
    
    private func lugares(context: BackupError.Context) throws -> Lugares {
        guard let bundleIdentifier = Bundle.main.bundleIdentifier else {
            throw BackupError(.invalidBundleID, context: context)
        }
        let respaldos = try Self.carpetaDeRespaldos(context: context)
        let documentsDirectory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let libraryDirectory = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
        let propias = [documentsDirectory, libraryDirectory].map { (ruta: GruposDeRespaldo.deLaApp + "/" + $0.lastPathComponent, carpeta: $0) }
        return Lugares(app: bundleIdentifier, respaldos: respaldos, propias: propias, taller: libraryDirectory.appendingPathComponent(Respaldo.carpetaDeTrabajo),
                       grupos: Bundle.main.appGroups.filter { $0 != Bundle.main.altstoreAppGroup })
    }
    
    private func carpeta(delGrupo grupo: String, context: BackupError.Context) throws -> URL {
        guard let carpeta = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: grupo) else {
            throw BackupError(.appGroupNotFound(grupo), context: context)
        }
        return carpeta
    }
    
    /// Con `skipNonCopyable`, la persona acepta guardar uno al que le falte algo si no hay otro mejor. Consta en su manifiesto que no está entero.
    @discardableResult
    func performBackup(skipNonCopyable: Bool = false, progressHandler: Respaldo.Avance? = nil) async throws -> [Respaldo.Omitido] {
        let logger = try ConsoleLog.getConsoleLog()
        let x = try self.lugares(context: .createBackup)
        let raices = try x.propias + x.grupos.map { (ruta: $0, carpeta: try self.carpeta(delGrupo: $0, context: .createGroupBackup)) }
        
        return try await self.coordinar(.writingIntent(with: Respaldo.lugar(x.respaldos, x.app), options: [.forReplacing])) {
            // si una restauración se cortó, lo que hay ahora está a medias: primero vuelve a estar como antes de ella
            Respaldo.deshacer(x.taller, Dictionary(raices.map { ($0.ruta, $0.carpeta) }) { a, _ in a })
            let m = try Respaldo.respaldar(app: x.app, raices: raices, en: x.respaldos, tolera: skipNonCopyable, avance: progressHandler)
            debugLog(logger, "[SideBackup] Respaldo hecho y comprobado: \(m.fichas.count) elementos, \(m.bytes) bytes, \(m.omitidos.count) omitidos.")
            self.apuntar(m.omitidos, logger)
            return m.omitidos
        }
    }
    
    @discardableResult
    func restoreBackup(skipNonCopyable: Bool = false, progressHandler: Respaldo.Avance? = nil) async throws -> [Respaldo.Omitido] {
        let logger = try ConsoleLog.getConsoleLog()
        let x = try self.lugares(context: .accessBackup)
        
        return try await self.coordinar(.readingIntent(with: Respaldo.lugar(x.respaldos, x.app), options: [])) {
            Respaldo.recuperar(x.respaldos, app: x.app)
            // decir que se restauró sin haber encontrado nada hacía que AleStore borrara el respaldo
            guard let carpetas = try? FileManager.default.contentsOfDirectory(atPath: Respaldo.lugar(x.respaldos, x.app).path) else { throw Respaldo.Falla(motivo: .noHay) }
            let grupos = try GruposDeRespaldo.reparto(x.grupos, carpetas).sorted { $0.key < $1.key }.map { (ruta: $0.value, carpeta: try self.carpeta(delGrupo: $0.key, context: .readGroupBackup)) }
            let (m, omitidos) = try Respaldo.restaurar(app: x.app, de: x.respaldos, a: x.propias + grupos, taller: x.taller, tolera: skipNonCopyable, avance: progressHandler)
            debugLog(logger, "[SideBackup] Restauración hecha y comprobada: \(m.fichas.count) elementos, \(m.bytes) bytes, \(omitidos.count) omitidos.")
            self.apuntar(omitidos, logger)
            return omitidos
        }
    }
    
    /// Uno por uno, y con su porqué: es lo que no está en el respaldo o no volvió a la app.
    private func apuntar(_ omitidos: [Respaldo.Omitido], _ logger: ConsoleLog) {
        for o in omitidos { debugLog(logger, "[SideBackup] \(o.necesario ? "FALTA" : "Sin copiar, no hace falta"): \(o.ruta). \(o.porque)") }
    }
    
    private func coordinar<T: Sendable>(_ intent: NSFileAccessIntent, _ hacer: @escaping @Sendable () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<T, Error>) in
            NSFileCoordinator(filePresenter: nil).coordinate(with: [intent], queue: self.operationQueue) { error in
                continuation.resume(with: Result { if let error { throw error } else { return try hacer() } })
            }
        }
    }
}
