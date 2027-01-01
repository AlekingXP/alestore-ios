import XCTest

// Lo que la pantalla de la app D dice de sus datos de prueba. Que lo que dice sea verdad lo comprueban probar-logica.sh y «simulador.sh datos».
final class DatosEnPantalla: XCTestCase {
    private let app = XCUIApplication()

    override func setUp() {
        continueAfterFailure = false
    }

    func testAlCerrarYAbrirLosDatosSiguen() {
        app.launch()
        dice("datos", "Bien")
        foto("1 recién abierta")
        app.terminate()
        app.launch()
        dice("cierre", "Bien")
        dice("datos", "Bien")
        foto("2 abierta otra vez")
        // lo que solo se puede demostrar en un iPhone no puede salir como bueno en un simulador
        dice("firma", "Falta por probar")
    }

    func testCambiarLosDatosYCompartir() {
        app.launch()
        dice("datos", "Bien")
        toca("Cambiar los datos")
        dice("datos", "Bien")
        dice("respaldo", "Falta por probar")
        toca("Ver todo el historial")
        let cambio = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Se cambiaron los datos'")).firstMatch
        XCTAssertTrue(app.recorre(hasta: cambio), "El cambio no está en el historial")
        foto("3 historial")
        app.navigationBars.buttons.firstMatch.tap()
        toca("Compartir el resultado")
        let hoja = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'PruebaD-resultado'")).firstMatch
        XCTAssertTrue(hoja.waitForExistence(timeout: 20), "No salió la hoja de compartir con el archivo")
        foto("4 compartir")
    }

    private func dice(_ prueba: String, _ estado: String) {
        let fila = app.descendants(matching: .any).matching(identifier: "prueba-" + prueba).firstMatch
        XCTAssertTrue(app.recorre(hasta: fila), "No está la prueba «\(prueba)»")
        XCTAssertEqual(fila.value as? String, estado, "La prueba «\(prueba)» dice: \(fila.label)")
    }

    private func toca(_ boton: String) {
        XCTAssertTrue(app.recorre(hasta: app.buttons[boton]), "No está el botón «\(boton)»")
        app.buttons[boton].tap()
    }
}

// Aparte, porque lo que mira es de Apple y también se queja de lo suyo: contraste, tamaño de lo que se toca, textos cortados y nombres para VoiceOver.
final class LecturaEnPantalla: XCTestCase {
    func testSePuedeLeerYTocar() throws {
        guard #available(iOS 17.0, *) else { throw XCTSkip("La revisión de accesibilidad llegó con iOS 17") }
        let app = XCUIApplication()
        app.launch()
        XCTAssertTrue(app.staticTexts["resumen"].waitForExistence(timeout: 20), "La app no terminó de comprobar los datos")
        for _ in 0..<6 {
            try app.performAccessibilityAudit()
            app.swipeUp()
        }
    }
}
