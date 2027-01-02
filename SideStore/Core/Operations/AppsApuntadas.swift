//
//  AppsApuntadas.swift
//  AleStore
//

import CoreData
import Foundation
import UniformTypeIdentifiers

/// Lo que la base de datos de AleStore sabe de las apps que hay en el teléfono.
enum AppsApuntadas
{
    /// ¿Hay una app puesta ahora mismo con este identificador firmado? Una desactivada no suele estarlo: sus datos solo quedan en su respaldo.
    static func estaPuesta(_ id: String) async -> Bool
    {
        await DatabaseManager.shared.persistentContainer.performBackgroundTask { db in
            InstalledApp.first(satisfying: NSPredicate(format: "%K == %@", #keyPath(InstalledApp.resignedBundleIdentifier), id), in: db).map { $0.isActive || $0.isOnDevice } ?? false
        }
    }
    
    /// Las que están puestas y se firmaron para llamarse así: por su identificador de siempre, o por el que les puso la persona. Con cada cuenta queda una distinta.
    static func puestas(como id: String) async -> [(id: String, cuenta: String?)]
    {
        await DatabaseManager.shared.persistentContainer.performBackgroundTask { db in
            InstalledApp.all(in: db).filter { x in
                let suyo = x.customBundleIdentifier.flatMap { $0.isEmpty ? nil : $0 } ?? x.bundleIdentifier
                return (suyo == id || x.resignedBundleIdentifier == id) && (x.isActive || x.isOnDevice)
            }.map { ($0.resignedBundleIdentifier, $0.team?.identifier) }
        }
    }
}

extension AppsApuntadas
{
    enum Puesto: Equatable { case nadie, laApp, elAyudante }
    
    /// Quién está ahora mismo en el lugar de una app. El ayudante de respaldos se anuncia con los dos nombres; ella, solo con el suyo.
    static func enSuLugar(_ id: String) -> Puesto
    {
        func seAnuncia(_ x: String) -> Bool { UTType(x)?.isDeclared ?? false }
        let suyo = InstalledApp.installedAppUTI(forBundleIdentifier: id)
        return seAnuncia(suyo + ".backup") ? .elAyudante : seAnuncia(suyo) ? .laApp : .nadie
    }
    
    /// Los lugares en los que esta AleStore puso al ayudante y todavía no lo vio anunciarse. iOS puede tardar en decirlo, y hasta entonces que no aparezca no
    /// quiere decir que se fuera.
    private(set) static var sinVer: Set<String>
    {
        get { Self.candado.withLock { Self._sinVer } }
        set { Self.candado.withLock { Self._sinVer = newValue } }
    }
    private static let candado = NSLock()
    nonisolated(unsafe) private static var _sinVer: Set<String> = []
    
    static func seAcabaDePoner(_ id: String) { self.sinVer.insert(id) }
    /// Ya contestó, así que está puesto: si iOS lo anuncia, cuando deje de hacerlo será verdad.
    static func yaContesto(_ id: String) { if self.enSuLugar(id) == .elAyudante { self.sinVer.remove(id) } }
}

extension InstalledApp
{
    /// ¿Sigue en el teléfono, ella o el ayudante que ocupa su lugar? Los dos se anuncian con el mismo nombre. No depende de la conexión.
    var isOnDevice: Bool { UTType(self.installedAppUTI)?.isDeclared ?? false }
}
