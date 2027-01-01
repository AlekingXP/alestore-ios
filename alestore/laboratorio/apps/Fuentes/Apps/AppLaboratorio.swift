import SwiftUI
import WidgetKit

@main
struct PruebaApp: App {
    @StateObject private var modelo = ModeloLaboratorio()

    init() {
        Diagnostico.siLoPiden()
    }

    var body: some Scene {
        WindowGroup {
            Marco {
                SeccionesDeLaboratorio(modelo: modelo)
            }
        }
    }
}

/// Lleva el laboratorio en una cola aparte: comprobar son más de 10 MB de archivos, y la pantalla no tiene que esperar.
final class ModeloLaboratorio: ObservableObject {
    enum Fase: Equatable {
        case trabajando(String)
        case lista
        case fallo(String)
    }

    @Published private(set) var fase = Fase.trabajando("Comprobando los datos…")
    @Published private(set) var veredictos: [Veredicto] = []
    @Published private(set) var revisiones: [Revision] = []
    @Published private(set) var diario: Diario?
    @Published private(set) var avisoDelLlavero: String?

    private let laboratorio = Laboratorio(.deEsteIPhone)
    private let cola = DispatchQueue(label: "laboratorio", qos: .userInitiated)
    /// Solo se toca en la cola. Si abrir falló, comprobar es volver a intentarlo.
    private var abierto = false

    init() {
        comprobar()
    }

    func comprobar() {
        hacer("Comprobando los datos…") { [weak self] laboratorio in
            guard let self = self, !self.abierto else { return laboratorio.comprobar() }
            try laboratorio.abrir()
            self.abierto = true
        }
    }

    func cambiar() {
        hacer("Cambiando los datos…") { try $0.cambiar() }
    }

    func empezarDeNuevo() {
        hacer("Preparando los datos…") { try $0.empezarDeNuevo() }
    }

    /// Vuelve a mirar solo lo de alrededor: el grupo, el contador y lo que leyó el widget.
    func mirarAlrededor() {
        hacer(nil) { _ in }
    }

    private func hacer(_ que: String?, _ trabajo: @escaping (Laboratorio) throws -> Void) {
        if let que = que { fase = .trabajando(que) }
        cola.async { [laboratorio] in
            var fallo: String?
            do { try trabajo(laboratorio) } catch { fallo = error.localizedDescription }
            let veredictos = laboratorio.veredictos(.deAhora)
            let (revisiones, diario, llavero) = (laboratorio.revisiones, laboratorio.diario, laboratorio.llavero)
            DispatchQueue.main.async {
                self.veredictos = veredictos
                self.revisiones = revisiones
                self.diario = diario
                self.avisoDelLlavero = llavero
                guard que != nil else { return }
                self.fase = fallo.map { .fallo($0) } ?? .lista
                // el widget también mira los archivos compartidos, y acaban de cambiar
                WidgetCenter.shared.reloadAllTimelines()
            }
        }
    }

    /// Escribe el resultado en un archivo y dice dónde, para la hoja de compartir. Nada si no se pudo.
    func guardarResultado(_ listo: @escaping (URL?) -> Void) {
        cola.async { [laboratorio] in
            let sitio = FileManager.default.temporaryDirectory.appendingPathComponent("PruebaD-resultado.json")
            let datos = try? Resultado.deAhora(laboratorio).json(sinEquipos: PerfilInstalado.actual?.equipos ?? [])
            let sePudo = datos.map { (try? $0.write(to: sitio, options: .atomic)) != nil } ?? false
            DispatchQueue.main.async { listo(sePudo ? sitio : nil) }
        }
    }
}

/// simulador.sh abre la app con -diagnostico: imprime lo que ve y termina, sin tocar la pantalla. Con -sumar suma uno al contador, con -cambiar cambia
/// los datos de prueba y con -de-nuevo olvida el historial.
private struct Diagnostico: Encodable {
    let identificador: String
    let estado: GrupoCompartido.Estado
    let nombres: [GrupoCompartido.Nombre]
    let contador: Int?
    let otros: [GrupoCompartido.Lectura]
    let error: String?
    let resultado: Resultado

    static func siLoPiden() {
        let argumentos = ProcessInfo.processInfo.arguments
        guard argumentos.contains("-diagnostico") else { return }
        if argumentos.contains("-sumar") { _ = GrupoCompartido.sumarUno() }
        let laboratorio = Laboratorio(.deEsteIPhone)
        var fallo: String?
        do {
            try laboratorio.abrir()
            if argumentos.contains("-de-nuevo") { try laboratorio.empezarDeNuevo() }
            if argumentos.contains("-cambiar") { try laboratorio.cambiar() }
        } catch { fallo = error.localizedDescription }
        let visto = Diagnostico(
            identificador: Bundle.main.bundleIdentifier ?? "",
            estado: GrupoCompartido.estado,
            nombres: GrupoCompartido.nombres,
            contador: GrupoCompartido.leerYAnotar(),
            otros: GrupoCompartido.lecturasDeOtros(),
            error: fallo,
            resultado: .deAhora(laboratorio)
        )
        let formato = JSONEncoder()
        formato.dateEncodingStrategy = .iso8601
        if let datos = try? formato.encode(visto) {
            print("DIAGNOSTICO " + String(decoding: datos, as: UTF8.self))
        }
        exit(0)
    }
}
