//
//  Valor.swift
//  AleStore
//

import Foundation

/// El motor de firma propio de AleStore: decide con qué permisos se firma cada parte de una app, firma y comprueba cómo quedó.
///
/// Es independiente del motor de la tienda (el del servidor). Lo que comparten son los criterios: los códigos de `Contrato.swift` y
/// los casos de alestore/motor/Tests, que corren los dos.
enum Firma {}

extension Firma
{
    /// Lo que puede traer un permiso: los tipos de una lista de propiedades de Apple.
    enum Valor: Equatable, Sendable
    {
        case texto(String)
        case booleano(Bool)
        case entero(Int64)
        case real(Double)
        case datos(Data)
        case fecha(Date)
        case lista([Valor])
        case grupo([String: Valor])
    }
}

extension Firma.Valor: Codable
{
    init(from decoder: Decoder) throws
    {
        let caja = try decoder.singleValueContainer()
        if let x = try? caja.decode(Bool.self) { self = .booleano(x) }
        else if let x = try? caja.decode(Int64.self) { self = .entero(x) }
        else if let x = try? caja.decode(Double.self) { self = .real(x) }
        else if let x = try? caja.decode(String.self) { self = .texto(x) }
        else if let x = try? caja.decode([Self].self) { self = .lista(x) }
        // un nulo solo puede venir de un JSON: es lo mismo que no estar
        else if let x = try? caja.decode([String: Self?].self) { self = .grupo(x.compactMapValues { $0 }) }
        else if let x = try? caja.decode(Date.self) { self = .fecha(x) }
        else { self = .datos(try caja.decode(Data.self)) }
    }
    
    /// Para los informes: los bytes y las fechas van como texto, igual que en el motor de la tienda.
    func encode(to encoder: Encoder) throws
    {
        var caja = encoder.singleValueContainer()
        switch self
        {
        case .texto(let x): try caja.encode(x)
        case .booleano(let x): try caja.encode(x)
        case .entero(let x): try caja.encode(x)
        case .real(let x): try caja.encode(x)
        case .datos(let x): try caja.encode("<\(x.count) bytes>")
        case .fecha(let x): try caja.encode(ISO8601DateFormatter().string(from: x))
        case .lista(let x): try caja.encode(x)
        case .grupo(let x): try caja.encode(x)
        }
    }
}

extension Firma.Valor
{
    var plist: any Sendable
    {
        switch self
        {
        case .texto(let x): return x
        case .booleano(let x): return x
        case .entero(let x): return x
        case .real(let x): return x
        case .datos(let x): return x
        case .fecha(let x): return x
        case .lista(let x): return x.map(\.plist)
        case .grupo(let x): return x.mapValues(\.plist)
        }
    }
    
    var comoTexto: String?
    {
        if case .texto(let x) = self { return x }
        return nil
    }
    
    /// Un texto suelto o una lista de solo textos: así vienen casi todos los permisos con valor.
    var textos: [String]?
    {
        switch self
        {
        case .texto(let x): return [x]
        case .lista(let x):
            let y = x.compactMap(\.comoTexto)
            return y.count == x.count ? y : nil
        default: return nil
        }
    }
    
    static func textos(_ x: [String]) -> Self { .lista(x.map(Self.texto)) }
    
    /// Lee una lista de propiedades cuya raíz es un diccionario, sin confundir un sí con un 1.
    static func diccionario(plist: Data) -> [String: Self]?
    {
        return try? PropertyListDecoder().decode([String: Self].self, from: plist)
    }
    
    static func diccionario(_ x: [String: Any]) -> [String: Self]
    {
        guard let datos = try? PropertyListSerialization.data(fromPropertyList: x, format: .binary, options: 0) else { return [:] }
        return Self.diccionario(plist: datos) ?? [:]
    }
    
    static func xml(_ x: [String: Self]) throws -> String
    {
        let datos = try PropertyListSerialization.data(fromPropertyList: x.mapValues(\.plist), format: .xml, options: 0)
        return String(decoding: datos, as: UTF8.self)
    }
}

