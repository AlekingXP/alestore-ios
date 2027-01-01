//
//  SetCertificateAlertViewController.swift
//  SideStore
//
//  Created by Magesh K on 1/8/26.
//  Copyright © 2026 SideStore. All rights reserved.
//

@preconcurrency import UIKit
import Foundation
import SideSign

final class SetCertificateAlertViewController: UIViewController {
    let installedApp: InstalledApp
    let targetCertificate: ALTX509Certificate
    let viewModel: CertificatesViewModel
    
    init(installedApp: InstalledApp, certificate: ALTX509Certificate, viewModel: CertificatesViewModel = CertificatesViewModel()) {
        self.installedApp = installedApp
        self.targetCertificate = certificate
        self.viewModel = viewModel
        super.init(nibName: nil, bundle: nil)
    }
    
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        
        let appCertSerial = installedApp.certificateSerialNumber
        var currentCertObj = viewModel.getSigningCertificate(for: installedApp)
        
        if currentCertObj == nil, let serial = appCertSerial {
            currentCertObj = viewModel.getLocalX509Certificate(serialNumber: serial)
        }
        
        let unknown = NSLocalizedString("N/A", comment: "")
        let currentName = currentCertObj?.name ?? unknown
        let currentMachine = currentCertObj?.machineName ?? unknown
        let currentSerial = currentCertObj?.serialNumber ?? appCertSerial ?? unknown
        let currentEmail = currentCertObj?.requesterEmail ?? unknown
        let currentBrief = getBriefInfo(for: currentCertObj?.data)
        let currentType = currentBrief.map { NSLocalizedString($0.type, comment: "") } ?? unknown
        let currentValidity = currentBrief != nil ? "\(currentBrief!.validFrom) - \(currentBrief!.validUntil)" : unknown

        let targetName = targetCertificate.name
        let targetMachine = targetCertificate.machineName ?? unknown
        let targetSerial = targetCertificate.serialNumber
        let targetEmail = targetCertificate.requesterEmail ?? unknown
        let targetBrief = getBriefInfo(for: targetCertificate.data)
        let targetType = targetBrief.map { NSLocalizedString($0.type, comment: "") } ?? unknown
        let targetValidity = targetBrief != nil ? "\(targetBrief!.validFrom) - \(targetBrief!.validUntil)" : unknown
        
        debugLog("[SetCertAlert] appName: '\(installedApp.name)', appCertSerial: '\(appCertSerial ?? "nil")'")
        debugLog("[SetCertAlert] currentCertObj found: \(currentCertObj != nil), serial: '\(currentSerial)', name: '\(currentName)', machine: '\(currentMachine)', email: '\(Tapar.correo(currentEmail))'")
        debugLog("[SetCertAlert] targetCert serial: '\(targetSerial)', name: '\(targetName)', machine: '\(targetMachine)', email: '\(Tapar.correo(targetEmail))'")
        
        let name = NSLocalizedString("Name", comment: "")
        let machine = NSLocalizedString("Machine Name", comment: "")
        let serial = NSLocalizedString("Serial Number", comment: "")
        let type = NSLocalizedString("Type", comment: "")
        let validity = NSLocalizedString("Validity Period", comment: "")
        let email = NSLocalizedString("Email", comment: "")

        let details = """
          • \(NSLocalizedString("App", comment: "")): \(installedApp.name)
          • \(NSLocalizedString("Bundle ID", comment: "")): \(installedApp.resignedBundleIdentifier)

        \(NSLocalizedString("CURRENT CERTIFICATE", comment: ""))
          • \(name): \(currentName)
          • \(machine): \(currentMachine)
          • \(serial): \(currentSerial)
          • \(type): \(currentType)
          • \(validity): \(currentValidity)
          • \(email): \(currentEmail)

        \(NSLocalizedString("NEW CERTIFICATE", comment: ""))
          • \(name): \(targetName)
          • \(machine): \(targetMachine)
          • \(serial): \(targetSerial)
          • \(type): \(targetType)
          • \(validity): \(targetValidity)
          • \(email): \(targetEmail)
        """
        
        let detailsLabel = UILabel()
        detailsLabel.text = details
        detailsLabel.font = .systemFont(ofSize: 11, weight: .regular)
        detailsLabel.textColor = .secondaryLabel
        detailsLabel.numberOfLines = 0
        detailsLabel.textAlignment = .left
        detailsLabel.translatesAutoresizingMaskIntoConstraints = false
        
        view.addSubview(detailsLabel)
        
        NSLayoutConstraint.activate([
            detailsLabel.topAnchor.constraint(equalTo: view.topAnchor, constant: 4),
            detailsLabel.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -4),
            detailsLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 10),
            detailsLabel.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -10)
        ])
        
        self.preferredContentSize = CGSize(width: 290, height: 290)
    }
}
