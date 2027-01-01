//
//  AleStoreDeVerdad.swift
//  AleStore
//

import Foundation
import SideSign

// Quién es AleStore y qué llaves entran en cada app. El identificador de un paquete lo escribe quien lo arma: con llamarse igual no basta para recibir la
// carpeta de AleStore, ocupar su lugar o llevarse la llave con que se firma todo.

/// De dónde salió el paquete de AleStore que se está instalando.
enum OrigenDeAleStore: Sendable
{
    /// Es la copia que ella guarda de sí misma.
    case suCopia
    /// Se publicó en su sitio, y su huella es la que dice su ficha.
    case publicada
    /// Llegó de otra parte, y la persona dijo que sí después de ver su huella.
    case confirmada
}

extension UserDefaults
{
    /// Las AleStore que se instalaron para otra cuenta desde esta, por su identificador firmado. Se vuelven a firmar sin preguntar.
    fileprivate(set) var aleStoresDeVerdad: Set<String>
    {
        get { Set(self.stringArray(forKey: "aleStoresDeVerdad") ?? []) }
        set { self.set(newValue.sorted(), forKey: "aleStoresDeVerdad") }
    }
    
    /// Las apps instaladas que firmó una AleStore que ya no les mete la llave. De las demás no se sabe, y las de la 0.1.7 y antes la llevan todas.
    fileprivate(set) var firmadasSinLlave: Set<String>
    {
        get { Set(self.stringArray(forKey: "firmadasSinLlave") ?? []) }
        set { self.set(newValue.sorted(), forKey: "firmadasSinLlave") }
    }
}

extension Firma
{
    /// La app ya está en el iPhone, firmada sin llave dentro.
    static func apuntar(sinLlave id: String) { UserDefaults.standard.firmadasSinLlave.insert(id) }
    
    /// De estas apps instaladas, las que todavía pueden llevar dentro la llave de la cuenta. Renovar no la quita: hay que volver a firmarlas. AleStore va la
    /// última, porque iOS la cierra al cambiarla por la nueva.
    static func conLlaveDeAntes(_ instaladas: [String]) -> [String]
    {
        let limpias = UserDefaults.standard.firmadasSinLlave
        let yo = instaladas.filter { $0 == Bundle.Info.activeBundleIdentifier && Self.aleStoreTieneLaLlaveALaVista }
        return instaladas.filter { !limpias.contains($0) && !$0.isAltStoreAppID }.sorted() + yo
    }
    
    /// A AleStore se la ponía también quien la instaló con la 0.1.7. De ella no hay que suponerlo: se mira lo que está corriendo.
    static var aleStoreTieneLaLlaveALaVista: Bool
    {
        guard let p12 = try? Data(contentsOf: Bundle.Info.activeBundleURL.appendingPathComponent("ALTCertificate.p12")) else { return false }
        return !P12.resiste(p12)
    }
}

extension InstallAppOperationContext
{
    /// Lo que se firma es AleStore, y no algo que se llama como ella. Solo ella recibe su carpeta y puede ocupar su lugar.
    var esAleStoreDeVerdad: Bool
    {
        guard !self.firmaElRespaldo, self.targetAppBundle?.isAltStoreApp == true else { return false }
        if self.pipelineSteps.contains(where: { $0.step == .downloadApp }) { return self.origenDeAleStore != nil }
        return self.laInstaladaEsAleStore
    }
    
    private var laInstaladaEsAleStore: Bool
    {
        guard let id = self.installedApp?.resignedBundleIdentifier, !id.isEmpty else { return false }
        return id == Bundle.Info.activeBundleIdentifier || UserDefaults.standard.aleStoresDeVerdad.contains(id)
    }
    
    /// Con qué identificador va a quedar en el iPhone.
    private var identificadorFinal: String
    {
        let suyo = self.targetBundleIdentifier
        return (self.useMainProfile ? self.provisioningProfiles?.values.first : self.provisioningProfiles?[suyo])?.identificador(para: suyo) ?? suyo
    }
    
    /// Va a quedar donde está la AleStore que corre: con su llavero y sus carpetas. Para Apple las mayúsculas dan igual.
    var ocupaElLugarDeAleStore: Bool { self.identificadorFinal.lowercased() == Bundle.Info.activeBundleIdentifier.lowercased() }
    
