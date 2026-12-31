//
//  FileManager+Backups.swift
//  AltStore
//
//  Created by Magesh K on 8/13/26.
//  Copyright © 2026 SideStore. All rights reserved.
//

import CoreData
import Foundation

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

    /// ¿Hay un respaldo de esta app donde AleStore lo busca? `desde`: que no sea uno de antes.
    func hayRespaldo(de app: InstalledApp, desde: Date = .distantPast) -> Bool {
        guard let sitio = self.backupDirectoryURL(for: app)?.appendingPathComponent(GruposDeRespaldo.deLaApp),
              let creado = (try? self.attributesOfItem(atPath: sitio.path))?[.creationDate] as? Date
        else { return false }
        return creado >= desde.addingTimeInterval(-1)
    }

    func deleteBackup(for app: InstalledApp) throws {
        try self.deleteBackup(forBundleIdentifier: app.resignedBundleIdentifier)
    }
}
