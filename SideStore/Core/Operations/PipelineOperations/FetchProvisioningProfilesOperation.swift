//
//  FetchProvisioningProfilesOperation.swift
//  AltStore
//
//  Created by Riley Testut on 2/27/20.
//  Copyright © 2020 Riley Testut. All rights reserved.
//

import Foundation
import SideSign
import CoreData

class FetchProvisioningProfilesOperation: BasePipelineOperation<InstallAppOperationContext, [String: ALTProvisioningProfile]>, @unchecked Sendable {
    
    override func execute(parentProgress: Progress?) async throws -> [String: ALTProvisioningProfile] {
        let startTime = CFAbsoluteTimeGetCurrent()
        debugLog("[FetchProvisioningProfilesOperation] execute() started")
        defer {
            let elapsed = CFAbsoluteTimeGetCurrent() - startTime
            debugLog("[FetchProvisioningProfilesOperation] execute() took: \(String(format: "%.3fs", elapsed))")
        }
        try await super.executePreconditionCheck(parentProgress: parentProgress)
        if let error = self.context.error {
            self.debugLog("[FetchProvisioningProfiles] Context has pre-existing error: \(error.localizedDescription)")
            throw error
        }

        guard let targetAppBundle = self.context.targetAppBundle else {
            self.debugLog("[FetchProvisioningProfiles] Target app bundle missing in context.")
            throw OperationError.invalidParameters("FetchProvisioningProfilesOperation: context.targetAppBundle is nil")
        }

        let effectiveBundleId = self.context.targetBundleIdentifier
        // una cuenta gratuita deja su sufijo en los grupos: hay que saber de quién venía firmada para no tomarlo por parte del nombre
        if !self.context.soloRenueva, !self.context.firmaElRespaldo {
            self.context.registroDeFirma.origen = Firma.equipo(de: self.context.appOriginal ?? targetAppBundle.fileURL)
        }
        await self.context.mirarSiHayUnSoloPerfil()

        var appExtensions = targetAppBundle.appExtensions
        if let instaladas = await self.context.extensionesInstaladas() {
            let siguen = appExtensions.filter { instaladas.contains($0.bundleIdentifier.dropFirst(targetAppBundle.bundleIdentifier.count).lowercased()) }
            // si alguna instalada no se reconoce por su nombre, se piden todas: dejar una sin perfil nuevo es peor que gastar un identificador
            if siguen.count == instaladas.count { appExtensions = siguen }
        }

        if let overrideProfile = self.context.overrideProvisioningProfile {
            self.context.cargarDecisiones(app: overrideProfile.identificador(para: effectiveBundleId))
            self.debugLog("[FetchProvisioningProfiles] Using override provisioning profile '\(overrideProfile.name)' (\(overrideProfile.uuid)) for \(effectiveBundleId)")
            try await self.context.revisarRenovacion(conElPuesto: overrideProfile)
            var profiles = [effectiveBundleId: overrideProfile]
            if !self.context.useMainProfile, !appExtensions.isEmpty {
                for appExtension in appExtensions {
                    let updatedExtensionBundleId = appExtension.bundleIdentifier.replacingOccurrences(of: targetAppBundle.bundleIdentifier, with: effectiveBundleId)
                    profiles[updatedExtensionBundleId] = overrideProfile
                }
            }
            self.setProgress(100)
            self.debugLog("[FetchProvisioningProfiles] Total override profiles prepared: \(profiles.count) -> keys: \(Array(profiles.keys))")
            return profiles
        }

        let team = try await AuthManager.shared.getAuthenticatedTeam()
        self.debugLog("[FetchProvisioningProfiles] Executing for app \(targetAppBundle.bundleIdentifier), targetBundleID: \(effectiveBundleId), team: \(team.identifier), useMainProfile: \(self.context.useMainProfile)")
        
        self.setProgress(10)
        try await self.context.avisarSiEsOtraCuenta(equipo: team.identifier, appName: targetAppBundle.name)
        if let suyos = await self.context.perfilesQueDuran(equipo: team.identifier) {
            self.debugLog("[FetchProvisioningProfiles] La firmó otra cuenta y su perfil todavía dura: se queda con él.")
            self.setProgress(100)
            return suyos
        }

        self.debugLog("[FetchProvisioningProfiles] Preparing main provisioning profile for \(targetAppBundle.bundleIdentifier)...")
        let profile = try await self.provisionAndFetchProfile(for: targetAppBundle, parentAppBundle: nil, team: team)
        self.debugLog("[FetchProvisioningProfiles] Main profile prepared successfully for \(effectiveBundleId), expiration: \(String(describing: profile.expirationDate))")
        
        var profiles = [effectiveBundleId: profile]
        
        guard !self.context.useMainProfile, !appExtensions.isEmpty else {
            if self.context.useMainProfile { try await self.context.revisarExtensiones(con: profile) }
            self.setProgress(100)
            self.debugLog("[FetchProvisioningProfiles] Total profiles prepared: \(profiles.count) -> keys: \(Array(profiles.keys))")
            return profiles
        }
        
        self.setProgress(50)
        self.debugLog("[FetchProvisioningProfiles] Preparing profiles for \(appExtensions.count) app extensions...")
        try await withThrowingTaskGroup(of: (String, ALTProvisioningProfile).self) { group in
            for appExtension in appExtensions {
                group.addTask {
                    self.verboseLog("[FetchProvisioningProfiles] Preparing extension profile for \(appExtension.bundleIdentifier)...")
                    let extProfile = try await self.provisionAndFetchProfile(for: appExtension, parentAppBundle: targetAppBundle, team: team)
                    // Use customized bundle ID if applicable
                    let updatedExtensionBundleId = appExtension.bundleIdentifier.replacingOccurrences(of: targetAppBundle.bundleIdentifier, with: effectiveBundleId)
                    self.verboseLog("[FetchProvisioningProfiles] Extension profile prepared for \(updatedExtensionBundleId)")
                    return (updatedExtensionBundleId, extProfile)
                }
            }
            
            var completedCount = 0
            let totalExtensions = appExtensions.count
            let startProgress = self.progress.completedUnitCount
            let endProgress: Int64 = 100
            let range = endProgress - startProgress
            
            for try await (bundleId, extProfile) in group {
                profiles[bundleId] = extProfile
                self.debugLog("[FetchProvisioningProfiles] Added profile for extension bundle ID: \(bundleId)")
                completedCount += 1
                if range > 0 {
                    let percent = startProgress + Int64(Double(completedCount) / Double(totalExtensions) * Double(range))
                    self.setProgress(percent)
                }
            }
        }
        
        self.debugLog("[FetchProvisioningProfiles] Total profiles prepared: \(profiles.count) -> keys: \(Array(profiles.keys))")
        return profiles
    }


