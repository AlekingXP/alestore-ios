// La app D y el motor de respaldos de AleStore, los dos de verdad, sobre las carpetas de un iPhone de mentira: se siembra, se respalda, se cambia,
// se restaura, se quita y se activa, y D dice cómo quedó. Lo compila con-el-respaldo.sh.
import Foundation
#if canImport(Glibc)
import Glibc
#endif

let raiz = FileManager.default.temporaryDirectory.appendingPathComponent("respaldo-" + UUID().uuidString)
let (app, nombre) = ("com.ejemplo.alestoreprueba.d", "group.com.ejemplo.alestoreprueba")
let (documentos, biblioteca, grupo) = (raiz.appendingPathComponent("datos/Documents"), raiz.appendingPathComponent("datos/Library"), raiz.appendingPathComponent("grupo"))
let respaldos = raiz.appendingPathComponent("Backups")
var (vez, casa, paquete, fallas) = (0, UInt64(1), 1, 0)

struct EnArchivo: Cajon {
    let sitio: URL
    var cosas: [String: Data] { (try? Data(contentsOf: sitio)).flatMap { try? JSONDecoder().decode([String: Data].self, from: $0) } ?? [:] }
    func leer(_ clave: String) -> Data? { cosas[clave] }
    @discardableResult func poner(_ clave: String, _ x: Data?) -> Bool {
        var c = cosas
        c[clave] = x
        try? FileManager.default.createDirectory(at: sitio.deletingLastPathComponent(), withIntermediateDirectories: true)
        return (try? JSONEncoder().encode(c).write(to: sitio)) != nil
    }
}

func poner() throws { for x in [documentos, biblioteca, grupo] { try FileManager.default.createDirectory(at: x, withIntermediateDirectories: true) } }

func abrir() throws -> Laboratorio {
    let sistema = Sistema(
        documentos: documentos, biblioteca: biblioteca, grupo: { grupo }, preferencias: EnArchivo(sitio: biblioteca.appendingPathComponent("Preferences/d.json")),
        preferenciasDelGrupo: { EnArchivo(sitio: grupo.appendingPathComponent("Library/Preferences/g.json")) }, llavero: EnArchivo(sitio: raiz.appendingPathComponent("llavero.json")),
        vista: {
            vez += 1
            return Vista(ahora: Date(timeIntervalSince1970: Double(vez) * 100), version: "1", paquete: "\(paquete)", casa: casa, arranque: Date(timeIntervalSince1970: 1), sesion: nil, vence: nil, grupo: nombre)
        },
        // en Linux un número de archivo se repite; la hora en que cambió su ficha, no
        numero: { x in
            var s = stat()
            guard lstat(x.path, &s) == 0 else { return nil }
            #if canImport(Glibc)
            return UInt64(s.st_ctim.tv_sec) * 1_000_000_000 + UInt64(s.st_ctim.tv_nsec)
            #else
            return UInt64(s.st_ino)
            #endif
        }
    )
    let x = Laboratorio(sistema)
    try x.abrir()
    return x
}

func encargo(_ pedido: String) -> Respaldo.Encargo {
    Respaldo.Encargo(app: app, raices: [("App/Documents", documentos), ("App/Library", biblioteca), (nombre, grupo)], respaldos: respaldos,
                     taller: biblioteca.appendingPathComponent(Respaldo.carpetaDeTrabajo), pedido: pedido)
}

func dice(_ que: String, _ x: Laboratorio, _ espera: [Prueba: Veredicto.Estado]) {
    let hay = Dictionary(uniqueKeysWithValues: x.veredictos(Alrededor(grupo: nombre, esElDelCodigo: true, contador: 0)).map { ($0.id, $0.estado) })
    let bien = espera.allSatisfy { hay[$0.key] == $0.value }
    fallas += bien ? 0 : 1
    print(bien ? "bien  " : "FALLA ", que + ":", Prueba.allCases.filter { espera[$0] != nil }.map { "\($0.rawValue)=\(hay[$0]!.rawValue)" }.joined(separator: " "))
    if !bien { print("       ", x.revisiones.filter { !$0.bien }, x.diario.hechos.map { "\($0.que.rawValue): \($0.nota)" }) }
}

do {
    defer { try? FileManager.default.removeItem(at: raiz) }
    try poner()
    dice("recién instalada", try abrir(), [.datos: .bien, .respaldo: .falta, .desactivar: .falta])
    let hecho = try Respaldo.respaldar(encargo("uno"))
    _ = try Respaldo.confirmar(respaldos, app: app, pedido: "uno", grupos: [nombre])
    print(hecho.completo && hecho.omitidos.isEmpty ? "bien  " : "FALLA ", "el respaldo dice que está entero:", hecho.fichas.count, "elementos,", hecho.omitidos.count, "omitidos")
    fallas += hecho.completo && hecho.omitidos.isEmpty ? 0 : 1
    paquete += 1
    var x = try abrir()
    dice("respaldada, sin restaurar", x, [.datos: .bien, .respaldo: .falta])
    try x.cambiar()
    dice("con los datos cambiados", x, [.datos: .bien, .respaldo: .falta])

    // uno estropeado no se puede restaurar, y la app se queda como estaba
    let suyo = Respaldo.lugar(respaldos, app).appendingPathComponent("App/Documents/.semilla oculta.txt")
    let bueno = try Data(contentsOf: suyo)
    try Data("cambiado por otro".utf8).write(to: suyo)
    let sePudo = (try? Respaldo.restaurar(encargo("dos"))) != nil
    print(sePudo ? "FALLA " : "bien  ", "un respaldo estropeado", sePudo ? "se restauró" : "no se restaura")
    fallas += sePudo ? 1 : 0
    x = try abrir()
    dice("después de intentarlo", x, [.datos: .bien, .respaldo: .falta])
    fallas += x.diario.semilla.generacion == 2 ? 0 : 1
    try bueno.write(to: suyo)

    _ = try Respaldo.restaurar(encargo("tres"))
    paquete += 1
    dice("restaurada", try abrir(), [.datos: .bien, .respaldo: .bien, .desactivar: .falta])

    _ = try Respaldo.respaldar(encargo("cuatro"))
    for y in [raiz.appendingPathComponent("datos"), grupo] { try FileManager.default.removeItem(at: y) }
    try poner()
    (casa, paquete) = (2, paquete + 1)
    _ = try Respaldo.restaurar(encargo("cinco"))
    dice("desactivada y activada", try abrir(), [.datos: .bien, .desactivar: .bien])
} catch {
    print("FALLA ", error)
    fallas += 1
}
exit(fallas == 0 ? 0 : 1)
