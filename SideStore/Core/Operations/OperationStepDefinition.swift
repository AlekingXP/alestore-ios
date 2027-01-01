//
//  OperationStepDefinition.swift
//  SideStore
//
//  Created by Magesh K on 30/07/26.
//  Copyright © 2026 AltStore. All rights reserved.
//

import Foundation

struct PipelineExecutionStep: Hashable {
    let step: PipelineStep
    let weight: Int64

    init(_ step: PipelineStep, _ weight: Int64) {
        self.step = step
        self.weight = weight
    }
}

struct StandaloneExecutionStep: Hashable {
    let step: StandaloneStep
    let weight: Int64
    let maxReuse: Int
    let resetProgress: Bool

    init(_ step: StandaloneStep, _ weight: Int64, maxReuse: Int = 1, resetProgress: Bool = false) {
        self.step = step
        self.weight = weight
        self.maxReuse = maxReuse
        self.resetProgress = resetProgress
    }
}

// `PipelineStepDefinition` defines the exact step sequences for all application operations.
//  NOTE: A pipeline step CANNOT contain another pipeline step nor any standalone steps.
//        Nesting or executing pipeline steps recursively inside a step is strictly disallowed by design to keep pipeline explicit
struct PipelineStepDefinition {
    static let install: [PipelineExecutionStep] = [
        PipelineExecutionStep(.downloadApp,                      20),
        PipelineExecutionStep(.analizarPaquete,                   1), // antes que nada lea sus programas: uno dañado cerraría AleStore
        PipelineExecutionStep(.verifyApp,                         1),
        PipelineExecutionStep(.cacheApp,                          1),
        PipelineExecutionStep(.stageApp,                          1),
        PipelineExecutionStep(.userCustomization,                 2),
        PipelineExecutionStep(.updateAppCertificate,              5),
        PipelineExecutionStep(.verifyCertificate,                 5),
        PipelineExecutionStep(.changeAppIcon,                     1),
        PipelineExecutionStep(.removeAppExtensions,               6),
        PipelineExecutionStep(.fetchProvisioningProfiles,        10),
        PipelineExecutionStep(.prepareAppExtensionBundleIDs,      1),
        PipelineExecutionStep(.embedSigningCert,                  1),
        PipelineExecutionStep(.resignApp,                        15),
        PipelineExecutionStep(.createIPA,                         2),
        PipelineExecutionStep(.exportResignedIPA,                 1),
        PipelineExecutionStep(.sendApp,                          18),
        PipelineExecutionStep(.installApp,                       15),
        PipelineExecutionStep(.cacheSigningCert,                  1),
        PipelineExecutionStep(.cacheResignedMetadata,             1),
        PipelineExecutionStep(.cleanStagedApp,                    1)
    ]

    static let resign: [PipelineExecutionStep] = [
        PipelineExecutionStep(.stageApp,                          2),
        PipelineExecutionStep(.patchInfoPlist,                    1),
        PipelineExecutionStep(.updateAppCertificate,              5),
        PipelineExecutionStep(.verifyCertificate,                 5),
        PipelineExecutionStep(.changeAppIcon,                     2),
        PipelineExecutionStep(.removeAppExtensions,               6),
        PipelineExecutionStep(.fetchProvisioningProfiles,        15),
        PipelineExecutionStep(.prepareAppExtensionBundleIDs,      2),
        PipelineExecutionStep(.embedSigningCert,                  1),
        PipelineExecutionStep(.resignApp,                        18),
        PipelineExecutionStep(.createIPA,                         2),
        PipelineExecutionStep(.exportResignedIPA,                 2),
        PipelineExecutionStep(.sendApp,                          18),
        PipelineExecutionStep(.installApp,                       21),
        PipelineExecutionStep(.cacheSigningCert,                  1),
        PipelineExecutionStep(.cacheResignedMetadata,             1),
        PipelineExecutionStep(.cleanStagedApp,                    1)
    ]

    static let refresh: [PipelineExecutionStep] = [
        PipelineExecutionStep(.updateAppCertificate,              5),
        PipelineExecutionStep(.verifyCertificate,                10),
        PipelineExecutionStep(.fetchProvisioningProfiles,        45),
        PipelineExecutionStep(.cacheResignedMetadata,             1),
        PipelineExecutionStep(.refreshApp,                       39)
    ]

    static let activateLegacy: [PipelineExecutionStep] = [
        PipelineExecutionStep(.updateAppCertificate,              5),
        PipelineExecutionStep(.verifyCertificate,                10),
        PipelineExecutionStep(.fetchProvisioningProfiles,        45),
        PipelineExecutionStep(.cacheResignedMetadata,             1),
        PipelineExecutionStep(.refreshApp,                       39)
    ]