    private func getPreferredBundleID(for targetAppBundle: ALTApplication, team: ALTTeam) async -> String? {
        await DatabaseManager.shared.persistentContainer.performBackgroundTask { [weak self] (context) -> String? in
            guard let self else { return nil }
            let target = self.context.targetBundleIdentifier
            let predicate = NSPredicate(
                format: "(%K == %@) OR (%K == %@)",
                #keyPath(InstalledApp.customBundleIdentifier), target,
                #keyPath(InstalledApp.resignedBundleIdentifier), target
            )
            guard let installedApp = InstalledApp.first(satisfying: predicate, in: context) else {
                self.verboseLog("[FetchProvisioningProfiles] No existing InstalledApp found for target: \(target)")
                return nil
            }
            
            // Teams match if installedApp.team has same identifier as team (or team is nil)
            // AND installedApp.resignedBundleIdentifier actually contains the team's identifier.
            let teamsMatch = (installedApp.team?.identifier == team.identifier || installedApp.team == nil)
                             && installedApp.resignedBundleIdentifier.contains(team.identifier)
            
            self.verboseLog("[FetchProvisioningProfiles] preferredBundleID check: app=\(targetAppBundle.bundleIdentifier), installedResignedID=\(installedApp.resignedBundleIdentifier), installedTeam=\(installedApp.team?.identifier ?? "nil"), targetTeam=\(team.identifier), teamsMatch=\(teamsMatch)")

            // TODO: @mahee96: Try to keep the debug build and release build operations similar, refactor later with proper reasoning
            //                 for now, restricted it to debug on simulator only
            #if DEBUG && targetEnvironment(simulator)

            let result = teamsMatch ? installedApp.resignedBundleIdentifier : nil
            self.debugLog("[FetchProvisioningProfiles] preferredBundleID result (DEBUG simulator): \(result ?? "nil")")
            return result

            #else
            
            let result = teamsMatch ? installedApp.resignedBundleIdentifier : nil
            self.debugLog("[FetchProvisioningProfiles] preferredBundleID result: \(result ?? "nil")")
            return result
            
            #endif
        }
    }
    
