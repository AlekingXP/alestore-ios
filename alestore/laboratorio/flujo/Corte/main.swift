import Foundation
@testable import SideBackup

// Hace un respaldo o una restauración y se apaga de golpe en el movimiento que se le diga, sin limpiar nada: lo que pasa si el iPhone se queda sin
// batería o iOS mata al ayudante. Uso: corte respaldar|restaurar <app> <datos> <respaldos> <en qué movimiento se apaga; 0, en ninguno>
let (que, app, datos, respaldos, cuando) = (CommandLine.arguments[1], CommandLine.arguments[2], URL(fileURLWithPath: CommandLine.arguments[3]), URL(fileURLWithPath: CommandLine.arguments[4]), Int(CommandLine.arguments[5])!)

nonisolated(unsafe) var van = 0
@Sendable func paso()
{
    van += 1
    if van == cuando { kill(getpid(), SIGKILL) }
}

var disco = Respaldo.Disco()
disco.espera = {}
// para que se llene por el camino y no lo vea venir
if ProcessInfo.processInfo.environment["SIN_MIRAR_EL_SITIO"] != nil { disco.libre = { _ in nil } }
// se apaga antes y después de cada movimiento: son estados distintos
disco.copiar = { paso(); try FileManager.default.copyItem(at: $0, to: $1); paso() }
disco.mover = { paso(); try FileManager.default.moveItem(at: $0, to: $1); paso() }

let raices = [("App/Documents", datos.appendingPathComponent("Documents")), ("App/Library", datos.appendingPathComponent("Library"))].map { (ruta: $0.0, carpeta: $0.1) }
do
{
    if que == "respaldar" { _ = try Respaldo.respaldar(app: app, raices: raices, en: respaldos, disco: disco) }
    else { _ = try Respaldo.restaurar(app: app, de: respaldos, a: raices, taller: datos.appendingPathComponent("Library/\(Respaldo.carpetaDeTrabajo)"), disco: disco) }
    print(van)
}
catch
{
    print(error.localizedDescription)
    exit(1)
}
