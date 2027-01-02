import Foundation
@testable import Firma

// Mide el motor de la app con un paquete ya abierto y cuenta qué quedó de él. Contesta en JSON, también cuando el motor se niega.
//   medir <App.app> <certificado.p12> <perfil> <carpeta de trabajo> [fases]
// Hace lo que hace la app, en su orden: mirar el paquete, quitar la parte que lo estropea si la hay, firmar y revisar. Las fases son copiar, analizar, firmar y
// verificar; con una sola por proceso se sabe cuánta memoria gasta cada una. Lo usan rendimiento.py y compatibilidad-real.py, de la tienda.
let (app, p12, perfil, sitio) = (URL(fileURLWithPath: CommandLine.arguments[1]), CommandLine.arguments[2], CommandLine.arguments[3], URL(fileURLWithPath: CommandLine.arguments[4]))
let fases = Set(CommandLine.arguments.count > 5 ? CommandLine.arguments[5].split(separator: ",").map(String.init) : ["copiar", "analizar", "firmar", "verificar"])

func tarda(_ b: () throws -> Void) rethrows -> Double
{
    let ini = DispatchTime.now().uptimeNanoseconds
    try b()
    return Double(DispatchTime.now().uptimeNanoseconds - ini) / 1e9
}

// quien lee esto sabe que al motor se le pasó lo que la app pide, y que los grupos que falten los perdió él
var sale: [String: Any] = ["pedidos": true]
var hallazgos: [Firma.Hallazgo] = []
do
{
    let copia = sitio.appendingPathComponent("A.app")
    if fases.contains("copiar") { sale["copiar"] = try tarda { try FileManager.default.copyItem(at: app, to: copia) } }
    if fases.contains("analizar")
    {
        var analisis: Firma.Analisis!
        sale["analizar"] = tarda { analisis = Firma.analizar(app) }
        hallazgos = analisis.hallazgos
        if let impide = analisis.impide { throw impide }
        // la app lo pregunta; aquí se contesta que sí, y se cuenta cuáles fueron
        if fases.contains("copiar"), !analisis.sobrantes.isEmpty
        {
            for x in analisis.sobrantes { try FileManager.default.removeItem(at: copia.appendingPathComponent(x.parte.ruta)) }
            sale["quitadas"] = analisis.sobrantes.map(\.parte.ruta)
        }
    }

    if fases.contains("firmar") || fases.contains("verificar")
    {
        guard let suyo = Firma.Perfil(try Data(contentsOf: URL(fileURLWithPath: perfil))) else { throw Firma.NoSePudo(codigo: "PROFILE-005", detalle: "") }
        var e = Firma.Encargo(carpeta: copia, original: app, p12: try Data(contentsOf: URL(fileURLWithPath: p12)), perfiles: [:], pedidos: [:])
        // al comparar con la original, lo que se quitó a propósito no es algo que se perdió
        e.quitadas = sale["quitadas"] as? [String] ?? []
        let antes = Firma.fichas(de: app, comprobar: false).partes
        for ruta in [""] + Firma.archivos(de: copia).filter({ $0.hasSuffix(".appex/Info.plist") && !$0.contains(".app/") }).map({ ($0 as NSString).deletingLastPathComponent })
        {
            let declara = antes.first { $0.paquete == ruta && ["app", "extension"].contains($0.tipo) }?.permisos ?? [:]
            if declara.isEmpty { e.sinDeclarar.insert(ruta) }
            e.perfiles[ruta] = suyo
            e.pedidos[ruta] = declara
        }
        var r: Firma.Resultado?
        if fases.contains("firmar") { sale["firmar_y_verificar"] = try tarda { r = try Firma.firmar(e) } }
        if fases.contains("verificar") { sale["verificar"] = tarda { let x = Firma.comprobar(e); r = r ?? x } }
        if let r
        {
            (sale["bien"], sale["partes"]) = (r.bien, r.partes.count)
            hallazgos += r.hallazgos
        }
    }
}
catch let x as Firma.NoSePudo
{
    (sale["bien"], sale["codigo"], sale["detalle"]) = (false, x.codigo, x.detalle)
    hallazgos.append(Firma.Hallazgo(x.codigo, detalle: x.detalle))
}
catch { (sale["bien"], sale["detalle"]) = (false, "\(error)") }

sale["hallazgos"] = hallazgos.map { ["codigo": $0.codigo, "parte": $0.parte, "clave": $0.clave, "detalle": $0.detalle] }
sale["clasificacion"] = Firma.clasificar(hallazgos).rawValue
let estado = (try? String(contentsOfFile: "/proc/self/status", encoding: .utf8)) ?? ""
sale["memoria_mb"] = estado.split(separator: "\n").first { $0.hasPrefix("VmHWM:") }.flatMap { Double($0.split(whereSeparator: { " \t".contains($0) })[1]) }.map { $0 / 1024 }
print(String(decoding: try JSONSerialization.data(withJSONObject: sale, options: [.sortedKeys]), as: UTF8.self))
