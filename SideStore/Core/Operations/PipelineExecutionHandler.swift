//
//  PipelineExecutionHandler.swift
//  SideStore
//
//  Created by Magesh K on 8/9/26.
//  Copyright © 2026 SideStore. All rights reserved.
//

import Foundation
import SideSign

protocol PipelineExecutionHandler: AnyObject, Sendable {
    var preflightChecksHandler: PreflightChecksHandler { get }
    var entitlementsReviewHandler: EntitlementsReviewHandler { get }
    var extensionRemovalHandler: ExtensionRemovalHandler { get }
    var unsupportedVersionHandler: UnsupportedVersionHandler { get }
    var installAppHandler: InstallAppHandler { get }
    var userCustomizationHandler: UserCustomizationHandler { get }
    var signingHandler: SigningHandler { get }
    var backupHandler: BackupHandler { get }
}

/// Lo que solo puede decidir la persona sobre una app ya firmada, antes de que llegue al teléfono.
protocol SigningHandler: AnyObject, Sendable {
    /// La app funcionaría sin algo de lo que pide. `losses`: qué es y por qué, una frase por cosa. Nada si no hay a quién preguntarle.
    func acceptLosses(_ losses: [String], appName: String) async -> Bool?
    /// Se va a firmar con otra cuenta de Apple: queda como otra app, al lado de la que hay. Nada si no hay a quién preguntarle.
    func separateApp(appName: String) async -> Bool?
}

/// Por qué lo que tiene hoy una app puede no ser lo que la persona quiere guardar.
enum DoubtAboutToday: Sendable {
    /// Una restauración se cortó, y la app siguió usándose. Lo que tenía antes de aquella se olvida.
    case unfinishedRestore(backupIsStillThere: Bool)
    /// La app se quitó o se instaló de nuevo, y puede que sus datos solo estén en el respaldo.
    case mayBeEmpty
}

protocol BackupHandler: AnyObject, Sendable {
    /// Al respaldo le faltan archivos que no se dejan leer, o a la restauración los que están dañados.
    func continueWithoutFiles(_ files: String, appName: String, isRestoring: Bool) async -> Bool
    /// Las carpetas que la app comparte con otra no están hoy como en el respaldo, y devolverlas quitaría lo que la otra guardó. Sin nombres si AleStore no sabe cuál
    /// es. `today` y `backup`: cuándo cambió por última vez lo que hay hoy y lo que guarda el respaldo.
    func keepSharedFolders(appName: String, sharedWith others: [String], today: Date?, backup: Date?) async -> Bool
    /// El respaldo que se va a devolver no es uno que AleStore confirmó: es de antes de que los apuntara, viene de fuera o cambió.
    func restoreUnknownBackup(_ origin: Respaldo.Origen, appName: String) async -> Bool
    /// La app que se va a activar sigue en el iPhone, y sus datos de hoy se cambiarían por los del respaldo. Sin nadie a quien preguntar, no.
    func replaceCurrentData(appName: String) async -> Bool
    /// Se va a respaldar, y hay una duda. ¿Se guarda como está hoy? Sin nadie a quien preguntar, no.
    func saveAsItIsToday(appName: String, doubt: DoubtAboutToday) async -> Bool
}



/// Con qué identificador seguir cuando el paquete no trae el que anuncia su fuente.
enum SourceMismatchDecision: Sendable {
    case keepSourceID
    case usePackageID
    case cancel
}

protocol PreflightChecksHandler: AnyObject, Sendable {
    func resolveBundleIDMismatch(targetID: String, activeEffectiveID: String) async -> Bool
    /// Nil when there is nobody to ask.
    func resolveSourceMismatch(sourceID: String, packageID: String, appName: String) async -> SourceMismatchDecision?
    /// ¿Quiere la persona poner en lugar de AleStore un archivo que no viene de donde se publica? Sin nadie a quien preguntar, no.
    func confirmarAleStore(version: String, huella: String?, otra: Bool) async -> Bool
    var isResignActive: Bool { get }
}

protocol EntitlementsReviewHandler: AnyObject, Sendable {
    func reviewPermissions(_ permissions: [ALTEntitlement], for app: AppProtocol, mode: PermissionReviewMode) async throws
}

enum ExtensionRemovalDecision: Sendable {
    case cancel
    case keepAll(useMainProfile: Bool)
    case removeAll
    case removeSelected(Set<ALTApplication>)
}

protocol ExtensionRemovalHandler: AnyObject, Sendable {
    func selectAppExtensionsToRemove(
        appBundle: ALTApplication,
        localAppExtensions: [ALTApplication],
        excessExtensions: Set<ALTApplication>
    ) async throws -> ExtensionRemovalDecision
    /// Parts of the app that cannot be installed, while the rest can. Nil when there is nobody to ask.
    func removeUnusableParts(_ parts: [Firma.Analisis.Sobrante], from appName: String) async -> Bool?
}

protocol UnsupportedVersionHandler: AnyObject, Sendable {
    func resolveUnsupportediOSVersion(errorDescription: String, appName: String, compatibleVersion: String) async throws -> Bool
}

protocol InstallAppHandler: AnyObject, Sendable {
    func requestBackgroundSuspension() async
    func suspendToHomeScreen() async
    func isAppInForeground() async -> Bool
}

enum AppGroupResolution: Sendable {
    case correctAndProceed(String)
    case keepOriginal(String)
}

enum ProfileCustomizationChoice: Sendable {
    case defaultProfile
    case profile(ALTProvisioningProfile)
}

protocol UserCustomizationHandler: AnyObject, Sendable {
    func resolveBundleIDOverride(initialBundleID: String) async throws -> (customID: String, appendTeamID: Bool)?
    func resolveInfoPlistCustomization(
        targets: [InfoPlistTarget],
        initialBundleID: String,
        appendTeamID: Bool,
        installedAppIdentities: [String: String],
        teamID: String
    ) async throws -> (modifiedPlists: [String: [String: any Sendable]], appendTeamID: Bool)?
    func resolveInfoPlistCustomization(
        initialPlist: [String: any Sendable],
        initialBundleID: String,
        appendTeamID: Bool,
        installedAppIdentities: [String: String],
        teamID: String
    ) async throws -> (modifiedPlist: [String: any Sendable], appendTeamID: Bool)?
    func resolveEntitlementsCustomization(
        targets: [EntitlementsTarget],
        teamType: ALTTeamType
    ) async throws -> [String: [String: any Sendable]]?
    func resolveEntitlementsCustomization(
        initialEntitlements: [String: any Sendable],
        bundleID: String,
        teamType: ALTTeamType
    ) async throws -> [String: any Sendable]?
    func resolveAppGroupMismatch(originalGroup: String, correctedGroup: String) async throws -> AppGroupResolution
    func resolveAppIconCustomization(appName: String) async throws -> URL?
    func resolveProvisioningProfileCustomization(appName: String, bundleID: String) async throws -> ProfileCustomizationChoice?
}

