//
//  ProfilePortalDetailView.swift
//  SideStore
//
//  Created by Magesh K on 2/9/26.
//  Copyright © 2026 SideStore. All rights reserved.
//

import SwiftUI
import SideSign

struct ProfilePortalDetailView: View {
    let profile: ALTListedProvisioningProfile
    @ObservedObject var viewModel: DeveloperServicesViewModel
    weak var presentingViewController: UIViewController?
    @Environment(\.presentationMode) var presentationMode

    @State private var editedName: String = ""
    @State private var selectedAppIDId: String = ""
    @State private var selectedCertificateIDs: Set<String> = []
    /// Con cuáles se abrió: Apple no dice cuáles lleva el perfil, y sin esto no se sabía si la persona había tocado alguno.
    @State private var initialCertificateIDs: Set<String> = []
    @State private var selectedDeviceIDs: Set<String> = []

    @State private var customCertInput: String = ""
    @State private var customDeviceInput: String = ""

    @State private var showDeleteAlert = false
    @State private var exportProfileURL: URL? = nil

    private var isExpired: Bool {
        profile.dateExpire < Date()
    }

    private var hasChanges: Bool {
        let nameChanged = !editedName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && editedName != profile.name
        let originalAppID = profile.appId?.appIdId ?? profile.appId?.identifier ?? ""
        let appIDChanged = !selectedAppIDId.isEmpty && selectedAppIDId != originalAppID
        let originalDevices = Set(profile.deviceIds ?? [])
        let devicesChanged = selectedDeviceIDs != originalDevices
        let certificatesChanged = selectedCertificateIDs != initialCertificateIDs
        return nameChanged || appIDChanged || devicesChanged || certificatesChanged
    }

    /// Los de la App Store no llevan aparatos: valen para todos.
    private var needsDevices: Bool {
        (profile.profileType ?? .iOS).acceptedDeviceTypes != ALTDeviceType.none
    }

    private var canSave: Bool {
        !editedName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        !selectedAppIDId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        !selectedCertificateIDs.isEmpty &&
        (!selectedDeviceIDs.isEmpty || !needsDevices)
    }

    var body: some View {
        List {
            SeccionDeAjustes(titulo: "Profile Name") {
                TextField("Profile Name", text: $editedName, prompt: .ejemplo("Profile Name"))
            }

            information

            SeccionDeAjustes(titulo: "App ID", nota: "Choose one from your account, or write its 10-character ID.") {
                if !viewModel.appIDs.isEmpty {
                    Picker("App ID", selection: $selectedAppIDId) {
                        Text("Choose App ID").tag("")
                        ForEach(viewModel.appIDs, id: \.identifier) { appID in
                            Text(verbatim: "\(appID.name) (\(appID.bundleIdentifier))").tag(appID.identifier)
                        }
                    }
                }

                TextField("App ID Identifier (e.g. R7V954WR9W)", text: $selectedAppIDId, prompt: .ejemplo("App ID Identifier (e.g. R7V954WR9W)"))
                    .font(.system(.subheadline, design: .monospaced))
                    .disableAutocorrection(true)
            }

            certificates
            devices

            if hasChanges {
                SeccionDeAjustes(nota: canSave ? "Apple makes the profile again with these changes." : "It needs a name, an App ID, a certificate and a device.") {
                    BotonDeFila(texto: "Save Changes", icono: "arrow.triangle.2.circlepath", trabajando: viewModel.isActionLoading) {
                        Task { await save() }
                    }
                    .disabled(!canSave)
                }
            }

            SeccionDeAjustes {
                BotonDeFila(texto: "Download Profile (.mobileprovision)", icono: "arrow.down.doc", trabajando: viewModel.isActionLoading) {
                    Task { await download() }
                }

                BotonDeFila(texto: "Delete Profile", icono: "trash", color: .mal, trabajando: viewModel.isActionLoading) {
                    showDeleteAlert = true
                }
            }
        }
        #if !os(tvOS)
        .listStyle(InsetGroupedListStyle())
        #else
        .listStyle(GroupedListStyle())
        #endif
        .navigationTitle(Text(verbatim: profile.name))
        .refreshable {
            await viewModel.fetchProfiles(presentingViewController: presentingViewController, isPullToRefresh: true)
        }
        .onAppear(perform: fill)
        .onChange(of: viewModel.loadedLists) { _ in fill() }
        .alert(isPresented: $showDeleteAlert) {
            Alert(
                title: Text("Delete Provisioning Profile?"),
                message: Text("“\(profile.name)” will be deleted from your Apple account. This can't be undone."),
                primaryButton: .destructive(Text("Delete")) {
                    Task {
                        let success = await viewModel.deleteProfile(profile, presentingViewController: presentingViewController)
                        if success {
                            presentationMode.wrappedValue.dismiss()
                        }
                    }
                },
                secondaryButton: .cancel(Text("Cancel"))
            )
        }
        .pantallaDelPortal(viewModel)
        .sheet(isPresented: Binding<Bool>(
            get: { exportProfileURL != nil },
            set: { if !$0 { exportProfileURL = nil } }
        )) {
            if let url = exportProfileURL {
                ActivityViewController(activityItems: [url])
            }
        }
    }

    private var status: String {
        if isExpired { return NSLocalizedString("Out of date", comment: "") }
        switch profile.status {
        case "Active"?, nil: return NSLocalizedString("Valid", comment: "")
        case "Invalid"?: return NSLocalizedString("Not valid", comment: "")
        case let other?: return other
        }
    }

