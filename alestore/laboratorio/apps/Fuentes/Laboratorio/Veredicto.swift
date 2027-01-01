import Foundation

/// Lo que la app D puede demostrar sola, en el orden en que conviene probarlo.
enum Prueba: String, Codable, CaseIterable, Identifiable {
    case firma, grupo, widget, datos, cierre, reinicio, renovacion, respaldo, desactivar
    var id: String { rawValue }

    var nombre: String {
        switch self {
        case .firma: return "Firma e instalación"
        case .grupo: return "Carpeta compartida (App Group)"
        case .widget: return "El widget lee lo mismo"
        case .datos: return "Datos de prueba enteros"
        case .cierre: return "Cerrar y volver a abrir"
        case .reinicio: return "Reiniciar el iPhone"
        case .renovacion: return "Renovar la firma"
        case .respaldo: return "Respaldar y restaurar"
        case .desactivar: return "Desactivar y activar"
        }
    }

    /// Qué hay que hacer para probarlo.
    var pasos: String {
        switch self {
        case .firma: return "Instálala en un iPhone. En un simulador no se comprueba la firma."
        case .grupo: return "Firma la app y su widget con perfiles que traigan el mismo grupo."
        case .widget: return "Suma uno al contador, pon el widget «Prueba D» en la pantalla de inicio y vuelve a la app."
        case .datos: return "Pulsa «Comprobar los datos»."
        case .cierre: return "Cierra la app desde el selector de apps y ábrela otra vez."
        case .reinicio: return "Apaga el iPhone, enciéndelo y abre la app."
        case .renovacion: return "Renuévala desde AleStore y ábrela. Si AleStore solo cambia el perfil, se nota al pasar la fecha en que vencía."
        case .respaldo: return "Haz un respaldo de esta app en AleStore, ábrela y pulsa «Cambiar los datos». Luego restaura el respaldo y ábrela otra vez."
        case .desactivar: return "Desactívala en AleStore, actívala y ábrela."
        }
    }
}

struct Veredicto: Codable, Equatable, Identifiable {
    enum Estado: String, Codable { case bien, mal, falta }
    var id: Prueba
    var estado: Estado
    var detalle: String
    var cuando: Date?
}

/// Lo que se sabe fuera del diario: el grupo, el widget y dónde se está ejecutando.
struct Alrededor {
    var esSimulador = false
    /// El nombre del grupo que abre, o nada; y si es el mismo que la app lleva escrito.
    var grupo: String?
    var esElDelCodigo = false
    var contador: Int?
    /// Lo último que dejó dicho el widget en la carpeta del grupo.
    var widget: (contador: Int, datos: Bool?, cuando: Date)?
}

extension Veredicto {
    static func todos(_ diario: Diario, _ revisiones: [Revision], _ x: Alrededor) -> [Veredicto] {
        let enteros = !revisiones.isEmpty && revisiones.allSatisfy(\.bien)
        func ultimo(_ que: Diario.Que...) -> Diario.Hecho? { diario.hechos.last { que.contains($0.que) } }
        func segun(_ prueba: Prueba, _ hecho: Diario.Hecho?, bien: String, mal: String) -> Veredicto {
            guard let hecho = hecho, let datos = hecho.datos else { return Veredicto(id: prueba, estado: .falta, detalle: prueba.pasos) }
            return Veredicto(id: prueba, estado: datos ? .bien : .mal, detalle: (datos ? bien : mal) + (hecho.nota.isEmpty ? "" : " " + hecho.nota), cuando: hecho.cuando)
        }

        return Prueba.allCases.map { prueba in
            switch prueba {
            case .firma:
                return x.esSimulador ? Veredicto(id: prueba, estado: .falta, detalle: prueba.pasos)
                    : Veredicto(id: prueba, estado: .bien, detalle: "iOS la instaló y la deja abrir.", cuando: diario.ultima?.ahora)
            case .grupo:
                guard let grupo = x.grupo else { return Veredicto(id: prueba, estado: .mal, detalle: "No abre ninguno de los grupos que la app conoce. " + prueba.pasos) }
                return Veredicto(id: prueba, estado: .bien, detalle: x.esElDelCodigo ? "Abre «\(grupo)», el nombre que la app lleva escrito." : "Abre «\(grupo)». No es el nombre que la app lleva escrito: lo encontró en su firma.")
            case .widget:
                guard x.grupo != nil, let widget = x.widget else { return Veredicto(id: prueba, estado: .falta, detalle: prueba.pasos) }
                if widget.contador != x.contador {
                    return Veredicto(id: prueba, estado: .falta, detalle: "El widget leyó \(widget.contador) y la app va por \(x.contador ?? 0). Sal a la pantalla de inicio y vuelve.", cuando: widget.cuando)
                }
                // lo que vio antes de que los datos cambiaran no dice nada de los de ahora
                let alDia = ultimo(.primera, .cambio, .sinDatos, .restauracion, .reactivacion, .otroGrupo).map { widget.cuando > $0.cuando } ?? true
                let archivos = (alDia ? widget.datos : nil).map { $0 ? " Los archivos compartidos también los vio enteros." : " Pero los archivos compartidos no los vio enteros." } ?? ""
                return Veredicto(id: prueba, estado: alDia && widget.datos == false ? .mal : .bien, detalle: "Leyó \(widget.contador), lo mismo que la app." + archivos, cuando: widget.cuando)
            case .datos:
                return revisiones.isEmpty ? Veredicto(id: prueba, estado: .falta, detalle: prueba.pasos)
                    : Veredicto(id: prueba, estado: enteros ? .bien : .mal, detalle: enteros ? "\(revisiones.reduce(0) { $0 + $1.miradas }) cosas comprobadas una por una." : "Hay algo que falta, cambió o sobra. Está abajo, en «Datos de prueba».")
            case .cierre:
                return segun(prueba, diario.soloSeCerro, bien: "Se cerró, se abrió y los datos seguían enteros.", mal: "Al volver a abrirla, los datos no estaban enteros.")
            case .reinicio:
                return segun(prueba, ultimo(.reinicio), bien: "Los datos siguen enteros.", mal: "Los datos no están enteros.")
            case .renovacion:
                return segun(prueba, ultimo(.renovacion), bien: "Los datos siguen enteros.", mal: "Los datos no están enteros.")
            case .respaldo:
                let hecho = ultimo(.restauracion)
                if let hecho = hecho, hecho.datos == true, hecho.habiaCambios != true { return Veredicto(id: prueba, estado: .falta, detalle: hecho.nota + " " + prueba.pasos, cuando: hecho.cuando) }
                return segun(prueba, hecho, bien: "Los datos de antes del cambio volvieron enteros.", mal: "Lo que volvió no está entero.")
            case .desactivar:
                return segun(prueba, ultimo(.reactivacion, .sinDatos), bien: "Los datos volvieron enteros.", mal: "Los datos no volvieron enteros.")
            }
        }
    }
}
