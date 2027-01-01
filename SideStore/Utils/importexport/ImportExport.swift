//
//  ImportExport.swift
//  SideStore
//
//  Created by Magesh K on 07/01/25.
//  Copyright © 2025 SideStore. All rights reserved.
//


@preconcurrency import UIKit
import SideSign
import UniformTypeIdentifiers

enum BackupEncryptionError: Error, LocalizedError {
    case invalidPassword
    case decryptionFailed
    case exportPasswordMatchesApplePassword
    case invalidDataFormat
    
    var errorDescription: String? {
        switch self {
        case .invalidPassword:
            return NSLocalizedString("The file's password is missing. Write it and try again.", comment: "")
        case .decryptionFailed:
            return NSLocalizedString("The password is not correct, or the file is damaged.", comment: "")
        case .exportPasswordMatchesApplePassword:
            return NSLocalizedString("Do not use your Apple account password: whoever gets the file could try it.", comment: "")
        case .invalidDataFormat:
            return NSLocalizedString("That file is not an account exported from AleStore.", comment: "")
        }
    }
}

class ImportExport {
    
    #if !os(tvOS)
    public static var documentPickerHandler: DocumentPickerHandler?
    #endif

    /// La cuenta entera, cifrada con la clave que elige la persona (SideStore/Core/Firma/RespaldoDeCuenta.swift).
    public static func exportAccount(password: String, includeApplePassword: Bool) throws -> Data {
        guard let email = AuthManager.shared.currentAppleID,
              let activeCert = CertificateManager.shared.activeCertificate,
              let identifier = AnisetteConfigManager.shared.anisetteIdentifier,
              let adiPB = AnisetteConfigManager.shared.anisetteAdiBlob else {
            throw OperationError.invalidParameters("Account or signing data is missing.")
        }
        
        if let applePass = AuthManager.shared.password, password == applePass {
            throw BackupEncryptionError.exportPasswordMatchesApplePassword
        }

        let applePasswordToInclude = includeApplePassword ? AuthManager.shared.password : nil
        let account: ImportedAccount
        if let certPass = activeCert.password {
            account = ImportedAccount(version: ImportedAccount.currentVersion, email: email, password: applePasswordToInclude, certificateData: activeCert.p12Data, certificatePassword: certPass, anisetteIdentifier: identifier, anisetteAdiBlob: adiPB)
        } else {
            account = ImportedAccount(version: ImportedAccount.currentVersion, email: email, password: applePasswordToInclude, certificateData: activeCert.p12Data, anisetteIdentifier: identifier, anisetteAdiBlob: adiPB)
        }

        return try RespaldoDeCuenta.cerrar(try Foundation.JSONEncoder().encode(account), clave: password)
    }

    public static func importAccount(_ encryptedData: Data, filePassword: String) async throws -> ImportedAccount {
        let account: ImportedAccount
        let altCert: ALTCertificate
        do {
            account = try Foundation.JSONDecoder().decode(ImportedAccount.self, from: try RespaldoDeCuenta.abrir(encryptedData, clave: filePassword))
            altCert = try CertificateManager.parse(account.certificateData, password: account.certificatePassword)
        } catch Firma.P12.Falla.noLoEntiende {
            throw BackupEncryptionError.invalidDataFormat
        } catch {
            throw BackupEncryptionError.decryptionFailed
        }
        
        // hasta aquí no se ha tocado nada: con un archivo que no sirve, la sesión que hay se queda como estaba
        await AuthManager.shared.signOut()
        AuthManager.shared.currentAppleID = account.email
        if let pass = account.password, !pass.isEmpty {
            AuthManager.shared.password = pass
        }
        AnisetteConfigManager.shared.anisetteAdiBlob = account.anisetteAdiBlob
        AnisetteConfigManager.shared.anisetteIdentifier = account.anisetteIdentifier
        try CertificateManager.shared.setActiveCertificate(altCert)
        return account
    }
    
