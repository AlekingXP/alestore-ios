import SwiftUI
import WidgetKit

struct EntradaContador: TimelineEntry {
    let date: Date
    // nil quiere decir que el widget no tiene acceso al grupo.
    let contador: Int?
    // Si los archivos que la app dejó en el grupo están enteros. nil si no hay, o si esta app no los usa.
    var datos: Bool?

    static func leer() -> EntradaContador {
        #if LABORATORIO
        let datos = Laboratorio.grupoEntero()
        #else
        let datos: Bool? = nil
        #endif
        return EntradaContador(date: Date(), contador: GrupoCompartido.leerYAnotar(datos: datos), datos: datos)
    }
}

struct ProveedorContador: TimelineProvider {
    func placeholder(in context: Context) -> EntradaContador {
        EntradaContador(date: Date(), contador: 0)
    }

    func getSnapshot(in context: Context, completion: @escaping (EntradaContador) -> Void) {
        completion(.leer())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<EntradaContador>) -> Void) {
        // La app pide la recarga cada vez que suma, así que no hace falta un horario.
        completion(Timeline(entries: [.leer()], policy: .never))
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
                if let datos = entrada.datos {
                    Label(datos ? "Archivos enteros" : "Archivos dañados", systemImage: datos ? "checkmark.circle.fill" : "xmark.octagon.fill")
                        .font(.caption)
                }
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
