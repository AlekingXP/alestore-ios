//
//  FirmaDeApps.swift
//  AleStore
//

import Foundation
import SideSign

// Une el motor de firma (SideStore/Core/Firma) con los pasos de instalar, volver a firmar y renovar.

extension UserDefaults
{
    /// Firmar como lo hacía SideStore. Es la vuelta atrás si el motor de AleStore da problemas.
    var usaMotorAnterior: Bool
    {
        get { self.bool(forKey: "usaMotorAnterior") }
        set { self.set(newValue, forKey: "usaMotorAnterior") }
    }
}

extension Firma
{
    /// Los informes de esta app. Fuera de la carpeta de cada app instalada, para que quede el de una que no llegó a instalarse.
    static var informes: Archivador
    {
        let raiz = FileManager.default.altstoreSharedDirectory ?? FileManager.default.applicationSupportDirectory
        return Archivador(carpeta: raiz.appendingPathComponent("InformesDeFirma", isDirectory: true))
    }
    
    /// Sin su grupo, AleStore guardó informes en su carpeta privada. Cuando el grupo vuelve, se juntan: sin su informe, a una app no se le revisan las
    /// renovaciones.
    static func juntarInformes()
    {
        guard FileManager.default.altstoreSharedDirectory != nil else { return }
        let sueltos = Archivador(carpeta: FileManager.default.applicationSupportDirectory.appendingPathComponent("InformesDeFirma", isDirectory: true))
        guard sueltos.carpeta.standardizedFileURL != Self.informes.carpeta.standardizedFileURL else { return }
        for x in sueltos.todos()
        {
            if Self.informes.uno(x.id).map({ $0.cuando < x.cuando }) ?? true { guard (try? Self.informes.guardar(x)) != nil else { continue } }
            sueltos.borrar(x.id)
        }
    }
    
    /// Las extensiones de una app se renuevan a la vez y anotan en el mismo informe.
    fileprivate static let candadoDeInformes = NSLock()
    
    /// Cambia el informe de lo que está instalado, si lo hay. Devuelve si lo había.
    @discardableResult
    static func anotar(en app: String, _ cambia: (inout Informe) -> Void) -> Bool
    {
        return Self.candadoDeInformes.withLock {
            guard var x = Self.informes.uno(app) else { return false }
            cambia(&x)
            try? Self.informes.guardar(x)
            return true
        }
    }
    
    /// La app se renovó: sigue firmada como estaba, con perfiles nuevos. El informe tiene que decir hasta cuándo. `certificado`: cuándo vence el suyo, que no cambia.
    static func renovado(app: String, perfiles: [Data], certificado: Date?)
    {
        let nuevos = perfiles.compactMap { Perfil($0) }
        Self.anotar(en: app) { x in
            x.renovada = Date()
            if !nuevos.isEmpty { x.expira = Self.vence(nuevos.map(\.expira), certificado: certificado) }
            for i in x.partes.indices
            {
                guard x.partes[i].perfil != nil, let id = x.partes[i].identificador, let q = nuevos.first(where: { Self.cubre($0.idApp, id) }) else { continue }
                x.partes[i].perfil?.nombre = q.nombre
                x.partes[i].perfil?.expira = q.expira.map { Int64($0.timeIntervalSince1970) }
                x.partes[i].perfil?.vencido = q.vencido()
            }
            x.hallazgos.removeAll { ["PROFILE-001", "PROFILE-002", "PROFILE-008", "GROUP-015"].contains($0.codigo) }
        }
        Self.informes.intentos.borrar(app)
    }
    
    /// AleStore se cierra mientras se instala a sí misma, sin saber cómo acabó. Lo sabe al volver a abrirse.
    static func cerrarElSuyo(instalada: Bool)
    {
        guard var x = Self.informes.intentos.uno(Bundle.Info.activeBundleIdentifier), x.instalada == nil, x.rechazo == nil else { return }
        if instalada
        {
            x.instalada = true
            if (try? Self.informes.guardar(x)) != nil { Self.informes.intentos.borrar(x.id) }
        }
        else
        {
            x.anotar(rechazo: "La instalación no terminó: sigue la AleStore de antes.", quien: "sin_saber")
            try? Self.informes.intentos.guardar(x)
        }
    }
    
    /// Una app quedó instalada con algo que contar. El objeto es el identificador de su informe.
    static let hayInforme = Notification.Name("AleStoreHayInformeDeFirma")
    
    private static func sitioDeDecisiones(app: String) -> URL { InstalledApp.appsDirectoryURL.appendingPathComponent(app).appendingPathComponent("DecisionesDeFirma.json") }
    
    /// Lo que la persona decidió sobre una app instalada, por su identificador firmado.
    static func decisiones(app: String) -> Decisiones?
    {
        return (try? Data(contentsOf: Self.sitioDeDecisiones(app: app))).flatMap { try? JSONDecoder().decode(Decisiones.self, from: $0) }
    }
    
    static func guardar(_ x: Decisiones, app: String) throws
    {
        let sitio = Self.sitioDeDecisiones(app: app)
        if x.vacias
        {
            try? FileManager.default.removeItem(at: sitio)
            return
        }
        try FileManager.default.createDirectory(at: sitio.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(x).write(to: sitio, options: .atomic)
    }
    
    static func avisar(_ id: String)
    {
        DispatchQueue.main.async { NotificationCenter.default.post(name: Self.hayInforme, object: id) }
    }
    
    /// El mismo error del iPhone, con lo que significa y qué hacer, si se reconoce.
    static func explicar(_ error: Error) -> Error
    {
        guard let x = Contrato.deMensaje("\(error)"), let fallo = Contrato.errores[x.codigo] else { return error }
        let suyo = error as NSError
        let mas: [String: Any] = [NSLocalizedDescriptionKey: "\(x.significa) \(fallo.recomendacion) (\(x.codigo))", NSUnderlyingErrorKey: suyo]
        return NSError(domain: suyo.domain, code: suyo.code, userInfo: suyo.userInfo.merging(mas) { $1 })
    }
}

extension InstallAppOperationContext
{
    /// Solo instala perfiles nuevos. La app no se vuelve a firmar, así que no se le puede cambiar nada.
    var soloRenueva: Bool { !self.pipelineSteps.contains { $0.step == .resignApp } }
    
    /// Lo que se está firmando es la copia de respaldo, que entra un momento en el lugar de la app para leer sus datos.
    var firmaElRespaldo: Bool { self.targetAppBundle?.fileURL.path.contains("/SideBackup-") == true }
    
    /// Los pasos de esta operación meten un momento al ayudante en el lugar de la app.
    var llevaAyudante: Bool { self.pipelineSteps.contains { $0.step == .stageBackupApp } }
    
    /// La app tal como se descargó, si se guardó. Del ayudante, tal como sale de AleStore.
    var appOriginal: URL?
    {
        if self.firmaElRespaldo { return self.originalDelAyudante }
        guard let huella = self.appBundleFingerprint else { return nil }
        let sitio = InstalledApp.payloadURL(forSignature: huella)
        return FileManager.default.fileExists(atPath: sitio.path) ? sitio : nil
    }
    