    /// Trae un respaldo de fuera, en una carpeta o en un ZIP. Lo prepara y lo comprueba aparte: si no sirve, el que había sigue en su sitio. Devuelve si se pudo
    /// comprobar entero; uno de antes de la 0.1.8 no trae la lista de lo que guardó.
    private static func importBackupContents(from documentPickerURL: URL, for app: String, in backups: URL) throws -> Bool {
        let fileManager = FileManager.default
        let isDirectory = (try? documentPickerURL.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
        if isDirectory {
            return try Respaldo.importar(documentPickerURL, app: app, en: backups)
        }
        guard documentPickerURL.pathExtension.lowercased() == "zip" else {
            throw OperationError.invalidParameters("Unsupported backup format: \(documentPickerURL.lastPathComponent)")
        }
        let unzipped = fileManager.uniqueTemporaryURL()
        defer { try? fileManager.removeItem(at: unzipped) }
        try fileManager.createDirectory(at: unzipped, withIntermediateDirectories: true, attributes: nil)
        try fileManager.unzipArchive(at: documentPickerURL, to: unzipped)
        return try Respaldo.importar(unzipped, app: app, en: backups)
    }
    
    public static func importBackup(presentingViewController: UIViewController,
                                    for installedApp: InstalledApp,
                                    isZip: Bool = false,
                                    completionHandler: @escaping (Result<Bool, Error>) -> Void){
        guard let backups = FileManager.default.appBackupsDirectory else {
            return completionHandler(.failure(OperationError.missingAppGroup(name: Bundle.baseAltStoreAppGroupID)))
        }
        let app = installedApp.resignedBundleIdentifier
        guard !Respaldo.enMarcha(backups, app: app) else {
            return completionHandler(.failure(Firma.NoSePudo(codigo: "BACKUP-004", detalle: NSLocalizedString("The backup helper is using it right now.", comment: ""))))
        }
        
        let handleSelectedURL: (URL?) -> Void = { selectedURL in
            guard let selectedURL = selectedURL else {
                return completionHandler(.failure( OperationError.cancelled))
            }
            
            // resolve symlinks if any, so that prefix match works
            let appUserDataDir = FileManager.default.documentsDirectory.resolvingSymlinksInPath()
            let tempDir = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            let isAllowedPath = selectedURL.resolvingSymlinksInPath().path.hasPrefix(appUserDataDir.path) || selectedURL.resolvingSymlinksInPath().path.hasPrefix(tempDir.path)
            guard isAllowedPath else {
                return completionHandler(.failure(
                    OperationError.forbidden(failureReason: NSLocalizedString("Choose the backup inside the AleStore folder, in Files.", comment: "")))
                )
            }
            
            // copiar y comprobar un respaldo grande tarda: fuera del hilo de la pantalla
            Task.detached(priority: .userInitiated) {
                do {
                    let isVerified = try Self.importBackupContents(from: selectedURL, for: app, in: backups)
                    debugLog("Backup of \(app) imported. Verified: \(isVerified)")
                    completionHandler(.success(isVerified))
                } catch {
                    debugLog("Backup Error: \(error)")
                    completionHandler(.failure(error))
                }
            }
        }

        #if !os(tvOS)
        let contentTypes: [UTType] = isZip ? [.zip] : [.folder]
        let documentPicker = UIDocumentPickerViewController(forOpeningContentTypes: contentTypes, asCopy: isZip)
        documentPicker.allowsMultipleSelection = false
                
        // Create a handler and set it as the delegate
        Self.documentPickerHandler = DocumentPickerHandler { selectedURL in
            handleSelectedURL(selectedURL)
        }
        
        documentPicker.delegate = Self.documentPickerHandler
        // Present the picker
        presentingViewController.present(documentPicker, animated: true, completion: nil)
        #else
        TVWebFileTransferManager.shared.startImport(
            acceptedExtensions: ["zip", "backup"],
            title: NSLocalizedString("Import Backup", comment: ""),
            presentingVC: presentingViewController
        ) { selectedURL in
            handleSelectedURL(selectedURL)
        }
        #endif
    }
}

#if !os(tvOS)
private struct AssociatedKeys {
    static var documentPickerHandler: UInt8 = 0
}


class DocumentPickerHandler: NSObject, UIDocumentPickerDelegate {
    private let completion: (URL?) -> Void

    init(completion: @escaping (URL?) -> Void) {
        self.completion = completion
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        completion(urls.first)
    }

    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        completion(nil)
    }
}
#endif
