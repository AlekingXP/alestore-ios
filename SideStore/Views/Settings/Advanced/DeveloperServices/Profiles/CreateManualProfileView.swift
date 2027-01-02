//
//  CreateManualProfileView.swift
//  SideStore
//
//  Created by Magesh K on 8/9/26.
//  Copyright © 2026 SideStore. All rights reserved.
//

import SwiftUI
import SideSign

struct CreateManualProfileView: View {
    @ObservedObject var viewModel: DeveloperServicesViewModel
    weak var presentingViewController: UIViewController?
    @Environment(\.presentationMode) var presentationMode

    @State private var profileName: String = ""
    @State private var selectedProfileType: ALTProfileType = .iOS
    @State private var selectedAppIDIdentifier: String = ""
    @State private var isManualConfiguration: Bool = false
    @State private var selectedCertificateIDs: Set<String> = []
    @State private var selectedDeviceIDs: Set<String> = []

    private var availableProfileTypes: [ALTProfileType] {
        viewModel.isPaidAccount ? ALTProfileType.allCases : ALTProfileType.freeAccountCases
    }

    private var filteredDevices: [ALTDevice] {
        if selectedProfileType.acceptedDeviceTypes == .none {
            return []
        }
        return viewModel.devices.filter { selectedProfileType.acceptedDeviceTypes.contains($0.type) }
    }

    private var selectedAppID: ALTAppID? {
        viewModel.appIDs.first { $0.identifier == selectedAppIDIdentifier }
    }

    private var canSubmit: Bool {
        guard !profileName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, selectedAppID != nil else {
            return false
        }
        if !isManualConfiguration {
            return true
        }
        guard !selectedCertificateIDs.isEmpty else { return false }
        if selectedProfileType.acceptedDeviceTypes != .none && selectedDeviceIDs.isEmpty {
            return false
        }
        return true
    }

    var body: some View {
        HojaDelPortal(viewModel: viewModel, titulo: "New Profile", boton: "Generate", lista: canSubmit, cerrar: { presentationMode.wrappedValue.dismiss() }, mandar: generate) {
            profileFields

            if isManualConfiguration {
                certificates

                if selectedProfileType.acceptedDeviceTypes != ALTDeviceType.none {
                    devices
                }
            }
        }
        .task {
            if viewModel.appIDs.isEmpty {
                await viewModel.fetchAppIDs(presentingViewController: presentingViewController)
            }
            if viewModel.certificates.isEmpty {
                await viewModel.fetchCertificates(presentingViewController: presentingViewController)
            }
            if viewModel.devices.isEmpty {
                await viewModel.fetchDevices(presentingViewController: presentingViewController)
            }
            if selectedAppIDIdentifier.isEmpty, let firstAppID = viewModel.appIDs.first {
                selectedAppIDIdentifier = firstAppID.identifier
            }
            updateDefaultProfileName()
            if selectedCertificateIDs.isEmpty {
                selectedCertificateIDs = Set(viewModel.certificates.map { $0.identifier ?? $0.serialNumber })
            }
            if selectedDeviceIDs.isEmpty {
                selectedDeviceIDs = Set(filteredDevices.map { $0.deviceID ?? $0.identifier })
            }
        }
    }

    private var profileFields: some View {
        SeccionDeAjustes(nota: isManualConfiguration ? "You choose which certificates can sign with it and which devices it is for." : "Apple puts in your active certificates and your devices.") {
            if viewModel.appIDs.isEmpty {
                FilaSinLista(cargando: viewModel.isLoading, motivo: viewModel.loadErrors[.appIDs], vacia: "There are no App IDs in this account. Create one first.") {
                    await viewModel.fetchAppIDs(presentingViewController: presentingViewController)
                }
            } else {
                Picker("App ID", selection: $selectedAppIDIdentifier) {
                    ForEach(viewModel.appIDs, id: \.identifier) { appID in
                        Text(appID.name.isEmpty ? appID.bundleIdentifier : "\(appID.name) (\(appID.bundleIdentifier))")
                            .tag(appID.identifier)
                    }
                }
                .onChange(of: selectedAppIDIdentifier) { _ in
                    updateDefaultProfileName()
                }
            }

            Picker("Profile Type", selection: $selectedProfileType) {
                ForEach(availableProfileTypes, id: \.rawValue) { type in
                    Text(LocalizedStringKey(type.displayName)).tag(type)
                }
            }
            .onChange(of: selectedProfileType) { newType in
                updateDefaultProfileName()
                let validIDs = Set(viewModel.devices.filter { newType.acceptedDeviceTypes.contains($0.type) }.map { $0.deviceID ?? $0.identifier })
                selectedDeviceIDs = selectedDeviceIDs.intersection(validIDs)
                if selectedDeviceIDs.isEmpty {
                    selectedDeviceIDs = validIDs
                }
            }

            TextField("Profile Name", text: $profileName, prompt: .ejemplo("Profile Name"))

            Toggle("Choose certificates and devices", isOn: $isManualConfiguration.animation())
                .tint(.green)
        }
    }

