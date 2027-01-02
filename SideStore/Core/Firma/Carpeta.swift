//
//  Carpeta.swift
//  AleStore
//

import Foundation
#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif

// Cómo se recorre y se lee una app abierta. Una trae decenas de miles de archivos, y firmarla los mira varias veces: aquí cada vuelta cuesta lo justo.

extension String
{
    /// Las partes de una ruta de dentro de una app: su carpeta, su nombre y el final del nombre. La barra se busca por bytes, como la busca el sistema.
    var carpeta: String { self.utf8.lastIndex(of: UInt8(ascii: "/")).map { String(decoding: self.utf8[..<$0], as: UTF8.self) } ?? "" }
    var nombre: String { self.utf8.lastIndex(of: UInt8(ascii: "/")).map { String(decoding: self.utf8[self.utf8.index(after: $0)...], as: UTF8.self) } ?? self }
    var tipo: String { self.punto.map { String(self.nombre[$0...].dropFirst()) } ?? "" }
    var sinTipo: String { self.punto.map { String(self.nombre[..<$0]) } ?? self.nombre }
    
    /// Dónde empieza el final del nombre. Uno que empieza por un punto es un oculto, no un final.
    private var punto: String.Index?
    {
        let x = self.nombre
        return x.lastIndex(of: ".").flatMap { $0 == x.startIndex ? nil : $0 }
    }
}

extension Firma
{
    /// Lo que hay dentro de una carpeta, como rutas desde ella y en orden. Un enlace cuenta como archivo y no se sigue. Comparar rutas enteras falla en un
    /// iPhone: /var y /private/var son la misma carpeta y cada llamada contesta con una de las dos.
    static func contenido(de carpeta: URL) -> (archivos: [String], carpetas: [String])
    {
        let raiz = carpeta.path, sitioDelNombre = MemoryLayout<dirent>.offset(of: \dirent.d_name)!
        var (archivos, carpetas, porVer): ([String], [String], [String]) = ([], [], [""])
        while let esta = porVer.popLast()
        {
            guard let d = opendir(esta.isEmpty ? raiz : raiz + "/" + esta) else { continue }
            defer { closedir(d) }
            while let x = readdir(d)
            {
                let nombre = String(cString: (UnsafeRawPointer(x) + sitioDelNombre).assumingMemoryBound(to: CChar.self))
                if nombre == "." || nombre == ".." { continue }
                let ruta = esta.isEmpty ? nombre : esta + "/" + nombre
                var esCarpeta = Int(x.pointee.d_type) == Int(DT_DIR)
                if Int(x.pointee.d_type) == Int(DT_UNKNOWN) // hay discos que no lo dicen al listar
                {
                    var s = stat()
                    esCarpeta = lstat(raiz + "/" + ruta, &s) == 0 && s.st_mode & S_IFMT == S_IFDIR
                }
                if esCarpeta { carpetas.append(ruta); porVer.append(ruta) } else { archivos.append(ruta) }
            }
        }
        return (Self.enOrden(archivos), Self.enOrden(carpetas))
    }
    
    static func archivos(de carpeta: URL) -> [String] { Self.contenido(de: carpeta).archivos }
    
    /// Por sus bytes, como los ordena la tienda.
    static func enOrden(_ x: [String]) -> [String] { x.sorted(by: Self.vaAntes) }
    
    static func vaAntes(_ a: String, _ b: String) -> Bool
    {
        var (a, b) = (a, b)
        return a.withUTF8 { p in
            b.withUTF8 { q in
                guard let x = p.baseAddress, let y = q.baseAddress else { return p.count < q.count }
                let r = memcmp(x, y, min(p.count, q.count))
                return r == 0 ? p.count < q.count : r < 0
            }
        }
    }
    
    /// De una lista en orden, lo que está dentro de una carpeta, como rutas desde ella. Va todo seguido: se busca por mitades y no uno por uno.
    static func dentro(de carpeta: String, _ lista: [String]) -> [String]
    {
        if carpeta.isEmpty { return lista }
        let suya = carpeta + "/"
        var (a, b) = (0, lista.count)
        while a < b
        {
            let medio = (a + b) / 2
            if Self.vaAntes(lista[medio], suya) { a = medio + 1 } else { b = medio }
        }
        return lista[a...].prefix { $0.utf8.starts(with: suya.utf8) }.map { String(decoding: $0.utf8.dropFirst(suya.utf8.count), as: UTF8.self) }
    }
    
    /// Cómo se lee un archivo grande: sin traerlo entero a la memoria. Así, cambiarle un byte al `Data` sin copiarlo antes cierra la app. Linux solo lo
    /// hace si se le exige, y sin eso sus pruebas no lo verían.
    #if canImport(Darwin)
    static let sinTraerlo: Data.ReadingOptions = .mappedIfSafe
    #else
    static let sinTraerlo: Data.ReadingOptions = .alwaysMapped
    #endif
    