    private func provisionAndFetchProfile(for targetAppBundle: ALTApplication,
                                          parentAppBundle: ALTApplication?,
                                          team: ALTTeam) async throws -> ALTProvisioningProfile {
        let parentID: String
        if let instalado = try await self.context.identificadorInstalado(equipo: team.identifier) {
            parentID = instalado
        } else if let preferredBundleID = await self.getPreferredBundleID(for: targetAppBundle, team: team) {
            parentID = preferredBundleID
        } else if self.context.appendTeamID {
            parentID = "\(self.context.targetBundleIdentifier).\(team.identifier)"
        } else {
            parentID = self.context.targetBundleIdentifier
        }

        let bundleID: String
        if let parentAppBundle = parentAppBundle {
            guard Firma.esDe(targetAppBundle.bundleIdentifier, app: parentAppBundle.bundleIdentifier) else {
                throw Firma.NoSePudo(codigo: "IPA-002", detalle: "La app es \(parentAppBundle.bundleIdentifier) y la extensión, \(targetAppBundle.bundleIdentifier).")
            }
            let suffix = String(targetAppBundle.bundleIdentifier.dropFirst(parentAppBundle.bundleIdentifier.count))
            bundleID = parentID + suffix
            self.debugLog("[FetchProvisioningProfiles] Extension bundleID with suffix: \(bundleID)")
        } else {
            bundleID = parentID
            self.debugLog("[FetchProvisioningProfiles] App bundleID: \(bundleID)")
        }
        
        let preferredName: String
        
        if let parentAppBundle = parentAppBundle {
            preferredName = parentAppBundle.name + " " + targetAppBundle.name
        } else {
            preferredName = targetAppBundle.name
        }
        
        self.debugLog("[FetchProvisioningProfiles] Registering App ID with name '\(preferredName)' and bundleID '\(bundleID)'...")
        let appID = try await self.registerAppID(for: targetAppBundle, name: preferredName, bundleIdentifier: bundleID, team: team)
        self.debugLog("[FetchProvisioningProfiles] App ID registered successfully: \(appID.bundleIdentifier) (\(appID.identifier))")
        
        // Lo que hay que pedirle a Apple para esta parte. Con el motor anterior, lo que pedía SideStore. Al renovar no se firma: se pide lo que la app
        // instalada ya lleva, se use el motor que se use.
        let declara = Firma.Valor.diccionario(targetAppBundle.entitlements)
        let instalado = self.context.permisosInstalados(app: parentID, parte: bundleID)
        var pide: [String: Firma.Valor]?
        if !UserDefaults.standard.usaMotorAnterior || (self.context.soloRenueva && instalado != nil) {
            if parentAppBundle == nil { self.context.cargarDecisiones(app: parentID) }
            pide = self.context.pedido(id: targetAppBundle.bundleIdentifier, declara: declara, instalado: instalado)
            // con un solo perfil para todo, lo que solo pide una extensión también se lo tiene que dar Apple a este identificador. Cada parte firma solo lo suyo
            if parentAppBundle == nil, self.context.useMainProfile {
                for x in targetAppBundle.appExtensions {
                    let suya = self.context.permisosInstalados(app: parentID, parte: parentID + x.bundleIdentifier.dropFirst(targetAppBundle.bundleIdentifier.count))
                    let mas = self.context.pedido(id: x.bundleIdentifier, declara: Firma.Valor.diccionario(x.entitlements), instalado: suya)
                    pide?.merge(mas) { a, b in a.textos.flatMap { xs in b.textos.map { ys in .textos(xs + ys.filter { !xs.contains($0) }) } } ?? (Firma.noPideNada(a) ? b : a) }
                }
            }
        }
        
        self.debugLog("[FetchProvisioningProfiles] Updating features for App ID \(appID.bundleIdentifier)...")
        let updatedAppID: ALTAppID
        if let pide {
            updatedAppID = try await self.activarCapacidades(for: appID, pide: pide, team: team)
        } else {
            updatedAppID = try await self.updateFeatures(for: appID, targetAppBundle: targetAppBundle, team: team)
        }
        
        self.debugLog("[FetchProvisioningProfiles] Updating app groups for App ID \(updatedAppID.bundleIdentifier)...")
        // los de todas las partes: una extensión que la app no tenía instalada tiene que quedar con el mismo nombre que ella
        let principal = parentAppBundle ?? targetAppBundle
        let partes = principal.allAppBundles.map { x -> GruposDeUnaParte in
            let suyo = self.context.permisosInstalados(app: parentID, parte: parentID + x.bundleIdentifier.dropFirst(principal.bundleIdentifier.count))
            // lo mismo que se va a pedir para ella: también los que la persona puso a mano
            let pedido = pide == nil ? Firma.Valor.diccionario(self.context.customEntitlementsByBundleID[x.bundleIdentifier] ?? x.entitlements)
                : self.context.pedido(id: x.bundleIdentifier, declara: Firma.Valor.diccionario(x.entitlements), instalado: suyo)
            return GruposDeUnaParte(pide: pedido[Firma.grupos]?.textos ?? [], tenia: suyo?[Firma.grupos]?.textos ?? [])
        }
        let groupAppID = try await self.updateAppGroups(for: updatedAppID, targetAppBundle: targetAppBundle, team: team, pide: pide, instalados: self.context.gruposInstalados(app: parentID),
                                                        suyos: instalado?[Firma.grupos]?.textos ?? [], partes: partes)
        
        verboseLog(targetAppBundle.dumpMachOInfo())
        self.debugLog("[FetchProvisioningProfiles] Fetching provisioning profile from Apple for App ID \(groupAppID.bundleIdentifier)...")
        let profile = try await DeveloperPortalProxy.shared.downloadProvisioningProfile(for: groupAppID, deviceType: DeveloperPortalProxy.currentDeviceType, team: team)
        self.debugLog("[FetchProvisioningProfiles] Provisioning profile fetched for \(groupAppID.bundleIdentifier) (Name: \(profile.name), Expiration: \(String(describing: profile.expirationDate)))")
        
        // estar activada en el portal no es estar autorizada: cuenta lo que el perfil trae
        let trae = profile.entitlements
        let registro = self.context.registroDeFirma
        for (clave, valor) in pide ?? [:] where clave != Firma.grupos && !Firma.noPideNada(valor) && Firma.Contrato.portal[clave] != nil && trae[clave] == nil && registro.faltas[clave] == nil {
            registro.falta(clave, Firma.Falta(codigo: "ENT-011", detalle: "Se activó en el identificador, pero el perfil que devolvió Apple no la trae."))
        }
        // y grupo por grupo: uno que está en la cuenta y unido al identificador, y que Apple no puso en el perfil, no es un grupo que no exista
        let gruposQueTrae = trae[.appGroups] as? [String] ?? []
        for grupo in registro.asignados(groupAppID.bundleIdentifier) ?? [] where !gruposQueTrae.contains(grupo) {
            let pedidos = registro.nombres.filter { $0.value == grupo }.map(\.key)
            for x in pedidos.isEmpty ? [grupo] : pedidos {
                registro.falta(x, Firma.Falta(codigo: "GROUP-012", detalle: "«\(grupo)» está en la cuenta y unido a \(groupAppID.bundleIdentifier), y su perfil no lo trae."))
            }
        }
        if self.context.soloRenueva, pide != nil, let instalado {
            try self.context.revisarRenovacion(app: parentID, parte: bundleID, instalado: instalado, perfil: profile)
        }
        return profile
    }
    
