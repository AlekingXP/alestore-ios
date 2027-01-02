import Foundation
import Testing
@testable import Firma

/// Lo que se mira de un ZIP antes de abrirlo. Cada uno va hecho a mano, byte a byte, porque ningún programa normal los hace así de mal.
@Suite struct Paquetes
{
    private typealias Entrada = ZipInventado.Entrada
    
    /// Con qué código se rechaza. Vacío si se acepta.
    private func rechazo(_ x: ZipInventado, deApp: Bool = true, limites: Firma.Limites = .init(), libre: Int64 = 1 << 40) -> String { self.rechazo(x.bytes, deApp: deApp, limites: limites, libre: libre) }
    
    private func rechazo(_ x: Data, deApp: Bool = true, limites: Firma.Limites = .init(), libre: Int64 = 1 << 40) -> String
    {
        let sitio = FileManager.default.temporaryDirectory.appendingPathComponent("zip-\(UUID().uuidString).ipa")
        defer { try? FileManager.default.removeItem(at: sitio) }
        do
        {
            try x.write(to: sitio)
            try Firma.Paquete.revisar(sitio, limites: limites, deApp: deApp, libre: libre)
            return ""
        }
        catch let x as Firma.NoSePudo { return x.codigo }
        catch { return "\(error)" }
    }
    
    private func mira(_ x: ZipInventado, deApp: Bool = true) throws -> Firma.Paquete.Resumen
    {
        let sitio = FileManager.default.temporaryDirectory.appendingPathComponent("zip-\(UUID().uuidString).ipa")
        defer { try? FileManager.default.removeItem(at: sitio) }
        try x.bytes.write(to: sitio)
        return try Firma.Paquete.revisar(sitio, deApp: deApp, libre: 1 << 40)
    }
    
    @Test func unaAppNormalPasa() throws
    {
        let r = try mira(.app(Entrada("Payload/A.app/Cámara.png", "x"), Entrada("Payload/A.app/..raro", "x"), Entrada("Payload/A.app/한국어", "x"), Entrada("iTunesMetadata.plist", "x")))
        #expect(r.app == "Payload/A.app" && r.entradas == 8 && r.enlaces.isEmpty && r.comprimido == r.descomprimido)
        // con un comentario detrás, aunque dentro lleve la marca del final
        var x = ZipInventado.app()
        x.comentario = Data([0x50, 0x4b, 5, 6]) + Data("de ejemplo".utf8)
        #expect(rechazo(x) == "")
        // nombres que solo se distinguen en las mayúsculas son dos archivos en un iPhone
        #expect(rechazo(.app(Entrada("Payload/A.app/x.png", "1"), Entrada("Payload/A.app/X.png", "2"))) == "")
        // la carpeta de donde salió, y las rutas que empiezan por ella
        #expect(rechazo(.app(Entrada("./"), Entrada("./Payload/A.app/x", "1"))) == "")
    }
    
    @Test func unaRutaNoSaleDeSuCarpeta()
    {
        for x in ["Payload/A.app/../../../fuera", "../fuera", "/etc/fuera", "Payload/A.app/a\0b", "Payload/A.app/a\\..\\..\\fuera", "Payload/A.app//x", "Payload/A.app/./x", "Payload/A.app/x/..", "..", "/", "", "Payload/A.app/" + String(repeating: "x", count: 1100)]
        {
            #expect(rechazo(.app(Entrada(x, "x"))) == "IPA-008", "\(x.debugDescription)")
        }
        // una tilde suelta detrás de la barra: leída por letras, la barra no se ve, y el sistema sí la ve
        #expect(rechazo(.app(Entrada("Payload/A.app/a/..\u{2f}\u{301}/x", "x"))) == "IPA-008")
        #expect(rechazo(.app(Entrada("..\u{2f}\u{301}fuera", "x"))) == "IPA-008")
        #expect(Firma.Paquete.partes("a/\u{301}b") == ["a", "\u{301}b"])
    }
    
