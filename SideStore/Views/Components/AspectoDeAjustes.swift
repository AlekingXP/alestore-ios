//
//  AspectoDeAjustes.swift
//  AleStore
//

import SwiftUI

// El aspecto de los demás ajustes para las pantallas hechas con listas del sistema: fondo morado, tarjetas claras y letra blanca, de día y de noche.
// Con los colores del sistema, el título blanco de la barra quedaba sobre una lista casi blanca y la letra gris no llegaba a 4,5 a 1.

extension Color
{
    static let tarjeta = Color.white.opacity(0.15)
    /// La letra de un botón blanco.
    static let morado = Color(red: 0.42, green: 0.08, blue: 0.85)

    /// El verde, el ámbar y el rosa de los informes: los del sistema no se leen sobre el morado.
    static let bien = EstadoDeFirma.color(.verificado)
    static let ojo = EstadoDeFirma.color(.advertencias)
    static let mal = EstadoDeFirma.color(.bloqueado)
    /// El fondo de «Borrar» al deslizar una fila: el blanco encima del rojo del sistema se queda en 3,6 a 1.
    static let borrar = Color(red: 0.75, green: 0.09, blue: 0.13)

    /// Lo que explica o acompaña, en las pantallas de fondo claro. El gris de iOS para eso se queda en 3,4 a 1.
    static let explanation = Color.primary.opacity(0.7)
    /// El verde y el rojo de «sí» y «no» en esas mismas pantallas. De día, los de iOS se quedan en 2,2 y 3,6 a 1.
    static let affirmative = Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? .systemGreen : UIColor(red: 0.07, green: 0.45, blue: 0.18, alpha: 1) })
    static let negative = Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? .systemRed : UIColor(red: 0.72, green: 0.09, blue: 0.13, alpha: 1) })
}

extension View
{
    /// Para una lista o un formulario del sistema. En iOS 15 no se le puede quitar el fondo: ahí queda negro, y se lee igual.
    func aspectoDeAjustes() -> some View
    {
        return self.sinFondoDeLista()
            .tint(.white)
            .environment(\.colorScheme, .dark)
            #if !os(tvOS)
            .background(BuscadorClaro().accessibilityHidden(true))
            #endif
            .background(Color(uiColor: .settingsBackground).ignoresSafeArea())
    }

    /// Para un selector de dos opciones. De día, la que no está elegida salía en negro sobre el morado; y sin oscurecer lo de detrás, la elegida se queda en 4,2 a 1.
    func aspectoDeSelector() -> some View
    {
        var esquina = 9.0
        if #available(iOS 26.0, tvOS 26.0, *) { esquina = 16 }
        return self.environment(\.colorScheme, .dark)
            .background(Color.black.opacity(0.25), in: RoundedRectangle(cornerRadius: esquina))
    }

    /// Para un sitio donde se escribe. Sin el modo oscuro, de día la letra salía negra sobre el morado, y el editor ponía encima su fondo blanco.
    func aspectoDeEscribir() -> some View
    {
        return self.sinFondoDeLista()
            .environment(\.colorScheme, .dark)
            .background(Color.black.opacity(0.25))
    }

    /// El título de una pantalla de fondo claro que se abre dentro de Ajustes. En iOS 26 esa barra no tiene color propio, y los deja todos en blanco.
    @ViewBuilder func readableTitle(_ title: String) -> some View
    {
        #if os(tvOS)
        self.navigationTitle(title)
        #else
        if #available(iOS 26.0, *)
        {
            self.navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .principal) { Text(title).font(.headline).lineLimit(1) } }
        }
        else
        {
            self.navigationTitle(title)
        }
        #endif
    }

    /// Vale igual para el fondo de una lista, de un formulario y de un editor de texto.
    @ViewBuilder private func sinFondoDeLista() -> some View
    {
        #if os(tvOS)
        self
        #else
        if #available(iOS 16.0, *)
        {
            self.scrollContentBackground(.hidden)
        }
        else
        {
            self
        }
        #endif
    }
}

extension Text
{
    /// Lo que se ve en un campo vacío de una pantalla morada. El gris que le pone iOS no se lee ahí, y a veces es lo único que dice qué va en él.
    static func ejemplo(_ x: LocalizedStringKey) -> Text { return Text(x).foregroundColor(.white.opacity(0.7)) }
    static func ejemplo(verbatim x: String) -> Text { return Text(verbatim: x).foregroundColor(.white.opacity(0.7)) }
}

