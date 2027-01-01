//
//  SecretosALaVista.swift
//  AleStore
//

@preconcurrency import UIKit
import SwiftUI

/// Lo que hacen las pantallas que enseñan una llave, un emparejamiento o un código: copiarlo sin que salga del iPhone, preguntar antes y taparlo al salir.
@MainActor
enum Secreto {
    /// Solo en este iPhone, y durante un minuto. El portapapeles de siempre pasa a los demás aparatos de la persona y no caduca.
    static func copiar(_ texto: String) {
        #if !os(tvOS)
        UIPasteboard.general.setItems([["public.utf8-plain-text": texto]], options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(60)])
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        #endif
    }

    /// Pregunta antes de dejar salir algo que no se puede volver a guardar. Lo que se cierra sin querer es que no.
    static func preguntar(_ titulo: String, _ mensaje: String, si: String, en pantalla: UIViewController? = nil, _ hacer: @escaping @MainActor () -> Void) {
        guard let pantalla = pantalla ?? UIApplication.shared.topViewController() else { return }
        let aviso = UIAlertController(title: titulo, message: mensaje, preferredStyle: .alert)
        let no = UIAlertAction(title: NSLocalizedString("Cancel", comment: ""), style: .cancel)
        aviso.addAction(no)
        aviso.addAction(UIAlertAction(title: si, style: .destructive) { _ in hacer() })
        aviso.preferredAction = no
        pantalla.present(aviso, animated: true)
    }

    /// Copia un secreto si la persona dice que sí.
    static func preguntarYCopiar(_ texto: String, _ mensaje: String, _ hecho: @escaping @MainActor () -> Void = {}) {
        self.preguntar(NSLocalizedString("Copy a secret?", comment: ""),
                       mensaje + "\n\n" + NSLocalizedString("The copy stays on this iPhone and is erased in one minute.", comment: ""),
                       si: NSLocalizedString("Copy", comment: "")) {
            self.copiar(texto)
            hecho()
        }
    }
}

/// Al salir de la app, iOS guarda una foto de la pantalla y la enseña en el selector de apps. Aquí la foto sale tapada.
private struct TapadoAlSalir: ViewModifier {
    @State private var tapado = false

    func body(content: Content) -> some View {
        content
            .overlay {
                if self.tapado {
                    ZStack {
                        Color(uiColor: .settingsBackground).ignoresSafeArea()
                        Image(systemName: "lock.fill").font(.largeTitle).foregroundColor(.white)
                    }
                    .accessibilityHidden(true)
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)) { _ in self.tapado = true }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in self.tapado = false }
    }
}

extension View {
    func tapadoAlSalir() -> some View { self.modifier(TapadoAlSalir()) }
}
