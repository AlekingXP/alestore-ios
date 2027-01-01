//
//  Bundle+AltStore.swift
//  AltStore
//
//  Created by Riley Testut on 5/30/19.
//  Copyright © 2019 Riley Testut. All rights reserved.
//

import Foundation
import CodeSignKit

private let appGroupsLock = NSLock()
private nonisolated(unsafe) var appGroupsCache: [URL: (modDate: Date?, groups: [String])] = [:]

// @livecontainer
private extension Bundle {
    @objc dynamic static let activeBundle: Bundle = Bundle.main
    @objc dynamic static let storeAppBundleIdentifier = Bundle.Info.baseIdentifier
    @objc dynamic static let appbundleIdentifier = Bundle.Info.baseIdentifier
}

public extension Bundle
{
    struct Info
    {
        public static let activeBundle: Bundle = Bundle.activeBundle
        public static let activeBundleURL: URL = activeBundle.bundleURL
        public static let activeBundleVersion: String = {
            let info = activeBundle.infoDictionary
            let version = (info?["CFBundleShortVersionString"] as? String) ?? "?.?.?"
            let build = (info?["CFBundleVersion"] as? String).map { " (\($0))" } ?? "(????)"
            let beta = Self.beta.map { " beta \($0)" } ?? ""
            return NSLocalizedString(String(format: "Version %@%@", version, beta + build), comment: "SideStore Version")
        }()
        public static let activeBundleIdentifier: String = activeBundle.bundleIdentifier!
        public static let storeAppBundleIdentifier = Bundle.storeAppBundleIdentifier
        public static let appbundleIdentifier = Bundle.appbundleIdentifier
 
        /// Lo que Build.xcconfig dejó escrito en el Info.plist de la app, de su widget y de su ayudante. De ahí salen su grupo y su base de datos: la AleStore de
        /// pruebas lleva otro y no toca los de la de siempre.
        fileprivate static let baseIdentifier = Self.escrito("ALTBaseBundleIdentifier") ?? "net.ale-king-xp.alestore"
        /// Con qué enlaces se abre: `alestore://`, o los suyos la de pruebas.
        public static let urlScheme = Self.escrito("ALTURLScheme") ?? "alestore"
        /// El número de la versión de pruebas. Nada, en la de siempre.
        public static let beta = Self.escrito("ALTBeta")
        
        private static func escrito(_ clave: String) -> String?
        {
            guard let x = Bundle.main.object(forInfoDictionaryKey: clave) as? String, !x.isEmpty, !x.contains("$(") else { return nil }
            return x
        }
 
        public static let certificateID = "ALTCertificateID"
     
        public static let urlTypes = "CFBundleURLTypes"
        public static let exportedUTIs = "UTExportedTypeDeclarations"
        public static let backgroundModes = "UIBackgroundModes"
    }
}

public extension Bundle
{
    var infoPlistURL: URL {
        let infoPlistURL = self.bundleURL.appendingPathComponent("Info.plist")
        return infoPlistURL
    }
    
    var provisioningProfileURL: URL {
        let provisioningProfileURL = self.bundleURL.appendingPathComponent("embedded.mobileprovision")
        return provisioningProfileURL
    }
    
    var altstorePlistURL: URL {
        let altstorePlistURL = self.bundleURL.appendingPathComponent("AltStore.plist")
        return altstorePlistURL
    }
}

public extension Bundle
{
    // @livecontainer
    @objc dynamic static let baseAltStoreAppGroupID = "group." + Bundle.Info.appbundleIdentifier

    var appGroups: [String] {
        guard let execURL = self.executableURL else { return [] }

        let modDate = (try? execURL.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate

        return appGroupsLock.withLock {
            if let entry = appGroupsCache[execURL], entry.modDate == modDate {
                return entry.groups
            }

            let groups: [String] = {
                guard let rawEntitlements = try? MachOParser.entitlements(at: execURL),
                      let data = rawEntitlements.data(using: .utf8),
                      let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any],
                      let appGroups = plist["com.apple.security.application-groups"] as? [String] else {
                    return []
                }
                return appGroups
            }()

            appGroupsCache[execURL] = (modDate: modDate, groups: groups)
            return groups
        }
    }
    
    // @livecontainer
    @objc dynamic var altstoreAppGroup: String? {
        let appGroup = self.appGroups.first { $0.contains(Bundle.baseAltStoreAppGroupID) }
        return appGroup
    }
    
}

public extension String {
    /// El identificador de AleStore, con o sin el sufijo de la cuenta que la firmó, o el de su widget. Que empiece igual no basta: cualquiera puede llamar así
    /// a su app. Y es solo un nombre: quién es AleStore de verdad lo dice `esAleStoreDeVerdad`.
    var isAltStoreAppID: Bool {
        // un equipo de Apple son diez letras mayúsculas y números
        let detras = "(\\.[A-Z0-9]{10})?(\\.AltWidget)?\\z"
        return [Bundle.Info.activeBundleIdentifier, Bundle.Info.appbundleIdentifier].contains {
            !$0.isEmpty && self.range(of: "^" + NSRegularExpression.escapedPattern(for: $0) + detras, options: .regularExpression) != nil
        }
    }
}
