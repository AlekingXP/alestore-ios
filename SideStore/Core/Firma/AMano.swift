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
        /// Lo que ya vio que se perdería y dijo que sí. Solo se le vuelve a preguntar si se pierde algo más. No está en las decisiones de antes de la 0.1.8.
        var aceptadas: [String]?
        
        var vacias: Bool { !self.gruposOriginales && self.partes.values.allSatisfy(\.vacio) && (self.aceptadas ?? []).isEmpty }
    }
    
    /// Lo que la persona cambió a mano en los permisos de una parte. Se guarda el cambio y no el resultado, para aplicarlo también a la
    /// versión que venga después aunque esa pida cosas nuevas.
    struct AMano: Codable, Equatable, Sendable
    {
        var pone: [String: Valor]
        var quita: [String]
        /// En un permiso que es una lista (los grupos, el llavero), qué se añadió y qué se sacó. Guardar la lista entera tapaba lo que pidiera de nuevo la
        /// versión siguiente. No están en las decisiones de antes de la 0.1.8.
        var anade: [String: [String]]?
        var saca: [String: [String]]?
        
        init(de original: [String: Valor], a editado: [String: Valor])
        {
            let suyas = { (k: String) in !Contrato.delSistema.contains(k) }
            let lista = { (x: Valor?) -> [String]? in if case .lista? = x { return x?.textos } else { return nil } }
            let deLista = Set(editado.keys.filter { suyas($0) && lista(editado[$0]) != nil && (original[$0] == nil || lista(original[$0]) != nil) })
            self.pone = editado.filter { suyas($0.key) && !deLista.contains($0.key) && original[$0.key] != $0.value }
            self.quita = original.keys.filter { suyas($0) && editado[$0] == nil }.sorted()
            for k in deLista.sorted()
            {
                let (antes, ahora) = (lista(original[k]) ?? [], lista(editado[k]) ?? [])
                self.anadir(ahora.filter { !antes.contains($0) }, a: k)
                let fuera = antes.filter { !ahora.contains($0) }
                if !fuera.isEmpty { self.saca = (self.saca ?? [:]).merging([k: fuera]) { $1 } }
            }
        }
        
        mutating func anadir(_ x: [String], a clave: String)
        {
            var van = self.anade?[clave] ?? []
            for y in x where !van.contains(y) { van.append(y) }
            if !van.isEmpty { self.anade = (self.anade ?? [:]).merging([clave: van]) { $1 } }
        }
        
        var vacio: Bool { self.pone.isEmpty && self.quita.isEmpty && (self.anade ?? [:]).isEmpty && (self.saca ?? [:]).isEmpty }
        
        func aplicar(a original: [String: Valor]) -> [String: Valor]
        {
            var sale = original.filter { !self.quita.contains($0.key) }.merging(self.pone) { $1 }
            for (k, fuera) in self.saca ?? [:]
            {
                guard let hay = sale[k]?.textos else { continue }
                let quedan = hay.filter { !fuera.contains($0) }
                sale[k] = quedan.isEmpty ? nil : .textos(quedan)
            }
            for (k, mas) in self.anade ?? [:]
            {
                let hay = sale[k]?.textos ?? []
                sale[k] = .textos(hay + mas.filter { !hay.contains($0) })
            }
            return sale
        }
    }
}
