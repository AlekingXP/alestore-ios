//
//  AppIDDetailView.swift
//  SideStore
//
//  Created by Magesh K on 2/9/26.
//  Copyright © 2026 SideStore. All rights reserved.
//

import SwiftUI
import SideSign

struct AppIDDetailView: View {
    let appID: ALTAppID
    @ObservedObject var viewModel: DeveloperServicesViewModel
    weak var presentingViewController: UIViewController?

    @State private var selectedGroupIDs: Set<String> = []
    @State private var hasModifiedGroups = false
    @State private var isSavingGroups = false
    /// Apple no dice qué grupos tiene un identificador. Los que se saben son los de la última firma de esa app.
    @State private var knowsGroups = false

    init(appID: ALTAppID, viewModel: DeveloperServicesViewModel, presentingViewController: UIViewController? = nil) {
        self.appID = appID
        self.viewModel = viewModel
        self.presentingViewController = presentingViewController
    }

    private var currentAppID: ALTAppID {
        viewModel.appIDs.first(where: { $0.identifier == appID.identifier }) ?? appID
    }

    var body: some View {
        List {
            SeccionDeAjustes(titulo: "App ID Metadata") {
                InfoRow(label: "Name", value: currentAppID.name)
                InfoRow(label: "Bundle Identifier", value: currentAppID.bundleIdentifier)
                InfoRow(label: "App ID (Identifier)", value: currentAppID.identifier)
                if let expiration = currentAppID.expirationDate {
                    InfoRow(label: "Expiration Date", value: formatDate(expiration), valueColor: expiration < Date() ? .mal : .primary)
                }
            }

            SeccionDeAjustes(titulo: "Capabilities (\(currentAppID.features.count))") {
                if currentAppID.features.isEmpty {
                    Text("This App ID has no capabilities turned on.")
                        .font(.subheadline)
                        .foregroundColor(.apoyo)
                } else {
                    let sortedFeatures = currentAppID.features.sorted { $0.key.rawValue < $1.key.rawValue }
                    ForEach(sortedFeatures, id: \.key.rawValue) { feature, value in
                        FilaDeFirma {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(displayName(for: feature))
                                    .font(.subheadline)
                                Text(feature.rawValue)
                                    .font(.caption)
                                    .foregroundColor(.apoyo)
                            }
                        } derecha: {
                            Text(displayValue(value))
                                .font(.subheadline)
                                .foregroundColor(value == "true" ? .bien : .apoyo)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }

            SeccionDeAjustes(titulo: "App Groups of this App ID", nota: groupsNote) {
                if viewModel.appGroups.isEmpty {
                    FilaSinLista(cargando: viewModel.isLoading, motivo: viewModel.loadErrors[.appGroups], vacia: "There are no App Groups in this account. Create one first.") {
                        await viewModel.fetchAppGroups(presentingViewController: presentingViewController)
                    }
                } else {
                    ForEach(viewModel.appGroups, id: \.identifier) { group in
                        FilaMarcada(marcada: selectedGroupIDs.contains(group.identifier), accion: { toggle(group) }) {
                            Text(group.name.isEmpty ? group.identifier : group.name)
                                .font(.subheadline)
                                .foregroundColor(.white)
                            Text(group.identifier)
                                .font(.caption)
                                .foregroundColor(.apoyo)
                        }
                    }

                    if hasModifiedGroups {
                        BotonDeFila(texto: "Save App Groups", icono: "checkmark", trabajando: isSavingGroups) {
                            let groupsToAssign = viewModel.appGroups.filter { selectedGroupIDs.contains($0.identifier) }
                            Task {
                                isSavingGroups = true
                                let success = await viewModel.updateAppGroups(for: currentAppID, to: groupsToAssign, presentingViewController: presentingViewController)
                                isSavingGroups = false
                                if success {
                                    hasModifiedGroups = false
                                }
                            }
                        }
                    }
                }
            }

            SeccionDeAjustes(titulo: "Actions") {
                BotonDeFila(texto: "Download Provisioning Profile", icono: "arrow.down.doc", trabajando: viewModel.isActionLoading && !isSavingGroups) {
                    Task {
                        _ = await viewModel.downloadProfile(for: currentAppID, presentingViewController: presentingViewController)
                    }
                }
            }
        }
        #if !os(tvOS)
        .listStyle(InsetGroupedListStyle())
        #else
        .listStyle(GroupedListStyle())
        #endif
        .navigationTitle(Text(verbatim: currentAppID.name.isEmpty ? currentAppID.bundleIdentifier : currentAppID.name))
        .onAppear {
            initializeSelectedGroups()
        }
        .refreshable {
            async let fetchIDs: () = viewModel.fetchAppIDs(presentingViewController: presentingViewController, isPullToRefresh: true)
            async let fetchGroups: () = viewModel.fetchAppGroups(presentingViewController: presentingViewController, isPullToRefresh: true)
            _ = await (fetchIDs, fetchGroups)
        }
        .pantallaDelPortal(viewModel)
    }

    /// Antes salían todos marcados: guardar un cambio en uno le ponía a la app los de todas las demás.
    private func initializeSelectedGroups() {
        guard !hasModifiedGroups else { return }
        let signed = Firma.informes.grupos(deLaParte: currentAppID.bundleIdentifier)
        self.knowsGroups = signed != nil
        self.selectedGroupIDs = signed ?? []
    }

    private func toggle(_ group: ALTAppGroup) {
        if selectedGroupIDs.contains(group.identifier) {
            selectedGroupIDs.remove(group.identifier)
        } else {
            selectedGroupIDs.insert(group.identifier)
        }
        hasModifiedGroups = true
    }

    private var groupsNote: LocalizedStringKey {
        knowsGroups ? "Apple doesn't say which ones it has. The ticked ones are those in this app's last signature. When you save, the ticked ones replace the ones it had."
            : "Apple doesn't say which ones it has, and there is no signing report of this app. When you save, the ones you tick replace the ones it had."
    }

    private func displayValue(_ value: String) -> String {
        switch value {
        case "true": return NSLocalizedString("Yes", comment: "")
        case "false": return NSLocalizedString("No", comment: "")
        default: return value
        }
    }

    private func formatDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        return formatter.string(from: date)
    }

    private func displayName(for feature: Feature) -> LocalizedStringKey {
        switch feature {
        case .appGroups: return "App Groups"
        case .gameCenter: return "Game Center"
        case .inAppPurchase: return "In-App Purchase"
        case .pushNotifications: return "Push Notifications"
        case .interAppAudio: return "Inter-App Audio"
        case .associatedDomains: return "Associated Domains"
        case .dataProtection: return "Data Protection"
        case .siri: return "Siri"
        case .applePay: return "Apple Pay"
        case .vpn: return "Personal VPN"
        case .networkExtensions: return "Network Extensions"
        case .multipath: return "Multipath"
        case .hotspot: return "Hotspot"
        case .nfc: return "NFC Tag Reading"
        case .classKit: return "ClassKit"
        case .autoFillCredentialProvider: return "AutoFill Credential Provider"
        case .accessWiFiInformation: return "Access WiFi Information"
        case .wirelessAccessoryConfiguration: return "Wireless Accessory Config"
        case .increasedMemoryLimit: return "Increased Memory Limit"
        case .extendedVirtualAddressing: return "Extended Virtual Addressing"
        case .increasedDebuggingMemoryLimit: return "Increased Debugging Memory Limit"
        default: return LocalizedStringKey(feature.rawValue)
        }
    }
}
