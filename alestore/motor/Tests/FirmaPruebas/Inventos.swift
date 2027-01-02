import Foundation

// Programas y ZIP hechos a mano, para poder hacerlos mal. Los usan las pruebas del motor y las del banco de flujo.

/// Números escritos del byte menor al mayor, y al revés en la tabla de un programa de varias arquitecturas.
private func u16(_ x: Int) -> Data { Data((0 ..< 2).map { UInt8(truncatingIfNeeded: x >> ($0 * 8)) }) }
private func u32(_ x: Int) -> Data { Data((0 ..< 4).map { UInt8(truncatingIfNeeded: x >> ($0 * 8)) }) }
private func u64(_ x: Int) -> Data { Data((0 ..< 8).map { UInt8(truncatingIfNeeded: x >> ($0 * 8)) }) }
private func alReves(_ x: Int) -> Data { Data(u32(x).reversed()) }
private func junta(_ x: [Data]) -> Data { x.reduce(into: Data()) { $0.append($1) } }
private func relleno(_ x: Data, _ n: Int) -> Data { junta([x, Data(count: max(n - x.count, 0))]) }
private func texto(_ x: String) -> Data { Data(x.utf8) }

/// Un programa con lo justo para que un iPhone lo lea y para que se pueda firmar: su código, su final y las órdenes que se pidan.
struct ProgramaInventado
{
    static let arm64 = (0x0100_000c, 0), x86 = (0x0100_0007, 3)
    
    var cpu = Self.arm64
    /// 2 es un programa y 6 una biblioteca.
    var clase = 6
    /// 2 es iPhone. Nada: no lo dice.
    var plataforma: Int? = 2
    var minimo = (15, 0)
    var cifrado = false
    var bibliotecas: [(ruta: String, opcional: Bool)] = []
    var rutas: [String] = []
    var codigo = texto("codigo inventado")
    
    var bytes: Data
    {
        let hoja = 0x4000
        func palabra(_ orden: Int, _ fijo: Data, _ x: String) -> Data
        {
            let largo = (8 + fijo.count + x.utf8.count + 8) / 8 * 8
            return relleno(junta([u32(orden), u32(largo), fijo, texto(x)]), largo)
        }
        func segmento(_ nombre: String, _ desde: Int, _ mide: Int, _ seccion: Data = Data()) -> Data
        {
            let cuerpo = [u64(0x1_0000_0000 + desde), u64(hoja), u64(desde), u64(mide), u32(5), u32(5), u32(seccion.isEmpty ? 0 : 1), u32(0), seccion]
            return junta([u32(0x19), u32(72 + seccion.count), relleno(texto(nombre), 16)] + cuerpo)
        }
        let seccion = junta([relleno(texto("__text"), 16), relleno(texto("__TEXT"), 16), u64(0x1_0000_1000), u64(self.codigo.count), u32(0x1000), Data(count: 28)])
        var ordenes = [segmento("__TEXT", 0, hoja, seccion), segmento("__LINKEDIT", hoja, 16)]
        if let x = self.plataforma { ordenes.append(junta([u32(0x32), u32(24), u32(x), u32(self.minimo.0 << 16 | self.minimo.1 << 8), u32(0), u32(0)])) }
        if self.cifrado { ordenes.append(junta([u32(0x2c), u32(24), u32(0x1000), u32(16), u32(1), u32(0)])) }
        for x in self.bibliotecas { ordenes.append(palabra(x.opcional ? 0x8000_0018 : 0xc, junta([u32(24), Data(count: 12)]), x.ruta)) }
        for x in self.rutas { ordenes.append(palabra(0x8000_001c, u32(12), x)) }
        
        let todas = junta(ordenes)
        let cabecera = junta([u32(0xfeed_facf), u32(self.cpu.0), u32(self.cpu.1), u32(self.clase), u32(ordenes.count), u32(todas.count), u32(0), u32(0)])
        return relleno(junta([relleno(junta([cabecera, todas]), 0x1000), self.codigo]), hoja + 16)
    }
    
    /// Uno de varias arquitecturas. `alineado`: el exponente que dice cada una.
    static func juntos(_ trozos: [ProgramaInventado], alineado: Int = 14) -> Data
    {
        var (tabla, cuerpo) = (junta([alReves(0xcafe_babe), alReves(trozos.count)]), Data())
        for x in trozos
        {
            let b = x.bytes
            tabla = junta([tabla, alReves(x.cpu.0), alReves(x.cpu.1), alReves(0x4000 + cuerpo.count), alReves(b.count), alReves(alineado)])
            cuerpo = junta([cuerpo, relleno(b, (b.count + 0x3fff) / 0x4000 * 0x4000)])
        }
        return junta([relleno(tabla, 0x4000), cuerpo])
    }
}