    private var certificates: some View {
        SeccionDeAjustes(titulo: "Certificates (\(selectedCertificateIDs.count) of \(viewModel.certificates.count))", nota: "Only the ticked ones can sign apps with this profile.") {
            if viewModel.certificates.isEmpty {
                FilaSinLista(cargando: viewModel.isLoading, motivo: viewModel.loadErrors[.certificates], vacia: "There are no certificates in this account.") {
                    await viewModel.fetchCertificates(presentingViewController: presentingViewController)
                }
            } else {
                BotonDeFila(texto: selectedCertificateIDs.count == viewModel.certificates.count ? "Deselect All" : "Select All", icono: "checklist") {
                    if selectedCertificateIDs.count == viewModel.certificates.count {
                        selectedCertificateIDs.removeAll()
                    } else {
                        selectedCertificateIDs = Set(viewModel.certificates.map { $0.identifier ?? $0.serialNumber })
                    }
                }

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
        }
    }

    private var devices: some View {
        SeccionDeAjustes(titulo: "Devices (\(selectedDeviceIDs.count) of \(filteredDevices.count))", nota: "The apps signed with this profile only open on the ticked devices.") {
            if filteredDevices.isEmpty {
                FilaSinLista(cargando: viewModel.isLoading, motivo: viewModel.devices.isEmpty ? viewModel.loadErrors[.devices] : nil, vacia: "This account has no devices for this type of profile.") {
                    await viewModel.fetchDevices(presentingViewController: presentingViewController)
                }
            } else {
                BotonDeFila(texto: selectedDeviceIDs.count == filteredDevices.count ? "Deselect All" : "Select All", icono: "checklist") {
                    if selectedDeviceIDs.count == filteredDevices.count {
                        selectedDeviceIDs.removeAll()
                    } else {
                        selectedDeviceIDs = Set(filteredDevices.map { $0.deviceID ?? $0.identifier })
                    }
                }

                ForEach(filteredDevices, id: \.identifier) { device in
                    let devID = device.deviceID ?? device.identifier
                    FilaDeAparato(aparato: device, marcado: selectedDeviceIDs.contains(devID)) {
                        if selectedDeviceIDs.contains(devID) {
                            selectedDeviceIDs.remove(devID)
                        } else {
                            selectedDeviceIDs.insert(devID)
                        }
                    }
                }
            }
        }
    }

    private func generate() async {
        guard let appID = selectedAppID else { return }
        let success: Bool
        if !isManualConfiguration {
            success = await viewModel.downloadProfile(for: appID, type: selectedProfileType, presentingViewController: presentingViewController)
        } else {
            success = await viewModel.createManualProfile(
                name: profileName.trimmingCharacters(in: .whitespacesAndNewlines),
                appID: appID,
                certificateIDs: Array(selectedCertificateIDs),
                deviceIDs: Array(selectedDeviceIDs),
                type: selectedProfileType,
                presentingViewController: presentingViewController
            )
        }
        if success {
            presentationMode.wrappedValue.dismiss()
        }
    }

    private func updateDefaultProfileName() {
        if let appID = selectedAppID {
            profileName = "\(appID.name) \(selectedProfileType.displayName)"
        } else if profileName.isEmpty {
            profileName = selectedProfileType.displayName
        }
    }
}
