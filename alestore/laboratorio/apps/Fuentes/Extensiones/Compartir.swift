import SwiftUI
import UIKit

// El nombre fijo de Objective-C es el que busca el sistema en NSExtensionPrincipalClass.
@objc(CompartirViewController)
final class CompartirViewController: UIViewController {
    override func viewDidLoad() {
        super.viewDidLoad()
        let vista = VistaCompartir(cerrar: { [weak self] in
            self?.extensionContext?.completeRequest(returningItems: nil, completionHandler: nil)
        })
        let anfitrion = UIHostingController(rootView: vista)
        addChild(anfitrion)
        anfitrion.view.frame = view.bounds
        anfitrion.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(anfitrion.view)
        anfitrion.didMove(toParent: self)
    }
}

// No lee lo que se comparte: solo demuestra que la extensión llega al mismo App Group que la app.
struct VistaCompartir: View {
    private let cerrar: () -> Void
    @State private var contador = GrupoCompartido.leerYAnotar()

    init(cerrar: @escaping () -> Void) {
        self.cerrar = cerrar
    }

    var body: some View {
        VStack(spacing: 16) {
            Text("Prueba F")
                .font(.headline)
            if let contador = contador {
                Text("App Group disponible")
                Text("Contador compartido: \(contador)")
                Button("Sumar uno") {
                    _ = GrupoCompartido.sumarUno()
                    self.contador = GrupoCompartido.leerYAnotar()
                }
            } else {
                Text("App Group no disponible")
            }
            Button("Cerrar", action: cerrar)
        }
        .padding()
    }
}
