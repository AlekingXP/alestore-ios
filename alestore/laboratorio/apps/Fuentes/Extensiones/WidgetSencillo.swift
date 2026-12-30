import SwiftUI
import WidgetKit

struct EntradaSencilla: TimelineEntry {
    let date: Date
}

struct ProveedorSencillo: TimelineProvider {
    func placeholder(in context: Context) -> EntradaSencilla {
        EntradaSencilla(date: Date())
    }

    func getSnapshot(in context: Context, completion: @escaping (EntradaSencilla) -> Void) {
        completion(EntradaSencilla(date: Date()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<EntradaSencilla>) -> Void) {
        // No lee datos de fuera, así que no necesita refrescarse.
        completion(Timeline(entries: [EntradaSencilla(date: Date())], policy: .never))
    }
}

struct VistaSencilla: View {
    let entrada: EntradaSencilla

    var body: some View {
        VStack(spacing: 4) {
            Text("Prueba B")
                .font(.headline)
            Text("Widget cargado a las")
                .font(.caption)
            Text(entrada.date, style: .time)
        }
    }
}

@main
struct WidgetSencillo: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "WidgetSencillo", provider: ProveedorSencillo()) { entrada in
            // Desde iOS 17 el sistema exige declarar el fondo del widget.
            if #available(iOS 17.0, *) {
                VistaSencilla(entrada: entrada)
                    .containerBackground(.fill.tertiary, for: .widget)
            } else {
                VistaSencilla(entrada: entrada)
                    .padding()
                    .background()
            }
        }
        .configurationDisplayName("Prueba B")
        .description("Widget sin datos compartidos.")
        .supportedFamilies([.systemSmall])
    }
}
