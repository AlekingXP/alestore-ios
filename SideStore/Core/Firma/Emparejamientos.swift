//
//  Emparejamientos.swift
//  AleStore
//

import Foundation

extension FileManager
{
    /// Una carpeta que no entra en las copias de iCloud ni en las de la computadora.
    func carpetaSinCopias(_ x: URL) throws
    {
        try self.createDirectory(at: x, withIntermediateDirectories: true)
        #if canImport(Darwin)
        var (sitio, suyos) = (x, URLResourceValues())
        suyos.isExcludedFromBackup = true
        try sitio.setResourceValues(suyos)
        #endif
    }
}

/// Los archivos de emparejamiento. Dicen que una computadora es de confianza para este iPhone: con uno, y en la misma red, otra se hace pasar por ella. Por
/// eso no se quedan en Documentos, que se ve en Archivos, por USB y en las copias.
struct Emparejamientos
{
    let documentos: URL
    let carpeta: URL
    
    /// El que deja en Documentos la computadora con que se instala AleStore. Ese sitio no lo elige ella: se recoge de ahí y se borra.
    static let deLaComputadora = "ALTPairingFile.mobiledevicepairing"
    /// Como terminan los que hace el emparejamiento sin cable: uno por aparato, con su llave privada.
    static let finDeInalambrico = "_rp.plist"
    
    func sitio(_ nombre: String) -> URL { self.carpeta.appendingPathComponent(nombre) }
    
    func guardar(_ datos: Data, _ nombre: String) throws
    {
        try FileManager.default.carpetaSinCopias(self.carpeta)
        #if canImport(Darwin)
        try datos.write(to: self.sitio(nombre), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        #else
        try datos.write(to: self.sitio(nombre), options: .atomic)
        #endif
    }
    
    /// Trae de Documentos los que dejaron ahí las versiones de antes. Uno solo se borra de donde estaba cuando ya está entero en su sitio. El que ya hay en
    /// su sitio manda: es el último que se guardó. Devuelve los que trajo.
    @discardableResult
    func mudar(_ nombres: [String]) -> [String]
    {
        return nombres.filter { nombre in
            let viejo = self.documentos.appendingPathComponent(nombre)
            guard let datos = try? Data(contentsOf: viejo) else { return false }
            var trajo = false
            if !FileManager.default.fileExists(atPath: self.sitio(nombre).path)
            {
                guard (try? self.guardar(datos, nombre)) != nil, (try? Data(contentsOf: self.sitio(nombre))) == datos else { return false }
                trajo = true
            }
            try? FileManager.default.removeItem(at: viejo)
            return trajo
        }
    }
    
    /// Los del emparejamiento sin cable que dejaron en Documentos las versiones de antes. Pueden ser la única copia: solo se borran si la persona lo pide.
    var olvidados: [URL]
    {
        let todos = (try? FileManager.default.contentsOfDirectory(at: self.documentos, includingPropertiesForKeys: nil)) ?? []
        return todos.filter { $0.lastPathComponent.hasSuffix(Self.finDeInalambrico) }
    }
    
    /// Borra todos, estén donde estén.
    func borrar(_ nombres: [String])
    {
        for x in (nombres + [Self.deLaComputadora]).flatMap({ [self.sitio($0), self.documentos.appendingPathComponent($0)] }) + self.olvidados { try? FileManager.default.removeItem(at: x) }
        try? FileManager.default.removeItem(at: self.carpeta)
    }
}
