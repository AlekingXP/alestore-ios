//
//  PiezasDeInforme.swift
//  AleStore
//

import SwiftUI

// Las piezas que comparten la lista de informes y cada informe, con el aspecto de los demás ajustes.
// Estas pantallas van solo en español: lo que cuentan sale del contrato de los dos motores, que no está en otro idioma. Traducir solo los títulos las
// dejaba mitad y mitad. Los tamaños son los estilos de letra del sistema, para que crezcan con el ajuste del iPhone.

extension Color
{
    /// Para lo que acompaña. Con menos del 85 %, sobre la tarjeta morada del modo claro no llega a 4,5 a 1.
    static let apoyo = Color.white.opacity(0.85)
}

struct SeccionDeFirma<Contenido: View>: View
{
    let titulo: String
    var nota: String?
    @ViewBuilder let contenido: () -> Contenido

    var body: some View
    {
        VStack(alignment: .leading, spacing: 8) {
            Text(titulo)
                .font(.footnote.weight(.semibold))
                .foregroundColor(.apoyo)
                .padding(.horizontal, 16)
                .accessibilityAddTraits(.isHeader)

            VStack(alignment: .leading, spacing: 0, content: contenido)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.white.opacity(0.15))
                .cornerRadius(14)
            
            if let nota
            {
                Text(nota)
                    .font(.footnote)
                    .foregroundColor(.apoyo)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 16)
            }
        }
    }
}

/// Algo a la izquierda y su respuesta a la derecha. Con la letra muy grande, la respuesta baja a su renglón en vez de cortarse.
struct FilaDeFirma<Izquierda: View, Derecha: View>: View
{
    @ViewBuilder let izquierda: () -> Izquierda
    @ViewBuilder let derecha: () -> Derecha
    @Environment(\.dynamicTypeSize) private var letra

    var body: some View
    {
        if letra.isAccessibilitySize
        {
            VStack(alignment: .leading, spacing: 4) {
                izquierda()
                derecha()
            }
        }
        else
        {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                izquierda()
                Spacer(minLength: 0)
                derecha()
            }
        }
    }
}

/// Un icono que crece con la letra. Lo que quiere decir está siempre escrito al lado: VoiceOver se lo salta.
struct IconoDeFirma: View
{
    let nombre: String
    let color: Color
    @ScaledMetric(relativeTo: .headline) private var ancho: CGFloat = 24

    var body: some View
    {
        Image(systemName: nombre)
            .font(.headline)
            .foregroundColor(color)
            .frame(width: ancho)
            .accessibilityHidden(true)
    }
}

/// Algo largo, que se abre al tocarlo.
struct DesplegableDeFirma<Contenido: View>: View
{
    let titulo: String
    @ViewBuilder let contenido: () -> Contenido
    @State private var abierto = false

    var body: some View
    {
        SwiftUI.Button(action: { abierto.toggle() }) {
            HStack(spacing: 12) {
                Text(titulo)
                    .font(.body)
                    .foregroundColor(.white)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                Image(systemName: abierto ? "chevron.up" : "chevron.down")
                    .font(.footnote.weight(.semibold))
                    .foregroundColor(.apoyo)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, minHeight: 50, alignment: .leading)
            .contentShape(Rectangle())
        }
        .accessibilityValue(Text(abierto ? "Abierto" : "Cerrado"))

        if abierto { contenido() }
    }
}

/// Lo que hace algo al tocarlo dentro de una tarjeta.
struct OrdenDeFirma: View
{
    let texto: String
    /// Una flecha si lleva a otra pantalla.
    var lleva = false

    var body: some View
    {
        HStack(spacing: 12) {
            Text(texto)
                .font(.headline)
                .foregroundColor(.white)
                .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
            if lleva
            {
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundColor(.apoyo)
                    .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, minHeight: 50, alignment: .leading)
        .contentShape(Rectangle())
    }
}

struct RayaDeFirma: View
{
    var body: some View
    {
        Rectangle()
            .fill(Color.white.opacity(0.15))
            .frame(height: 1)
            .padding(.leading, 16)
    }
}

/// Un estado se dice con palabras y con su icono, no solo con el color.
struct EstadoDeFirma: View
{
    let estado: Firma.Resumen

    static func icono(_ estado: Firma.Resumen) -> String
    {
        switch estado
        {
        case .verificado: return "checkmark.circle.fill"
        case .pendiente: return "questionmark.circle.fill"
        case .advertencias: return "exclamationmark.triangle.fill"
        case .bloqueado: return "xmark.octagon.fill"
        }
    }

    /// Las palabras son las del contrato, las mismas que usa la tienda.
    static func texto(_ estado: Firma.Resumen) -> String { Firma.palabra(estado.rawValue, de: Firma.Contrato.estados).nombre }

    /// Más claros que los del sistema: sobre la tarjeta morada del modo claro, los de siempre no se leían (menos de 4,5 a 1).
    static func color(_ estado: Firma.Resumen) -> Color
    {
        switch estado
        {
        case .verificado: return Color(red: 0.67, green: 0.96, blue: 0.75)
        case .pendiente: return .apoyo
        case .advertencias: return Color(red: 1, green: 0.91, blue: 0.51)
        case .bloqueado: return Color(red: 1, green: 0.86, blue: 0.84)
        }
    }

    /// Con qué se pinta un sí, un no, o algo que nadie ha comprobado todavía.
    static func como(_ respuesta: Bool?) -> Firma.Resumen { respuesta.map { $0 ? .verificado : .bloqueado } ?? .pendiente }

    /// Con qué se pinta un aviso según su gravedad. Un dato no es bueno ni malo.
    static func como(_ aviso: Firma.Lectura.Aviso) -> (icono: String, color: Color)
    {
        if aviso.gravedad == "grave" { return (Self.icono(.bloqueado), Self.color(.bloqueado)) }
        if aviso.gravedad == "aviso" { return (Self.icono(.advertencias), Self.color(.advertencias)) }
        return ("info.circle.fill", .apoyo)
    }

    var body: some View
    {
        Label(Self.texto(estado), systemImage: Self.icono(estado))
            .font(.headline)
            .foregroundColor(Self.color(estado))
    }
}

extension View
{
    /// Se puede copiar con el dedo, donde el sistema deja.
    @ViewBuilder func seleccionable() -> some View
    {
        #if os(tvOS)
        self
        #else
        self.textSelection(.enabled)
        #endif
    }
}
