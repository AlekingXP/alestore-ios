import XCTest

// Suma en la app, pone su widget en la pantalla de inicio y mira en la app qué leyó el widget.
// La app y el widget son dos procesos con dos firmas: si el número llega, comparten de verdad.
final class WidgetEnInicio: XCTestCase {
    private let inicio = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    private let app = XCUIApplication()

    func testElWidgetLeeLoQueEscribioLaApp() throws {
        continueAfterFailure = false
        app.launch()
        baja(hasta: app.buttons["Sumar uno"])
        app.buttons["Sumar uno"].tap()
        let contador = app.staticTexts["contador"].label
        foto("1 app")

        irAInicio()
        ponerElWidget()

        let lectura = app.staticTexts.matching(NSPredicate(format: "label ENDSWITH %@", ".d.widget leyó \(contador)")).firstMatch
        var leyo = false
        for _ in 0..<6 where !leyo {
            app.activate()
            baja(hasta: lectura)
            leyo = lectura.waitForExistence(timeout: 5)
            if !leyo {
                irAInicio()
                sleep(5)
            }
        }
        foto("6 app")
        XCTAssertTrue(leyo, "El widget no dejó en la carpeta del grupo que leyó \(contador)")
    }

    // La lista solo tiene en pantalla lo que cabe.
    private func baja(hasta elemento: XCUIElement) {
        for _ in 0..<4 where !(elemento.waitForExistence(timeout: 3) && elemento.isHittable) { app.swipeUp() }
    }

    private func irAInicio() {
        XCUIDevice.shared.press(.home)
        if !app.wait(for: .runningBackground, timeout: 8) {
            // En algunos modelos el botón no contesta: se sale con el dedo, de abajo hacia arriba.
            inicio.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.995))
                .press(forDuration: 0.05, thenDragTo: inicio.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4)))
            _ = app.wait(for: .runningBackground, timeout: 8)
        }
        sleep(2)
    }

    private func ponerElWidget() {
        // Mantener pulsado un hueco de la pantalla de inicio la pone en modo de edición. Un Mac lento no siempre lo entiende a la primera.
        // Desde iOS 18 «Add Widget» está dentro de «Edit». Antes era el botón de más.
        let editar = inicio.buttons["Edit"].firstMatch
        let anadir = inicio.buttons.matching(NSPredicate(format: "label CONTAINS 'Add Widget'")).firstMatch
        for alto in [0.7, 0.62, 0.7, 0.62] where !editar.exists && !anadir.exists {
            inicio.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: alto)).press(forDuration: 3)
            _ = editar.waitForExistence(timeout: 8)
        }
        foto("2 edición")
        if editar.exists { editar.tap() }
        toca(anadir, "el botón de añadir un widget")
        sleep(3)
        foto("3 galería")

        let buscar = inicio.searchFields.firstMatch
        toca(buscar, "el buscador de widgets")
        buscar.typeText("PruebaD")
        sleep(3)
        foto("4 búsqueda")
        let suyo = NSPredicate(format: "label CONTAINS 'PruebaD' AND NOT label CONTAINS 'EnPantalla'")
        let celda = inicio.cells.matching(suyo).firstMatch
        toca(celda.waitForExistence(timeout: 5) ? celda : inicio.cells.containing(suyo).firstMatch, "PruebaD en la lista de widgets")
        toca(inicio.buttons.matching(NSPredicate(format: "label CONTAINS 'Add Widget'")).firstMatch, "el botón que pone el widget")
        sleep(2)
        XCUIDevice.shared.press(.home)
        sleep(6)
        foto("5 inicio")
    }

    private func toca(_ elemento: XCUIElement, _ que: String) {
        let esta = elemento.waitForExistence(timeout: 20)
        if !esta {
            foto("falta")
            print("FALTA \(que)\n" + inicio.debugDescription)
        }
        XCTAssertTrue(esta, "No apareció \(que)")
        elemento.tap()
    }

    private func foto(_ nombre: String) {
        let foto = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        foto.name = nombre
        foto.lifetime = .keepAlways
        add(foto)
    }
}
