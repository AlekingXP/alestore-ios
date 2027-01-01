import XCTest

/// Abre la AleStore de verdad, entra en cada pestaña y en cada pantalla de Ajustes, y vuelve.
/// No hay cuenta de Apple ni iPhone emparejado: mira que abra, que no se cierre sola, qué textos enseña y qué dice la revisión de accesibilidad de Xcode.
final class Recorrido: XCTestCase {
    private let app = XCUIApplication(bundleIdentifier: ProcessInfo.processInfo.environment["ALESTORE_ID"] ?? "")
    private let inicio = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    private var pantallas: [[String: Any]] = []

    private let pestanas = ["Novedades", "Fuentes", "Explorar", "Mis apps"]
    private let filas = ["Entrar con la cuenta de Apple", "Cambiar ícono", "Revisión general", "Ver errores", "Explorar archivos", "Licencias", "Conexión", "Emparejamiento", "Servidores Anisette", "SideJITServer",
                         "Buscar en la red (mDNS)", "Portal de Apple", "Perfiles", "Certificados", "Respaldar y restaurar", "Personalización", "Ver renovaciones", "Opciones de desarrollo", "Funciones en prueba"]

    override func setUp() { continueAfterFailure = true }

    func testCadaPantalla() throws { try recorre(letra: nil) }
    func testConLetraGrande() throws { try recorre(letra: "UICTContentSizeCategoryAccessibilityL") }

    private func recorre(letra: String?) throws {
        app.launchArguments = ["-AppleLanguages", "(es)", "-AppleLocale", "es_GT"] + (letra.map { ["-UIPreferredContentSizeCategoryName", $0] } ?? [])
        abre()
        for pestana in pestanas {
            app.tabBars.buttons[pestana].tap()
            mira(pestana)
        }
        app.tabBars.buttons["Ajustes"].tap()
        mira("Ajustes")
        for fila in filas {
            let suya = app.tables.cells.staticTexts[fila].firstMatch
            guard app.recorre(hasta: suya) else { XCTFail("No está «\(fila)» en Ajustes"); continue }
            suya.tap()
            mira(fila)
            vuelve(de: fila)
        }
        let datos = XCTAttachment(data: try JSONSerialization.data(withJSONObject: pantallas, options: [.prettyPrinted, .sortedKeys]), uniformTypeIdentifier: "public.json")
        datos.name = "pantallas"
        datos.lifetime = .keepAlways
        add(datos)
    }

    private func abre() {
        app.launch()
        // La primera vez pide permiso para los avisos, y lo pregunta la pantalla de inicio.
        let permiso = inicio.alerts.firstMatch
        if permiso.waitForExistence(timeout: 15) { permiso.buttons.element(boundBy: permiso.buttons.count - 1).tap() }
        if !app.tabBars.buttons["Ajustes"].waitForExistence(timeout: 120) {
            foto("no abrió")
            XCTFail("AleStore no llegó a su primera pantalla")
            print(app.debugDescription)
        }
    }

    private func mira(_ nombre: String) {
        sleep(3)
        guard app.state == .runningForeground else {
            XCTFail("AleStore se cerró sola en «\(nombre)»")
            pantallas.append(["pantalla": nombre, "cerrada": true])
            abre()
            app.tabBars.buttons["Ajustes"].tap()
            return
        }
        foto(nombre)
        var textos: [String] = []
        func baja(_ x: XCUIElementSnapshot) {
            textos += [x.label, x.value as? String ?? "", x.placeholderValue ?? ""].filter { !$0.isEmpty }
            x.children.forEach(baja)
        }
        if let todo = try? app.snapshot() { baja(todo) }
        var avisos: [[String: String]] = []
        try? app.performAccessibilityAudit { aviso in
            avisos.append(["que": aviso.compactDescription, "detalle": aviso.detailedDescription, "quien": aviso.element?.label ?? ""])
            return true
        }
        pantallas.append(["pantalla": nombre, "textos": Array(NSOrderedSet(array: textos)) as? [String] ?? textos, "avisos": avisos])
    }

    private func vuelve(de fila: String) {
        for _ in 0..<4 where !app.navigationBars["Ajustes"].exists {
            if app.alerts.firstMatch.exists { app.alerts.buttons.firstMatch.tap() }
            else if app.navigationBars.buttons.firstMatch.exists { app.navigationBars.buttons.firstMatch.tap() }
            else { app.swipeDown(velocity: .fast) }
            _ = app.navigationBars["Ajustes"].waitForExistence(timeout: 4)
        }
        if !app.navigationBars["Ajustes"].exists {
            foto("no volvió de \(fila)")
            XCTFail("De «\(fila)» no se vuelve a Ajustes")
            app.terminate()
            abre()
            app.tabBars.buttons["Ajustes"].tap()
        }
    }
}
