//
//  Paquete.swift
//  AleStore
//

import Foundation

// Lo que se mira de un ZIP antes de abrirlo: su índice y la cabecera de cada archivo, sin descomprimir ni escribir nada. Los criterios son los de la
// tienda (alestore/nucleo/src/zipseguro.rs), para que los dos motores contesten lo mismo al mismo archivo.

extension Firma
{
    /// Hasta dónde se acepta un paquete. Cada tope protege de algo distinto, y con los de fábrica cabe cualquier app que un iPhone pueda instalar.
    struct Limites: Equatable, Sendable
    {
        /// Lo que puede medir el archivo: 4 GB. Protege el disco, donde mientras se firma hay varias copias de la app a la vez.
        var maxPaquete: Int64 = 4 << 30
        /// Cuántos archivos y carpetas puede traer: 60.000. Protege la memoria: cada uno ocupa sitio en todas las listas que se hacen después.
        var maxEntradas = 60_000
        /// Lo que puede ocupar abierto, todo junto: 8 GB. Protege el disco.
        var maxDescomprimido: Int64 = 8 << 30
        /// Lo que puede medir uno solo de sus archivos: 2 GB.
        var maxArchivo: Int64 = 2 << 30
        /// Cuántas veces más que comprimido puede ocupar: 200. Una bomba es un archivo pequeño que al abrirse llena el disco.
        var maxProporcion: Int64 = 200
        /// Desde cuánto se mira esa proporción: 256 MB en el conjunto y 64 MB en un archivo suelto. Un silencio o una textura lisa de menos se inflan mil
        /// veces y no son un peligro.
        var proporcionDesde: Int64 = 256 << 20
        var proporcionDeUnoDesde: Int64 = 64 << 20
        /// Lo que puede medir el índice del ZIP: 64 MB. Se lee entero en memoria, y el de 60.000 archivos con nombres largos no pasa de 10.
        var maxIndice: Int64 = 64 << 20
        /// Lo que puede medir una lista de propiedades: 32 MB. También se lee entera; la mayor de una app es la de sus recursos.
        var maxLista: Int64 = 32 << 20
        /// Cuántas veces lo que ocupa abierto tiene que quedar libre: 2. La app abierta, y su copia guardada o el IPA que se manda.
        var vecesLibre: Int64 = 2
        
        init() {}
    }
    
    /// Lo que queda libre en el disco, contando lo que iOS puede soltar solo. Nada si no lo dice.
    static func espacioLibre(en sitio: URL) -> Int64?
    {
        #if os(iOS) || os(macOS)
        if let x = try? sitio.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage, x > 0 { return x }
        #endif
        return ((try? FileManager.default.attributesOfFileSystem(forPath: sitio.path))?[.systemFreeSize] as? NSNumber)?.int64Value
    }
    
    /// Una cantidad de bytes, para decirla.
    static func megas(_ n: Int64) -> String { n < 1 << 20 ? "\(n) bytes" : "\(n >> 20) MB" }
    
    enum Paquete {}
}

extension Firma.Paquete
{
    struct Resumen: Equatable, Sendable
    {
        var entradas = 0
        var comprimido: Int64 = 0
        var descomprimido: Int64 = 0
        /// La carpeta de la app (`Payload/Algo.app`, o `Algo.app` si vino suelta). Vacía si no se pidió que fuera el de una app.
        var app = ""
        var suelta: Bool { !self.app.hasPrefix("Payload/") }
        /// Los enlaces que trae, que al abrirlo se cambian por lo que señalan.
        var enlaces: [String] = []
    }
    