    /// ¿Lo contestó el portal de Apple sobre lo que se le pidió? Un corte de la red o una sesión caducada no dicen nada de la app ni de sus grupos.
    fileprivate static func esDelPortal(_ error: Error) -> Bool {
        if let x = error as? ServerError, case .underlyingError = x { return true }
        switch error as? DeveloperPortalError {
        case .unknown, .invalidParameters, .invalidAppGroup, .appGroupDoesNotExist, .appIDDoesNotExist, .invalidBundleIdentifier, .bundleIdentifierUnavailable, .maximumAppIDLimitReached: return true
        default: return false
        }
    }
}


private extension FetchProvisioningProfilesOperation{
        
    func registerAppID(for targetAppBundle: ALTApplication,
                               name: String,
                               bundleIdentifier: String,
                               team: ALTTeam) async throws -> ALTAppID {
        let appIDs = try await TaskChainCoalescer.shared.coalesce(key: "fetch_app_ids_\(team.identifier)") {
            if let cachedAppIDs = self.context.sharedContext.appIDs {
                self.debugLog("[FetchProvisioningProfiles] Using cached App IDs from shared context.")
                return cachedAppIDs
            }
            self.debugLog("[FetchProvisioningProfiles] Fetching existing App IDs from Apple for team \(team.identifier)...")
            let fetchedAppIDs = try await DeveloperPortalProxy.shared.fetchAppIDs(for: team)
            self.context.sharedContext.appIDs = fetchedAppIDs
            self.verboseLog("[FetchProvisioningProfiles] Found \(fetchedAppIDs.count) existing App IDs on portal for team \(team.identifier): \(fetchedAppIDs.map { $0.bundleIdentifier })")
            return fetchedAppIDs
        }
        
        if let appID = appIDs.first(where: { $0.bundleIdentifier.lowercased() == bundleIdentifier.lowercased() }) {
            self.debugLog("[FetchProvisioningProfiles] Found existing App ID on portal: \(appID.bundleIdentifier)")
            return appID
        } else {
            let requiredAppIDs = 1 + targetAppBundle.appExtensions.count
            let availableAppIDs = max(0, Team.maximumFreeAppIDs - appIDs.count)
            self.verboseLog("[FetchProvisioningProfiles] App ID not found on portal for '\(bundleIdentifier)'. Required: \(requiredAppIDs), Available: \(availableAppIDs) (teamType: \(team.type))")
            
            let sortedExpirationDates = appIDs.compactMap { $0.expirationDate }.sorted(by: { $0 < $1 })
            
            let appIDName = self.sanitizeAppIDName(name: name, bundleIdentifier: bundleIdentifier)
            
            self.debugLog("[FetchProvisioningProfiles] Calling DeveloperPortalProxy.shared.addAppID with name '\(appIDName)' and identifier '\(bundleIdentifier)'...")
            let appID: ALTAppID
            do {
                appID = try await DeveloperPortalProxy.shared.addAppID(name: appIDName, bundleIdentifier: bundleIdentifier, team: team)
            } catch DeveloperPortalError.maximumAppIDLimitReached {
                let cuando = sortedExpirationDates.first { $0 > Date() }.map { " El primero se libera el \(DateFormatter.localizedString(from: $0, dateStyle: .long, timeStyle: .short))." } ?? ""
                throw Firma.NoSePudo(codigo: "ACCOUNT-001", detalle: "Esta app necesita \(requiredAppIDs == 1 ? "uno" : "\(requiredAppIDs)"), y en la cuenta quedan \(availableAppIDs).\(cuando)")
            }
            self.context.sharedContext.appendAppID(appID)
            self.debugLog("[FetchProvisioningProfiles] Successfully registered new App ID '\(appID.bundleIdentifier)' on Apple portal.")
            return appID
        }
    }
    
