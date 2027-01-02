//
//  FileManager+Backups.swift
//  AltStore
//
//  Created by Magesh K on 8/13/26.
//  Copyright © 2026 SideStore. All rights reserved.
//

import CoreData
import Foundation
import SideSign

public extension InstalledApp {
    /// Los nombres que puede tener la carpeta de respaldo de las apps apuntadas. Se guarda con el identificador firmado: mirar solo el original daba por
    /// sobrantes los de todas, y el de una app desactivada es la única copia de sus datos.
    class func nombresDeRespaldos(in context: NSManagedObjectContext) -> Set<String> {
        return Set(InstalledApp.all(in: context).flatMap { [$0.resignedBundleIdentifier, $0.bundleIdentifier] })
    }
}

public extension FileManager {
    func backupDirectoryURL(for app: InstalledApp) -> URL? {
        return self.backupDirectoryURL(forBundleIdentifier: app.resignedBundleIdentifier)
    }

    /// Lo que hay guardado de apps que ya no están en la lista, con sus restos. No se cuenta lo de una que el ayudante tiene entre manos.
    func respaldosSueltos(apuntadas: Set<String>) -> [URL] {
        guard let respaldos = self.appBackupsDirectory else { return [] }
        return Respaldo.porApp(en: respaldos).filter { !apuntadas.contains($0.key) && !Respaldo.enMarcha(respaldos, app: $0.key) }.flatMap(\.value)
    }

    /// Lo borra la persona, sabiendo que no hay vuelta atrás.
    func deleteBackup(for app: InstalledApp) throws {
        guard let respaldos = self.appBackupsDirectory else { return }
        let suya = app.resignedBundleIdentifier
        guard !Respaldo.enMarcha(respaldos, app: suya) else { throw Firma.NoSePudo(codigo: "BACKUP-004", detalle: NSLocalizedString("The backup helper is using it right now.", comment: "")) }
        try Respaldo.quitar(respaldos, app: suya, tambienElDeAntes: true)
    }
}

// MARK: - Lo que AleStore sabe de cada respaldo

extension Respaldo {
    /// Se guarda el sello de uno recién confirmado. Los de antes también valen: pueden ser el que la persona tenía antes de importar otro, o uno que exportó.
    static func apuntarSello(_ m: Manifiesto, en carpeta: URL? = nil) {
        Self.apuntar([m.sello, carpeta.flatMap(Self.seña)], de: m.app)
    }

    /// Se apunta antes de pedírselo al ayudante: si AleStore se cierra sin confirmarlo, el que traiga este número es suyo. Con uno basta, el último: si el de antes
    /// se quedó sin confirmar, se reconoce ahora.
    static func apuntarPedido(_ pedido: String, de app: String) {
        _ = try? FileManager.default.origenDelRespaldo(app)
        Self.apuntar(["?" + pedido], de: app)
    }

    fileprivate static func apuntar(_ nuevos: [String?], de app: String) {
        let nuevos = nuevos.compactMap { $0 }
        Keychain.shared[sellosDeRespaldo: app] = ((Keychain.shared[sellosDeRespaldo: app] ?? []).filter { !nuevos.contains($0) && !$0.hasPrefix("?") } + nuevos).suffix(40)
    }
}

extension FileManager {
    /// De dónde viene el respaldo que se le devolvería a esta app.
    func origenDelRespaldo(_ app: String) throws -> Respaldo.Origen {
        guard let respaldos = self.appBackupsDirectory else { return .viejo }
        let carpeta = Respaldo.lugar(respaldos, app), manifiesto = try Respaldo.manifiesto(de: carpeta)
        // el último que pidió AleStore y no llegó a confirmar, porque se cerró antes: si está entero, es el suyo
        if let m = manifiesto, let pedido = m.pedido, Keychain.shared[sellosDeRespaldo: app]?.contains("?" + pedido) == true, (try? Respaldo.comprobar(carpeta, app: app)) != nil {
            Respaldo.apuntarSello(m, en: carpeta)
        }
        let sellos = (Keychain.shared[sellosDeRespaldo: app] ?? []).filter { !$0.hasPrefix("?") }
        return Respaldo.origen(manifiesto, sellos: sellos.isEmpty ? nil : sellos, carpeta: carpeta)
    }