    /// Mira un ZIP sin abrirlo y lanza por qué no se debe abrir. `deApp`: tiene que ser el de una app; el de un respaldo no lo es. `libre`: lo que queda
    /// en el disco, si no hay que preguntárselo al sistema.
    @discardableResult
    static func revisar(_ paquete: URL, limites: Firma.Limites = .init(), deApp: Bool = true, libre: Int64? = nil) throws -> Resumen
    {
        guard let archivo = Archivo(paquete) else { throw Firma.NoSePudo(codigo: "IPA-001", detalle: "No se puede leer \(paquete.lastPathComponent).") }
        if archivo.mide > limites.maxPaquete { throw Self.tope("El archivo mide \(Firma.megas(archivo.mide))", Firma.megas(limites.maxPaquete)) }
        
        let (entradas, indice) = try Self.indice(archivo, limites)
        var r = Resumen(entradas: entradas.count)
        var (archivos, carpetas, apps, sueltas): (Set<String>, Set<String>, Set<String>, Set<String>) = ([], [], [], [])
        var rangos: [Range<Int64>] = []
        var enlaces: [(ruta: [String], destino: String?)] = []
        for x in entradas
        {
            guard let partes = Self.partes(x.nombre, deApp: deApp) else { throw Firma.NoSePudo(codigo: "IPA-008", detalle: "Ruta no permitida: \(x.nombre.prefix(200).debugDescription).") }
            if x.banderas & 1 != 0 { throw Self.roto("Trae archivos con contraseña: \(x.nombre)") }
            guard x.metodo == 0 || x.metodo == 8 else { throw Self.roto("\(x.nombre) usa una compresión que un iPhone no abre (\(x.metodo))") }
            // lo que hay en un respaldo son datos de la app, se llamen como se llamen: no se abren
            let mide = deApp && Self.esLista(partes) ? min(limites.maxArchivo, limites.maxLista) : limites.maxArchivo
            if x.mide > mide { throw Self.tope("\(x.nombre) mide \(Firma.megas(x.mide))", Firma.megas(mide)) }
            if x.metodo == 0, x.mide != x.comprimido { throw Self.roto("\(x.nombre) no mide lo que dice") }
            let veces = x.mide / max(x.comprimido, 1)
            if x.mide > limites.proporcionDeUnoDesde, veces > limites.maxProporcion { throw Self.tope("\(x.nombre) se infla \(veces) veces", "\(limites.maxProporcion)") }
            
            let datos = try Self.datos(de: x, archivo, antesDe: indice)
            rangos.append(x.cabecera ..< datos + x.comprimido)
            r.comprimido += x.comprimido
            r.descomprimido += x.mide
            
            if partes.isEmpty { continue }
            let ruta = partes.joined(separator: "/"), esCarpeta = x.nombre.utf8.last == UInt8(ascii: "/")
            if !esCarpeta, !archivos.insert(ruta).inserted { throw Self.roto("Trae dos archivos con el mismo nombre: \(ruta)") }
            if esCarpeta { carpetas.insert(ruta) }
            // cada carpeta de su camino, hasta una que ya se conozca
            var arriba = partes.dropLast()
            while !arriba.isEmpty, carpetas.insert(arriba.joined(separator: "/")).inserted { arriba = arriba.dropLast() }
            
            let suyas = esCarpeta ? partes.count : partes.count - 1
            if suyas > 1, partes[0] == "Payload", partes[1].utf8.suffix(4).elementsEqual(".app".utf8) { apps.insert("Payload/" + partes[1]) }
            if suyas > 0, partes[0].utf8.suffix(4).elementsEqual(".app".utf8) { sueltas.insert(partes[0]) }
            if x.esEnlace
            {
                guard !esCarpeta, x.mide <= 1024 else { throw Firma.NoSePudo(codigo: "IPA-008", detalle: "\(ruta) es un enlace que no se puede seguir.") }
                // el que viene comprimido no se puede leer sin abrirlo: lo mira quien abre el ZIP, que tampoco deja salir a ninguno
                enlaces.append((partes, x.metodo == 0 ? archivo.leer(datos, Int(x.mide)).map { String(decoding: $0, as: UTF8.self) } : nil))
            }
        }
        
        // en un iPhone, un nombre no puede ser a la vez un archivo y una carpeta
        if let x = archivos.first(where: carpetas.contains) { throw Self.roto("\(x) es a la vez un archivo y una carpeta") }
        // las bombas que usan los mismos bytes para muchos archivos
        rangos.sort { $0.lowerBound < $1.lowerBound }
        if zip(rangos, rangos.dropFirst()).contains(where: { $1.lowerBound < $0.upperBound }) { throw Self.roto("Varios archivos ocupan los mismos bytes") }
        if r.descomprimido > limites.maxDescomprimido { throw Self.tope("Abierto ocupa \(Firma.megas(r.descomprimido))", Firma.megas(limites.maxDescomprimido)) }
        if r.descomprimido > limites.proporcionDesde, r.descomprimido / max(r.comprimido, 1) > limites.maxProporcion
        {
            throw Self.tope("Se infla \(r.descomprimido / max(r.comprimido, 1)) veces", "\(limites.maxProporcion)")
        }
        
        if deApp
        {
            // hay quien comprime la app sin su carpeta Payload. No le falta nada, y al firmarla queda en su sitio
            if apps.isEmpty { apps = sueltas }
            guard apps.count == 1, let app = apps.first else
            {
                throw Firma.NoSePudo(codigo: "IPA-001", detalle: apps.isEmpty ? "No trae Payload/Algo.app." : "Trae \(apps.count) apps y tiene que ser una: \(apps.sorted().prefix(5).joined(separator: ", ")).")
            }
            r.app = app
            guard archivos.contains(r.app + "/Info.plist") else { throw Firma.NoSePudo(codigo: "IPA-001", detalle: "Falta \(r.app)/Info.plist.") }
        }
        for x in enlaces
        {
            // el de una app no sale de ella, y fuera de una app no hay enlaces que valgan
            let ruta = x.ruta.joined(separator: "/"), hondo = deApp ? (r.suelta ? 1 : 2) : 0
            let vale = !deApp || (ruta + "/").hasPrefix(r.app + "/")
            if !vale || x.destino.map({ Self.destino($0, desde: x.ruta, hondo: hondo, deApp: deApp) == nil }) == true
            {
                throw Firma.NoSePudo(codigo: "IPA-008", detalle: "\(ruta) es un enlace que lleva afuera: \((x.destino ?? "").prefix(200).debugDescription).")
            }
            r.enlaces.append(ruta)
        }
        
        try Self.exigirSitio(r.descomprimido, limites: limites, libre: libre)
        return r
    }
    
