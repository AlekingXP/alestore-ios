//
//  CertificatePortalDetailView.swift
//  SideStore
//
//  Created by Magesh K on 8/9/26.
//  Copyright © 2026 SideStore. All rights reserved.
//

import SwiftUI
import SideSign

struct CertificatePortalDetailView: View {
    let certificate: ALTX509Certificate
    @ObservedObject var viewModel: DeveloperServicesViewModel
    weak var presentingViewController: UIViewController?
    @Environment(\.presentationMode) var presentationMode

    @State private var showRevokeAlert = false

    private var isExpired: Bool {
        certificate.expiryDate < Date()
    }

    var body: some View {
        List {
            SeccionDeAjustes(titulo: "Certificate Details") {
                InfoRow(label: "Name", value: certificate.name)
                InfoRow(label: "Serial Number", value: certificate.serialNumber)
                if let identifier = certificate.identifier {
                    InfoRow(label: "Certificate ID", value: identifier)
                }
                if let certType = certificate.certificateType {
                    InfoRow(label: "Certificate Type", value: certType)
                }
                if let typeName = certificate.certificateTypeName {
                    InfoRow(label: "Type Name", value: typeName)
                }
                if let managed = certificate.isManaged {
                    InfoRow(label: "Managed", value: managed ? NSLocalizedString("Yes, by Xcode Cloud", comment: "") : NSLocalizedString("No", comment: ""))
                }
                if let platform = certificate.platform {
                    InfoRow(label: "Platform", value: platform)
                }
                if let machineName = certificate.machineName {
                    InfoRow(label: "Machine Name", value: machineName)
                }
                if let machineIdentifier = certificate.machineIdentifier {
                    InfoRow(label: "Machine Identifier", value: machineIdentifier)
                }
                if let createdBy = certificate.requesterFirstName {
                    InfoRow(label: "Created By", value: createdBy)
                }
                if let email = certificate.requesterEmail {
                    InfoRow(label: "Requester Email", value: email)
                }
                if let teamName = viewModel.team?.name {
                    InfoRow(label: "Team Name", value: teamName)
                }
                if let teamID = viewModel.team?.identifier {
                    InfoRow(label: "Team Identifier", value: teamID)
                }
                InfoRow(label: "Created Date", value: formatDate(certificate.creationDate))
                InfoRow(label: "Expiration Date", value: formatDate(certificate.expiryDate), valueColor: isExpired ? .mal : .primary)
                InfoRow(label: "Status", value: isExpired ? NSLocalizedString("Out of date", comment: "") : NSLocalizedString("Valid", comment: ""), valueColor: isExpired ? .mal : .bien)
            }

            SeccionDeAjustes(nota: "A revoked certificate never works again: the apps signed with it stop opening, and its profiles have to be made again.") {
                BotonDeFila(texto: "Revoke Certificate", icono: "trash", color: .mal, trabajando: viewModel.isActionLoading) {
                    showRevokeAlert = true
                }
            }
        }
        #if !os(tvOS)
        .listStyle(InsetGroupedListStyle())
        #else
        .listStyle(GroupedListStyle())
        #endif
        .navigationTitle(Text(verbatim: certificate.name))
        .refreshable {
            await viewModel.fetchCertificates(presentingViewController: presentingViewController, isPullToRefresh: true)
        }
        .alert(isPresented: $showRevokeAlert) {
            Alert(
                title: Text("Revoke Certificate?"),
                message: Text("“\(certificate.name)” will stop working for good, and the apps signed with it will stop opening. This can't be undone."),
                primaryButton: .destructive(Text("Revoke")) {
                    Task {
                        let success = await viewModel.revokeCertificate(certificate, presentingViewController: presentingViewController)
                        if success {
                            presentationMode.wrappedValue.dismiss()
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
        formatter.timeStyle = .short
        return formatter.string(from: date)
    }
}
