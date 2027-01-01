//
//  OperationStep.swift
//  SideStore
//
//  Created by Magesh K on 30/07/26.
//  Copyright © 2026 AltStore. All rights reserved.
//

import Foundation

protocol OperationStep: Equatable, Hashable {}

extension PipelineStep {
    /// Qué se está haciendo, dicho para la persona. Nada en los pasos que duran un instante: sigue lo que decía el anterior.
    var title: String? {
        switch self {
        case .downloadApp: return NSLocalizedString("Downloading…", comment: "")
        case .analizarPaquete: return NSLocalizedString("Checking the app…", comment: "")
        case .updateAppCertificate, .verifyCertificate, .fetchProvisioningProfiles: return NSLocalizedString("Asking Apple for its permissions…", comment: "")
        case .resignApp: return NSLocalizedString("Signing…", comment: "")
        case .sendApp: return NSLocalizedString("Sending it to the device…", comment: "")
        case .installApp: return NSLocalizedString("Installing…", comment: "")
        case .refreshApp: return NSLocalizedString("Renewing…", comment: "")
        case .backupAppData: return NSLocalizedString("Saving its data…", comment: "")
        case .restoreAppData: return NSLocalizedString("Giving its data back…", comment: "")
        default: return nil
        }
    }
    
    /// Firmar y revisar lo firmado son un solo paso, y la segunda mitad es tan larga como la primera.
    static var checkingTitle: String { NSLocalizedString("Checking the signature…", comment: "") }
}

enum PipelineStep: OperationStep {
    case analizarPaquete
    case backupAppData
    case cacheApp
    case cleanStagedApp
    case deactivateApp
    case downloadApp
    case exportResignedIPA
    case fetchProvisioningProfiles
    case installApp
    case markAppInactive
    case stageBackupApp
    case changeAppIcon
    case prepareAppExtensionBundleIDs
    case preflightChecks
    case refreshApp
    case removeApp
    case removeBackupData
    case removeAppExtensions
    case resignApp
    case restoreAppData
    case sendApp
    case stageApp
    case uninstallApp
    case userCustomization
    case verifyApp
    case verifyCertificate
    case updateAppCertificate
    case embedSigningCert
    case cacheSigningCert
    case cacheResignedMetadata
    case patchInfoPlist
    case createIPA
    case setAsideSignedApp
    case useBackupApp
    case useSignedApp
    case markAppActive

    fileprivate static let stepMap: [ObjectIdentifier: PipelineStep] = [
        ObjectIdentifier(AnalizarPaqueteOperation.self):                  .analizarPaquete,
        ObjectIdentifier(PerformBackupRestoreOperation.self):             .backupAppData,
        ObjectIdentifier(CacheAppOperation.self):                         .cacheApp,
        ObjectIdentifier(CacheSigningCertOperation.self):                 .cacheSigningCert,
        ObjectIdentifier(CacheResignedMetadataOperation.self):            .cacheResignedMetadata,
        ObjectIdentifier(PatchInfoPlistOperation.self):                   .patchInfoPlist,
        ObjectIdentifier(CleanStagedAppOperation.self):                   .cleanStagedApp,
        ObjectIdentifier(DeactivateAppOperation.self):                    .deactivateApp,
        ObjectIdentifier(DownloadAppOperation.self):                      .downloadApp,
        ObjectIdentifier(ExportResignedIpaOperation.self):                .exportResignedIPA,
        ObjectIdentifier(FetchProvisioningProfilesOperation.self):        .fetchProvisioningProfiles,
        ObjectIdentifier(InstallAppOperation.self):                       .installApp,
        ObjectIdentifier(MarkAppInactiveOperation.self):                  .markAppInactive,
        ObjectIdentifier(StageBackupAppOperation.self):                   .stageBackupApp,
        ObjectIdentifier(ChangeAppIconOperation.self):                    .changeAppIcon,
        ObjectIdentifier(PrepareAppExtensionBundleIDsOperation.self):     .prepareAppExtensionBundleIDs,
        ObjectIdentifier(PreflightChecksOperation.self):                  .preflightChecks,
        ObjectIdentifier(RefreshAppOperation.self):                       .refreshApp,
        ObjectIdentifier(RemoveBackupDataOperation.self):                 .removeBackupData,
        ObjectIdentifier(RemoveAppExtensionsOperation.self):              .removeAppExtensions,
        ObjectIdentifier(RemoveAppOperation.self):                        .removeApp,
        ObjectIdentifier(ResignAppOperation.self):                        .resignApp,
        ObjectIdentifier(CreateIpaOperation.self):                        .createIPA,
        ObjectIdentifier(SendAppOperation.self):                          .sendApp,
        ObjectIdentifier(StageAppOperation.self):                         .stageApp,
        ObjectIdentifier(UninstallAppOperation.self):                     .uninstallApp,
        ObjectIdentifier(UserCustomizationOperation.self):                .userCustomization,
        ObjectIdentifier(VerifyAppOperation.self):                        .verifyApp,
        ObjectIdentifier(VerifyCertificateOperation.self):                .verifyCertificate,
        ObjectIdentifier(UpdateAppCertificateOperation.self):             .updateAppCertificate,
        ObjectIdentifier(EmbedSigningCertOperation.self):                 .embedSigningCert,
    ]

    static func step(for type: Any.Type) -> PipelineStep? {
        stepMap[ObjectIdentifier(type)]
    }

    static func step(for operation: Any) -> PipelineStep? {
        if let backupOp = operation as? PerformBackupRestoreOperation {
            return backupOp.action == .backup ? .backupAppData : .restoreAppData
        }
        if let swapOp = operation as? SwapSignedAppOperation {
            switch swapOp.action {
            case .setAside: return .setAsideSignedApp
            case .use(.backupApp): return .useBackupApp
            case .use(.app): return .useSignedApp
            }
        }
        if let markOp = operation as? MarkAppInactiveOperation {
            return markOp.active ? .markAppActive : .markAppInactive
        }
        return step(for: type(of: operation))
    }
}

enum StandaloneStep: OperationStep {
    case signIn
    case preflightChecks
    case backgroundRefreshApps
    case clearAppCache
    case enableJIT
    case syncAppIDs
    case fetchSource
    case scheduleExpirationWarningNotification
    case injectBatchProfiles
    case unknown

    fileprivate static let stepMap: [ObjectIdentifier: StandaloneStep] = [
        ObjectIdentifier(SignInOperation.self):                                  .signIn,
        ObjectIdentifier(PreflightChecksOperation.self):                         .preflightChecks,
        ObjectIdentifier(BackgroundRefreshAppsOperation.self):                   .backgroundRefreshApps,
        ObjectIdentifier(ClearAppCacheOperation.self):                           .clearAppCache,
        ObjectIdentifier(EnableJITOperation.self):                               .enableJIT,
        ObjectIdentifier(SyncAppIDsOperation.self):                              .syncAppIDs,
        ObjectIdentifier(FetchSourceOperation.self):                             .fetchSource,
        ObjectIdentifier(ScheduleExpirationWarningNotificationOperation.self):   .scheduleExpirationWarningNotification,
        ObjectIdentifier(InjectBatchProfilesOperation.self):                     .injectBatchProfiles,
    ]

    static func step(for type: Any.Type) -> StandaloneStep? {
        stepMap[ObjectIdentifier(type)] ?? .unknown
    }
}
