//
//  AppIDsListView.swift
//  SideStore
//
//  Created by Magesh K on 2/9/26.
//  Copyright © 2026 SideStore. All rights reserved.
//

import SwiftUI
import SideSign

struct AppIDsListView: View {
    @ObservedObject var viewModel: DeveloperServicesViewModel
    weak var presentingViewController: UIViewController?

    @State private var searchText = ""
    @State private var showRegisterSheet = false
    @State private var newAppIDName = ""
    @State private var newAppIDBundleID = ""

    @State private var appIDToDelete: ALTAppID? = nil
    @State private var showDeleteConfirmation = false

    private var filteredAppIDs: [ALTAppID] {
        if searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return viewModel.appIDs
        }
        return viewModel.appIDs.filter {
            $0.name.localizedCaseInsensitiveContains(searchText) ||
            $0.bundleIdentifier.localizedCaseInsensitiveContains(searchText) ||
            $0.identifier.localizedCaseInsensitiveContains(searchText)
        }
    }

    var body: some View {
        List {
            SeccionDeAjustes(titulo: "Registered App IDs (\(viewModel.appIDs.count))") {
                if filteredAppIDs.isEmpty {
                    FilaSinLista(cargando: viewModel.isLoading, motivo: viewModel.appIDs.isEmpty ? viewModel.loadErrors[.appIDs] : nil,
                                 vacia: searchText.isEmpty ? "There are no App IDs in this account." : "No App ID matches the search.") {
                        await viewModel.fetchAppIDs(presentingViewController: presentingViewController)
                    }
                } else {
                    ForEach(filteredAppIDs, id: \.identifier) { appID in
                        NavigationLink(destination: AppIDDetailView(appID: appID, viewModel: viewModel, presentingViewController: presentingViewController)) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(name(of: appID))
                                    .font(.headline)
                                Text(appID.bundleIdentifier)
                                    .font(.subheadline)
                                    .foregroundColor(.apoyo)
                                if let expiration = appID.expirationDate {
                                    Text(expiration < Date() ? "Expired on \(formatDate(expiration))" : "Expires on \(formatDate(expiration))")
                                        .font(.footnote)
                                        .foregroundColor(expiration < Date() ? .mal : .apoyo)
                                }
                            }
                            .padding(.vertical, 2)
                        }
                        #if !os(tvOS)
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            SwiftUI.Button(role: .destructive) {
                                appIDToDelete = appID
                                showDeleteConfirmation = true
                            } label: {
                                Label("Delete", systemImage: "trash")
                            }
                            .tint(.borrar)
                        }
                        #endif
                        .contextMenu {
                            SwiftUI.Button(role: .destructive) {
                                appIDToDelete = appID
                                showDeleteConfirmation = true
                            } label: {
                                Label("Delete", systemImage: "trash")
                            }
                        }
                    }
                }
            }
        }
        #if !os(tvOS)
        .listStyle(InsetGroupedListStyle())
        .searchable(text: $searchText, placement: .navigationBarDrawer(displayMode: .automatic), prompt: "Search App IDs")
        #else
        .listStyle(GroupedListStyle())
        #endif
        .navigationTitle("App IDs")
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                SwiftUI.Button {
                    newAppIDName = ""
                    newAppIDBundleID = ""
                    showRegisterSheet = true
                } label: {
                    Image(systemName: "plus")
                        .accessibilityLabel(Text("Register App ID"))
                }
            }
        }
        .refreshable {
            await viewModel.fetchAppIDs(presentingViewController: presentingViewController, isPullToRefresh: true)
        }
        .sheet(isPresented: $showRegisterSheet) {
            HojaDelPortal(viewModel: viewModel, titulo: "Register App ID", boton: "Register", lista: canRegister, cerrar: { showRegisterSheet = false }, mandar: register) {
                SeccionDeAjustes(titulo: "App ID Information", nota: viewModel.isPaidAccount ? "The identifier is written like com.example.myapp, and nobody else can be using it."
                                 : "The identifier is written like com.example.myapp, and nobody else can be using it. A free account can register 10 every 7 days.") {
                    TextField("Name (e.g. My App)", text: $newAppIDName, prompt: .ejemplo("Name (e.g. My App)"))
                    TextField("Bundle Identifier", text: $newAppIDBundleID, prompt: .ejemplo("Bundle Identifier"))
                        .autocapitalization(.none)
                        .disableAutocorrection(true)
                }
            }
        }
        .alert(isPresented: $showDeleteConfirmation) {
            Alert(
                title: Text("Delete App ID?"),
                message: Text(deleteAlertMessage),
                primaryButton: .destructive(Text("Delete")) {
                    if let target = appIDToDelete {
                        Task {
                            _ = await viewModel.deleteAppID(target, presentingViewController: presentingViewController)
                        }
                    }
                },
                secondaryButton: .cancel(Text("Cancel"))
            )
        }
        .pantallaDelPortal(viewModel)
    }

    private func name(of appID: ALTAppID) -> String {
        appID.name.isEmpty ? appID.bundleIdentifier : appID.name
    }

    private var canRegister: Bool {
        !newAppIDName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !newAppIDBundleID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func register() async {
        let name = newAppIDName.trimmingCharacters(in: .whitespacesAndNewlines)
        let bundleID = newAppIDBundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        if await viewModel.createAppID(name: name, bundleIdentifier: bundleID, presentingViewController: presentingViewController) {
            showRegisterSheet = false
        }
    }

    private var deleteAlertMessage: String {
        guard let appID = appIDToDelete else { return "" }
        if viewModel.isPaidAccount {
            return String(format: NSLocalizedString("“%@” will be deleted from your Apple account, together with its provisioning profiles.", comment: ""), appID.bundleIdentifier)
        }

        let slot = String(format: NSLocalizedString("Deleting “%@” doesn't free up a slot. A free account can register 10 App IDs every 7 days, and this one still counts.", comment: ""), appID.bundleIdentifier)
        guard let expiration = appID.expirationDate, expiration > Date() else { return slot }
        return slot + "\n\n" + String(format: NSLocalizedString("You won't be able to use it again until it expires, on %@.", comment: ""), formatDate(expiration))
    }

    private func formatDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        return formatter.string(from: date)
    }
}