    private func carpeta(de app: String) -> URL { InstalledApp.appsDirectoryURL.appendingPathComponent(app) }
    
    /// La app de esta operación tal como quedó apuntada: su identificador ya firmado, delante de los de sus extensiones; los demás nombres que tuvo, y la
    /// cuenta con que se instaló.
    private func instalada() async -> (partes: [String], nombres: Set<String>, cuenta: String?)?
    {
        guard let objeto = self.installedApp?.objectID else { return nil }
        let db = self.dbBackgroundContext
        return await db.perform {
            guard let app = try? db.existingObject(with: objeto) as? InstalledApp, !app.resignedBundleIdentifier.isEmpty else { return nil }
            let nombres = [app.resignedBundleIdentifier, app.bundleIdentifier, app.customBundleIdentifier ?? ""]
            return (nombres.prefix(1) + app.appExtensions.map(\.resignedBundleIdentifier).sorted(), Set(nombres), app.team?.identifier)
        }
    }
    
    /// Al renovar y al hacer un respaldo, cómo terminan los identificadores de las extensiones que siguen instaladas. La copia guardada de la app es la de
    /// antes de quitarle extensiones, y pedir un identificador para una que ya no está gasta uno de los diez de una cuenta gratuita.
    func extensionesInstaladas() async -> Set<String>?
    {
        guard self.soloRenueva || self.llevaAyudante, let partes = await self.instalada()?.partes else { return nil }
        return Set(partes.dropFirst().map { $0.dropFirst(partes[0].count).lowercased() })
    }
    
    /// Las extensiones que sobran en la copia guardada de una app a la que se le está haciendo un respaldo: después vuelve con las que tenía, sin preguntar otra
    /// vez y sin contar lo que haya cambiado en los ajustes. Nada, si alguna de las instaladas no se reconoce por su nombre.
    func extensionesDeMas(en app: ALTApplication) async -> Set<ALTApplication>?
    {
        guard self.llevaAyudante, let puestas = await self.extensionesInstaladas() else { return nil }
        let sobran = app.appExtensions.filter { !puestas.contains($0.bundleIdentifier.dropFirst(app.bundleIdentifier.count).lowercased()) }
        return app.appExtensions.count - sobran.count == puestas.count ? sobran : nil
    }
    
    /// El equipo de la firma de la app instalada, si se sabe. Con un certificado puesto a mano no es el de la cuenta con que se instaló.
    private func equipo(de app: String) -> String?
    {
        let suyos = self.permisosInstalados(app: app, parte: app) ?? [:]
        return suyos["com.apple.developer.team-identifier"]?.comoTexto ?? suyos["application-identifier"]?.comoTexto?.split(separator: ".").first.map(String.init)
    }
    
    /// Con qué identificador hay que seguir, si se trabaja con una app ya instalada y es de esta cuenta. Al renovarla, y mientras el ayudante de respaldos
    /// ocupa su lugar, no puede ser otro: Apple daría un perfil para una app que no es ninguna, la renovación se daría por buena y la app dejaría de abrir.
    /// Al volver a firmarla sí, si la persona le puso uno nuevo.
    func identificadorInstalado(equipo: String) async throws -> String?
    {
        guard !self.pipelineSteps.contains(where: { $0.step == .downloadApp }), let x = await self.instalada() else { return nil }
        let id = x.partes[0], quien = self.equipo(de: id) ?? x.cuenta, tieneQueSerEse = self.soloRenueva || self.firmaElRespaldo
        guard tieneQueSerEse || x.nombres.contains(self.targetBundleIdentifier) else { return nil }
        if quien == equipo || (quien == nil && (tieneQueSerEse || id.contains(equipo))) { return id }
        if tieneQueSerEse { throw Firma.NoSePudo(codigo: "ACCOUNT-003", detalle: "La firmó el equipo \(quien ?? ""), y la cuenta que está dentro es del \(equipo).") }
        return nil
    }
    
    /// Los perfiles de una app que firmó otra cuenta, o un certificado puesto a mano, si todavía duran más de lo que daría renovarla. Ninguno de esta
    /// cuenta le sirve, y no le hace falta: se queda con los suyos.
    func perfilesQueDuran(equipo: String) async -> [String: ALTProvisioningProfile]?
    {
        guard self.soloRenueva, let partes = await self.instalada()?.partes, let quien = self.equipo(de: partes[0]), quien != equipo else { return nil }
        let suyos = self.perfilesInstalados(app: partes[0])
        guard let elDeLaApp = suyos[partes[0]], elDeLaApp.expirationDate.timeIntervalSinceNow > 7 * 86400 else { return nil }
        return Dictionary(uniqueKeysWithValues: suyos.map { (self.targetBundleIdentifier + $0.key.dropFirst(partes[0].count), $0.value) })
    }
    
    private func perfilesInstalados(app: String) -> [String: ALTProvisioningProfile]
    {
        if app.isAltStoreAppID
        {
            let suyas = ALTApplication(fileURL: Bundle.Info.activeBundleURL)?.allAppBundles ?? []
            return suyas.reduce(into: [:]) { sale, x in if x.bundleIdentifier.hasPrefix(app) { sale[x.bundleIdentifier] = x.provisioningProfile } }
        }
        let sitio = self.carpeta(de: app).appendingPathComponent("ProvisioningProfiles")
        let archivos = ((try? FileManager.default.contentsOfDirectory(at: sitio, includingPropertiesForKeys: nil)) ?? []).filter { $0.pathExtension == "mobileprovision" }
        return archivos.reduce(into: [:]) { sale, x in
            let id = x.deletingPathExtension().lastPathComponent
            if id.hasPrefix(app) { sale[id] = (try? Data(contentsOf: x)).flatMap { try? ALTProvisioningProfile(data: $0) } }
        }
    }
    
    /// Los permisos con que está firmada una parte de la app instalada, si se sabe. Los dos identificadores son los ya firmados.
    func permisosInstalados(app: String, parte: String) -> [String: Firma.Valor]?
    {
        // de sí misma AleStore no guarda copia. Los lee del programa que está corriendo, que es el instalado
        if app.isAltStoreAppID
        {
            return ALTApplication(fileURL: Bundle.Info.activeBundleURL)?.allAppBundles.first { $0.bundleIdentifier == parte }.map { Firma.Valor.diccionario($0.entitlements) }
        }
        let sitio = self.carpeta(de: app).appendingPathComponent("Entitlements").appendingPathComponent("\(parte).plist")
        return (try? Data(contentsOf: sitio)).flatMap(Firma.Valor.diccionario(plist:))
    }
    
    /// Los grupos que llevan en su firma la app instalada y sus extensiones, con el nombre que les dio la cuenta.
    func gruposInstalados(app: String) -> [String]
    {
        if app.isAltStoreAppID
        {
            return Set((ALTApplication(fileURL: Bundle.Info.activeBundleURL)?.allAppBundles ?? []).flatMap { $0.entitlements[.appGroups] as? [String] ?? [] }).sorted()
        }
        let sitio = self.carpeta(de: app).appendingPathComponent("Entitlements")
        let partes = ((try? FileManager.default.contentsOfDirectory(at: sitio, includingPropertiesForKeys: nil)) ?? []).filter { $0.pathExtension == "plist" }
        return Set(partes.flatMap { (try? Data(contentsOf: $0)).flatMap(Firma.Valor.diccionario(plist:))?[Firma.grupos]?.textos ?? [] }).sorted()
    }
    
