//
//  CertificatesPortalListView.swift
//  SideStore
//
//  Created by Magesh K on 8/9/26.
//  Copyright © 2026 SideStore. All rights reserved.
//

import SwiftUI
import SideSign

struct CertificatesPortalListView: View {
    @ObservedObject var viewModel: DeveloperServicesViewModel
    weak var presentingViewController: UIViewController?

    @State private var searchText = ""
    @State private var certificateToRevoke: ALTX509Certificate? = nil
    @State private var showRevokeConfirmation = false

    private var filteredCertificates: [ALTX509Certificate] {
        if searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return viewModel.certificates
        }
        return viewModel.certificates.filter {
            $0.name.localizedCaseInsensitiveContains(searchText) ||
            ($0.machineName?.localizedCaseInsensitiveContains(searchText) == true) ||
            ($0.certificateType?.localizedCaseInsensitiveContains(searchText) == true) ||
            $0.serialNumber.localizedCaseInsensitiveContains(searchText)
        }
    }

    var body: some View {
        List {
            SeccionDeAjustes(titulo: "Certificates (\(viewModel.certificates.count))", nota: "These are the certificates in your Apple account. If you revoke one, the apps signed with it stop opening.") {
                if filteredCertificates.isEmpty {
                    FilaSinLista(cargando: viewModel.isLoading, motivo: viewModel.certificates.isEmpty ? viewModel.loadErrors[.certificates] : nil,
                                 vacia: searchText.isEmpty ? "There are no certificates in this account." : "No certificate matches the search.") {
                        await viewModel.fetchCertificates(presentingViewController: presentingViewController)
                    }
                } else {
                    ForEach(filteredCertificates, id: \.serialNumber) { cert in
                        NavigationLink(destination: CertificatePortalDetailView(certificate: cert, viewModel: viewModel, presentingViewController: presentingViewController)) {
                            CertificatePortalRow(certificate: cert, formatDate: formatDate)
                        }
                        #if !os(tvOS)
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            SwiftUI.Button(role: .destructive) {
                                certificateToRevoke = cert
                                showRevokeConfirmation = true
                            } label: {
                                Label("Revoke", systemImage: "trash")
                            }
                            .tint(.borrar)
                        }
                        #endif
                        .contextMenu {
                            SwiftUI.Button(role: .destructive) {
                                certificateToRevoke = cert
                                showRevokeConfirmation = true
                            } label: {
                                Label("Revoke", systemImage: "trash")
                            }
                        }
                    }
                }
            }
        }
        #if !os(tvOS)
        .listStyle(InsetGroupedListStyle())
        .searchable(text: $searchText, placement: .navigationBarDrawer(displayMode: .automatic), prompt: "Search Certificates")
        #else
        .listStyle(GroupedListStyle())
        #endif
        .navigationTitle("Certificates")
        .refreshable {
            await viewModel.fetchCertificates(presentingViewController: presentingViewController, isPullToRefresh: true)
        }
        .alert(isPresented: $showRevokeConfirmation) {
            Alert(
                title: Text("Revoke Certificate?"),
                message: Text("“\(certificateToRevoke?.name ?? "")” will stop working for good, and the apps signed with it will stop opening. This can't be undone."),
                primaryButton: .destructive(Text("Revoke")) {
                    if let cert = certificateToRevoke {
                        Task {
                            _ = await viewModel.revokeCertificate(cert, presentingViewController: presentingViewController)
                        }
                    }
                },
                secondaryButton: .cancel(Text("Cancel"))
            )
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

private struct CertificatePortalRow: View {
    let certificate: ALTX509Certificate
    let formatDate: (Date) -> String

    private var isExpired: Bool {
        certificate.expiryDate < Date()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(certificate.name)
                .font(.headline)

            HStack(spacing: 8) {
                Etiqueta(texto: isExpired ? "Out of date" : "Valid", color: isExpired ? .mal : .bien)
                if let type = certificate.certificateType {
                    Etiqueta(texto: LocalizedStringKey(type))
                }
            }

            Text(isExpired ? "Expired on \(formatDate(certificate.expiryDate))" : "Expires on \(formatDate(certificate.expiryDate))")
                .font(.footnote)
                .foregroundColor(isExpired ? .mal : .apoyo)

            if let machine = certificate.machineName {
                Text(machine)
                    .font(.subheadline)
                    .foregroundColor(.apoyo)
            }

            Text("Serial: \(certificate.serialNumber)")
                .font(.system(.caption, design: .monospaced))
                .foregroundColor(.apoyo)
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }
}
