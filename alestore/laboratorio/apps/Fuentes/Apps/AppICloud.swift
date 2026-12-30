import SwiftUI

@main
struct PruebaApp: App {
    var body: some Scene {
        WindowGroup {
            Marco {
                SeccionICloud()
            }
        }
    }
}

struct SeccionICloud: View {
    // Según la documentación de Apple, synchronize() devuelve false si la app no tiene el permiso.
    @State private var responde = NSUbiquitousKeyValueStore.default.synchronize()

    var body: some View {
        Section {
            if responde {
                FilaEstado(
                    nombre: "iCloud clave-valor disponible",
                    bien: true,
                    detalle: "El almacén de iCloud respondió."
                )
            } else {
                FilaEstado(
                    nombre: "iCloud clave-valor no disponible",
                    bien: false,
                    detalle: "El almacén no respondió: la firma no conserva el permiso o el iPhone no tiene sesión de iCloud."
                )
            }
            Button("Comprobar otra vez") {
                responde = NSUbiquitousKeyValueStore.default.synchronize()
            }
        } header: {
            Text("iCloud")
        }
    }
}
