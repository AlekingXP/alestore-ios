import SwiftUI
import UserNotifications

@main
struct PruebaApp: App {
    var body: some Scene {
        WindowGroup {
            Marco {
                SeccionContador()
                SeccionAviso()
            }
        }
    }
}

struct SeccionAviso: View {
    @State private var estado = ""

    var body: some View {
        Section {
            Button("Enviar un aviso local en 5 segundos") {
                Task { @MainActor in
                    estado = await programarAviso()
                }
            }
            if !estado.isEmpty {
                Text(estado)
                    .font(.footnote)
            }
        } header: {
            Text("Extensión de avisos")
        } footer: {
            Text("Sal de la app antes de que llegue el aviso y mantenlo pulsado: debe abrirse la extensión.")
        }
    }
}

// La misma categoría que declara la extensión de avisos en su Info.plist.
private let categoriaAviso = "alestore.prueba"

// Un aviso local no necesita aps-environment, así que la extensión se prueba sin avisos push.
private func programarAviso() async -> String {
    let centro = UNUserNotificationCenter.current()
    centro.setNotificationCategories([
        UNNotificationCategory(identifier: categoriaAviso, actions: [], intentIdentifiers: [], options: [])
    ])
    do {
        guard try await centro.requestAuthorization(options: [.alert]) else {
            return "No diste permiso para mostrar avisos."
        }
        let contenido = UNMutableNotificationContent()
        contenido.title = "Prueba F"
        contenido.body = "Mantén pulsado para abrir la extensión."
        contenido.categoryIdentifier = categoriaAviso
        let disparo = UNTimeIntervalNotificationTrigger(timeInterval: 5, repeats: false)
        try await centro.add(UNNotificationRequest(identifier: "prueba-f", content: contenido, trigger: disparo))
        return "Aviso programado."
    } catch {
        return "No se pudo programar el aviso."
    }
}
