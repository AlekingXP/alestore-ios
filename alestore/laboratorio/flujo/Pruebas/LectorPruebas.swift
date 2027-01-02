import Foundation
import Testing
@testable import SideSign
@testable import SideStore

/// El lector de ZIP de SideSign con nuestro parche, sin la revisión que la app le pone delante: quien lo llame sin revisar antes tampoco escribe fuera,
/// ni se queda con medio paquete.
@Suite struct Lector
{
    private typealias Entrada = ZipInventado.Entrada
    
    /// Lo abre tres carpetas más adentro, para ver también lo que se escape. Devuelve el error, lo que quedó dentro y lo que quedó fuera.
    private func abre(_ zip: Data, app: Bool = true) throws -> (error: String?, dentro: Set<String>, fuera: Set<String>)
    {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("lector-" + UUID().uuidString), destino = base.appendingPathComponent("a/b/destino")
        try FileManager.default.createDirectory(at: destino, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let ipa = base.appendingPathComponent("x.ipa")
        try zip.write(to: ipa)
        var error: String?
        do { if app { _ = try FileManager.default.unzipAppBundle(at: ipa, to: destino) } else { try FileManager.default.unzipArchive(at: ipa, to: destino) } }
        catch let x { error = x is Archive.Error ? String("\(x)".prefix { $0 != "(" }) : "otro" }
        let todo = Set(try FileManager.default.subpathsOfDirectory(atPath: base.path)).subtracting(["a", "a/b", "a/b/destino", "x.ipa"])
        let dentro = todo.filter { $0.hasPrefix("a/b/destino/") }
        return (error, Set(dentro.map { String($0.dropFirst("a/b/destino/".count)) }), todo.subtracting(dentro))
    }
    private func abre(_ x: ZipInventado, app: Bool = true) throws -> (error: String?, dentro: Set<String>, fuera: Set<String>) { try self.abre(x.bytes, app: app) }
    
    @Test func unaAppSeAbreEntera() throws
    {
        var x = ZipInventado.app(Entrada("./Payload/A.app/Cámara.png", "x"), Entrada("Payload/A.app/..raro", "x"), Entrada("iTunesMetadata.plist", "x"), Entrada("__MACOSX/Payload/A.app/._A", "x"))
        let todo: Set = ["A.app", "A.app/Info.plist", "A.app/A", "A.app/Cámara.png", "A.app/..raro"]
        for grande in [false, true] // con sus números en 64 bits, como los de más de 4 GB, es la misma app
        {
            x.grande = grande
            let sale = try self.abre(x)
            #expect(sale.error == nil && sale.dentro == todo && sale.fuera.isEmpty, "\(sale)")
        }
    }
    
    @Test func ningunNombreSaleDeLaCarpeta() throws
    {
        for nombre in ["Payload/A.app/../../../../../fuera", "../fuera", "../../fuera", "/fuera", "Payload/A.app/a\\..\\..\\fuera", "Payload/A.app/a\0b", "Payload/A.app//x", "Payload/A.app/./x", "Payload/A.app/x/..", "..", "/", "",
                       "..\u{2f}\u{301}fuera", "Payload/A.app/" + String(repeating: "x", count: 1100)]
        {
            for app in [true, false]
            {
                let sale = try self.abre(.app(Entrada(nombre, "x")), app: app)
                // en los archivos de una persona, que no son una app, una barra invertida es una letra más: no lleva a ningún sitio
                #expect(sale.error == (!app && nombre.contains("\\") ? nil : "unsafePath") && sale.fuera.isEmpty, "\(nombre.debugDescription): \(sale)")
            }
        }
    }
    
    @Test func ningunEnlaceSaleDeSuApp() throws
    {
        // el penúltimo sale y vuelve a entrar: fuera de la app no hay nada suyo, y al moverla apuntaría a otro sitio
        for a in ["/etc/passwd", "../../fuera", "../A.app", "..", "", "a/../../../x", "a\\b", "yo", "../../Payload/A.app/A", "."]
        {
            let sale = try self.abre(.app(.enlace("Payload/A.app/yo", a: a)))
            #expect(sale.error == "unsafePath" && sale.fuera.isEmpty, "\(a.debugDescription): \(sale)")
        }
        // escribir a través de uno, o ponerlo dentro de otro, acabaría en un sitio distinto del que parece
        #expect(try self.abre(.app(.enlace("Payload/A.app/x", a: "A"), Entrada("Payload/A.app/x/y", "1"))).error != nil)
        #expect(try self.abre(.app(.enlace("Payload/A.app/x", a: "d"), Entrada("Payload/A.app/d/z", "1"), .enlace("Payload/A.app/x/y", a: "../A"))).error == "unsafePath")
        // un iPhone no instala enlaces sueltos: queda una copia, también a través de otro
        let bueno = try self.abre(.app(Entrada("Payload/A.app/F.framework/Versions/A/F", "x"), .enlace("Payload/A.app/F.framework/Versions/Current", a: "A"), .enlace("Payload/A.app/F.framework/F", a: "Versions/Current/F")))
        #expect(bueno.error == nil && bueno.dentro.isSuperset(of: ["A.app/F.framework/F", "A.app/F.framework/Versions/Current/F"]), "\(bueno)")
    }
    
    @Test func conDosAppsONingunaSeDetiene() throws
    {
        #expect(try self.abre(.app(Entrada("Payload/B.app/Info.plist", ZipInventado.info))).error == "missingAppBundle")
        #expect(try self.abre(ZipInventado(Entrada("Payload/"), Entrada("Payload/leeme", "x"))).error == "missingAppBundle")
        #expect(try self.abre(ZipInventado(Entrada("Otra/A.app/Info.plist", ZipInventado.info))).error == "missingAppBundle")
        #expect(try self.abre(ZipInventado(Entrada("A.app/Info.plist", ZipInventado.info), Entrada("B.app/Info.plist", ZipInventado.info))).error == "missingAppBundle")
        #expect(try self.abre(ZipInventado(Entrada("A.app", "x"))).error == "missingAppBundle", "un archivo con nombre de app")
    }
    
    @Test func laFichaEsLaDeLaApp() throws
    {
        let otra = ZipInventado.info.replacingOccurrences(of: "com.prueba.app", with: "com.otra.app")
        for en in ["", "Payload/", "./Payload/"]
        {
            // la del reloj se llama igual y viene antes
            let x = ZipInventado(Entrada(en + "A.app/Watch/A.app/Info.plist", otra), Entrada(en + "A.app/Info.plist", ZipInventado.info))
            let sitio = FileManager.default.temporaryDirectory.appendingPathComponent("ficha-\(UUID().uuidString).ipa")
            defer { try? FileManager.default.removeItem(at: sitio) }
            try x.bytes.write(to: sitio)
            #expect(try Firma.quienEs(sitio).identificador == "com.prueba.app", "\(en)")
        }
    }
    
    /// Hay quien comprime la app sin su carpeta Payload. Se saca solo ella, y solo si en Payload no hay ninguna.
    @Test func unaAppSueltaTambienSeAbre() throws
    {
        let suya = [Entrada("A.app/Info.plist", ZipInventado.info), Entrada("A.app/F.framework/Versions/A/F", "x"), .enlace("A.app/F.framework/F", a: "Versions/A/F")]
        let sale = try self.abre(ZipInventado(suya + [Entrada("LEEME.txt", "x"), Entrada("__MACOSX/A.app/._x", "x")]))
        #expect(sale.error == nil && sale.fuera.isEmpty, "\(sale)")
        #expect(sale.dentro == ["A.app", "A.app/Info.plist", "A.app/F.framework", "A.app/F.framework/F", "A.app/F.framework/Versions", "A.app/F.framework/Versions/A", "A.app/F.framework/Versions/A/F"])
        #expect(try self.abre(.app(Entrada("B.app/Info.plist", "x"))).dentro == ["A.app", "A.app/Info.plist", "A.app/A"])
        for a in ["../LEEME.txt", "..", "../A.app/Info.plist", "/etc/passwd"] { #expect(try self.abre(ZipInventado(suya + [.enlace("A.app/yo", a: a)])).error == "unsafePath", "\(a)") }
    }
    
    @Test func unoRotoNoSeDaPorBueno() throws
    {
        let bueno = ZipInventado.app(Entrada("Payload/A.app/x", "hola"))
        for (que, cambia) in [("índice cortado", { $0.corta = 20 }), ("dice traer menos", { $0.dice = 4 }), ("dice traer más", { $0.dice = 9 }),
                              ("no suma lo que dice", { $0.entradas[4].suma = 7 }), ("no mide lo que dice", { $0.entradas[4].mide = 2 }), ("se sale del archivo", { ($0.entradas[4].comprimido, $0.entradas[4].metodo) = (1 << 20, 8) }),
                              ("una compresión que un iPhone no abre", { $0.entradas[4].metodo = 14 }), ("empieza donde no es", { $0.entradas[4].cabecera = 3 }),
                              ("dos con el mismo nombre", { $0.entradas.append($0.entradas[4]) })] as [(String, (inout ZipInventado) -> Void)]
        {
            var x = bueno
            cambia(&x)
            #expect(try self.abre(x).error == "corruptArchive", "\(que)")
        }
        for roto in [Data(), Data("no es un zip".utf8), bueno.bytes.dropLast(30), bueno.bytes.prefix(400)] { #expect(try self.abre(Data(roto)).error == "corruptArchive") }
    }
    
    /// Los de más de 64 MB no pasan por la memoria: otro camino, con las mismas comprobaciones.
    @Test func unArchivoGrandeSaleIgualYSiNoSumaNoQueda() throws
    {
        let sitio = FileManager.default.temporaryDirectory.appendingPathComponent("lector-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: sitio, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: sitio) }
        let python = Process()
        (python.executableURL, python.currentDirectoryURL) = (URL(fileURLWithPath: "/usr/bin/env"), sitio)
        python.arguments = ["python3", "-c", """
        import zipfile
        d = bytes(range(256)) * (70 << 12)
        open('grande', 'wb').write(d)
        for nombre, como in (('comprimido', 8), ('entero', 0)):
            with zipfile.ZipFile(nombre, 'w', como) as z: z.writestr('Payload/A.app/grande', d)
            b = bytearray(open(nombre, 'rb').read())
            i = b.rindex(b'PK\\x01\\x02') + 16
            b[i] ^= 1
            open(nombre + '-mal', 'wb').write(b)
        """]
        try python.run()
        python.waitUntilExit()
        let huella = try #require(Firma.sha256(sitio.appendingPathComponent("grande").path))
        for nombre in ["comprimido", "entero"]
        {
            let (bien, mal) = (sitio.appendingPathComponent("bien-" + nombre), sitio.appendingPathComponent("mal-" + nombre))
            let app = try FileManager.default.unzipAppBundle(at: sitio.appendingPathComponent(nombre), to: bien)
            #expect(Firma.sha256(app.appendingPathComponent("grande").path) == huella)
            #expect(throws: Archive.Error.self) { try FileManager.default.unzipAppBundle(at: sitio.appendingPathComponent(nombre + "-mal"), to: mal) }
            #expect(!FileManager.default.fileExists(atPath: mal.appendingPathComponent("Payload/A.app/grande").path))
        }
    }
}