    private var information: some View {
        SeccionDeAjustes(titulo: "Profile Information") {
            InfoRow(label: "Status", value: status, valueColor: isExpired ? .mal : .primary)
            InfoRow(label: "Expiration Date", value: formatDate(profile.dateExpire), valueColor: isExpired ? .mal : .primary)
            if let profType = profile.profileType {
                InfoRow(label: "Type", value: NSLocalizedString(profType.displayName, comment: ""))
            } else if let rawType = profile.type {
                InfoRow(label: "Type", value: rawType)
            }
            if let isTeam = profile.isTeamProfile {
                InfoRow(label: "Managed By", value: isTeam ? NSLocalizedString("Made by Xcode", comment: "") : NSLocalizedString("Made by hand", comment: ""))
            }
            if let identifier = profile.identifier {
                InfoRow(label: "Identifier", value: identifier)
            }
            InfoRow(label: "UUID", value: profile.uuid.uuidString)
        }
    }

    private var certificates: some View {
        SeccionDeAjustes(titulo: "Certificates (\(selectedCertificateIDs.count))", nota: "Apple doesn't say which ones the profile has. When you save, it keeps the ticked ones.") {
            if viewModel.certificates.isEmpty {
                FilaSinLista(cargando: viewModel.isLoading, motivo: viewModel.loadErrors[.certificates], vacia: "There are no certificates in this account.") {
                    await viewModel.fetchCertificates(presentingViewController: presentingViewController)
                }
            } else {
                ForEach(viewModel.certificates, id: \.serialNumber) { cert in
                    let certID = cert.identifier ?? cert.serialNumber
                    FilaDeCertificado(certificado: cert, marcado: selectedCertificateIDs.contains(certID)) {
                        if selectedCertificateIDs.contains(certID) {
                            selectedCertificateIDs.remove(certID)
                        } else {
                            selectedCertificateIDs.insert(certID)
                        }
                    }
                }
            }

            FilaParaEscribir(texto: "Add another certificate by its ID", valor: $customCertInput) { selectedCertificateIDs.insert($0) }
        }
    }

    private var devices: some View {
        SeccionDeAjustes(titulo: "Devices (\(selectedDeviceIDs.count))", nota: "The apps signed with this profile only open on the ticked devices.") {
            if viewModel.devices.isEmpty {
                FilaSinLista(cargando: viewModel.isLoading, motivo: viewModel.loadErrors[.devices], vacia: "There are no devices in this account.") {
                    await viewModel.fetchDevices(presentingViewController: presentingViewController)
                }
            } else {
                let allIDs = Set(viewModel.devices.map { $0.deviceID ?? $0.identifier })
                BotonDeFila(texto: allIDs.isSubset(of: selectedDeviceIDs) ? "Deselect All" : "Select All", icono: "checklist") {
                    if allIDs.isSubset(of: selectedDeviceIDs) {
                        selectedDeviceIDs.removeAll()
                    } else {
                        selectedDeviceIDs.formUnion(allIDs)
                    }
                }

                ForEach(viewModel.devices, id: \.identifier) { device in
                    let devID = device.deviceID ?? device.identifier
                    let isSelected = selectedDeviceIDs.contains(devID) || selectedDeviceIDs.contains(device.identifier)
                    FilaDeAparato(aparato: device, marcado: isSelected) {
                        if isSelected {
                            selectedDeviceIDs.remove(devID)
                            selectedDeviceIDs.remove(device.identifier)
                        } else {
                            selectedDeviceIDs.insert(devID)
                        }
                    }
                }
            }

            FilaParaEscribir(texto: "Add another device by its ID or UDID", valor: $customDeviceInput) { selectedDeviceIDs.insert($0) }
        }
    }

    /// Los datos del perfil, y sus certificados cuando acaban de llegar. No toca lo que la persona ya cambió.
    private func fill() {
        if editedName.isEmpty {
            editedName = profile.name
        }
        if selectedAppIDId.isEmpty {
            selectedAppIDId = profile.appId?.appIdId ?? profile.appId?.identifier ?? ""
        }
        if selectedDeviceIDs.isEmpty, let devIDs = profile.deviceIds {
            selectedDeviceIDs = Set(devIDs)
        }
        if selectedCertificateIDs.isEmpty && initialCertificateIDs.isEmpty {
            initialCertificateIDs = Set(viewModel.certificates.map { $0.identifier ?? $0.serialNumber })
            selectedCertificateIDs = initialCertificateIDs
        }
    }

    private func save() async {
        let success = await viewModel.updateProfile(
            profile,
            name: editedName.trimmingCharacters(in: .whitespacesAndNewlines),
            appIDId: selectedAppIDId.trimmingCharacters(in: .whitespacesAndNewlines),
            certificateIDs: Array(selectedCertificateIDs),
            deviceIDs: Array(selectedDeviceIDs),
            type: profile.profileType,
            presentingViewController: presentingViewController
        )
        if success {
            presentationMode.wrappedValue.dismiss()
        }
    }

    private func download() async {
        guard let downloaded = await viewModel.downloadProfile(profile: profile) else { return }
        let safeName = profile.name.replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: ":", with: "_")
        let tempURL = FileManager.default.temporaryDirectory.appendingPathComponent("\(safeName).mobileprovision")
        do {
            try downloaded.data.write(to: tempURL)
            exportProfileURL = tempURL
        } catch {
            debugLog("[ProfilePortalDetailView] Failed to write profile to temp: \(error)")
            viewModel.errorMessage = error.localizedDescription
        }
    }

    private func formatDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter.string(from: date)
    }
}
