import SwiftUI
import UIKit

// Lo que la app D enseña de sí misma: qué está bien, qué no y qué falta por probar, con los datos y el historial que lo demuestran.
struct SeccionesDeLaboratorio: View {
    @ObservedObject var modelo: ModeloLaboratorio
    @Environment(\.scenePhase) private var fase

    var body: some View {
        SeccionResumen(modelo: modelo)
        SeccionVeredictos(titulo: "No está bien", estado: .mal, veredictos: modelo.veredictos)
        SeccionVeredictos(titulo: "Falta por probar", estado: .falta, veredictos: modelo.veredictos)
        SeccionVeredictos(titulo: "Está bien", estado: .bien, veredictos: modelo.veredictos)
        SeccionContador(alCambiar: modelo.mirarAlrededor)
        SeccionDatos(modelo: modelo)
        SeccionHistorial(diario: modelo.diario)
        SeccionCompartir(modelo: modelo)
            // al volver de la pantalla de inicio, el widget pudo haber leído algo nuevo
            .onChange(of: fase) { nueva in
                if nueva == .active { modelo.mirarAlrededor() }
            }
    }
}

private struct SeccionResumen: View {
    @ObservedObject var modelo: ModeloLaboratorio

    var body: some View {
        Section {
            switch modelo.fase {
            case .trabajando(let que):
                HStack(spacing: 12) {
                    ProgressView()
                    Text(que)
                }
                .accessibilityElement(children: .combine)
            case .fallo(let porque):
                VStack(alignment: .leading, spacing: 4) {
                    Label("No se pudieron preparar los datos de prueba", systemImage: "exclamationmark.triangle.fill")
                        .font(.headline)
                    Text(porque + " Si es por espacio, libera al menos 20 MB y pulsa «Comprobar los datos».")
                        .font(.subheadline)
                        .foregroundColor(.detalle)
                }
            case .lista:
                Text(cuenta)
                    .font(.headline)
                    .accessibilityIdentifier("resumen")
            }
        } header: {
            Rotulo("Resultado")
        }
    }

    private var cuenta: String {
        let cuantas = { (x: Veredicto.Estado) in modelo.veredictos.filter { $0.estado == x }.count }
        let mal = cuantas(.mal) > 0 ? "\(cuantas(.mal)) mal, " : ""
        return "\(mal)\(cuantas(.bien)) bien y \(cuantas(.falta)) por probar"
    }
}

private struct SeccionVeredictos: View {
    let titulo: String
    let estado: Veredicto.Estado
    let veredictos: [Veredicto]

    var body: some View {
        let suyos = veredictos.filter { $0.estado == estado }
        if !suyos.isEmpty {
            Section {
                ForEach(suyos) { FilaVeredicto(veredicto: $0) }
            } header: {
                Rotulo(titulo)
            }
        }
    }
}

private struct FilaVeredicto: View {
    let veredicto: Veredicto

    var body: some View {
        // El icono cambia de forma además de color, y el grupo en el que sale ya dice cómo está.
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: icono)
                .foregroundColor(color)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(veredicto.id.nombre)
                    .font(.headline)
                Text(veredicto.detalle)
                    .font(.subheadline)
                    .foregroundColor(.detalle)
                if let cuando = veredicto.cuando {
                    Text(cuando.formatted(date: .abbreviated, time: .shortened))
                        .font(.footnote)
                        .foregroundColor(.detalle)
                }
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("prueba-" + veredicto.id.rawValue)
        .accessibilityValue(palabra)
    }

    private var icono: String {
        switch veredicto.estado {
        case .bien: return "checkmark.circle.fill"
        case .mal: return "xmark.octagon.fill"
        case .falta: return "circle.dashed"
        }
    }

    private var color: Color {
        switch veredicto.estado {
        case .bien: return .bien
        case .mal: return .mal
        case .falta: return .detalle
        }
    }

    private var palabra: String {
        switch veredicto.estado {
        case .bien: return "Bien"
        case .mal: return "Mal"
        case .falta: return "Falta por probar"
        }
    }
}

private struct SeccionDatos: View {
    @ObservedObject var modelo: ModeloLaboratorio

    var body: some View {
        Section {
            ForEach(modelo.revisiones, id: \.raiz) { revision in
                FilaEstado(nombre: revision.raiz.rawValue + (revision.bien ? ": \(revision.miradas) cosas enteras" : ": algo no cuadra"), bien: revision.bien, detalle: problemas(revision))
            }
            if let aviso = modelo.avisoDelLlavero {
                FilaEstado(nombre: "Llavero", bien: false, detalle: aviso)
            } else if !modelo.revisiones.isEmpty {
                FilaEstado(nombre: "Llavero: guarda lo suyo", bien: true, detalle: "No entra en los respaldos. iOS lo conserva mientras firme el mismo equipo.")
            }
            Button("Comprobar los datos", action: modelo.comprobar)
                .disabled(ocupado)
            Button("Cambiar los datos", action: modelo.cambiar)
                .disabled(ocupado || modelo.revisiones.isEmpty)
        } header: {
            Rotulo("Datos de prueba")
        } footer: {
            Rotulo(generacion + "Son inventados: archivos ocultos, vacíos, con tildes, de 5 MB y en carpetas ocultas, un enlace, una base SQLite y un valor de UserDefaults. Si los cambias, un respaldo de antes tiene que devolverlos como estaban.")
        }
    }

