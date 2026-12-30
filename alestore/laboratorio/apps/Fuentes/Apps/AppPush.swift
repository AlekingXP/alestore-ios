import SwiftUI
import UIKit

// El sistema entrega el resultado del registro al delegado de la app, no a una vista.
final class DelegadoPush: NSObject, UIApplicationDelegate, ObservableObject {
    enum Registro {
        case esperando
        case aceptado
        case rechazado(String)
    }

    @Published var registro = Registro.esperando

    func application(
        _ application: UIApplication,
        didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data
    ) {
        registro = .aceptado
    }

    func application(
        _ application: UIApplication,
        didFailToRegisterForRemoteNotificationsWithError error: Error
    ) {
        registro = .rechazado(error.localizedDescription)
    }
}

@main
struct PruebaApp: App {
    // Al ser ObservableObject, SwiftUI deja el delegado en el entorno de las vistas.
    @UIApplicationDelegateAdaptor(DelegadoPush.self) private var delegado

    var body: some Scene {
        WindowGroup {
            Marco {
                SeccionPush()
            }
        }
    }
}

struct SeccionPush: View {
    @EnvironmentObject private var delegado: DelegadoPush

    var body: some View {
        Section {
            switch delegado.registro {
            case .esperando:
                Text("Esperando la respuesta del sistema. Si la firma conserva el permiso, hace falta conexión a internet.")
            case .aceptado:
                FilaEstado(
                    nombre: "Avisos push disponibles",
                    bien: true,
                    detalle: "El sistema aceptó el registro: la firma conserva aps-environment."
                )
            case .rechazado(let motivo):
                FilaEstado(nombre: "Avisos push no disponibles", bien: false, detalle: motivo)
            }
            Button("Pedir el registro otra vez") {
                pedir()
            }
        } header: {
            Text("Avisos push")
        }
        .onAppear {
            pedir()
        }
    }

    private func pedir() {
        delegado.registro = .esperando
        // El registro no pide permiso al usuario. Sin aps-environment en la firma, el sistema lo rechaza.
        UIApplication.shared.registerForRemoteNotifications()
    }
}
