import SwiftUI
import UIKit

// Los grises, el azul y el rojo del sistema no llegan a 4,5 a 1 sobre el fondo de un formulario claro. Estos sí, en claro y en oscuro.
extension Color {
    static let detalle = Color.primary.opacity(0.7)
    static let acento = segunElModo(claro: UIColor(red: 0.36, green: 0.20, blue: 0.77, alpha: 1), oscuro: UIColor(red: 0.74, green: 0.65, blue: 1, alpha: 1))
    static let bien = segunElModo(claro: UIColor(red: 0.07, green: 0.42, blue: 0.20, alpha: 1), oscuro: UIColor(red: 0.40, green: 0.82, blue: 0.50, alpha: 1))
    static let mal = segunElModo(claro: UIColor(red: 0.70, green: 0.10, blue: 0.10, alpha: 1), oscuro: UIColor(red: 1, green: 0.55, blue: 0.52, alpha: 1))

    private static func segunElModo(claro: UIColor, oscuro: UIColor) -> Color {
        Color(UIColor { $0.userInterfaceStyle == .dark ? oscuro : claro })
    }
}

// Lo que va encima y debajo de cada sección.
struct Rotulo: View {
    private let texto: String

    init(_ texto: String) {
        self.texto = texto
    }

    var body: some View {
        Text(texto)
            .foregroundColor(.detalle)
    }
}

// Lo que project.yml deja en el Info.plist de cada app.
enum Escenario {
    static func dato(_ clave: String) -> String {
        Bundle.main.object(forInfoDictionaryKey: clave) as? String ?? ""
    }

    static let letra = Escenario.dato("AleEscenario")
    static let titulo = Escenario.dato("AleTitulo")
    static let nota = Escenario.dato("AleNota")
}

// Pantalla común: qué escenario es, sus comprobaciones y el perfil con el que quedó firmada.
struct Marco<Contenido: View>: View {
    private let contenido: Contenido

    init(@ViewBuilder contenido: () -> Contenido) {
        self.contenido = contenido()
    }

    var body: some View {
        NavigationView {
            Form {
                Section {
                    Text(Escenario.titulo)
                    Dato(nombre: "Identificador", valor: Bundle.main.bundleIdentifier ?? "desconocido")
                } header: {
                    Rotulo("Escenario \(Escenario.letra)")
                } footer: {
                    Rotulo(Escenario.nota)
                }
                contenido
                SeccionPerfil()
            }
            .navigationTitle("Prueba \(Escenario.letra)")
        }
        .navigationViewStyle(.stack)
        .tint(.acento)
    }
}

struct Dato: View {
    let nombre: String
    let valor: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(nombre)
                .font(.footnote)
                .foregroundColor(.detalle)
            Text(valor)
                .textSelection(.enabled)
        }
    }
}

// El icono cambia de forma además del texto, para que el estado no dependa del color.
struct FilaEstado: View {
    let nombre: String
    let bien: Bool
    var detalle: String = ""
    // No está, pero tampoco hace falta: ni bien ni mal.
    var daIgual = false

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Label {
                Text(nombre)
            } icon: {
                Image(systemName: bien ? "checkmark.circle.fill" : daIgual ? "minus.circle" : "xmark.octagon.fill")
                    .foregroundColor(bien ? .bien : daIgual ? .detalle : .mal)
            }
            if !detalle.isEmpty {
                Text(detalle)
                    .font(.footnote)
                    .foregroundColor(.detalle)
            }
        }
    }
}

struct SeccionPerfil: View {
    var body: some View {
        Section {
            if let perfil = PerfilInstalado.actual {
                Dato(nombre: "Perfil", valor: perfil.nombre)
                Dato(
                    nombre: perfil.esComodin ? "Identificador comodín" : "Identificador explícito",
                    valor: perfil.patron
                )
                if let vence = perfil.vence {
                    Dato(nombre: "Vence", valor: vence.formatted(date: .long, time: .shortened))
                }
                Dato(nombre: "Permisos que autoriza", valor: perfil.permisos.joined(separator: "\n"))
            } else {
                Text("Este paquete no trae un perfil dentro.")
            }
        } header: {
            Rotulo("Perfil de la firma")
        } footer: {
            Rotulo("Es el perfil que va dentro de la app, y lo que autoriza. Si AleStore la renueva sin instalarla otra vez, aquí sigue el viejo.")
        }
    }
}
