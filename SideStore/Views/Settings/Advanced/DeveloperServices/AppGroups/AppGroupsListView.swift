//
//  AppGroupsListView.swift
//  SideStore
//
//  Created by Magesh K on 2/9/26.
//  Copyright © 2026 SideStore. All rights reserved.
//

import SwiftUI
import SideSign

struct AppGroupsListView: View {
    @ObservedObject var viewModel: DeveloperServicesViewModel
    weak var presentingViewController: UIViewController?

    @State private var searchText = ""
    @State private var showCreateSheet = false
    @State private var newGroupName = ""
    @State private var newGroupIdentifier = "group."

    @State private var groupToEdit: ALTAppGroup? = nil
    @State private var editGroupName = ""
    @State private var showSheetDeleteConfirmation = false

    @State private var groupToDelete: ALTAppGroup? = nil
    @State private var showDeleteConfirmation = false

    private var filteredGroups: [ALTAppGroup] {
        if searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return viewModel.appGroups
        }
        return viewModel.appGroups.filter {
            $0.name.localizedCaseInsensitiveContains(searchText) ||
            $0.groupIdentifier.localizedCaseInsensitiveContains(searchText) ||
            $0.identifier.localizedCaseInsensitiveContains(searchText)
        }
    }

    var body: some View {
        List {
            SeccionDeAjustes(titulo: "App Groups (\(viewModel.appGroups.count))", nota: "An App Group is the folder an app shares with its widget or with other apps of the same team. Tap one to rename or delete it.") {
                if filteredGroups.isEmpty {
                    FilaSinLista(cargando: viewModel.isLoading, motivo: viewModel.appGroups.isEmpty ? viewModel.loadErrors[.appGroups] : nil,
                                 vacia: searchText.isEmpty ? "There are no App Groups in this account." : "No App Group matches the search.") {
                        await viewModel.fetchAppGroups(presentingViewController: presentingViewController)
                    }
                } else {
                    ForEach(filteredGroups, id: \.identifier) { group in
                        SwiftUI.Button {
                            editGroupName = group.name
                            groupToEdit = group
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(name(of: group))
                                        .font(.headline)
                                        .foregroundColor(.white)
                                    Text(group.groupIdentifier)
                                        .font(.subheadline)
                                        .foregroundColor(.apoyo)
                                }
                                .multilineTextAlignment(.leading)
                                Spacer(minLength: 0)
                                Image(systemName: "chevron.right")
                                    .font(.footnote.weight(.semibold))
                                    .foregroundColor(.apoyo)
                                    .accessibilityHidden(true)
                            }
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                        }
                        #if !os(tvOS)
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            SwiftUI.Button(role: .destructive) {
                                groupToDelete = group
                                showDeleteConfirmation = true
                            } label: {
                                Label("Delete", systemImage: "trash")
                            }
                            .tint(.borrar)

                            SwiftUI.Button {
                                editGroupName = group.name
                                groupToEdit = group
                            } label: {
                                Label("Edit", systemImage: "pencil")
                            }
                            .tint(.indigo)
                        }
                        #endif
                        .contextMenu {
                            SwiftUI.Button {
                                editGroupName = group.name
                                groupToEdit = group
                            } label: {
                                Label("Edit Name", systemImage: "pencil")
                            }
                            #if !os(tvOS)
                            SwiftUI.Button {
                                UIPasteboard.general.string = group.groupIdentifier
                            } label: {
                                Label("Copy Identifier", systemImage: "doc.on.doc")
                            }
                            #endif
                            SwiftUI.Button(role: .destructive) {
                                groupToDelete = group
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
        .searchable(text: $searchText, placement: .navigationBarDrawer(displayMode: .automatic), prompt: "Search App Groups")
        #else
        .listStyle(GroupedListStyle())
        #endif
        .navigationTitle("App Groups")
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                SwiftUI.Button {
                    newGroupName = ""
                    newGroupIdentifier = "group."
                    showCreateSheet = true
                } label: {
                    Image(systemName: "plus")
                        .accessibilityLabel(Text("Create App Group"))
                }
            }
        }
        .refreshable {
            await viewModel.fetchAppGroups(presentingViewController: presentingViewController, isPullToRefresh: true)
        }
        .sheet(isPresented: $showCreateSheet) {
            HojaDelPortal(viewModel: viewModel, titulo: "Create App Group", boton: "Create", lista: canCreate, cerrar: { showCreateSheet = false }, mandar: create) {
                SeccionDeAjustes(titulo: "App Group Details", nota: "The identifier starts with “group.”, like group.com.example.shared, and nobody else can be using it.") {
                    TextField("Name (e.g. Shared Storage)", text: $newGroupName, prompt: .ejemplo("Name (e.g. Shared Storage)"))
                    TextField("Group Identifier", text: $newGroupIdentifier, prompt: .ejemplo("Group Identifier"))
                        .autocapitalization(.none)
                        .disableAutocorrection(true)
                }
            }
        }
        .sheet(item: $groupToEdit) { group in
            HojaDelPortal(viewModel: viewModel, titulo: "Edit App Group", boton: "Save", lista: canRename(group), cerrar: { groupToEdit = nil }, mandar: { await rename(group) }) {
                SeccionDeAjustes(titulo: "Name", nota: "Apple only accepts letters, numbers and spaces. The identifier can't be changed.") {
                    TextField("Name (e.g. Shared Storage)", text: $editGroupName, prompt: .ejemplo("Name (e.g. Shared Storage)"))
                }

                SeccionDeAjustes(titulo: "Identifier") {
                    Text(group.groupIdentifier)
                        .foregroundColor(.apoyo)
                        .seleccionable()
                }

                SeccionDeAjustes {
                    BotonDeFila(texto: "Delete App Group", icono: "trash", color: .mal, trabajando: viewModel.isActionLoading) {
                        showSheetDeleteConfirmation = true
                    }
                }
            }
            .alert(isPresented: $showSheetDeleteConfirmation) {
                Alert(
                    title: Text("Delete App Group?"),
                    message: Text(deleteMessage(for: group)),
                    primaryButton: .destructive(Text("Delete")) {
                        Task {
                            let success = await viewModel.deleteAppGroup(group, presentingViewController: presentingViewController)
                            if success {
                                groupToEdit = nil
                            }
                        }
                    },
                    secondaryButton: .cancel(Text("Cancel"))
                )
            }
        }
        .alert(isPresented: $showDeleteConfirmation) {
            Alert(
                title: Text("Delete App Group?"),
                message: Text(groupToDelete.map(deleteMessage) ?? ""),
                primaryButton: .destructive(Text("Delete")) {
                    if let target = groupToDelete {
                        Task {
                            _ = await viewModel.deleteAppGroup(target, presentingViewController: presentingViewController)
                        }
                    }
                },
                secondaryButton: .cancel(Text("Cancel"))
            )
        }
        .pantallaDelPortal(viewModel)
    }

    private func name(of group: ALTAppGroup) -> String {
        group.name.isEmpty ? group.groupIdentifier : group.name
    }

    private var canCreate: Bool {
        let identifier = newGroupIdentifier.trimmingCharacters(in: .whitespacesAndNewlines)
        return !newGroupName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && identifier.hasPrefix("group.") && identifier.count > "group.".count
    }

    private func create() async {
        let name = newGroupName.trimmingCharacters(in: .whitespacesAndNewlines)
        let identifier = newGroupIdentifier.trimmingCharacters(in: .whitespacesAndNewlines)
        if await viewModel.createAppGroup(name: name, groupIdentifier: identifier, presentingViewController: presentingViewController) {
            showCreateSheet = false
        }
    }

    private func canRename(_ group: ALTAppGroup) -> Bool {
        let name = editGroupName.trimmingCharacters(in: .whitespacesAndNewlines)
        return !name.isEmpty && name != group.name
    }

    private func rename(_ group: ALTAppGroup) async {
        if await viewModel.updateAppGroup(group, newName: editGroupName.trimmingCharacters(in: .whitespacesAndNewlines), presentingViewController: presentingViewController) {
            groupToEdit = nil
        }
    }

    /// Borrar un grupo no se nota hasta que la app se vuelve a firmar. Por eso se dice ahora qué apps lo llevan.
    private func deleteMessage(for group: ALTAppGroup) -> String {
        let what = String(format: NSLocalizedString("“%@” will be deleted from your Apple account. This can't be undone.", comment: ""), group.groupIdentifier)
        let apps = Firma.informes.apps(conGrupo: group.groupIdentifier)
        if apps.isEmpty {
            return what + "\n\n" + NSLocalizedString("None of the apps with a signing report on this iPhone use it.", comment: "")
        }
        return what + "\n\n" + String(format: NSLocalizedString("On this iPhone it is used by: %@. The next time they are signed, they lose what they share with their widget or their extensions.", comment: ""), apps.joined(separator: ", "))
    }
}
