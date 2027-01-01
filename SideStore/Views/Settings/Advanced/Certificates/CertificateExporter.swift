//
//  CertificateExporter.swift
//  SideStore
//
//  Created by Magesh K on 2026-07-03.
//  Copyright © 2026 SideStore. All rights reserved.
//

@preconcurrency import UIKit
import SideSign

enum CertificateExporter {

    static func sharePublicCertAsDER(_ cert: ALTX509Certificate, onShare: ((URL) -> Void)? = nil, onError: @escaping (String) -> Void) {
        guard let data = cert.data else { onError(NSLocalizedString("The certificate has no data to export. Load the list again.", comment: "")); return }
        share(data: getDERData(from: data) ?? data, filename: (cert.machineName ?? cert.name) + ".der", onShare: onShare, onError: onError)
    }

    static func sharePublicCertAsPEM(_ cert: ALTX509Certificate, onShare: ((URL) -> Void)? = nil, onError: @escaping (String) -> Void) {
        guard let data = cert.data else { onError(NSLocalizedString("The certificate has no data to export. Load the list again.", comment: "")); return }
        share(data: Data(pem(data, "CERTIFICATE").utf8), filename: (cert.machineName ?? cert.name) + ".pem", onShare: onShare, onError: onError)
    }

    static func copyPublicCertAsPEM(_ cert: ALTX509Certificate, onError: @escaping (String) -> Void) {
        #if !os(tvOS)
        guard let data = cert.data else { onError(NSLocalizedString("The certificate has no data to export. Load the list again.", comment: "")); return }
        UIPasteboard.general.string = pem(data, "CERTIFICATE")
        #endif
    }

    /// Cifrar cuesta a propósito cerca de un segundo: fuera del hilo de la pantalla.
    static func shareP12(_ cert: ALTCertificate, password: String, onShare: ((URL) -> Void)? = nil, onError: @escaping (String) -> Void) {
        guard puedeSalir(onError) else { return }
        DispatchQueue.global(qos: .userInitiated).async {
            let hecho = Result { try CertificateManager.cifrar(cert, clave: password) }
            DispatchQueue.main.async {
                switch hecho {
                case .success(let p12):
                    share(data: p12, filename: (cert.machineName ?? cert.name) + ".p12", onShare: onShare, onError: onError)
                case .failure(let error):
                    debugLog("[CertificateExporter] Failed to encrypt the .p12: \(error)")
                    onError(error.localizedDescription)
                }
            }
        }
    }

    static func sharePrivateKeyAsPEM(_ cert: ALTCertificate, onShare: ((URL) -> Void)? = nil, onError: @escaping (String) -> Void) {
        exportarEnClaro(onError) {
            share(data: Data(pem(cert.privateKey, "PRIVATE KEY").utf8), filename: (cert.machineName ?? cert.name) + "_key.pem", onShare: onShare, onError: onError)
        }
    }

    static func sharePrivateKeyAsDER(_ cert: ALTCertificate, onShare: ((URL) -> Void)? = nil, onError: @escaping (String) -> Void) {
        exportarEnClaro(onError) {
            share(data: getDERData(from: cert.privateKey) ?? cert.privateKey, filename: (cert.machineName ?? cert.name) + "_key.der", onShare: onShare, onError: onError)
        }
    }

    static func copyPrivateKey(_ cert: ALTCertificate, _ hecho: @escaping @MainActor () -> Void = {}) {
        #if !os(tvOS)
        Task { @MainActor in
            Secreto.preguntarYCopiar(pem(cert.privateKey, "PRIVATE KEY"),
                                     NSLocalizedString("Whoever has your private key can sign apps as you.", comment: ""), hecho)
        }
        #endif
    }

    private static func pem(_ datos: Data, _ que: String) -> String {
        if let texto = String(data: datos, encoding: .utf8), texto.hasPrefix("-----BEGIN") { return texto }
        return "-----BEGIN \(que)-----\n" + datos.base64EncodedString(options: [.lineLength64Characters, .endLineWithLineFeed]) + "\n-----END \(que)-----\n"
    }

    /// En un Apple TV exportar es servir el archivo por la red de la casa. Una llave privada no sale así.
    private static func puedeSalir(_ onError: @escaping (String) -> Void) -> Bool {
        #if os(tvOS)
        onError(NSLocalizedString("A private key cannot be exported from an Apple TV. Do it from your iPhone.", comment: ""))
        return false
        #else
        return true
        #endif
    }

    /// El archivo suelto de la llave no lleva clave ninguna.
    private static func exportarEnClaro(_ onError: @escaping (String) -> Void, _ hacer: @escaping @MainActor () -> Void) {
        guard puedeSalir(onError) else { return }
        Task { @MainActor in
            Secreto.preguntar(NSLocalizedString("Export the key without a password?", comment: ""),
                              NSLocalizedString("Whoever opens this file can sign apps as you. If the other app accepts it, export the full .p12 instead: it is protected with a password.", comment: ""),
                              si: NSLocalizedString("Export", comment: ""), hacer)
        }
    }

    private static func share(data: Data, filename: String, onShare: ((URL) -> Void)? = nil, onError: @escaping (String) -> Void) {
        let tempURL: URL
        do {
            tempURL = try ArchivoParaCompartir.crear(data, nombre: filename)
        } catch {
            onError(String(format: NSLocalizedString("The file couldn't be saved: %@", comment: ""), error.localizedDescription))
            return
        }
        // quien recibe la dirección borra el archivo al cerrar su hoja
        if let onShare = onShare {
            DispatchQueue.main.async {
                onShare(tempURL)
            }
            return
        }
        guard let rootVC = UIApplication.shared.topViewController() else {
            ArchivoParaCompartir.borrar(tempURL)
            return
        }
        #if !os(tvOS)
        let activityVC = UIActivityViewController(activityItems: [tempURL], applicationActivities: nil)
        activityVC.completionWithItemsHandler = { _, _, _, _ in ArchivoParaCompartir.borrar(tempURL) }
        if let popover = activityVC.popoverPresentationController {
            popover.sourceView = rootVC.view
            popover.sourceRect = rootVC.view.bounds
        }
        rootVC.present(activityVC, animated: true)
        #else
        TVWebFileTransferManager.shared.startExport(fileURL: tempURL, title: NSLocalizedString("Export Certificate", comment: ""), presentingVC: rootVC)
        #endif
    }
}
