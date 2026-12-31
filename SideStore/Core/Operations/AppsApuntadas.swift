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
}

extension InstalledApp
{
    /// ¿Sigue en el teléfono, ella o el ayudante que ocupa su lugar? Los dos se anuncian con el mismo nombre. No depende de la conexión.
    var isOnDevice: Bool { UTType(self.installedAppUTI)?.isDeclared ?? false }
}
