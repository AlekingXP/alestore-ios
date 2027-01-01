//
//  Tapar.swift
//  AleStore
//

import Foundation

/// Cómo se escribe en el registro algo que no debe quedar entero en él. La persona lo comparte para pedir ayuda: tiene que servir para entender un fallo y
/// no para hacerse pasar por ella.
enum Tapar
{
    /// De una dirección, a quién va y a qué. Nunca lo que lleva detrás de «?» ni de «#»: ahí viajan llaves, emparejamientos y claves.
    static func direccion(_ x: URL?) -> String
    {
        guard let x else { return "ninguna" }
        if x.isFileURL { return "file:…/\(x.lastPathComponent)" }
        let quien = [x.scheme.map { $0 + "://" }, x.host].compactMap { $0 }.joined()
        return quien + String(x.path.prefix(80)) + (x.query == nil && x.fragment == nil ? "" : "?…")
    }
    
    /// Los cuatro últimos: bastan para saber si dos son el mismo.
    static func udid(_ x: String?) -> String { x.map { $0.count > 8 ? "…" + $0.suffix(4) : "…" } ?? "ninguno" }
    
    static func correo(_ x: String?) -> String
    {
        guard let x, !x.isEmpty else { return "ninguno" }
        guard let arroba = x.lastIndex(of: "@"), arroba != x.startIndex else { return "…" }
        return x.prefix(1) + "…" + x[arroba...]
    }
}
