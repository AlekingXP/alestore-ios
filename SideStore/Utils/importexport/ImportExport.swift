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

        let (applePasswordToInclude, serial) = (includeApplePassword ? AuthManager.shared.password : nil, Keychain.shared.adiSerial)
        let account: ImportedAccount
        if let certPass = activeCert.password {
            account = ImportedAccount(version: ImportedAccount.currentVersion, email: email, password: applePasswordToInclude, certificateData: activeCert.p12Data, certificatePassword: certPass, anisetteIdentifier: identifier, anisetteAdiBlob: adiPB, anisetteSerialNumber: serial)
        } else {
            account = ImportedAccount(version: ImportedAccount.currentVersion, email: email, password: applePasswordToInclude, certificateData: activeCert.p12Data, anisetteIdentifier: identifier, anisetteAdiBlob: adiPB, anisetteSerialNumber: serial)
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
        // sin su número, al primer uso se tomaría por una identidad hecha con otro y se borraría
        if let serial = account.anisetteSerialNumber { Keychain.shared.adiSerial = serial }
        try CertificateManager.shared.setActiveCertificate(altCert)
        return account
    }
    
    /// Traerlo borraría el de antes, y no se sabe si es el único bueno: lo decide la persona.
    @MainActor
    private static func confirmReplacingPrevious(appName: String, presentingViewController: UIViewController) async -> Bool {
        // el selector de archivos puede estar cerrándose todavía, y encima de él la pregunta no saldría
        for _ in 0 ..< 30 where presentingViewController.presentedViewController != nil { try? await Task.sleep(nanoseconds: 100_000_000) }
        guard presentingViewController.presentedViewController == nil else { return false }
        return await withCheckedContinuation { continuation in
            let alertController = UIAlertController(
                title: String(format: NSLocalizedString("“%@” already has two backups", comment: ""), appName),
                message: NSLocalizedString("The current one and the previous one. At least one of them can't be checked, because it is from an older version or is damaged. If you import this one, the current one takes the place of the previous one, and the previous one is deleted.", comment: ""),
                preferredStyle: .alert
            )
            alertController.addAction(UIAlertAction(title: NSLocalizedString("Cancel", comment: ""), style: .cancel) { _ in continuation.resume(returning: false) })
            alertController.addAction(UIAlertAction(title: NSLocalizedString("Import and Delete the Previous One", comment: ""), style: .destructive) { _ in continuation.resume(returning: true) })
            presentingViewController.present(alertController, animated: true)
        }
    }
    
    public static func importBackup(presentingViewController: UIViewController,
                                    for installedApp: InstalledApp,
                                    isZip: Bool = false,
                                    completionHandler: @escaping (Result<Bool, Error>) -> Void){
        guard let backups = FileManager.default.appBackupsDirectory else {
            return completionHandler(.failure(OperationError.missingAppGroup(name: Bundle.baseAltStoreAppGroupID)))
        }
        let (app, appName) = (installedApp.resignedBundleIdentifier, installedApp.name)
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
                    var isVerified = false
                    do {
                        isVerified = try FileManager.default.importarRespaldo(selectedURL, de: app)
                    } catch let falla as Respaldo.Falla where falla.conTolera {
                        guard await Self.confirmReplacingPrevious(appName: appName, presentingViewController: presentingViewController) else { throw OperationError.cancelled }
                        isVerified = try FileManager.default.importarRespaldo(selectedURL, de: app, reemplaza: true)
                    }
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