// MARK: - Los permisos en DER

extension Firma
{
    /// Los permisos leídos de la copia en DER de una firma, y en cuál de sus dos formas vienen: `actual` (0x70, con su versión) o
    /// `anterior` (0x31), la que escribían las herramientas de Apple hasta macOS 11 y aún escribe CodeSignKit. Nada si no se entienden.
    static func permisos(der: Data) -> (permisos: [String: Valor], formato: String)?
    {
        let b = [UInt8](der)
        guard let raiz = Trozo(b[...]), raiz.resto.isEmpty else { return nil }
        
        switch raiz.etiqueta
        {
        case 0x70:
            guard let version = Trozo(raiz.dentro), version.etiqueta == 0x02, Array(version.dentro) == [1],
                  let cuerpo = Trozo(version.resto), cuerpo.etiqueta == 0xb0, cuerpo.resto.isEmpty,
                  let permisos = Self.pares(cuerpo.dentro, hondo: 0)
            else { return nil }
            return (permisos, "actual")
        
        case 0x31: return Self.pares(raiz.dentro, hondo: 0).map { ($0, "anterior") }
        default: return nil
        }
    }
    
    private struct Trozo
    {
        let etiqueta: UInt8
        let dentro: ArraySlice<UInt8>
        let resto: ArraySlice<UInt8>
        
        init?(_ b: ArraySlice<UInt8>)
        {
            guard b.count >= 2 else { return nil }
            var i = b.startIndex + 2
            var largo = Int(b[b.startIndex + 1])
            if largo >= 0x80
            {
                let cuantos = largo & 0x7f
                guard (1...4).contains(cuantos), b.endIndex - i >= cuantos else { return nil }
                largo = b[i ..< i + cuantos].reduce(0) { $0 << 8 | Int($1) }
                i += cuantos
            }
            guard b.endIndex - i >= largo else { return nil }
            self.etiqueta = b[b.startIndex]
            self.dentro = b[i ..< i + largo]
            self.resto = b[(i + largo)...]
        }
    }
    
    private static func pares(_ b: ArraySlice<UInt8>, hondo: Int) -> [String: Valor]?
    {
        var salen: [String: Valor] = [:]
        var queda = b
        while !queda.isEmpty
        {
            guard let par = Trozo(queda), par.etiqueta == 0x30,
                  let clave = Trozo(par.dentro), clave.etiqueta == 0x0c, let nombre = String(bytes: clave.dentro, encoding: .utf8),
                  let valor = Trozo(clave.resto), valor.resto.isEmpty, let v = Self.valor(valor, hondo: hondo + 1),
                  // una clave repetida no se acepta: dos lectores podrían quedarse cada uno con un valor distinto
                  salen.updateValue(v, forKey: nombre) == nil
            else { return nil }
            queda = par.resto
        }
        return salen
    }
    
    private static func valor(_ t: Trozo, hondo: Int) -> Valor?
    {
        guard hondo <= 16 else { return nil }
        switch t.etiqueta
        {
        case 0x01 where t.dentro.count == 1: return .booleano(t.dentro.first != 0)
        case 0x02 where (1...8).contains(t.dentro.count):
            return .entero(t.dentro.reduce(t.dentro.first! & 0x80 != 0 ? -1 : 0) { $0 << 8 | Int64($1) })
        case 0x04: return .datos(Data(t.dentro))
        case 0x0c: return String(bytes: t.dentro, encoding: .utf8).map(Valor.texto)
        case 0x30:
            var lista: [Valor] = []
            var queda = t.dentro
            while !queda.isEmpty
            {
                guard let x = Trozo(queda), let v = Self.valor(x, hondo: hondo + 1) else { return nil }
                lista.append(v)
                queda = x.resto
            }
            return .lista(lista)
        case 0x31, 0xb0: return Self.pares(t.dentro, hondo: hondo + 1).map(Valor.grupo)
        default: return nil
        }
    }
}