    /// Que quepan las copias que se van a hacer de algo que ocupa `ocupa`. Sin mirarlo, la falta de sitio se descubre a la mitad.
    static func exigirSitio(_ ocupa: Int64, limites: Firma.Limites = .init(), libre: Int64? = nil) throws
    {
        guard let hay = libre ?? Firma.espacioLibre(en: FileManager.default.temporaryDirectory), hay < ocupa * limites.vecesLibre else { return }
        throw Firma.NoSePudo(codigo: "SIGN-002", detalle: "Hacen falta \(Firma.megas(ocupa * limites.vecesLibre)) y quedan \(Firma.megas(hay)).")
    }
    
    private static func roto(_ x: String) -> Firma.NoSePudo { Firma.NoSePudo(codigo: "IPA-010", detalle: x + ".") }
    private static func tope(_ x: String, _ tope: String) -> Firma.NoSePudo { Firma.NoSePudo(codigo: "IPA-009", detalle: "\(x), y el tope es \(tope).") }
    
    /// Las partes de una ruta dentro del paquete, o nada si se sale de él. Un «./» delante y la barra de una carpeta no cambian a dónde va.
    /// Se parte por bytes, como hace el sistema: para Swift, una barra con una tilde suelta detrás es otra letra, y escondería un «..». Una barra invertida no la
    /// trae ninguna app, pero en el nombre de un archivo de la persona es una letra más (`deApp`: si no es un respaldo).
    static func partes(_ nombre: String, deApp: Bool = true) -> [String]?
    {
        guard !nombre.utf8.contains(0), !deApp || !nombre.utf8.contains(UInt8(ascii: "\\")), nombre.utf8.count <= 1024 else { return nil }
        var partes = nombre.utf8.split(separator: UInt8(ascii: "/"), omittingEmptySubsequences: false).map { String(decoding: $0, as: UTF8.self) }
        while partes.count > 1, partes[0] == "." { partes.removeFirst() }
        if partes.count > 1, partes.last == "" { partes.removeLast() }
        if partes == [""], !nombre.isEmpty, nombre.utf8.first != UInt8(ascii: "/") { return [] } // «./», la propia raíz
        return partes.contains { ["", ".", ".."].contains($0) } ? nil : partes
    }
    
