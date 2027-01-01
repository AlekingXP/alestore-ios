//
//  DeveloperServicesViewModel.swift
//  SideStore
//
//  Created by Magesh K on 2/9/26.
//  Copyright © 2026 SideStore. All rights reserved.
//

import SwiftUI
import SideSign

@MainActor
class DeveloperServicesViewModel: ObservableObject {
    enum PortalList: CaseIterable {
        case appIDs, profiles, appGroups, devices, certificates
    }

    @Published var appIDs: [ALTAppID] = []
    @Published var profiles: [ALTListedProvisioningProfile] = []
    @Published var appGroups: [ALTAppGroup] = []
    @Published var devices: [ALTDevice] = []
    @Published var certificates: [ALTX509Certificate] = []

    @Published var isLoading = false
    @Published var isActionLoading = false

    /// Por qué no salió lo último que se le pidió a Apple. Lo enseña la hoja abierta y, si no hay ninguna, la pantalla que está delante.
    @Published var errorMessage: String? = nil
    @Published var isSheetOpen = false

    /// Cada lista va por su cuenta. Que esté vacía no dice que no haya nada: puede que no se haya podido cargar.
    @Published private(set) var loadedLists: Set<PortalList> = []
    @Published private(set) var loadErrors: [PortalList: String] = [:]

    @Published var toastMessage: String = ""
    @Published var showToast = false

    @Published var team: ALTTeam?

    private var loadsInProgress = 0 {
        didSet { isLoading = loadsInProgress > 0 }
    }

    var isPaidAccount: Bool {
        guard let team = self.team else { return false }
        return team.isPaid
    }

    func showToastMessage(_ message: String) {
        self.toastMessage = message
        self.showToast = true
    }

    /// Con las palabras del aviso de siempre: qué pasó, qué hacer y de quién es.
    private func explain(_ error: Error) -> String {
        ErrorProcessing(.localizedDescription).getDescription(error: error as NSError)
    }

    private func isCancellation(_ error: Error) -> Bool {
        error is CancellationError || (error as? URLError)?.code == .cancelled
    }

    func loadAll(presentingViewController: UIViewController? = nil, isPullToRefresh: Bool = false) async {
        self.loadsInProgress += 1
        self.errorMessage = nil
        defer { self.loadsInProgress -= 1 }

        do {
            self.team = try await AuthManager.shared.getAuthenticatedTeam()
        } catch {
            debugLog("[DeveloperServices] loadAll failed: \(error)")
            guard !self.isCancellation(error) else { return }
            // sin cuenta no hay nada que pedir: a todas les pasa lo mismo
            let message = self.explain(error)
            for list in PortalList.allCases { self.loadErrors[list] = message }
            self.errorMessage = message
            return
        }

        async let appIDs: Void = self.fetchAppIDs()
        async let profiles: Void = self.fetchProfiles()
        async let groups: Void = self.fetchAppGroups()
        async let devices: Void = self.fetchDevices()
        async let certificates: Void = self.fetchCertificates()
        _ = await (appIDs, profiles, groups, devices, certificates)
    }

    private func load<Item>(_ list: PortalList, into keyPath: ReferenceWritableKeyPath<DeveloperServicesViewModel, [Item]>, name: (Item) -> String, _ fetch: () async throws -> [Item]) async {
        self.loadsInProgress += 1
        defer { self.loadsInProgress -= 1 }
        do {
            let items = try await fetch()
            self[keyPath: keyPath] = items.sorted { name($0).localizedCaseInsensitiveCompare(name($1)) == .orderedAscending }
            self.loadedLists.insert(list)
            self.loadErrors[list] = nil
        } catch {
            debugLog("[DeveloperServices] loading \(list) failed: \(error)")
            guard !self.isCancellation(error) else { return }
            let message = self.explain(error)
            self.loadErrors[list] = message
            // si ya había algo en la lista se queda, y el motivo no tendría dónde salir
            if !self[keyPath: keyPath].isEmpty { self.errorMessage = message }
        }
    }

