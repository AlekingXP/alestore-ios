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

    /// ¿Hay un respaldo de esta app donde AleStore lo busca?
    func hayRespaldo(de app: InstalledApp) -> Bool {
        guard let respaldos = self.appBackupsDirectory else { return false }
        return Respaldo.hay(respaldos, app: app.resignedBundleIdentifier)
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
