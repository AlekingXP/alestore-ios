import XCTest

extension XCUIApplication {
    /// Una lista solo tiene en pantalla lo que cabe. La recorre hacia abajo, hacia arriba y hacia abajo otra vez.
    @discardableResult
    func recorre(hasta elemento: XCUIElement, pasadas: Int = 3) -> Bool {
        _ = elemento.waitForExistence(timeout: 3)
        for haciaAbajo in [true, false, true].prefix(pasadas) {
            for _ in 0..<12 {
                if elemento.exists && elemento.isHittable { return true }
                if haciaAbajo { swipeUp() } else { swipeDown() }
            }
        }
        return false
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
