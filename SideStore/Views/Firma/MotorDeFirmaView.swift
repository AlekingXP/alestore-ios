//
//  MotorDeFirmaView.swift
//  AleStore
//

import SwiftUI

/// Los informes de las apps firmadas y con qué motor se firma.
struct MotorDeFirmaView: View
{
    @State private var usaElAnterior = UserDefaults.standard.usaMotorAnterior
    @State private var informes: [Firma.Informe] = []
    /// Los intentos que vinieron después y no llegaron a instalarse.
    @State private var intentos: [Firma.Informe] = []

    var body: some View
    {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                if !intentos.isEmpty { losIntentos }
                losInformes

                SeccionDeFirma(titulo: "MOTOR", nota: "Enciéndelo solo si una app que funcionaba deja de hacerlo después de volver a firmarla. Vale desde la próxima app que firmes.") {
                    Toggle(isOn: Binding(
                        get: { usaElAnterior },
                        set: { nuevo in
                            usaElAnterior = nuevo
                            UserDefaults.standard.usaMotorAnterior = nuevo
                        }
                    )) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Usar el motor anterior")
                                .font(.headline)
                                .foregroundColor(.white)
                            Text("El de SideStore. Pierde los permisos que añades a mano.")
                                .font(.subheadline)
                                .foregroundColor(.apoyo)
                        }
                        .fixedSize(horizontal: false, vertical: true)
                    }
                    .tint(.green)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 16)
            .padding(.bottom, 32)
        }
        .background(Color(uiColor: .settingsBackground).ignoresSafeArea())
        .navigationTitle("Firma de apps")
        #if !os(tvOS)
        .navigationBarTitleDisplayMode(.large)
        #endif
        .onAppear {
            informes = Firma.informes.todos()
            intentos = Firma.informes.pendientes()
        }
    }

    /// Aparte de los informes: lo que falló no es lo que hay en el iPhone.
    private var losIntentos: some View
    {
        SeccionDeFirma(titulo: "NO LLEGARON A INSTALARSE", nota: "Lo último que se intentó con estas apps. Si ya tenías una instalada, su informe sigue abajo.") {
            ForEach(intentos) { x in
                if x.id != intentos.first?.id { RayaDeFirma() }
                NavigationLink(destination: InformeDeFirmaView(informe: x, esIntento: true)) { fila(x) }
            }
        }
    }

    private var losInformes: some View
    {
        SeccionDeFirma(titulo: "INFORMES") {
            if informes.isEmpty
            {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Todavía no hay informes")
                        .font(.headline)
                        .foregroundColor(.white)
                    Text("Instala una app, o vuelve a firmar una desde «Mis apps», y aquí estará lo que pasó.")
                        .font(.subheadline)
                        .foregroundColor(.apoyo)
                }
                .fixedSize(horizontal: false, vertical: true)
                .padding(16)
            }
            ForEach(informes) { x in
                if x.id != informes.first?.id { RayaDeFirma() }
                NavigationLink(destination: InformeDeFirmaView(informe: x, intento: intentos.first { $0.id == x.id })) { fila(x) }
            }
        }
    }

    private func fila(_ x: Firma.Informe) -> some View
    {
        HStack(spacing: 12) {
            IconoDeFirma(nombre: EstadoDeFirma.icono(x.resumen), color: EstadoDeFirma.color(x.resumen))
            VStack(alignment: .leading, spacing: 2) {
                Text(x.app.nombre)
                    .font(.headline)
                    .foregroundColor(.white)
                Text(EstadoDeFirma.texto(x.resumen))
                    .font(.footnote.weight(.semibold))
                    .foregroundColor(EstadoDeFirma.color(x.resumen))
                Text([x.app.version, Firma.fecha(x.cuando, conHora: true)].filter { !$0.isEmpty }.joined(separator: ", "))
                    .font(.footnote)
                    .foregroundColor(.apoyo)
            }
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundColor(.apoyo)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(minHeight: 60)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}
