//
//  DevicesListView.swift
//  SideStore
//
//  Created by Magesh K on 2/9/26.
//  Copyright © 2026 SideStore. All rights reserved.
//

import SwiftUI
import SideSign

enum ActiveDeviceAlert: Identifiable {
    case disable(ALTDevice)
    case delete(ALTDevice)

    var id: String {
        switch self {
        case .disable(let dev): return "disable-\(dev.identifier)"
        case .delete(let dev): return "delete-\(dev.identifier)"
        }
    }
}

struct DevicesListView: View {
    @ObservedObject var viewModel: DeveloperServicesViewModel
    weak var presentingViewController: UIViewController?

    @State private var searchText = ""
    @State private var showRegisterSheet = false
    @State private var newDeviceName = ""
    @State private var newDeviceUDID = ""
    @State private var selectedDeviceType: ALTDeviceType = DeveloperPortalProxy.currentDeviceType
    @State private var isFetchingUDID = false
    @State private var udidNotFound = false

    @State private var deviceToEdit: ALTDevice? = nil
    @State private var editDeviceName = ""
    @State private var sheetAlert: ActiveDeviceAlert? = nil

    @State private var activeAlert: ActiveDeviceAlert? = nil

    private var filteredDevices: [ALTDevice] {
        if searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return viewModel.devices
        }
        return viewModel.devices.filter {
            $0.name.localizedCaseInsensitiveContains(searchText) ||
            $0.identifier.localizedCaseInsensitiveContains(searchText) ||
            $0.type.displayName.localizedCaseInsensitiveContains(searchText)
        }
    }

    var body: some View {
        List {
            SeccionDeAjustes(titulo: "Registered Devices (\(viewModel.devices.count))", nota: "The apps you sign only open on these devices. Tap one to rename, disable or delete it.") {
                if filteredDevices.isEmpty {
                    FilaSinLista(cargando: viewModel.isLoading, motivo: viewModel.devices.isEmpty ? viewModel.loadErrors[.devices] : nil,
                                 vacia: searchText.isEmpty ? "There are no devices in this account." : "No device matches the search.") {
                        await viewModel.fetchDevices(presentingViewController: presentingViewController)
                    }
                } else {
                    ForEach(filteredDevices, id: \.self) { device in
                        SwiftUI.Button {
                            editDeviceName = device.name
                            deviceToEdit = device
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(name(of: device))
                                        .font(.headline)
                                        .foregroundColor(.white)
                                    HStack(spacing: 8) {
                                        Etiqueta(texto: LocalizedStringKey(device.type.displayName))
                                        if device.status == "d" {
                                            Etiqueta(texto: "Disabled", color: .mal)
                                        }
                                    }
                                    Text(device.identifier)
                                        .font(.system(.caption, design: .monospaced))
                                        .foregroundColor(.apoyo)
                                }
                                .multilineTextAlignment(.leading)
                                Spacer(minLength: 0)
                                Image(systemName: "chevron.right")
                                    .font(.footnote.weight(.semibold))
                                    .foregroundColor(.apoyo)
                                    .accessibilityHidden(true)
                            }
                            .padding(.vertical, 2)
                            .contentShape(Rectangle())
                        }
                        #if !os(tvOS)
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            SwiftUI.Button(role: .destructive) {
                                activeAlert = .delete(device)
                            } label: {
                                Label("Delete", systemImage: "trash")
                            }
                            .tint(.borrar)

                            if device.status != "d" {
                                SwiftUI.Button {
                                    activeAlert = .disable(device)
                                } label: {
                                    Label("Disable", systemImage: "slash.circle")
                                }
                                .tint(.brown)
                            }

                            SwiftUI.Button {
                                editDeviceName = device.name
                                deviceToEdit = device
                            } label: {
                                Label("Edit", systemImage: "pencil")
                            }
                            .tint(.indigo)
                        }
                        #endif
                        .contextMenu {
                            SwiftUI.Button {
                                editDeviceName = device.name
                                deviceToEdit = device
                            } label: {
                                Label("Edit Name", systemImage: "pencil")
                            }
                            #if !os(tvOS)
                            SwiftUI.Button {
                                UIPasteboard.general.string = device.identifier
                            } label: {
                                Label("Copy UDID", systemImage: "doc.on.doc")
                            }
                            #endif
                            if device.status != "d" {
                                SwiftUI.Button {
                                    activeAlert = .disable(device)
                                } label: {
                                    Label("Disable Device", systemImage: "slash.circle")
                                }
                            }
                            SwiftUI.Button(role: .destructive) {
                                activeAlert = .delete(device)
                            } label: {
                                Label("Delete Device", systemImage: "trash")
                            }
                        }
                    }
                }
            }
        }
        #if !os(tvOS)
        .listStyle(InsetGroupedListStyle())
        .searchable(text: $searchText, placement: .navigationBarDrawer(displayMode: .automatic), prompt: "Search Devices")
        #else
        .listStyle(GroupedListStyle())
        #endif
        .navigationTitle("Devices")
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                SwiftUI.Button {
                    newDeviceName = ""
                    newDeviceUDID = ""
                    selectedDeviceType = .iphone
                    udidNotFound = false
                    showRegisterSheet = true
                } label: {
                    Image(systemName: "plus")
                        .accessibilityLabel(Text("Register Device"))
                }
            }
        }
        .refreshable {
            await viewModel.fetchDevices(presentingViewController: presentingViewController, isPullToRefresh: true)
        }
        .sheet(isPresented: $showRegisterSheet) {
            HojaDelPortal(viewModel: viewModel, titulo: "Register Device", boton: "Register", lista: canRegister, cerrar: { showRegisterSheet = false }, mandar: register) {
                SeccionDeAjustes(titulo: "Device Information", nota: "The UDID is the device's own identifier: 25 or 40 characters.") {
                    TextField("Device Name", text: $newDeviceName, prompt: .ejemplo("Device Name"))
                    TextField("Device UDID", text: $newDeviceUDID, prompt: .ejemplo("Device UDID"))
                        .autocapitalization(.none)
                        .disableAutocorrection(true)

                    Picker("Device Type", selection: $selectedDeviceType) {
                        Text(verbatim: "iPhone").tag(ALTDeviceType.iphone)
                        Text(verbatim: "iPad").tag(ALTDeviceType.ipad)
                        Text(verbatim: "Apple TV").tag(ALTDeviceType.appleTV)
                        Text(verbatim: "Apple Watch").tag(ALTDeviceType.appleWatch)
                        Text(verbatim: "Mac").tag(ALTDeviceType.mac)
                        Text(verbatim: "Vision Pro").tag(ALTDeviceType.visionPro)
                    }
                }

                SeccionDeAjustes(nota: udidNotFound ? "This device's UDID couldn't be read. Check that the WireGuard tunnel is on, or write it by hand." : nil) {
                    BotonDeFila(texto: "Use this device's name", icono: "pencil", accion: fillThisDevice)

                    BotonDeFila(texto: "Use this device's UDID", icono: "iphone.and.arrow.forward", trabajando: isFetchingUDID) {
                        Task { await fillUDID() }
                    }
                }
            }
        }
        .sheet(item: $deviceToEdit) { device in
            HojaDelPortal(viewModel: viewModel, titulo: "Edit Device", boton: "Save", lista: canRename(device), cerrar: { deviceToEdit = nil }, mandar: { await rename(device) }) {
                SeccionDeAjustes(titulo: "Device Name") {
                    TextField("Device Name", text: $editDeviceName, prompt: .ejemplo("Device Name"))
                }

                SeccionDeAjustes(titulo: "Device Details") {
                    InfoRow(label: "UDID", value: device.identifier)
                    InfoRow(label: "Type", value: NSLocalizedString(device.type.displayName, comment: ""))
                    InfoRow(label: "Status", value: device.status == "d" ? NSLocalizedString("Disabled", comment: "") : NSLocalizedString("Enabled", comment: ""), valueColor: device.status == "d" ? .mal : .bien)
                    if let devID = device.deviceID, !devID.isEmpty {
                        InfoRow(label: "Portal ID", value: devID)
                    }
                }

                SeccionDeAjustes {
                    if device.status != "d" {
                        BotonDeFila(texto: "Disable Device", icono: "slash.circle", color: .ojo, trabajando: viewModel.isActionLoading) {
                            sheetAlert = .disable(device)
                        }
                    }

                    BotonDeFila(texto: "Delete Device", icono: "trash", color: .mal, trabajando: viewModel.isActionLoading) {
                        sheetAlert = .delete(device)
                    }
                }
            }
            .alert(item: $sheetAlert, content: confirmation)
        }
        .alert(item: $activeAlert, content: confirmation)
        .pantallaDelPortal(viewModel)
    }

    /// La misma pregunta desde la lista y desde la hoja. Si se hizo, la hoja se cierra.
    private func confirmation(_ alert: ActiveDeviceAlert) -> Alert {
        switch alert {
        case .disable(let device):
            return Alert(
                title: Text("Disable Device?"),
                message: Text("The profiles made from now on won't include “\(name(of: device))”, so new apps won't open on it."),
                primaryButton: .default(Text("Disable")) {
                    Task {
                        if await viewModel.disableDevice(device, presentingViewController: presentingViewController) { deviceToEdit = nil }
                    }
                },
                secondaryButton: .cancel(Text("Cancel"))
            )
        case .delete(let device):
            return Alert(
                title: Text("Delete Device?"),
                message: Text("“\(name(of: device))” will be deleted from your Apple account. The profiles made from now on won't include it."),
                primaryButton: .destructive(Text("Delete")) {
                    Task {
                        if await viewModel.deleteDevice(device, presentingViewController: presentingViewController) { deviceToEdit = nil }
                    }
                },
                secondaryButton: .cancel(Text("Cancel"))
            )
        }
    }

    private func name(of device: ALTDevice) -> String {
        device.name.isEmpty ? device.identifier : device.name
    }

    private var canRegister: Bool {
        !newDeviceName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !newDeviceUDID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func register() async {
        let name = newDeviceName.trimmingCharacters(in: .whitespacesAndNewlines)
        let udid = newDeviceUDID.trimmingCharacters(in: .whitespacesAndNewlines)
        if await viewModel.registerDevice(name: name, identifier: udid, type: selectedDeviceType, presentingViewController: presentingViewController) {
            showRegisterSheet = false
        }
    }

    private func canRename(_ device: ALTDevice) -> Bool {
        let name = editDeviceName.trimmingCharacters(in: .whitespacesAndNewlines)
        return !name.isEmpty && name != device.name
    }

    private func rename(_ device: ALTDevice) async {
        if await viewModel.updateDevice(device, newName: editDeviceName.trimmingCharacters(in: .whitespacesAndNewlines), presentingViewController: presentingViewController) {
            deviceToEdit = nil
        }
    }

    private func fillThisDevice() {
        #if !os(tvOS)
        newDeviceName = UIDevice.current.name
        selectedDeviceType = UIDevice.current.userInterfaceIdiom == .pad ? .ipad : .iphone
        #else
        newDeviceName = "Apple TV"
        selectedDeviceType = .appleTV
        #endif
    }

    private func fillUDID() async {
        isFetchingUDID = true
        udidNotFound = false
        defer { isFetchingUDID = false }
        guard let foundUDID = try? await safeFetchUDID() else {
            udidNotFound = true
            return
        }
        newDeviceUDID = foundUDID
        let writtenName = newDeviceName
        fillThisDevice()
        if !writtenName.isEmpty { newDeviceName = writtenName }
    }
}
