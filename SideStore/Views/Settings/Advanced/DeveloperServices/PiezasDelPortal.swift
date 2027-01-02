//
//  PiezasDelPortal.swift
//  AleStore
//

import SwiftUI
import SideSign

// Lo que comparten las pantallas del portal de Apple.

/// Una hoja con sus campos, «Cancelar» y el botón que manda la orden. Mientras Apple contesta se ve que está en ello, y si dice que no, el motivo sale aquí,
/// debajo de los campos: la alerta de la pantalla de atrás quedaba tapada por la hoja.
struct HojaDelPortal<Campos: View>: View
{
    @ObservedObject var viewModel: DeveloperServicesViewModel
    let titulo: LocalizedStringKey
    let boton: LocalizedStringKey
    /// Los campos ya tienen lo que hace falta para mandarlos.
    let lista: Bool
    let cerrar: () -> Void
    let mandar: () async -> Void
    @ViewBuilder let campos: () -> Campos

    var body: some View
    {
        NavigationView {
            Form {
                campos()
                if let motivo = viewModel.errorMessage
                {
                    FilaDeError(motivo: motivo)
                        .listRowBackground(Color.tarjeta)
                }
            }
            .aspectoDeAjustes()
            .navigationTitle(titulo)
            #if !os(tvOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    SwiftUI.Button("Cancel", action: cerrar)
                }
                ToolbarItem(placement: .confirmationAction) {
                    if viewModel.isActionLoading
                    {
                        ProgressView()
                            .accessibilityLabel(Text("Waiting for Apple"))
                    }
                    else
                    {
                        SwiftUI.Button(boton) { Task { await mandar() } }
                            .disabled(!lista)
                    }
                }
            }
        }
        // en un iPad, sin esto el formulario se iba a una columna de lado
        .navigationViewStyle(StackNavigationViewStyle())
        .tint(.white)
        .preferredColorScheme(.dark)
        .interactiveDismissDisabled(viewModel.isActionLoading)
        .onAppear {
            viewModel.errorMessage = nil
            viewModel.isSheetOpen = true
        }
        .onDisappear {
            // su motivo ya se leyó aquí: que no vuelva a salir como alerta al cerrarla
            viewModel.errorMessage = nil
            viewModel.isSheetOpen = false
        }
    }
}

private struct PantallaDelPortal: ViewModifier
{
    @ObservedObject var viewModel: DeveloperServicesViewModel
    /// De las pantallas abiertas una sobre otra, solo la de encima puede enseñar una alerta.
    @State private var delante = false

    func body(content: Content) -> some View
    {
        content
            .aspectoDeAjustes()
            .overlay(AvisoDelPortal(texto: viewModel.toastMessage, a: $viewModel.showToast))
            .onAppear { delante = true }
            .onDisappear { delante = false }
            .alert("Developer Portal", isPresented: hayMotivo) {
                SwiftUI.Button("OK", role: .cancel) {}
            } message: {
                Text(viewModel.errorMessage ?? "")
            }
    }

    private var hayMotivo: Binding<Bool>
    {
        return Binding(get: { delante && !viewModel.isSheetOpen && viewModel.errorMessage != nil }, set: { if !$0 { viewModel.errorMessage = nil } })
    }
}

extension View
{
    /// El aspecto de los demás ajustes, el aviso de lo que salió bien y la alerta de lo que no.
    func pantallaDelPortal(_ viewModel: DeveloperServicesViewModel) -> some View { self.modifier(PantallaDelPortal(viewModel: viewModel)) }
}

/// Un certificado de la cuenta, para marcarlo. Sin su llave en este iPhone no se puede firmar con él, aunque el perfil lo lleve.
struct FilaDeCertificado: View
{
    let certificado: ALTX509Certificate
    let marcado: Bool
    let accion: () -> Void

    var body: some View
    {
        let tieneLlave = ProfileManager.shared.hasPrivateKey(for: certificado)
        FilaMarcada(marcada: marcado, accion: accion) {
            Text(certificado.commonName ?? certificado.name)
                .font(.subheadline)
                .foregroundColor(.white)
            Text("Serial: \(certificado.serialNumber)")
                .font(.caption)
                .foregroundColor(.apoyo)
            Text(tieneLlave ? "Its private key is on this device" : "Its private key is not on this device")
                .font(.caption)
                .foregroundColor(tieneLlave ? .bien : .apoyo)
        }
    }
}

/// Un aparato de la cuenta, para marcarlo.
struct FilaDeAparato: View
{
    let aparato: ALTDevice
    let marcado: Bool
    let accion: () -> Void

    var body: some View
    {
        FilaMarcada(marcada: marcado, accion: accion) {
            Text(aparato.name.isEmpty ? aparato.identifier : aparato.name)
                .font(.subheadline)
                .foregroundColor(.white)
            Text(aparato.identifier)
                .font(.caption)
                .foregroundColor(.apoyo)
        }
    }
}

/// Un identificador que se escribe a mano y se añade a los marcados.
struct FilaParaEscribir: View
{
    let texto: LocalizedStringKey
    @Binding var valor: String
    let agregar: (String) -> Void

    var body: some View
    {
        HStack(spacing: 12) {
            TextField(texto, text: $valor, prompt: .ejemplo(texto))
                .font(.system(.subheadline, design: .monospaced))
                .disableAutocorrection(true)
            SwiftUI.Button("Add") {
                agregar(self.limpio)
                valor = ""
            }
            .disabled(self.limpio.isEmpty)
            .frame(minWidth: 44, minHeight: 44)
        }
    }

    private var limpio: String { self.valor.trimmingCharacters(in: .whitespacesAndNewlines) }
}

/// Lo que salió bien. Se va solo, con más tiempo cuanto más largo, y se anuncia para quien usa VoiceOver.
private struct AvisoDelPortal: View
{
    let texto: String
    @Binding var a: Bool

    var body: some View
    {
        VStack {
            Spacer()
            if a
            {
                Text(texto)
                    .font(.subheadline.weight(.medium))
                    .foregroundColor(.black)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .background(Color.white)
                    .cornerRadius(20)
                    .shadow(radius: 5)
                    .padding(.horizontal, 16)
                    .transition(.opacity)
                    .accessibilityHidden(true)
                    .task(id: texto) {
                        UIAccessibility.post(notification: .announcement, argument: texto)
                        try? await Task.sleep(nanoseconds: UInt64(max(3, Double(texto.count) / 14) * 1_000_000_000))
                        guard !Task.isCancelled else { return }
                        withAnimation { a = false }
                    }
            }
        }
        .padding(.bottom, 24)
        .animation(.easeInOut, value: a)
        .allowsHitTesting(false)
    }
}