    /// A dónde lleva un enlace, o nada si en algún momento sale de la carpeta en la que tiene que quedarse, que son las `hondo` primeras partes de su ruta.
    /// Tampoco vale el que se contiene a sí mismo: no se acaba nunca.
    static func destino(_ x: String, desde ruta: [String], hondo: Int, deApp: Bool = true) -> [String]?
    {
        guard !x.isEmpty, x.utf8.first != UInt8(ascii: "/"), !x.utf8.contains(0), !deApp || !x.utf8.contains(UInt8(ascii: "\\")) else { return nil }
        var en = Array(ruta.dropLast())
        for parte in x.utf8.split(separator: UInt8(ascii: "/")).map({ String(decoding: $0, as: UTF8.self) }) where parte != "."
        {
            if parte != ".." { en.append(parte) } else if en.count > hondo { en.removeLast() } else { return nil }
        }
        return en.count > hondo && !ruta.starts(with: en) ? en : nil
    }
    
    /// Una lista de propiedades de las que se leen enteras para firmar.
    private static func esLista(_ ruta: [String]) -> Bool { ["Info.plist", "CodeResources", "embedded.mobileprovision"].contains(ruta.last ?? "") }
}

// MARK: - El que se manda

extension Firma.Paquete
{
    /// Cuánto cabe en un ZIP de los de siempre, sin ZIP64: por debajo de 4 GB, con sitio para el índice, y 65.535 entre archivos y carpetas. El que hace la
    /// app para mandar no pasa de ahí: una mayor se manda como carpeta.
    static let maxParaMandar: (bytes: Int64, entradas: Int) = (3900 << 20, 65_000)
    
    /// ¿Cabe esta app en un IPA?
    static func cabe(_ carpeta: URL) -> Bool
    {
        let suya = Self.mide(carpeta)
        return suya.entradas + 2 <= Self.maxParaMandar.entradas && suya.bytes <= Self.maxParaMandar.bytes
    }
    
    /// Lo que ocupa una app abierta, y cuántos archivos y carpetas tiene.
    static func mide(_ carpeta: URL) -> (bytes: Int64, entradas: Int)
    {
        let (archivos, carpetas) = Firma.contenido(de: carpeta)
        let suma = archivos.reduce(into: Int64(0)) { suma, x in
            var s = stat()
            if lstat(carpeta.path + "/" + x, &s) == 0 { suma += Int64(s.st_size) }
        }
        return (suma, archivos.count + carpetas.count)
    }
    