    /// Una orden para Apple. Devuelve si salió; si no, el motivo queda en `errorMessage`.
    private func perform(_ action: String, _ work: () async throws -> String?) async -> Bool {
        self.isActionLoading = true
        self.errorMessage = nil
        defer { self.isActionLoading = false }
        do {
            if let done = try await work() { self.showToastMessage(done) }
            return true
        } catch {
            debugLog("[DeveloperServices] \(action) failed: \(error)")
            if !self.isCancellation(error) { self.errorMessage = self.explain(error) }
            return false
        }
    }

    func fetchCertificates(presentingViewController: UIViewController? = nil, isPullToRefresh: Bool = false) async {
        await self.load(.certificates, into: \.certificates, name: \.name) { try await DeveloperPortalProxy.shared.fetchCertificates() }
    }

    func revokeCertificate(_ certificate: ALTX509Certificate, presentingViewController: UIViewController? = nil) async -> Bool {
        await self.perform("revokeCertificate") {
            _ = try await DeveloperPortalProxy.shared.revokeCertificate(certificate)
            self.certificates.removeAll { $0.serialNumber == certificate.serialNumber }
            return String(format: NSLocalizedString("Revoked certificate “%@”", comment: ""), certificate.name)
        }
    }

    func fetchAppIDs(presentingViewController: UIViewController? = nil, isPullToRefresh: Bool = false) async {
        await self.load(.appIDs, into: \.appIDs, name: \.name) { try await DeveloperPortalProxy.shared.fetchAppIDs() }
    }

    func createAppID(name: String, bundleIdentifier: String, presentingViewController: UIViewController? = nil) async -> Bool {
        await self.perform("createAppID") {
            let newAppID = try await DeveloperPortalProxy.shared.addAppID(name: name, bundleIdentifier: bundleIdentifier)
            self.appIDs.append(newAppID)
            self.appIDs.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            return String(format: NSLocalizedString("Registered App ID “%@”", comment: ""), newAppID.name)
        }
    }

    func deleteAppID(_ appID: ALTAppID, presentingViewController: UIViewController? = nil) async -> Bool {
        await self.perform("deleteAppID") {
            _ = try await DeveloperPortalProxy.shared.deleteAppID(appID)
            self.appIDs.removeAll { $0.identifier == appID.identifier }
            return String(format: NSLocalizedString("Deleted App ID “%@”", comment: ""), appID.name)
        }
    }

    func updateAppGroups(for appID: ALTAppID, to selectedGroups: [ALTAppGroup], presentingViewController: UIViewController? = nil) async -> Bool {
        await self.perform("updateAppGroups") {
            let updated = try await DeveloperPortalProxy.shared.assignAppID(appID, to: selectedGroups)
            if let idx = self.appIDs.firstIndex(where: { $0.identifier == appID.identifier }) {
                self.appIDs[idx] = updated
            }
            return String(format: NSLocalizedString("Updated App Groups for “%@”", comment: ""), appID.name)
        }
    }

    func fetchProfiles(presentingViewController: UIViewController? = nil, isPullToRefresh: Bool = false) async {
        await self.load(.profiles, into: \.profiles, name: \.name) { try await DeveloperPortalProxy.shared.listProvisioningProfiles() }
    }

    func downloadProfile(for appID: ALTAppID, type: ALTProfileType? = nil, presentingViewController: UIViewController? = nil) async -> Bool {
        await self.perform("downloadProfile") {
            if let type = type {
                _ = try await DeveloperPortalProxy.shared.downloadProvisioningProfile(for: appID, type: type)
            } else {
                _ = try await DeveloperPortalProxy.shared.downloadProvisioningProfile(for: appID, deviceType: DeveloperPortalProxy.currentDeviceType)
            }
            await self.fetchProfiles(presentingViewController: presentingViewController)
            return String(format: NSLocalizedString("Profile generated for “%@”", comment: ""), appID.name)
        }
    }

