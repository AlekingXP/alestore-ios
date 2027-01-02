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
    
    /// Lo que pide AleStore en su enlace.
    struct Orden: Sendable, Equatable {
        /// Guardar los datos, o devolverlos.
        var guarda: Bool
        /// El número con que AleStore reconoce la respuesta.
        var pedido: String
        /// La persona ya vio qué falta y dijo que siguiera sin ello.
        var tolera = false
        /// La persona dijo que se guarde como está hoy, con una restauración vieja sin terminar.
        var comoHoy = false
        /// Los grupos de la app que también lleva otra app puesta: el ayudante no puede saberlo.
        var deOtras: Set<String> = []
        /// La app no estaba puesta.
        var noEstaba = false
        /// La persona eligió volver a ese día, no solo activar la app.
        var aEseDia = false
        /// La persona dijo que lo que comparte con otra app se quede como está hoy.
        var gruposComoHoy = false
        
        init?(_ enlace: URLComponents) {
            guard let que = enlace.host?.lowercased(), ["backup", "restore"].contains(que) else { return nil }
            let dice = { (n: String) in enlace.queryItems?.first { $0.name == n }?.value }
            (self.guarda, self.pedido, self.tolera, self.comoHoy) = (que == "backup", dice("pedido") ?? "", dice("tolera") == "1", dice("hoy") == "1")
            (self.deOtras, self.noEstaba, self.gruposComoHoy) = (Set((dice("compartidos") ?? "").split(separator: ",").map(String.init)), dice("vacia") == "1", dice("grupos") == "1")
            self.aEseDia = dice("elegido") == "1"
        }
    }
    
    /// Lo que se le cuenta a AleStore al terminar.
    struct Hecho: Sendable {
        var omitidos: [Respaldo.Omitido]
        /// Al restaurar: si volvió todo, y las carpetas del respaldo que la app no tiene dónde recibir.
        var entera: Bool?
        var sinSitio: [String] = []
    }
    
    /// Lo que se le pide al disco. Las pruebas ponen uno con archivos que no se dejan leer.
    nonisolated(unsafe) static var disco = Respaldo.Disco.deVerdad
    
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
    
    /// Los grupos de la app. El de AleStore solo está para dejar aquí el respaldo.
    private var grupos: [String] { Bundle.main.appGroups.filter { $0 != Bundle.main.altstoreAppGroup } }
    
    /// Sin las carpetas de los grupos: cuál le toca a cada uno depende de si se guarda o se restaura.
    private func encargo(_ orden: Orden, context: BackupError.Context) throws -> Respaldo.Encargo {
        guard let bundleIdentifier = Bundle.main.bundleIdentifier else {
            throw BackupError(.invalidBundleID, context: context)
        }
        let documentsDirectory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let libraryDirectory = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
        return Respaldo.Encargo(app: bundleIdentifier, raices: [documentsDirectory, libraryDirectory].map { (ruta: GruposDeRespaldo.deLaApp + "/" + $0.lastPathComponent, carpeta: $0) },
                                respaldos: try Self.carpetaDeRespaldos(context: context), taller: libraryDirectory.appendingPathComponent(Respaldo.carpetaDeTrabajo), pedido: orden.pedido, tolera: orden.tolera, comoHoy: orden.comoHoy, noEstaba: orden.noEstaba, aEseDia: orden.aEseDia, gruposComoHoy: orden.gruposComoHoy, disco: Self.disco)
    }
    
    private func carpeta(delGrupo grupo: String, context: BackupError.Context) throws -> URL {
        guard let carpeta = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: grupo) else {
            throw BackupError(.appGroupNotFound(grupo), context: context)
        }
        return carpeta
    }
    
    /// Hace lo que pide AleStore y deja dicho cómo va y cómo terminó donde ella lo ve: el enlace con que se vuelve se puede perder, y en él no caben los
    /// nombres de los archivos.
    @discardableResult
    func atender(_ orden: Orden, avance: Respaldo.Avance? = nil) async throws -> Hecho {
        guard let app = Bundle.main.bundleIdentifier else { throw BackupError(.invalidBundleID, context: .accessBackup) }
        // sin el grupo de AleStore no hay dónde guardar ni dónde decirlo: solo queda el enlace
        let latido = Respaldo.Latido(pedido: orden.pedido, try Self.carpetaDeRespaldos(), app: app)
        do {
            let suyo: Respaldo.Avance = { latido.avanza($0, $1); avance?($0, $1) }
            let hecho = orden.guarda ? try await self.performBackup(orden, progressHandler: suyo) : try await self.restoreBackup(orden, progressHandler: suyo)
            latido.termina(omitidos: hecho.omitidos, entera: hecho.entera, sinSitio: hecho.sinSitio)
            return hecho
        } catch {
            let falla = error as? Respaldo.Falla
            // que iOS no abra la carpeta de un grupo no es un fallo de la copia: es de la firma de este ayudante
            var sinCarpeta = false
            if case .appGroupNotFound? = (error as? BackupError)?.code { sinCarpeta = true }
            latido.termina(codigo: falla?.codigo ?? (sinCarpeta ? "GROUP-017" : orden.guarda ? "BACKUP-004" : "BACKUP-005"), mensaje: falla?.explicacion ?? error.localizedDescription, omitidos: falla?.omitidos ?? [], conTolera: falla?.conTolera ?? false, deOtra: falla?.deOtra)
            throw error
        }
    }
    
    private func performBackup(_ orden: Orden, progressHandler: Respaldo.Avance?) async throws -> Hecho {
        let logger = try ConsoleLog.getConsoleLog()
        var x = try self.encargo(orden, context: .createBackup)
        x.raices += try self.grupos.map { (ruta: $0, carpeta: try self.carpeta(delGrupo: $0, context: .createGroupBackup)) }
        
        return try await self.coordinar(.writingIntent(with: Respaldo.lugar(x.respaldos, x.app), options: [.forReplacing])) { [x] in
            let m = try Respaldo.respaldar(x, avance: progressHandler)
            debugLog(logger, "[SideBackup] Respaldo hecho y comprobado: \(m.fichas.count) elementos, \(m.bytes) bytes, \(m.omitidos.count) omitidos.")
            self.apuntar(m.omitidos, logger)
            return Hecho(omitidos: m.omitidos)
        }
    }
    
    private func restoreBackup(_ orden: Orden, progressHandler: Respaldo.Avance?) async throws -> Hecho {
        let logger = try ConsoleLog.getConsoleLog()
        let (x, grupos) = (try self.encargo(orden, context: .accessBackup), self.grupos)
        
        return try await self.coordinar(.readingIntent(with: Respaldo.lugar(x.respaldos, x.app), options: [])) {
            var x = x
            Respaldo.recuperar(x.respaldos, app: x.app)
            // decir que se restauró sin haber encontrado nada hacía que AleStore borrara el respaldo
            guard let carpetas = try? FileManager.default.contentsOfDirectory(atPath: Respaldo.lugar(x.respaldos, x.app).path) else { throw Respaldo.Falla(motivo: .noHay) }
            let reparto = GruposDeRespaldo.reparto(grupos, carpetas).sorted { $0.key < $1.key }
            x.raices += try reparto.map { (ruta: $0.value, carpeta: try self.carpeta(delGrupo: $0.key, context: .readGroupBackup)) }
            x.deOtras = Set(reparto.filter { orden.deOtras.contains($0.key) }.map(\.value))
            let v = try Respaldo.restaurar(x, avance: progressHandler)
            debugLog(logger, "[SideBackup] Restauración hecha y comprobada: \(v.manifiesto.fichas.count) elementos, \(v.manifiesto.bytes) bytes, \(v.omitidos.count) omitidos, \(v.sinSitio.count) carpetas sin sitio.")
            self.apuntar(v.omitidos, logger)
            return Hecho(omitidos: v.omitidos, entera: v.entera, sinSitio: v.sinSitio)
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