    /// Lo que se manda tiene que ser lo que se revisó: los mismos archivos que hay en la carpeta, byte por byte, y ninguno más ni ninguno menos. El IPA va
    /// sin comprimir, así que se compara sin abrirlo.
    static func comparar(_ ipa: URL, con carpeta: URL) throws
    {
        func noEs(_ x: String) -> Firma.NoSePudo { Firma.NoSePudo(codigo: "VERIFY-003", detalle: "\(ipa.lastPathComponent): \(x).") }
        var limites = Firma.Limites()
        (limites.maxEntradas, limites.maxPaquete) = (Int(UInt16.max), 4 << 30)
        guard let archivo = Archivo(ipa) else { throw noEs("no está") }
        let entradas: [Entrada], indice: Int64
        do { (entradas, indice) = try Self.indice(archivo, limites) } catch let x as Firma.NoSePudo { throw noEs(x.detalle) }
        
        let raiz = "Payload/" + carpeta.lastPathComponent + "/", aqui = carpeta.path + "/"
        let suyos = entradas.filter { $0.nombre.utf8.last != UInt8(ascii: "/") }.sorted { Firma.vaAntes($0.nombre, $1.nombre) }
        let deben = Firma.archivos(de: carpeta)
        guard suyos.map(\.nombre) == deben.map({ raiz + $0 }) else { throw noEs("no trae los mismos archivos que la app que se revisó") }
        if let x = entradas.first(where: { !($0.nombre == "Payload/" || $0.nombre.hasPrefix(raiz)) }) { throw noEs("trae algo de más, \(x.nombre)") }
        
        let distintos = Firma.aLaVez(suyos.count) { i -> String? in
            let x = suyos[i]
            var s = stat()
            guard x.metodo == 0, x.mide == x.comprimido, let desde = try? Self.datos(de: x, archivo, antesDe: indice), lstat(aqui + deben[i], &s) == 0, Int64(s.st_size) == x.mide,
                  // sin su permiso para correr, el programa no abre
                  (x.modo & 0o100 != 0) == (Int(s.st_mode) & 0o100 != 0)
            else { return x.nombre }
            var va = desde
            let iguales = Firma.recorrer(aqui + deben[i]) { b in
                guard va >= 0 else { return }
                va = archivo.leer(va, b.count).map { $0.withUnsafeBytes { memcmp($0.baseAddress!, b.baseAddress!, b.count) } } == 0 ? va + Int64(b.count) : -1
            }
            return iguales && va == desde + x.mide ? nil : x.nombre
        }.compactMap { $0 }
        if let x = distintos.first { throw noEs("\(x) no es el que se revisó" + (distintos.count > 1 ? ", ni otros \(distintos.count - 1)" : "")) }
    }
}

// MARK: - El índice de un ZIP

private extension Firma.Paquete
{
    /// Un archivo que se lee a trozos, sin confiar en ningún largo.
    final class Archivo: Sendable
    {
        private let suyo: Int32
        let mide: Int64
        
        init?(_ url: URL)
        {
            var s = stat()
            let x = open(url.path, O_RDONLY)
            guard x >= 0 else { return nil }
            guard fstat(x, &s) == 0, s.st_mode & S_IFMT == S_IFREG else { close(x); return nil }
            (self.suyo, self.mide) = (x, Int64(s.st_size))
        }
        deinit { close(self.suyo) }
        
        /// Justo esos bytes, o nada. Lo pueden llamar varios a la vez.
        func leer(_ desde: Int64, _ cuantos: Int) -> [UInt8]?
        {
            guard desde >= 0, cuantos >= 0, desde <= self.mide, Int64(cuantos) <= self.mide - desde else { return nil }
            var (b, van) = ([UInt8](repeating: 0, count: cuantos), 0)
            while van < cuantos
            {
                let n = b.withUnsafeMutableBytes { pread(self.suyo, $0.baseAddress! + van, cuantos - van, off_t(desde) + off_t(van)) }
                if n <= 0 { return nil }
                van += n
            }
            return b
        }
    }
    
    struct Entrada
    {
        var nombre: String
        var crudo: [UInt8]
        var banderas: Int
        var metodo: Int
        var suma: Int64
        var comprimido: Int64
        var mide: Int64
        var cabecera: Int64
        var modo: Int
        var esEnlace: Bool { self.modo & 0o170000 == 0o120000 }
    }
    
