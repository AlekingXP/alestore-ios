//
//  Programa.swift
//  AleStore
//

import Foundation
#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif

extension Firma
{
    /// Lo que la firma de un programa dice de sí misma, leído de sus bytes. No usa el código que firma, para que un error suyo no se tape solo.
    struct Programa: Sendable
    {
        var arquitecturas: Set<String> = []
        var firmado = false
        var identificador = ""
        var equipo: String?
        var cdhash = ""
        var version: UInt32 = 0
        var resumen = ""
        var local = false
        var principal = false
        var permisos: [String: Valor]?
        var der = false
        var derIgual = false
        var derFormato = ""
        var certificado: Certificado?
        /// Por qué sus bytes no son los que se firmaron. Solo se mira si se pide.
        var alterado: String?
        var casillasRotas: [String] = []
        /// Los resúmenes que cada arquitectura guarda del Info.plist y de la lista de recursos de su paquete.
        var sellos: [(tipo: UInt8, info: Data?, recursos: Data?)] = []
        /// Resumen de las secciones de código y datos: firmar solo toca la cabecera y el final del programa, así que esto no cambia.
        var contenido = ""
        
        /// Un `.o` o un `.dSYM` empiezan igual que un programa, pero son datos: iOS nunca los carga. Los sella la lista de recursos y no llevan firma propia.
        static func esObjeto(_ d: Data) -> Bool
        {
            return Self.arquitecturas(d)?.allSatisfy { [1, 4, 9, 10].contains(d.u32($0.lowerBound + 12) ?? 0) } ?? false
        }
        
        /// ¿Empieza como un programa de iPhone? Un .class de Java empieza igual que uno de varias arquitecturas: `init` los distingue.
        static func pareceUno(_ cabeza: Data) -> Bool
        {
            return [[0xca, 0xfe, 0xba, 0xbe], [0xcf, 0xfa, 0xed, 0xfe], [0xce, 0xfa, 0xed, 0xfe]].contains(Array(cabeza.prefix(4)))
        }
        
        /// Uno que empieza como un programa y no se puede leer. Cuenta como parte, sin firma: callarlo sería darlo por bueno.
        init?(ilegible cabeza: Data)
        {
            // con la marca de varias arquitecturas no se sabe: un .class de Java empieza igual
            guard Self.pareceUno(cabeza), cabeza.first != 0xca else { return nil }
        }
        
        init?(_ datos: Data, comprobar: Bool)
        {
            guard let trozos = Self.arquitecturas(datos) else { return nil }
            var suma = SHA256()
            for t in trozos
            {
                guard let m = Macho(datos, t) else { return nil }
                self.arquitecturas.insert(m.cpu)
                m.sumarSecciones(a: &suma)
                guard let firma = m.firma else { continue }
                self.leer(firma, de: datos, t, comprobar: comprobar)
            }
            self.contenido = suma.finalize().hex
        }
        