    /// Una app apuntada que ya no está en el teléfono, y de la que solo queda su respaldo. Pasa a inactiva, con la marca puesta: si vuelve a entrar vacía, otro
    /// respaldo no puede guardarse encima. Si no se puede marcar, no se cambia nada. Devuelve si hay que conservarla en la lista.
    func darPorQuitada(_ app: InstalledApp) -> Bool {
        guard let respaldos = self.appBackupsDirectory, case let suya = app.resignedBundleIdentifier else { return false }
        // si solo queda uno de antes, es lo que hay de sus datos: pasa a ser el suyo
        if !Respaldo.hay(respaldos, app: suya) { try? Respaldo.intercambiar(respaldos, app: suya) }
        guard Respaldo.hay(respaldos, app: suya) else { return false }
        do {
            try Respaldo.marcarSinDevolver(respaldos, app: suya)
            app.isActive = false
        } catch { debugLog("[Respaldos] No se pudo marcar \(suya): \(error)") }
        return true
    }

    /// Las versiones de antes de la 0.1.8 quitaban la app sin dejar dicho que sus datos solo quedaban en el respaldo. Sin la marca, volver a firmarla la deja vacía y
    /// el respaldo siguiente se guarda encima. Una que sigue en el teléfono tiene los suyos.
    func marcarDesactivadas(_ apps: [InstalledApp]) {
        guard let respaldos = self.appBackupsDirectory else { return }
        for app in apps where !app.isActive && !app.isOnDevice {
            let suya = app.resignedBundleIdentifier
            guard Respaldo.hay(respaldos, app: suya), !Respaldo.sinDevolver(respaldos, app: suya) else { continue }
            do { try Respaldo.marcarSinDevolver(respaldos, app: suya) } catch { debugLog("[Respaldos] No se pudo marcar \(suya): \(error)") }
        }
    }
}

extension FileManager {
    /// La app de verdad entró y AleStore no llegó a saberlo, porque se cerró o se cortó la conexión justo entonces. O quien no llegó a entrar fue el ayudante. Si él
    /// no está no hay nada a medias, y terminarlo cambiaría lo de hoy por lo del respaldo. Devuelve si era así.
    @discardableResult
    func olvidarAyudanteSiYaNoEsta(_ app: String) -> Bool {
        guard let hacia = UserDefaults.standard.ayudantesPuestos[app], !AppsApuntadas.sinVer.contains(app), AppsApuntadas.enSuLugar(app) == .laApp else { return false }
        UserDefaults.standard.ayudantesPuestos[app] = nil
        // sus datos volvieron solo si el ayudante dejó dicho que terminó. Aun así no se sabe si todos: ese respaldo se guarda al hacer el siguiente. Si no lo dijo,
        // la app puede estar vacía, y la marca que tuviera se queda
        if ["restaurar", "activar"].contains(hacia), let respaldos = self.appBackupsDirectory, let dicho = Respaldo.resultado(respaldos, app: app), dicho.terminado, dicho.codigo == nil {
            Respaldo.apuntarVuelta(respaldos, app: app, entera: false)
        }
        return true
    }
}

/// Cómo se termina una operación que se quedó a medias con el ayudante en el lugar de la app.
enum LoPendiente: Equatable {
    case restaurar, activar, firmar

    /// `haciendo`: lo que se apuntó al ponerlo. Al desactivar, la marca se escribe justo antes de quitar la app: con ella puede que ya no esté, y volver a firmarla la
    /// pondría vacía. Sin ella no se llegó a quitar, y sus datos son más nuevos que los del respaldo que haya. Restaurar, solo si el respaldo sigue ahí.
    init(haciendo: String?, app: String, en respaldos: URL) {
        switch haciendo {
        case "restaurar" where Respaldo.hay(respaldos, app: app): self = .restaurar
        case "activar": self = .activar
        case "desactivar" where Respaldo.sinDevolver(respaldos, app: app): self = .activar
        default: self = .firmar
        }
    }
}

