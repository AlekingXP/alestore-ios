import SwiftUI
import WidgetKit

struct SeccionContador: View {
    @State private var contador = GrupoCompartido.leerYAnotar()
    @State private var otros = GrupoCompartido.lecturasDeOtros()
    @Environment(\.scenePhase) private var fase

    var body: some View {
        Section {
            FilaEstado(nombre: titulo, bien: GrupoCompartido.estado == .abreElDelCodigo, detalle: explicacion)
            ForEach(GrupoCompartido.nombres) { nombre in
                FilaEstado(nombre: nombre.origen + (nombre.abre ? ": abre" : ": no abre"), bien: nombre.abre, detalle: nombre.grupo)
            }
        } header: {
            Text("App Group")
        }
        // Una extensión pudo leer o cambiar el contador mientras la app estaba en segundo plano.
        .onChange(of: fase) { _ in
            contador = GrupoCompartido.leerYAnotar()
            otros = GrupoCompartido.lecturasDeOtros()
            WidgetCenter.shared.reloadAllTimelines()
        }

        if let contador = contador {
            Section {
                HStack {
                    Text("Contador compartido")
                    Spacer()
                    Text("\(contador)")
                        .font(.title2.monospacedDigit())
                        .accessibilityIdentifier("contador")
                }
                Button("Sumar uno") {
                    _ = GrupoCompartido.sumarUno()
                    self.contador = GrupoCompartido.leerYAnotar()
                    WidgetCenter.shared.reloadAllTimelines()
                }
                ForEach(otros) { otro in
                    FilaEstado(
                        nombre: "\(otro.quien) leyó \(otro.contador)",
                        bien: otro.contador == contador,
                        detalle: otro.cuando.formatted(date: .abbreviated, time: .standard)
                            + (otro.contador == contador ? "" : ". La app va por \(contador): sal a la pantalla de inicio y vuelve.")
                    )
                }
            } header: {
                Text("Lo que comparten")
            } footer: {
                if otros.isEmpty {
                    Text("Todavía no ha leído nadie más. Si la app trae un widget, añádelo a la pantalla de inicio y vuelve.")
                }
            }
        }
    }

    private var titulo: String {
        switch GrupoCompartido.estado {
        case .abreElDelCodigo: return "App Group disponible"
        case .soloAbreElDeLaFirma: return "App Group con otro nombre"
        case .ningunoAbre: return "App Group no disponible"
        }
    }

    private var explicacion: String {
        switch GrupoCompartido.estado {
        case .abreElDelCodigo: return "Abre el nombre que lleva el código."
        case .soloAbreElDeLaFirma: return "El nombre del código no abre y el de la firma sí. Una app que solo conozca el suyo diría que le falta el grupo."
        case .ningunoAbre: return "La firma no lleva ninguno de estos grupos, o el perfil no los autoriza."
        }
    }
}