    func updateFeatures(for appID: ALTAppID, targetAppBundle: ALTApplication, team: ALTTeam) async throws -> ALTAppID {
        let bundleID = targetAppBundle.bundleIdentifier
        var entitlements = self.context.customEntitlementsByBundleID[bundleID]
            ?? targetAppBundle.entitlements
        for (key, value) in context.additionalEntitlements {
            entitlements[key] = value
        }
        
        guard let allowedFeatures = team.type.allowedFeatures else {
            throw OperationError.invalidParameters("Cannot update features for unknown team type.")
        }
        
        var targetFeatures: [ALTFeature: String] = [:]
        var droppedFeatures: Set<ALTFeature> = []
        
        // Filter applicable features
        for (key, value) in entitlements {
            guard let feature = ALTFeature(entitlement: ALTEntitlement(rawValue: key)) else { 
                continue 
            }
            let isEnabled = (value as? [Any])?.isEmpty == false || (value as? Bool) ?? true
            
            if allowedFeatures.contains(feature) {
                targetFeatures[feature] = isEnabled ? "true" : "false"
            } else {
                droppedFeatures.insert(feature)
            }
        }
        
        // Force apply mandatory features
        for feature in AppConstants.mandatoryFeatures {
            if allowedFeatures.contains(feature) {
                targetFeatures[feature] = "true"
            } else {
                droppedFeatures.insert(feature)
            }
        }
        
        if !droppedFeatures.isEmpty {
            let bulleted = droppedFeatures.map { "  • \($0.rawValue)" }.joined(separator: "\n")
            self.debugLog("[FetchProvisioningProfiles] Dropped non-applicable features for team type \(team.type):\n\(bulleted)")
        }
        
        // check if we really need to make a update on portal
        let currentFeatures = appID.features
        let needsUpdate = targetFeatures.contains { feature, targetValue in
            // if not available yet assume feature = off
            let currentValue = currentFeatures[feature] ?? "false"
            return currentValue != targetValue
        }
        guard needsUpdate else { 
            self.debugLog("[FetchProvisioningProfiles] Features for App ID \(appID.bundleIdentifier) are already satisfied. Skipping portal update.")
            return appID 
        }
        
        // set for requesting and send request
        var appID = appID
        appID.features = targetFeatures
        
        do {
            let updated = try await DeveloperPortalProxy.shared.updateAppID(appID, team: team)
            self.verboseLog("[FetchProvisioningProfiles] Updated features for App ID \(updated.bundleIdentifier).")
            return updated
        } catch {
            self.debugLog("[FetchProvisioningProfiles] Failed to update features for App ID \(appID.bundleIdentifier). \(error.localizedDescription)")
            throw error
        }
    }
    
    /// Activa en el identificador lo que la app pide y su tipo de cuenta admite. Lo que no se puede queda anotado para el informe.
    func activarCapacidades(for appID: ALTAppID, pide: [String: Firma.Valor], team: ALTTeam) async throws -> ALTAppID {
        guard let deSiempre = team.type.allowedFeatures else {
            throw OperationError.invalidParameters("Cannot update features for unknown team type.")
        }
        let registro = self.context.registroDeFirma
        // sin estas la app no funciona. Son también las que se activaban antes: si Apple no quiere las demás, se queda como estaba
        var basicas = Dictionary(uniqueKeysWithValues: AppConstants.mandatoryFeatures.filter(deSiempre.contains).map { ($0, "true") })
        var ampliadas: [(clave: String, feature: ALTFeature, valor: String)] = []
        
        let deSideSign = { (clave: String) in ALTFeature(entitlement: ALTEntitlement(rawValue: clave)) }
        let (piden, faltas) = Firma.activaciones(pide, gratuita: team.type == .free) { deSideSign($0)?.rawValue }
        for (clave, x) in faltas { registro.falta(clave, x) }
        for x in piden {
            if let heredada = deSideSign(x.clave), heredada.rawValue == x.portal, deSiempre.contains(heredada) { basicas[heredada] = x.valor }
            else { ampliadas.append((x.clave, ALTFeature(x.portal), x.valor)) }
        }
        
        let todas = ampliadas.reduce(into: basicas) { $0[$1.feature] = $1.valor }
        guard todas.contains(where: { (appID.features[$0.key] ?? "false") != $0.value }) else { return appID }
        do {
            return try await self.activar(todas, en: appID, team: team)
        } catch {
            guard !ampliadas.isEmpty, Self.esDelPortal(error) else { throw error }
            self.debugLog("[FetchProvisioningProfiles] Apple no aceptó todas las capacidades juntas (\(error.localizedDescription)). Se piden una por una.")
        }
        var actual = try await self.activar(basicas, en: appID, team: team)
        for x in ampliadas {
            do {
                actual = try await self.activar([x.feature: x.valor], en: actual, team: team)
            } catch {
                guard Self.esDelPortal(error) else { throw error }
                registro.falta(x.clave, Firma.Falta(codigo: "ENT-011", detalle: "Apple no dejó activarla: \(error.localizedDescription)"))
            }
        }
        return actual
    }
    
    private func activar(_ features: [ALTFeature: String], en appID: ALTAppID, team: ALTTeam) async throws -> ALTAppID {
        var pedido = appID
        pedido.features = features
        return try await DeveloperPortalProxy.shared.updateAppID(pedido, team: team)
    }
    
