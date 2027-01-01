//
//  CoreDataHelper.swift
//  SideStore
//
//  Created by Magesh K on 02/01/25.
//  Copyright © 2025 SideStore. All rights reserved.
//


import Foundation
import CoreData
import System

class CoreDataHelper{
    
    private static let STORE_XCMODELD_NAME = "AltStore"
    // private static let COREDATA_BUNDLE_ID = "com.SideStore.SideStore.AltStoreCore"
    private static let COREDATA_BUNDLE_ID = "\(Bundle.Info.appbundleIdentifier).AltStoreCore"
    
    // Create a serial dispatch queue to lock access to the Core Data store
    private static let datastoreQueue = DispatchQueue(label: "sidestore-database-queue")
    
    /// La base lleva el correo de Apple y la lista de apps: sale a una carpeta de un solo uso, y quien la comparte la borra. Antes quedaba para siempre en Archivos.
    public static func exportCoreDataStore() async throws -> [URL] {

        // Locate the bundle containing the Core Data model
        guard let bundle = Bundle(identifier: COREDATA_BUNDLE_ID) else {
            let errorDescription = NSLocalizedString("This copy of AleStore is incomplete. Reinstall it with the same account, without deleting it first.", comment: "")
            throw getCoreDataError(code: 1, localizedDescription: errorDescription)
        }
        
        // Load the model from the bundle
        guard let modelURL = bundle.url(forResource: STORE_XCMODELD_NAME, withExtension: "momd"),
              let _ = NSManagedObjectModel(contentsOf: modelURL) else {
            
            let errorDescription = NSLocalizedString("This copy of AleStore is incomplete. Reinstall it with the same account, without deleting it first.", comment: "")
            throw getCoreDataError(code: 2, localizedDescription: errorDescription)
        }
        
        let container = DatabaseManager.shared.persistentContainer

                    return try backupCoreDataStore(container: container)
    }
    
    private static func lockSQLiteFile(at url: URL) -> FileDescriptor? {
        // Open the SQLite file for locking
        let fileDescriptor = open(url.path, O_RDWR)
        guard fileDescriptor >= 0 else {
            debugLog("Failed to open SQLite file for locking.")
            return nil
        }

        // Lock the file using flock (exclusive lock)
        let lockResult = flock(fileDescriptor, LOCK_EX)
        guard lockResult == 0 else {
            debugLog("Failed to lock SQLite file.")
            close(fileDescriptor)
            return nil
        }

        return FileDescriptor(rawValue: fileDescriptor)
    }

    private static func unlockSQLiteFile(fileDescriptor: FileDescriptor) {
        let fileDescriptor = fileDescriptor.rawValue
        // Unlock the file after backup
        flock(fileDescriptor, LOCK_UN)
        close(fileDescriptor)
    }
    
    private static func getCoreDataError(code: Int, localizedDescription: String) -> Error {
        return NSError(domain: "CoreDataExport", code: code, userInfo: [NSLocalizedDescriptionKey: localizedDescription])
    }
    
    
    private static func backupCoreDataStore(container: NSPersistentContainer, loadError: Error? = nil) throws -> [URL]
    {
        
        // Check for load errors
        if let error = loadError {
            let errorDescription = String(format: NSLocalizedString("The database couldn't be opened: %@", comment: ""), error.localizedDescription)
            throw getCoreDataError(code: 3, localizedDescription: errorDescription)
        }
                
        guard let storeURL = container.persistentStoreCoordinator.persistentStores.first?.url else {
            let errorDescription = NSLocalizedString("The database isn't where it should be. Close AleStore and open it again.", comment: "")
            throw getCoreDataError(code: 4, localizedDescription: errorDescription)
        }

        // TODO: we can't lock on the sqlite file for serialization coz coredata might be holding
        //       active database connection handle to the sqlite
        
//        // Lock the SQLite file
//        guard let fileDescriptor = lockSQLiteFile(at: storeURL) else {
//            throw getCoreDataError(code: 5, localizedDescription: "Failed to lock SQLite file")
//        }
//        
//        defer {
//            // Ensure that the file is unlocked when the backup completes or fails
//            unlockSQLiteFile(fileDescriptor: fileDescriptor)
//        }
        
        let nombre = storeURL.deletingPathExtension().lastPathComponent + "-" + DateTimeUtil.getDateInTimeStamp(date: Date()) + "." + storeURL.pathExtension
        
        // TODO: CLOSE Store such that WAL and SHM are flushed and take backup of single sqlite store
        do {
            let base = try ArchivoParaCompartir.crear(try Data(contentsOf: storeURL), nombre: nombre)
            // lo último que se escribió puede estar todavía en estos dos: van al lado, con el mismo nombre
            let otros = try ["-shm", "-wal"].compactMap { fin -> URL? in
                let suyo = storeURL.deletingLastPathComponent().appendingPathComponent(storeURL.lastPathComponent + fin)
                guard FileManager.default.fileExists(atPath: suyo.path) else { return nil }
                let copia = base.deletingLastPathComponent().appendingPathComponent(base.lastPathComponent + fin)
                try FileManager.default.copyItem(at: suyo, to: copia)
                return copia
            }
            debugLog("[CoreDataHelper] Exported \(1 + otros.count) file(s).")
            return [base] + otros
            
        } catch {
            let errorDescription = String(format: NSLocalizedString("The database couldn't be copied: %@", comment: ""), error.localizedDescription)
            throw getCoreDataError(code: 6, localizedDescription: errorDescription)
        }
    }
}
