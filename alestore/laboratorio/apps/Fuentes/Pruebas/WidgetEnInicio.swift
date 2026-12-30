import XCTest

// Suma en la app, pone su widget en la pantalla de inicio y mira en la app qué leyó el widget.
// La app y el widget son dos procesos con dos firmas: si el número llega, comparten de verdad.
final class WidgetEnInicio: XCTestCase {
    private let inicio = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    private let app = XCUIApplication()

    func testElWidgetLeeLoQueEscribioLaApp() throws {
        continueAfterFailure = false
        app.launch()
        app.buttons["Sumar uno"].tap()
        let contador = app.staticTexts["contador"].label
        ponerElWidget()

        let lectura = app.staticTexts.matching(NSPredicate(format: "label ENDSWITH %@", ".d.widget leyó \(contador)")).firstMatch
        var leyo = false
        for _ in 0..<6 where !leyo {
            app.activate()
            leyo = lectura.waitForExistence(timeout: 10)
            if !leyo {
                XCUIDevice.shared.press(.home)
                sleep(5)
            }
        }
        foto("app")
        XCTAssertTrue(leyo, "El widget no dejó en la carpeta del grupo que leyó \(contador)")
    }

    private func ponerElWidget() {
        XCUIDevice.shared.press(.home)
        // Mantener pulsado un hueco de la pantalla de inicio la pone en modo de edición.
        inicio.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.72)).press(forDuration: 2)
        // Desde iOS 18 «Add Widget» está dentro de «Edit». Antes era el botón de más.
        let editar = inicio.buttons["Edit"].firstMatch
        if editar.waitForExistence(timeout: 5) { editar.tap() }
        toca(inicio.buttons.matching(NSPredicate(format: "label CONTAINS 'Add Widget'")).firstMatch, "el botón de añadir un widget")

        let buscar = inicio.searchFields.firstMatch
        toca(buscar, "el buscador de widgets")
        buscar.typeText("PruebaD")
        toca(inicio.cells.containing(NSPredicate(format: "label CONTAINS 'PruebaD'")).firstMatch, "PruebaD en la lista de widgets")
        toca(inicio.buttons.matching(NSPredicate(format: "label CONTAINS 'Add Widget'")).firstMatch, "el botón que pone el widget")
        XCUIDevice.shared.press(.home)
        sleep(3)
        foto("inicio")
    }

    private func toca(_ elemento: XCUIElement, _ que: String) {
        let esta = elemento.waitForExistence(timeout: 20)
        if !esta {
            foto("falta")
            print(inicio.debugDescription)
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
