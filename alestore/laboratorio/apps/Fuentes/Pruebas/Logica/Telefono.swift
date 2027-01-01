import Foundation
@testable import Laboratorio

final class CajonDeMentira: Cajon {
    var cosas: [String: Data] = [:]
    var contesta = true
    func leer(_ clave: String) -> Data? { contesta ? cosas[clave] : nil }
    @discardableResult func poner(_ clave: String, _ x: Data?) -> Bool {
        if contesta { cosas[clave] = x }
        return contesta
    }
}

/// UserDefaults vive en un archivo de Library: un respaldo se lo lleva con lo demás.
final class PreferenciasEnArchivo: Cajon {
    let sitio: URL
    init(_ carpeta: URL) { sitio = carpeta.appendingPathComponent("Preferences/d.json") }
    private var cosas: [String: Data] { (try? Data(contentsOf: sitio)).flatMap { try? JSONDecoder().decode([String: Data].self, from: $0) } ?? [:] }
    func leer(_ clave: String) -> Data? { cosas[clave] }
    @discardableResult func poner(_ clave: String, _ x: Data?) -> Bool {
        var c = cosas
        c[clave] = x
        try? FileManager.default.createDirectory(at: sitio.deletingLastPathComponent(), withIntermediateDirectories: true)
        return (try? JSONEncoder().encode(c).write(to: sitio)) != nil
    }
}

/// Un iPhone de mentira con la app D instalada: se puede cerrar, reiniciar, respaldar, restaurar, quitar y volver a instalar.
final class Telefono {
    let raiz: URL
    let llavero = CajonDeMentira()
    var hora = Date(timeIntervalSince1970: 1_800_000_000)
    var arranque = Date(timeIntervalSince1970: 1_799_900_000)
    var sesion: String?
    var vence: Date? = Date(timeIntervalSince1970: 1_800_600_000)
    var paquete = "P1"
    var version = "1.1"
    var grupo: String? = "group.com.ejemplo.alestoreprueba"
    /// Lo que el disco de un iPhone hace y el de Linux no: un número de archivo nunca se repite.
    private var copias: UInt64 = 0
    private var casa: UInt64 = 1
    private(set) var app: Laboratorio!

    init() throws {
        raiz = FileManager.default.temporaryDirectory.appendingPathComponent("telefono-" + UUID().uuidString)
        try vaciar()
    }
    deinit { try? FileManager.default.removeItem(at: raiz) }

    var datos: URL { raiz.appendingPathComponent("datos") }
    var documentos: URL { datos.appendingPathComponent("Documents") }
    var biblioteca: URL { datos.appendingPathComponent("Library") }
    func carpetaDelGrupo(_ g: String) -> URL { raiz.appendingPathComponent("grupos/" + g) }

    private func vaciar() throws {
        try? FileManager.default.removeItem(at: datos)
        for x in [documentos, biblioteca] { try FileManager.default.createDirectory(at: x, withIntermediateDirectories: true) }
    }

    var sistema: Sistema {
        Sistema(documentos: documentos, biblioteca: biblioteca,
                grupo: { [unowned self] in grupo.map { g in let x = carpetaDelGrupo(g); try? FileManager.default.createDirectory(at: x, withIntermediateDirectories: true); return x } },
                preferencias: PreferenciasEnArchivo(biblioteca), preferenciasDelGrupo: { [unowned self] in grupo.map { PreferenciasEnArchivo(carpetaDelGrupo($0)) } }, llavero: llavero,
                vista: { [unowned self] in Vista(ahora: hora, version: version, paquete: paquete, casa: casa, arranque: arranque, sesion: sesion, vence: vence, grupo: grupo) },
                numero: { [unowned self] x in FileManager.default.fileExists(atPath: x.path) ? 1000 + copias : nil })
    }

    @discardableResult func abrir() throws -> Laboratorio {
        hora += 60
        app = Laboratorio(sistema)
        try app.abrir()
        return app
    }

    func reiniciar() { arranque = hora + 30; hora += 90 }
    func instalar(_ v: String? = nil) { paquete = "P" + UUID().uuidString; version = v ?? version }

    enum Descuido { case ninguno, saltaOcultos, dejaElWAL, seSaltaElGrupo, sinPreferencias }

    /// Copia los datos como lo haría un ayudante, bueno o descuidado.
    func respaldar(_ descuido: Descuido = .ninguno) throws -> URL {
        let sitio = raiz.appendingPathComponent("respaldo-" + UUID().uuidString)
        try Telefono.copiar(documentos, sitio.appendingPathComponent("Documents"), descuido)
        try Telefono.copiar(biblioteca, sitio.appendingPathComponent("Library"), descuido)
        if let g = grupo, descuido != .seSaltaElGrupo { try Telefono.copiar(carpetaDelGrupo(g), sitio.appendingPathComponent("Grupo"), descuido) }
        return sitio
    }

    /// `encima`: sin quitar lo que hubiera, que es como restaura mal.
    func restaurar(_ sitio: URL, encima: Bool = false) throws {
        for (de, a) in [("Documents", documentos), ("Library", biblioteca)] + (grupo.map { [("Grupo", carpetaDelGrupo($0))] } ?? []) where FileManager.default.fileExists(atPath: sitio.appendingPathComponent(de).path) {
            if !encima { try? FileManager.default.removeItem(at: a) }
            try Telefono.copiar(sitio.appendingPathComponent(de), a, .ninguno)
        }
        copias += 1
    }

    /// Quita la app con todo lo suyo. El llavero se queda, como en un iPhone.
    func quitar() throws {
        try vaciar()
        if let g = grupo { try? FileManager.default.removeItem(at: carpetaDelGrupo(g)) }
        casa += 1
    }

    static func copiar(_ de: URL, _ a: URL, _ descuido: Descuido) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: a, withIntermediateDirectories: true)
        for nombre in try fm.contentsOfDirectory(atPath: de.path) {
            if descuido == .saltaOcultos && nombre.hasPrefix(".") || descuido == .dejaElWAL && (nombre.hasSuffix("-wal") || nombre.hasSuffix("-shm")) || descuido == .sinPreferencias && nombre == "Preferences" { continue }
            let (x, y) = (de.appendingPathComponent(nombre), a.appendingPathComponent(nombre))
            if try fm.attributesOfItem(atPath: x.path)[.type] as? FileAttributeType == .typeDirectory { try copiar(x, y, descuido); continue }
            try? fm.removeItem(at: y)
            try fm.copyItem(at: x, to: y)
        }
    }

    func estado(_ x: Prueba) -> Veredicto.Estado {
        app.veredictos(Alrededor(grupo: grupo, esElDelCodigo: true)).first { $0.id == x }!.estado
    }
    func detalle(_ x: Prueba) -> String { app.veredictos(Alrededor(grupo: grupo, esElDelCodigo: true)).first { $0.id == x }!.detalle }
    var hechos: [Diario.Que] { app.diario.hechos.map(\.que) }
    var enteros: Bool { app.revisiones.allSatisfy(\.bien) }
    /// Si alguna raíz dice esto entre lo que falta o cambió.
    func dicen(_ x: String) -> Bool { app.revisiones.contains { ($0.faltan + $0.cambiaron).contains { $0.contains(x) } } }
}
