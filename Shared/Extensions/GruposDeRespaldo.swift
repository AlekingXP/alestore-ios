//
//  GruposDeRespaldo.swift
//  AleStore
//

import Foundation

/// Un respaldo guarda en una carpeta lo de la app y en otra lo de cada grupo, con el nombre que el grupo tenía ese día. Lo usan AleStore y su ayudante
/// de respaldos (SideBackup).
enum GruposDeRespaldo
{
    static let deLaApp = "App"
    
    /// Qué carpeta del respaldo le toca a cada grupo. El nombre puede haber cambiado desde que se guardó: con otra cuenta cambia su sufijo, y si la app
    /// pasa a usar el original lo pierde. Restaurar solo lo que se llamara igual dejaba lo demás fuera sin decir nada.
    static func reparto(_ grupos: [String], _ carpetas: [String]) -> [String: String]
    {
        var sale = Dictionary(uniqueKeysWithValues: Set(grupos).intersection(carpetas).map { ($0, $0) })
        for g in grupos where sale[g] == nil
        {
            let libres = carpetas.filter { c in !sale.values.contains(c) && Self.sinEquipo(c) == Self.sinEquipo(g) }
            if libres.count == 1 { sale[g] = libres[0] }
        }
        return sale
    }
    
    /// Las carpetas del respaldo que no son de ninguno de estos grupos.
    static func sinDueno(_ grupos: [String], _ carpetas: [String]) -> [String]
    {
        let repartidas = Set(Self.reparto(grupos, carpetas).values)
        return carpetas.filter { $0 != Self.deLaApp && !$0.hasPrefix(".") && !repartidas.contains($0) }.sorted()
    }
    
    /// El grupo donde AleStore deja los respaldos: el suyo, con o sin el equipo que la firmó. Que empiece igual no basta: cualquiera puede llamar así al de su app.
    static func elDeAleStore(_ base: String, entre grupos: [String]) -> String? { grupos.first { Self.sinEquipo($0) == base } }
    
    /// `group.x.ABCDE12345` → `group.x`. El sufijo de un equipo son diez letras mayúsculas o cifras.
    static func sinEquipo(_ grupo: String) -> String
    {
        guard let punto = grupo.lastIndex(of: "."), punto > grupo.startIndex else { return grupo }
        let fin = grupo[grupo.index(after: punto)...].utf8
        return fin.count == 10 && fin.allSatisfy({ (65...90).contains($0) || (48...57).contains($0) }) ? String(grupo[..<punto]) : grupo
    }
}
