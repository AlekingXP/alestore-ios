//
//  OperationError.swift
//  SideStore
//
//  Created by Magesh K on 3/9/26.
//  Copyright © 2026 SideStore. All rights reserved.
//

import Foundation

public enum OperationError: LocalizedError, CustomNSError, Sendable, Equatable {
    case noInstalledApps
    case noSources
    case notAuthenticated
    case timedOut
    case unableToConnectSideJIT
    case unableToRespondSideJITDevice
    case unknownResult

    case cacheClearError(errors: [String])
    case certificateExpired(appName: String)
    case certificateRevoked(appName: String)
    case customCertificateExpired(appName: String, activeTeam: String)
    case customCertificateRevoked(appName: String, activeTeam: String)
    case forbidden(failureReason: String, file: String = #fileID, line: UInt = #line)
    case invalidApp(reason: String)
    case invalidPairingFile(reason: String)
    case invalidParameters(String)
    case invalidResponse(reason: String)
    case invalidVPN(reason: String)
    case minimuxerNotStarted(reason: String)
    case missingAppBundle(reason: String)
    case missingAppGroup(name: String)
    case missingInfoPlist(reason: String)
    case missingProvisioningProfile(reason: String)
    case missingUpdate(appName: String)
    case noConnection(reason: String)
    case noDevice(reason: String)
    case noVPN(reason: String)
    case notReachable(reason: String)
    case openAppFailed(name: String)
    case pairingNotComplete(reason: String)
    case pledgeInactive(appName: String)
    case SideJITIssue(error: String)
    case unknownUDID(reason: String)

    public static var cancelled: CancellationError { CancellationError() }

    public var rawDescription: String {
        switch self {
        case .noInstalledApps:
            return NSLocalizedString("There are no active sideloaded apps to refresh.", comment: "")
        case .noSources:
            return NSLocalizedString("There are no AleStore sources.", comment: "")
        case .notAuthenticated:
            return NSLocalizedString("You are not signed in.", comment: "")
        case .timedOut:
            return NSLocalizedString("The operation timed out.", comment: "")
        case .unableToConnectSideJIT:
            return NSLocalizedString("Unable to connect to SideJITServer. Please check that you are on the same Wi-Fi of and your Firewall has been set correctly on your server.", comment: "")
        case .unableToRespondSideJITDevice:
            return NSLocalizedString("SideJITServer is unable to connect to your iDevice. Please make sure you have paired your iDevice by running 'SideJITServer -y', or try refreshing SideJITServer from Settings.", comment: "")
        case .unknownResult:
            return NSLocalizedString("The operation returned an unknown result.", comment: "")

        case .cacheClearError(let errors):
            return String(format: NSLocalizedString("An error occurred while clearing the cache: %@", comment: ""), errors.joined(separator: "\n"))
        case .certificateExpired(let appName):
            return String(format: NSLocalizedString("The signing certificate used to install “%@” has expired. Please re-sign or reinstall the app.", comment: ""), appName)
        case .certificateRevoked(let appName):
            return String(format: NSLocalizedString("The signing certificate used to install “%@” was revoked on the Apple Developer portal. Please re-sign or reinstall the app.", comment: ""), appName)
        case .customCertificateExpired(_, let activeTeam):
            return String(format: NSLocalizedString("Your active custom/third-party signing certificate (Team: %@) has expired.\n\nIf you did not intend to use a custom certificate, please reset it in Settings -> Advanced -> Certificates.", comment: ""), activeTeam)
        case .customCertificateRevoked(_, let activeTeam):
            return String(format: NSLocalizedString("Your active custom/third-party signing certificate (Team: %@) was revoked on the Developer Portal.\n\nIf you did not intend to use a custom certificate, please reset it in Settings -> Advanced -> Certificates.", comment: ""), activeTeam)
        case .forbidden(let reason, _, _):
            return reason
        case .invalidApp(let reason):
            return String(format: NSLocalizedString("The app is in an invalid format: %@", comment: ""), reason)
        case .invalidPairingFile(let reason):
            return String(format: NSLocalizedString("The current pairing file is invalid. Reason: %@\n\nPlease make sure to input a valid pairing file! If the issue persists, replace your pairing with iloader or idevice_pair.", comment: ""), reason)
        case .invalidParameters(let msg):
            return String(format: NSLocalizedString("Invalid parameters: \n%@", comment: ""), msg)
        case .invalidResponse(let reason):
            return String(format: NSLocalizedString("Invalid server response: %@", comment: ""), reason)
        case .invalidVPN(let reason):
            return String(format: NSLocalizedString("The tunnel is off. Open WireGuard, turn on the AleStore tunnel (or Loopback) and try again with Wi-Fi on.\n\nDetail: %@", comment: ""), reason)
        case .minimuxerNotStarted(let reason):
            return String(format: NSLocalizedString("Minimuxer has not been started yet: %@\n\nPlease complete pairing or start minimuxer before performing operations.", comment: ""), reason)
        case .missingAppBundle(let reason):
            return String(format: NSLocalizedString("The app bundle could not be found: %@", comment: ""), reason)
        case .missingAppGroup(let name):
            return String(format: NSLocalizedString("AleStore's shared app group “%@” could not be accessed.", comment: ""), name)
        case .missingInfoPlist(let reason):
            return String(format: NSLocalizedString("The app's Info.plist could not be found: %@", comment: ""), reason)
        case .missingProvisioningProfile(let reason):
            return String(format: NSLocalizedString("A provisioning profile for the app could not be found: %@", comment: ""), reason)
        case .missingUpdate(let appName):
            return String(format: NSLocalizedString("No supported update could be found for “%@”.", comment: ""), appName)
        case .noConnection(let reason):
            return String(format: NSLocalizedString("Network Connection Error:\n%@\n\nPlease connect to Wi-Fi before attempting further operations.", comment: ""), reason)
        case .noDevice(let reason):
            return String(format: NSLocalizedString("AleStore can't reach this iPhone through the tunnel. Close SideStore and siboot completely, check that WireGuard is on, and open AleStore again.\n\nDetail: %@", comment: ""), reason)
        case .noVPN(let reason):
            return String(format: NSLocalizedString("The tunnel is off. Open WireGuard, turn on the AleStore tunnel (or Loopback) and try again with Wi-Fi on.\n\nDetail: %@", comment: ""), reason)
        case .notReachable(let reason):
            return reason.isEmpty ? NSLocalizedString("Device is not reachable at the specified IP or Endpoint.", comment: "") : reason
        case .openAppFailed(let name):
            return String(format: NSLocalizedString("AleStore was denied permission to launch %@.", comment: ""), name)
        case .pairingNotComplete(let reason):
            return String(format: NSLocalizedString("The pairing file is missing. Go to Settings › Pairing, tap Remote Pairing File and choose it. Then close AleStore and open it again.\n\nDetail: %@", comment: ""), reason)
        case .pledgeInactive(let appName):
            return String(format: NSLocalizedString("Your pledge is no longer active. Please renew it to continue using %@ normally.", comment: ""), appName)
        case .SideJITIssue(let error):
            return String(format: NSLocalizedString("An error occurred while using SideJIT: %@", comment: ""), error)
        case .unknownUDID(let reason):
            return String(format: NSLocalizedString("AleStore could not determine this device's UDID: %@\n\nPlease replace your pairing using iloader or idevice_pair.", comment: ""), reason)
        }
    }

    public var errorDescription: String? {
        return self.failureReason
    }

    public var failureReason: String? {
        return NSLocalizedString(self.rawDescription, comment: "")
    }

    public var recoverySuggestion: String? {
        switch self {
        case .invalidPairingFile:
            return NSLocalizedString("Import a valid mobiledevicepairing file.", comment: "")
        case .invalidVPN, .noVPN:
            return NSLocalizedString("Make sure the tunnel is on in WireGuard!", comment: "")
        case .noConnection:
            return NSLocalizedString("Connect to a Wi-Fi network, Bridge or a Wired network connection!", comment: "")
        default:
            return nil
        }
    }
}