    /// Con qué nombre se registra un grupo en la cuenta. La regla está en `Firma.nombreDeGrupo`.
    private func nombre(de grupo: String, entre otros: [String], instalados: [String], appID: ALTAppID, targetAppBundle: ALTApplication, team: ALTTeam) async throws -> String {
        // al ayudante le hace falta el grupo que AleStore lleva ahora, se llame como se llame
        if self.context.firmaElRespaldo, grupo == Bundle.main.altstoreAppGroup { return grupo }
        let registrados = (self.context.sharedContext.appGroups ?? []).map { $0.groupIdentifier }
        let registro = self.context.registroDeFirma
        let regla = Firma.nombreDeGrupo(grupo, equipo: team.identifier, origen: registro.origen, instalados: instalados, registrados: registrados, renueva: self.context.soloRenueva,
                                        quiereOriginal: self.context.decisiones?.gruposOriginales == true, propio: self.context.esAleStoreDeVerdad && grupo.contains(Bundle.baseAltStoreAppGroupID), otros: otros)
        if regla.nombre == grupo || (instalados.contains(regla.nombre) && !regla.intentaOriginal) {
            if regla.codigo == "GROUP-007", regla.nombre == grupo { registro.anotar(Firma.Hallazgo("GROUP-007", clave: Firma.grupos, detalle: grupo)) }
            return regla.nombre
        }
        
        let original = registro.origen == team.identifier ? grupo : Firma.sinSufijo(grupo, registro.origen)
        // la corrección de mayúsculas de SideStore, que puede preguntar a la persona
        let heredado = instalados.contains(regla.nombre) || regla.nombre == original ? regla.nombre
            : try await self.adjustedGroupIdentifier(for: original, appID: appID, targetAppBundle: targetAppBundle, team: team)
        guard heredado == regla.nombre, regla.intentaOriginal else { return heredado }
        do {
            _ = try await self.registrarGrupo(original, pedido: original, team: team)
            registro.anotar(Firma.Hallazgo("GROUP-007", clave: Firma.grupos, detalle: original))
            return original
        } catch {
            guard Self.esDelPortal(error) else { throw error }
            registro.anotar(Firma.Hallazgo("GROUP-008", clave: Firma.grupos, detalle: "\(original): \(error.localizedDescription)"))
            return heredado
        }
    }
    
    /// Registra un grupo en la cuenta, una sola vez aunque lo pidan a la vez la app y sus extensiones.
    private func registrarGrupo(_ identificador: String, pedido: String, team: ALTTeam) async throws -> ALTAppGroup {
        // Not all characters are allowed in group names, so we replace periods with spaces (like Apple does).
        let name = "AleStore " + pedido.replacingOccurrences(of: ".", with: " ")
        return try await TaskChainCoalescer.shared.coalesce(key: "add_app_group_\(identificador)") {
            // skip add if already added into shared by other tasks
            if let existing = self.context.sharedContext.appGroups?.first(where: { $0.groupIdentifier == identificador }) {
                return existing
            }
            let newGroup = try await DeveloperPortalProxy.shared.addAppGroup(name: name, groupIdentifier: identificador, team: team)
            self.context.sharedContext.appendAppGroup(newGroup)
            self.verboseLog("[FetchProvisioningProfiles] Created new App Group \(newGroup.groupIdentifier).")
            return newGroup
        }
    }
    
    /// Los grupos que se piden para una parte de la app y los que tenía puestos.
    struct GruposDeUnaParte {
        let pide: [String]
        let tenia: [String]
    }
    