        private mutating func leer(_ firma: Range<Int>, de datos: Data, _ trozo: Range<Int>, comprobar: Bool)
        {
            guard let piezas = Self.piezas(datos, firma) else { return }
            // el directorio que iOS prefiere: el de resumen más fuerte
            let directorios = piezas.filter { $0.key == 0 || (0x1000...0x1004).contains($0.key) }.sorted { $0.key < $1.key }.compactMap { Directorio($0.value) }
            guard let cd = directorios.max(by: { $0.fuerza < $1.fuerza }) else { return }
            let mensaje = piezas[0x10000].flatMap { $0.count > 8 && $0.u32(0, grande: true) == 0xfade_0b01 ? Mensaje(Data($0.dropFirst(8))) : nil }
            let primera = !self.firmado
            self.firmado = true
            self.sellos.append((cd.tipo, cd.casilla(1), cd.casilla(3)))
            
            if comprobar
            {
                var porque = directorios.contains { $0.codigo != firma.lowerBound - trozo.lowerBound } ? "la firma no cubre el programa entero" : nil
                porque = porque ?? directorios.lazy.compactMap { $0.paginaRota(datos, trozo) }.first
                if porque == nil, cd.banderas & 0x2 == 0 // las firmas locales no traen mensaje
                {
                    porque = mensaje.map { $0.porQueNo(principal: piezas[0] ?? Data(), huellas: directorios.map(\.huella)) } ?? "el mensaje firmado no se puede leer"
                }
                self.alterado = self.alterado ?? porque
                // los permisos y los requisitos van dentro de la firma: si su resumen no cuadra, los cambiaron después
                for (casilla, nombre) in [(2, "Requirements"), (5, "Entitlements"), (7, "EntitlementsDer")]
                {
                    if directorios.contains(where: { d in piezas[UInt32(casilla)].map(d.resumir) != d.casilla(casilla) }) { self.casillasRotas.append(nombre) }
                }
            }
            guard primera else { return }
            
            self.identificador = cd.identificador
            self.equipo = cd.equipo
            self.version = cd.version
            self.resumen = cd.nombreDelResumen
            self.local = cd.banderas & 0x2 != 0
            self.principal = cd.segmento & 0x1 != 0
            self.cdhash = cd.huella.hex
            if let x = piezas[5] { self.permisos = x.count > 8 ? Valor.diccionario(plist: Data(x.dropFirst(8))) : [:] }
            if let x = piezas[7]
            {
                self.der = true
                if let y = Firma.permisos(der: Data(x.dropFirst(8)))
                {
                    self.derFormato = y.formato
                    self.derIgual = y.permisos == self.permisos
                }
            }
            self.certificado = mensaje?.firmante
        }
    }
}

// MARK: - Bytes

private extension Data
{
    func u32(_ en: Int, grande: Bool = false) -> UInt32?
    {
        let i = self.startIndex + en
        guard en >= 0, i + 4 <= self.endIndex else { return nil }
        let x = self.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: en, as: UInt32.self) }
        return grande ? UInt32(bigEndian: x) : UInt32(littleEndian: x)
    }
    
    func u64(_ en: Int, grande: Bool = false) -> UInt64?
    {
        guard en >= 0, self.startIndex + en + 8 <= self.endIndex else { return nil }
        let x = self.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: en, as: UInt64.self) }
        return grande ? UInt64(bigEndian: x) : UInt64(littleEndian: x)
    }
    
    /// Un texto terminado en cero.
    func palabra(_ en: Int, tope: Int = .max) -> String?
    {
        guard en > 0, en < self.count else { return nil }
        let resto = self[(self.startIndex + en)...].prefix(tope)
        return String(data: Data(resto.prefix(while: { $0 != 0 })), encoding: .utf8)
    }
}

extension Sequence where Element == UInt8
{
    var hex: String { self.map { String(format: "%02x", $0) }.joined() }
}

private extension Firma.Programa
{
    /// Dónde está cada arquitectura dentro del archivo. Nada si no es un programa.
    static func arquitecturas(_ d: Data) -> [Range<Int>]?
    {
        guard let marca = d.u32(0, grande: true) else { return nil }
        guard marca == 0xcafe_babe else { return marca == 0xcffa_edfe || marca == 0xcefa_edfe ? [0 ..< d.count] : nil }
        
        guard let cuantas = d.u32(4, grande: true), (1...16).contains(cuantas) else { return nil }
        var salen: [Range<Int>] = []
        for i in 0 ..< Int(cuantas)
        {
            guard let desde = d.u32(8 + i * 20 + 8, grande: true), let largo = d.u32(8 + i * 20 + 12, grande: true),
                  Int(desde) + Int(largo) <= d.count, let suya = d.u32(Int(desde), grande: true), suya == 0xcffa_edfe || suya == 0xcefa_edfe
            else { return nil }
            salen.append(Int(desde) ..< Int(desde) + Int(largo))
        }
        return salen
    }
    
