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
        /// Una biblioteca que pide al abrirse. Sin una opcional, abre igual.
        struct Biblioteca: Equatable, Sendable
        {
            var ruta: String
            var opcional: Bool
        }
        /// Lo que dice la cabecera de cada arquitectura.
        struct Cabecera: Equatable, Sendable
        {
            var cpu: String
            /// Para qué aparatos se compiló y desde qué versión. Los programas viejos pueden no decirlo.
            var plataformas: Set<UInt32> = []
            var minimo: String?
            /// La App Store cifra lo que vende: ese código solo lo abre el iPhone de quien lo compró.
            var cifrado = false
            var bibliotecas: [Biblioteca] = []
            /// Dónde buscar las que empiezan por `@rpath`.
            var rutas: [String] = []
        }
        
        var arquitecturas: Set<String> { Set(self.cabeceras.map(\.cpu)) }
        var cabeceras: [Cabecera] = []
        var firmado = false
        var identificador = ""
        var equipo: String?
        var cdhash = ""
        var version: UInt32 = 0
        var resumen = ""
        var local = false
        var principal = false
        var permisos: [String: Valor]?
        /// Sus permisos agotarían la memoria de quien los abra.
        var permisosPeligrosos = false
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
        
        /// ¿Empieza como un programa de iPhone? Bastan sus ocho primeros bytes. Un .class de Java empieza igual que uno de varias arquitecturas, pero donde
        /// ese dice cuántas trae, el de Java dice su versión, que va por encima de 44.
        static func pareceUno(_ cabeza: Data) -> Bool
        {
            guard let marca = cabeza.u32(0, grande: true) else { return false }
            return marca == 0xcafe_babe ? cabeza.u32(4, grande: true).map { $0 < 45 } ?? false : marca == 0xcffa_edfe || marca == 0xcefa_edfe
        }
        
        /// ¿Es una biblioteca para compilar (un `.a`)? La de varias arquitecturas empieza como un programa, y es un archivo de datos más.
        static func esParaCompilar(_ d: Data) -> Bool
        {
            guard d.u32(0, grande: true) == 0xcafe_babe, let cuantas = d.u32(4, grande: true), (1...16).contains(cuantas) else { return false }
            return (0 ..< Int(cuantas)).allSatisfy { d.u32(16 + $0 * 20, grande: true).flatMap { d.u32(Int($0), grande: true) } == 0x213c_6172 } // «!<ar»
        }
        
        /// Uno que tendría que estar y no está, o que no se puede leer. Cuenta como parte, sin firma: callarlo sería darlo por bueno.
        static let ausente = Programa()
        private init() {}
        
        /// `resumir`: hacer el resumen de su código. Hay que leerlo entero, y para saber qué es no hace falta.
        init?(_ datos: Data, comprobar: Bool, resumir: Bool = true)
        {
            guard let trozos = Self.arquitecturas(datos) else { return nil }
            var (suma, sinFirma) = (SHA256(), false)
            for t in trozos
            {
                guard let m = Macho(datos, t) else { return nil }
                self.cabeceras.append(m.cabecera)
                if resumir { m.sumarSecciones(a: &suma) }
                guard let firma = m.firma else { sinFirma = true; continue }
                // cada lector se quedaría con una distinta
                if m.variasFirmas { self.alterar("trae dos firmas en su cabecera") }
                self.leer(firma, de: datos, t, comprobar: comprobar)
            }
            if self.firmado, sinFirma { self.alterar("una de sus arquitecturas no lleva firma") }
            if !comprobar { self.alterado = nil }
            if resumir { self.contenido = suma.finalize().hex }
        }
        
        /// La cabecera con que lo abre un iPhone. Nada si no trae código para uno.
        var delIphone: Cabecera? { self.cabeceras.first { $0.cpu == "arm64" } ?? self.cabeceras.first { $0.cpu == "arm64e" } }
        
        /// Se queda el primer porqué: lo demás suele venir de lo mismo.
        private mutating func alterar(_ porque: String?) { self.alterado = self.alterado ?? porque }
        
        private mutating func leer(_ firma: Range<Int>, de datos: Data, _ trozo: Range<Int>, comprobar: Bool)
        {
            self.firmado = true
            let piezas = Self.piezas(datos, firma) ?? [:]
            // el directorio que iOS prefiere: el de resumen más fuerte
            let directorios = piezas.filter { $0.key == 0 || (0x1000...0x1004).contains($0.key) }.sorted { $0.key < $1.key }.compactMap { Directorio($0.value) }
            guard let cd = directorios.max(by: { $0.fuerza < $1.fuerza }) else { self.alterar("los largos de la firma no cuadran"); return }
            let mensaje = piezas[0x10000].flatMap { $0.count > 8 && $0.u32(0, grande: true) == 0xfade_0b01 ? Mensaje(Data($0.dropFirst(8))) : nil }
            // una para un iOS viejo lleva dos directorios, y cada iPhone mira el suyo: lo que digan los dos tiene que cuadrar
            self.sellos += directorios.map { ($0.tipo, $0.casilla(1), $0.casilla(3)) }
            
            if comprobar
            {
                var porque = directorios.contains { $0.codigo != firma.lowerBound - trozo.lowerBound } ? "la firma no cubre el programa entero" : nil
                porque = porque ?? directorios.lazy.compactMap { $0.paginaRota(datos, trozo) }.first
                if porque == nil, cd.banderas & 0x2 == 0 // las firmas locales no traen mensaje
                {
                    porque = mensaje.map { $0.porQueNo(principal: piezas[0] ?? Data(), huellas: directorios.map(\.huella)) } ?? "el mensaje firmado no se puede leer"
                }
                self.alterar(porque)
                // los permisos y los requisitos van dentro de la firma: si su resumen no cuadra, los cambiaron después
                for (casilla, nombre) in [(2, "Requirements"), (5, "Entitlements"), (7, "EntitlementsDer")]
                {
                    if directorios.contains(where: { d in piezas[UInt32(casilla)].map(d.resumir) != d.casilla(casilla) }), !self.casillasRotas.contains(nombre) { self.casillasRotas.append(nombre) }
                }
            }
            
            let permisos = piezas[5].flatMap { $0.count > 8 ? Valor.diccionario(plist: Data($0.dropFirst(8))) : [:] }, enDer = piezas[7].flatMap { Firma.permisos(der: Data($0.dropFirst(8))) }
            let derIgual = enDer != nil && enDer?.permisos == permisos
            if !self.cdhash.isEmpty
            {
                // lo que se dice del programa sale de la primera. Un iPhone elige la suya: si las demás no llevan lo mismo, lo dicho no vale
                if permisos != self.permisos { self.alterar("sus arquitecturas llevan permisos distintos") }
                else if mensaje?.firmante?.der != self.certificado?.der || cd.equipo != self.equipo || (cd.banderas & 0x2 != 0) != self.local { self.alterar("sus arquitecturas no las firmó el mismo") }
                (self.der, self.derIgual) = (self.der && piezas[7] != nil, self.derIgual && derIgual)
                return
            }
            self.identificador = cd.identificador
            self.equipo = cd.equipo
            self.version = cd.version
            self.resumen = cd.nombreDelResumen
            self.local = cd.banderas & 0x2 != 0
            self.principal = cd.segmento & 0x1 != 0
            self.cdhash = cd.huella.hex
            self.permisos = permisos
            self.permisosPeligrosos = permisos == nil && piezas[5].map { !Valor.sana(Data($0.dropFirst(8))) } ?? false
            (self.der, self.derIgual, self.derFormato) = (piezas[7] != nil, derIgual, enDer?.formato ?? "")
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
            guard let desde = d.u32(8 + i * 20 + 8, grande: true), let largo = d.u32(8 + i * 20 + 12, grande: true), let alineado = d.u32(8 + i * 20 + 16, grande: true),
                  Int(desde) + Int(largo) <= d.count, let suya = d.u32(Int(desde), grande: true), suya == 0xcffa_edfe || suya == 0xcefa_edfe,
                  // las herramientas de Apple no pasan de 15, y quien firma usa este número para dividir: con uno imposible se cae
                  alineado <= 15
            else { return nil }
            salen.append(Int(desde) ..< Int(desde) + Int(largo))
        }
        // dos arquitecturas en los mismos bytes: iOS tampoco lo admite
        let enOrden = salen.sorted { $0.lowerBound < $1.lowerBound }
        return zip(enOrden, enOrden.dropFirst()).contains { $1.lowerBound < $0.upperBound } ? nil : salen
    }
    
    /// Las piezas de una firma, por su casilla. Con una repetida no vale: cada lector se quedaría con una distinta.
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
            guard salen.updateValue(Data(d[i ..< i + Int(largo)]), forKey: casilla) == nil else { return nil }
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
        private(set) var cabecera: Cabecera
        private(set) var firma: Range<Int>?
        private(set) var variasFirmas = false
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
            case (0x0100_000c, 2): self.cabecera = Cabecera(cpu: "arm64e")
            case (0x0100_000c, _): self.cabecera = Cabecera(cpu: "arm64")
            case (0x0c, 9): self.cabecera = Cabecera(cpu: "armv7")
            case (0x0c, 11): self.cabecera = Cabecera(cpu: "armv7s")
            case (0x0100_0007, _): self.cabecera = Cabecera(cpu: "x86_64")
            case (7, _): self.cabecera = Cabecera(cpu: "i386")
            default: self.cabecera = Cabecera(cpu: "cpu 0x" + String(tipo, radix: 16))
            }
            let version = { (x: UInt32?) in x.map { "\($0 >> 16).\($0 >> 8 & 0xff)" } }
            // las órdenes viejas dicen la plataforma con su propio número: Mac, iPhone, Apple TV y Apple Watch
            let viejas: [UInt32: UInt32] = [0x24: 1, 0x25: 2, 0x2f: 3, 0x30: 4]
            
            var en = a + (de64 ? 32 : 28)
            for _ in 0 ..< min(cuantas, 4096)
            {
                guard let orden = d.u32(en), let largo = d.u32(en + 4), largo >= 8, en + Int(largo) <= trozo.upperBound else { break }
                if orden == 0x1d, let x = d.u32(en + 8), let n = d.u32(en + 12), a + Int(x) + Int(n) <= trozo.upperBound
                {
                    self.variasFirmas = self.firma != nil
                    self.firma = a + Int(x) ..< a + Int(x) + Int(n)
                }
                else if orden == 0x21 || orden == 0x2c, largo >= 20 { self.cabecera.cifrado = self.cabecera.cifrado || d.u32(en + 16) != 0 }
                else if orden == 0x32, largo >= 16
                {
                    self.cabecera.plataformas.insert(d.u32(en + 8) ?? 0)
                    self.cabecera.minimo = version(d.u32(en + 12))
                }
                else if let x = viejas[orden], largo >= 12
                {
                    self.cabecera.plataformas.insert(x)
                    self.cabecera.minimo = version(d.u32(en + 8))
                }
                // una biblioteca que carga, que carga si está, que ofrece como suya, que carga tarde o que carga hacia arriba; y dónde buscarlas
                else if [0xc, 0x8000_0018, 0x8000_001f, 0x20, 0x8000_0023, 0x8000_001c].contains(orden), largo >= 12, let x = d.u32(en + 8), x < largo, let ruta = d.palabra(en + Int(x), tope: Int(largo - x))
                {
                    // desde iOS 18, si es opcional se puede decir también dentro de la orden, tras esta marca
                    let marcada = largo >= 28 && d.u32(en + 12) == 0x1a74_1800 && (d.u32(en + 24) ?? 0) & 1 != 0
                    if orden == 0x8000_001c { self.cabecera.rutas.append(ruta) }
                    else { self.cabecera.bibliotecas.append(Biblioteca(ruta: ruta, opcional: orden == 0x8000_0018 || orden == 0x20 || marcada)) }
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
        // los sitios van escritos en 32 bits, y la firma va detrás de todo
        if d.count > 0xf000_0000 { return "mide más de lo que cabe en un programa" }
        // detrás de la última no hay dónde guardarlos: la firma de cada una la alarga
        if d.u32(0, grande: true) == 0xcafe_babe, d.dropFirst(trozos.map(\.upperBound).max() ?? 0).contains(where: { $0 != 0 }) { return "trae datos detrás de su última arquitectura" }
        do { for t in trozos { _ = try Self.sitio(d, t) } } catch { return error.dice }
        return nil
    }
    
    /// El programa como hay que dárselo al firmador, que corta donde acaba __LINKEDIT o donde empieza la firma vieja. Algunos llevan su contenido pegado detrás:
    /// __LINKEDIT se estira hasta cubrirlo, y la firma nueva va después.
    static func conLoDeDetras(_ d: Data) -> Data
    {
        var sale = d
        func pon(_ x: Int, _ en: Int, _ bytes: Int) { for i in 0 ..< bytes { sale[sale.startIndex + en + i] = UInt8(truncatingIfNeeded: x >> (8 * i)) } }
        for t in Self.arquitecturas(d) ?? []
        {
            guard let s = try? Self.sitio(d, t), s.llevaDetras else { continue }
            if let (en, grande, desde) = s.ultimo
            {
                let suyo = t.count - desde
                pon(suyo, en + (grande ? 48 : 36), grande ? 8 : 4)
                pon((suyo + 0x3fff) / 0x4000 * 0x4000, en + (grande ? 32 : 28), grande ? 8 : 4)
            }
            if let en = s.firma
            {
                pon(t.count, en + 8, 4)
                pon(0, en + 12, 4)
            }
        }
        return sale
    }
    
    private struct NoSeFirma: Error { let dice: String }
    
    /// Dónde están en la cabecera las dos órdenes que cambian al firmar, y si detrás de lo que nombran hay algo de la app.
    private struct Sitio
    {
        var ultimo: (en: Int, grande: Bool, desde: Int)?
        var firma: Int?
        var llevaDetras = false
    }
    
    private static func sitio(_ d: Data, _ t: Range<Int>) throws(NoSeFirma) -> Sitio
    {
        func no(_ x: String) -> NoSeFirma { NoSeFirma(dice: x) }
        let a = t.lowerBound, de64 = d.u32(a) == 0xfeed_facf
        guard let cuantas = d.u32(a + 16), let ocupan = d.u32(a + 20) else { throw no("está cortado") }
        let (primera, fin) = (a + (de64 ? 32 : 28), a + (de64 ? 32 : 28) + Int(ocupan))
        guard fin <= t.upperBound, Int(cuantas) * 8 <= Int(ocupan) else { throw no("su cabecera no cuadra") }
        
        var (sale, en, ultimo, firma, codigo): (Sitio, Int, Range<Int>?, Range<Int>?, Int) = (Sitio(), primera, nil, nil, t.count)
        for _ in 0 ..< cuantas
        {
            guard let orden = d.u32(en), let largo = d.u32(en + 4), largo >= 8, en + Int(largo) <= fin else { throw no("su cabecera no cuadra") }
            if orden == 0x19 || orden == 0x1
            {
                let (cabeza, paso, grande) = orden == 0x19 ? (72, 80, true) : (56, 68, false)
                guard Int(largo) >= cabeza, let secciones = d.u32(en + (grande ? 64 : 48)), Int(secciones) * paso + cabeza <= Int(largo),
                      let desde = grande ? d.u64(en + 40) : d.u32(en + 32).map(UInt64.init), let ocupa = grande ? d.u64(en + 48) : d.u32(en + 36).map(UInt64.init),
                      desde <= t.count, ocupa <= UInt64(t.count) - desde
                else { throw no("una de sus partes se sale del archivo") }
                if d.palabra(en + 8, tope: 16) == "__LINKEDIT" { (ultimo, sale.ultimo) = (Int(desde) ..< Int(desde + ocupa), (en, grande, Int(desde))) }
                for i in 0 ..< Int(secciones)
                {
                    let suya = Int(d.u32(en + cabeza + i * paso + (grande ? 48 : 40)) ?? 0)
                    if suya > 0 { codigo = min(codigo, suya) }
                }
            }
            else if orden == 0x1d
            {
                // cada lector se quedaría con una distinta
                if firma != nil { throw no("trae dos firmas en su cabecera") }
                guard largo >= 16, let desde = d.u32(en + 8), let ocupa = d.u32(en + 12), Int(desde) + Int(ocupa) <= t.count else { throw no("su firma se sale del archivo") }
                (firma, sale.firma) = (Int(desde) ..< Int(desde) + Int(ocupa), en)
            }
            en += Int(largo)
        }
        if let firma, let ultimo, firma.lowerBound < ultimo.lowerBound || firma.upperBound > ultimo.upperBound { throw no("su firma no está donde debe") }
        // lo que se firma acaba donde empieza la firma, o donde acaba lo último que trae: ahí tiene que caber al menos la cabecera
        if firma?.lowerBound ?? ultimo?.upperBound ?? t.count < fin - a { throw no("su firma no está donde debe") }
        if firma == nil, fin - a + 16 > codigo { throw no("en su cabecera no queda sitio para la firma") }
        // el relleno y lo que quedó de otra firma no son de la app
        let resto = d[(d.startIndex + a + (firma?.upperBound ?? ultimo?.upperBound ?? t.count)) ..< (d.startIndex + t.upperBound)].drop { $0 == 0 }
        sale.llevaDetras = !resto.isEmpty && !resto.starts(with: [0xfa, 0xde, 0x0c, 0xc0])
        return sale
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
