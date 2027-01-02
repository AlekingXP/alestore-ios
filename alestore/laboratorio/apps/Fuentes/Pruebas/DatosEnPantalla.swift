import UIKit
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
        // la hoja la pone otro proceso, y el simulador no siempre deja leer sus textos: entonces se sabe porque tapa el botón
        let hoja = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'PruebaD-resultado'")).firstMatch
        let (boton, limite) = (app.buttons["Compartir el resultado"], Date() + 20)
        while !hoja.waitForExistence(timeout: 2), boton.isHittable, Date() < limite {}
        foto("4 compartir")
        XCTAssertTrue(hoja.exists || !boton.isHittable, "No salió la hoja de compartir. En la pantalla hay: \(app.loQueSeLee)")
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

// Aparte, porque lo que mira es de Apple: contraste, tamaño de lo que se toca, textos cortados y nombres para VoiceOver.
final class LecturaEnPantalla: XCTestCase {
    /// De la letra más grande, la revisión de Apple se queja hasta de un texto suelto. Aquí se pone y se mide: tiene que crecer, y no salirse de la pantalla.
    func testConLaLetraMasGrande() {
        let app = XCUIApplication()
        let resumen = app.staticTexts["resumen"]
        app.launch()
        XCTAssertTrue(resumen.waitForExistence(timeout: 20), "La app no terminó de comprobar los datos")
        let antes = resumen.frame.height
        app.launchArguments = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        app.launch()
        XCTAssertTrue(app.recorre(hasta: resumen), "Con la letra más grande no se llega al resumen")
        foto("5 con la letra más grande")
        XCTAssertGreaterThan(resumen.frame.height, antes * 1.8, "El resumen no creció")
        XCTAssertTrue(app.frame.insetBy(dx: 0, dy: -5000).contains(resumen.frame), "El resumen se sale: \(resumen.frame)")
    }

    func testSePuedeLeerYTocar() throws {
        guard #available(iOS 17.0, *) else { throw XCTSkip("La revisión de accesibilidad llegó con iOS 17") }
        let app = XCUIApplication()
        app.launch()
        XCTAssertTrue(app.staticTexts["resumen"].waitForExistence(timeout: 20), "La app no terminó de comprobar los datos")
        for _ in 0..<6 {
            // entre la barra de arriba y el borde de abajo: lo que asoma a medias está tapado, y al seguir bajando sale entero
            let seVe = app.frame.inset(by: UIEdgeInsets(top: app.navigationBars.firstMatch.frame.maxY, left: 0, bottom: 34, right: 0))
            try app.performAccessibilityAudit { queja in
                // sin el nombre de lo que falla, la queja de Apple no dice dónde mirar
                let (donde, nombre) = (queja.element?.frame ?? .null, queja.element?.label ?? "")
                let que = "\(queja.compactDescription): «\(nombre)» \(queja.element?.identifier ?? "") \(donde)"
                // un identificador como com.ejemplo.app no es una palabra, y es lo que hay que enseñar
                let esUnIdentificador = nombre.range(of: "^[A-Za-z0-9-]+([.][A-Za-z0-9-]+)+$", options: .regularExpression) != nil
                let seSabe = queja.auditType == .dynamicType || (queja.auditType == .sufficientElementDescription && esUnIdentificador)
                if seSabe { print("NO CUENTA \(que)") }
                // a veces la queja no dice de qué elemento es, y no hay dónde mirar: queda escrita, con una foto de la pantalla
                else if queja.element == nil || donde.isNull { print("SIN ELEMENTO \(que) \(queja.detailedDescription)"); self.foto("6 queja sin elemento") }
                else if seVe.contains(donde) { XCTFail(que) } else { print("NO CUENTA, está tapado: \(que)") }
                return true
            }
            app.swipeUp()
        }
    }
}
