//
//  EmbedSigningCertOperation.swift
//  SideStore
//
//  Created by Magesh K on 8/5/26.
//  Copyright © 2026 SideStore. All rights reserved.
//

import Foundation
import SideSign

/// Antes de firmar: qué llave entra en la app. En casi todas, ninguna. La única que la lleva es una AleStore que va a quedar en otra carpeta.
final class EmbedSigningCertOperation: BasePipelineOperation<InstallAppOperationContext, Void>, @unchecked Sendable {
    override func execute(parentProgress: Progress?) async throws {
        let startTime = CFAbsoluteTimeGetCurrent()
        debugLog("[EmbedSigningCertOperation] execute() started")
        defer {
            let elapsed = CFAbsoluteTimeGetCurrent() - startTime
            debugLog("[EmbedSigningCertOperation] execute() took: \(String(format: "%.3fs", elapsed))")
        }
        try await super.executePreconditionCheck(parentProgress: parentProgress)
        
        guard let cert = self.context.targetSigningCertificate else {
            throw OperationError.invalidParameters("EmbedSigningCertOperation: No signing certificate found in context.")
        }
        guard let appBundle = self.context.targetAppBundle else {
            throw OperationError.invalidParameters("EmbedSigningCertOperation: targetAppBundle is missing in context.")
        }
        
        // Lo que va dentro de una app lo puede leer esa app. Se quita también de la copia guardada: si no, la revisión diría que la firma borró un archivo.
        try self.context.quitarLlaves(de: appBundle.fileURL)
        if let original = self.context.appOriginal { _ = try? Firma.quitarLlaves(de: original) }
        
        guard self.context.esAleStoreDeVerdad else {
            // iOS la tomaría por una actualización y arrancaría con el llavero y la carpeta de AleStore
            if self.context.ocupaElLugarDeAleStore {
                throw Firma.NoSePudo(codigo: "SIGN-001", detalle: "\(appBundle.name) no es AleStore y quedaría en su lugar, con tu cuenta y tu llave de firma.")
            }
            return
        }
        
        // En su misma carpeta iOS le conserva el llavero, y la llave ya está ahí. En otra, con otra cuenta, llega con el llavero vacío y Apple no deja bajar una
        // llave dos veces: sin esto habría que crear otro certificado.
        guard !self.context.ocupaElLugarDeAleStore else { return }
        self.context.apuntarAleStore()
        guard let clave = CertificateManager.shared.machineIdentifier(for: cert), let certificado = cert.data else {
            debugLog("[EmbedSigningCertOperation] Sin el dato con que se cifra, AleStore va sin llave: al entrar en la cuenta pedirá otro certificado.")
            return
        }
        // va cifrada con un dato que solo da Apple a quien entra en esa cuenta (CertificateProvisioningFlow)
        let p12 = try Firma.P12.cifrar(certificado: certificado, llave: cert.privateKey, clave: clave)
        try p12.write(to: appBundle.fileURL.appendingPathComponent("ALTCertificate.p12"), options: .atomic)
        debugLog("[EmbedSigningCertOperation] AleStore va a otra carpeta: lleva su llave cifrada.")
    }
}