    /// `pide`: lo que hay que pedir para esta parte, si firma el motor de AleStore. `instalados`: los grupos que ya lleva la app instalada. `suyos`: los que llevaba
    /// esta parte. `partes`: las de la app entera.
    func updateAppGroups(for appID: ALTAppID, targetAppBundle: ALTApplication, team: ALTTeam, pide: [String: Firma.Valor]?, instalados: [String], suyos: [String],
                         partes: [GruposDeUnaParte]) async throws -> ALTAppID {
        let bundleID = targetAppBundle.bundleIdentifier
        var entitlements = self.context.customEntitlementsByBundleID[bundleID]
            ?? targetAppBundle.entitlements
        for (key, value) in self.context.additionalEntitlements {
            entitlements[key] = value
        }
                
        guard var applicationGroups = pide.map({ $0[Firma.grupos]?.textos ?? [] }) ?? entitlements[ALTEntitlement.appGroups.rawValue] as? [String], !applicationGroups.isEmpty else {
            verboseLog("[FetchProvisioningProfiles] App ID \(appID.bundleIdentifier) has no app groups, skipping assignment.")
            // Assigning an App ID to an empty app group array fails,
            // so just do nothing if there are no app groups.
            return appID
        }
        
        // un hueco que nadie rellenó no es un grupo: a Apple no se le pide, y el informe lo dice (ENT-012)
        applicationGroups.removeAll { Firma.marcador($0, grupo: true) }
        // en el de AleStore están los respaldos de todas las apps: no se une a ninguna otra
        if !self.context.esAleStoreDeVerdad, !self.context.firmaElRespaldo { applicationGroups.removeAll(where: self.context.esDeOtraAleStore) }
        guard !applicationGroups.isEmpty else { return appID }
        
        // cómo lo pide la app, si aquí se le cambia antes de registrarlo
        var comoLoPide: [String: String] = [:]
        if targetAppBundle.isAltStoreApp {
            verboseLog("[FetchProvisioningProfiles] Application groups before modifying for SideStore: \(applicationGroups)")
            
            // Remove app groups that contain AltStore since they can be problematic (cause SideStore to expire early)
            applicationGroups.removeAll { $0.contains("AltStore") }
            
            // Make sure we add .AltWidget for the widget
            var altStoreAppGroupID = Bundle.baseAltStoreAppGroupID
            for (_, group) in applicationGroups.enumerated() {
                if group.contains("AltWidget") {
                    altStoreAppGroupID += ".AltWidget"
                    break
                }
            }
            
            // Potentially updating app groups for this specific AltStore.
            // Find the (unique) AltStore app group, then replace it
            // with the correct "base" app group ID.
            // Otherwise, we may append a duplicate team identifier to the end.
            if let index = applicationGroups.firstIndex(where: { $0.contains(Bundle.baseAltStoreAppGroupID) }) {
                comoLoPide[altStoreAppGroupID] = applicationGroups[index]
                applicationGroups[index] = altStoreAppGroupID
            } else {
                applicationGroups.append(altStoreAppGroupID)
            }
        }
        verboseLog("[FetchProvisioningProfiles] Application groups: \(applicationGroups)")
        
        let registro = self.context.registroDeFirma
        _ = try await self.gruposDeLaCuenta(team)
        
        // con qué nombre va cada uno en la cuenta, y cuáles no se dejaron registrar
        var elegidos: [(nombre: String, pedido: String)] = []
        for groupIdentifier in applicationGroups {
            let pedido = comoLoPide[groupIdentifier] ?? groupIdentifier
            let nombre: String
            if pide == nil {
                // el que ya lleva la app instalada conserva su nombre también con el motor anterior: con otro, dejaría de ver sus datos
                nombre = registro.nombrar(pedido, instalados.contains(groupIdentifier) ? groupIdentifier
                    : try await self.adjustedGroupIdentifier(for: groupIdentifier, appID: appID, targetAppBundle: targetAppBundle, team: team))
            } else if let ya = registro.nombres[pedido] {
                nombre = ya
            } else {
                // dos que se parecen son dos si una misma parte pide los dos. Y uno que alguien pide por primera vez tampoco es el que ya tiene otra parte, si lo sigue
                // pidiendo. Con un solo perfil llegan juntos los de todas, y cuentan las que piden este
                let quienes = self.context.useMainProfile ? partes.filter { $0.pide.contains(groupIdentifier) } : [GruposDeUnaParte(pide: applicationGroups, tenia: suyos)]
                let yaLoTenia = quienes.contains { $0.tenia.contains { Firma.sinNingunEquipo($0) == Firma.sinNingunEquipo(groupIdentifier) } }
                let otros = (quienes + partes.filter { !yaLoTenia || $0.pide.contains(groupIdentifier) }).flatMap(\.pide)
                nombre = registro.nombrar(pedido, try await self.nombre(de: groupIdentifier, entre: otros, instalados: instalados, appID: appID, targetAppBundle: targetAppBundle, team: team))
            }
            // quitado el equipo de quien la firmó, el nombre puede ser el de AleStore, y antes de quitarlo no se veía
            if !self.context.esAleStoreDeVerdad, !self.context.firmaElRespaldo, self.context.esDeOtraAleStore(nombre) {
                registro.anotar(Firma.Hallazgo("ENT-013", clave: Firma.grupos, detalle: "\(bundleID) pide \(pedido)."))
                continue
            }
            if !elegidos.contains(where: { $0.nombre == nombre }) { elegidos.append((nombre, pedido)) }
        }
        guard !elegidos.isEmpty else { return appID }
        
        // la lista de la cuenta puede estar vieja: si alguno se borró en la página de Apple, unirlo falla. Se lee otra vez y se intenta una vez más
        for ultima in [false, true] {
            var grupos: [ALTAppGroup] = []
            for x in elegidos {
                do {
                    grupos.append(try await self.registrarGrupo(x.nombre, pedido: x.pedido, team: team))
                } catch {
                    self.debugLog("[FetchProvisioningProfiles] Failed to create new App Group \(x.nombre). \(error.localizedDescription)")
                    guard Self.esDelPortal(error) else { throw error }
                    registro.falta(x.pedido, Firma.Falta(codigo: "GROUP-011", detalle: "«\(x.nombre)»: \(error.localizedDescription)"))
                }
            }
            guard !grupos.isEmpty else { return appID }
            do {
                try await DeveloperPortalProxy.shared.assignAppID(appID, to: grupos, team: team)
                registro.asignar(grupos.map(\.groupIdentifier), a: appID.bundleIdentifier, cuenta: (self.context.sharedContext.appGroups ?? []).map(\.groupIdentifier))
                self.debugLog("[FetchProvisioningProfiles] Assigned App ID \(appID.bundleIdentifier) to App Groups \(grupos.map(\.groupIdentifier)).")
                return appID
            } catch {
                self.debugLog("[FetchProvisioningProfiles] Failed to assign App Groups to App ID \(appID.bundleIdentifier): \(error.localizedDescription)")
                guard Self.esDelPortal(error) else { throw error }
                guard ultima else {
                    self.context.sharedContext.appGroups = nil
                    _ = try await self.gruposDeLaCuenta(team)
                    continue
                }
                // están en la cuenta y no en el identificador: el informe enseña en qué paso se quedaron
                registro.asignar([], a: appID.bundleIdentifier, cuenta: (self.context.sharedContext.appGroups ?? []).map(\.groupIdentifier))
                for x in elegidos where registro.faltas[x.pedido] == nil {
                    registro.falta(x.pedido, Firma.Falta(codigo: "GROUP-019", detalle: "Apple no dejó unir «\(x.nombre)» a \(appID.bundleIdentifier): \(error.localizedDescription)"))
                }
            }
        }
        return appID
    }
    
