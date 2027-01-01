//
//  RegistrosViejos.swift
//  AleStore
//

import Foundation

/// El registro se guarda para entender un fallo reciente, no para siempre: hay uno por arranque y nadie los borraba.
enum RegistrosViejos
{
    static let dias = 7
    
    /// Borra de una carpeta los registros que empezaron hace más de unos días. Cuenta cuándo se crearon: con un nombre fijo, el mismo se va llenando siempre.
    @discardableResult
    static func podar(_ carpeta: URL, dias: Int = Self.dias, ahora: Date = Date()) -> [String]
    {
        let claves: Set<URLResourceKey> = [.creationDateKey, .contentModificationDateKey]
        let todos = (try? FileManager.default.contentsOfDirectory(at: carpeta, includingPropertiesForKeys: Array(claves))) ?? []
        return todos.filter { x in
            guard x.pathExtension == "log", let suyos = try? x.resourceValues(forKeys: claves), let fecha = [suyos.creationDate, suyos.contentModificationDate].compactMap({ $0 }).min(),
                  ahora.timeIntervalSince(fecha) > Double(dias) * 86400 else { return false }
            return (try? FileManager.default.removeItem(at: x)) != nil
        }.map(\.lastPathComponent).sorted()
    }
}
