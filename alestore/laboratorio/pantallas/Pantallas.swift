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
    
    /// Lo que no llegó a instalarse va en la carpeta `intentos/`, como en la app.
    static var archivos: [String]
    {
        ["", "intentos/"].flatMap { donde in
            ((try? FileManager.default.contentsOfDirectory(atPath: Bundle.main.resourceURL!.appendingPathComponent("informes/" + donde).path)) ?? []).filter { $0.hasSuffix(".json") }.map { donde + $0.dropLast(5) }.sorted()
        }
    }
    
    /// Un informe se abre como lo abre la app. La lista vive dentro de los ajustes: aquí va en una barra con los colores de la suya (Settings.storyboard).
    static func pantalla(_ cual: String) -> UIViewController
    {
        let datos = try? Data(contentsOf: Bundle.main.resourceURL!.appendingPathComponent("informes/\(cual).json"))
        if let informe = datos.flatMap({ try? Firma.Informe.lector.decode(Firma.Informe.self, from: $0) }) { return InformeDeFirmaView.pantalla(informe, esIntento: cual.hasPrefix("intentos/")) { _ in } }
        Firma.vacio = cual == "vacia"
        let ajustes = UINavigationController(rootViewController: cual == "buscador" ? UIHostingController(rootView: ListaConBuscador()) : UIHostingController(rootView: MotorDeFirmaView()))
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

/// Una lista morada de Ajustes con buscador y un campo vacío. El buscador lo pinta iOS en la barra, y de día lo escribía en negro sobre el morado.
private struct ListaConBuscador: View
{
    @State private var busca = ""

    var body: some View
    {
        List {
            SeccionDeAjustes(titulo: "Device Information") { TextField("Device Name", text: .constant(""), prompt: .ejemplo("Device Name")) }
        }
        .searchable(text: $busca, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search Profiles")
        .aspectoDeAjustes()
        .navigationTitle("Profiles")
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
    /// Un simulador sin tarjeta gráfica, como los de GitHub, deja en negro lo que mida más de 4096 puntos de alto. Lo que no cabe va en otra foto, deslizado.
    private static let tope: CGFloat = 1900
    
    static func hacer() async
    {
        guard let escena = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first else { return }
        let sale = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let idioma = UserDefaults.standard.string(forKey: "idioma") ?? "es"
        for cual in ["lista", "vacia", "buscador"] + Pantallas.archivos
        {
            for (ancho, estilo) in [(375.0, UIUserInterfaceStyle.dark), (375, .light), (430, .dark)]
            {
                let ventana = UIWindow(windowScene: escena)
                ventana.overrideUserInterfaceStyle = estilo
                ventana.rootViewController = Pantallas.pantalla(cual)
                ventana.frame = CGRect(x: 0, y: 0, width: ancho, height: 800)
                ventana.isHidden = false
                await Self.espera(0.6)
                let lista = Self.lista(en: ventana)
                // se estira hasta que quepa lo que hay que deslizar, o hasta donde se puede pintar
                if let lista
                {
                    let sobra = lista.contentSize.height + lista.adjustedContentInset.top + lista.adjustedContentInset.bottom - lista.bounds.height
                    if sobra > 0 { ventana.frame.size.height = min(ventana.frame.height + sobra, Self.tope) }
                    await Self.espera(0.6)
                    if lista.contentSize.width > lista.bounds.width + 0.5 { Self.apunta("SE SALE \(cual) a \(Int(ancho)): \(lista.contentSize.width)") }
                }
                let nombre = "\(idioma)-\(cual.replacingOccurrences(of: "intentos/", with: ""))-\(Int(ancho))-\(estilo == .dark ? "oscuro" : "claro")"
                for trozo in 1 ... 9
                {
                    let forma = UIGraphicsImageRendererFormat()
                    forma.scale = 2
                    let foto = UIGraphicsImageRenderer(size: ventana.bounds.size, format: forma).image { _ in ventana.drawHierarchy(in: ventana.bounds, afterScreenUpdates: true) }
                    try? foto.pngData()?.write(to: sale.appendingPathComponent("\(nombre)-\(trozo).png"))
                    Self.apunta("\(Self.pintada(foto) ? "FOTO" : "EN BLANCO") \(nombre)-\(trozo) \(Int(ventana.bounds.height))")
                    guard let lista, case let fin = lista.contentSize.height + lista.adjustedContentInset.bottom - lista.bounds.height, lista.contentOffset.y < fin - 1 else { break }
                    // con un poco de lo anterior, para que se vea que siguen
                    lista.contentOffset.y = min(lista.contentOffset.y + lista.bounds.height - lista.adjustedContentInset.top - lista.adjustedContentInset.bottom - 60, fin)
                    await Self.espera(0.5)
                }
                ventana.isHidden = true
            }
        }
        Self.apunta("FIN \(idioma)")
    }
    
    /// Va a un archivo, y no solo a la consola: en un Mac de GitHub se perdió una vez la mitad de lo que se había escrito en ella.
    private static func apunta(_ que: String)
    {
        print(que)
        let sitio = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("fotos-\(UserDefaults.standard.string(forKey: "idioma") ?? "es").txt")
        let antes = (try? String(contentsOf: sitio, encoding: .utf8)) ?? ""
        try? (antes + que + "\n").write(to: sitio, atomically: true, encoding: .utf8)
    }
    
    /// Una foto de un solo color es que no se pintó nada.
    private static func pintada(_ foto: UIImage) -> Bool
    {
        guard let imagen = foto.cgImage else { return false }
        var puntos = [UInt8](repeating: 0, count: 64 * 64)
        puntos.withUnsafeMutableBytes { (x: UnsafeMutableRawBufferPointer) -> Void in
            let lienzo = CGContext(data: x.baseAddress, width: 64, height: 64, bitsPerComponent: 8, bytesPerRow: 64, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
            lienzo?.draw(imagen, in: CGRect(x: 0, y: 0, width: 64, height: 64))
        }
        return Int(puntos.max()!) - Int(puntos.min()!) > 20
    }
    
    private static func espera(_ segundos: Double) async { try? await Task.sleep(nanoseconds: UInt64(segundos * 1e9)) }
    
    private static func lista(en vista: UIView) -> UIScrollView?
    {
        if let suya = vista as? UIScrollView { return suya }
        return vista.subviews.lazy.compactMap { Self.lista(en: $0) }.first
    }
}