    /// Lo que la persona decidió otra vez que firmó esta app. Lo que haya decidido ahora manda.
    func cargarDecisiones(app: String) { if self.decisiones == nil { self.decisiones = Firma.decisiones(app: app) } }
    /// Si en esta firma nadie las miró (el motor anterior no lo hace), se queda guardado lo que había.
    func guardarDecisiones(app: String) throws { if let x = self.decisiones { try Firma.guardar(x, app: app) } }
    
    /// La app quedó instalada: su informe pasa a ser el de lo que hay en el teléfono. Avisa si hay algo que la persona deba saber.
    func cerrarInforme()
    {
        guard var x = self.informeDeFirma else { return }
        x.instalada = true
        self.informeDeFirma = x
        guard (try? Firma.informes.guardar(x)) != nil else { return }
        Firma.informes.intentos.borrar(x.id)
        if [.advertencias, .bloqueado].contains(x.resumen) { Firma.avisar(x.id) }
    }
    
    /// Qué se intentó y por qué no salió. Va aparte: el informe de la app instalada sigue siendo el de la que está puesta.
    func anotarIntento(_ error: Error) async
    {
        let quien = Firma.quienLoDijo(error)
        guard quien != "cancelada" else { return }
        // renovar corre sola todos los días: un corte de la conexión no es un diagnóstico de la app
        if self.soloRenueva, !(error is Firma.NoSePudo) { return }
        
        var x: Firma.Informe
        if let ya = self.informeDeFirma { x = ya } else { x = await self.informeDeIntento() }
        if let e = error as? Firma.NoSePudo
        {
            if !x.hallazgos.contains(where: { $0.codigo == e.codigo }) { x.anotar(Firma.Hallazgo(e.codigo, detalle: e.detalle)) }
            if x.bien == nil, Firma.bloquea(e.codigo) { x.bien = false }
        }
        else { x.anotar(rechazo: "\(error)", quien: quien) }
        x.clasificacion = Firma.clasificar(x.hallazgos)
        self.informeDeFirma = x
        try? Firma.informes.intentos.guardar(x)
    }
    
    /// La renovación salió bien. De una app sin informe, puesta por una versión vieja, se abre uno si hay algo que contar.
    func anotarRenovacion(app: String, perfiles: [Data]) async
    {
        if !Firma.informes.hay(app), !self.registroDeFirma.hallazgos.isEmpty
        {
            var x = await self.informeDeIntento()
            (x.instalada, x.firmoCon) = (true, "anterior")
            x.clasificacion = Firma.clasificar(x.hallazgos)
            try? Firma.informes.guardar(x)
            Firma.avisar(x.id)
        }
        Firma.renovado(app: app, perfiles: perfiles, certificado: self.certificadoInstalado(app: app).flatMap { Firma.Certificado(der: $0) }?.vence)
    }
    
    /// Lo que se sabe de una app que ni siquiera llegó a firmarse.
    private func informeDeIntento() async -> Firma.Informe
    {
        let equipo = try? await AuthManager.shared.getAuthenticatedTeam()
        let (parte, info) = (self.targetAppBundle, self.targetAppBundle?.infoPlist["CFBundleShortVersionString"] as? String ?? "")
        let firmado = await self.instalada()?.partes[0] ?? self.targetBundleIdentifier
        var x = Firma.Informe(version: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "", cuando: Date(), operacion: self.queSeHace,
                              cuenta: Firma.cuenta(equipo), equipo: equipo?.identifier ?? "",
                              app: .init(nombre: parte?.name ?? self.bundleIdentifier, version: info, identificador: self.bundleIdentifier, identificadorFirmado: firmado, firmada: !(parte?.entitlements.isEmpty ?? true)))
        x.firmoCon = UserDefaults.standard.usaMotorAnterior ? "anterior" : "alestore"
        x.hallazgos = self.registroDeFirma.hallazgos
        return x
    }
    
    /// La operación, con la palabra del informe.
    var queSeHace: String
    {
        switch self.operacion
        {
        case .refresh?: return "renovar"
        case .backup?: return "respaldar"
        case .restore?: return "restaurar"
        case .activate?: return "activar"
        case .deactivate?: return "desactivar"
        case .resign?: return "firmar"
        default: return self.pipelineSteps.contains { $0.step == .downloadApp } ? "instalar" : self.soloRenueva ? "renovar" : "firmar"
        }
    }
    
    /// Lo firmado, si se puede instalar. Todo paso que saca la app de aquí (empaquetarla, exportarla, mandarla, instalarla) lo pide antes.
    @discardableResult
    func exigirAprobada() throws -> ALTApplication
    {
        guard let x = self.resignedAppBundle, let aprobada = self.aprobada else { throw Firma.NoSePudo(codigo: "VERIFY-001", detalle: "") }
        try aprobada.comprobar(x.fileURL)
        return x
    }
    
    /// Lo que este iPhone mira de un perfil, dicho antes de firmar con él y de mandar la app entera. El identificador guardado puede ser de otro (una copia de
    /// seguridad puesta en un iPhone nuevo): si no está en el perfil, se le pregunta al que está conectado. Si no contesta, lo dirá él al instalar.
    func exigirQueSirvan(_ perfiles: [ALTProvisioningProfile]) async throws
    {
        var conectado: String?
        for q in perfiles.compactMap({ Firma.Perfil($0.data) })
        {
            if ["empresa", "app-store"].contains(q.tipo)
            {
                throw Firma.NoSePudo(codigo: "PROFILE-004", detalle: "«\(q.nombre)» es de \(q.deEmpresa ? "empresa" : "la App Store: no trae ningún iPhone").")
            }
            guard let guardado = knownUDID(), !q.incluye(iPhone: guardado) else { continue }
            if conectado == nil { conectado = try? await fetchUDID(forceLive: true) }
            guard let conectado, !q.incluye(iPhone: conectado) else { continue }
            throw Firma.NoSePudo(codigo: "PROFILE-006", detalle: "«\(q.nombre)» sirve para \(q.dispositivos.count == 1 ? "otro aparato" : "otros \(q.dispositivos.count) aparatos").")
        }
    }
    
    /// El perfil que la persona puso a mano no pasa por el portal. Antes de renovar con él, lo mismo que con los de Apple: que sirva para lo instalado.
    func revisarRenovacion(conElPuesto perfil: ALTProvisioningProfile) async throws
    {
        guard self.soloRenueva, let app = await self.instalada()?.partes[0] else { return }
        guard perfil.expirationDate > Date() else { throw Firma.NoSePudo(codigo: "PROFILE-003", detalle: "Es el que se eligió para esta app: «\(perfil.name)».") }
        try await self.exigirQueSirvan([perfil])
        if let suyo = self.permisosInstalados(app: app, parte: app) { try self.revisarRenovacion(app: app, parte: app, instalado: suyo, perfil: perfil) }
        try await self.revisarExtensiones(con: perfil)
    }
    
