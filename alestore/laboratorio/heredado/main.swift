// Firma un paquete como lo hace hoy la app (SideSign tal cual) para poder revisarlo con el motor del servidor.
import Foundation
import SideSignMin
import CodeSignKit

let a = CommandLine.arguments
guard a.count >= 4 else { print("uso: comparar CARPETA.app CERT.p12 PERFIL..."); exit(2) }
let llaves = try KeyStore(p12Data: Data(contentsOf: URL(fileURLWithPath: a[2])), password: "clave")
let perfiles = try a[3...].map { try ProvisioningProfile(data: Data(contentsOf: URL(fileURLWithPath: $0))) }
let equipo = Team(identifier: perfiles[0].teamIdentifier, name: "P", type: .free, account: nil)
let firmador = AppBundleSigner(team: equipo, keyStore: llaves)
do {
    try await firmador.signApp(at: URL(fileURLWithPath: a[1]), provisioningProfiles: perfiles, progress: nil)
    print("firmada")
} catch {
    print("falló: \(error)")
    exit(1)
}