    private func gruposDeLaCuenta(_ team: ALTTeam) async throws -> [ALTAppGroup] {
        try await TaskChainCoalescer.shared.coalesce(key: "fetch_app_groups_\(team.identifier)") {
            if let cachedGroups = self.context.sharedContext.appGroups { return cachedGroups }
            self.debugLog("[FetchProvisioningProfiles] Fetching existing App Groups from Apple for team \(team.identifier)...")
            let fetched = try await DeveloperPortalProxy.shared.fetchAppGroups(for: team)
            self.context.sharedContext.appGroups = fetched
            self.verboseLog("[FetchProvisioningProfiles] Found \(fetched.count) existing App Groups on portal for team \(team.identifier): \(fetched.map { $0.groupIdentifier })")
            return fetched
        }
    }

    func adjustedGroupIdentifier(for groupIdentifier: String, appID: ALTAppID, targetAppBundle: ALTApplication, team: ALTTeam) async throws -> String {
        // Currently Build.xconfig for debug appends suffix as TEAMID already
        #if DEBUG
        if groupIdentifier.contains(Bundle.baseAltStoreAppGroupID) && groupIdentifier.contains(team.identifier) {
            return groupIdentifier
        }
        #endif

        // Al volver a firmar llega con el sufijo ya puesto. Añadirlo otra vez crea un grupo nuevo y vacío, y al renovar la app deja de abrir.
        if groupIdentifier.hasSuffix("." + team.identifier) {
            return groupIdentifier
        }

        let rawGroupID = groupIdentifier.hasPrefix("group.") ? String(groupIdentifier.dropFirst("group.".count)) : groupIdentifier
        let targetBundleID = targetAppBundle.bundleIdentifier
        let contextTargetBundleID = self.context.targetBundleIdentifier
        
        let matchesBundleID = rawGroupID.caseInsensitiveCompare(targetBundleID) == .orderedSame ||
                              rawGroupID.caseInsensitiveCompare(contextTargetBundleID) == .orderedSame
        let isExactCaseMatch = rawGroupID == targetBundleID || rawGroupID == contextTargetBundleID

        if matchesBundleID && !isExactCaseMatch {
            // el de una extensión se corrige con el identificador de su app: con el suyo sería otro grupo, y no compartirían nada
            let suya = targetBundleID.dropFirst(self.context.targetAppBundle?.bundleIdentifier.count ?? targetBundleID.count)
            let correctedGroup = "group." + (appID.bundleIdentifier.hasSuffix(suya) ? appID.bundleIdentifier.dropLast(suya.count) : appID.bundleIdentifier[...])
            let originalGroupWithTeam = groupIdentifier + "." + team.identifier
            
            if UserDefaults.standard.autoFixAppGroupIDs {
                return correctedGroup
            } else {
                let decision = try await self.context.handler.userCustomizationHandler.resolveAppGroupMismatch(
                    originalGroup: originalGroupWithTeam,
                    correctedGroup: correctedGroup
                )
                switch decision {
                case .correctAndProceed(let group):
                    return group
                case .keepOriginal(let group):
                    return group
                }
            }
        }

        return groupIdentifier + "." + team.identifier
    }
}

private extension FetchProvisioningProfilesOperation {
    func sanitizeAppIDName(name: String, bundleIdentifier: String) -> String {
        let sanitizedName = self.sanitizeToAscii(name)
        if !sanitizedName.isEmpty {
            return sanitizedName
        }

        return self.sanitizeToAscii(bundleIdentifier)
    }

    func sanitizeToAscii(_ string: String) -> String {
        let romanized = string.applyingTransform(.toLatin, reverse: false) ?? string

        let asciiConverted: String
        if let icuTransliterated = romanized.applyingTransform(StringTransform("Latin-ASCII"), reverse: false) {
            asciiConverted = icuTransliterated
        } else if let lossyData = romanized.data(using: .ascii, allowLossyConversion: true),
                  let lossyString = String(data: lossyData, encoding: .ascii) {
            asciiConverted = lossyString
        } else {
            asciiConverted = romanized
        }

        var result = ""
        result.reserveCapacity(min(asciiConverted.utf8.count, 50))
        var lastWasSpace = true

        for scalar in asciiConverted.unicodeScalars {
            if result.count >= 50 { break }

            if (scalar.value >= 0x30 && scalar.value <= 0x39) ||
               (scalar.value >= 0x41 && scalar.value <= 0x5A) ||
               (scalar.value >= 0x61 && scalar.value <= 0x7A) {
                result.unicodeScalars.append(scalar)
                lastWasSpace = false
            } else if !lastWasSpace {
                result.append(" ")
                lastWasSpace = true
            }
        }

        if lastWasSpace, !result.isEmpty {
            result.removeLast()
        }

        return result
    }
}