    /// El ayudante de respaldos y la app, firmados y revisados los dos antes de tocar el teléfono. Si la app no se puede volver a firmar, se sabe mientras sigue
    /// en su sitio. El ayudante va primero: así el perfil más nuevo de Apple es el de la app, que es la que se queda.
    private static let signBackupAppAndApp: [PipelineExecutionStep] = [
        PipelineExecutionStep(.stageBackupApp,                    1),
        PipelineExecutionStep(.updateAppCertificate,              1),
        PipelineExecutionStep(.verifyCertificate,                 2),
        PipelineExecutionStep(.fetchProvisioningProfiles,         4),
        PipelineExecutionStep(.prepareAppExtensionBundleIDs,      1),
        PipelineExecutionStep(.embedSigningCert,                  1), // que tampoco lleve llave, ni ocupe el lugar de la propia AleStore
        PipelineExecutionStep(.resignApp,                         3),
        PipelineExecutionStep(.createIPA,                         1),
        PipelineExecutionStep(.exportResignedIPA,                 1),
        PipelineExecutionStep(.setAsideSignedApp,                 1),
        PipelineExecutionStep(.stageApp,                          2),
        PipelineExecutionStep(.changeAppIcon,                     1),
        PipelineExecutionStep(.removeAppExtensions,               1),
        PipelineExecutionStep(.fetchProvisioningProfiles,         5),
        PipelineExecutionStep(.prepareAppExtensionBundleIDs,      1),
        PipelineExecutionStep(.embedSigningCert,                  1),
        PipelineExecutionStep(.resignApp,                        10),
        PipelineExecutionStep(.createIPA,                         2),
        PipelineExecutionStep(.exportResignedIPA,                 1),
        PipelineExecutionStep(.setAsideSignedApp,                 1)
    ]                                                         // 41
    
    /// El ayudante ocupa el lugar de la app. Desde aquí hasta que ella vuelve no se cancela: se termina o se deshace.
    private static let putBackupApp: [PipelineExecutionStep] = [
        PipelineExecutionStep(.useBackupApp,                      1),
        PipelineExecutionStep(.sendApp,                           6),
        PipelineExecutionStep(.installApp,                        8)
    ]                                                         // 15
    
    /// La app vuelve a su lugar, tal como se aprobó.
    private static let putAppBack: [PipelineExecutionStep] = [
        PipelineExecutionStep(.useSignedApp,                      1),
        PipelineExecutionStep(.sendApp,                           8),
        PipelineExecutionStep(.installApp,                       10),
        PipelineExecutionStep(.cacheSigningCert,                  1),
        PipelineExecutionStep(.cacheResignedMetadata,             1)
    ]                                                         // 21
    
    static let activate: [PipelineExecutionStep] = signBackupAppAndApp + putBackupApp + [
        PipelineExecutionStep(.restoreAppData,                   20)
    ] + putAppBack + [
        PipelineExecutionStep(.removeBackupData,                  2),
        PipelineExecutionStep(.cleanStagedApp,                    1)
    ]

    static let deactivateLegacy: [PipelineExecutionStep] = [
        PipelineExecutionStep(.deactivateApp,                   100)
    ]

    static let deactivate: [PipelineExecutionStep] = signBackupAppAndApp + putBackupApp + [
        PipelineExecutionStep(.backupAppData,                    25),
        // se apunta antes de quitarla: si AleStore se cierra entre las dos cosas, la app sigue en la lista con su respaldo
        PipelineExecutionStep(.markAppInactive,                   2),
        PipelineExecutionStep(.uninstallApp,                     16),
        PipelineExecutionStep(.cleanStagedApp,                    1)
    ]

    static let backup: [PipelineExecutionStep] = signBackupAppAndApp + putBackupApp + [
        PipelineExecutionStep(.backupAppData,                    22)
    ] + putAppBack + [
        PipelineExecutionStep(.cleanStagedApp,                    1)
    ]

    static let restoreLegacy: [PipelineExecutionStep] = [
        PipelineExecutionStep(.updateAppCertificate,              5),
        PipelineExecutionStep(.verifyCertificate,                10),
        PipelineExecutionStep(.fetchProvisioningProfiles,        45),
        PipelineExecutionStep(.cacheResignedMetadata,             1),
        PipelineExecutionStep(.refreshApp,                       39)
    ]

    static let restore = activate