    /// ¿Vive toda la app del perfil de la principal? Al renovar lo dice lo que está puesto, y no la ficha. La de una AleStore que se volvió a poner desde la
    /// computadora puede decir lo contrario, y con el perfil equivocado ya no se podría renovar a sí misma.
    func mirarSiHayUnSoloPerfil() async
    {
        guard self.soloRenueva, let partes = await self.instalada()?.partes else { return }
        var delPrincipal: Set<Bool> = []
        for parte in partes.dropFirst()
        {
            guard let suyo = self.permisosInstalados(app: partes[0], parte: parte)?["application-identifier"]?.comoTexto else { continue }
            if suyo.hasSuffix("." + parte) { delPrincipal.insert(false) } else if suyo.hasSuffix("." + partes[0]) { delPrincipal.insert(true) }
        }
        if delPrincipal.count == 1 { self.useMainProfile = delPrincipal.contains(true) }
    }
    
    /// Con un solo perfil para todo, las extensiones viven del de la app: si el nuevo no les sirve, no las mira nadie más.
    func revisarExtensiones(con perfil: ALTProvisioningProfile) async throws
    {
        guard self.soloRenueva, let partes = await self.instalada()?.partes else { return }
        for parte in partes.dropFirst()
        {
            guard let instalado = self.permisosInstalados(app: partes[0], parte: parte) else { continue }
            try self.revisarRenovacion(app: partes[0], parte: parte, instalado: instalado, perfil: perfil)
        }
    }
    
    /// El certificado con que está firmada la app instalada, si se guardó. AleStore lo lee del programa que está corriendo.
    private func certificadoInstalado(app: String) -> Data?
    {
        if app.isAltStoreAppID { return Firma.programa(de: Bundle.Info.activeBundleURL)?.certificado?.der }
        return (self.installedApp?.signingCertificateURL).flatMap { try? Data(contentsOf: $0) }.flatMap { Firma.Certificado(der: $0) }?.der
    }
    
    /// Al renovar solo cambia el perfil. Si el nuevo no autoriza algo que la app instalada ya lleva, o no trae el certificado con que está firmada, dejaría de
    /// abrir cuando venza el viejo: antes que dar por buena esa renovación, se detiene y se dice. El perfil viejo sigue puesto, así que hay tiempo de volver a
    /// firmarla. De las apps sin informe, puestas por una versión vieja, no se sabe con certeza qué permisos llevan: por eso solo no se detiene, y queda dicho. Su
    /// identificador y su certificado sí se saben.
    func revisarRenovacion(app: String, parte: String, instalado: [String: Firma.Valor], perfil: ALTProvisioningProfile) throws
    {
        let trae = Firma.Valor.diccionario(perfil.entitlements)
        let codigos = ["PROFILE-001", "PROFILE-002", "PROFILE-008", "GROUP-015"]
        let sobran = instalado.filter { !Firma.autoriza($0.value, da: trae[$0.key]) }.keys.sorted()
        let grupos = (tenia: instalado[Firma.grupos]?.textos ?? [], trae: trae[Firma.grupos]?.textos ?? [])
        let perdidos = grupos.tenia.filter { x in !grupos.trae.contains { Firma.pasa(x, $0) } }
        
        var falla: Firma.NoSePudo?
        if sobran.contains("application-identifier")
        {
            falla = Firma.NoSePudo(codigo: "PROFILE-001", detalle: "La parte es \(parte) y el perfil es de \(trae["application-identifier"]?.comoTexto ?? "otra").")
        }
        else if let suyo = self.certificadoInstalado(app: app), let q = Firma.Perfil(perfil.data), !q.certificados.contains(suyo)
        {
            falla = Firma.NoSePudo(codigo: "PROFILE-002", detalle: "La app instalada está firmada con un certificado que ya no está en su perfil. Vuelve a firmarla.")
        }
        // el mismo grupo con otro nombre: para el iPhone son dos carpetas
        else if let x = perdidos.first, let y = grupos.trae.first(where: { GruposDeRespaldo.sinEquipo($0) == GruposDeRespaldo.sinEquipo(x) })
        {
            falla = Firma.NoSePudo(codigo: "GROUP-015", detalle: "Era «\(x)», y ahora sería «\(y)».")
        }
        else if !sobran.isEmpty
        {
            let que = sobran.map { $0 == Firma.grupos ? "App Groups (\(perdidos.joined(separator: ", ")))" : Firma.Contrato.capacidad(de: $0)?.nombre ?? $0 }
            falla = Firma.NoSePudo(codigo: "PROFILE-008", detalle: "No autoriza \(que.joined(separator: ", "))\(parte == app ? "" : " en \(parte)").")
        }
        
        let hayInforme = Firma.anotar(en: app) { x in
            // lo que dijo la renovación anterior de esta parte ya no cuenta: vale lo que pase ahora
            x.hallazgos.removeAll { codigos.contains($0.codigo) && $0.parte == parte }
        }
        guard let falla else { return }
        if hayInforme || app.isAltStoreAppID || ["PROFILE-001", "PROFILE-002"].contains(falla.codigo) { throw falla }
        self.registroDeFirma.anotar(Firma.Hallazgo("ENT-002", parte: parte, detalle: "\(falla.detalle) Si deja de abrir, vuelve a firmarla."))
    }
    
    /// El ayudante lee los datos de la app y los deja en la carpeta del grupo de AleStore. Sin ese grupo los dejaría donde ella no los ve; sin uno de los de la
    /// app, lo que comparte ahí no entraría en el respaldo, y el iPhone borraría su carpeta al quitarla. Se mira en el perfil antes de firmar y en la firma después.
    func comprobarAyudante(_ grupos: [String]) async throws
    {
        guard let suyo = Bundle.main.altstoreAppGroup, grupos.contains(suyo) else
        {
            throw Firma.NoSePudo(codigo: "GROUP-010", detalle: "AleStore guarda los respaldos en «\(Bundle.main.altstoreAppGroup ?? "ninguno")», y el ayudante llevaría \(grupos.isEmpty ? "ninguno" : grupos.joined(separator: ", ")).")
        }
        if let raro = grupos.first(where: { Firma.marcador($0, grupo: true) }) { throw Firma.NoSePudo(codigo: "GROUP-010", detalle: "Trae un hueco que nadie rellenó: \(raro).") }
        // una app desactivada no está en el teléfono: lo que no quepa sigue en su respaldo, y se dice al terminar
        guard self.estabaPuesta, let app = await self.instalada()?.partes[0] else { return }
        let faltan = self.gruposInstalados(app: app).filter { !grupos.contains($0) }
        if !faltan.isEmpty { throw Firma.NoSePudo(codigo: "GROUP-010", detalle: "Le faltaría \(faltan.joined(separator: ", ")), que la app sí tiene.") }
    }
    
    /// Las carpetas de un respaldo, con algo dentro, de grupos que la app no lleva en su firma.
    func sinDueno(en respaldo: URL) -> [String]
    {
        let hay = { (x: URL) in (try? FileManager.default.contentsOfDirectory(atPath: x.path)) ?? [] }
        let grupos = (self.resignedAppBundle?.allAppBundles ?? []).flatMap { $0.entitlements[.appGroups] as? [String] ?? [] }
        return GruposDeRespaldo.sinDueno(grupos, hay(respaldo)).filter { !hay(respaldo.appendingPathComponent($0)).isEmpty }
    }
    
