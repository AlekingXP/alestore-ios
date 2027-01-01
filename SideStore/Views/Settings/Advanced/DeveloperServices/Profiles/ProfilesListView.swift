//
//  ProfilesListView.swift
//  SideStore
//
//  Created by Magesh K on 2/9/26.
//  Copyright © 2026 SideStore. All rights reserved.
//

import SwiftUI
import SideSign

struct ProfilesListView: View {
    @ObservedObject var viewModel: DeveloperServicesViewModel
    weak var presentingViewController: UIViewController?

    @State private var searchText = ""
    @State private var showCreateProfileSheet = false

    @State private var profileToDelete: ALTListedProvisioningProfile? = nil
    @State private var showDeleteConfirmation = false
    @State private var showPurgeAllConfirmation = false

    private var filteredProfiles: [ALTListedProvisioningProfile] {
        if searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return viewModel.profiles
        }
        return viewModel.profiles.filter {
            $0.name.localizedCaseInsensitiveContains(searchText) ||
            ($0.bundleIdentifier?.localizedCaseInsensitiveContains(searchText) == true) ||
            $0.uuid.uuidString.localizedCaseInsensitiveContains(searchText)
        }
    }

    var body: some View {
        List {
            SeccionDeAjustes(titulo: "Provisioning Profiles (\(viewModel.profiles.count))", nota: "If you delete one, Apple makes a new one, with your current certificates, the next time the app is signed.") {
                if filteredProfiles.isEmpty {
                    FilaSinLista(cargando: viewModel.isLoading, motivo: viewModel.profiles.isEmpty ? viewModel.loadErrors[.profiles] : nil,
                                 vacia: searchText.isEmpty ? "There are no profiles in this account." : "No profile matches the search.") {
                        await viewModel.fetchProfiles(presentingViewController: presentingViewController)
                    }
                } else {
                    ForEach(filteredProfiles, id: \.uuid) { profile in
                        NavigationLink(destination: ProfilePortalDetailView(profile: profile, viewModel: viewModel, presentingViewController: presentingViewController)) {
                            ProfileRow(profile: profile, formatDate: formatDate)
                        }
                        #if !os(tvOS)
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            SwiftUI.Button(role: .destructive) {
                                profileToDelete = profile
                                showDeleteConfirmation = true
                            } label: {
                                Label("Delete", systemImage: "trash")
                            }
                            .tint(.borrar)
                        }
                        #endif
                        .contextMenu {
                            SwiftUI.Button(role: .destructive) {
                                profileToDelete = profile
                                showDeleteConfirmation = true
                            } label: {
                                Label("Delete", systemImage: "trash")
                            }
                        }
                    }
                }
            }

            if !viewModel.profiles.isEmpty {
                SeccionDeAjustes {
                    BotonDeFila(texto: "Delete All Profiles", icono: "trash", color: .mal, trabajando: viewModel.isActionLoading) {
                        showPurgeAllConfirmation = true
                    }
                }
            }
        }
        #if !os(tvOS)
        .listStyle(InsetGroupedListStyle())
        .searchable(text: $searchText, placement: .navigationBarDrawer(displayMode: .automatic), prompt: "Search Profiles")
        #else
        .listStyle(GroupedListStyle())
        #endif
        .navigationTitle("Profiles")
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                SwiftUI.Button {
                    showCreateProfileSheet = true
                } label: {
                    Image(systemName: "plus")
                        .accessibilityLabel(Text("New Profile"))
                }
            }
        }
        .refreshable {
            await viewModel.fetchProfiles(presentingViewController: presentingViewController, isPullToRefresh: true)
        }
        .sheet(isPresented: $showCreateProfileSheet) {
            CreateManualProfileView(viewModel: viewModel, presentingViewController: presentingViewController)
        }
        .alert(isPresented: $showDeleteConfirmation) {
            Alert(
                title: Text("Delete Provisioning Profile?"),
                message: Text("“\(profileToDelete?.name ?? "")” will be deleted from your Apple account. This can't be undone."),
                primaryButton: .destructive(Text("Delete")) {
                    if let target = profileToDelete {
                        Task {
                            _ = await viewModel.deleteProfile(target, presentingViewController: presentingViewController)
                        }
                    }
                },
                secondaryButton: .cancel(Text("Cancel"))
            )
        }
        .alert("Delete All Profiles?", isPresented: $showPurgeAllConfirmation) {
            SwiftUI.Button("Delete All (\(viewModel.profiles.count))", role: .destructive) {
                Task {
                    _ = await viewModel.deleteAllProfiles(presentingViewController: presentingViewController)
                }
            }
            SwiftUI.Button("Cancel", role: .cancel) {}
        } message: {
            Text("All the profiles of “\(viewModel.team?.name ?? "")” will be deleted from your Apple account. AleStore asks for new ones the next time you install or refresh an app.")
        }
        .pantallaDelPortal(viewModel)
    }

    private func formatDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        return formatter.string(from: date)
    }
}

private struct ProfileRow: View {
    let profile: ALTListedProvisioningProfile
    let formatDate: (Date) -> String

    private var isExpired: Bool {
        profile.dateExpire < Date()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(profile.name)
                .font(.headline)

            if let bundleID = profile.bundleIdentifier {
                Text(bundleID)
                    .font(.subheadline)
                    .foregroundColor(.apoyo)
            }

            HStack(spacing: 8) {
                if isExpired {
                    Etiqueta(texto: "Out of date", color: .mal)
                }
                if let type = profile.profileType {
                    Etiqueta(texto: LocalizedStringKey(type.rawValue.uppercased()))
                }
                if let isTeam = profile.isTeamProfile {
                    Etiqueta(texto: isTeam ? "Made by Xcode" : "Made by hand")
                }
            }

            Text(isExpired ? "Expired on \(formatDate(profile.dateExpire))" : "Expires on \(formatDate(profile.dateExpire))")
                .font(.footnote)
                .foregroundColor(isExpired ? .mal : .apoyo)

            Text(profile.uuid.uuidString)
                .font(.system(.caption, design: .monospaced))
                .foregroundColor(.apoyo)
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }
}
