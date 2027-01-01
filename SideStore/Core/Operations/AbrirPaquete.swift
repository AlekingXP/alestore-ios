//
//  AbrirPaquete.swift
//  AleStore
//

import Foundation
import SideSign

// Por aquí entra toda app: la que se descarga, la que se elige en Archivos y la que se abre solo para mirarla. Primero se mira el paquete, y solo si se puede
// abrir se escribe algo en el disco.

extension Firma
{
    /// Mira un IPA y lo abre en una carpeta vacía. Devuelve la carpeta de la app.
    static func abrir(_ ipa: URL, en carpeta: URL) throws -> URL
    {
        try Paquete.revisar(ipa)
        let app: URL
        do { app = try FileManager.default.unzipAppBundle(at: ipa, toDirectory: carpeta) } catch { throw Self.conCodigo(error, ipa) }
        try Self.revisarListas(de: app)
        return app
    }
    
    /// Quien abre el ZIP también mira lo suyo, y lo que encuentra sale con los mismos códigos.
    private static func conCodigo(_ error: Error, _ ipa: URL) -> Error
    {
        guard let x = error as? Archive.Error else { return error }
        switch x
        {
        case .unsafePath(_, let ruta): return NoSePudo(codigo: "IPA-008", detalle: "\(ruta.prefix(200).debugDescription).")
        case .missingAppBundle: return NoSePudo(codigo: "IPA-001", detalle: "No trae una sola app en Payload.")
        case .tooLarge: return NoSePudo(codigo: "IPA-009", detalle: "\(ipa.lastPathComponent) no cabe en lo que se admite.")
        case .notEnoughSpace: return NoSePudo(codigo: "SIGN-002", detalle: "")
        case .corruptArchive, .readFailed: return NoSePudo(codigo: "IPA-010", detalle: "Al abrir \(ipa.lastPathComponent), uno de sus archivos no es lo que dice ser.")
        case .fileNotFound, .writeFailed: return x
        }
    }
    
    /// El sistema abre el Info.plist de la app y el de cada paquete de dentro sin mirar nada. Uno que se infla al abrirse cerraría AleStore.
    static func revisarListas(de app: URL) throws
    {
        for x in Self.archivos(de: app) where x.nombre == "Info.plist" && Self.leer(app, x).map({ Valor.sana($0) }) == false
        {
            throw NoSePudo(codigo: "IPA-010", detalle: "\(x) no se puede abrir sin riesgo.")
        }
    }
    
    /// El nombre y el identificador de una app, sin abrir el paquete entero.
    static func quienEs(_ ipa: URL) throws -> (identificador: String, nombre: String)
    {
        let sitio = try Paquete.revisar(ipa).app + "/Info.plist"
        let lector = try Archive.Reader.open(at: ipa)
        try lector.goToFirstFile()
        repeat
        {
            guard try lector.currentFilename().hasSuffix(sitio) else { continue }
            guard let info = Valor.diccionario(plist: try lector.readCurrentFile()), let id = info["CFBundleIdentifier"]?.comoTexto, !id.isEmpty else { break }
            let nombre = [info["CFBundleDisplayName"], info["CFBundleName"]].lazy.compactMap { $0?.comoTexto }.first { !$0.isEmpty }
            return (id, nombre ?? ipa.deletingPathExtension().lastPathComponent)
        } while lector.goToNextFile()
        throw NoSePudo(codigo: "IPA-001", detalle: "Su Info.plist no se puede leer, o no dice su identificador.")
    }
}