    /// Al firmar otra vez una app que está puesta, sus grupos tienen que llamarse igual. Con otro nombre, o sin uno de ellos, el iPhone le da una carpeta vacía y
    /// borra la de antes. Solo cuentan los que la app sigue pidiendo: si su autor quitó uno, es cosa suya. Si el cambio lo pidió la persona, devuelve lo que hay que
    /// decirle antes.
    func compararConLoInstalado(_ e: Firma.Encargo, _ partes: [Firma.Parte]) async throws -> [String]
    {
        guard !self.firmaElRespaldo, let app = partes.first(where: { $0.tipo == "app" })?.identificador, await AppsApuntadas.estaPuesta(app) else { return [] }
        var cambios: [String] = []
        // con qué nombre quedó cada uno la vez anterior: alguno no se parece al que pide la app, porque lo puso una corrección
        let deAntes = Firma.informes.uno(app)?.grupos ?? []
        for (ruta, pide) in e.pedidos.sorted(by: { $0.key < $1.key })
        {
            guard let p = partes.first(where: { $0.paquete == ruta && ["app", "extension"].contains($0.tipo) }), let id = p.identificador,
                  let tenia = self.permisosInstalados(app: app, parte: id)?[Firma.grupos]?.textos else { continue }
            let (ahora, pedidos) = (p.permisos?[Firma.grupos]?.textos ?? [], pide[Firma.grupos]?.textos ?? [])
            let equipo = e.perfiles[ruta]?.equipo ?? ""
            let base = { (x: String) in Firma.sinSufijo(x, equipo, e.origen).lowercased() }
            for x in tenia where !ahora.contains(x)
            {
                // el mismo con otro nombre, lleve detrás el equipo que lleve. Uno que la app ya tenía no es este, es otro grupo suyo; y si una parte lleva los dos, también
                let suyo = deAntes.first { $0.parte == ruta && ($0.nombre ?? $0.pedido) == x }.map(\.pedido).flatMap { pedidos.contains($0) ? $0 : nil }
                let conEl = partes.compactMap { $0.permisos?[Firma.grupos]?.textos }.filter { $0.contains(x) }.flatMap { $0 }
                let otro = ahora.first { !tenia.contains($0) && !conEl.contains($0) && Firma.sinNingunEquipo($0).lowercased() == Firma.sinNingunEquipo(x).lowercased() }
                    ?? suyo.flatMap { self.nombreFinal(del: $0, autorizados: ahora, equipo: equipo) }
                guard otro != nil || suyo != nil || pedidos.contains(where: { base($0) == base(x) }) else { continue }
                // su nombre original, que es el que trae sin el sufijo de la cuenta que la firmó antes
                if let otro, self.decisiones?.gruposOriginales == true, pedidos.contains(where: { Firma.sinSufijo($0, equipo, e.origen) == otro })
                {
                    let frase = "«\(x)» pasa a llamarse «\(otro)». Para el iPhone es otra carpeta: lo que la app comparte con sus extensiones empieza de cero. Si te importa, di que no, haz un respaldo y vuelve a pedir el nombre original desde su informe."
                    if !cambios.contains(frase) { cambios.append(frase) }
                    continue
                }
                throw Firma.NoSePudo(codigo: "GROUP-015", detalle: "La app instalada tiene «\(x)»" + (otro.map { ", y ahora sería «\($0)»." } ?? ", y la firma nueva no lo lleva."))
            }
        }
        return cambios
    }
    
    /// Con qué nombre queda en la firma un grupo que la app pide, si queda.
    func nombreFinal(del grupo: String, autorizados: [String], equipo: String) -> String?
    {
        if let x = self.registroDeFirma.nombres[grupo], autorizados.contains(x) { return x }
        if autorizados.contains(grupo) { return grupo }
        return Firma.renombres([grupo], pedidos: [grupo], da: .textos(autorizados), equipo: equipo, origen: self.registroDeFirma.origen).first?.autorizado
    }
    
    /// Si la app se quedaría sin algo de lo que pide, se le dice a la persona qué y por qué antes de que llegue al teléfono. Una sola vez: lo que ya aceptó no se
    /// vuelve a preguntar. En un respaldo no se pregunta: es la misma app que ya tenía. Sin nadie delante se sigue y queda en el informe, salvo que la app
    /// instalada tenga algo de eso, o que un grupo cambie de nombre: quitárselo sin decirlo no lo decide AleStore.
    func aceptarPerdidas(_ x: Firma.Informe, cambios: [String], appName: String) async throws
    {
        guard !self.llevaAyudante else { return }
        let nuevas = x.hallazgos.filter { h in
            // quitarle una parte ya lo decidió la persona, al preguntárselo o en sus ajustes
            guard h.codigo != "IPA-004", Firma.clase(de: h.codigo, parte: h.parte, clave: h.clave) == .parcial else { return false }
            return !Self.marcas(h, x).isSubset(of: self.decisiones?.aceptadas ?? [])
        }
        guard !nuevas.isEmpty || !cambios.isEmpty else { return }
        let frases = cambios + nuevas.map { h -> String in
            let que = Firma.Contrato.capacidad(de: h.clave)
            let donde = h.parte.isEmpty ? "" : " (\((h.parte as NSString).lastPathComponent))"
            let cuales = Self.perdidos(h, x).map { "«\($0)»" }.joined(separator: ", ")
            return [que.map { "\($0.nombre)\(donde): \($0.sinElla)" } ?? "\(h.usuario)\(donde)", que == nil ? h.detalle : h.usuario, cuales.isEmpty ? "" : "Se queda sin \(cuales)."].filter { !$0.isEmpty }.joined(separator: " ")
        }
        if let acepta = await self.handler.signingHandler.acceptLosses(frases.reduce(into: []) { if !$0.contains($1) { $0.append($1) } }, appName: appName)
        {
            guard acepta else
            {
                // dijo que no al nombre original del grupo: que no se lo vuelva a pedir cada firma
                if !cambios.isEmpty { Firma.olvidarOriginales(app: x.app.identificadorFirmado) }
                throw OperationError.cancelled
            }
        }
        // el iPhone borra lo que se compartía con el nombre de antes: sin que nadie lo lea, no se hace
        else if let cambio = cambios.first { throw Firma.NoSePudo(codigo: "GROUP-015", detalle: cambio) }
        // se mira por el identificador con que queda: al actualizar, la operación no lleva la app que va a sustituir
        else if case let app = x.app.identificadorFirmado, await AppsApuntadas.estaPuesta(app), let falta = nuevas.first(where: { h in
            let parte = x.partes.first { $0.paquete == h.parte && ["app", "extension"].contains($0.tipo) }?.identificador
            return !h.clave.isEmpty && parte.flatMap { self.permisosInstalados(app: app, parte: $0)?[h.clave] } != nil
        })
        {
            throw Firma.NoSePudo(codigo: falta.codigo, detalle: "La app instalada lo tiene y lo perdería. Vuelve a firmarla con AleStore abierta para decidirlo. \(falta.detalle)".trimmingCharacters(in: .whitespaces))
        }
        // lo que nadie vio no queda aceptado: la próxima vez, con la persona delante, se pregunta
        else { return }
        var d = self.decisiones ?? Firma.Decisiones()
        d.aceptadas = nuevas.reduce(into: Set(d.aceptadas ?? [])) { $0.formUnion(Self.marcas($1, x)) }.sorted()
        self.decisiones = d
    }
    