    /// Las piezas de una firma, por su casilla.
    static func piezas(_ d: Data, _ firma: Range<Int>) -> [UInt32: Data]?
    {
        let a = firma.lowerBound
        guard d.u32(a, grande: true) == 0xfade_0cc0, let total = d.u32(a + 4, grande: true), Int(total) <= firma.count, let cuantas = d.u32(a + 8, grande: true), cuantas <= 64 else { return nil }
        var salen: [UInt32: Data] = [:]
        for i in 0 ..< Int(cuantas)
        {
            guard let casilla = d.u32(a + 12 + i * 8, grande: true), let en = d.u32(a + 16 + i * 8, grande: true),
                  let largo = d.u32(a + Int(en) + 4, grande: true), largo >= 8, Int(en) + Int(largo) <= Int(total)
            else { return nil }
            let i = d.startIndex + a + Int(en)
            salen[casilla] = Data(d[i ..< i + Int(largo)])
        }
        return salen
    }
    
    struct Directorio
    {
        let bytes: Data
        let version: UInt32
        let banderas: UInt32
        let codigo: Int
        let tipo: UInt8
        let segmento: UInt64
        private let resumenes: Int
        private let largo: Int
        private let especiales: Int
        
        init?(_ b: Data)
        {
            guard b.count >= 44, b.u32(0, grande: true) == 0xfade_0c02, let version = b.u32(8, grande: true), let banderas = b.u32(12, grande: true),
                  let resumenes = b.u32(16, grande: true), let especiales = b.u32(24, grande: true), let codigo = b.u32(32, grande: true)
            else { return nil }
            self.bytes = b
            self.version = version
            self.banderas = banderas
            self.resumenes = Int(resumenes)
            self.especiales = Int(especiales)
            self.largo = Int(b[b.startIndex + 36])
            self.tipo = b[b.startIndex + 37]
            let grande = version >= 0x20300 ? b.u64(56, grande: true) ?? 0 : 0
            self.codigo = grande > 0 ? Int(clamping: grande) : Int(codigo)
            self.segmento = version >= 0x20400 ? b.u64(80, grande: true) ?? 0 : 0
        }
        
        var identificador: String { self.bytes.palabra(Int(self.bytes.u32(20, grande: true) ?? 0)) ?? "" }
        var equipo: String? { self.version >= 0x20200 ? self.bytes.palabra(Int(self.bytes.u32(48, grande: true) ?? 0)) : nil }
        var fuerza: Int { [1: 1, 3: 2, 2: 3, 4: 4][Int(self.tipo)] ?? 0 }
        var nombreDelResumen: String { [1: "sha1", 2: "sha256", 3: "sha256", 4: "sha384"][Int(self.tipo)] ?? "otro" }
        
        /// El resumen que guarda de una pieza de fuera del código. Todo ceros es que no la trae.
        func casilla(_ n: Int) -> Data?
        {
            let en = self.resumenes - n * self.largo
            guard n <= self.especiales, self.largo > 0, en >= 0, en + self.largo <= self.bytes.count else { return nil }
            let x = Data(self.bytes[(self.bytes.startIndex + en) ..< (self.bytes.startIndex + en + self.largo)])
            return x.allSatisfy { $0 == 0 } ? nil : x
        }
        
        func resumir(_ x: Data) -> Data { Firma.Programa.resumir(x, tipo: self.tipo) }
        
        /// La huella con que iOS reconoce un programa (`cdhash`).
        var huella: Data { Data(self.resumir(self.bytes).prefix(20)) }
        
        /// La primera página del programa que no es la que se selló.
        func paginaRota(_ datos: Data, _ trozo: Range<Int>) -> String?
        {
            let salto = Int(self.bytes[self.bytes.startIndex + 39]), cuantas = Int(self.bytes.u32(28, grande: true) ?? 0)
            guard (12...16).contains(salto), self.largo > 0, self.codigo <= trozo.count, cuantas == (self.codigo + (1 << salto) - 1) >> salto,
                  self.resumenes + cuantas * self.largo <= self.bytes.count
            else { return "su lista de páginas no cuadra" }
            return datos.withUnsafeBytes { todo in
                for i in 0 ..< cuantas
                {
                    let desde = trozo.lowerBound + i << salto, hasta = min(desde + 1 << salto, trozo.lowerBound + self.codigo)
                    let en = self.bytes.startIndex + self.resumenes + i * self.largo
                    if Firma.Programa.resumir(UnsafeRawBufferPointer(rebasing: todo[desde ..< hasta]), tipo: self.tipo) != self.bytes[en ..< en + self.largo] { return "la página \(i) cambió" }
                }
                return nil
            }
        }
    }
    
