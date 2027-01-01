//
//  AnalizarPaqueteOperation.swift
//  AleStore
//

import Foundation
import SideSign

/// Mira la app recién abierta antes de pedirle nada a Apple: cada identificador que se pide para una que no va a abrir es uno menos de los de la semana.
final class AnalizarPaqueteOperation: BasePipelineOperation<InstallAppOperationContext, Firma.Analisis>, @unchecked Sendable {

    override func execute(parentProgress: Progress?) async throws -> Firma.Analisis {
        let startTime = CFAbsoluteTimeGetCurrent()
        debugLog("[AnalizarPaqueteOperation] execute() started")
        defer {
            let elapsed = CFAbsoluteTimeGetCurrent() - startTime
            debugLog("[AnalizarPaqueteOperation] execute() took: \(String(format: "%.3fs", elapsed))")
        }
        try await super.executePreconditionCheck(parentProgress: parentProgress)
        self.setProgress(10)

        guard let app = self.context.targetAppBundle else {
            throw OperationError.invalidParameters("AnalizarPaqueteOperation: context.targetAppBundle is nil")
        }

        let version = ProcessInfo.processInfo.operatingSystemVersion
        let iOS = UserDefaults.standard.isiOSVersionVerificationEnabled ? "\(version.majorVersion).\(version.minorVersion).\(version.patchVersion)" : nil
        var analisis = Firma.analizar(app.fileURL, iOS: iOS)
        self.setProgress(60)
        debugLog("[AnalizarPaqueteOperation] \(app.bundleIdentifier): \(analisis.clasificacion.rawValue), \(analisis.partes.count) partes, \(analisis.hallazgos.map(\.codigo))")
        if let impide = analisis.impide { throw impide }

        if !analisis.sobrantes.isEmpty {
            try await self.quitar(analisis.sobrantes, de: app)
            self.context.targetAppBundle = ALTApplication(fileURL: app.fileURL)
            analisis = Firma.analizar(app.fileURL, iOS: iOS)
            if let impide = analisis.impide ?? analisis.sobrantes.first.map({ Self.noSirve($0) }) { throw impide }
        }

        // la app de dentro la cuenta el informe cuando revisa lo firmado, y la llave, quien la quita
        for x in analisis.hallazgos where !["IPA-005", "CERT-004"].contains(x.codigo) { self.context.registroDeFirma.anotar(x) }
        self.setProgress(100)
        return analisis
    }

    /// Una parte que estropea la instalación se puede quitar, y el resto de la app sirve. Se pregunta, salvo que la persona ya haya dicho en sus ajustes que las
    /// quiere quitar todas.
    private func quitar(_ sobrantes: [Firma.Analisis.Sobrante], de app: ALTApplication) async throws {
        let porAjuste = UserDefaults.standard.customizeAppExtensions == .removeAll && sobrantes.allSatisfy { $0.parte.tipo == "extension" }
        if !porAjuste {
            guard let acepta = await self.context.handler.extensionRemovalHandler.removeUnusableParts(sobrantes, from: app.name) else { throw Self.noSirve(sobrantes[0]) }
            guard acepta else { throw OperationError.cancelled }
        }
        for x in sobrantes {
            debugLog("[AnalizarPaqueteOperation] Quitando \(x.parte.ruta)")
            try FileManager.default.removeItem(at: app.fileURL.appendingPathComponent(x.parte.ruta))
            let motivo = x.motivos.map(\.usuario).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }.joined(separator: " ")
            self.context.registroDeFirma.quitada(x.parte.ruta, Firma.Hallazgo("IPA-004", parte: x.parte.ruta, detalle: "\(x.parte.nombre). \(motivo) \(porAjuste ? "Lo pide tu ajuste «Customize Extensions»." : "Se decidió al instalar.")"))
        }
    }

    private static func noSirve(_ x: Firma.Analisis.Sobrante) -> Firma.NoSePudo {
        let motivo = x.motivos[0]
        return Firma.NoSePudo(codigo: motivo.codigo, detalle: "\(motivo.detalle) Sin esa parte, la app se puede instalar.")
    }
}
