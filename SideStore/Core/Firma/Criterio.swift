//
//  Criterio.swift
//  AleStore
//

import Foundation

// Lo que los dos motores deciden igual con los códigos del contrato. Es la misma regla que alestore/nucleo/src/contrato.rs en la tienda, y las dos corren
// los mismos casos (contrato/casos.json).

extension Firma
{
    /// Qué se puede esperar de una app antes de firmarla. Gana la que esté más abajo.
    enum Clasificacion: String, Codable, Sendable, CaseIterable { case compatible, pendiente, corregible, parcial, incompatible }
    
    /// Con qué palabra se resume una firma ya hecha. Habla de la firma: instalarse, abrir y funcionar son etapas aparte.
    enum Resumen: String, Codable, Sendable, CaseIterable { case verificado, advertencias, pendiente, bloqueado }
    
    static func bloquea(_ codigo: String) -> Bool { Contrato.errores[codigo]?.bloquea == true }
    /// El mismo código detiene una restauración y, en el informe de una app que ya está puesta, solo avisa: cuenta la gravedad con que se anotó.
    static func bloquea(_ h: Hallazgo) -> Bool { h.gravedad != "aviso" && Self.bloquea(h.codigo) }
    
    /// Una parte que se puede quitar sin tocar la app: una extensión, una app de dentro, o algo que va dentro de una de ellas.
    static func sePuedeQuitar(_ parte: String) -> Bool { parte.split(separator: "/").contains { $0.hasSuffix(".appex") || $0.hasSuffix(".app") } }
    
    /// Qué dice un hallazgo de la compatibilidad de la app. Nada si no dice nada.
    static func clase(de codigo: String, parte: String, clave: String) -> Clasificacion?
    {
        // el prefijo del equipo en el llavero cambia siempre que firma otro: no es una incompatibilidad
        if codigo == "ENT-005", clave == "keychain-access-groups" { return nil }
        guard let x = Contrato.errores[codigo] else { return nil }
        return Clasificacion(rawValue: !x.enParte.isEmpty && Self.sePuedeQuitar(parte) ? x.enParte : x.clase)
    }
    
    static func clasificar(_ hallazgos: [Hallazgo]) -> Clasificacion
    {
        let clases = Set(hallazgos.compactMap { Self.clase(de: $0.codigo, parte: $0.parte, clave: $0.clave) })
        return Clasificacion.allCases.last(where: clases.contains) ?? .compatible
    }
    
    /// `bien`: lo que dijo la revisión, o nada si nadie la revisó. `rechazada`: un iPhone no la quiso.
    static func resumen(bien: Bool?, rechazada: Bool, codigos: [String]) -> Resumen
    {
        if bien == false || rechazada || codigos.contains(where: Self.bloquea) { return .bloqueado }
        if bien == nil || codigos.contains("VERIFY-008") { return .pendiente }
        let avisos = codigos.filter { Contrato.errores[$0]?.gravedad != "info" }
        if avisos.isEmpty { return .verificado }
        return avisos.allSatisfy { $0 == "ENT-001" } ? .pendiente : .advertencias
    }
    
    /// ¿Trae un hueco que nadie rellenó? Xcode cambia `$(…)` y `${…}` al compilar; quien firma por fuera los deja tal cual. En un grupo, además, el equipo de
    /// ejemplo.
    static func marcador(_ x: String, grupo: Bool = false) -> Bool
    {
        return x.contains("$(") || x.contains("${") || (grupo && x.split(separator: ".").contains { ["TEAMID", "TEAM_ID"].contains($0) })
    }
}
