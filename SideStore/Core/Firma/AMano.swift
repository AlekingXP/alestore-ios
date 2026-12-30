//
//  AMano.swift
//  AleStore
//

import Foundation

extension Firma
{
    /// Lo que la persona decidió sobre la firma de una app, por el identificador original de cada parte. Se guarda con la app instalada.
    struct Decisiones: Codable, Equatable, Sendable
    {
        var partes: [String: AMano] = [:]
        /// Dijo que la app es suya: sus grupos se registran con el nombre que su código conoce.
        var gruposOriginales = false
        
        var vacias: Bool { !self.gruposOriginales && self.partes.values.allSatisfy(\.vacio) }
    }
    
    /// Lo que la persona cambió a mano en los permisos de una parte. Se guarda el cambio y no el resultado, para aplicarlo también a la
    /// versión que venga después aunque esa pida cosas nuevas.
    struct AMano: Codable, Equatable, Sendable
    {
        var pone: [String: Valor]
        var quita: [String]
        
        init(de original: [String: Valor], a editado: [String: Valor])
        {
            let suyas = { (k: String) in !Contrato.delSistema.contains(k) }
            self.pone = editado.filter { suyas($0.key) && original[$0.key] != $0.value }
            self.quita = original.keys.filter { suyas($0) && editado[$0] == nil }.sorted()
        }
        
        var vacio: Bool { self.pone.isEmpty && self.quita.isEmpty }
        
        func aplicar(a original: [String: Valor]) -> [String: Valor]
        {
            return original.filter { !self.quita.contains($0.key) }.merging(self.pone) { $1 }
        }
    }
}
