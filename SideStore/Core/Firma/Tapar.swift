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
    
    /// Los de un texto que escribió otro: el fallo de una conexión o lo que contesta un servidor lo traen en cualquier sitio, también dentro de una dirección.
    static func udids(en x: String) -> String
    {
        guard x.contains("0000") || x.range(of: "udid", options: .caseInsensitive) != nil else { return x }
        return x.replacingOccurrences(of: "\\b0000[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}([0-9A-Fa-f]{4})\\b", with: "…$1", options: .regularExpression)
            .replacingOccurrences(of: "(?i)(udid\\W{1,6})[0-9a-f]{36}([0-9a-f]{4})\\b", with: "$1…$2", options: .regularExpression)
    }
    
    static func correo(_ x: String?) -> String
    {
        guard let x, !x.isEmpty else { return "ninguno" }
        guard let arroba = x.lastIndex(of: "@"), arroba != x.startIndex else { return "…" }
        return x.prefix(1) + "…" + x[arroba...]
    }
}
