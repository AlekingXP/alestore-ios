//
//  ArchivoParaCompartir.swift
//  AleStore
//

import Foundation

/// Un archivo que se hace solo para la hoja de compartir. Muchas veces lleva una llave o una cuenta: vive en una carpeta de un solo uso, y se borra en cuanto
/// se cierra la hoja.
enum ArchivoParaCompartir
{
    private static let comienzo = "compartir-"
    
    /// Una carpeta de un solo uso, para lo que hace el archivo por su cuenta.
    static func carpeta(en raiz: URL = FileManager.default.temporaryDirectory) throws -> URL
    {
        let x = raiz.appendingPathComponent(Self.comienzo + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: x, withIntermediateDirectories: true)
        return x
    }
    
    static func crear(_ datos: Data, nombre: String, en raiz: URL = FileManager.default.temporaryDirectory) throws -> URL
    {
        let carpeta = try Self.carpeta(en: raiz)
        // el nombre sale a veces del que la persona le puso a su iPhone, y puede traer barras
        let limpio = String(nombre.map { "/\\:\0".contains($0) ? "-" : $0 }.suffix(120)), sitio = carpeta.appendingPathComponent(limpio.isEmpty || limpio.hasPrefix(".") ? "archivo" + limpio : limpio)
        #if canImport(Darwin)
        try datos.write(to: sitio, options: [.atomic, .completeFileProtection])
        #else
        try datos.write(to: sitio, options: .atomic)
        #endif
        return sitio
    }
    
    /// Solo borra lo que hizo `crear`: la hoja de compartir también enseña archivos de la persona.
    static func borrar(_ x: URL?)
    {
        guard let carpeta = x?.deletingLastPathComponent(), carpeta.lastPathComponent.hasPrefix(Self.comienzo) else { return }
        try? FileManager.default.removeItem(at: carpeta)
    }
    
    /// Lo que quedó en la carpeta temporal porque iOS cerró la app a medias: copias enteras de apps y archivos que se iban a compartir. `segundos`: lo de hace
    /// menos puede ser de algo que acaba de empezar.
    @discardableResult
    static func vaciarTemporales(_ raiz: URL = FileManager.default.temporaryDirectory, deHaceMasDe segundos: Double = 3600, ahora: Date = Date()) -> [String]
    {
        let todo = (try? FileManager.default.contentsOfDirectory(at: raiz, includingPropertiesForKeys: nil)) ?? []
        return todo.filter { x in
            guard let desde = Self.desdeCuando(x), ahora.timeIntervalSince(desde) > segundos else { return false }
            return (try? FileManager.default.removeItem(at: x)) != nil
        }.map(\.lastPathComponent).sorted()
    }
    
    /// Cuándo llegó ahí. Una copia conserva la fecha de su original: una app de hace un año recién copiada parecería vieja.
    private static func desdeCuando(_ x: URL) -> Date?
    {
        #if canImport(Darwin)
        if let llego = try? x.resourceValues(forKeys: [.addedToDirectoryDateKey]).addedToDirectoryDate { return llego }
        #endif
        return try? x.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
    }
}