    /// Con qué se reconoce algo que ya se aceptó perder. Los grupos van uno a uno, por su nombre: quien aceptó quedarse sin uno no aceptó quedarse sin el que
    /// traiga la versión siguiente. De lo que es de AleStore, el detalle ya los nombra.
    private static func marcas(_ h: Firma.Hallazgo, _ x: Firma.Informe) -> Set<String>
    {
        let (base, suyos) = ([h.codigo, h.parte, h.clave], Self.perdidos(h, x))
        return Set((suyos.isEmpty ? [h.codigo == "ENT-013" ? h.detalle : ""] : suyos).map { (base + ($0.isEmpty ? [] : [$0])).joined(separator: "|") })
    }
    
    /// Los grupos de los que habla un hallazgo y que no llegaron a la firma, como los pide la app.
    private static func perdidos(_ h: Firma.Hallazgo, _ x: Firma.Informe) -> [String]
    {
        return h.clave == Firma.grupos ? (x.grupos ?? []).filter { $0.parte == h.parte && $0.enLaFirma != true && h.detalle.contains($0.pedido) }.map(\.pedido) : []
    }
    
    /// Firmar con otra cuenta una app que ya está puesta no cambia la que hay: pone otra al lado, sin sus datos. Se pregunta antes de gastar un identificador en
    /// ella, al volver a firmarla y también al instalarla o actualizarla.
    func avisarSiEsOtraCuenta(equipo: String, appName: String) async throws
    {
        guard !self.soloRenueva, !self.llevaAyudante else { return }
        let id = self.targetBundleIdentifier
        var puestas: [(id: String, cuenta: String?)] = []
        if let x = await self.instalada() { if x.nombres.contains(id) { puestas = [(x.partes[0], x.cuenta)] } }
        else { puestas = await AppsApuntadas.puestas(como: id) }
        let equipos = puestas.compactMap { self.equipo(de: $0.id) ?? $0.cuenta }.filter { !$0.isEmpty }
        // si hay una de esta cuenta, es esa la que se cambia
        guard let quien = equipos.first, !equipos.contains(equipo) else { return }
        guard let acepta = await self.handler.signingHandler.separateApp(appName: appName) else
        {
            throw Firma.NoSePudo(codigo: "ACCOUNT-003", detalle: "La firmó el equipo \(quien), y la cuenta que está dentro es del \(equipo): quedaría otra app al lado, sin los datos de esta.")
        }
        guard acepta else { throw OperationError.cancelled }
    }
    
    /// Lo que no volvió de un respaldo recién restaurado: carpetas de grupos que la app no lleva en su firma, y archivos. Queda dicho en su informe.
    func anotarVuelta(_ v: Respaldo.Resultado, app: String)
    {
        Firma.anotar(en: app) { x in
            if !v.sinSitio.isEmpty { x.anotar(Firma.Hallazgo("GROUP-018", clave: Firma.grupos, detalle: "Son los de \(v.sinSitio.joined(separator: ", ")).")) }
            Self.anotar(v.omitidos, en: &x)
        }
        if v.entera != true { Firma.avisar(app) }
    }
    
    /// Se activó sin respaldo que devolverle.
    func anotarSinRespaldo(app: String) { Firma.anotar(en: app) { $0.anotar(Firma.Hallazgo("BACKUP-010")) } }
    
    /// Los archivos que no entraron en un respaldo. Van en el informe de la app que vuelve a su sitio, que ya está hecho y sustituye al de antes.
    func anotarFaltas(_ omitidos: [Respaldo.Omitido])
    {
        guard var x = self.apartadas[.app]?.report else { return }
        Self.anotar(omitidos, en: &x)
        self.apartadas[.app]?.report = x
    }
    
    /// Lo que dijo el respaldo anterior ya no cuenta: vale lo que falte en este.
    static func anotar(_ omitidos: [Respaldo.Omitido], en x: inout Firma.Informe)
    {
        x.hallazgos.removeAll { $0.codigo == "BACKUP-009" }
        let faltan = Firma.lista(omitidos)
        if !faltan.isEmpty { x.anotar(Firma.Hallazgo("BACKUP-009", detalle: faltan)) }
    }
    
    /// Los permisos que hay que pedirle a Apple para una parte y poner en su firma.
    func pedido(id original: String, declara: [String: Firma.Valor], instalado: [String: Firma.Valor]?) -> [String: Firma.Valor]
    {
        // al renovar no se firma: el perfil nuevo tiene que autorizar exactamente lo que la app ya lleva
        if self.soloRenueva, let instalado { return instalado }
        // el ayudante lee los datos compartidos de la app: necesita sus mismos grupos, y nada más de ella
        if self.firmaElRespaldo { return declara.merging([Firma.grupos: .textos(self.additionalEntitlements[.appGroups] as? [String] ?? [])]) { $1 } }
        
        var pide = self.decisiones?.partes[original]?.aplicar(a: declara) ?? declara
        guard self.esAleStoreDeVerdad else { return self.sinLoDeAleStore(pide, parte: original) }
        // sin su grupo AleStore no abre, y un paquete suyo sin firma no declara ninguno
        let suyos = pide[Firma.grupos]?.textos ?? []
        if !suyos.contains(where: { $0.hasPrefix(Bundle.baseAltStoreAppGroupID) }) { pide[Firma.grupos] = .textos(suyos + [Bundle.baseAltStoreAppGroupID]) }
        return pide
    }
    
    /// En la carpeta del grupo de AleStore están la cuenta, la base de datos y los respaldos de todas las apps; en su llavero, sus claves. Una app que los pida no
    /// los recibe, se llame como se llame.
    private func sinLoDeAleStore(_ pide: [String: Firma.Valor], parte: String) -> [String: Firma.Valor]
    {
        var pide = pide
        for clave in [Firma.grupos, Firma.llavero]
        {
            guard let suyos = pide[clave]?.textos else { continue }
            // un llavero cambia lo de delante por el equipo que firma: también se mira cómo va a quedar
            let ajenos = suyos.filter { x in self.esDeOtraAleStore(x) || (clave == Firma.llavero && x.firstIndex(of: ".").map { self.esDeOtraAleStore(String(x[x.index(after: $0)...])) } == true) }
            let quedan = suyos.filter { !ajenos.contains($0) }
            guard !ajenos.isEmpty else { continue }
            pide[clave] = quedan.isEmpty ? nil : .textos(quedan)
            self.registroDeFirma.anotar(Firma.Hallazgo("ENT-013", clave: clave, detalle: "\(parte) pide \(ajenos.joined(separator: ", "))."))
        }
        return pide
    }
    
