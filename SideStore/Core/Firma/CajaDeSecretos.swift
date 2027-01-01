//
//  CajaDeSecretos.swift
//  AleStore
//

import Foundation

/// Un sitio donde se guardan secretos por su nombre: el llavero de este aparato, o el que iCloud reparte entre todos los de la persona.
protocol CajaDeSecretos
{
    func nombres() throws -> [String]
    func leer(_ nombre: String) throws -> Data?
    func poner(_ datos: Data, _ nombre: String) throws
}

/// Hasta la 0.1.7 la clave de Apple, los tokens y la llave de firma se guardaban en el llavero de iCloud. Se copian una sola vez al de este aparato. Lo que
/// había en iCloud no se toca: borrarlo lo borra en todos los aparatos, y eso lo decide la persona.
enum MudanzaDeSecretos
{
    static let marca = "mudadoAEsteAparato"
    /// El número que iOS da a cada aparato: el que hay en iCloud puede ser el de otro.
    static let deCadaAparato: Set = ["deviceUDID"]
    
    /// Falso si no se pudo terminar, por ejemplo con el iPhone recién encendido y sin desbloquear: hay que volver a intentarlo.
    static func hacer(de vieja: CajaDeSecretos, a nueva: CajaDeSecretos) -> Bool
    {
        do
        {
            // con la marca puesta no se vuelve a copiar: lo que la persona borró al cerrar sesión no puede volver solo
            if try nueva.leer(Self.marca) != nil { return true }
            for nombre in try vieja.nombres() where !Self.deCadaAparato.contains(nombre)
            {
                guard try nueva.leer(nombre) == nil, let x = try vieja.leer(nombre) else { continue }
                try nueva.poner(x, nombre)
                guard try nueva.leer(nombre) == x else { return false }
            }
            try nueva.poner(Data("1".utf8), Self.marca)
            return true
        }
        catch { return false }
    }
}
