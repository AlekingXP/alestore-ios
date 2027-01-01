//
//  SwapSignedAppOperation.swift
//  AleStore
//

import Foundation
import SideSign

/// Una app firmada y aprobada, con todo lo que hace falta para mandarla, instalarla y apuntarla.
struct SignedApp {
    enum Role { case backupApp, app }
    
    let signed: ALTApplication
    let target: ALTApplication?
    let profiles: [String: ALTProvisioningProfile]?
    let ipa: URL?
    let sendsIPA: Bool
    var report: Firma.Informe?
    let approved: Firma.Aprobada
}

/// El ayudante de respaldos y la app se firman los dos antes de tocar el teléfono, y esperan aquí su turno. Así, que una app no se pueda volver a firmar se sabe
/// cuando todavía está en su sitio, y al volver no hay nada que preguntar ni que pedirle a Apple.
final class SwapSignedAppOperation: BasePipelineOperation<InstallAppOperationContext, Void>, @unchecked Sendable {
    enum Action { case setAside, use(SignedApp.Role) }
    let action: Action
    
    init(_ action: Action, context: InstallAppOperationContext) throws {
        self.action = action
        try super.init(context: context)
    }
    
    override func execute(parentProgress: Progress?) async throws {
        debugLog("[SwapSignedAppOperation] execute() started: \(self.action)")
        try await super.executePreconditionCheck(parentProgress: parentProgress)
        switch self.action {
        case .setAside:
            let signed = try self.context.exigirAprobada()
            self.context.apartadas[self.context.firmaElRespaldo ? .backupApp : .app] = SignedApp(signed: signed, target: self.context.targetAppBundle, profiles: self.context.provisioningProfiles,
                                                                                                ipa: self.context.ipaFirmado, sendsIPA: self.context.seMandaElIPA, report: self.context.informeDeFirma, approved: self.context.aprobada!)
            (self.context.resignedAppBundle, self.context.aprobada, self.context.ipaFirmado, self.context.seMandaElIPA, self.context.informeDeFirma) = (nil, nil, nil, false, nil)
        case .use(let role):
            guard let x = self.context.apartadas[role] else { throw OperationError.invalidParameters("SwapSignedAppOperation: nothing was set aside for \(role)") }
            (self.context.resignedAppBundle, self.context.targetAppBundle, self.context.provisioningProfiles) = (x.signed, x.target, x.profiles)
            (self.context.aprobada, self.context.ipaFirmado, self.context.seMandaElIPA, self.context.informeDeFirma) = (x.approved, x.ipa, x.sendsIPA, x.report)
        }
        self.setProgress(100)
    }
}
