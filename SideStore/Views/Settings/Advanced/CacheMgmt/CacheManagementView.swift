//
//  CacheManagementView.swift
//  SideStore
//
//  Created by Magesh K on 2026-06-29.
//  Copyright © 2026 SideStore. All rights reserved.
//

import SwiftUI

struct CacheManagementView: View {
    @StateObject private var viewModel = CacheViewModel()
    @Environment(\.colorScheme) var colorScheme
    
    var body: some View {
        ZStack {
            if viewModel.isLoading && viewModel.internalApps.isEmpty && viewModel.resignedApps.isEmpty {
                ProgressView("Loading Cache...")
                    .scaleEffect(1.1)
            } else {
                List {
                    Section(header: Text("Internal App Cache").foregroundColor(.explanation),
                            footer: Text("Cached unzipped app bundles stored in AleStore's private container. These are used during automatic background refreshes and resigns.").foregroundColor(.explanation)) {
                        if viewModel.internalApps.isEmpty {
                            Text("No cached internal apps.")
                                .foregroundColor(.explanation)
                                .italic()
                                .padding(.vertical, 4)
                        } else {
                            ForEach(viewModel.internalApps) { item in
                                CacheItemRow(item: item, onExport: {
                                    let appURL = item.url.appendingPathComponent("App.app")
                                    viewModel.activeExportURL = FileManager.default.fileExists(atPath: appURL.path) ? appURL : item.url
                                }, onDelete: {
                                    viewModel.itemToDelete = item
                                })
                            }
                            .onDelete { indexSet in
                                if let index = indexSet.first {
                                    viewModel.itemToDelete = viewModel.internalApps[index]
                                }
                            }
                        }
                    }
                    
                    Section(header: Text("Exported Resigned Apps").foregroundColor(.explanation),
                            footer: Text("Copies of signed app bundles exported to your Documents folder. These can be shared or retrieved via the Files app.").foregroundColor(.explanation)) {
                        if viewModel.resignedApps.isEmpty {
                            Text("No exported resigned apps.")
                                .foregroundColor(.explanation)
                                .italic()
                                .padding(.vertical, 4)
                        } else {
                            ForEach(viewModel.resignedApps) { item in
                                CacheItemRow(item: item, onExport: {
                                    viewModel.activeExportURL = item.url
                                }, onDelete: {
                                    viewModel.deleteItem(item)
                                })
                            }
                            .onDelete { indexSet in
                                if let index = indexSet.first {
                                    viewModel.deleteItem(viewModel.resignedApps[index])
                                }
                            }
                        }
                    }
                }
                #if !os(tvOS)
                .listStyle(InsetGroupedListStyle())
                #else
                .listStyle(GroupedListStyle())
                #endif
            }
            
            if viewModel.isLoading && !(viewModel.internalApps.isEmpty && viewModel.resignedApps.isEmpty) {
                Color.black.opacity(0.3)
                    .edgesIgnoringSafeArea(.all)
                
                ProgressView()
                    .padding()
                    #if !os(tvOS)
                    .background(RoundedRectangle(cornerRadius: 10).fill(Color(.systemBackground)))
                    #else
                    .background(RoundedRectangle(cornerRadius: 10).fill(Color.black.opacity(0.8)))
                    #endif
                    .shadow(radius: 10)
            }
        }
        .readableTitle(NSLocalizedString("Cache Management", comment: ""))
        .onAppear {
            viewModel.loadCacheItems()
        }
        .alert(isPresented: $viewModel.showErrorAlert) {
            Alert(
                title: Text("Error"),
                message: Text(viewModel.errorMessage ?? NSLocalizedString("An unknown error occurred.", comment: "")),
                dismissButton: .default(Text("OK"))
            )
        }
        .alert(isPresented: $viewModel.showDeleteAlert) {
            let appName = viewModel.itemToDelete?.name ?? NSLocalizedString("this app", comment: "")
            return Alert(
                title: Text("Delete Cached App?"),
                message: Text("If deleted, AleStore will require the original IPA file during reinstall, backup, resign, or refresh procedures. Are you sure you want to delete the cached app bundle for “\(appName)” ?"),
                primaryButton: .destructive(Text("Delete")) {
                    if let item = viewModel.itemToDelete {
                        viewModel.deleteItem(item)
                    }
                },
                secondaryButton: .cancel {
                    viewModel.itemToDelete = nil
                }
            )
        }
        .sheet(isPresented: Binding<Bool>(
            get: { viewModel.activeExportURL != nil },
            set: { if !$0 { viewModel.activeExportURL = nil } }
        )) {
            if let url = viewModel.activeExportURL {
                ActivityViewController(activityItems: [url])
            }
        }
    }
}

struct CacheItemRow: View {
    let item: CacheItem
    let onExport: () -> Void
    let onDelete: () -> Void
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// Con la letra más grande, lo que ocupa va debajo: al lado no dejaba leer ni el nombre.
    private var isLargeText: Bool { dynamicTypeSize.isAccessibilitySize }
    private var size: some View {
        Text(item.sizeString)
            .font(.subheadline)
            .foregroundColor(.explanation)
    }

    var body: some View {
        HStack(spacing: 12) {
            if let image = item.image {
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 40, height: 40)
                    .cornerRadius(8)
            } else {
                Image(systemName: "square.dashed")
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 40, height: 40)
                    .foregroundColor(.explanation)
                    .padding(4)
                    #if !os(tvOS)
                    .background(Color(.systemGray6))
                    #else
                    .background(Color.gray.opacity(0.2))
                    #endif
                    .cornerRadius(8)
            }
            
            VStack(alignment: .leading, spacing: 2) {
                Text(item.name)
                    .font(.body)
                    .fontWeight(.semibold)
                    .lineLimit(isLargeText ? nil : 1)

                if let bundleID = item.bundleIdentifier {
                    Text(bundleID)
                        .font(.caption)
                        .foregroundColor(.explanation)
                        .lineLimit(isLargeText ? nil : 1)
                }

                if isLargeText { size }
            }

            Spacer()

            if !isLargeText { size }
        }
        .padding(.vertical, 4)
        .contextMenu {
            SwiftUI.Button(action: onExport) {
                Label("Export/Share", systemImage: "square.and.arrow.up")
            }
            SwiftUI.Button(role: .destructive, action: onDelete) {
                Label("Delete Cache", systemImage: "trash")
            }
        }
    }
}