#if !os(tvOS)
/// El buscador que iOS pone en la barra sigue el modo del teléfono: de día escribía en negro sobre el morado. Lo tiene la pantalla que contiene a esta.
private struct BuscadorClaro: UIViewControllerRepresentable
{
    final class Aviso: UIViewController
    {
        override func viewWillAppear(_ animated: Bool)
        {
            super.viewWillAppear(animated)
            self.aclarar()
        }

        override func viewDidAppear(_ animated: Bool)
        {
            super.viewDidAppear(animated)
            self.aclarar()
        }

        private func aclarar()
        {
            for x in sequence(first: self as UIViewController, next: { $0.parent }) { x.navigationItem.searchController?.searchBar.overrideUserInterfaceStyle = .dark }
        }
    }

    func makeUIViewController(context: Context) -> Aviso { return Aviso() }
    func updateUIViewController(_ x: Aviso, context: Context) {}
}
#endif

struct SeccionDeAjustes<Contenido: View>: View
{
    var titulo: LocalizedStringKey?
    var nota: LocalizedStringKey?
    @ViewBuilder let contenido: () -> Contenido

    var body: some View
    {
        Section {
            contenido()
        } header: {
            if let titulo { Text(titulo).foregroundColor(.apoyo) }
        } footer: {
            if let nota { Text(nota).foregroundColor(.apoyo) }
        }
        .listRowBackground(Color.tarjeta)
    }
}

/// Una o dos palabras sobre un fondo: «Vencido», «Activo», de qué tipo es.
struct Etiqueta: View
{
    let texto: LocalizedStringKey
    var color = Color.apoyo

    var body: some View
    {
        Text(texto)
            .font(.caption.weight(.semibold))
            .foregroundColor(color)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Color.black.opacity(0.25))
            .clipShape(Capsule())
    }
}

/// Por qué no salió algo. Se anuncia sola: quien usa VoiceOver no ve que apareció.
struct FilaDeError: View
{
    let motivo: String

    var body: some View
    {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            IconoDeFirma(nombre: EstadoDeFirma.icono(.bloqueado), color: .mal)
            Text(motivo)
                .font(.subheadline)
                .foregroundColor(.mal)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
        .onAppear { UIAccessibility.post(notification: .announcement, argument: motivo) }
    }
}

/// Lo que se ve donde iría una lista que no tiene nada. «No hay ninguno» y «no se pudo cargar» son cosas distintas: con la segunda no se sabe qué hay.
struct FilaSinLista: View
{
    let cargando: Bool
    let motivo: String?
    let vacia: LocalizedStringKey
    let otraVez: () async -> Void

    var body: some View
    {
        if cargando
        {
            HStack {
                Spacer()
                ProgressView()
                Spacer()
            }
            .frame(minHeight: 44)
        }
        else if let motivo
        {
            Text("The list couldn't be loaded")
                .font(.headline)
            FilaDeError(motivo: motivo)
            BotonDeFila(texto: "Try Again", icono: "arrow.clockwise") { Task { await otraVez() } }
        }
        else
        {
            Text(vacia)
                .font(.subheadline)
                .foregroundColor(.apoyo)
                .frame(minHeight: 44)
        }
    }
}

/// Una fila que se marca y se desmarca. Que esté marcada lo dice también VoiceOver.
struct FilaMarcada<Contenido: View>: View
{
    let marcada: Bool
    let accion: () -> Void
    @ViewBuilder let contenido: () -> Contenido

    var body: some View
    {
        SwiftUI.Button(action: accion) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2, content: contenido)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                Image(systemName: marcada ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundColor(.white)
                    .accessibilityHidden(true)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(marcada ? .isSelected : [])
    }
}

/// Una fila entera que hace algo al tocarla.
struct BotonDeFila: View
{
    let texto: LocalizedStringKey
    let icono: String
    var color = Color.white
    var trabajando = false
    let accion: () -> Void

    var body: some View
    {
        SwiftUI.Button(action: accion) {
            HStack(spacing: 12) {
                if trabajando
                {
                    ProgressView()
                }
                else
                {
                    IconoDeFirma(nombre: icono, color: color)
                }
                Text(texto)
                    .font(.headline)
                    .foregroundColor(color)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .disabled(trabajando)
    }
}
