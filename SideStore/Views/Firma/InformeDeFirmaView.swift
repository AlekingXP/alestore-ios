//
//  InformeDeFirmaView.swift
//  AleStore
//

import SwiftUI

/// Lo que pasó al firmar una app: qué pidió, qué dio Apple, cómo quedó cada parte y qué dijo el iPhone.
struct InformeDeFirmaView: View
{
    let informe: Firma.Informe
    /// Cierra la pantalla cuando se abre sola, encima de otra. Dentro de los ajustes se vuelve con el botón de siempre.
    var alCerrar: (() -> Void)?
    /// Vuelve a firmar la app con los grupos que su código nombra. `true`: la persona dijo que la app es suya, con sus nombres originales.
    var alFirmarOtraVez: ((_ gruposOriginales: Bool) -> Void)?

    @State private var paraCompartir: URL?
    @State private var compartiendo = false
    @State private var noSeCompartio = false
    @State private var preguntaSiEsSuya = false

    /// La pantalla lista para presentarla desde UIKit.
    static func pantalla(_ informe: Firma.Informe, alFirmarOtraVez: ((_ gruposOriginales: Bool) -> Void)? = nil) -> UIViewController
    {
        weak var suya: UIViewController?
        var vista = InformeDeFirmaView(informe: informe)
        vista.alCerrar = { suya?.dismiss(animated: true) }
        if let alFirmarOtraVez
        {
            vista.alFirmarOtraVez = { originales in suya?.dismiss(animated: true) { alFirmarOtraVez(originales) } }
        }
        let pantalla = UINavigationController(rootViewController: UIHostingController(rootView: vista))
        // el fondo es oscuro también en modo claro: sin esto, el título salía negro y «Listo», blanco sobre blanco
        pantalla.navigationBar.overrideUserInterfaceStyle = .dark
        pantalla.navigationBar.tintColor = .white
        suya = pantalla
        return pantalla
    }