    /// Recién bajado el paquete, antes de guardarlo y de pedirle nada a Apple. Si trae una llave se quita aquí, para que tampoco quede en la copia guardada. Y
    /// si dice ser AleStore y no viene de donde se publica, se pregunta: iOS la trataría como una actualización. Son dos, la de siempre y la de pruebas: la que
    /// no está corriendo también tiene dentro una cuenta.
    func revisarLoDescargado() async throws
    {
        // ya está abierto, y mientras se firma hay varias copias de la app a la vez en el disco
        defer { if let x = self.ipaURL, x.path.hasPrefix(self.temporaryDirectory.path + "/") { try? FileManager.default.removeItem(at: x) } }
        guard let app = self.targetAppBundle else { return }
        try self.quitarLlaves(de: app.fileURL)
        guard app.isAltStoreApp || Firma.esDeAleStore(app.bundleIdentifier) != nil else { return }
        
        // la otra, al volver a firmarla, sale de la copia que se guardó cuando se dijo que sí
        if self.ipaURL == nil, self.appVersion == nil, self.laInstaladaEsAleStore || !app.isAltStoreApp
        {
            self.origenDeAleStore = .suCopia
            return
        }
        let huella = self.ipaURL.flatMap { Firma.sha256($0.path)?.hex }
        let publicada = await self.$appVersion.perform { x -> Bool in
            guard let x, let huella else { return false }
            return x.downloadURL.absoluteString.hasPrefix(AppConstants.Sources.aleStoreOwnDownloadsPrefix) && x.sha256?.lowercased() == huella
        }
        if publicada
        {
            self.origenDeAleStore = .publicada
            return
        }
        guard await self.handler.preflightChecksHandler.confirmarAleStore(version: app.version, huella: huella, otra: !app.isAltStoreApp) else { throw OperationError.cancelled }
        self.origenDeAleStore = .confirmada
    }
    
    /// Quita la llave que lleve dentro un paquete y lo deja dicho en su informe. De la propia AleStore no hay nada que decir: la puso ella.
    func quitarLlaves(de carpeta: URL) throws
    {
        let habia = try Firma.quitarLlaves(de: carpeta)
        guard !habia.isEmpty, !self.esAleStoreDeVerdad else { return }
        for x in habia { self.registroDeFirma.anotar(Firma.Hallazgo("CERT-004", parte: (x as NSString).deletingLastPathComponent, detalle: x)) }
    }
    
    /// Apunta que esta AleStore la puso esta misma app, para otra cuenta.
    func apuntarAleStore() { if !self.ocupaElLugarDeAleStore { UserDefaults.standard.aleStoresDeVerdad.insert(self.identificadorFinal) } }
    
    /// Lo que se preparó en la carpeta temporal es una copia entera de la app. No se queda ahí, termine como termine la operación.
    func vaciarTemporal() { try? FileManager.default.removeItem(at: self.temporaryDirectory) }
}

extension CacheAppOperation
{
    /// Al arrancar, AleStore guarda como paquete suyo el que está corriendo, con los identificadores que tenía antes de firmarse. `ids`: por el firmado, el
    /// original. Sin la llave que le pusiera la computadora o una versión de antes: esta carpeta la comparte con su widget y con el ayudante de respaldos.
    static func guardarAleStore(_ yo: URL, ids: [String: String]) throws -> String
    {
        let copia = FileManager.default.uniqueTemporaryURL()
        defer { try? FileManager.default.removeItem(at: copia) }
        try FileManager.default.copyItem(at: yo, to: copia)
        _ = try Firma.quitarLlaves(de: copia)
        guard let app = ALTApplication(fileURL: copia) else { throw OperationError.invalidApp(reason: "AleStore no pudo leerse a sí misma.") }
        for x in [app] + app.appExtensions
        {
            guard let suyo = ids[x.bundleIdentifier] else { throw OperationError.invalidApp(reason: "AleStore no conoce una parte suya: \(x.bundleIdentifier).") }
            try x.updateInfoPlist(with: [kCFBundleIdentifierKey as String: suyo])
        }
        return try Self.cachePayload(for: copia).signature
    }
    
    /// Quita la llave que lleven dentro las copias guardadas por las versiones de antes. Su carpeta se llama como la huella de lo que guarda, así que la limpia
    /// es otra. Devuelve las carpetas viejas: se borran cuando ya está guardada la huella nueva, para no dejar ninguna app sin su paquete.
    static func quitarLlaves(deLasCopiasDe apps: [InstalledApp]) -> [URL]
    {
        return Dictionary(grouping: apps.filter { $0.appBundleFingerprint != nil }, by: { $0.appBundleFingerprint! }).compactMap { huella, suyas in
            let vieja = InstalledApp.payloadURL(forSignature: huella)
            guard FileManager.default.fileExists(atPath: vieja.path), !Firma.llaves(en: vieja).isEmpty else { return nil }
            let copia = FileManager.default.uniqueTemporaryURL()
            defer { try? FileManager.default.removeItem(at: copia) }
            do
            {
                try FileManager.default.copyItem(at: vieja, to: copia)
                _ = try Firma.quitarLlaves(de: copia)
                let nueva = try Self.cachePayload(for: copia).signature
                guard nueva != huella else { return nil }
                for x in suyas { x.appBundleFingerprint = nueva }
                return vieja.deletingLastPathComponent()
            }
            catch
            {
                // al volver a firmarla se le quita igual (EmbedSigningCertOperation)
                SideStore.debugLog("[CacheAppOperation] La copia guardada \(huella) sigue con su llave: \(error)")
                return nil
            }
        }
    }
}
