import XCTest

extension XCUIApplication {
    /// Una lista solo tiene en pantalla lo que cabe. La recorre hacia abajo, hacia arriba y hacia abajo otra vez.
    @discardableResult
    func recorre(hasta elemento: XCUIElement, pasadas: Int = 3) -> Bool {
        _ = elemento.waitForExistence(timeout: 3)
        for haciaAbajo in [true, false, true].prefix(pasadas) {
            for _ in 0..<12 {
                while !(elemento.exists && elemento.isHittable), seAcerca(a: elemento) {}
                if elemento.exists && elemento.isHittable { return true }
                if haciaAbajo { swipeUp() } else { swipeDown() }
            }
        }
        return false
    }
    
    /// Si ya se sabe que está a menos de una pantalla, un empujón hacia ahí. Un barrido entero se la salta cada vez en un iPhone chico. Dice si sirvió: una fila que
    /// salió de la pantalla puede seguir diciendo el sitio de antes, y empujar hacia él no lleva a nada.
    private func seAcerca(a elemento: XCUIElement) -> Bool {
        /// A cuánto está del centro, en pantallas.
        func lejos() -> CGFloat? {
            guard elemento.exists, case let (sitio, pantalla) = (elemento.frame, frame), !sitio.isEmpty, !pantalla.isEmpty else { return nil }
            return (sitio.midY - pantalla.midY) / pantalla.height
        }
        guard let antes = lejos(), (0.05...1).contains(abs(antes)) else { return false }
        let empujon = max(-0.3, min(0.3, antes)) / 2
        coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5 + empujon))
            .press(forDuration: 0.05, thenDragTo: coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5 - empujon)), withVelocity: .slow, thenHoldForDuration: 0.1)
        return lejos().map { abs($0) < abs(antes) - 0.02 } ?? false
    }
    
    /// Los textos que hay en la pantalla, para decir qué salió en lugar de lo que se esperaba.
    var loQueSeLee: String {
        descendants(matching: .any).allElementsBoundByIndex.prefix(150).map(\.label).filter { !$0.isEmpty }.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }.joined(separator: " | ")
    }
}

extension XCTestCase {
    func foto(_ nombre: String) {
        let foto = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        foto.name = nombre
        foto.lifetime = .keepAlways
        add(foto)
    }
}

extension XCUIScreenshot {
    /// Cuánto se distingue la letra de su fondo, de 1 a 21: el color que más hay en ese sitio contra el que más se le aleja. Lo mide en la foto, porque la
    /// revisión de Apple mira a veces donde el texto ya no está, y dice que no se lee una letra negra sobre blanco.
    func contraste(en sitio: CGRect) -> Double {
        let veces = colores(en: sitio)
        guard let fondo = veces.max(by: { $0.value < $1.value }).map({ Self.luz($0.key) }) else { return 0 }
        // los bordes de las letras son mezclas: un color suelto en menos de ocho puntos no es el de la letra
        let letras = veces.filter { $0.value >= 8 }.map { Self.luz($0.key) }
        return letras.map { (max($0, fondo) + 0.05) / (min($0, fondo) + 0.05) }.max() ?? 0
    }
    
    /// Lo claro que es el fondo de la pantalla, de 0 a 1. Lo mira en el borde izquierdo, donde no llega nada.
    var fondo: Double { colores(en: CGRect(x: 2, y: image.size.height * 0.2, width: 6, height: image.size.height * 0.5)).max { $0.value < $1.value }.map { Self.luz($0.key) } ?? 0 }
    
    private func colores(en sitio: CGRect) -> [UInt32: Int] {
        guard let foto = image.cgImage, image.size.width > 0 else { return [:] }
        let escala = CGFloat(foto.width) / image.size.width
        guard let trozo = foto.cropping(to: sitio.applying(CGAffineTransform(scaleX: escala, y: escala)).integral) else { return [:] }
        let (ancho, alto) = (trozo.width, trozo.height)
        var b = [UInt8](repeating: 0, count: ancho * alto * 4)
        b.withUnsafeMutableBytes { m in
            let lienzo = CGContext(data: m.baseAddress, width: ancho, height: alto, bitsPerComponent: 8, bytesPerRow: ancho * 4,
                                   space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            lienzo?.draw(trozo, in: CGRect(x: 0, y: 0, width: ancho, height: alto))
        }
        var veces: [UInt32: Int] = [:]
        for i in stride(from: 0, to: b.count, by: 4) { veces[UInt32(b[i]) << 16 | UInt32(b[i + 1]) << 8 | UInt32(b[i + 2]), default: 0] += 1 }
        return veces
    }
    
    private static func luz(_ c: UInt32) -> Double {
        func lineal(_ v: UInt32) -> Double {
            let x = Double(v & 0xff) / 255
            return x <= 0.03928 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * lineal(c >> 16) + 0.7152 * lineal(c >> 8) + 0.0722 * lineal(c)
    }
}
