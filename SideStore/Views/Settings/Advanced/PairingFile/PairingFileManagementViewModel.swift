//
//  PairingFileManagementViewModel.swift
//  SideStore
//
//  Created by Magesh K on 20/09/26.
//  Copyright © 2026 SideStore. All rights reserved.
//

import Foundation
import UIKit
import SwiftUI
import Combine
import UniformTypeIdentifiers
import MinimuxerCommon

extension PairingProtocol {
    /// Cómo se le dice a la persona: `rawValue` es el nombre interno.
    var shownName: String {
        switch self {
        case .rppairing: return NSLocalizedString("remote pairing", comment: "")
        case .lockdown: return NSLocalizedString("cable pairing", comment: "")
        case .unknown: return NSLocalizedString("unknown pairing", comment: "")
        }
    }
}

@MainActor
public final class PairingFileManagementViewModel: ObservableObject {
    public enum ActiveAlert: Identifiable {
        case deleteConfirmation(PairingProtocol)
        case resetConfirmation
        case resetCompleted
        case importError(String)

        public var id: String {
            switch self {
            case .deleteConfirmation(let p): return "delete_\(p.rawValue)"
            case .resetConfirmation: return "reset"
            case .resetCompleted: return "resetCompleted"
            case .importError(let msg): return "importError_\(msg)"
            }
        }
    }

    @Published public var activeProtocol: PairingProtocol = .unknown
    @Published public var preferredProtocol: PairingProtocol? = nil
    @Published public var isGlobalHideActive: Bool = true
    @Published public var revealedFieldKeys: Set<String> = []
    @Published public var showFileImporter: Bool = false
    @Published public var targetImportMode: PairingProtocol? = nil
    @Published public var activeAlert: ActiveAlert? = nil
    @Published public var isActivating: Bool = false
    /// Cuántos dejó en Archivos el emparejamiento sin cable de las versiones de antes.
    @Published public var wirelessLeftovers: Int = 0

    public let supportedProtocols: [PairingProtocol] = [.lockdown, .rppairing]

    public var allowedPairingTypes: [UTType] {
        PairingFileManager.supportedContentTypes
    }

    public init() {
        refresh()
    }

    public func refresh() {
        activeProtocol = PairingFileManager.shared.activeProtocol
        preferredProtocol = PairingFileManager.shared.preferredProtocol
        wirelessLeftovers = PairingFileManager.shared.forgottenWirelessFiles.count
    }

    public func deleteWirelessLeftovers() {
        PairingFileManager.shared.deleteForgottenWirelessFiles()
        refresh()
    }

    /// Usa enseguida el emparejamiento recién elegido, sin cerrar la app.
    private func connect() {
        refresh()
        Task {
            await AppBootManager.shared.resumeIfNeeded()
            refresh()
        }
    }

    public func toggleGlobalHide() {
        isGlobalHideActive.toggle()
        if isGlobalHideActive {
            revealedFieldKeys.removeAll()
        }
    }

    public func toggleReveal(for fieldKey: String) {
        if revealedFieldKeys.contains(fieldKey) {
            revealedFieldKeys.remove(fieldKey)
        } else {
            revealedFieldKeys.insert(fieldKey)
        }
    }

    public func promptImport(for mode: PairingProtocol) {
        targetImportMode = mode
        showFileImporter = true
    }

    public func handleImportResult(_ result: Result<URL, Error>) {
        switch result {
        case .success(let url):
            guard let (_, parsed) = try? PairingFileManager.shared.inspectPairingFile(from: url) else {
                do {
                    try PairingFileManager.shared.importPairingFile(from: url, preferred: targetImportMode)
                    targetImportMode = nil
                    connect()
                } catch {
                    activeAlert = .importError(String(format: NSLocalizedString("The pairing file wasn't imported: %@", comment: ""), error.localizedDescription))
                }
                return
            }

            let savedPref = preferredProtocol ?? targetImportMode
            if let saved = savedPref, parsed.mode != saved {
                presentProtocolMismatchAlert(saved: saved, provided: parsed.mode, url: url)
                return
            }

            do {
                try PairingFileManager.shared.importPairingFile(from: url, preferred: parsed.mode)
                targetImportMode = nil
                connect()
            } catch {
                activeAlert = .importError(String(format: NSLocalizedString("The pairing file wasn't imported: %@", comment: ""), error.localizedDescription))
            }
        case .failure(let error):
            activeAlert = .importError(error.localizedDescription)
        }
    }