    struct Macho
    {
        let cpu: String
        private(set) var firma: Range<Int>?
        private let datos: Data
        private let trozo: Range<Int>
        private var secciones: [(nombres: Range<Int>, desde: Int, largo: Int)] = []
        
        init?(_ d: Data, _ trozo: Range<Int>)
        {
            let a = trozo.lowerBound
            guard let marca = d.u32(a), let tipo = d.u32(a + 4), let subtipo = d.u32(a + 8), let cuantas = d.u32(a + 16) else { return nil }
            let de64 = marca == 0xfeed_facf
            self.datos = d
            self.trozo = trozo
            switch (tipo, subtipo & 0xff)
            {
            case (0x0100_000c, 2): self.cpu = "arm64e"
            case (0x0100_000c, _): self.cpu = "arm64"
            case (0x0c, 9): self.cpu = "armv7"
            case (0x0c, 11): self.cpu = "armv7s"
            case (0x0100_0007, _): self.cpu = "x86_64"
            case (7, _): self.cpu = "i386"
            default: self.cpu = "cpu 0x" + String(tipo, radix: 16)
            }
            
            var en = a + (de64 ? 32 : 28)
            for _ in 0 ..< min(cuantas, 4096)
            {
                guard let orden = d.u32(en), let largo = d.u32(en + 4), largo >= 8, en + Int(largo) <= trozo.upperBound else { break }
                if orden == 0x1d, let x = d.u32(en + 8), let n = d.u32(en + 12), a + Int(x) + Int(n) <= trozo.upperBound
                {
                    self.firma = a + Int(x) ..< a + Int(x) + Int(n)
                }
                else if orden == (de64 ? 0x19 : 0x1)
                {
                    let (cabeza, paso) = de64 ? (72, 80) : (56, 68)
                    for i in 0 ..< Int(d.u32(en + (de64 ? 64 : 48)) ?? 0)
                    {
                        let s = en + cabeza + i * paso
                        guard s + paso <= en + Int(largo) else { break }
                        let n = de64 ? Int(clamping: d.u64(s + 40) ?? 0) : Int(d.u32(s + 36) ?? 0)
                        let desde = Int(d.u32(s + (de64 ? 48 : 40)) ?? 0)
                        let banderas = d.u32(s + (de64 ? 64 : 56)) ?? 0
                        // las secciones que solo reservan memoria no ocupan sitio en el archivo
                        if desde == 0 || [0x1, 0xc, 0x12].contains(banderas & 0xff) { continue }
                        if n <= trozo.count, a + desde + n <= trozo.upperBound { self.secciones.append((s ..< s + 32, a + desde, n)) }
                    }
                }
                en += Int(largo)
            }
        }
        
        func sumarSecciones(a suma: inout SHA256)
        {
            for s in self.secciones
            {
                let base = self.datos.startIndex
                // el segmento va delante de la sección, igual que en el motor de la tienda
                suma.update(data: self.datos[(base + s.nombres.lowerBound + 16) ..< (base + s.nombres.upperBound)])
                suma.update(data: self.datos[(base + s.nombres.lowerBound) ..< (base + s.nombres.lowerBound + 16)])
                withUnsafeBytes(of: UInt64(s.largo).littleEndian) { suma.update(bufferPointer: $0) }
                suma.update(data: self.datos[(base + s.desde) ..< (base + s.desde + s.largo)])
            }
        }
    }
}

// MARK: - Antes de firmar