    /// ¿Es el grupo o el llavero de una AleStore que no es esta app? La de siempre puede firmar a la de pruebas, y al revés: cada una lleva el suyo, y solo si
    /// queda en su mismo sitio del teléfono. El de la que está firmando no se lo lleva nadie: para eso está `esAleStoreDeVerdad`.
    func esDeOtraAleStore(_ x: String) -> Bool
    {
        guard let quien = Firma.esDeAleStore(x) else { return false }
        // la que ya está puesta lleva el equipo detrás de su identificador. En un paquete que llega, ese sería otro sitio del teléfono
        let yaPuesta = self.origenDeAleStore == .suCopia || !self.pipelineSteps.contains { $0.step == .downloadApp }
        return quien == Bundle.Info.appbundleIdentifier || quien != (yaPuesta ? Firma.esDeAleStore(self.targetBundleIdentifier) : self.targetBundleIdentifier.lowercased())
    }
}

extension Firma
{
    /// De qué AleStore es, si es el grupo compartido de una o el de su llavero, con el equipo que sea delante o detrás. Hay dos: la de siempre y la de pruebas.
    static func esDeAleStore(_ x: String) -> String?
    {
        // delante, «group.» o el equipo de un llavero, también sin rellenar; detrás, nada o el equipo. «…alestore.contador» es de otra app
        let hueco = "\\$[({][^)}]*[)}]"
        return ["net.ale-king-xp.alestore", "net.ale-king-xp.beta.alestore"].first { base in
            x.range(of: "^([A-Z0-9]{10}\\.|\(hueco)\\.?)?((?i)group\\.)?((?i)\(NSRegularExpression.escapedPattern(for: base)))(\\.([A-Z0-9]{10}|\(hueco)))?\\z", options: .regularExpression) != nil
        }
    }
    
    /// Los archivos que un respaldo no pudo llevarse, por su nombre y con su porqué. Lo que se vuelve a crear solo no cuenta.
    static func lista(_ omitidos: [Respaldo.Omitido]) -> String
    {
        let faltan = omitidos.filter(\.necesario)
        return faltan.prefix(8).map { "\($0.ruta) (\($0.porque))" }.joined(separator: "; ") + (faltan.isEmpty ? "" : faltan.count > 8 ? " y \(faltan.count - 8) más." : ".")
    }
    
    static func cuenta(_ equipo: ALTTeam?) -> String
    {
        guard let equipo, equipo.type != .unknown else { return "" }
        return equipo.type == .free ? "gratuita" : "de_pago"
    }
}

extension ALTProvisioningProfile
{
    /// Con qué identificador queda una parte firmada con este perfil. Un comodín no lo dice: se queda con el suyo.
    func identificador(para suyo: String) -> String { self.bundleIdentifier.hasSuffix("*") ? suyo : self.bundleIdentifier }
}

// MARK: - Firmar

extension Firma
{
    /// Las carpetas de las partes que llevan perfil: la app ("") y sus extensiones. Las de dentro de otra app, no.
    static func partesConPerfil(de carpeta: URL) -> [String]
    {
        return [""] + Self.archivos(de: carpeta).filter { $0.hasSuffix(".appex/Info.plist") && !$0.contains(".app/") }.map { ($0 as NSString).deletingLastPathComponent }
    }
    
    /// El identificador de cada parte antes de tocarla.
    static func identificadores(de carpeta: URL) -> [String: String]
    {
        return Self.partesConPerfil(de: carpeta).reduce(into: [:]) { sale, ruta in
            let info = Self.leer(carpeta, (ruta.isEmpty ? "" : ruta + "/") + "Info.plist")
            sale[ruta] = info.flatMap(Valor.diccionario(plist:))?["CFBundleIdentifier"]?.comoTexto
        }
    }
    
    /// Junta lo que se fue averiguando de la app y prepara la firma. `ids`: los identificadores que traía cada parte.
    static func encargo(_ carpeta: URL, ids: [String: String], context: InstallAppOperationContext, certificado: ALTCertificate, perfiles: [ALTProvisioningProfile]) throws -> Encargo
    {
        var e = Encargo(carpeta: carpeta, original: context.appOriginal, p12: try certificado.exportP12(), perfiles: [:], pedidos: [:])
        let leidos = try perfiles.map { x -> Perfil in
            guard let q = Perfil(x.data) else { throw NoSePudo(codigo: "PROFILE-005", detalle: "Es «\(x.name)».") }
            return q
        }
        let suyo = certificado.data.flatMap(Certificado.init(der:))
        try suyo?.exigirQueFirme()
        let unoParaTodo = context.useMainProfile || context.overrideProvisioningProfile != nil
        let app = ALTApplication(fileURL: carpeta)?.bundleIdentifier ?? ""
        // firme el motor que firme: con el anterior no se aplican, y así se ve lo que se perdería
        if !context.firmaElRespaldo { context.cargarDecisiones(app: app) }
        
        for ruta in Self.partesConPerfil(de: carpeta)
        {
            let suya = ruta.isEmpty ? carpeta : carpeta.appendingPathComponent(ruta)
            guard let nueva = ALTApplication(fileURL: suya) else { throw NoSePudo(codigo: "IPA-001", detalle: ruta) }
            let id = nueva.bundleIdentifier
            if !ruta.isEmpty, !Self.esDe(id, app: app) { throw NoSePudo(codigo: "IPA-002", detalle: "La app es \(app) y la extensión, \(id).") }
            // el exacto antes que un comodín. Nunca el de otra parte, salvo que la persona haya elegido uno solo para todo
            let perfil = leidos.filter { Self.cubre($0.idApp, id) }.min { !$0.idApp.hasSuffix("*") && $1.idApp.hasSuffix("*") } ?? (unoParaTodo ? leidos.first { !$0.idApp.hasSuffix("*") } : nil)
            guard let perfil else { throw NoSePudo(codigo: "PROFILE-001", detalle: "Ningún perfil sirve para \(id).") }
            guard !perfil.vencido() else { throw NoSePudo(codigo: "PROFILE-003", detalle: "Es «\(perfil.nombre)».") }
            if let suyo, !perfil.certificados.contains(suyo.der)
            {
                throw NoSePudo(codigo: "PROFILE-002", detalle: "Es «\(perfil.nombre)», y se iba a firmar con «\(certificado.name)».")
            }
            e.perfiles[ruta] = perfil
            let declara = Valor.diccionario(nueva.entitlements)
            if declara.isEmpty { e.sinDeclarar.insert(ruta) }
            e.pedidos[ruta] = context.pedido(id: ids[ruta] ?? id, declara: declara, instalado: nil)
            if !ruta.isEmpty, !Self.cubre(perfil.idApp, id) { e.conPerfilDeLaApp = true }
        }
        
        e.faltas = context.registroDeFirma.faltas
        e.nombres = context.registroDeFirma.nombres
        e.origen = context.registroDeFirma.origen
        if context.esAleStoreDeVerdad, !context.firmaElRespaldo { e.imprescindible = Bundle.baseAltStoreAppGroupID }
        // el motor anterior no pasa por `pedido`: copia el llavero que la app declare
        if !context.esAleStoreDeVerdad, !context.firmaElRespaldo { e.ajeno = { context.esDeOtraAleStore($0) } }
        e.quitadas = context.registroDeFirma.quitadas
        e.libres = Set(context.customInfoPlistByBundleID.values.flatMap(\.keys)).union(["CFBundleIcons", "CFBundleIcons~original", "CFBundleIcons~ipad~original"])
        e.propios = ["ALTCertificate.p12", "ALTCertificate.der", "AltIcon@1x.png", "AltIcon@2x.png", "AltIcon@3x.png"]
        // el ayudante entra con el nombre y el icono de la app a la que sustituye
        if context.firmaElRespaldo
        {
            e.libres.insert("CFBundleDisplayName")
            e.propios.insert("AppIcon.png")
        }
        return e
    }
    
