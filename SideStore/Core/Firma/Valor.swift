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
        return Self.sana(plist) ? try? PropertyListDecoder().decode([String: Self].self, from: plist) : nil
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

// MARK: - Listas que no se pueden abrir

extension Firma.Valor
{
    /// ¿Se puede leer esta lista sin que se infle? Una binaria puede repetir la misma lista dentro de otra que también se repite: con 657 bytes salen mil
    /// millones de valores. Y una muy honda agota la pila de quien la lee. Las dos cosas cierran la app.
    static func sana(_ lista: Data, maxValores: Int = 1_000_000, maxHondo: Int = 128) -> Bool
    {
        return lista.withUnsafeBytes { b in
            b.starts(with: "bplist".utf8) ? Self.binariaSana(b, maxValores, maxHondo) : Self.escritaSana(b, maxValores, maxHondo)
        }
    }
    
    private static func binariaSana(_ b: UnsafeRawBufferPointer, _ maxValores: Int, _ maxHondo: Int) -> Bool
    {
        // un número de los suyos, del byte mayor al menor. Nada si no cabe
        func numero(_ en: Int, _ bytes: Int) -> Int?
        {
            guard en >= 0, bytes > 0, bytes <= 8, en <= b.count - bytes else { return nil }
            let n = b[en ..< en + bytes].reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
            return Int(exactly: n)
        }
        let fin = b.count - 32
        guard fin >= 8, let cuantos = numero(fin + 8, 8), let raiz = numero(fin + 16, 8), let tabla = numero(fin + 24, 8), cuantos <= b.count, raiz < cuantos else { return false }
        let (sitio, nombra) = (Int(b[fin + 6]), Int(b[fin + 7]))
        
        // de cada valor, cuántos salen al abrirlo y cuánto se hunde. Uno que todavía se está contando se contiene a sí mismo
        var ya: [Int: (valores: Int, hondo: Int)?] = [:]
        func contar(_ i: Int, _ hondo: Int) -> (valores: Int, hondo: Int)?
        {
            if let x = ya[i] { return x }
            guard hondo <= maxHondo, i < cuantos, let (corrida, seSalta) = Optional(i.multipliedReportingOverflow(by: max(sitio, 1))), !seSalta, corrida <= b.count,
                  let en = numero(tabla &+ corrida, sitio), en < b.count else { return nil }
            let clase = b[en] >> 4
            guard [0xa, 0xc, 0xd].contains(clase) else { return (1, 0) }
            ya[i] = .some(nil)
            var (n, desde) = (Int(b[en] & 0xf), en + 1)
            if n == 0xf
            {
                guard desde < b.count, b[desde] >> 4 == 1, let largo = numero(desde + 1, 1 << Int(b[desde] & 0xf)) else { return nil }
                (n, desde) = (largo, desde + 1 + 1 << Int(b[desde] & 0xf))
            }
            guard n <= b.count else { return nil }
            var suma = (valores: 1, hondo: 0)
            for j in 0 ..< (clase == 0xd ? n * 2 : n)
            {
                guard let otro = numero(desde + j * nombra, nombra), let x = contar(otro, hondo + 1) else { return nil }
                suma = (suma.valores + x.valores, max(suma.hondo, x.hondo + 1))
                if suma.valores > maxValores || suma.hondo + hondo > maxHondo { return nil }
            }
            ya[i] = suma
            return suma
        }
        return contar(raiz, 0) != nil
    }
    
    /// Una escrita con etiquetas. Quien la abre después se salta los comentarios, lo que va en un CDATA y lo de dentro de cada etiqueta: aquí tampoco cuenta.
    private static func escritaSana(_ todo: UnsafeRawBufferPointer, _ maxValores: Int, _ maxHondo: Int) -> Bool
    {
        // los ceros del final son relleno
        let b = UnsafeRawBufferPointer(rebasing: todo[..<(todo.lastIndex { $0 != 0 }.map { $0 + 1 } ?? 0)])
        guard b.first(where: { ![0x20, 0x09, 0x0a, 0x0d, 0xef, 0xbb, 0xbf, 0xfe, 0xff, 0].contains($0) }) == UInt8(ascii: "<") else { return Self.antiguaSana(b, maxHondo) }
        
        /// Dónde acaba lo próximo que se lea igual que `marca`. Si no está, el final.
        func tras(_ marca: String, _ desde: Int) -> Int
        {
            let m = Array(marca.utf8)
            var i = desde
            while i + m.count <= b.count
            {
                if b[i] == m[0], b[i...].starts(with: m) { return i + m.count }
                i += 1
            }
            return b.count
        }
        // ninguna herramienta de Apple la escribe en UTF-16 ni en otra codificación rara: así sus etiquetas no se reconocen, y el iPhone sí la abre
        if b.starts(with: [0xff, 0xfe]) || b.starts(with: [0xfe, 0xff]) || b.contains(0) { return false }
        // la codificación solo cuenta en su primera línea, si la trae
        let cabeza = b.firstIndex(of: UInt8(ascii: "<")).map { b[$0...].starts(with: "<?xml".utf8) } == true ? String(decoding: b[..<tras("?>", 0)], as: UTF8.self).lowercased() : ""
        if let dice = cabeza.range(of: "encoding")
        {
            let usa = cabeza[dice.upperBound...].drop { !$0.isLetter && !$0.isNumber }.prefix { $0.isLetter || $0.isNumber || $0 == "-" }
            guard ["utf-8", "utf8", "us-ascii", "ascii", "iso-8859-1", "windows-1252"].contains(usa) else { return false }
        }
        
        var (hondo, valores, i) = (0, 0, 0)
        while let abre = b[i...].firstIndex(of: UInt8(ascii: "<"))
        {
            let esto = b[abre...]
            if esto.starts(with: "<!--".utf8) { i = tras("-->", abre + 4); continue }
            if esto.starts(with: "<![CDATA[".utf8) { i = tras("]]>", abre + 9); continue }
            if esto.starts(with: "<?".utf8) { i = tras("?>", abre + 2); continue }
            let fin = esto.firstIndex(of: UInt8(ascii: ">")) ?? b.count
            // una gramática propia puede traer dentro etiquetas que el lector se salta
            if esto.starts(with: "<!".utf8), b[abre ..< fin].contains(UInt8(ascii: "[")) { return false }
            
            let cierra = esto.dropFirst().first == UInt8(ascii: "/"), nombre = esto.dropFirst(cierra ? 2 : 1)
            valores += 1
            // «<array/>» se abre y se cierra a la vez
            if nombre.starts(with: "array".utf8) || nombre.starts(with: "dict".utf8), cierra || b[fin - 1] != UInt8(ascii: "/") { hondo += cierra ? -1 : 1 }
            if hondo > maxHondo || valores > maxValores * 2 { return false }
            i = min(fin + 1, b.count)
        }
        return true
    }
    
    /// Las de antes del XML: listas entre paréntesis y grupos entre llaves. Si trae comillas o comentarios, un cierre puede ser un texto: no se cuenta ninguno.
    private static func antiguaSana(_ b: UnsafeRawBufferPointer, _ maxHondo: Int) -> Bool
    {
        let puedeEnganar = b.contains { [UInt8(ascii: "\""), UInt8(ascii: "'"), UInt8(ascii: "/")].contains($0) }
        var hondo = 0
        for x in b
        {
            if x == UInt8(ascii: "(") || x == UInt8(ascii: "{") { hondo += 1 }
            else if !puedeEnganar, x == UInt8(ascii: ")") || x == UInt8(ascii: "}") { hondo -= 1 }
            if hondo > maxHondo { return false }
        }
        return true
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
