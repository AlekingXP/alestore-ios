import XCTest

/// Abre la AleStore de verdad, pasa su bienvenida, entra en cada pestaña y en cada pantalla de Ajustes, y vuelve.
/// No hay cuenta de Apple ni iPhone emparejado: mira que abra, que no se cierre sola, qué textos enseña y qué dice la revisión de accesibilidad de Xcode.
final class Recorrido: XCTestCase {
    private let app = XCUIApplication(bundleIdentifier: ProcessInfo.processInfo.environment["ALESTORE_ID"] ?? "")
    private let inicio = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    private var pantallas: [[String: Any]] = []

    private let pestanas = ["Novedades", "Fuentes", "Explorar", "Mis apps"]
    private let filas = ["Entrar con la cuenta de Apple", "Cambiar ícono", "Revisión general", "Ver errores", "Explorar archivos", "Licencias", "Conexión", "Emparejamiento", "Servidores Anisette", "SideJITServer",
                         "Buscar en la red (mDNS)", "Portal de Apple", "Perfiles", "Certificados", "Respaldar y restaurar", "Personalización", "Ver renovaciones", "Opciones de desarrollo", "Funciones en prueba"]
    /// Las que cuelgan de otra, de arriba abajo. Basta con cómo empieza su nombre.
    private let dentro = ["Explorar archivos": ["Documentos de AleStore"], "Emparejamiento": ["Emparejar por Wi-Fi"], "Buscar en la red (mDNS)": ["local"],
                          "Personalización": ["Temas", "Datos de Anisette", "Firma de apps", "Encabezados de SideSign"],
                          "Opciones de desarrollo": ["Qué operaciones se registran"], "Funciones en prueba": ["Apps guardadas"]]

    override func setUp() { continueAfterFailure = true }

    func testCadaPantalla() throws { try recorre(letra: nil) }
    func testConLetraGrande() throws { try recorre(letra: "UICTContentSizeCategoryAccessibilityL") }
    /// El teléfono lo pone en oscuro correr.sh: pedírselo desde aquí no hacía nada.
    func testEnOscuro() throws { try recorre(letra: nil) }

    private func recorre(letra: String?) throws {
        let deSiempre = ["-AppleLanguages", "(es)", "-AppleLocale", "es_GT"] + (letra.map { ["-UIPreferredContentSizeCategoryName", $0] } ?? [])
        // la bienvenida sale una sola vez por instalación: aquí, una en cada pasada
        app.launchArguments = deSiempre + ["-hasCompletedOnboarding", "NO"]
        abre()
        app.launchArguments = deSiempre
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
            for otra in dentro[fila] ?? [] {
                let suya = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", otra)).firstMatch
                guard app.recorre(hasta: suya) else { XCTFail("No está «\(otra)» en «\(fila)»"); continue }
                suya.tap()
                mira("\(fila), \(otra)")
                app.navigationBars.buttons.firstMatch.tap()
                sleep(1)
            }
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
        if app.buttons["Empezar"].waitForExistence(timeout: 20) {
            for (pagina, sigue) in [("Bienvenida", "Empezar"), ("Bienvenida, emparejamiento", "Hacerlo después"), ("Bienvenida, VPN", "Hacerlo después"), ("Bienvenida, cuenta", "Hacerlo después"), ("Bienvenida, final", "Abrir AleStore")] {
                mira(pagina)
                if !toca(sigue) { XCTFail("En «\(pagina)» no se puede tocar «\(sigue)»") }
            }
        }
        if !app.tabBars.buttons["Ajustes"].waitForExistence(timeout: 120) {
            foto("no abrió")
            XCTFail("AleStore no llegó a su primera pantalla")
            print(app.debugDescription)
        }
    }

    /// Mientras una página de la bienvenida cambia por otra, hay dos botones que se llaman igual: vale el que se ve.
    private func toca(_ nombre: String) -> Bool {
        let suyos = app.buttons.matching(NSPredicate(format: "label == %@", nombre))
        _ = suyos.firstMatch.waitForExistence(timeout: 10)
        guard let visible = (0..<suyos.count).map({ suyos.element(boundBy: $0) }).first(where: { $0.isHittable }) else { return false }
        visible.tap()
        return true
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
            var suyo = ["que": aviso.compactDescription, "detalle": aviso.detailedDescription, "quien": aviso.element?.label ?? ""]
            if aviso.auditType == .contrast, let sitio = aviso.element?.frame { suyo["medido"] = String(format: "%.1f", self.app.screenshot().contraste(en: sitio)) }
            avisos.append(suyo)
            return true
        }
        pantallas.append(["pantalla": nombre, "textos": Array(NSOrderedSet(array: textos)) as? [String] ?? textos, "avisos": avisos, "fondo": app.screenshot().fondo])
    }

    private func vuelve(de fila: String) {
        // debajo de una hoja, Ajustes sigue existiendo: está de vuelta cuando su pestaña se puede tocar
        func deVuelta() -> Bool { app.navigationBars["Ajustes"].exists && app.tabBars.buttons["Ajustes"].isHittable }
        for _ in 0..<4 where !deVuelta() {
            let suyos = app.navigationBars.buttons
            if app.alerts.firstMatch.exists { app.alerts.buttons.firstMatch.tap() }
            else if let boton = (0..<suyos.count).map({ suyos.element(boundBy: $0) }).first(where: { $0.isHittable }) { boton.tap() }
            else { app.swipeDown(velocity: .fast) }
            _ = app.navigationBars["Ajustes"].waitForExistence(timeout: 4)
            sleep(1)
        }
        if !deVuelta() {
            foto("no volvió de \(fila)")
            XCTFail("De «\(fila)» no se vuelve a Ajustes")
            app.terminate()
            abre()
            app.tabBars.buttons["Ajustes"].tap()
        }
    }
}
