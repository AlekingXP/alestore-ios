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
        // con letra grande serían el triple de trozos, y los colores son los mismos
        let entera = letra == nil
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
            if entera { miraAbajo(fila) }
            for otra in dentro[fila] ?? [] {
                let suya = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", otra)).firstMatch
                guard app.recorre(hasta: suya) else { XCTFail("No está «\(otra)» en «\(fila)»"); continue }
                suya.tap()
                mira("\(fila), \(otra)")
                if entera { miraAbajo("\(fila), \(otra)") }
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
        var (textos, avisos): ([String], [[String: String]]) = ([], [])
        if let todo = try? app.snapshot() { (textos, avisos) = (self.textos(todo), pocoContraste(todo)) }
        try? app.performAccessibilityAudit { aviso in
            var suyo = ["que": aviso.compactDescription, "detalle": aviso.detailedDescription, "quien": aviso.element?.label ?? ""]
            if aviso.auditType == .contrast, let sitio = aviso.element?.frame { suyo["medido"] = String(format: "%.1f", self.app.screenshot().contraste(en: sitio)) }
            avisos.append(suyo)
            return true
        }
        pantallas.append(["pantalla": nombre, "textos": textos, "avisos": avisos, "fondo": app.screenshot().fondo])
    }

    /// El resto de una pantalla que no cabe entera, de trozo en trozo. Ahí abajo se habían quedado botones morados sobre morado sin que nadie los viera.
    private func miraAbajo(_ nombre: String) {
        guard nombre != "Licencias", !app.alerts.firstMatch.exists, var antes = try? app.snapshot() else { return }
        var (trozos, sigue) = (0, true)
        while trozos < 8 {
            empuja(0.25)
            guard let ahora = try? app.snapshot(), sitios(ahora) != sitios(antes) else { sigue = false; break }
            antes = ahora
            trozos += 1
            foto("\(nombre) \(trozos + 1)")
            pantallas.append(["pantalla": nombre, "trozo": trozos + 1, "textos": textos(ahora), "avisos": pocoContraste(ahora)])
        }
        if sigue { pantallas.append(["pantalla": nombre, "trozo": trozos + 1, "textos": [String](), "avisos": [["que": "No se llegó hasta abajo", "detalle": "", "quien": ""]]]) }
        for _ in 0..<trozos { empuja(-0.25) }
    }

    /// Por la orilla, para no tocar nada de lo que hay en medio, y quieto al soltar: así no se salta ningún trozo.
    private func empuja(_ cuanto: CGFloat) {
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.975, dy: 0.5 + cuanto))
            .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.975, dy: 0.5 - cuanto)), withVelocity: .default, thenHoldForDuration: 0.2)
        sleep(1)
    }

    /// Qué hay y a qué altura. Si después de empujar es lo mismo, ya no hay más abajo.
    private func sitios(_ x: XCUIElementSnapshot) -> Set<String> { x.children.reduce(into: ["\(x.label) \(x.frame.minY.rounded())"]) { $0.formUnion(sitios($1)) } }

    private func textos(_ todo: XCUIElementSnapshot) -> [String] {
        var suyos: [String] = []
        func baja(_ x: XCUIElementSnapshot) {
            for t in [x.label, x.value as? String ?? "", x.placeholderValue ?? ""] where !t.isEmpty && !suyos.contains(t) { suyos.append(t) }
            x.children.forEach(baja)
        }
        baja(todo)
        return suyos
    }

    /// Las letras que se quedan debajo de 4,5 a 1, medidas en la foto una por una, sin depender de lo que diga la revisión de Apple.
    /// No cuentan las que tapa una barra ni las de un botón apagado.
    private func pocoContraste(_ todo: XCUIElementSnapshot) -> [[String: String]] {
        let (barra, pestanas, foto) = (app.navigationBars.firstMatch, app.tabBars.firstMatch, app.screenshot())
        var seVe = app.frame
        if barra.exists { seVe = seVe.divided(atDistance: barra.frame.maxY, from: .minYEdge).remainder }
        if pestanas.exists { seVe.size.height = max(0, pestanas.frame.minY - seVe.minY) }
        var mal: [[String: String]] = []
        func baja(_ x: XCUIElementSnapshot) {
            guard x.isEnabled else { return }
            if x.elementType == .staticText || (x.elementType == .button && x.children.isEmpty), !x.label.isEmpty, !x.frame.isEmpty, seVe.contains(x.frame) {
                let medido = foto.contraste(en: x.frame)
                if medido < 4.5 { mal.append(["que": "Letra que cuesta leer", "detalle": "", "quien": x.label, "medido": String(format: "%.1f", medido)]) }
            }
            x.children.forEach(baja)
        }
        baja(todo)
        return mal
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