    /// Lee el índice entero y devuelve también dónde empieza. Lo que no cuadre es un error: quedarse con lo leído hasta ahí instalaría una app a medias.
    static func indice(_ a: Archivo, _ limites: Firma.Limites) throws -> (entradas: [Entrada], empieza: Int64)
    {
        // el final lleva un comentario detrás, de hasta 64 KB
        let cola = Int(min(a.mide, 22 + 65_535)), base = a.mide - Int64(cola)
        guard let b = a.leer(base, cola), b.count >= 22 else { throw Self.roto("No es un ZIP") }
        guard let fin = stride(from: b.count - 22, through: 0, by: -1).first(where: { b.n32($0) == 0x0605_4b50 && $0 + 22 + Int(b.n16($0 + 20)) <= b.count }) else { throw Self.roto("Le falta el final") }
        var (total, mide, empieza) = (b.n16(fin + 10), b.n32(fin + 12), b.n32(fin + 16))
        var hasta = base + Int64(fin)
        
        // ZIP64: con más de 4 GB o de 65.535 archivos, los números de verdad van en otro registro, que se busca por uno que hay justo antes del final
        if let guia = a.leer(hasta - 20, 20), guia.n32(0) == 0x0706_4b50
        {
            guard let sitio = guia.n64(8), let c = a.leer(sitio, 56), c.n32(0) == 0x0606_4b50, sitio + 56 <= hasta - 20,
                  let total64 = c.n64(32), let mide64 = c.n64(40), let empieza64 = c.n64(48), c.n64(24) == total64,
                  // lo que cabe en el final de siempre tiene que decir lo mismo: si no, cada lector vería un paquete distinto
                  [(total, total64, 0xffff), (mide, mide64, 0xffff_ffff), (empieza, empieza64, 0xffff_ffff)].allSatisfy({ $0.0 == $0.2 || $0.0 == $0.1 })
            else { throw Self.roto("Su final no cuadra") }
            (total, mide, empieza, hasta) = (total64, mide64, empieza64, sitio)
        }
        else if b.n16(fin + 4) != 0 || b.n16(fin + 6) != 0 || b.n16(fin + 8) != total { throw Self.roto("Es un trozo de un ZIP partido") }
        
        if total > Int64(limites.maxEntradas) { throw Self.tope("Trae \(total) archivos", "\(limites.maxEntradas)") }
        if mide > limites.maxIndice { throw Self.tope("Su índice mide \(Firma.megas(mide))", Firma.megas(limites.maxIndice)) }
        guard empieza <= hasta, mide <= hasta - empieza, let d = a.leer(empieza, Int(mide)) else { throw Self.roto("Su índice se sale del archivo") }
        
        var (salen, en): ([Entrada], Int) = ([], 0)
        salen.reserveCapacity(Int(total))
        while en < d.count
        {
            guard Int64(salen.count) < total else { throw Self.roto("Dice traer \(total) archivos y trae más") }
            guard en + 46 <= d.count, d.n32(en) == 0x0201_4b50 else { throw Self.roto("Su índice está cortado") }
            let (nombre, extra, nota) = (Int(d.n16(en + 28)), Int(d.n16(en + 30)), Int(d.n16(en + 32)))
            guard en + 46 + nombre + extra + nota <= d.count else { throw Self.roto("Su índice está cortado") }
            let crudo = Array(d[(en + 46) ..< (en + 46 + nombre)])
            var x = Entrada(nombre: Self.texto(crudo), crudo: crudo, banderas: Int(d.n16(en + 8)), metodo: Int(d.n16(en + 10)), suma: d.n32(en + 16),
                            comprimido: d.n32(en + 20), mide: d.n32(en + 24), cabecera: d.n32(en + 42), modo: Int(d.n32(en + 38) >> 16))
            guard Self.grandes(&x, d, (en + 46 + nombre) ..< (en + 46 + nombre + extra)) else { throw Self.roto("\(x.nombre) no dice cuánto mide") }
            salen.append(x)
            en += 46 + nombre + extra + nota
        }
        guard Int64(salen.count) == total, !salen.isEmpty else { throw Self.roto(salen.isEmpty ? "Está vacío" : "Dice traer \(total) archivos y trae \(salen.count)") }
        return (salen, empieza)
    }
    