    private var ocupado: Bool {
        if case .trabajando = modelo.fase { return true }
        return false
    }

    private var generacion: String {
        modelo.diario.map { "Generación \($0.semilla.generacion). " } ?? ""
    }

    private func problemas(_ revision: Revision) -> String {
        [("Falta", revision.faltan), ("Cambió", revision.cambiaron), ("Sobra", revision.sobran)]
            .filter { !$0.1.isEmpty }
            .map { que, cuales in que + ": " + cuales.prefix(4).joined(separator: "; ") + (cuales.count > 4 ? " y \(cuales.count - 4) más" : "") }
            .joined(separator: "\n")
    }
}

private struct SeccionHistorial: View {
    let diario: Diario?

    var body: some View {
        if let diario = diario, !diario.hechos.isEmpty {
            Section {
                ForEach(diario.hechos.suffix(3).reversed()) { FilaHecho(hecho: $0) }
                NavigationLink("Ver todo el historial") {
                    HistorialEntero(diario: diario)
                }
            } header: {
                Rotulo("Historial")
            } footer: {
                Rotulo(cuentas(diario))
            }
        }
    }

    private func cuentas(_ diario: Diario) -> String {
        let cuantas = { (x: [Diario.Que]) in x.reduce(0) { $0 + (diario.cuentas[$1.rawValue] ?? 0) } }
        return "Aperturas: \(cuantas([.primera, .apertura])). Arranques del iPhone: \(cuantas([.reinicio])). Renovaciones: \(cuantas([.renovacion])). Instalaciones: \(cuantas([.primera, .instalacion, .reactivacion, .sinDatos]))."
    }
}

private struct HistorialEntero: View {
    let diario: Diario

    var body: some View {
        List(diario.hechos.reversed()) { FilaHecho(hecho: $0) }
            .navigationTitle("Historial")
            .navigationBarTitleDisplayMode(.inline)
    }
}

private struct FilaHecho: View {
    let hecho: Diario.Hecho

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(hecho.que.nombre)
            Text(hecho.cuando.formatted(date: .abbreviated, time: .standard) + datos)
                .font(.footnote)
                .foregroundColor(.detalle)
            if !hecho.nota.isEmpty {
                Text(hecho.nota)
                    .font(.footnote)
                    .foregroundColor(.detalle)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var datos: String {
        hecho.datos.map { $0 ? ". Datos enteros" : ". Datos dañados o incompletos" } ?? ""
    }
}

private struct SeccionCompartir: View {
    @ObservedObject var modelo: ModeloLaboratorio
    @State private var noSePudo = false
    @State private var pregunta = false

    var body: some View {
        Section {
            Button("Compartir el resultado") {
                modelo.guardarResultado { sitio in
                    noSePudo = sitio == nil
                    if let sitio = sitio { HojaDeCompartir.abrir(con: sitio) }
                }
            }
            .disabled(modelo.veredictos.isEmpty)
            if noSePudo {
                Text("No se pudo escribir el archivo. Libera espacio en el iPhone y vuelve a intentarlo.")
                    .font(.footnote)
            }
            Button {
                pregunta = true
            } label: {
                Text("Empezar de nuevo")
                    .foregroundColor(.mal)
            }
            .confirmationDialog("Se borra el historial y se crean otros datos de prueba. El contador se queda como está.", isPresented: $pregunta, titleVisibility: .visible) {
                Button("Borrar el historial", role: .destructive, action: modelo.empezarDeNuevo)
            }
        } header: {
            Rotulo("Llevarse el resultado")
        } footer: {
            Rotulo("Es un archivo JSON con lo que demostró la app, sus datos y su historial. No lleva tu cuenta, tu equipo ni el identificador del iPhone.")
        }
    }
}

// La abre UIKit y no un .sheet: puesto en una sección, SwiftUI lo repite en cada fila y la hoja puede no salir.
private enum HojaDeCompartir {
    static func abrir(con archivo: URL) {
        let ventanas = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
        guard var arriba = (ventanas.first(where: \.isKeyWindow) ?? ventanas.first)?.rootViewController else { return }
        while let otra = arriba.presentedViewController { arriba = otra }
        let hoja = UIActivityViewController(activityItems: [archivo], applicationActivities: nil)
        // en un iPad sale de un punto de la pantalla, y sin decirle cuál se cierra la app
        hoja.popoverPresentationController?.sourceView = arriba.view
        hoja.popoverPresentationController?.sourceRect = CGRect(x: arriba.view.bounds.midX, y: arriba.view.bounds.maxY, width: 0, height: 0)
        arriba.present(hoja, animated: true)
    }
}
