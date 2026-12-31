import Foundation
@testable import Firma

// Mide el motor de la app con un paquete ya abierto: medir <App.app> <certificado.p12> <perfil> <carpeta de trabajo>
// Lo usa alestore/scripts/rendimiento.py de la tienda. Contesta en JSON lo que tardó cada parte y la memoria máxima.
let (app, p12, perfil, sitio) = (URL(fileURLWithPath: CommandLine.arguments[1]), CommandLine.arguments[2], CommandLine.arguments[3], URL(fileURLWithPath: CommandLine.arguments[4]))

func tarda(_ b: () throws -> Void) rethrows -> Double
{
    let ini = DispatchTime.now().uptimeNanoseconds
    try b()
    return Double(DispatchTime.now().uptimeNanoseconds - ini) / 1e9
}

var sale: [String: Any] = [:]
let copia = sitio.appendingPathComponent("A.app")
sale["copiar"] = try tarda { try FileManager.default.copyItem(at: app, to: copia) }
sale["analizar"] = tarda { _ = Firma.fichas(de: app, comprobar: false) }

let suyo = Firma.Perfil(try Data(contentsOf: URL(fileURLWithPath: perfil)))!
var e = Firma.Encargo(carpeta: copia, original: app, p12: try Data(contentsOf: URL(fileURLWithPath: p12)), perfiles: [:], pedidos: [:])
for ruta in [""] + Firma.archivos(de: copia).filter({ $0.hasSuffix(".appex/Info.plist") && !$0.contains(".app/") }).map({ ($0 as NSString).deletingLastPathComponent })
{
    e.perfiles[ruta] = suyo
    e.pedidos[ruta] = [:]
}
var r: Firma.Resultado!
sale["firmar_y_verificar"] = try tarda { r = try Firma.firmar(e) }
sale["verificar"] = tarda { _ = Firma.comprobar(e) }
sale["bien"] = r.bien
sale["partes"] = r.partes.count
let estado = (try? String(contentsOfFile: "/proc/self/status", encoding: .utf8)) ?? ""
sale["memoria_mb"] = estado.split(separator: "\n").first { $0.hasPrefix("VmHWM:") }.flatMap { Double($0.split(whereSeparator: { " \t".contains($0) })[1]) }.map { $0 / 1024 }
print(String(decoding: try JSONSerialization.data(withJSONObject: sale, options: [.sortedKeys]), as: UTF8.self))
