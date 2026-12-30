import SwiftUI
import WidgetKit

struct EntradaContador: TimelineEntry {
    let date: Date
    // nil quiere decir que el widget no tiene acceso al grupo.
    let contador: Int?
}

struct ProveedorContador: TimelineProvider {
    func placeholder(in context: Context) -> EntradaContador {
        EntradaContador(date: Date(), contador: 0)
    }

    func getSnapshot(in context: Context, completion: @escaping (EntradaContador) -> Void) {
        completion(EntradaContador(date: Date(), contador: GrupoCompartido.leerYAnotar()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<EntradaContador>) -> Void) {
        let entrada = EntradaContador(date: Date(), contador: GrupoCompartido.leerYAnotar())
        // La app pide la recarga cada vez que suma, así que no hace falta un horario.
        completion(Timeline(entries: [entrada], policy: .never))
    }
}

struct VistaContador: View {
    let entrada: EntradaContador

    var body: some View {
        VStack(spacing: 4) {
            Text("Prueba \(GrupoCompartido.letra)")
                .font(.headline)
            if let contador = entrada.contador {
                Text("\(contador)")
                    .font(.largeTitle.monospacedDigit())
                Text("Contador compartido")
                    .font(.caption)
            } else {
                Text("App Group no disponible")
                    .font(.caption)
                    .multilineTextAlignment(.center)
            }
        }
    }
}

@main
struct WidgetContador: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "WidgetContador", provider: ProveedorContador()) { entrada in
            // Desde iOS 17 el sistema exige declarar el fondo del widget.
            if #available(iOS 17.0, *) {
                VistaContador(entrada: entrada)
                    .containerBackground(.fill.tertiary, for: .widget)
            } else {
                VistaContador(entrada: entrada)
                    .padding()
                    .background()
            }
        }
        .configurationDisplayName("Prueba " + GrupoCompartido.letra)
        .description("Muestra el contador que la app guarda en el App Group.")
        .supportedFamilies([.systemSmall])
    }
}
