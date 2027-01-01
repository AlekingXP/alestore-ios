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
    /// Mira un IPA y lo abre en una carpeta vacía. Devuelve la carpeta de la app. `nota`: lo que conviene decir de cómo venía.
    static func abrir(_ ipa: URL, en carpeta: URL, nota: (Hallazgo) -> Void = { _ in }) throws -> URL
    {
        if try Paquete.revisar(ipa).suelta { nota(Hallazgo("IPA-017", detalle: "La app venía fuera de la carpeta Payload, y así un iPhone no la instala. Al firmarla se pone en su sitio.")) }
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
    
    /// El nombre y el identificador de una app, sin abrir el paquete entero. Vale un IPA o la carpeta de la app.
    static func quienEs(_ paquete: URL) throws -> (identificador: String, nombre: String)
    {
        let suyo = try Self.esCarpeta(paquete) ? Self.leer(paquete, "Info.plist") : Self.infoPlist(deIPA: paquete)
        guard let info = suyo.flatMap(Valor.diccionario(plist:)), let id = info["CFBundleIdentifier"]?.comoTexto, !id.isEmpty else
        {
            throw NoSePudo(codigo: "IPA-001", detalle: "Su Info.plist no se puede leer, o no dice su identificador.")
        }
        let nombre = [info["CFBundleDisplayName"], info["CFBundleName"]].lazy.compactMap { $0?.comoTexto }.first { !$0.isEmpty }
        return (id, nombre ?? paquete.deletingPathExtension().lastPathComponent)
    }
    
    private static func infoPlist(deIPA ipa: URL) throws -> Data?
    {
        // la ruta entera: por el final también valdría la ficha de una app anidada que se llame igual
        let sitio = Paquete.partes(try Paquete.revisar(ipa).app + "/Info.plist")
        let lector = try Archive.Reader.open(at: ipa)
        try lector.goToFirstFile()
        repeat { if Paquete.partes(try lector.currentFilename()) == sitio { return try lector.readCurrentFile() } } while lector.goToNextFile()
        return nil
    }
    
    fileprivate static func esCarpeta(_ x: URL) -> Bool
    {
        var es: ObjCBool = false
        return FileManager.default.fileExists(atPath: x.path, isDirectory: &es) && es.boolValue
    }
}

extension InstallAppOperationContext
{
    /// Deja en `destino` la app de un archivo: un IPA, o su carpeta. `temporal`: dónde abrirlo; quien llama la borra.
    func recibir(_ archivo: URL, de app: AppProtocol, temporal: URL, en destino: URL) throws -> ALTApplication
    {
        guard FileManager.default.fileExists(atPath: archivo.path) else { throw OperationError.missingAppBundle(reason: "File does not exist at '\(archivo.lastPathComponent)'") }
        try FileManager.default.createDirectory(at: temporal, withIntermediateDirectories: true)
        
        let abierta: URL
        if Firma.esCarpeta(archivo)
        {
            try Firma.revisarListas(de: archivo)
            abierta = temporal.appendingPathComponent(archivo.lastPathComponent)
            try FileManager.default.copyItem(at: archivo, to: abierta)
        }
        else
        {
            self.ipaURL = archivo
            abierta = try Firma.abrir(archivo, en: temporal) { self.registroDeFirma.anotar($0) }
        }
        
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
}
