//
//  PiezasDeInforme.swift
//  AleStore
//

import SwiftUI

// Las piezas que comparten la lista de informes y cada informe, con el aspecto de los demás ajustes.

struct SeccionDeFirma<Contenido: View>: View
{
    let titulo: LocalizedStringKey
    var nota: LocalizedStringKey?
    @ViewBuilder let contenido: () -> Contenido
    
    var body: some View
    {
        VStack(alignment: .leading, spacing: 8) {
            Text(titulo)
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(Color.white.opacity(0.75))
                .padding(.horizontal, 16)
                .accessibilityAddTraits(.isHeader)
            
            VStack(alignment: .leading, spacing: 0, content: contenido)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.white.opacity(0.15))
                .cornerRadius(14)
            
            if let nota
            {
                Text(nota)
                    .font(.system(size: 13))
                    .foregroundColor(Color.white.opacity(0.75))
                    .padding(.horizontal, 16)
            }
        }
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
    let estado: Firma.Informe.Estado
    
    static func icono(_ estado: Firma.Informe.Estado) -> String
    {
        switch estado
        {
        case .bien: return "checkmark.circle.fill"
        case .sinVerificar: return "questionmark.circle.fill"
        case .avisos: return "exclamationmark.triangle.fill"
        case .falla: return "xmark.octagon.fill"
        }
    }
    
    static func texto(_ estado: Firma.Informe.Estado) -> LocalizedStringKey
    {
        switch estado
        {
        case .bien: return "Everything the app asked for is in its signature"
        case .sinVerificar: return "Signed, but the app doesn't say what it needs"
        case .avisos: return "Signed, with something to know"
        case .falla: return "Something didn't come out right"
        }
    }
    
    /// Más claros que los del sistema: sobre la tarjeta morada del modo claro, los de siempre no se leían (menos de 4,5 a 1).
    static func color(_ estado: Firma.Informe.Estado) -> Color
    {
        switch estado
        {
        case .bien: return Color(red: 0.67, green: 0.96, blue: 0.75)
        case .sinVerificar: return Color.white.opacity(0.85)
        case .avisos: return Color(red: 1, green: 0.91, blue: 0.51)
        case .falla: return Color(red: 1, green: 0.86, blue: 0.84)
        }
    }
    
    var body: some View
    {
        Label(Self.texto(estado), systemImage: Self.icono(estado))
            .font(.system(size: 15, weight: .semibold))
            .foregroundColor(Self.color(estado))
    }
}

extension Firma.Valor
{
    /// Para leerlo en pantalla.
    var legible: String
    {
        switch self
        {
        case .texto(let x): return x
        case .booleano(let x): return x ? NSLocalizedString("Yes", comment: "") : NSLocalizedString("No", comment: "")
        case .entero(let x): return String(x)
        case .real(let x): return String(x)
        case .datos(let x): return "<\(x.count) bytes>"
        case .fecha(let x): return x.formatted()
        case .lista(let x): return x.isEmpty ? NSLocalizedString("Empty", comment: "") : x.map(\.legible).joined(separator: "\n")
        case .grupo(let x): return x.keys.sorted().joined(separator: "\n")
        }
    }
}