    static let removeApp: [PipelineExecutionStep] = [
        PipelineExecutionStep(.removeBackupData,                 98),
        PipelineExecutionStep(.removeApp,                         2)
    ]

    static let removeDeactivatedApp = removeApp

    static let deleteApp: [PipelineExecutionStep] = [
        PipelineExecutionStep(.uninstallApp,                     96),
        PipelineExecutionStep(.removeBackupData,                  2),
        PipelineExecutionStep(.removeApp,                         2)
    ]

    static let reinstall = install

    static func steps(for operation: AppOperation) -> [PipelineExecutionStep] {
        switch operation {
        case .install, .update, .reinstall:
            return install
        case .resign:
            return resign
        case .refresh:
            return refresh
        case .activate:
            return UserDefaults.standard.isLegacyDeactivationSupported ? activateLegacy : activate
        case .deactivate:
            return UserDefaults.standard.isLegacyDeactivationSupported ? deactivateLegacy : deactivate
        case .backup:
            return backup
        case .restore:
            return UserDefaults.standard.isLegacyDeactivationSupported ? restoreLegacy : restore
        case .removeApp, .removeDeactivatedApp:
            return removeApp
        case .deleteApp:
            return deleteApp
        }
    }
}

struct StandaloneStepDefinition {
    static let signIn: [StandaloneExecutionStep] = [
        StandaloneExecutionStep(.signIn, 100)
    ]

    static let preflightChecks: [StandaloneExecutionStep] = [
        StandaloneExecutionStep(.preflightChecks, 100)
    ]

    static let backgroundRefreshApps: [StandaloneExecutionStep] = [
        StandaloneExecutionStep(.backgroundRefreshApps, 100)
    ]

    static let clearAppCache: [StandaloneExecutionStep] = [
        StandaloneExecutionStep(.clearAppCache, 100)
    ]

    static let enableJIT: [StandaloneExecutionStep] = [
        StandaloneExecutionStep(.enableJIT, 100)
    ]

    static let syncAppIDs: [StandaloneExecutionStep] = [
        StandaloneExecutionStep(.syncAppIDs, 100)
    ]

    static let scheduleExpirationWarningNotification: [StandaloneExecutionStep] = [
        StandaloneExecutionStep(.scheduleExpirationWarningNotification, 100)
    ]

    static let injectBatchProfiles: [StandaloneExecutionStep] = [
        StandaloneExecutionStep(.injectBatchProfiles, 100)
    ]
}

extension Array where Element == PipelineExecutionStep {
    static var install:              [PipelineExecutionStep] { PipelineStepDefinition.install              }
    static var reinstall:            [PipelineExecutionStep] { PipelineStepDefinition.reinstall            }
    static var resign:               [PipelineExecutionStep] { PipelineStepDefinition.resign               }
    static var refresh:              [PipelineExecutionStep] { PipelineStepDefinition.refresh              }
    static var activate:             [PipelineExecutionStep] { PipelineStepDefinition.activate             }
    static var deactivate:           [PipelineExecutionStep] { PipelineStepDefinition.deactivate           }
    static var backup:               [PipelineExecutionStep] { PipelineStepDefinition.backup               }
    static var restore:              [PipelineExecutionStep] { PipelineStepDefinition.restore              }
    static var removeApp:            [PipelineExecutionStep] { PipelineStepDefinition.removeApp            }
    static var removeDeactivatedApp: [PipelineExecutionStep] { PipelineStepDefinition.removeDeactivatedApp }
    static var deleteApp:            [PipelineExecutionStep] { PipelineStepDefinition.deleteApp            }
}

extension Array where Element == StandaloneExecutionStep {
    static var signIn:                                [StandaloneExecutionStep] { StandaloneStepDefinition.signIn                                }
    static var preflightChecks:                       [StandaloneExecutionStep] { StandaloneStepDefinition.preflightChecks                       }
    static var backgroundRefreshApps:                 [StandaloneExecutionStep] { StandaloneStepDefinition.backgroundRefreshApps                 }
    static var clearAppCache:                         [StandaloneExecutionStep] { StandaloneStepDefinition.clearAppCache                         }
    static var enableJIT:                             [StandaloneExecutionStep] { StandaloneStepDefinition.enableJIT                             }
    static var syncAppIDs:                            [StandaloneExecutionStep] { StandaloneStepDefinition.syncAppIDs                            }
    static var scheduleExpirationWarningNotification: [StandaloneExecutionStep] { StandaloneStepDefinition.scheduleExpirationWarningNotification }
    static var injectBatchProfiles:                   [StandaloneExecutionStep] { StandaloneStepDefinition.injectBatchProfiles                   }
}