    static func leer(_ carpeta: URL, _ ruta: String) -> Data?
    {
        return try? Data(contentsOf: carpeta.appendingPathComponent(ruta), options: Self.sinTraerlo)
    }
    
    /// ¿Empieza este archivo como un programa? Se mira en todos los de la app, y no hace falta leer más que el principio.
    static func pareceUnPrograma(_ ruta: String) -> Bool
    {
        let x = open(ruta, O_RDONLY)
        guard x >= 0 else { return false }
        defer { close(x) }
        var b = [UInt8](repeating: 0, count: 8)
        let n = read(x, &b, 8)
        return Programa.pareceUno(Data(b.prefix(max(n, 0))))
    }
    
    /// Hace lo mismo con muchos archivos, tantos a la vez como procesadores haya. De quinientos en quinientos, para poder ir diciendo cuánto falta.
    static func aLaVez<T: Sendable>(_ cuantos: Int, avance: (Double) -> Void = { _ in }, _ hacer: @Sendable (Int) -> T) -> [T]
    {
        var salen: [T] = []
        while salen.count < cuantos
        {
            let desde = salen.count
            var tanda = [T?](repeating: nil, count: min(500, cuantos - desde))
            tanda.withUnsafeMutableBufferPointer { b in
                nonisolated(unsafe) let b = b // cada uno escribe solo en su sitio
                DispatchQueue.concurrentPerform(iterations: b.count) { b[$0] = hacer(desde + $0) }
            }
            salen += tanda.compactMap { $0 }
            avance(Double(salen.count) / Double(cuantos))
        }
        return salen
    }
    
    /// Lee un archivo de principio a fin sin tenerlo entero en memoria. Falso si no se pudo.
    static func recorrer(_ ruta: String, _ ver: (UnsafeRawBufferPointer) -> Void) -> Bool
    {
        var s = stat()
        let x = open(ruta, O_RDONLY)
        guard x >= 0 else { return false }
        defer { close(x) }
        guard fstat(x, &s) == 0, s.st_mode & S_IFMT != S_IFDIR else { return false }
        return withUnsafeTemporaryAllocation(byteCount: min(1 << 20, max(Int(s.st_size), 1)), alignment: 16) { b in
            while true
            {
                let n = read(x, b.baseAddress!, b.count)
                if n < 0 { return false }
                if n == 0 { return true }
                ver(UnsafeRawBufferPointer(rebasing: b[..<n]))
            }
        }
    }
    
    /// El SHA-256 de un archivo. Nada si no se deja leer.
    static func sha256(_ ruta: String) -> Data?
    {
        var suma = SHA256()
        return Self.recorrer(ruta) { suma.update(bufferPointer: $0) } ? Data(suma.finalize()) : nil
    }
    
    /// La huella de una carpeta: qué archivos trae y qué lleva dentro cada uno, también los ocultos. Dos que solo se distinguen en un byte tienen distinta
    /// huella. Nada si algo no se deja leer. `menos`: nombres que no cuentan.
    static func huella(carpeta: URL, menos: Set<String> = []) -> String?
    {
        let archivos = Self.archivos(de: carpeta).filter { !menos.contains($0.nombre) }, raiz = carpeta.path + "/"
        var suma = SHA256()
        for (x, suya) in zip(archivos, Self.aLaVez(archivos.count) { Self.sha256(raiz + archivos[$0]) })
        {
            guard let suya else { return nil }
            suma.update(data: Data(x.utf8) + [0])
            suma.update(data: suya)
        }
        return suma.finalize().hex
    }
    
    /// ¿Son el mismo archivo, byte por byte? Nada si alguno no se deja leer. Va por trozos: un juego trae archivos de varios GB, y con los dos enteros a la
    /// vez no caben en lo que un iPhone le deja a una app.
    static func sonIguales(_ a: String, _ b: String) -> Bool?
    {
        let (x, y) = (open(a, O_RDONLY), open(b, O_RDONLY))
        defer
        {
            if x >= 0 { close(x) }
            if y >= 0 { close(y) }
        }
        var (s, t) = (stat(), stat())
        guard x >= 0, y >= 0, fstat(x, &s) == 0, fstat(y, &t) == 0 else { return nil }
        guard s.st_size == t.st_size else { return false }
        
        let trozo = min(1 << 20, Int(s.st_size) + 1)
        return withUnsafeTemporaryAllocation(byteCount: trozo * 2, alignment: 16) { b -> Bool? in
            let (p, q) = (b.baseAddress!, b.baseAddress! + trozo)
            func llenar(_ de: Int32, _ en: UnsafeMutableRawPointer) -> Int?
            {
                var n = 0
                while n < trozo
                {
                    let leidos = read(de, en + n, trozo - n)
                    if leidos < 0 { return nil }
                    if leidos == 0 { break }
                    n += leidos
                }
                return n
            }
            while true
            {
                guard let n = llenar(x, p), let m = llenar(y, q) else { return nil }
                if n != m || memcmp(p, q, n) != 0 { return false }
                if n < trozo { return true }
            }
        }
    }
}
