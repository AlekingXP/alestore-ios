//
//  Sonidos.swift
//  AleStore
//
//  Los mismos sonidos de la tienda web. La receta está en alestore/sonidos/dibujar.py.
//

import UIKit
import UIKit.UIGestureRecognizerSubclass
import AudioToolbox

extension UserDefaults
{
    /// Encendidos mientras nadie diga lo contrario.
    var sonidosAlTocar: Bool {
        get { self.object(forKey: "sonidosAlTocar") as? Bool ?? true }
        set { self.set(newValue, forKey: "sonidosAlTocar") }
    }
}

enum Sonido: String
{
    /// El botón principal de una tarjeta: instalar, abrir, renovar.
    case toque
    /// Cualquier otro botón.
    case clic
    /// Una fila o una tarjeta que lleva a otra pantalla.
    case roce
    case enciende
    case apaga
    case bien
    case mal
}

/// Salen como sonidos del sistema: el interruptor de silencio del iPhone los calla, siguen el volumen del timbre
/// y no cortan la música ni tocan la sesión de audio que mantiene viva la app al instalar.
@MainActor
final class Sonidos
{
    static let shared = Sonidos()

    private static let pestanas = 5

    private var cargados: [String: SystemSoundID] = [:]

    func suena(_ sonido: Sonido)
    {
        self.toca("son-\(sonido.rawValue)")
    }

    /// La gota sube de tono con cada pestaña.
    func gota(_ puesto: Int)
    {
        self.toca("son-gota-\(min(max(puesto, 0), Self.pestanas - 1))")
    }

    /// El primer sonido tarda si hay que leer su archivo en ese momento.
    func preparar()
    {
        guard self.cargados.isEmpty else { return }

        let nombres = (0 ..< Self.pestanas).map { "son-gota-\($0)" } + [Sonido.toque, .clic, .roce, .enciende, .apaga, .bien, .mal].map { "son-\($0.rawValue)" }
        for nombre in nombres
        {
            _ = self.cargar(nombre)
        }
    }

    private func toca(_ nombre: String)
    {
        guard UserDefaults.standard.sonidosAlTocar, let id = self.cargar(nombre) else { return }
        AudioServicesPlaySystemSound(id)
    }

    private func cargar(_ nombre: String) -> SystemSoundID?
    {
        if let id = self.cargados[nombre] { return id }
        guard let url = Bundle.main.url(forResource: nombre, withExtension: "wav") else { return nil }

        var id: SystemSoundID = 0
        guard AudioServicesCreateSystemSoundID(url as CFURL, &id) == kAudioServicesNoError else { return nil }

        self.cargados[nombre] = id
        return id
    }
}

/// Un solo oído para toda la app, como `Tacto` en la tienda web: mira cada toque sin quitárselo a nadie y decide qué suena.
final class OidoDeToques: UIGestureRecognizer, UIGestureRecognizerDelegate
{
    private var inicio = CGPoint.zero
    private weak var interruptor: UISwitch?
    private var estabaEncendido = false

    static func poner(en ventana: UIWindow?)
    {
        guard let ventana, !(ventana.gestureRecognizers ?? []).contains(where: { $0 is OidoDeToques }) else { return }

        ventana.addGestureRecognizer(OidoDeToques())
        Sonidos.shared.preparar()
    }

    init()
    {
        super.init(target: nil, action: nil)

        self.cancelsTouchesInView = false
        self.delaysTouchesBegan = false
        self.delaysTouchesEnded = false
        self.delegate = self
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent)
    {
        guard let toque = touches.first, (event.allTouches?.count ?? 1) == 1 else {
            self.state = .failed
            return
        }

        self.inicio = toque.location(in: nil)
        self.interruptor = Self.subir(desde: toque.view, hasta: UISwitch.self)
        self.estabaEncendido = self.interruptor?.isOn ?? false
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent)
    {
        // Un dedo que se arrastra está moviendo la lista, no tocando. El interruptor sí se puede arrastrar.
        guard self.interruptor == nil, let toque = touches.first else { return }

        let punto = toque.location(in: nil)
        if hypot(punto.x - self.inicio.x, punto.y - self.inicio.y) > 12
        {
            self.state = .failed
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent)
    {
        defer { self.state = .failed }

        if let interruptor = self.interruptor
        {
            let antes = self.estabaEncendido
            // El interruptor cambia justo después de soltar el dedo.
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 80_000_000)
                if interruptor.isOn != antes
                {
                    Sonidos.shared.suena(interruptor.isOn ? .enciende : .apaga)
                }
            }
            return
        }

        if let sonido = Self.queSuena(al: touches.first?.view)
        {
            Sonidos.shared.suena(sonido)
        }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent)
    {
        self.state = .failed
    }

    override func reset()
    {
        super.reset()
        self.interruptor = nil
    }

    override func canPrevent(_ preventedGestureRecognizer: UIGestureRecognizer) -> Bool
    {
        return false
    }

    override func canBePrevented(by preventingGestureRecognizer: UIGestureRecognizer) -> Bool
    {
        return false
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool
    {
        return true
    }
}

private extension OidoDeToques
{
    static func subir<T: UIView>(desde vista: UIView?, hasta tipo: T.Type) -> T?
    {
        var siguiente = vista
        while let actual = siguiente
        {
            if let encontrada = actual as? T { return encontrada }
            siguiente = actual.superview
        }
        return nil
    }

    static func queSuena(al vista: UIView?) -> Sonido?
    {
        // La barra de pestañas pone su propia gota.
        guard Self.subir(desde: vista, hasta: UITabBar.self) == nil else { return nil }

        var siguiente = vista
        while let actual = siguiente
        {
            if actual is UITextField || actual is UITextView || actual is UISlider { return nil }

            if let control = actual as? UIControl
            {
                guard control.isEnabled else { return nil }
                return control is PillButton ? .toque : .clic
            }

            // Los botones de un aviso no son controles.
            if NSStringFromClass(type(of: actual)).contains("AlertControllerActionView") { return .clic }

            // Una fila solo suena si de verdad responde al toque.
            if let celda = actual as? UITableViewCell
            {
                guard let tabla = Self.subir(desde: celda, hasta: UITableView.self), tabla.allowsSelection,
                      celda.selectionStyle != .none, let lugar = tabla.indexPath(for: celda)
                else { return nil }

                return (tabla.delegate?.tableView?(tabla, shouldHighlightRowAt: lugar) ?? true) ? .roce : nil
            }

            if let celda = actual as? UICollectionViewCell
            {
                guard let rejilla = Self.subir(desde: celda, hasta: UICollectionView.self), rejilla.allowsSelection,
                      let lugar = rejilla.indexPath(for: celda)
                else { return nil }

                return (rejilla.delegate?.collectionView?(rejilla, shouldHighlightItemAt: lugar) ?? true) ? .roce : nil
            }

            siguiente = actual.superview
        }

        return nil
    }
}