    /// En ZIP64, los números que no caben en 32 bits van en un campo aparte, en este orden y solo los que hacen falta.
    static func grandes(_ x: inout Entrada, _ d: [UInt8], _ extra: Range<Int>) -> Bool
    {
        let lleno: Int64 = 0xffff_ffff
        guard x.mide == lleno || x.comprimido == lleno || x.cabecera == lleno else { return true }
        var en = extra.lowerBound
        while en + 4 <= extra.upperBound
        {
            let (id, largo) = (d.n16(en), Int(d.n16(en + 2)))
            guard en + 4 + largo <= extra.upperBound else { return false }
            if id != 1 { en += 4 + largo; continue }
            var va = en + 4
            let hasta = va + largo
            func siguiente(_ y: inout Int64) -> Bool
            {
                guard y == lleno else { return true }
                guard va + 8 <= hasta, let n = d.n64(va) else { return false }
                (y, va) = (n, va + 8)
                return true
            }
            return siguiente(&x.mide) && siguiente(&x.comprimido) && siguiente(&x.cabecera)
        }
        return false
    }
    
    /// Dónde empiezan los datos de un archivo. Lo que dice de sí mismo delante de ellos tiene que ser lo que dice el índice: hay lectores que miran una
    /// cosa y lectores que miran la otra.
    static func datos(de x: Entrada, _ a: Archivo, antesDe indice: Int64) throws -> Int64
    {
        guard x.cabecera < indice, let b = a.leer(x.cabecera, 30 + x.crudo.count), b.n32(0) == 0x0403_4b50, b[30...].elementsEqual(x.crudo), Int(b.n16(26)) == x.crudo.count,
              Int(b.n16(8)) == x.metodo, (Int(b.n16(6)) ^ x.banderas) & 0b1001 == 0
        else { throw Self.roto("La cabecera de \(x.nombre) no es la que dice el índice") }
        // con esta marca, la suma y los largos van detrás de los datos, y aquí en cero
        if x.banderas & 8 == 0
        {
            let (suma, comprimido, mide) = (b.n32(14), b.n32(18), b.n32(22))
            guard suma == x.suma, [(comprimido, x.comprimido), (mide, x.mide)].allSatisfy({ $0.0 == $0.1 || $0.0 == 0xffff_ffff }) else { throw Self.roto("\(x.nombre) no mide lo que dice el índice") }
        }
        let empiezan = x.cabecera + 30 + Int64(x.crudo.count) + b.n16(28)
        guard empiezan <= indice, x.comprimido <= indice - empiezan else { throw Self.roto("\(x.nombre) se sale del archivo") }
        return empiezan
    }
    
    /// Un nombre que no está en UTF-8 lo escribió un Windows viejo con su propia tabla de letras.
    static func texto(_ b: [UInt8]) -> String
    {
        if let x = String(bytes: b, encoding: .utf8) { return x }
        return String(String.UnicodeScalarView(b.map { $0 < 0x80 ? Unicode.Scalar($0) : Self.tabla[Int($0) - 0x80] }))
    }
    private static let tabla = Array("ÇüéâäàåçêëèïîìÄÅÉæÆôöòûùÿÖÜ¢£¥₧ƒáíóúñÑªº¿⌐¬½¼¡«»░▒▓│┤╡╢╖╕╣║╗╝╜╛┐└┴┬├─┼╞╟╚╔╩╦╠═╬╧╨╤╥╙╘╒╓╫╪┘┌█▄▌▐▀αßΓπΣσµτΦΘΩδ∞φε∩≡±≥≤⌠⌡÷≈°∙·√ⁿ²■\u{a0}".unicodeScalars)
}

private extension Array where Element == UInt8
{
    /// Números escritos del byte menor al mayor. Quien llama ya miró que caben.
    func n16(_ i: Int) -> Int64 { Int64(self[i]) | Int64(self[i + 1]) << 8 }
    func n32(_ i: Int) -> Int64 { self.n16(i) | self.n16(i + 2) << 16 }
    /// Nada si no cabe en los que usa el sistema: ningún archivo llega ahí.
    func n64(_ i: Int) -> Int64? { self[i + 7] < 0x80 ? self.n32(i) | self.n32(i + 4) << 32 : nil }
}
