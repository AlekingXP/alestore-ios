//
//  ErrorProcessing.swift
//  SideStore
//
//  Created by Magesh K on 20/01/25.
//  Copyright © 2025 SideStore. All rights reserved.
//

import Foundation
import Minimuxer

class ErrorProcessing {
    
    enum InfoMode: String {
        case fullError
        case localizedDescription
    }
    
    let info: InfoMode
    let unique: Bool
    let recur: Bool
    
    
    var errors: Set<String> = []
    
    // by default we will process only the localDesc on first level errors
    init(_ mode: InfoMode = .localizedDescription, unique: Bool = false, recur: Bool = false){
        self.info = mode
        self.unique = unique
        self.recur = recur
    }
    
    private func userFriendlyDescription(for error: NSError) -> String {
        let domain = error.domain
        if domain == "kcerrordomain" || domain == NSOSStatusErrorDomain {
            switch error.code {
            case -25300: // errSecItemNotFound
                return NSLocalizedString("Keychain item not found.", comment: "")
            case -25299: // errSecDuplicateItem
                return NSLocalizedString("Keychain item already exists.", comment: "")
            case -25293: // errSecAuthFailed
                return NSLocalizedString("Keychain authentication failed.", comment: "")
            default:
                return NSLocalizedString("Keychain security error.", comment: "")
            }
        }
        if let conexion = Self.connectionFailure(error) {
            return conexion
        }
        let texto = error.localizedDescription
        // los errores de Apple con texto fijo tienen su español en Localizable.strings
        return Firma.AvisoDeError(NSLocalizedString(texto, comment: ""), sugerencia: error.localizedRecoverySuggestion).texto
    }

    /// Los fallos que no son de la app ni de su firma: el túnel, el Wi-Fi, el emparejamiento o un paso de AleStore. Qué pasó, qué hacer y de quién
    /// es. El detalle técnico sigue en Ajustes › Errores.
    static func connectionFailure(_ error: Error) -> String? {
        let minimuxer = error as? MinimuxerError
        let que: String, hacer: String
        switch error as? OperationError ?? minimuxer?.asOperationError {
        case .invalidVPN(let reason)? where reason.contains("Cellular Refresh"):
            que = NSLocalizedString("WireGuard doesn't work with Cellular Refresh: iOS pauses the tunnel when mobile data goes off.", comment: "")
            hacer = NSLocalizedString("Turn off Cellular Refresh and try again.", comment: "")
        case .noVPN?, .invalidVPN?:
            que = NSLocalizedString("The tunnel is off.", comment: "")
            hacer = NSLocalizedString("Open WireGuard, turn on the AleStore tunnel (or Loopback) and try again with Wi-Fi on.", comment: "")
        case .noConnection?:
            que = NSLocalizedString("There is no Wi-Fi.", comment: "")
            hacer = NSLocalizedString("Connect the iPhone to a Wi-Fi network and try again.", comment: "")
        case .noDevice?, .notReachable?, .minimuxerNotStarted?:
            que = NSLocalizedString("AleStore can't reach this iPhone through the tunnel.", comment: "")
            hacer = NSLocalizedString("Close SideStore and siboot completely, check that WireGuard is on, and open AleStore again.", comment: "")
        case .pairingNotComplete?, .invalidPairingFile?, .unknownUDID?:
            que = NSLocalizedString("The pairing file is missing or no longer works.", comment: "")
            hacer = NSLocalizedString("Go to Settings › Pairing, tap Remote Pairing File and choose it. Then close AleStore and open it again.", comment: "")
        case .invalidParameters? where minimuxer == nil:
            // un paso se quedó sin algo que esperaba de otro: es de AleStore, y su frase es para quien la programa
            return [NSLocalizedString("AleStore couldn't finish: something it needed was missing.", comment: ""),
                    NSLocalizedString("Try again. If it keeps happening, the full message is in Settings › Errors.", comment: ""),
                    NSLocalizedString("Whose problem it is: AleStore.", comment: "")].joined(separator: "\n")
        default:
            guard let minimuxer, Firma.Contrato.deMensaje(minimuxer.description) == nil else { return nil }
            guard Firma.esDeConexion(minimuxer.description) else {
                // contestó algo que no está en la tabla: enseñarlo en crudo no ayuda a nadie
                return NSLocalizedString("The iPhone answered with an error that AleStore doesn't know.", comment: "") + "\n"
                    + NSLocalizedString("Try again. If it keeps happening, the full message is in Settings › Errors.", comment: "")
            }
            que = NSLocalizedString("The connection with the iPhone was lost.", comment: "")
            hacer = NSLocalizedString("Check that WireGuard is on and that there is Wi-Fi, and try again.", comment: "")
        }
        return [que, hacer, NSLocalizedString("Whose problem it is: the device, because of its connection.", comment: "")].joined(separator: "\n")
    }

    /// ¿Este error se explica solo? Los que no, dicen «No se pudo completar la operación (dominio error 1)».
    private func explainsItself(_ error: NSError) -> Bool {
        if error.userInfo[NSLocalizedDescriptionKey] is String { return true }
        return ((error as Error) as? LocalizedError)?.errorDescription != nil || !error.localizedDescription.contains(error.domain)
    }

    private func processError(_ error: NSError, ignoreTitle: Bool = false, getMoreErrors: (_ error: NSError)->String) -> String{
        // if unique was requested and if this error is duplicate, ignore processing it
        let serializedError = "\(error)"
        if unique && errors.contains(serializedError) {
            return ""
        }
        errors.insert(serializedError)    // mark this as processed
        
        var title = ""
        var desc = ""
        switch (info){
            case .localizedDescription:
                title = !ignoreTitle ? (error.localizedTitle.map{$0+"\n"} ?? "") : ""
                desc = userFriendlyDescription(for: error)
            case .fullError:
                desc = serializedError
        }
        var moreErrors = getMoreErrors(error)
        moreErrors = moreErrors == "" ? "" : "\n" + moreErrors
        return title + desc + moreErrors
    }

    func getDescription(error: NSError) -> String{
        errors = []  // reinit for each request
        return getDescriptionText(error: error)
    }
    
    
    func getDescriptionText(error: NSError,_ depth: Int = 0) -> String{
        // closure
        let recurseErrors = { error in
            self.getDescriptionText(error: error, depth+1)
        }
        
        var description = ""
        // process current error only if recur was not requested
        let processMoreErrors = recur ? recurseErrors : {_ in ""}
        
        let underlyingErrors = error.underlyingErrors
        if let wrappedError = (error as? ALTWrappedError)?.wrappedError {
            description += getDescriptionText(error: wrappedError, depth + 1)
        } else if info == .localizedDescription, underlyingErrors.count < 2, explainsItself(error) {
            // el de fuera ya dice qué pasó y qué hacer. El de dentro es el texto técnico del sistema, en inglés
            description += processError(error, ignoreTitle: depth == 0, getMoreErrors: processMoreErrors)
        } else if !underlyingErrors.isEmpty {
            description += underlyingErrors.map{ error in
                let error = error as NSError
                return processError(error, getMoreErrors: processMoreErrors)
            }.joined(separator: "\n")
        } else if let underlyingError = error.underlyingError as? NSError {
            let error = underlyingError as NSError
            description += processError(error, getMoreErrors: processMoreErrors)
        } else {
            // ignore the title for the base error since we wanted this to be description
            let isBaseError = (depth == 0)
            description += processError(error, ignoreTitle: isBaseError, getMoreErrors: processMoreErrors)
        }
        return description
    }
}
