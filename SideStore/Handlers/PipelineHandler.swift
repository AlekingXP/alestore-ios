//
//  PipelineHandler.swift
//  SideStore
//
//  Created by Magesh K on 8/9/26.
//  Copyright © 2026 SideStore. All rights reserved.
//

import UIKit
import SideSign

final class PipelineHandler: PipelineExecutionHandler, 
                             PreflightChecksHandler, 
                             EntitlementsReviewHandler, 
                             ExtensionRemovalHandler, 
                             UnsupportedVersionHandler, 
                             InstallAppHandler,
                             UserCustomizationHandler,
                             SigningHandler,
                             BackupHandler,
                             Sendable
{
    var preflightChecksHandler: PreflightChecksHandler { self }
    var entitlementsReviewHandler: EntitlementsReviewHandler { self }
    var extensionRemovalHandler: ExtensionRemovalHandler { self }
    var unsupportedVersionHandler: UnsupportedVersionHandler { self }
    var installAppHandler: InstallAppHandler { self }
    var userCustomizationHandler: UserCustomizationHandler { self }
    var signingHandler: SigningHandler { self }
    var backupHandler: BackupHandler { self }

    let isResignActive: Bool
    private let presenterProvider: PresenterProvider?
    
    init(
        isResignActive: Bool = false,
        presenterProvider: PresenterProvider? = nil
    ) {
        self.isResignActive = isResignActive
        self.presenterProvider = presenterProvider
    }

    @MainActor
    private var isPresenterAvailable: Bool {
        return self.activePresenter != nil
    }

    /// Lo que esté más arriba: con algo encima, el aviso no saldría y la operación se quedaría esperando una respuesta.
    @MainActor
    private var activePresenter: UIViewController? {
        var presenter = self.presenterProvider?()
        while let presented = presenter?.presentedViewController, !presented.isBeingDismissed { presenter = presented }
        return presenter
    }
    
    @MainActor
    func resolveBundleIDMismatch(targetID: String, activeEffectiveID: String) async -> Bool {
        guard let presenter = self.activePresenter else {
            return false
        }
        
        let title = NSLocalizedString("Bundle ID Mismatch", comment: "")
        let message = String(format: NSLocalizedString("The app you are installing has a bundle ID (%@) that does not match the active app (%@). Would you like to proceed?", comment: ""), targetID, activeEffectiveID)
        
        return await withCheckedContinuation { continuation in
            let alertController = UIAlertController(title: title, message: message, preferredStyle: .alert)
            alertController.addAction(UIAlertAction(title: UIAlertAction.cancel.title, style: UIAlertAction.cancel.style) { _ in
                continuation.resume(returning: false)
            })
            alertController.addAction(UIAlertAction(title: NSLocalizedString("Proceed", comment: ""), style: .default) { _ in
                continuation.resume(returning: true)
            })
            presenter.present(alertController, animated: true)
        }
    }

    @MainActor
    func confirmarAleStore(version: String, huella: String?, otra: Bool) async -> Bool {
        guard let presenter = self.activePresenter else { return false }

        let message = String(format: otra
            ? NSLocalizedString("This file says it is the other AleStore, %@. If you already have that one, this one takes its place and gets the Apple account, the signing key and the backups inside it. The AleStore you are using now is not touched.", comment: "")
            : NSLocalizedString("This file says it is AleStore %@, but it did not come from where AleStore is published. If you install it, it takes the place of AleStore and gets your Apple account, your signing key and your backups.", comment: ""), version)
        // en grupos de ocho: así se puede comparar con la que se publicó
        let grupos = huella.map { x in stride(from: 0, to: x.count, by: 8).map { String(x.dropFirst($0).prefix(8)) }.joined(separator: " ") }
        let compara = grupos.map { String(format: NSLocalizedString("Continue only if whoever gave it to you also gave you this SHA-256:\n%@", comment: ""), $0) }
            ?? NSLocalizedString("It is a folder, not a file, so there is no SHA-256 to compare it with.", comment: "")

        return await withCheckedContinuation { continuation in
            let title = otra ? NSLocalizedString("Install the other AleStore?", comment: "") : NSLocalizedString("Replace AleStore?", comment: "")
            let alertController = UIAlertController(title: title, message: message + "\n\n" + compara, preferredStyle: .alert)
            let cancelar = UIAlertAction(title: UIAlertAction.cancel.title, style: UIAlertAction.cancel.style) { _ in
                continuation.resume(returning: false)
            }
            alertController.addAction(cancelar)
            alertController.addAction(UIAlertAction(title: otra ? NSLocalizedString("Install It", comment: "") : NSLocalizedString("Replace AleStore", comment: ""), style: .destructive) { _ in
                continuation.resume(returning: true)
            })
            alertController.preferredAction = cancelar
            presenter.present(alertController, animated: true)
        }
    }

    @MainActor
    func resolveSourceMismatch(sourceID: String, packageID: String, appName: String) async -> SourceMismatchDecision? {
        guard let presenter = self.activePresenter else { return nil }
        let title = String(format: NSLocalizedString("“%@” is not the app the source announced", comment: ""), appName)
        let message = String(format: NSLocalizedString("The source says its identifier is “%@”, and the file says “%@”. It can be the same app under another name, or a different app.\n\nWith the source's identifier it updates the one you got from that source. With the file's identifier it is installed as a separate app.", comment: ""), sourceID, packageID)

        return await withCheckedContinuation { continuation in
            let alertController = UIAlertController(title: title, message: message, preferredStyle: .alert)
            alertController.addAction(UIAlertAction(title: NSLocalizedString("Use the Source's Identifier", comment: ""), style: .default) { _ in
                continuation.resume(returning: .keepSourceID)
            })
            alertController.addAction(UIAlertAction(title: NSLocalizedString("Use the File's Identifier", comment: ""), style: .default) { _ in
                continuation.resume(returning: .usePackageID)
            })
            alertController.addAction(UIAlertAction(title: UIAlertAction.cancel.title, style: UIAlertAction.cancel.style) { _ in
                continuation.resume(returning: .cancel)
            })
            presenter.present(alertController, animated: true)
        }
    }

    func removeUnusableParts(_ parts: [Firma.Analisis.Sobrante], from appName: String) async -> Bool? {
        guard await self.isPresenterAvailable else { return nil }
        // de cada parte, su nombre y por qué no se puede instalar
        let list = parts.map { part in
            let reasons = part.motivos.map(\.usuario).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
            return "\(part.parte.nombre): \(reasons.joined(separator: " "))"
        }
        let title = String(format: NSLocalizedString("Part of “%@” can't be installed", comment: ""), appName)
        let message = list.joined(separator: "\n\n") + "\n\n" + NSLocalizedString("The rest of the app can. Without that part you lose what it does, such as a widget or the keyboard.", comment: "")
        return await self.ask(title: title, message: message, yes: NSLocalizedString("Remove It and Continue", comment: ""), unattended: false)
    }

    @MainActor
    func reviewPermissions(_ permissions: [ALTEntitlement], for app: AppProtocol, mode: PermissionReviewMode) async throws {
        guard let presenter = self.activePresenter else {
            throw OperationError.invalidParameters("PipelineHandler: Cannot review permissions because presenting view controller is unavailable")
        }
        let reviewPermissionsViewController = ReviewPermissionsViewController(app: app, permissions: permissions, mode: mode)
        let navigationController = UINavigationController(rootViewController: reviewPermissionsViewController)
        
        defer {
            navigationController.dismiss(animated: true)
        }
        
        try await withCheckedThrowingContinuation { continuation in
            reviewPermissionsViewController.completionHandler = { result in
                continuation.resume(with: result)
            }
            
            presenter.present(navigationController, animated: true)
        }
    }
    
    @MainActor
    func selectAppExtensionsToRemove(
        appBundle: ALTApplication,
        localAppExtensions: [ALTApplication],
        excessExtensions: Set<ALTApplication>
    ) async throws -> ExtensionRemovalDecision {
        guard let presenter = self.activePresenter else {
            return .removeSelected(excessExtensions)
        }
        
        return try await withCheckedThrowingContinuation { continuation in
            let firstSentence: String
            if UserDefaults.standard.activeAppLimitIncludesExtensions {
                firstSentence = NSLocalizedString("Non-developer Apple IDs are limited to 3 active apps and app extensions.", comment: "")
            } else {
                firstSentence = NSLocalizedString("Non-developer Apple IDs are limited to creating 10 App IDs per week.", comment: "")
            }
            
            let message = firstSentence + " " + String(format: NSLocalizedString("%@ has %@ extension(s), such as widgets. Remove them so they don't count towards your limit? You would lose its widgets and the rest of what they do.", comment: ""), appBundle.name, String(appBundle.appExtensions.count))
            
            let alertController = UIAlertController(title: NSLocalizedString("App Contains Extensions", comment: ""), message: message, preferredStyle: .alert)
            alertController.addAction(UIAlertAction(title: UIAlertAction.cancel.title, style: UIAlertAction.cancel.style, handler: { _ in
                continuation.resume(throwing: OperationError.cancelled)
            }))
            alertController.addAction(UIAlertAction(title: NSLocalizedString("Keep App Extensions (Use Main Profile)", comment: ""), style: .default) { _ in
                continuation.resume(returning: .keepAll(useMainProfile: true))
            })
            alertController.addAction(UIAlertAction(title: NSLocalizedString("Keep App Extensions (Register App ID for Each Extension)", comment: ""), style: .default) { _ in
                continuation.resume(returning: .keepAll(useMainProfile: false))
            })
            alertController.addAction(UIAlertAction(title: NSLocalizedString("Remove App Extensions", comment: ""), style: .destructive) { _ in
                continuation.resume(returning: .removeAll)
            })
            
            alertController.addAction(UIAlertAction(title: NSLocalizedString("Choose App Extensions", comment: ""), style: .default) { _ in
                let popoverContentController = AppExtensionViewHostingController(extensions: appBundle.appExtensions) { selection in
                    continuation.resume(returning: .removeSelected(Set(selection)))
                }
                
                let suiview = popoverContentController.view!
                suiview.translatesAutoresizingMaskIntoConstraints = false
                #if !os(tvOS)
                popoverContentController.modalPresentationStyle = .popover
                
                if let popoverPresentationController = popoverContentController.popoverPresentationController {
                    popoverPresentationController.sourceView = presenter.view
                    popoverPresentationController.sourceRect = CGRect(x: 50, y: 50, width: 4, height: 4)
                    popoverPresentationController.delegate = popoverContentController
                    presenter.present(popoverContentController, animated: true)
                } else {
                    continuation.resume(throwing: OperationError.invalidParameters("RemoveAppExtensionsOperation: popoverContentController.popoverPresentationController is nil"))
                }
                #else
                popoverContentController.modalPresentationStyle = .blurOverFullScreen
                presenter.present(popoverContentController, animated: true)
                #endif
            })
            
            presenter.present(alertController, animated: true) {
                if presenter.presentedViewController == nil && !alertController.isViewLoaded {
                    let reason = NSLocalizedString("The question about the app's extensions could not be shown, maybe because you changed screens. Try again and stay in AleStore until it starts installing.", comment: "")
                    continuation.resume(throwing: OperationError.invalidParameters(reason))
                }
            }
        }
    }
    
    @MainActor
    func resolveUnsupportediOSVersion(errorDescription: String, appName: String, compatibleVersion: String) async throws -> Bool {
        guard let presenter = self.activePresenter else {
            return false
        }
        
        let title = NSLocalizedString("Unsupported iOS Version", comment: "")
        let message = errorDescription + "\n\n" + NSLocalizedString("Would you like to download the last version compatible with this device instead?", comment: "")
        
        return await withCheckedContinuation { continuation in
            let alertController = UIAlertController(title: title, message: message, preferredStyle: .alert)
            alertController.addAction(UIAlertAction(title: UIAlertAction.cancel.title, style: UIAlertAction.cancel.style) { _ in
                continuation.resume(returning: false)
            })
            alertController.addAction(UIAlertAction(title: String(format: NSLocalizedString("Download %@ %@", comment: ""), appName, compatibleVersion), style: .default) { _ in
                continuation.resume(returning: true)
            })
            presenter.present(alertController, animated: true)
        }
    }
    
    /// Pregunta con un sí o un no. Sin una pantalla delante contesta `unattended`.
    @MainActor
    private func ask(title: String, message: String, yes: String, unattended: Bool) async -> Bool {
        guard let presenter = self.activePresenter else { return unattended }
        return await withCheckedContinuation { continuation in
            let alertController = UIAlertController(title: title, message: message, preferredStyle: .alert)
            alertController.addAction(UIAlertAction(title: UIAlertAction.cancel.title, style: UIAlertAction.cancel.style) { _ in
                continuation.resume(returning: false)
            })
            alertController.addAction(UIAlertAction(title: yes, style: .default) { _ in
                continuation.resume(returning: true)
            })
            presenter.present(alertController, animated: true)
        }
    }

    func acceptLosses(_ losses: [String], appName: String) async -> Bool? {
        guard await self.isPresenterAvailable else { return nil }
        let title = String(format: NSLocalizedString("“%@” would work without some features", comment: ""), appName)
        let message = losses.joined(separator: "\n\n") + "\n\n" + NSLocalizedString("The rest of the app is signed and checked. Nothing has been installed yet.", comment: "")
        return await self.ask(title: title, message: message, yes: NSLocalizedString("Install Anyway", comment: ""), unattended: false)
    }

    func separateApp(appName: String) async -> Bool? {
        guard await self.isPresenterAvailable else { return nil }
        return await self.ask(title: String(format: NSLocalizedString("“%@” will be a separate app", comment: ""), appName),
                              message: NSLocalizedString("The one you have was signed with another Apple account. This one is installed next to it, without its data, and takes another place on your account. From then on, new versions are only offered for this one. To keep the one you have, sign in with the account that signed it.", comment: ""),
                              yes: NSLocalizedString("Install as a Separate App", comment: ""), unattended: false)
    }

    func continueWithoutFiles(_ files: String, appName: String, isRestoring: Bool) async -> Bool {
        let title = isRestoring
            ? String(format: NSLocalizedString("Part of the backup of “%@” cannot be restored", comment: ""), appName)
            : String(format: NSLocalizedString("Some files of “%@” cannot be backed up", comment: ""), appName)
        let question = isRestoring
            ? NSLocalizedString("You can restore everything else. The backup is kept.", comment: "")
            : NSLocalizedString("You can save everything else. The app and its data stay as they are.", comment: "")
        return await self.ask(title: title, message: files + "\n\n" + question, yes: NSLocalizedString("Continue Without Them", comment: ""), unattended: false)
    }

    func keepSharedFolders(appName: String, sharedWith others: [String], today: Date?, backup: Date?) async -> Bool {
        let names = ListFormatter.localizedString(byJoining: others)
        let title = others.isEmpty
            ? String(format: NSLocalizedString("“%@” shares data with another app", comment: ""), appName)
            : String(format: NSLocalizedString("“%1$@” shares data with %2$@", comment: ""), appName, names)
        var difference = NSLocalizedString("What they share is not the same today as in the backup.", comment: "")
        // lo de hoy puede ser lo más viejo de los dos
        if let today, let backup {
            let dates = [today, backup].map { DateFormatter.localizedString(from: $0, dateStyle: .medium, timeStyle: .short) }
            difference += " " + String(format: NSLocalizedString("Today's last changed on %1$@, and the backup's on %2$@.", comment: ""), dates[0], dates[1])
        }
        var message = [difference, NSLocalizedString("If you continue, it stays as it is today, and everything else goes back to the day of the backup. The backup is kept.", comment: "")]
        // con la otra fuera, esa carpeta es solo de esta app, y vuelve con lo demás
        if !others.isEmpty { message.append(String(format: NSLocalizedString("To bring back the backup's instead, cancel and deactivate %@ first.", comment: ""), names)) }
        return await self.ask(title: title, message: message.joined(separator: "\n\n"), yes: NSLocalizedString("Restore Everything Else", comment: ""), unattended: false)
    }

    /// Uno de antes vale: sin pantalla, sigue. Uno que no reconoce nunca se devuelve sin que la persona lo diga.
    func restoreUnknownBackup(_ origin: Respaldo.Origen, appName: String) async -> Bool {
        let text = TextosDeRespaldo.noEsSuyo(origin, appName)
        return await self.ask(title: text.titulo, message: text.mensaje, yes: NSLocalizedString("Use This Backup", comment: ""), unattended: origin != .deFuera)
    }

    func replaceCurrentData(appName: String) async -> Bool {
        await self.ask(title: String(format: NSLocalizedString("“%@” is still on this iPhone", comment: ""), appName),
                       message: NSLocalizedString("Activating it replaces the data it has today with the data in its backup, and today's data is lost. To keep what it has today, re-sign it instead of activating it.", comment: ""),
                       yes: NSLocalizedString("Use the Backup's Data", comment: ""), unattended: false)
    }

    func saveAsItIsToday(appName: String, doubt: DoubtAboutToday) async -> Bool {
        let title: String, message: String
        switch doubt {
        case .unfinishedRestore(let backupIsStillThere):
            title = NSLocalizedString("“%@” has an unfinished restore", comment: "")
            message = NSLocalizedString("It was cut short, and the app's data, or a folder it shares with another app, changed afterwards. If you continue, it is saved as it is today, and what was there before that restore is discarded.", comment: "") + " " + (backupIsStillThere
                ? NSLocalizedString("The backup you were restoring is kept.", comment: "")
                : NSLocalizedString("The backup you were restoring is no longer here.", comment: ""))
        case .mayBeEmpty:
            title = NSLocalizedString("Does “%@” have its data?", comment: "")
            message = NSLocalizedString("It was removed from this iPhone or installed again, and its backup may be the only copy of its data. Open the app and check. If its data is there, save it as it is today, and that backup is set aside without being deleted. If it is not, cancel and restore the backup first.", comment: "")
        }
        return await self.ask(title: String(format: title, appName), message: message, yes: NSLocalizedString("Save It as It Is Today", comment: ""), unattended: false)
    }

    func requestBackgroundSuspension() async {
        await withCheckedContinuation { continuation in
            Task { @MainActor in
                let alert = UIAlertController(
                    title: NSLocalizedString("Finish Installing AleStore", comment: ""),
                    message: NSLocalizedString("iOS can only replace AleStore while it is in the background. Tap Continue to go to the Home Screen, and open AleStore again in a few seconds.", comment: ""),
                    preferredStyle: .alert
                )
                alert.addAction(UIAlertAction(title: NSLocalizedString("Continue", comment: ""), style: .default, handler: { _ in
                    continuation.resume()
                }))
                
                let presenter = self.activePresenter
                                ?? UIApplication.shared.connectedScenes
                                    .compactMap { ($0 as? UIWindowScene)?.keyWindow }
                                    .first?.rootViewController
                                    
                if var topVC = presenter {
                    while let presented = topVC.presentedViewController {
                        topVC = presented
                    }
                    topVC.present(alert, animated: true)
                } else {
                    continuation.resume()
                }
            }
        }
    }
    
    func suspendToHomeScreen() async {
        await CellularRefreshManager.shared.turnOnDataIfNeeded()
        await MainActor.run {
            _ = UIApplication.shared.perform(#selector(NSXPCConnection.suspend))
        }
    }
    
    func isAppInForeground() async -> Bool {
        await MainActor.run {
            UIApplication.shared.applicationState == .active
        }
    }
    
    @MainActor
    func resolveInfoPlistCustomization(
        targets: [InfoPlistTarget],
        initialBundleID: String,
        appendTeamID: Bool,
        installedAppIdentities: [String: String],
        teamID: String
    ) async throws -> (modifiedPlists: [String: [String: any Sendable]], appendTeamID: Bool)? {
        debugLog("[PipelineHandler] resolveInfoPlistCustomization (targets: \(targets.count)): initialBundleID='\(initialBundleID)', teamID='\(teamID)', appendTeamID=\(appendTeamID)")
        guard let presenter = self.activePresenter else {
            debugLog("[PipelineHandler] resolveInfoPlistCustomization: activePresenter is nil!")
            var fallback: [String: [String: any Sendable]] = [:]
            for t in targets {
                fallback[t.id] = t.initialPlist
            }
            return (fallback, appendTeamID)
        }

        let result: (modifiedPlists: [String: [String: any Sendable]], appendTeamID: Bool)?
        if UserDefaults.standard.preferSheetForInfoPlistCustomization {
            result = await InfoPlistCustomizationSheetView.present(
                from: presenter,
                targets: targets,
                initialBundleID: initialBundleID,
                appendTeamID: appendTeamID,
                installedAppIdentities: installedAppIdentities,
                teamID: teamID
            )
        } else {
            result = await InfoPlistCustomizationView.present(
                from: presenter,
                targets: targets,
                initialBundleID: initialBundleID,
                appendTeamID: appendTeamID,
                installedAppIdentities: installedAppIdentities,
                teamID: teamID
            )
        }
        debugLog("[PipelineHandler] resolveInfoPlistCustomization result: \(result?.modifiedPlists.count ?? 0) target(s) returned, appendTeamID=\(result?.appendTeamID ?? false)")
        return result
    }

    @MainActor
    func resolveInfoPlistCustomization(
        initialPlist: [String: any Sendable],
        initialBundleID: String,
        appendTeamID: Bool,
        installedAppIdentities: [String: String],
        teamID: String
    ) async throws -> (modifiedPlist: [String: any Sendable], appendTeamID: Bool)? {
        let target = InfoPlistTarget(
            id: initialBundleID,
            name: (initialPlist["CFBundleDisplayName"] as? String) ?? (initialPlist["CFBundleName"] as? String) ?? initialBundleID,
            isExtension: false,
            initialPlist: initialPlist
        )
        guard let result = try await resolveInfoPlistCustomization(
            targets: [target],
            initialBundleID: initialBundleID,
            appendTeamID: appendTeamID,
            installedAppIdentities: installedAppIdentities,
            teamID: teamID
        ) else { return nil }
        let plist = result.modifiedPlists[initialBundleID] ?? initialPlist
        return (plist, result.appendTeamID)
    }


    @MainActor
    func resolveEntitlementsCustomization(
        targets: [EntitlementsTarget],
        teamType: ALTTeamType
    ) async throws -> [String: [String: any Sendable]]? {
        debugLog("[PipelineHandler] resolveEntitlementsCustomization: targets=\(targets.count), teamType=\(teamType.displayName)")
        guard let presenter = self.activePresenter else {
            debugLog("[PipelineHandler] resolveEntitlementsCustomization: activePresenter is nil!")
            var fallback: [String: [String: any Sendable]] = [:]
            for t in targets {
                fallback[t.id] = t.initialEntitlements
            }
            return fallback
        }

        let result: [String: [String: any Sendable]]?
        if UserDefaults.standard.preferSheetForEntitlementsCustomization {
            result = await EntitlementsCustomizationSheetView.present(
                from: presenter,
                targets: targets,
                teamType: teamType
            )
        } else {
            result = await EntitlementsCustomizationView.present(
                from: presenter,
                targets: targets,
                teamType: teamType
            )
        }
        debugLog("[PipelineHandler] resolveEntitlementsCustomization result: \(result?.count) target(s) returned")
        return result
    }

    @MainActor
    func resolveEntitlementsCustomization(
        initialEntitlements: [String: any Sendable],
        bundleID: String,
        teamType: ALTTeamType
    ) async throws -> [String: any Sendable]? {
        let target = EntitlementsTarget(
            id: bundleID,
            name: bundleID,
            isExtension: false,
            initialEntitlements: initialEntitlements
        )
        let result = try await resolveEntitlementsCustomization(targets: [target], teamType: teamType)
        return result?[bundleID]
    }

    @MainActor
    func resolveBundleIDOverride(initialBundleID: String) async throws -> (customID: String, appendTeamID: Bool)? {
        guard let presenter = self.activePresenter else {
            return (initialBundleID, true)
        }
        
        let titleText = NSLocalizedString("AppID Customization", comment: "")
        let messageText = NSLocalizedString("Customize the AppID if required and press 'Confirm' to proceed.", comment: "")
        
        let alert = UIAlertController(
            title: titleText,
            message: messageText,
            preferredStyle: .alert
        )
        
        let team = try await AuthManager.shared.getAuthenticatedTeam()
        debugLog("[PipelineHandler] resolveBundleIDOverride: initialBundleID='\(initialBundleID)', teamID='\(team.identifier)', isAuthenticated=\(AuthManager.shared.isAuthenticated)")
        let teamID = team.identifier
        guard !teamID.isEmpty else {
            debugLog("[PipelineHandler] resolveBundleIDOverride FAILED: teamID is empty")
            throw OperationError.invalidParameters("Active developer team identifier is empty.")
        }
        let cleanInitialID: String = {
            let trimmed = initialBundleID.trimmingCharacters(in: .whitespacesAndNewlines)
            let base: String
            if !teamID.isEmpty && trimmed.hasSuffix(".\(teamID)") {
                base = String(trimmed.dropLast((".\(teamID)").count))
            } else {
                base = trimmed
            }
            let sanitized = InfoPlistParser.sanitizeBundleID(base)
            verboseLog("[PipelineHandler] cleanInitialID: trimmed='\(trimmed)', base='\(base)', sanitized='\(sanitized)'")
            return sanitized
        }()

        let checkboxView = AppendTeamIDCheckboxView(isChecked: true, teamID: teamID)
        checkboxView.translatesAutoresizingMaskIntoConstraints = false

        alert.addTextField { textField in
            let initialText = !teamID.isEmpty ? "\(cleanInitialID).\(teamID)" : cleanInitialID
            verboseLog("[PipelineHandler] resolveBundleIDOverride: setting textField.text='\(initialText)'")
            textField.text = initialText
            textField.autocapitalizationType = .none
            textField.autocorrectionType = .no
            textField.clearButtonMode = .whileEditing
            checkboxView.attach(to: textField, teamID: teamID)
        }
        
        alert.addTextField { textField in
            textField.isUserInteractionEnabled = false
        }
        
        _ = alert.view
        if let tf1 = alert.textFields?.first, let tf1View = tf1.superview {
            tf1View.layer.cornerRadius = 20
            tf1View.layer.cornerCurve = .continuous
            tf1View.layer.maskedCorners = [
                .layerMinXMinYCorner,
                .layerMaxXMinYCorner,
                .layerMinXMaxYCorner,
                .layerMaxXMaxYCorner
            ]
            tf1View.layer.masksToBounds = true
            tf1View.clipsToBounds = true
            
            // Clear outer table grouping container so it doesn't draw flat bottom edges
            tf1View.superview?.backgroundColor = .clear
            tf1View.superview?.layer.borderWidth = 0
            tf1View.superview?.layer.borderColor = UIColor.clear.cgColor
        }
        
        if (alert.textFields?.count ?? 0) >= 2,
           let tf1 = alert.textFields?.first,
           let tf2 = alert.textFields?[1],
           let container = tf2.superview {
            tf2.isHidden = true
            container.backgroundColor = .clear
            container.layer.borderWidth = 0
            container.layer.borderColor = UIColor.clear.cgColor
            
            for subview in container.subviews where subview !== checkboxView && subview !== tf2 {
                subview.isHidden = true
                subview.alpha = 0
            }
            
            container.addSubview(checkboxView)
            NSLayoutConstraint.activate([
                checkboxView.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 16),
                checkboxView.trailingAnchor.constraint(lessThanOrEqualTo: container.trailingAnchor, constant: -16),
                checkboxView.centerYAnchor.constraint(equalTo: container.centerYAnchor)
            ])
        }
        
        return await withCheckedContinuation { continuation in
            let okAction = UIAlertAction(title: NSLocalizedString("Confirm", comment: ""), style: .default) { _ in
                let baseID = checkboxView.cleanBaseID()
                let customID = InfoPlistParser.sanitizeBundleID(!baseID.isEmpty ? baseID : cleanInitialID)
                let appendTeamID = checkboxView.isChecked
                debugLog("[PipelineHandler] resolveBundleIDOverride confirmed: baseID='\(baseID)', customID='\(customID)', appendTeamID=\(appendTeamID)")
                continuation.resume(returning: (customID, appendTeamID))
            }
            
            let cancelAction = UIAlertAction(title: NSLocalizedString("Cancel", comment: ""), style: .cancel) { _ in
                continuation.resume(returning: nil)
            }
            alert.addAction(cancelAction)
            alert.addAction(okAction)
            presenter.present(alert, animated: true)
        }
    }


    @MainActor
    func resolveAppGroupMismatch(originalGroup: String, correctedGroup: String) async throws -> AppGroupResolution {
        guard let presenter = self.activePresenter else {
            return .correctAndProceed(correctedGroup)
        }
        
        let title = NSLocalizedString("App Group Discrepancy", comment: "")
        let message = String(format: NSLocalizedString("The app group '%@' does not match the app's bundle ID casing. Would you like to correct it to '%@'?", comment: ""), originalGroup, correctedGroup)
        
        return await withCheckedContinuation { continuation in
            let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
            
            alert.addAction(UIAlertAction(title: NSLocalizedString("Correct & Proceed", comment: ""), style: .default) { _ in
                continuation.resume(returning: .correctAndProceed(correctedGroup))
            })
            
            alert.addAction(UIAlertAction(title: NSLocalizedString("Keep Original", comment: ""), style: .destructive) { _ in
                continuation.resume(returning: .keepOriginal(originalGroup))
            })
            
            alert.addAction(UIAlertAction(title: UIAlertAction.cancel.title, style: .cancel) { _ in
                continuation.resume(returning: .keepOriginal(originalGroup))
            })
            
            presenter.present(alert, animated: true)
        }
    }

    @MainActor
    func resolveAppIconCustomization(appName: String) async throws -> URL? {
        guard let presenter = self.activePresenter else {
            return nil
        }

        return try await withCheckedThrowingContinuation { continuation in
            let title = NSLocalizedString("Customize App Icon", comment: "")
            let message = String(format: NSLocalizedString("Would you like to choose a custom icon for '%@' or keep the original icon?", comment: ""), appName)

            let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)

            alert.addAction(UIAlertAction(title: NSLocalizedString("Choose from Photos", comment: ""), style: .default) { _ in
                #if !os(tvOS)
                let pickerDelegate = ImagePickerDelegateHandler { image in
                    guard let image = image,
                          let icon = image.resizing(toFill: CGSize(width: 256, height: 256)),
                          let iconData = icon.pngData() else {
                        continuation.resume(returning: nil)
                        return
                    }
                    let tempURL = FileManager.default.temporaryDirectory.appendingPathComponent("CustomIcon_\(UUID().uuidString).png")
                    do {
                        try iconData.write(to: tempURL, options: .atomic)
                        continuation.resume(returning: tempURL)
                    } catch {
                        continuation.resume(throwing: error)
                    }
                } onCancel: {
                    continuation.resume(returning: nil)
                }

                let imagePicker = UIImagePickerController()
                imagePicker.allowsEditing = true
                imagePicker.delegate = pickerDelegate
                objc_setAssociatedObject(imagePicker, "pickerDelegate", pickerDelegate, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
                presenter.present(imagePicker, animated: true)
                #else
                TVWebFileTransferManager.shared.startImport(
                    acceptedExtensions: ["png", "jpg", "jpeg"],
                    title: NSLocalizedString("Upload Custom App Icon", comment: ""),
                    presentingVC: presenter
                ) { fileURL in
                    guard let fileURL = fileURL,
                          let data = try? Data(contentsOf: fileURL),
                          let image = UIImage(data: data),
                          let icon = image.resizing(toFill: CGSize(width: 256, height: 256)),
                          let iconData = icon.pngData() else {
                        continuation.resume(returning: nil)
                        return
                    }
                    let tempURL = FileManager.default.temporaryDirectory.appendingPathComponent("CustomIcon_\(UUID().uuidString).png")
                    do {
                        try iconData.write(to: tempURL, options: .atomic)
                        continuation.resume(returning: tempURL)
                    } catch {
                        continuation.resume(throwing: error)
                    }
                }
                #endif
            })

            alert.addAction(UIAlertAction(title: NSLocalizedString("Keep Original Icon", comment: ""), style: .default) { _ in
                continuation.resume(returning: nil)
            })

            alert.addAction(UIAlertAction(title: UIAlertAction.cancel.title, style: .cancel) { _ in
                continuation.resume(throwing: OperationError.cancelled)
            })

            presenter.present(alert, animated: true)
        }
    }

    @MainActor
    func resolveProvisioningProfileCustomization(appName: String, bundleID: String) async throws -> ProfileCustomizationChoice? {
        guard let presenter = self.activePresenter else {
            return .defaultProfile
        }

        let allProfiles = ProfileManager.shared.getAllLocalProfiles()
        guard !allProfiles.isEmpty else {
            return .defaultProfile
        }

        return try await withCheckedThrowingContinuation { continuation in
            let title = NSLocalizedString("Select Provisioning Profile", comment: "")
            let message = String(format: NSLocalizedString("Choose a provisioning profile for '%@' (%@), or use the default automatic profile.", comment: ""), appName, bundleID)

            let alert = UIAlertController(title: title, message: message, preferredStyle: .actionSheet)

            alert.addAction(UIAlertAction(title: NSLocalizedString("Default (Automatic Team Profile)", comment: ""), style: .default) { _ in
                continuation.resume(returning: .defaultProfile)
            })

            let formatter = DateFormatter()
            formatter.dateStyle = .short
            formatter.timeStyle = .none

            for profile in allProfiles {
                let isReady = ProfileManager.shared.isProfileReadyToSign(profile)
                let date = formatter.string(from: profile.expirationDate)
                let state = profile.expirationDate < Date()
                    ? String(format: NSLocalizedString("expired on %@", comment: ""), date)
                    : String(format: isReady ? NSLocalizedString("valid until %@", comment: "") : NSLocalizedString("without its signing key, until %@", comment: ""), date)
                let profileTitle = "\(profile.name) (\(state))"

                alert.addAction(UIAlertAction(title: profileTitle, style: .default) { _ in
                    continuation.resume(returning: .profile(profile))
                })
            }

            alert.addAction(UIAlertAction(title: UIAlertAction.cancel.title, style: .cancel) { _ in
                continuation.resume(throwing: OperationError.cancelled)
            })

            #if !os(tvOS)
            if let popover = alert.popoverPresentationController {
                popover.sourceView = presenter.view
                popover.sourceRect = CGRect(x: presenter.view.bounds.midX, y: presenter.view.bounds.midY, width: 0, height: 0)
                popover.permittedArrowDirections = []
            }
            #endif

            presenter.present(alert, animated: true)
        }
    }
}

private final class ImagePickerDelegateHandler: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
    let onSelect: (UIImage?) -> Void
    let onCancel: () -> Void

    init(onSelect: @escaping (UIImage?) -> Void, onCancel: @escaping () -> Void) {
        self.onSelect = onSelect
        self.onCancel = onCancel
    }

    func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey : Any]) {
        let image = (info[.editedImage] as? UIImage) ?? (info[.originalImage] as? UIImage)
        picker.dismiss(animated: true) {
            self.onSelect(image)
        }
    }

    func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
        picker.dismiss(animated: true) {
            self.onCancel()
        }
    }
}