    var body: some View
    {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                cabecera
                if let rechazo = informe.rechazo { loQueDijo(rechazo) }
                if hayQueHablarDelGrupo { grupos }
                if !avisos.isEmpty { loQueHayQueSaber }
                if !informe.capacidades.isEmpty { capacidades }
                if !informe.partes.isEmpty { partes }
                if let archivos = informe.archivos { losArchivos(archivos) }
            }
            .padding(.horizontal, 16)
            .padding(.top, 16)
            .padding(.bottom, 32)
        }
        .background(Color(uiColor: .settingsBackground).ignoresSafeArea())
        .navigationTitle("Signing Report")
        #if !os(tvOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            // con su color puesto: iOS 27 no usa el de la barra y sobre el morado los pinta de negro
            ToolbarItem(placement: .navigationBarLeading) {
                if let alCerrar { SwiftUI.Button(action: alCerrar) { Text("Done").foregroundColor(.white) } }
            }
            ToolbarItem(placement: .navigationBarTrailing) {
                SwiftUI.Button(action: compartir) { Image(systemName: "square.and.arrow.up").foregroundColor(.white) }
                    .accessibilityLabel(Text("Share Report"))
            }
        }
        .alert("Did you make this app?", isPresented: $preguntaSiEsSuya) {
            SwiftUI.Button("Yes, use its name") { alFirmarOtraVez?(true) }
            SwiftUI.Button("Cancel", role: .cancel) {}
        } message: {
            Text("A group belongs to whoever registers it first. If the app is someone else's, registering its group takes the name away from its author. What the app already shared with its widget starts over.")
        }
        .sheet(isPresented: $compartiendo) {
            if let paraCompartir { ActivityViewController(items: [paraCompartir]) }
        }
        .alert("The report couldn't be saved to share it", isPresented: $noSeCompartio) {
            SwiftUI.Button("OK", role: .cancel) {}
        } message: {
            Text("There may be no space left on the iPhone.")
        }
    }
    
    // MARK: Arriba
    
    private var cabecera: some View
    {
        VStack(alignment: .leading, spacing: 8) {
            Text(informe.app.nombre)
                .font(.system(size: 24, weight: .bold))
                .foregroundColor(.white)
            Text("\(informe.app.version), \(informe.cuando.formatted(date: .abbreviated, time: .shortened))")
                .font(.system(size: 15))
                .foregroundColor(Color.white.opacity(0.75))
            EstadoDeFirma(estado: informe.resumen)
            if informe.firmoCon == "anterior"
            {
                Text("Signed with the previous engine")
                    .font(.system(size: 13))
                    .foregroundColor(Color.white.opacity(0.75))
            }
        }
        .padding(.horizontal, 16)
    }
    
    private func loQueDijo(_ rechazo: Firma.Informe.Rechazo) -> some View
    {
        SeccionDeFirma(titulo: "WHAT THE IPHONE SAID") {
            VStack(alignment: .leading, spacing: 8) {
                if let significa = rechazo.significa
                {
                    Text(significa)
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundColor(.white)
                }
                Text(rechazo.mensaje)
                    .font(.system(size: 13, design: .monospaced))
                    .foregroundColor(Color.white.opacity(0.85))
                    .seleccionable()
            }
            .padding(16)
        }
    }
    
    /// Los grupos que quedaron en la firma con el sufijo de la cuenta.
    private var renombrados: [Firma.Renombre]
    {
        informe.capacidades.flatMap { $0.renombres ?? [] }.reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
    }

    /// AleStore busca el suyo por el nombre que lleva su firma, así que en su propio informe no hay nada que decidir.
    private var hayQueHablarDelGrupo: Bool
    {
        !informe.app.identificadorFirmado.isAltStoreAppID && !(informe.gruposEscritos.isEmpty && renombrados.isEmpty)
    }

    private var grupos: some View
    {
        let sinDeclarar = renombrados.isEmpty
        let titulo: LocalizedStringKey = sinDeclarar ? "The app names a group it doesn't declare" : "Its group has another name in your account"
        let nota: LocalizedStringKey = !sinDeclarar
            ? "To iOS they are two different groups. The app finds its own only if it reads the name from its signature."
            : alFirmarOtraVez != nil
            ? "The name is written in its code, which is a hint and not proof that it uses it. Add it if you know the app needs it."
            : "The name is written in its code, which is a hint and not proof that it uses it. To add it, touch and hold the app in My Apps and open this report from there."
        let nombres = sinDeclarar ? Set(informe.gruposEscritos.values.flatMap { $0 }).sorted() : renombrados.map(\.autorizado)

        return SeccionDeFirma(titulo: "APP GROUP", nota: nota) {
            VStack(alignment: .leading, spacing: 8) {
                Text(titulo)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundColor(.white)
                Text(nombres.joined(separator: "\n"))
                    .font(.system(size: 13, design: .monospaced))
                    .foregroundColor(Color.white.opacity(0.85))
                    .seleccionable()
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(16)

            if let alFirmarOtraVez
            {
                if sinDeclarar
                {
                    RayaDeFirma()
                    orden("Add the group and sign again") { alFirmarOtraVez(false) }
                }
                RayaDeFirma()
                orden("It's my app: use the original name") { preguntaSiEsSuya = true }
            }
        }
    }

    private func orden(_ texto: LocalizedStringKey, _ hace: @escaping () -> Void) -> some View
    {
        SwiftUI.Button(action: hace) {
            Text(texto)
                .font(.system(size: 17, weight: .bold))
                .foregroundColor(.white)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, minHeight: 50, alignment: .leading)
                .padding(.horizontal, 16)
        }
    }

    // MARK: Lo que hay que saber
    
    private struct Aviso: Identifiable
    {
        let hallazgo: Firma.Hallazgo
        /// Cada detalle una vez, con las partes a las que les pasa.
        var detalles: [(que: String, partes: [String])] = []
        var id: String { hallazgo.codigo }
    }

    /// Un aviso por código. Primero lo grave.
    private var avisos: [Aviso]
    {
        var salen: [Aviso] = []
        for h in informe.hallazgos
        {
            let i = salen.firstIndex { $0.id == h.codigo } ?? salen.endIndex
            if i == salen.endIndex { salen.append(Aviso(hallazgo: h)) }

            // sin su nombre, «Apple no dejó activarla» no dice cuál
            var que = h.detalle
            if h.codigo.hasPrefix("ENT"), let nombre = Firma.Contrato.capacidad(de: h.clave)?.nombre, !que.contains(nombre) { que = que.isEmpty ? nombre : "\(nombre): \(que)" }
            // lo que ya dice el título, o la respuesta del iPhone de más arriba, no se repite
            if que == h.usuario || que == informe.rechazo?.significa { que = "" }
            if que.isEmpty, h.parte.isEmpty { continue }

            if let j = salen[i].detalles.firstIndex(where: { $0.que == que })
            {
                if !salen[i].detalles[j].partes.contains(h.parte) { salen[i].detalles[j].partes.append(h.parte) }
            }
            else { salen[i].detalles.append((que, [h.parte])) }
        }
        let orden = ["grave": 0, "aviso": 1]
        return salen.enumerated().sorted { (orden[$0.element.hallazgo.gravedad] ?? 2, $0.offset) < (orden[$1.element.hallazgo.gravedad] ?? 2, $1.offset) }.map(\.element)
    }

    /// Lo que le pasa solo a la app va sin decirlo. Si no, se nombra cada parte.
    private func escrito(_ detalle: (que: String, partes: [String])) -> String
    {
        if detalle.partes == [""] { return detalle.que }
        let nombres = detalle.partes.map { $0.isEmpty ? informe.app.nombre : ($0 as NSString).lastPathComponent }.joined(separator: ", ")
        return detalle.que.isEmpty ? nombres : "\(nombres): \(detalle.que)"
    }
    
    private var loQueHayQueSaber: some View
    {
        SeccionDeFirma(titulo: "WHAT TO KNOW") {
            ForEach(avisos) { aviso in
                if aviso.id != avisos.first?.id { RayaDeFirma() }
                fila(aviso)
            }
        }
    }
    
    private func fila(_ aviso: Aviso) -> some View
    {
        let h = aviso.hallazgo
        let (icono, color): (String, Color) = h.gravedad == "grave" ? ("xmark.octagon.fill", EstadoDeFirma.color(.falla)) : h.gravedad == "aviso" ? ("exclamationmark.triangle.fill", EstadoDeFirma.color(.avisos)) : ("info.circle.fill", .white)
        return HStack(alignment: .top, spacing: 12) {
            Image(systemName: icono)
                .foregroundColor(color)
                .frame(width: 24)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) {
                Text(h.usuario)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundColor(.white)
                ForEach(aviso.detalles.map(escrito), id: \.self) { detalle in
                    Text(detalle)
                        .font(.system(size: 15))
                        .foregroundColor(Color.white.opacity(0.85))
                }
                Text(h.recomendacion)
                    .font(.system(size: 15))
                    .foregroundColor(Color.white.opacity(0.85))
                Text(h.codigo)
                    .font(.system(size: 13, design: .monospaced))
                    .foregroundColor(Color.white.opacity(0.85))
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
    }
    
    // MARK: Capacidades
    
    private var capacidades: some View
    {
        SeccionDeFirma(titulo: "CAPABILITIES THE APP ASKS FOR") {
            ForEach(Array(informe.capacidades.enumerated()), id: \.offset) { i, c in
                if i > 0 { RayaDeFirma() }
                capacidad(c)
            }
        }
    }
    
    private func capacidad(_ c: Firma.Fila) -> some View
    {
        let quedo: LocalizedStringKey = c.resultado == "compatible" ? "Kept" : c.queda != nil ? "Kept with changes" : "Not in the signature"
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(c.nombre)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundColor(.white)
                Spacer()
                Text(quedo)
                    .font(.system(size: 15))
                    .foregroundColor(c.resultado == "compatible" ? .white : EstadoDeFirma.color(c.queda != nil ? .avisos : .falla))
            }
            if !c.parte.isEmpty
            {
                Text((c.parte as NSString).lastPathComponent)
                    .font(.system(size: 13))
                    .foregroundColor(Color.white.opacity(0.85))
            }
            if let queda = c.queda ?? c.pedido, queda != .booleano(true)
            {
                Text(queda.legible)
                    .font(.system(size: 13, design: .monospaced))
                    .foregroundColor(Color.white.opacity(0.85))
                    .seleccionable()
            }
            if c.queda == nil, let sinElla = c.sinElla
            {
                Text(sinElla)
                    .font(.system(size: 15))
                    .foregroundColor(Color.white.opacity(0.85))
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(16)
    }
    
    // MARK: Partes y archivos
    
    private var partes: some View
    {
        SeccionDeFirma(titulo: "EACH PART OF THE APP", nota: "What an iPhone requires of every program before letting it run: its signature, its contents, its profile and its permissions.") {
            ForEach(Array(informe.partes.enumerated()), id: \.offset) { i, p in
                if i > 0 { RayaDeFirma() }
                parte(p)
            }
        }
    }
    
    private func parte(_ p: Firma.Parte) -> some View
    {
        let bien = p.estado == "bien"
        let que: LocalizedStringKey
        switch p.tipo
        {
        case "app": que = "App"
        case "extension": que = "Extension"
        case "biblioteca": que = "Library"
        case "app_anidada": que = "App inside the app"
        default: que = "Program"
        }
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Image(systemName: bien ? "checkmark.circle.fill" : "xmark.octagon.fill")
                    .foregroundColor(EstadoDeFirma.color(bien ? .bien : .falla))
                    .frame(width: 24)
                    .accessibilityLabel(Text(bien ? "Fine" : "Fails"))
                Text((p.ruta as NSString).lastPathComponent)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundColor(.white)
                Spacer()
                Text(que)
                    .font(.system(size: 15))
                    .foregroundColor(Color.white.opacity(0.85))
            }
            ForEach((p.revisiones ?? []).filter { !$0.bien }, id: \.que) { r in
                Text(r.detalle)
                    .font(.system(size: 15))
                    .foregroundColor(Color.white.opacity(0.85))
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(16)
    }
    
    private func losArchivos(_ a: Firma.Archivos) -> some View
    {
        SeccionDeFirma(titulo: "WHAT SIGNING CHANGED", nota: "Compared with the app as it was downloaded.") {
            VStack(alignment: .leading, spacing: 6) {
                Text("Files left the same: \(a.iguales). Programs signed: \(a.programasFirmados).")
                    .font(.system(size: 17))
                    .foregroundColor(.white)
                if informe.comparacion?.cuenta["con_codigo_cambiado"] == 0
                {
                    Text("The code of its programs is the same as before.")
                        .font(.system(size: 15))
                        .foregroundColor(Color.white.opacity(0.85))
                }
                ForEach(Array(a.inesperados.prefix(20).enumerated()), id: \.offset) { _, x in
                    Text("\(x.ruta) (\(x.que))")
                        .font(.system(size: 13, design: .monospaced))
                        .foregroundColor(EstadoDeFirma.color(.falla))
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(16)
        }
    }
    
    // MARK: Compartir
    
    /// Lo que se comparte va sin el equipo de la cuenta ni el nombre del titular.
    private func compartir()
    {
        let nombre = informe.app.nombre.components(separatedBy: CharacterSet(charactersIn: "/\\:")).joined(separator: " ")
        let sitio = FileManager.default.temporaryDirectory.appendingPathComponent("Informe de firma, \(nombre).json")
        do
        {
            try informe.saneado().write(to: sitio, options: .atomic)
            paraCompartir = sitio
            compartiendo = true
        }
        catch { noSeCompartio = true }
    }
}

private extension View
{
    @ViewBuilder func seleccionable() -> some View
    {
        #if os(tvOS)
        self
        #else
        self.textSelection(.enabled)
        #endif
    }
}
