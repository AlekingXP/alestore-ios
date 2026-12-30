import SwiftUI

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
                    Text("Escenario \(Escenario.letra)")
                } footer: {
                    Text(Escenario.nota)
                }
                contenido
                SeccionPerfil()
            }
            .navigationTitle("Prueba \(Escenario.letra)")
        }
        .navigationViewStyle(.stack)
    }
}

struct Dato: View {
    let nombre: String
    let valor: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(nombre)
                .font(.footnote)
                .foregroundColor(.secondary)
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

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Label(nombre, systemImage: bien ? "checkmark.circle.fill" : "xmark.octagon.fill")
            if !detalle.isEmpty {
                Text(detalle)
                    .font(.footnote)
                    .foregroundColor(.secondary)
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
                Dato(nombre: "Permisos que autoriza", valor: perfil.permisos.joined(separator: "\n"))
            } else {
                Text("Este paquete no trae un perfil dentro.")
            }
        } header: {
            Text("Perfil de la firma")
        } footer: {
            Text("Es lo que autoriza el perfil. Lo que la firma conserva se ve en las comprobaciones de este escenario.")
        }
    }
}