    /// Apunta los grupos que nombra el código de una app como si la persona los hubiera escrito, y si la app es suya. Al volver a firmarla se
    /// registran en la cuenta y entran en su firma.
    static func apuntarGrupos(de x: Informe, originales: Bool) throws
    {
        var d = Self.decisiones(app: x.app.identificadorFirmado) ?? Decisiones()
        d.gruposOriginales = d.gruposOriginales || originales
        for (ruta, grupos) in x.gruposEscritos
        {
            let deLaParte = x.comparacion?.partes.first { $0.tipo == "extension" && $0.ruta.hasPrefix(ruta + "/") }?.antes?.identificador
            guard let id = ruta.isEmpty ? x.app.identificador : deLaParte else { continue }
            var suyo = d.partes[id] ?? AMano(de: [:], a: [:])
            suyo.anadir(grupos.sorted(), a: Self.grupos)
            d.partes[id] = suyo
        }
        try Self.guardar(d, app: x.app.identificadorFirmado)
    }
    
    /// La persona ya no quiere el nombre original de los grupos.
    static func olvidarOriginales(app: String)
    {
        guard var d = Self.decisiones(app: app), d.gruposOriginales else { return }
        d.gruposOriginales = false
        try? Self.guardar(d, app: app)
    }
    
    /// El informe de una app recién firmada. Todavía no se sabe qué dirá el iPhone.
    static func informe(_ e: Encargo, _ r: Resultado, ids: [String: String], context: InstallAppOperationContext, equipo: ALTTeam) -> Informe
    {
        let app = Self.leer(e.carpeta, "Info.plist").flatMap(Valor.diccionario(plist:)) ?? [:]
        let texto = { (k: String) in app[k]?.comoTexto ?? "" }
        
        var x = Informe(version: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "", cuando: Date(), operacion: context.queSeHace,
                        cuenta: Self.cuenta(equipo), equipo: equipo.identifier,
                        app: .init(nombre: context.targetAppBundle?.name ?? texto("CFBundleName"), version: texto("CFBundleShortVersionString"),
                                   identificador: ids[""] ?? context.bundleIdentifier, identificadorFirmado: texto("CFBundleIdentifier"),
                                   firmada: r.comparacion?.partes.first { $0.tipo == "app" }?.antes?.firmado ?? !(e.pedidos[""] ?? [:]).isEmpty),
                        capacidades: r.filas, partes: r.partes, comparacion: r.comparacion, archivos: r.archivos, bien: r.bien)
        
        x.hallazgos = context.registroDeFirma.hallazgos + r.hallazgos
        if equipo.type == .free { x.hallazgos.append(Hallazgo("PROFILE-007")) }
        for p in r.partes where p.tipo == "app_anidada" { x.hallazgos.append(Hallazgo("IPA-005", parte: p.paquete)) }
        x.expira = Self.vence(e.perfiles.values.map(\.expira), certificado: Self.programa(de: e.carpeta)?.certificado?.vence)
        x.grupos = Self.caminos(e, r, context.registroDeFirma)
        
        if !context.firmaElRespaldo
        {
            // un grupo escrito en el código que esa parte no declara: es lo que hay detrás de «App Group missing» en una app que llega sin firma, y de un widget
            // vacío. En una app que ya declara alguno solo cuenta el que declara otra de sus partes: las bibliotecas de terceros traen nombres suyos
            let declarados = Set(e.pedidos.values.flatMap { $0[Self.grupos]?.textos ?? [] })
            for ruta in e.perfiles.keys.sorted() where (e.pedidos[ruta]?[Self.grupos]?.textos ?? []).isEmpty
            {
                let suyas = r.partes.filter { ruta.isEmpty ? !$0.ruta.contains(".appex/") : $0.ruta.hasPrefix(ruta + "/") }
                let escritos = Set(suyas.compactMap { Self.leer(e.carpeta, $0.ruta) }.flatMap(Programa.gruposEscritos(en:))).filter { declarados.isEmpty || declarados.contains($0) }.sorted()
                if escritos.isEmpty { continue }
                x.gruposEscritos[ruta] = escritos
                x.hallazgos.append(Hallazgo("GROUP-009", parte: ruta, clave: Self.grupos, detalle: escritos.joined(separator: ", ")))
            }
        }
        x.clasificacion = Self.clasificar(x.hallazgos)
        return x
    }
    
    /// Por dónde pasó cada grupo que pide cada parte: la cuenta, el identificador, el perfil, la firma y el Info.plist. El primer «no» es donde se perdió. Con un
    /// perfil puesto a mano no se le pregunta nada a Apple, y lo de la cuenta no se sabe.
    static func caminos(_ e: Encargo, _ r: Resultado, _ registro: Registro) -> [Informe.RutaDeGrupo]?
    {
        let filas = e.perfiles.keys.sorted().flatMap { ruta -> [Informe.RutaDeGrupo] in
            let parte = r.partes.first { $0.paquete == ruta && ["app", "extension"].contains($0.tipo) }
            let anotados = Self.leer(e.carpeta, (ruta.isEmpty ? "" : ruta + "/") + "Info.plist").flatMap(Valor.diccionario(plist:))?[Self.claveDeGrupos]?.textos ?? []
            let fila = r.filas.first { $0.parte == ruta && $0.clave == Self.grupos }
            return (e.pedidos[ruta]?[Self.grupos]?.textos ?? []).map { g in
                let nombre = fila?.renombres?.first { $0.pedido == g }?.autorizado ?? registro.nombres[g] ?? g
                let (enLaFirma, codigos) = (parte?.permisos?[Self.grupos]?.textos?.contains(nombre) ?? false, r.hallazgos.filter { $0.parte == ruta && $0.clave == Self.grupos && $0.detalle.contains(g) })
                return Informe.RutaDeGrupo(parte: ruta, pedido: g, nombre: nombre == g ? nil : nombre, enLaCuenta: registro.cuenta.map { $0.contains(nombre) },
                                           asignado: parte?.identificador.flatMap(registro.asignados)?.contains(nombre), enElPerfil: e.perfiles[ruta]?.permisos[Self.grupos]?.textos?.contains(nombre) ?? false,
                                           enLaFirma: enLaFirma, enElInfo: anotados.contains(nombre), codigo: codigos.first { Self.clase(de: $0.codigo, parte: "", clave: $0.clave) != nil }?.codigo ?? codigos.first?.codigo)
            }
        }
        return filas.isEmpty ? nil : filas
    }
}