// MARK: - Sacarlos y traerlos

extension FileManager {
    /// Hasta dónde se acepta el ZIP de un respaldo. Los datos de una app pueden ocupar más que ella: lo que protege el disco aquí es el sitio libre y cuánto se infla.
    private static var limitesDeRespaldo: Firma.Limites {
        var x = Firma.Limites()
        (x.maxPaquete, x.maxArchivo, x.maxDescomprimido, x.maxEntradas) = (64 << 30, 64 << 30, 64 << 30, 500_000)
        return x
    }

    /// Trae un respaldo de fuera, en una carpeta o en un ZIP. Lo prepara y lo comprueba aparte: si no sirve, el que había sigue en su sitio. Devuelve si se pudo
    /// comprobar entero; uno de antes de la 0.1.8 no trae la lista de lo que guardó. `reemplaza`: la persona acepta perder el de antes.
    func importarRespaldo(_ sitio: URL, de app: String, reemplaza: Bool = false) throws -> Bool {
        guard let respaldos = self.appBackupsDirectory else { throw OperationError.missingAppGroup(name: Bundle.baseAltStoreAppGroupID) }
        let entero = try self.traerRespaldo(sitio, de: app, a: respaldos, reemplaza: reemplaza)
        // desde ahora se sabe que esta carpeta llegó de fuera: sin su lista no pasa por una de antes de guardar los sellos
        Respaldo.apuntar([Respaldo.seña(Respaldo.lugar(respaldos, app)) ?? "#"], de: app)
        return entero
    }

    private func traerRespaldo(_ sitio: URL, de app: String, a respaldos: URL, reemplaza: Bool) throws -> Bool {
        if (try? sitio.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true { return try Respaldo.importar(sitio, app: app, en: respaldos, reemplaza: reemplaza) }
        guard sitio.pathExtension.lowercased() == "zip" else { throw OperationError.invalidParameters("Unsupported backup format: \(sitio.lastPathComponent)") }
        // antes de abrirlo: que nada se salga de su carpeta, que no sea una bomba y que quepa
        try Firma.Paquete.revisar(sitio, limites: Self.limitesDeRespaldo, deApp: false)
        let abierto = self.uniqueTemporaryURL()
        defer { try? self.removeItem(at: abierto) }
        try self.createDirectory(at: abierto, withIntermediateDirectories: true)
        try self.unzipArchive(at: sitio, to: abierto)
        return try Respaldo.importar(abierto, app: app, en: respaldos, reemplaza: reemplaza)
    }

    /// Mete en un ZIP el respaldo de una app, con sus enlaces como enlaces. Tarda según lo que ocupe: nunca en el hilo de la pantalla. El de la vez anterior se borra.
    func comprimirRespaldo(de app: String, nombre: String) throws -> URL {
        guard let respaldos = self.appBackupsDirectory else { throw OperationError.missingAppGroup(name: Bundle.baseAltStoreAppGroupID) }
        guard !Respaldo.enMarcha(respaldos, app: app) else { throw Firma.NoSePudo(codigo: "BACKUP-004", detalle: NSLocalizedString("The backup helper is using it right now.", comment: "")) }
        let carpeta = self.temporaryDirectory.appendingPathComponent("RespaldoExportado", isDirectory: true)
        try? self.removeItem(at: carpeta)
        try self.createDirectory(at: carpeta, withIntermediateDirectories: true)
        let zip = carpeta.appendingPathComponent(nombre.replacingOccurrences(of: "/", with: "-") + " Backup.zip")
        do { try self.zipDirectory(at: Respaldo.lugar(respaldos, app), to: zip) }
        catch Archive.Error.tooLarge {
            throw CocoaError(.fileWriteOutOfSpace, userInfo: [NSLocalizedDescriptionKey: NSLocalizedString("This backup doesn't fit in a ZIP: it is over 4 GB or has too many files. Export it as a folder instead.", comment: "")])
        }
        return zip
    }
}