extension InstallAppOperationContext
{
    /// Deja en `destino` la app de un archivo: un IPA, o su carpeta. `temporal`: dónde abrirlo; quien llama la borra.
    func recibir(_ archivo: URL, de app: AppProtocol, temporal: URL, en destino: URL) throws -> ALTApplication
    {
        var esCarpeta: ObjCBool = false
        guard FileManager.default.fileExists(atPath: archivo.path, isDirectory: &esCarpeta) else { throw OperationError.missingAppBundle(reason: "File does not exist at '\(archivo.lastPathComponent)'") }
        try FileManager.default.createDirectory(at: temporal, withIntermediateDirectories: true)
        
        let abierta: URL
        if esCarpeta.boolValue
        {
            try Firma.revisarListas(de: archivo)
            abierta = temporal.appendingPathComponent(archivo.lastPathComponent)
            try FileManager.default.copyItem(at: archivo, to: abierta)
        }
        else { abierta = try Firma.abrir(archivo, en: temporal) }
        
        guard ALTApplication(fileURL: abierta) != nil else { throw Firma.NoSePudo(codigo: "IPA-001", detalle: "\(abierta.lastPathComponent) no es una app.") }
        // traía un mecanismo de AltStore para bajar bibliotecas de un servidor al instalar. No se usa: lo que se instala es lo que venía en el paquete
        if let pide = Firma.leer(abierta, "AltStore.plist").flatMap(Firma.Valor.diccionario(plist:))?["ALTDependencies"], case .lista(let x) = pide, !x.isEmpty
        {
            self.registroDeFirma.anotar(Firma.Hallazgo("IPA-012", detalle: "Su AltStore.plist pide bajar \(x.count) de otro sitio al instalarla, y AleStore no lo hace: se instala lo que venía en el paquete."))
        }
        try FileManager.default.moveItem(at: abierta, to: destino, shouldReplace: true)
        guard let nueva = ALTApplication(fileURL: destino) else { throw OperationError.missingAppBundle(reason: "Could not load moved app bundle at '\(destino.lastPathComponent)'") }
        // de un enlace solo se sabía cómo se llama el archivo
        if (app as? AnyApp)?.identificadorSupuesto == true { self.adoptar(identificador: nueva.bundleIdentifier) }
        return nueva
    }
    
    /// La fuente anunció una app y el paquete es otra, o la misma con otro nombre. Qué hacer lo decide la persona, con la misma regla para todas.
    /// `yaInstalada`: el identificador que traía el paquete la última vez que se instaló desde ahí. Si ya se aceptó una vez, no se vuelve a preguntar.
    func resolverIdentificador(_ nueva: ALTApplication, yaInstalada: String?) async throws
    {
        let (fuente, paquete) = (self.bundleIdentifier, nueva.bundleIdentifier)
        guard paquete != fuente, paquete != yaInstalada else { return }
        guard let decision = await self.handler.preflightChecksHandler.resolveSourceMismatch(sourceID: fuente, packageID: paquete, appName: nueva.name) else
        {
            throw Firma.NoSePudo(codigo: "IPA-001", detalle: "La fuente dice que es «\(fuente)» y el paquete es «\(paquete)». Ábrela desde AleStore para decidir con cuál seguir.")
        }
        switch decision
        {
        case .usePackageID: self.adoptar(identificador: paquete)
        case .keepSourceID: break // al preparar la firma se le pone el de la fuente, y a sus extensiones con ella
        case .cancel: throw OperationError.cancelled
        }
    }
    
    /// Dónde se deja la app en el iPhone cuando va como carpeta. El nombre sale de su firma: si un envío se corta y el siguiente lleva otra cosa, no se mezcla
    /// con lo que quedó allí.
    var carpetaDeLlegada: String
    {
        guard let app = self.resignedAppBundle?.fileURL, let programa = Firma.leer(app, "Info.plist").flatMap(Firma.Valor.diccionario(plist:))?["CFBundleExecutable"]?.comoTexto,
              let huella = Firma.leer(app, programa).flatMap({ Firma.Programa($0, comprobar: false, resumir: false) })?.cdhash, !huella.isEmpty
        else { return self.targetBundleIdentifier }
        return "\(self.targetBundleIdentifier)-\(huella.prefix(12))"
    }
}
