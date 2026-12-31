// Guarda una foto entera de cada pantalla de «Firma de apps», en los dos anchos extremos de un iPhone y en claro y oscuro.
// Con `-queda lista`, `-queda vacia` o `-queda 2-grupo-con-otro-nombre` abre esa y se queda, para verla en el teléfono.

import SwiftUI

// Lo poco que estas pantallas usan del resto de la app.

extension UserDefaults
{
    var usaMotorAnterior: Bool
    {
        get { self.bool(forKey: "usaMotorAnterior") }
        set { self.set(newValue, forKey: "usaMotorAnterior") }
    }
}

extension String
{
    var isAltStoreAppID: Bool { self.hasPrefix("net.ale-king-xp.alestore") }
}

extension Firma
{
    @MainActor static var vacio = false
    @MainActor static var informes: Archivador { Archivador(carpeta: Bundle.main.resourceURL!.appendingPathComponent(Self.vacio ? "nada" : "informes")) }
}

@main struct Pantallas: App
{
    private let queda = UserDefaults.standard.string(forKey: "queda")
    
    var body: some Scene
    {
        WindowGroup {
            if let queda { Una(cual: queda).ignoresSafeArea() }
            else { Color.black.task { await Fotos.hacer(); exit(0) } }
        }
    }
    
    static var archivos: [String]
    {
        ((try? FileManager.default.contentsOfDirectory(atPath: Bundle.main.resourceURL!.appendingPathComponent("informes").path)) ?? []).filter { $0.hasSuffix(".json") }.map { String($0.dropLast(5)) }.sorted()
    }
    
    /// Un informe se abre como lo abre la app. La lista vive dentro de los ajustes: aquí va en una barra con los colores de la suya (Settings.storyboard).
    static func pantalla(_ cual: String) -> UIViewController
    {
        let datos = try? Data(contentsOf: Bundle.main.resourceURL!.appendingPathComponent("informes/\(cual).json"))
        if let informe = datos.flatMap({ try? Firma.Informe.lector.decode(Firma.Informe.self, from: $0) }) { return InformeDeFirmaView.pantalla(informe) { _ in } }
        Firma.vacio = cual == "vacia"
        let ajustes = UINavigationController(rootViewController: UIHostingController(rootView: MotorDeFirmaView()))
        ajustes.navigationBar.prefersLargeTitles = true
        ajustes.navigationBar.barStyle = .black
        ajustes.navigationBar.tintColor = .white
        let colores = UINavigationBarAppearance()
        colores.titleTextAttributes = [.foregroundColor: UIColor.white]
        colores.largeTitleTextAttributes = [.foregroundColor: UIColor.white]
        (ajustes.navigationBar.standardAppearance, ajustes.navigationBar.scrollEdgeAppearance) = (colores, colores)
        return ajustes
    }
}

private struct Una: UIViewControllerRepresentable
{
    let cual: String
    func makeUIViewController(context: Context) -> UIViewController { Pantallas.pantalla(self.cual) }
    func updateUIViewController(_ x: UIViewController, context: Context) {}
}

@MainActor enum Fotos
{
    static func hacer() async
    {
        guard let escena = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first else { return }
        let sale = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let idioma = UserDefaults.standard.string(forKey: "idioma") ?? "es"
        for cual in ["lista", "vacia"] + Pantallas.archivos
        {
            for (ancho, estilo) in [(375.0, UIUserInterfaceStyle.dark), (375, .light), (430, .dark)]
            {
                let ventana = UIWindow(windowScene: escena)
                ventana.overrideUserInterfaceStyle = estilo
                ventana.rootViewController = Pantallas.pantalla(cual)
                ventana.frame = CGRect(x: 0, y: 0, width: ancho, height: 800)
                ventana.isHidden = false
                await Self.espera(0.6)
                // se estira hasta que quepa todo lo que hay que deslizar
                if let lista = Self.lista(en: ventana)
                {
                    let sobra = lista.contentSize.height + lista.adjustedContentInset.top + lista.adjustedContentInset.bottom - lista.bounds.height
                    if sobra > 0 { ventana.frame.size.height += sobra }
                    await Self.espera(0.6)
                    if lista.contentSize.width > lista.bounds.width + 0.5 { print("SE SALE \(cual) a \(Int(ancho)): \(lista.contentSize.width)") }
                }
                let forma = UIGraphicsImageRendererFormat()
                forma.scale = 2
                let foto = UIGraphicsImageRenderer(size: ventana.bounds.size, format: forma).image { _ in ventana.drawHierarchy(in: ventana.bounds, afterScreenUpdates: true) }
                let nombre = "\(idioma)-\(cual)-\(Int(ancho))-\(estilo == .dark ? "oscuro" : "claro")"
                try? foto.pngData()?.write(to: sale.appendingPathComponent(nombre + ".png"))
                print("FOTO \(nombre) \(Int(ventana.bounds.height))")
                ventana.isHidden = true
            }
        }
    }
    
    private static func espera(_ segundos: Double) async { try? await Task.sleep(nanoseconds: UInt64(segundos * 1e9)) }
    
    private static func lista(en vista: UIView) -> UIScrollView?
    {
        if let suya = vista as? UIScrollView { return suya }
        return vista.subviews.lazy.compactMap { Self.lista(en: $0) }.first
    }
}
