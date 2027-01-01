//
//  PaseDeRed.swift
//  AleStore
//

import Foundation

/// Para pasar un archivo a un aparato donde no se puede elegir uno (un Apple TV), se abre una dirección en la red de la casa. Lleva un código que solo se ve en
/// su pantalla: sin él, cualquiera en la misma red se bajaba lo que se exporta o mandaba un emparejamiento suyo.
struct PaseDeRed: Sendable
{
    /// Sin letras que se confundan: hay que escribirlo en otro aparato.
    let codigo = String((0 ..< 8).map { _ in "abcdefghjkmnpqrstuvwxyz23456789".randomElement()! })
    
    /// ¿Trae el código este pedido? Es lo primero que se mira, antes de leer nada más.
    func vale(_ pedido: String) -> Bool
    {
        let partes = pedido.prefix { !$0.isNewline }.split(separator: " ")
        guard partes.count >= 2 else { return false }
        return partes[1] == "/" + self.codigo || partes[1].hasPrefix("/\(self.codigo)/")
    }
    
    /// Con qué nombre se guarda lo que llega. El que dice quien lo manda puede ser una ruta que se sale de la carpeta.
    static func nombre(_ x: String) -> String
    {
        let suyo = x.split { "/\\".contains($0) }.last.map(String.init) ?? ""
        let limpio = String(suyo.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) }.prefix(120))
        return ["", ".", ".."].contains(limpio) ? "archivo" : limpio
    }
}
