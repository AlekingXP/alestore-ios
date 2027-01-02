import Foundation
@testable import SideBackup

// Hace un respaldo o una restauración y se apaga de golpe en el movimiento que se le diga, sin limpiar nada: lo que pasa si el iPhone se queda sin
// batería o iOS mata al ayudante. También al importar uno de fuera y al cambiar el que hay por el de antes, que lo hace AleStore.
// Uso: corte respaldar|restaurar|importar|intercambiar <app> <datos; al importar, la carpeta de fuera> <respaldos> <en qué movimiento se apaga; 0, en ninguno>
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
disco.borrar = { paso(); try FileManager.default.removeItem(at: $0); paso() }
disco.escribir = { paso(); try $0.write(to: $1, options: .atomic); paso() }

let raices = [("App/Documents", datos.appendingPathComponent("Documents")), ("App/Library", datos.appendingPathComponent("Library"))].map { (ruta: $0.0, carpeta: $0.1) }
do
{
    let e = Respaldo.Encargo(app: app, raices: raices, respaldos: respaldos, taller: datos.appendingPathComponent("Library/\(Respaldo.carpetaDeTrabajo)"),
                             tolera: ProcessInfo.processInfo.environment["TOLERA"] != nil, disco: disco)
    switch que
    {
    case "respaldar": _ = try Respaldo.respaldar(e)
    case "importar": _ = try Respaldo.importar(datos, app: app, en: respaldos, disco: disco)
    case "intercambiar": try Respaldo.intercambiar(respaldos, app: app, disco: disco)
    default: _ = try Respaldo.restaurar(e)
    }
    print(van)
}
catch
{
    print(error.localizedDescription)
    exit(1)
}
