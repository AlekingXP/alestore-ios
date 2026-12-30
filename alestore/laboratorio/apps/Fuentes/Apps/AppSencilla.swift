import SwiftUI

@main
struct PruebaApp: App {
    var body: some Scene {
        WindowGroup {
            Marco {
                Section {
                    Text("Esta app no pide ninguna capacidad adicional.")
                } header: {
                    Text("Capacidades")
                }
            }
        }
    }
}
