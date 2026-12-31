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
    
    var body: some View
    {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                losInformes
                
                SeccionDeFirma(titulo: "ENGINE", nota: "Turn it on only if an app that used to work stops working after signing it again. It applies from the next app you sign.") {
                    Toggle(isOn: Binding(
                        get: { usaElAnterior },
                        set: { nuevo in
                            usaElAnterior = nuevo
                            UserDefaults.standard.usaMotorAnterior = nuevo
                        }
                    )) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Use the previous engine")
                                .font(.system(size: 17, weight: .bold))
                                .foregroundColor(.white)
                            Text("SideStore's. It drops the permissions you add by hand and puts your signing key inside every app.")
                                .font(.system(size: 13))
                                .foregroundColor(Color.white.opacity(0.85))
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
        .navigationTitle("App Signing")
        #if !os(tvOS)
        .navigationBarTitleDisplayMode(.large)
        #endif
        .onAppear { informes = Firma.informes.todos() }
    }
    
    private var losInformes: some View
    {
        SeccionDeFirma(titulo: "REPORTS") {
            if informes.isEmpty
            {
                VStack(alignment: .leading, spacing: 6) {
                    Text("No reports yet")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundColor(.white)
                    Text("Install an app, or sign one again from My Apps, and what happened will be here.")
                        .font(.system(size: 15))
                        .foregroundColor(Color.white.opacity(0.85))
                }
                .fixedSize(horizontal: false, vertical: true)
                .padding(16)
            }
            ForEach(informes) { x in
                if x.id != informes.first?.id { RayaDeFirma() }
                NavigationLink(destination: InformeDeFirmaView(informe: x)) { fila(x) }
            }
        }
    }
    
    private func fila(_ x: Firma.Informe) -> some View
    {
        HStack(spacing: 12) {
            Image(systemName: EstadoDeFirma.icono(x.resumen))
                .foregroundColor(EstadoDeFirma.color(x.resumen))
                .frame(width: 24)
                .accessibilityLabel(Text(EstadoDeFirma.texto(x.resumen)))
            VStack(alignment: .leading, spacing: 2) {
                Text(x.app.nombre)
                    .font(.system(size: 17, weight: .bold))
                    .foregroundColor(.white)
                Text("\(x.app.version), \(x.cuando.formatted(date: .abbreviated, time: .shortened))")
                    .font(.system(size: 13))
                    .foregroundColor(Color.white.opacity(0.85))
            }
            Spacer()
            Image(systemName: "chevron.right")
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(Color.white.opacity(0.4))
                .accessibilityHidden(true)
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 60)
        .contentShape(Rectangle())
    }
}
