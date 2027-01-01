//
//  Llaves.swift
//  AleStore
//

import Foundation

extension Firma
{
    /// Los nombres con que SideStore y sus parientes dejaban dentro de una app la llave con que la firmaban. Lo que va dentro de una app lo lee esa app, y
    /// quien reciba su archivo.
    static let archivosDeLlave: Set = ["altcertificate.p12", "altcertificate.der"]
    
    /// Los que hay en una app y en todo lo que lleve dentro, por su ruta dentro de ella.
    static func llaves(en carpeta: URL) -> [String] { Self.archivos(de: carpeta).filter { Self.archivosDeLlave.contains(($0 as NSString).lastPathComponent.lowercased()) } }
    
    /// Los quita. Devuelve cuáles eran.
    static func quitarLlaves(de carpeta: URL) throws -> [String]
    {
        let sobran = Self.llaves(en: carpeta)
        for x in sobran { try FileManager.default.removeItem(at: carpeta.appendingPathComponent(x)) }
        return sobran
    }
}
