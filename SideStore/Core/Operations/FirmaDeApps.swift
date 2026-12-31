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
    
    /// Los permisos con que está firmada una parte de la app instalada, si se sabe. Los dos identificadores son los ya firmados.
    func permisosInstalados(app: String, parte: String) -> [String: Firma.Valor]?
    {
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
        if error == nil, [.avisos, .falla].contains(x.estado) { Firma.avisar(x.id) }
    }
    
    /// Al renovar solo cambia el perfil. Si el nuevo no autoriza algo que la app instalada ya lleva, dejaría de abrir cuando venza el viejo: antes
    /// que dar por buena esa renovación, se detiene y se dice. El perfil viejo sigue puesto, así que hay tiempo de volver a firmarla.
    /// Solo se mira en las apps con informe: de las demás no se sabe con certeza qué llevan.
    func revisarRenovacion(app: String, parte: String, instalado: [String: Firma.Valor], trae: [String: Firma.Valor]) throws
    {
        let sobran = instalado.filter { !Firma.autoriza($0.value, da: trae[$0.key]) }.keys.sorted()
        let detalle = "No autoriza \(sobran.map { Firma.Contrato.capacidad(de: $0)?.nombre ?? $0 }.joined(separator: ", "))."
        let hayInforme = Firma.candadoDeInformes.withLock { () -> Bool in
            guard var x = Firma.informes.uno(app) else { return false }
            // lo que dijo la renovación anterior de esta parte ya no cuenta: vale lo que pase ahora
            let ahora = x.hallazgos.filter { $0.codigo != "PROFILE-008" || $0.parte != parte } + (sobran.isEmpty ? [] : [Firma.Hallazgo("PROFILE-008", parte: parte, detalle: detalle)])
            if ahora != x.hallazgos
            {
                x.hallazgos = ahora
                try? Firma.informes.guardar(x)
            }
            return true
        }
        if hayInforme, !sobran.isEmpty { throw Firma.NoSePudo(codigo: "PROFILE-008", detalle: detalle) }
    }
    
    /// Los permisos que hay que pedirle a Apple para una parte y poner en su firma.
    func pedido(id original: String, declara: [String: Firma.Valor], instalado: [String: Firma.Valor]?) -> [String: Firma.Valor]
    {
        // al renovar no se firma: el perfil nuevo tiene que autorizar exactamente lo que la app ya lleva
        if self.soloRenueva, let instalado { return instalado }
        
        var pide = self.decisiones?.partes[original]?.aplicar(a: declara) ?? declara
        // el respaldo lee los datos compartidos de la app: necesita sus mismos grupos
        if self.firmaElRespaldo, let grupos = self.additionalEntitlements[.appGroups] as? [String] { pide[Firma.grupos] = .textos(grupos) }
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
        if context.targetAppBundle?.isAltStoreApp == true, !context.firmaElRespaldo
        {
            let suyo = Bundle.baseAltStoreAppGroupID
            e.imprescindible = suyo
            // un paquete suyo sin firma no declara nada, y sin este grupo no abre
            let pide = e.pedidos[""]?[Self.grupos]?.textos ?? []
            if !pide.contains(where: { $0.hasPrefix(suyo) }) { e.pedidos["", default: [:]][Self.grupos] = .textos(pide + [suyo]) }
        }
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
