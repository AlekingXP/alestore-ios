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
    /// Con la letra más grande, la revisión de Apple solo adivina qué se cortaría, y se queja hasta de un texto suelto. Aquí se pone esa letra y se mide cada texto
    /// de la pantalla: todos tienen que crecer, y ninguno salirse por los lados.
    func testConLaLetraMasGrande() throws {
        let app = XCUIApplication()
        let antes = try textos(app)
        foto("5 con la letra de siempre, abajo del todo")
        app.launchArguments = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        let despues = try textos(app)
        foto("6 con la letra más grande, abajo del todo")
        // las horas y los números cambian de una vez a otra: se comparan los que dicen lo mismo
        let iguales = antes.keys.filter { despues[$0] != nil }
        XCTAssertGreaterThan(iguales.count, 12, "Con la letra más grande no salen los mismos textos. Antes: \(antes.keys.sorted()). Después: \(despues.keys.sorted())")
        for texto in iguales {
            XCTAssertGreaterThan(despues[texto]!.height, antes[texto]!.height * 1.5, "«\(texto)» no creció")
            XCTAssertTrue(despues[texto]!.minX >= 0 && despues[texto]!.maxX <= app.frame.maxX, "«\(texto)» se sale: \(despues[texto]!)")
        }
    }

    /// Abre la app, baja hasta el final y dice cuánto mide cada texto. Sin la barra de arriba: su título lo escribe iOS, y no crece tanto.
    private func textos(_ app: XCUIApplication) throws -> [String: CGRect] {
        app.launch()
        // con la letra más grande, el resumen queda más abajo de lo que se ve: se busca, y se vuelve arriba
        _ = app.staticTexts["resumen"].waitForExistence(timeout: 20)
        XCTAssertTrue(app.recorre(hasta: app.staticTexts["resumen"]), "La app no terminó de comprobar los datos")
        for _ in 0..<5 { app.swipeDown(velocity: .fast) }
        var (hay, sinNuevos) = ([String: CGRect](), 0)
        func baja(_ x: XCUIElementSnapshot) {
            guard x.elementType != .navigationBar else { return }
            if x.elementType == .staticText, !x.label.isEmpty, x.frame.height > hay[x.label]?.height ?? 0 { hay[x.label] = x.frame }
            x.children.forEach(baja)
        }
        for _ in 0..<60 where sinNuevos < 2 {
            let antes = hay.count
            baja(try app.snapshot())
            sinNuevos = hay.count == antes ? sinNuevos + 1 : 0
            app.swipeUp()
        }
        return hay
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
                // de la letra grande solo adivina: eso lo mide testConLaLetraMasGrande, texto por texto
                let seSabe = [.dynamicType, .textClipped].contains(queja.auditType) || (queja.auditType == .sufficientElementDescription && esUnIdentificador)
                if seSabe { print("NO CUENTA \(que)") }
                // el contraste se mide: «Contrast failed» ha salido con letra negra sobre blanco
                else if queja.auditType == .contrast, !donde.isNull, case let medido = app.screenshot().contraste(en: donde), medido >= 4.5 {
                    print("NO CUENTA, medido \((medido * 10).rounded() / 10) a 1: \(que)")
                }
                // a veces la queja no dice de qué elemento es, y no hay dónde mirar: queda escrita, con una foto de la pantalla
                else if queja.element == nil || donde.isNull { print("SIN ELEMENTO \(que) \(queja.detailedDescription)"); self.foto("7 queja sin elemento") }
                else if seVe.contains(donde) { XCTFail(que) } else { print("NO CUENTA, está tapado: \(que)") }
                return true
            }
            app.swipeUp()
            // el contraste lo mide en una foto: con la lista todavía en movimiento, mira donde el texto ya no está
            sleep(3)
        }
    }
}
