import SwiftUI

@main
struct PruebaApp: App {
    init() {
        Diagnostico.siLoPiden()
    }

    var body: some Scene {
        WindowGroup {
            Marco {
                SeccionContador()
            }
        }
    }
}

// simulador.sh abre la app con -diagnostico: imprime lo que ve y termina, sin tocar la pantalla.
private struct Diagnostico: Encodable {
    let identificador: String
    let estado: GrupoCompartido.Estado
    let nombres: [GrupoCompartido.Nombre]
    let contador: Int?
    let otros: [GrupoCompartido.Lectura]

    static func siLoPiden() {
        let argumentos = ProcessInfo.processInfo.arguments
        guard argumentos.contains("-diagnostico") else { return }
        if argumentos.contains("-sumar") { _ = GrupoCompartido.sumarUno() }
        let visto = Diagnostico(
            identificador: Bundle.main.bundleIdentifier ?? "",
            estado: GrupoCompartido.estado,
            nombres: GrupoCompartido.nombres,
            contador: GrupoCompartido.leerYAnotar(),
            otros: GrupoCompartido.lecturasDeOtros()
        )
        let formato = JSONEncoder()
        formato.dateEncodingStrategy = .iso8601
        if let datos = try? formato.encode(visto) {
            print("DIAGNOSTICO " + String(decoding: datos, as: UTF8.self))
        }
        exit(0)
    }
}