/// Un ZIP escrito byte a byte. Lo que no se diga sale bien.
struct ZipInventado
{
    struct Entrada
    {
        var nombre: Data
        var datos: Data
        var modo: Int
        var metodo = 0
        var banderas = 0
        /// Lo que dice medir, si no es la verdad.
        var mide: Int?
        var comprimido: Int?
        var suma: UInt32?
        /// Lo que dice delante de sus datos, si no es lo del índice.
        var nombreDelante: Data?
        var mideDelante: Int?
        /// Dónde dice empezar, si no es donde está.
        var cabecera: Int?
        
        init(_ nombre: String, _ datos: Data, modo: Int? = nil)
        {
            (self.nombre, self.datos) = (texto(nombre), datos)
            self.modo = modo ?? (nombre.hasSuffix("/") ? 0o040755 : 0o100644)
        }
        init(_ nombre: String, _ datos: String = "") { self.init(nombre, texto(datos)) }
        
        static func enlace(_ nombre: String, a destino: String) -> Self { Self(nombre, texto(destino), modo: 0o120777) }
    }
    
    var entradas: [Entrada]
    /// Cuántas dice traer, si no es la verdad.
    var dice: Int?
    /// Escribe los números de cada archivo y los del final en su registro de 64 bits, como los de más de 4 GB.
    var grande = false
    /// Quita bytes del final del índice.
    var corta = 0
    var comentario = Data()
    
    init(_ entradas: [Entrada]) { self.entradas = entradas }
    init(_ entradas: Entrada...) { self.entradas = entradas }
    
    static let info = "<?xml version=\"1.0\"?><plist version=\"1.0\"><dict><key>CFBundleIdentifier</key><string>com.prueba.app</string><key>CFBundleExecutable</key><string>A</string></dict></plist>"
    
    /// Una app con lo mínimo, y lo que se le añada.
    static func app(_ mas: Entrada...) -> Self
    {
        return Self([Entrada("Payload/"), Entrada("Payload/A.app/"), Entrada("Payload/A.app/Info.plist", Self.info), Entrada("Payload/A.app/A", ProgramaInventado(clase: 2).bytes, modo: 0o100755)] + mas)
    }
    
    // por partes: entera, el Swift de los Mac no termina de averiguar sus tipos
    private static let tabla: [UInt32] = (0 ..< 256).map { (n: UInt32) -> UInt32 in
        var x = n
        for _ in 0 ..< 8 { x = x & 1 == 1 ? (x >> 1) ^ 0xedb8_8320 : x >> 1 }
        return x
    }
    static func crc(_ d: Data) -> UInt32
    {
        var x: UInt32 = ~0
        for b in d { x = Self.tabla[Int((x ^ UInt32(b)) & 0xff)] ^ (x >> 8) }
        return ~x
    }
    
    var bytes: Data
    {
        var (sale, indice) = (Data(), Data())
        let corto = { (n: Int) in u32(self.grande ? 0xffff_ffff : n) }
        for x in self.entradas
        {
            let (suma, mide, comprimido) = (Int(x.suma ?? Self.crc(x.datos)), x.mide ?? x.datos.count, x.comprimido ?? x.datos.count)
            let (sitio, nombre) = (x.cabecera ?? sale.count, x.nombreDelante ?? x.nombre)
            let largoDelante = self.grande ? junta([u16(1), u16(16), u64(mide), u64(comprimido)]) : Data()
            sale.append(junta([u32(0x0403_4b50), u16(20), u16(x.banderas), u16(x.metodo), u32(0), u32(suma), corto(comprimido), corto(x.mideDelante ?? mide), u16(nombre.count), u16(largoDelante.count), nombre, largoDelante, x.datos]))
            let largo = self.grande ? junta([u16(1), u16(24), u64(mide), u64(comprimido), u64(sitio)]) : Data()
            indice.append(junta([u32(0x0201_4b50), u16(3 << 8 | 20), u16(20), u16(x.banderas), u16(x.metodo), u32(0), u32(suma), corto(comprimido), corto(mide), u16(x.nombre.count), u16(largo.count)]))
            indice.append(junta([u16(0), u16(0), u16(0), u32(x.modo << 16), corto(sitio), x.nombre, largo]))
        }
        indice = Data(indice.dropLast(self.corta))
        let (cuantas, empieza) = (self.dice ?? self.entradas.count, sale.count)
        sale.append(indice)
        if self.grande
        {
            let final64 = sale.count
            sale.append(junta([u32(0x0606_4b50), u64(44), u16(45), u16(45), u32(0), u32(0), u64(cuantas), u64(cuantas), u64(indice.count), u64(empieza)]))
            sale.append(junta([u32(0x0706_4b50), u32(0), u64(final64), u32(1)]))
        }
        let n = u16(self.grande ? 0xffff : cuantas)
        sale.append(junta([u32(0x0605_4b50), u32(0), n, n, corto(indice.count), corto(empieza), u16(self.comentario.count), self.comentario]))
        return sale
    }
}