    func createManualProfile(name: String, appID: ALTAppID, certificateIDs: [String], deviceIDs: [String], type: ALTProfileType = .iOS, presentingViewController: UIViewController? = nil) async -> Bool {
        await self.perform("createManualProfile") {
            _ = try await DeveloperPortalProxy.shared.createProvisioningProfile(name: name, appID: appID, certificateIDs: certificateIDs, deviceIDs: deviceIDs, type: type)
            await self.fetchProfiles(presentingViewController: presentingViewController)
            return String(format: NSLocalizedString("Created profile “%@”", comment: ""), name)
        }
    }

    func updateProfile(_ profile: ALTListedProvisioningProfile, name: String, appIDId: String, certificateIDs: [String], deviceIDs: [String], type: ALTProfileType? = nil, presentingViewController: UIViewController? = nil) async -> Bool {
        await self.perform("updateProfile") {
            let profileID = try self.identifier(of: profile)
            if let type = type {
                _ = try await DeveloperPortalProxy.shared.updateProvisioningProfile(
                    profileID: profileID,
                    name: name,
                    appIDId: appIDId,
                    certificateIDs: certificateIDs,
                    deviceIDs: deviceIDs,
                    type: type
                )
            } else {
                _ = try await DeveloperPortalProxy.shared.updateProvisioningProfile(
                    profileID: profileID,
                    name: name,
                    appIDId: appIDId,
                    certificateIDs: certificateIDs,
                    deviceIDs: deviceIDs
                )
            }
            await self.fetchProfiles(presentingViewController: presentingViewController)
            return String(format: NSLocalizedString("Updated profile “%@”", comment: ""), name)
        }
    }

    private func identifier(of profile: ALTListedProvisioningProfile) throws -> String {
        guard let identifier = profile.identifier else { throw DeveloperPortalError.provisioningProfileDoesNotExist(identifier: profile.uuid.uuidString) }
        return identifier
    }

    func downloadProfile(profile: ALTListedProvisioningProfile) async -> ALTProvisioningProfile? {
        var downloaded: ALTProvisioningProfile?
        _ = await self.perform("exportProfile") {
            downloaded = try await DeveloperPortalProxy.shared.downloadProvisioningProfile(profileID: try self.identifier(of: profile))
            return nil
        }
        return downloaded
    }

    func deleteProfile(_ profile: ALTListedProvisioningProfile, presentingViewController: UIViewController? = nil) async -> Bool {
        await self.perform("deleteProfile") {
            _ = try await DeveloperPortalProxy.shared.deleteProvisioningProfile(profileID: try self.identifier(of: profile))
            self.profiles.removeAll { $0.uuid == profile.uuid }
            return String(format: NSLocalizedString("Deleted profile “%@”", comment: ""), profile.name)
        }
    }

    func deleteAllProfiles(presentingViewController: UIViewController? = nil) async -> (deletedCount: Int, failedCount: Int) {
        self.isActionLoading = true
        self.errorMessage = nil
        defer { self.isActionLoading = false }

        var deleted = 0, failed = 0
        var lastError: Error?
        for profile in self.profiles {
            do {
                _ = try await DeveloperPortalProxy.shared.deleteProvisioningProfile(profileID: try self.identifier(of: profile))
                deleted += 1
            } catch {
                debugLog("[DeveloperServices] deleteProfile '\(profile.name)' failed: \(error)")
                failed += 1
                lastError = error
            }
        }
        await self.fetchProfiles(presentingViewController: presentingViewController)

        let done = String(format: NSLocalizedString("Profiles deleted: %lld.", comment: ""), Int64(deleted))
        if let lastError {
            // un aviso que se va solo no basta para decir que algunos siguen ahí
            self.errorMessage = [done, String(format: NSLocalizedString("Not deleted: %lld.", comment: ""), Int64(failed)), self.explain(lastError)].joined(separator: "\n")
        } else {
            self.showToastMessage(done)
        }
        return (deleted, failed)
    }

