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
    
    /// Las extensiones de una app se renuevan a la vez y anotan en el mismo informe.
    fileprivate static let candadoDeInformes = NSLock()
    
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
    
    /// La app tal como se descargó, si se guardó.
    var appOriginal: URL?
    {
        guard !self.firmaElRespaldo, let huella = self.appBundleFingerprint else { return nil }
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
    
    /// Al renovar, cómo terminan los identificadores de las extensiones que siguen instaladas. La copia guardada de la app es la de antes de quitarle
    /// extensiones, y pedir un identificador para una que ya no está gasta uno de los diez de una cuenta gratuita.
    func extensionesInstaladas() async -> Set<String>?
    {
        guard self.soloRenueva, let partes = await self.instalada()?.partes else { return nil }
        return Set(partes.dropFirst().map { $0.dropFirst(partes[0].count).lowercased() })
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
        let sitio = self.carpeta(de: app).appendingPathComponent("Entitlements")
        let partes = ((try? FileManager.default.contentsOfDirectory(at: sitio, includingPropertiesForKeys: nil)) ?? []).filter { $0.pathExtension == "plist" }
        return Set(partes.flatMap { (try? Data(contentsOf: $0)).flatMap(Firma.Valor.diccionario(plist:))?[Firma.grupos]?.textos ?? [] }).sorted()
    }
    
    /// Lo que la persona decidió otra vez que firmó esta app. Lo que haya decidido ahora manda.
    func cargarDecisiones(app: String) { if self.decisiones == nil { self.decisiones = Firma.decisiones(app: app) } }
    /// Si en esta firma nadie las miró (el motor anterior no lo hace), se queda guardado lo que había.
    func guardarDecisiones(app: String) throws { if let x = self.decisiones { try Firma.guardar(x, app: app) } }
    
    /// Cierra el informe con lo que pasó al instalar, y avisa si hay algo que la persona deba saber.
    func cerrarInforme(error: Error?)
    {
        guard var x = self.informeDeFirma else { return }
        if let error { x.anotar(rechazo: "\(error)") } else { x.instalada = true }
        self.informeDeFirma = x
        try? Firma.informes.guardar(x)
        if error == nil, [.advertencias, .bloqueado].contains(x.resumen) { Firma.avisar(x.id) }
    }
    
    /// El perfil que la persona puso a mano no pasa por el portal. Antes de renovar con él, lo mismo que con los de Apple: que sirva para lo instalado.
    func revisarRenovacion(conElPuesto perfil: ALTProvisioningProfile) async throws
    {
        guard self.soloRenueva, let partes = await self.instalada()?.partes else { return }
        guard perfil.expirationDate > Date() else { throw Firma.NoSePudo(codigo: "PROFILE-003", detalle: "Es el que se eligió para esta app: «\(perfil.name)».") }
        for parte in partes
        {
            guard let instalado = self.permisosInstalados(app: partes[0], parte: parte) else { continue }
            try self.revisarRenovacion(app: partes[0], parte: parte, instalado: instalado, trae: Firma.Valor.diccionario(perfil.entitlements))
        }
    }
    
    /// Al renovar solo cambia el perfil. Si el nuevo no autoriza algo que la app instalada ya lleva, dejaría de abrir cuando venza el viejo: antes
    /// que dar por buena esa renovación, se detiene y se dice. El perfil viejo sigue puesto, así que hay tiempo de volver a firmarla.
    /// Solo se mira en las apps con informe, porque de las demás no se sabe con certeza qué llevan, y en AleStore, que se lee a sí misma.
    func revisarRenovacion(app: String, parte: String, instalado: [String: Firma.Valor], trae: [String: Firma.Valor]) throws
    {
        let sobran = instalado.filter { !Firma.autoriza($0.value, da: trae[$0.key]) }.keys.sorted()
        let esDeOtra = sobran.contains("application-identifier"), codigos = ["PROFILE-001", "PROFILE-008"]
        let detalle = esDeOtra ? "La parte es \(parte) y el perfil es de \(trae["application-identifier"]?.comoTexto ?? "otra")."
            : "No autoriza \(sobran.map { Firma.Contrato.capacidad(de: $0)?.nombre ?? $0 }.joined(separator: ", "))."
        let falla = Firma.NoSePudo(codigo: codigos[esDeOtra ? 0 : 1], detalle: detalle)
        let hayInforme = Firma.candadoDeInformes.withLock { () -> Bool in
            guard var x = Firma.informes.uno(app) else { return false }
            // lo que dijo la renovación anterior de esta parte ya no cuenta: vale lo que pase ahora
            let ahora = x.hallazgos.filter { !codigos.contains($0.codigo) || $0.parte != parte } + (sobran.isEmpty ? [] : [Firma.Hallazgo(falla.codigo, parte: parte, detalle: detalle)])
            if ahora != x.hallazgos
            {
                x.hallazgos = ahora
                try? Firma.informes.guardar(x)
            }
            return true
        }
        if hayInforme || app.isAltStoreAppID, !sobran.isEmpty { throw falla }
    }
    
    /// El ayudante deja el respaldo en la carpeta del grupo de AleStore. Firmado con otra cuenta, o con un perfil puesto a mano que no trae ese grupo, lo
    /// deja donde ella no lo ve: al desactivar, la app se quitaba y sus datos se perdían.
    func comprobarAyudante(_ perfiles: [ALTProvisioningProfile]) throws
    {
        let trae = perfiles.flatMap { $0.entitlements[.appGroups] as? [String] ?? [] }
        if let suyo = Bundle.main.altstoreAppGroup, trae.contains(suyo) { return }
        throw Firma.NoSePudo(codigo: "GROUP-010", detalle: "AleStore guarda los respaldos en «\(Bundle.main.altstoreAppGroup ?? "ninguno")», y el perfil trae \(trae.isEmpty ? "ninguno" : trae.joined(separator: ", ")).")
    }
    
    /// Lo que un respaldo recién restaurado traía de grupos que la app no lleva en su firma. Queda dicho en su informe.
    func sinRestaurar(en respaldo: URL) -> [String]
    {
        let grupos = (self.resignedAppBundle?.allAppBundles ?? []).flatMap { $0.entitlements[.appGroups] as? [String] ?? [] }
        let carpetas = (try? FileManager.default.contentsOfDirectory(atPath: respaldo.path)) ?? []
        let quedan = GruposDeRespaldo.sinDueno(grupos, carpetas).filter { !((try? FileManager.default.contentsOfDirectory(atPath: respaldo.appendingPathComponent($0).path)) ?? []).isEmpty }
        if !quedan.isEmpty, let id = self.resignedAppBundle?.bundleIdentifier, var x = Firma.informes.uno(id)
        {
            x.hallazgos.append(Firma.Hallazgo("GROUP-010", clave: Firma.grupos, detalle: "La app quedó sin \(quedan.joined(separator: ", ")). Lo que compartía ahí sigue en su respaldo."))
            try? Firma.informes.guardar(x)
            Firma.avisar(id)
        }
        return quedan
    }
    
    /// Los permisos que hay que pedirle a Apple para una parte y poner en su firma.
    func pedido(id original: String, declara: [String: Firma.Valor], instalado: [String: Firma.Valor]?) -> [String: Firma.Valor]
    {
        // al renovar no se firma: el perfil nuevo tiene que autorizar exactamente lo que la app ya lleva
        if self.soloRenueva, let instalado { return instalado }
        
        var pide = self.decisiones?.partes[original]?.aplicar(a: declara) ?? declara
        // el respaldo lee los datos compartidos de la app: necesita sus mismos grupos
        if self.firmaElRespaldo, let grupos = self.additionalEntitlements[.appGroups] as? [String] { pide[Firma.grupos] = .textos(grupos) }
        // sin su grupo AleStore no abre, y un paquete suyo sin firma no declara ninguno
        else if self.targetAppBundle?.isAltStoreApp == true, case let suyos = pide[Firma.grupos]?.textos ?? [], !suyos.contains(where: { $0.hasPrefix(Bundle.baseAltStoreAppGroupID) })
        {
            pide[Firma.grupos] = .textos(suyos + [Bundle.baseAltStoreAppGroupID])
        }
        return pide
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
        let leidos = perfiles.compactMap { Perfil($0.data) }
        let unoParaTodo = context.useMainProfile || context.overrideProvisioningProfile != nil
        
        for ruta in Self.partesConPerfil(de: carpeta)
        {
            let suya = ruta.isEmpty ? carpeta : carpeta.appendingPathComponent(ruta)
            guard let nueva = ALTApplication(fileURL: suya) else { throw NoSePudo(codigo: "IPA-001", detalle: ruta) }
            let id = nueva.bundleIdentifier
            // el exacto antes que un comodín. Nunca el de otra parte, salvo que la persona haya elegido uno solo para todo
            let perfil = leidos.filter { Self.cubre($0.idApp, id) }.min { !$0.idApp.hasSuffix("*") && $1.idApp.hasSuffix("*") } ?? (unoParaTodo ? leidos.first { !$0.idApp.hasSuffix("*") } : nil)
            guard let perfil else { throw NoSePudo(codigo: "PROFILE-001", detalle: "Ningún perfil sirve para \(id).") }
            e.perfiles[ruta] = perfil
            let declara = Valor.diccionario(nueva.entitlements)
            if declara.isEmpty { e.sinDeclarar.insert(ruta) }
            e.pedidos[ruta] = context.pedido(id: ids[ruta] ?? id, declara: declara, instalado: nil)
            if !ruta.isEmpty, !Self.cubre(perfil.idApp, id) { e.conPerfilDeLaApp = true }
        }
        
        e.faltas = context.registroDeFirma.faltas
        e.nombres = context.registroDeFirma.nombres
        if context.targetAppBundle?.isAltStoreApp == true, !context.firmaElRespaldo { e.imprescindible = Bundle.baseAltStoreAppGroupID }
        e.quitadas = context.registroDeFirma.quitadas
        e.libres = Set(context.customInfoPlistByBundleID.values.flatMap(\.keys)).union(["CFBundleIcons", "CFBundleIcons~original", "CFBundleIcons~ipad~original"])
        e.propios = ["ALTCertificate.p12", "ALTCertificate.der", "AltIcon@1x.png", "AltIcon@2x.png", "AltIcon@3x.png"]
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
            suyo.pone[Self.grupos] = .textos(Set((suyo.pone[Self.grupos]?.textos ?? []) + grupos).sorted())
            d.partes[id] = suyo
        }
        try Self.guardar(d, app: x.app.identificadorFirmado)
    }
    
    /// Lo poco que se puede contar cuando ni siquiera se pudo preparar la firma y la hizo el motor anterior.
    static func informeSinRevision(_ carpeta: URL, ids: [String: String], context: InstallAppOperationContext, equipo: ALTTeam) -> Informe
    {
        let app = Self.leer(carpeta, "Info.plist").flatMap(Valor.diccionario(plist:)) ?? [:]
        let texto = { (k: String) in app[k]?.comoTexto ?? "" }
        var x = Informe(version: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "", cuando: Date(),
                        operacion: context.pipelineSteps.contains { $0.step == .downloadApp } ? "instalar" : "firmar",
                        cuenta: equipo.type == .free ? "gratuita" : equipo.type == .unknown ? "" : "de_pago", equipo: equipo.identifier,
                        app: .init(nombre: context.targetAppBundle?.name ?? texto("CFBundleName"), version: texto("CFBundleShortVersionString"),
                                   identificador: ids[""] ?? context.bundleIdentifier, identificadorFirmado: texto("CFBundleIdentifier"), firmada: false))
        x.firmoCon = "anterior"
        x.hallazgos = context.registroDeFirma.hallazgos
        // sin revisar no se puede decir que salió bien
        if !x.hallazgos.contains(where: { $0.codigo == "VERIFY-007" }) { x.hallazgos.append(Hallazgo("VERIFY-007")) }
        return x
    }
    
    /// El informe de una app recién firmada. Todavía no se sabe qué dirá el iPhone.
    static func informe(_ e: Encargo, _ r: Resultado, ids: [String: String], context: InstallAppOperationContext, equipo: ALTTeam) -> Informe
    {
        let app = Self.leer(e.carpeta, "Info.plist").flatMap(Valor.diccionario(plist:)) ?? [:]
        let texto = { (k: String) in app[k]?.comoTexto ?? "" }
        let gratuita = equipo.type == .free
        
        var x = Informe(version: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "", cuando: Date(),
                        operacion: context.pipelineSteps.contains { $0.step == .downloadApp } ? "instalar" : "firmar",
                        cuenta: gratuita ? "gratuita" : equipo.type == .unknown ? "" : "de_pago", equipo: equipo.identifier,
                        app: .init(nombre: context.targetAppBundle?.name ?? texto("CFBundleName"), version: texto("CFBundleShortVersionString"),
                                   identificador: ids[""] ?? context.bundleIdentifier, identificadorFirmado: texto("CFBundleIdentifier"),
                                   firmada: r.comparacion?.partes.first { $0.tipo == "app" }?.antes?.firmado ?? !(e.pedidos[""] ?? [:]).isEmpty),
                        capacidades: r.filas, partes: r.partes, comparacion: r.comparacion, archivos: r.archivos, bien: r.bien)
        
        x.hallazgos = context.registroDeFirma.hallazgos + r.hallazgos
        if gratuita { x.hallazgos.append(Hallazgo("PROFILE-007")) }
        for p in r.partes where p.tipo == "app_anidada" { x.hallazgos.append(Hallazgo("IPA-005", parte: p.paquete)) }
        
        // un grupo escrito en el código que nadie declara: es lo que hay detrás de «App Group missing» en una app que llega sin firma
        if e.pedidos.values.allSatisfy({ $0[Self.grupos] == nil }), !context.firmaElRespaldo
        {
            for ruta in e.perfiles.keys
            {
                let suyas = r.partes.filter { ruta.isEmpty ? !$0.ruta.contains(".appex/") : $0.ruta.hasPrefix(ruta + "/") }
                let escritos = Set(suyas.compactMap { Self.leer(e.carpeta, $0.ruta) }.flatMap(Programa.gruposEscritos(en:))).sorted()
                if !escritos.isEmpty { x.gruposEscritos[ruta] = escritos }
            }
            for (ruta, escritos) in x.gruposEscritos.sorted(by: { $0.key < $1.key }) { x.hallazgos.append(Hallazgo("GROUP-009", parte: ruta, clave: Self.grupos, detalle: escritos.joined(separator: ", "))) }
        }
        return x
    }
}