extension Firma.Programa
{
    /// Por qué no se le puede poner una firma. El firmador de CodeSignKit se fía de los largos que trae el programa: con uno imposible tumba la app o
    /// llena la memoria, y si en la cabecera no queda sitio para la firma la escribe encima del código.
    static func porQueNoSeFirma(_ d: Data) -> String?
    {
        guard let trozos = Self.arquitecturas(d) else { return "no es un programa de iPhone" }
        for t in trozos
        {
            let a = t.lowerBound, de64 = d.u32(a) == 0xfeed_facf
            guard let cuantas = d.u32(a + 16), let ocupan = d.u32(a + 20) else { return "está cortado" }
            let (primera, fin) = (a + (de64 ? 32 : 28), a + (de64 ? 32 : 28) + Int(ocupan))
            guard fin <= t.upperBound, Int(cuantas) * 8 <= Int(ocupan) else { return "su cabecera no cuadra" }
            
            var (en, ultimo, firma, codigo): (Int, Range<Int>?, Range<Int>?, Int) = (primera, nil, nil, t.count)
            for _ in 0 ..< cuantas
            {
                guard let orden = d.u32(en), let largo = d.u32(en + 4), largo >= 8, en + Int(largo) <= fin else { return "su cabecera no cuadra" }
                if orden == 0x19 || orden == 0x1
                {
                    let (cabeza, paso, grande) = orden == 0x19 ? (72, 80, true) : (56, 68, false)
                    guard Int(largo) >= cabeza, let secciones = d.u32(en + (grande ? 64 : 48)), Int(secciones) * paso + cabeza <= Int(largo),
                          let desde = grande ? d.u64(en + 40) : d.u32(en + 32).map(UInt64.init), let ocupa = grande ? d.u64(en + 48) : d.u32(en + 36).map(UInt64.init),
                          desde <= t.count, ocupa <= UInt64(t.count) - desde
                    else { return "una de sus partes se sale del archivo" }
                    if d.palabra(en + 8, tope: 16) == "__LINKEDIT" { ultimo = Int(desde) ..< Int(desde + ocupa) }
                    for i in 0 ..< Int(secciones)
                    {
                        let suya = Int(d.u32(en + cabeza + i * paso + (grande ? 48 : 40)) ?? 0)
                        if suya > 0 { codigo = min(codigo, suya) }
                    }
                }
                else if orden == 0x1d
                {
                    guard largo >= 16, let desde = d.u32(en + 8), let ocupa = d.u32(en + 12), Int(desde) + Int(ocupa) <= t.count else { return "su firma se sale del archivo" }
                    firma = Int(desde) ..< Int(desde) + Int(ocupa)
                }
                en += Int(largo)
            }
            if let firma, let ultimo, firma.lowerBound < ultimo.lowerBound || firma.upperBound > ultimo.upperBound { return "su firma no está donde debe" }
            if firma == nil, fin - a + 16 > codigo { return "en su cabecera no queda sitio para la firma" }
        }
        return nil
    }
    
    static func resumir(_ x: some DataProtocol, tipo: UInt8) -> Data
    {
        switch tipo
        {
        case 1: return Data(Insecure.SHA1.hash(data: x))
        case 3: return Data(SHA256.hash(data: x)).prefix(20)
        case 4: return Data(SHA384.hash(data: x))
        default: return Data(SHA256.hash(data: x))
        }
    }
    
    /// Los grupos (`group.…`) escritos tal cual dentro de un programa. Son un indicio de que los usa, no una prueba.
    static func gruposEscritos(en d: Data) -> [String]
    {
        func deNombre(_ c: UInt8) -> Bool { (48...57).contains(c) || (65...90).contains(c) || (97...122).contains(c) || c == 45 || c == 95 }
        let marca = Data("group.".utf8)
        var salen: Set<String> = []
        var desde = d.startIndex
        while salen.count < 12, let r = d.range(of: marca, in: desde ..< d.endIndex)
        {
            desde = r.upperBound
            if r.lowerBound > d.startIndex, deNombre(d[r.lowerBound - 1]) || d[r.lowerBound - 1] == 46 { continue }
            let nombre = d[r.lowerBound...].prefix(140).prefix { deNombre($0) || $0 == 46 }
            let texto = String(decoding: nombre, as: UTF8.self).trimmingCharacters(in: ["."])
            let resto = texto.dropFirst(6)
            if resto.contains("."), resto.split(separator: ".", omittingEmptySubsequences: false).allSatisfy({ !$0.isEmpty }), texto.count <= 120 { salen.insert(texto) }
        }
        return salen.sorted()
    }
}
