//
//  ExportCertificateDialog.swift
//  SideStore
//
//  Created by Magesh K on 8/2/26.
//  Copyright © 2026 SideStore. All rights reserved.
//

import UIKit

/// Una app que firma otras (LiveContainer, por ejemplo) pide el certificado por un enlace. Se le dice a la persona a quién se lo da, y sale cifrado con una
/// clave que solo vale para esa vez.
@MainActor
public enum ExportCertificateDialog {

    public static func present(callbackTemplate: String, presentingViewController: UIViewController? = nil) {
        guard let presentingVC = presentingViewController ?? UIApplication.shared.topViewController() else { return }

        guard let quien = DestinoDeEnlace.rellenar(callbackTemplate, con: [:])?.quien else {
            debugLog("[ExportCertificateDialog] Rejected: the link does not point to an app.")
            ExportPairingFileHandler.avisar(NSLocalizedString("The link was rejected", comment: ""), NSLocalizedString("It asked for your certificate, but not for another app on this iPhone. Nothing was sent.", comment: ""), en: presentingVC)
            return
        }
        guard callbackTemplate.contains("$(BASE64_CERT)"), callbackTemplate.contains("$(PASSWORD)") else {
            ExportPairingFileHandler.avisar(NSLocalizedString("The link is incomplete", comment: ""), NSLocalizedString("It does not say where to put the certificate and its password.", comment: ""), en: presentingVC)
            return
        }
        guard let certificado = CertificateManager.shared.activeCertificate?.certificate else {
            ExportPairingFileHandler.avisar(NSLocalizedString("There is no certificate to give", comment: ""), NSLocalizedString("Sign in with your Apple account first.", comment: ""), en: presentingVC)
            return
        }

        let mensaje = String(format: NSLocalizedString("The app that opens «%@» links will receive your certificate and its private key, and will be able to sign apps as you.\n\nContinue only if you just asked for this in that app.", comment: ""), quien)
        Secreto.preguntar(NSLocalizedString("Give your certificate to another app?", comment: ""), mensaje, si: NSLocalizedString("Give Certificate", comment: ""), en: presentingVC) {
            Task { @MainActor in
                do {
                    let clave = Firma.claveDeUnUso()
                    // cifrar cuesta a propósito cerca de un segundo
                    let p12 = try await Task.detached(priority: .userInitiated) { try CertificateManager.cifrar(certificado, clave: clave) }.value
                    guard let destino = DestinoDeEnlace.rellenar(callbackTemplate, con: ["$(BASE64_CERT)": p12.base64EncodedString(), "$(PASSWORD)": clave]) else { throw URLError(.badURL) }
                    ExportPairingFileHandler.abrir(destino, en: presentingVC)
                } catch {
                    debugLog("[ExportCertificateDialog] Failed to prepare the certificate: \(error)")
                    ExportPairingFileHandler.avisar(NSLocalizedString("Nothing was sent", comment: ""), error.localizedDescription, en: presentingVC)
                }
            }
        }
    }
}