    @Test func unEnlaceNoSaleDeSuApp() throws
    {
        for x in ["/etc/passwd", "../../fuera", "../A.app", "..", "", "a/../../../x", "a\\b", "yo", "."] { #expect(rechazo(.app(.enlace("Payload/A.app/yo", a: x))) == "IPA-008", "\(x)") }
        #expect(rechazo(.app(.enlace("Payload/A.app/a/b", a: ".."), Entrada("Payload/A.app/a/c", "x"))) == "IPA-008", "se contiene a sí mismo")
        #expect(rechazo(.app(.enlace("Payload/x", a: "A.app"))) == "IPA-008", "fuera de la app no hay enlaces que valgan")
        #expect(rechazo(.app(.enlace("Payload/A.app/x", a: String(repeating: "a", count: 2000)))) == "IPA-008")
        let r = try mira(.app(Entrada("Payload/A.app/F.framework/Versions/A/F", "x"), .enlace("Payload/A.app/F.framework/F", a: "Versions/A/F")))
        #expect(r.enlaces == ["Payload/A.app/F.framework/F"])
        // en un respaldo, dentro de todo el respaldo
        #expect(rechazo(ZipInventado(Entrada("a/b", "x"), .enlace("a/c", a: "../d"), Entrada("d", "x")), deApp: false) == "")
        #expect(rechazo(ZipInventado(Entrada("a/b", "x"), .enlace("a/c", a: "../../d")), deApp: false) == "IPA-008")
    }
    
    @Test func unZipRotoNoSeAbreAMedias()
    {
        let bueno = ZipInventado.app(Entrada("Payload/A.app/x", "hola"))
        var x = bueno
        x.corta = 20
        #expect(rechazo(x) == "IPA-010", "índice cortado")
        x = bueno
        x.dice = 4
        #expect(rechazo(x) == "IPA-010", "dice traer menos")
        x.dice = 9
        #expect(rechazo(x) == "IPA-010", "dice traer más")
        #expect(rechazo(ZipInventado([])) == "IPA-010")
        #expect(rechazo(Data("no es un zip".utf8)) == "IPA-010" && rechazo(Data()) == "IPA-010")
        #expect(rechazo(bueno.bytes.dropLast(30)) == "IPA-010", "sin final")
        #expect(rechazo(bueno.bytes.prefix(400)) == "IPA-010")
        // la marca de una entrada del índice, y la de un archivo
        for marca in [UInt32(0x0201_4b50), 0x0403_4b50]
        {
            var b = bueno.bytes
            let sitio = b.lastRange(of: withUnsafeBytes(of: marca.littleEndian) { Data($0) })!
            b[sitio.lowerBound] = 0
            #expect(rechazo(b) == "IPA-010")
        }
    }
    
    @Test func lasDosCabecerasTienenQueDecirLoMismo()
    {
        var x = Entrada("Payload/A.app/x", "hola")
        x.nombreDelante = Data("Payload/A.app/y".utf8)
        #expect(rechazo(.app(x)) == "IPA-010", "otro nombre")
        x = Entrada("Payload/A.app/x", "hola")
        x.mideDelante = 9
        #expect(rechazo(.app(x)) == "IPA-010", "otra medida")
        x = Entrada("Payload/A.app/x", "hola")
        x.mide = 2
        #expect(rechazo(.app(x)) == "IPA-010", "sin comprimir, y no mide lo que ocupa")
        x = Entrada("Payload/A.app/x", "hola")
        x.comprimido = 1 << 20
        x.metodo = 8
        #expect(rechazo(.app(x)) == "IPA-010", "se sale del archivo")
        x = Entrada("Payload/A.app/x", "hola")
        x.banderas = 1
        #expect(rechazo(.app(x)) == "IPA-010", "con contraseña")
        x = Entrada("Payload/A.app/x", "hola")
        x.metodo = 14
        #expect(rechazo(.app(x)) == "IPA-010", "con una compresión que un iPhone no abre")
    }
    
    @Test func dosConElMismoNombreOLosMismosBytes()
    {
        #expect(rechazo(.app(Entrada("Payload/A.app/x", "1"), Entrada("Payload/A.app/x", "2"))) == "IPA-010")
        #expect(rechazo(.app(Entrada("Payload/A.app/x", "1"), Entrada("./Payload/A.app/x", "2"))) == "IPA-010")
        // la misma letra escrita de dos formas es el mismo nombre para un iPhone
        #expect(rechazo(.app(Entrada("Payload/A.app/\u{e1}", "1"), Entrada("Payload/A.app/a\u{301}", "2"))) == "IPA-010")
        #expect(rechazo(.app(Entrada("Payload/A.app/x", "1"), Entrada("Payload/A.app/x/y", "2"))) == "IPA-010", "un archivo que también es carpeta")
        #expect(rechazo(.app(Entrada("Payload/A.app/x/"), Entrada("Payload/A.app/x", "2"))) == "IPA-010")
        var x = Entrada("Payload/A.app/Info.plist", "otra vez")
        x.nombre = Data("Payload/A.app/copia".utf8)
        x.nombreDelante = x.nombre
        x.cabecera = 0
        #expect(rechazo(.app(x)) == "IPA-010", "dos en los mismos bytes")
    }
    
    @Test func losTopes()
    {
        func con(_ mide: Int, _ comprimido: Int, veces: Int = 1) -> ZipInventado
        {
            var x = ZipInventado.app()
            for i in 0 ..< veces
            {
                var e = Entrada("Payload/A.app/x\(i)", Data(count: comprimido))
                (e.metodo, e.mide) = (8, mide)
                x.entradas.append(e)
            }
            x.grande = mide > 0xffff_ffff
            return x
        }
        #expect(rechazo(con(3 << 30, 1 << 24)) == "IPA-009", "uno mide más de 2 GB")
        #expect(rechazo(con(5 << 30, 1 << 24)) == "IPA-009", "y más de 4, que ya no cabe en 32 bits")
        #expect(rechazo(con(100 << 20, 1 << 10)) == "IPA-009", "uno se infla cien mil veces")
        #expect(rechazo(con(60 << 20, 1 << 10, veces: 5)) == "IPA-009", "entre todos")
        #expect(rechazo(con(1900 << 20, 1 << 24, veces: 5)) == "IPA-009", "abierto pasa de 8 GB")
        // un silencio de 20 MB se comprime mil veces y no es una bomba
        #expect(rechazo(con(20 << 20, 20 << 10)) == "")
        #expect(rechazo(con(60 << 20, 1 << 10, veces: 4)) == "")
        
        var topes = Firma.Limites()
        topes.maxEntradas = 5
        #expect(rechazo(.app(Entrada("Payload/A.app/x")), limites: topes) == "" && rechazo(.app(Entrada("Payload/A.app/x"), Entrada("Payload/A.app/y")), limites: topes) == "IPA-009")
        topes = .init()
        topes.maxPaquete = 100
        #expect(rechazo(.app(), limites: topes) == "IPA-009")
        topes = .init()
        topes.maxLista = 50
        #expect(rechazo(.app(), limites: topes) == "IPA-009", "la lista de propiedades se lee entera")
    }
    
    /// Cada entrada vacía ocupa cien bytes: sin mirar cuántas dice traer, leer la lista ya llena la memoria.
    @Test func sesentaMilYUna()
    {
        let vacias = { (n: Int) in (0 ..< n).map { Entrada("Payload/A.app/\($0)") } }
        var x = ZipInventado.app()
        x.entradas += vacias(60_001 - x.entradas.count)
        x.grande = true
        #expect(rechazo(x) == "IPA-009")
        x.entradas.removeLast()
        #expect(rechazo(x) == "")
    }
    
    @Test func losDeMasDeCuatroGBSeLeenBien() throws
    {
        var x = ZipInventado.app(Entrada("Payload/A.app/x", "hola"))
        let sin = try mira(x)
        x.grande = true
        #expect(try mira(x) == sin)
        // el registro que dice los números de verdad, apuntando a donde no es
        var b = x.bytes
        let guia = b.lastRange(of: Data([0x50, 0x4b, 6, 7]))!.lowerBound
        b[guia + 8] ^= 0xff
        #expect(rechazo(b) == "IPA-010")
        // y diciendo otra cosa que el final de siempre: cada lector vería un paquete distinto
        b = x.bytes
        b[b.count - 22 + 10] = 1
        b[b.count - 22 + 11] = 0
        #expect(rechazo(b) == "IPA-010")
        // un número que no cabe en ningún sitio
        b = x.bytes
        let final64 = b.lastRange(of: Data([0x50, 0x4b, 6, 6]))!.lowerBound
        for i in 0 ..< 8 { b[final64 + 48 + i] = 0xff }
        #expect(rechazo(b) == "IPA-010")
    }
    
    @Test func tieneQueTraerUnaApp()
    {
        let otra = [Entrada("Payload/B.app/Info.plist", "x")]
        var x = ZipInventado.app()
        x.entradas += otra
        #expect(rechazo(x) == "IPA-001", "dos apps")
        #expect(rechazo(ZipInventado(otra)) == "")
        #expect(rechazo(ZipInventado(Entrada("Payload/A.APP/Info.plist", "x"))) == "IPA-001")
        #expect(rechazo(ZipInventado(Entrada("Payload/A.app/x", "x"))) == "IPA-001", "sin Info.plist")
        #expect(rechazo(ZipInventado(Entrada("Otra/A.app/Info.plist", "x"))) == "IPA-001", "ni en Payload ni suelta")
        #expect(rechazo(ZipInventado(Entrada("Payload/A.app", "x"))) == "IPA-001", "un archivo con nombre de app")
        #expect(rechazo(ZipInventado(Entrada("x", "x")), deApp: false) == "", "un respaldo no es una app")
        #expect(rechazo(ZipInventado(Entrada("../x", "x")), deApp: false) == "IPA-008")
    }
    
    /// Hay quien comprime la app sin su carpeta Payload: vale si es la única, y solo cuando en Payload no hay ninguna.
    @Test func unaAppSuelta() throws
    {
        let suelta = [Entrada("A.app/Info.plist", "x"), Entrada("A.app/F.framework/Versions/A/F", "x")]
        let r = try mira(ZipInventado(suelta + [Entrada("LEEME.txt", "x"), .enlace("A.app/F.framework/F", a: "Versions/A/F")]))
        #expect(r.app == "A.app" && r.suelta && r.enlaces == ["A.app/F.framework/F"])
        #expect(rechazo(ZipInventado(suelta + [Entrada("B.app/Info.plist", "x")])) == "IPA-001", "dos sueltas")
        #expect(rechazo(ZipInventado(Entrada("A.app", "x"))) == "IPA-001", "un archivo con nombre de app")
        #expect(rechazo(ZipInventado(Entrada("A.app/x", "x"))) == "IPA-001", "sin Info.plist")
        let conOtra = try mira(.app(Entrada("B.app/Info.plist", "x")))
        #expect(conOtra.app == "Payload/A.app" && !conOtra.suelta)
        // un enlace no sale de la suelta, ni vale en la que no es la app
        for (n, a) in [("A.app/yo", "../LEEME.txt"), ("A.app/F.framework/yo", "../.."), ("A.app/yo", "../A.app/Info.plist"), ("yo", "A.app")] { #expect(rechazo(ZipInventado(suelta + [Entrada("LEEME.txt", "x"), .enlace(n, a: a)])) == "IPA-008", "\(n) → \(a)") }
        #expect(rechazo(.app(Entrada("B.app/x", "x"), .enlace("B.app/yo", a: "x"))) == "IPA-008")
    }
    
    @Test func sinSitioNoSeEmpieza() throws
    {
        let x = ZipInventado.app(Entrada("Payload/A.app/x", Data(count: 1 << 20)))
        #expect(rechazo(x, libre: 2 << 20) == "SIGN-002" && rechazo(x, libre: 4 << 20) == "")
        #expect(try #require(Firma.espacioLibre(en: FileManager.default.temporaryDirectory)) > 0)
    }
    
    /// Los nombres que no están en UTF-8 los escribió un Windows viejo con su propia tabla de letras.
    @Test func losNombresDeWindows() throws
    {
        var x = Entrada("Payload/A.app/x", "hola")
        x.nombre = Data("Payload/A.app/Espa".utf8) + [0xa4] + Data("a.png".utf8)
        #expect(rechazo(.app(x)) == "")
        x.nombre = Data("Payload/A.app/".utf8) + [0xff, 0xfe] + Data("/../../../x".utf8)
        #expect(rechazo(.app(x)) == "IPA-008")
    }
    
    /// Un byte cambiado en cualquier sitio de lo que se lee no tumba nada: se acepta o se rechaza con su código.
    @Test func estropeadoPorCualquierSitioNoTumbaLaApp()
    {
        for grande in [false, true]
        {
            var x = ZipInventado([Entrada("Payload/A.app/Info.plist", "x"), .enlace("Payload/A.app/y", a: "Info.plist")])
            x.grande = grande
            let bueno = x.bytes
            #expect(rechazo(bueno) == "")
            for i in bueno.indices
            {
                for y in [UInt8(1), 0x80, 0xff]
                {
                    var b = bueno
                    b[i] ^= y
                    let r = rechazo(b)
                    #expect(r == "" || Firma.Contrato.errores[r] != nil, "\(i): \(r)")
                }
            }
        }
    }
    
    // MARK: El que se manda
    
    @Test func loQueSeMandaEsLoQueSeReviso() throws
    {
        let t = try Taller(); defer { t.limpiar() }
        let app = t.sitio.appendingPathComponent("App.app"), ipa = t.sitio.appendingPathComponent("App.ipa")
        try FileManager.default.copyItem(at: Taller.muestras.appendingPathComponent("capacidades"), to: app)
        try Data().write(to: app.appendingPathComponent("vacio"))
        chmod(app.appendingPathComponent("App").path, 0o755)
        
        func paquete(_ cambia: (inout ZipInventado) -> Void = { _ in }) throws -> String
        {
            var x = ZipInventado([Entrada("Payload/"), Entrada("Payload/App.app/")] + Firma.archivos(de: app).map {
                var e = Entrada("Payload/App.app/" + $0, Data([UInt8](Firma.leer(app, $0)!))) // una copia: lo que devuelve `leer` no se puede cambiar
                e.modo = $0 == "App" ? 0o100755 : 0o100644
                return e
            })
            cambia(&x)
            try x.bytes.write(to: ipa)
            do { try Firma.Paquete.comparar(ipa, con: app); return "" } catch let x as Firma.NoSePudo { return x.codigo }
        }
        let programa = Firma.archivos(de: app).firstIndex(of: "App")! + 2
        #expect(try paquete() == "")
        #expect(try paquete { $0.entradas.reverse() } == "", "el orden da igual")
        #expect(try paquete { $0.entradas.removeLast() } == "VERIFY-003", "le falta uno")
        #expect(try paquete { $0.entradas.append(Entrada("Payload/App.app/de-mas", "x")) } == "VERIFY-003")
        #expect(try paquete { $0.entradas.append(Entrada("Payload/Otra.app/")) } == "VERIFY-003")
        #expect(try paquete { $0.entradas[programa].datos[9000] ^= 1 } == "VERIFY-003", "un byte cambiado")
        #expect(try paquete { $0.entradas[programa].datos += [0] } == "VERIFY-003")
        #expect(try paquete { $0.entradas[programa].modo = 0o100644 } == "VERIFY-003", "sin permiso para correr no abre")
        #expect(try paquete { $0.corta = 10 } == "VERIFY-003", "cortado")
        try FileManager.default.removeItem(at: ipa)
        #expect(throws: Firma.NoSePudo.self) { try Firma.Paquete.comparar(ipa, con: app) }
        #expect(Firma.Paquete.cabe(app))
    }
}

/// Paquetes de verdad, si se dice dónde están: ALESTORE_IPAS=carpeta. Ninguno puede quedarse fuera por un criterio demasiado estricto.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["ALESTORE_IPAS"] != nil)) struct PaquetesDeVerdad
{
    static var todos: [URL]
    {
        let d = URL(fileURLWithPath: ProcessInfo.processInfo.environment["ALESTORE_IPAS"] ?? "/")
        return Firma.archivos(de: d).filter { $0.hasSuffix(".ipa") }.map(d.appendingPathComponent)
    }
    
    @Test func ningunoSeRechaza() throws
    {
        #expect(!Self.todos.isEmpty)
        for x in Self.todos
        {
            let r = try Firma.Paquete.revisar(x, libre: 1 << 40)
            print("\(x.lastPathComponent): \(r.entradas) entradas, \(Firma.megas(r.descomprimido)) abierto, \(r.enlaces.count) enlaces")
        }
    }
}