    public func confirmProtocolMismatch(url: URL, newProtocol: PairingProtocol) {
        do {
            PairingFileManager.shared.preferredProtocol = newProtocol
            try PairingFileManager.shared.importPairingFile(from: url, preferred: newProtocol)
            targetImportMode = nil
            connect()
        } catch {
            activeAlert = .importError(String(format: NSLocalizedString("The pairing file wasn't imported: %@", comment: ""), error.localizedDescription))
        }
    }

    public func importOnly(url: URL, mode: PairingProtocol) {
        do {
            try PairingFileManager.shared.importPairingFile(from: url, preferred: mode)
            targetImportMode = nil
            connect()
        } catch {
            activeAlert = .importError(String(format: NSLocalizedString("The pairing file wasn't imported: %@", comment: ""), error.localizedDescription))
        }
    }

    @MainActor
    public func presentProtocolMismatchAlert(
        saved: PairingProtocol,
        provided: PairingProtocol,
        url: URL
    ) {
        guard let topVC = UIApplication.shared.topViewController() else { return }

        let title = NSLocalizedString("Protocol Mismatch", comment: "")
        let message = String(
            format: NSLocalizedString(
                "Your saved preference is **%@**, but the provided pairing file is **%@**.\n\nDo you want to switch and accept **%@** as your preferred protocol, or load it without changing your preference?",
                comment: ""
            ),
            saved.shownName,
            provided.shownName,
            provided.shownName
        )

        let alert = UIAlertController(title: title, message: nil, preferredStyle: .alert)
        alert.setMarkdownMessage(message)

        alert.addAction(UIAlertAction(
            title: String(format: NSLocalizedString("Switch to %@", comment: ""), provided.shownName),
            style: .default
        ) { [weak self] _ in
            self?.confirmProtocolMismatch(url: url, newProtocol: provided)
        })

        alert.addAction(UIAlertAction(
            title: NSLocalizedString("Load Only", comment: ""),
            style: .default
        ) { [weak self] _ in
            self?.importOnly(url: url, mode: provided)
        })

        alert.addAction(UIAlertAction(
            title: NSLocalizedString("Cancel", comment: ""),
            style: .cancel
        ) { [weak self] _ in
            self?.targetImportMode = nil
        })

        topVC.present(alert, animated: true)
    }

    public func activate(proto: PairingProtocol) async {
        isActivating = true
        defer { isActivating = false }
        do {
            try await minimuxerSwitchPairingProtocol(to: proto)
            refresh()
        } catch {
            debugLog("[PairingFileManagementViewModel] Failed to activate \(proto.rawValue): \(error)")
            activeAlert = .importError(String(format: NSLocalizedString("The change of pairing couldn't be made: %@", comment: ""), error.localizedDescription))
            refresh()
        }
    }

    public func setPreferred(proto: PairingProtocol) {
        PairingFileManager.shared.preferredProtocol = proto
        refresh()
    }

    public func clearPreferred() {
        PairingFileManager.shared.preferredProtocol = nil
        refresh()
    }

    public func confirmDelete(for proto: PairingProtocol) {
        activeAlert = .deleteConfirmation(proto)
    }

    public func deletePairingFile(for proto: PairingProtocol) {
        PairingFileManager.shared.deletePairingFile(for: proto)
        refresh()
    }

    public func confirmReset() {
        activeAlert = .resetConfirmation
    }

    public func resetAllPairingFiles() {
        PairingFileManager.shared.resetAllPairingFiles()
        refresh()
        activeAlert = .resetCompleted
    }
}
