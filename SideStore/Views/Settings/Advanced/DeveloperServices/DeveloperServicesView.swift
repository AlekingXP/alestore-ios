//
//  DeveloperServicesView.swift
//  SideStore
//
//  Created by Magesh K on 2/9/26.
//  Copyright © 2026 SideStore. All rights reserved.
//

import SwiftUI
import SideSign

struct DeveloperServicesView: View {
    @StateObject private var viewModel = DeveloperServicesViewModel()
    weak var presentingViewController: UIViewController?

    init(presentingViewController: UIViewController? = nil) {
        self.presentingViewController = presentingViewController
    }

    var body: some View {
        List {
            if let team = viewModel.team {
                SeccionDeAjustes(titulo: "Developer Account") {
                    HStack(spacing: 12) {
                        Image(systemName: "person.crop.circle.fill")
                            .font(.largeTitle)
                            .foregroundColor(.white)
                            .accessibilityHidden(true)

                        VStack(alignment: .leading, spacing: 4) {
                            Text(team.name)
                                .font(.headline)
                            Text("Team ID: \(team.identifier)")
                                .font(.subheadline)
                                .foregroundColor(.apoyo)
                            Etiqueta(texto: LocalizedStringKey(team.type.displayName))
                        }
                    }
                    .padding(.vertical, 4)
                    .accessibilityElement(children: .combine)
                }
            }

            SeccionDeAjustes(titulo: "What's in your account") {
                NavigationLink(destination: AppIDsListView(viewModel: viewModel, presentingViewController: presentingViewController)) {
                    row("App IDs", icon: "app.badge.checkmark", list: .appIDs, count: "\(viewModel.appIDs.count) registered")
                }

                NavigationLink(destination: ProfilesListView(viewModel: viewModel, presentingViewController: presentingViewController)) {
                    row("Provisioning Profiles", icon: "doc.plaintext", list: .profiles, count: "\(viewModel.profiles.count) registered")
                }

                NavigationLink(destination: CertificatesPortalListView(viewModel: viewModel, presentingViewController: presentingViewController)) {
                    row("Certificates", icon: "rosette", list: .certificates, count: "\(viewModel.certificates.count) registered")
                }

                NavigationLink(destination: AppGroupsListView(viewModel: viewModel, presentingViewController: presentingViewController)) {
                    row("App Groups", icon: "person.2", list: .appGroups, count: "\(viewModel.appGroups.count) registered")
                }

                NavigationLink(destination: DevicesListView(viewModel: viewModel, presentingViewController: presentingViewController)) {
                    row("Registered Devices", icon: "iphone.and.arrow.forward", list: .devices, count: "\(viewModel.devices.count) registered")
                }
            }

            if !viewModel.isLoading && !viewModel.loadErrors.isEmpty {
                SeccionDeAjustes {
                    BotonDeFila(texto: "Try Again", icono: "arrow.clockwise") {
                        Task { await viewModel.loadAll(presentingViewController: presentingViewController) }
                    }
                }
            }
        }
        #if !os(tvOS)
        .listStyle(InsetGroupedListStyle())
        #else
        .listStyle(GroupedListStyle())
        #endif
        .navigationTitle("Developer Portal")
        .onAppear {
            if viewModel.appIDs.isEmpty && viewModel.profiles.isEmpty {
                Task {
                    await viewModel.loadAll(presentingViewController: presentingViewController)
                }
            }
        }
        .refreshable {
            await viewModel.loadAll(presentingViewController: presentingViewController, isPullToRefresh: true)
        }
        .pantallaDelPortal(viewModel)
    }

    private func row(_ title: LocalizedStringKey, icon: String, list: DeveloperServicesViewModel.PortalList, count: LocalizedStringKey) -> some View {
        HStack(spacing: 14) {
            IconoDeFirma(nombre: icon, color: .white)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.body)

                Group {
                    if viewModel.loadErrors[list] != nil {
                        Text("The list couldn't be loaded")
                            .foregroundColor(.mal)
                    } else if viewModel.loadedLists.contains(list) {
                        Text(count)
                            .foregroundColor(.apoyo)
                    } else {
                        Text("Asking Apple…")
                            .foregroundColor(.apoyo)
                    }
                }
                .font(.footnote)
            }
        }
        .padding(.vertical, 4)
    }
}