    func fetchAppGroups(presentingViewController: UIViewController? = nil, isPullToRefresh: Bool = false) async {
        await self.load(.appGroups, into: \.appGroups, name: \.name) { try await DeveloperPortalProxy.shared.fetchAppGroups() }
    }

    func createAppGroup(name: String, groupIdentifier: String, presentingViewController: UIViewController? = nil) async -> Bool {
        await self.perform("createAppGroup") {
            let newGroup = try await DeveloperPortalProxy.shared.addAppGroup(name: name, groupIdentifier: groupIdentifier)
            self.appGroups.append(newGroup)
            self.appGroups.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            return String(format: NSLocalizedString("Created App Group “%@”", comment: ""), newGroup.name)
        }
    }

    func deleteAppGroup(_ group: ALTAppGroup, presentingViewController: UIViewController? = nil) async -> Bool {
        await self.perform("deleteAppGroup") {
            _ = try await DeveloperPortalProxy.shared.deleteAppGroup(group)
            self.appGroups.removeAll { $0.identifier == group.identifier || $0.groupID == group.groupID }
            return String(format: NSLocalizedString("Deleted App Group “%@”", comment: ""), group.name)
        }
    }

    func updateAppGroup(_ group: ALTAppGroup, newName: String, presentingViewController: UIViewController? = nil) async -> Bool {
        await self.perform("updateAppGroup") {
            var target = group
            target.name = newName
            let updated = try await DeveloperPortalProxy.shared.updateAppGroup(target)
            if let idx = self.appGroups.firstIndex(where: { $0.identifier == group.identifier || $0.groupID == group.groupID }) {
                self.appGroups[idx] = updated
            }
            self.appGroups.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            return String(format: NSLocalizedString("Updated App Group “%@”", comment: ""), updated.name)
        }
    }

    func fetchDevices(presentingViewController: UIViewController? = nil, isPullToRefresh: Bool = false) async {
        await self.load(.devices, into: \.devices, name: \.name) { try await DeveloperPortalProxy.shared.fetchDevices(types: .all) }
    }

    func registerDevice(name: String, identifier: String, type: ALTDeviceType, presentingViewController: UIViewController? = nil) async -> Bool {
        await self.perform("registerDevice") {
            let newDev = try await DeveloperPortalProxy.shared.registerDevice(name: name, identifier: identifier, type: type)
            self.devices.append(newDev)
            self.devices.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            return String(format: NSLocalizedString("Registered device “%@”", comment: ""), newDev.name)
        }
    }

    func updateDevice(_ device: ALTDevice, newName: String, presentingViewController: UIViewController? = nil) async -> Bool {
        await self.perform("updateDevice") {
            var target = device
            target.name = newName
            let updated = try await DeveloperPortalProxy.shared.updateDevice(target)
            if let idx = self.devices.firstIndex(where: { $0.identifier == device.identifier }) {
                self.devices[idx] = updated
            }
            self.devices.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            return String(format: NSLocalizedString("The device is now called “%@”", comment: ""), updated.name)
        }
    }

    func disableDevice(_ device: ALTDevice, presentingViewController: UIViewController? = nil) async -> Bool {
        await self.perform("disableDevice") {
            let disabled = try await DeveloperPortalProxy.shared.disableDevice(device)
            if let idx = self.devices.firstIndex(where: { $0.identifier == device.identifier }) {
                self.devices[idx] = disabled
            }
            return String(format: NSLocalizedString("Disabled device “%@”", comment: ""), device.name)
        }
    }

    @discardableResult
    func deleteDevice(_ device: ALTDevice, presentingViewController: UIViewController? = nil) async -> Bool {
        await self.perform("deleteDevice") {
            _ = try await DeveloperPortalProxy.shared.deleteDevice(device)
            self.devices.removeAll { $0.identifier == device.identifier }
            return String(format: NSLocalizedString("Deleted device “%@”", comment: ""), device.name)
        }
    }
}
