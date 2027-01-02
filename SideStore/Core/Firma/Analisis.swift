//
//  Analisis.swift
//  AleStore
//

import Foundation

// Lo que se sabe de una app antes de firmarla. Se mira nada más abrir el paquete: pedirle a Apple identificadores para una app que no va a abrir gasta los
// de la semana. Los criterios son los de la tienda (alestore/nucleo/src/ipa.rs).

extension Firma
{
    struct Analisis: Sendable
    {
        struct Parte: Sendable
        {
            /// Su carpeta dentro de la app, o la ruta del programa si va suelto. La app misma es "".
            var ruta: String
            /// `app`, `extension`, `app_anidada`, `biblioteca`, `paquete` o `suelto`.
            var tipo: String
            var nombre: String
            var identificador: String?
            /// Qué clase de extensión es, con el nombre que le da Apple.
            var punto: String?
            /// Desde qué iOS funciona.
            var minimo: String?
            /// Lo que dice su programa. Nada si no está o no se puede leer.
            var programa: Programa?
        }
        /// Una parte sin la que el resto de la app sirve: qué es y qué le pasa.
        struct Sobrante: Sendable
        {
            var parte: Parte
            var motivos: [Hallazgo]
        }

        var partes: [Parte] = []
        var hallazgos: [Hallazgo] = []
        /// Las que hay que quitar para poder instalarla.
        var sobrantes: [Sobrante] = []
        /// Archivos con una llave de firma o con el emparejamiento de un iPhone.
        var llaves: [String] = []
        /// Lo que la app exige y no tienen todos los iPhone.
        var aparato: [String] = []

        var clasificacion: Clasificacion { Firma.clasificar(self.hallazgos) }
        /// Por qué no se puede instalar de ninguna forma. Nada si se puede, aunque sea sin alguna de sus partes.
        var impide: NoSePudo?
        {
            let suyos = self.hallazgos.filter { Firma.bloquea($0.codigo) && Firma.clase(de: $0.codigo, parte: $0.parte, clave: $0.clave) == .incompatible }
            return suyos.first.map { NoSePudo(codigo: $0.codigo, detalle: $0.detalle + (suyos.count > 1 ? " Y \(suyos.count - 1) más." : "")) }
        }
    }

    /// Para qué aparatos sirve el código de este sistema, con el número que les da Apple.
    #if os(tvOS)
    private static let (aparato, plataforma): (UInt32, String) = (3, "AppleTVOS")
    #else
    private static let (aparato, plataforma): (UInt32, String) = (2, "iPhoneOS")
    #endif
    private static let plataformas: [UInt32: String] = [1: "Mac", 2: "iPhone", 3: "Apple TV", 4: "Apple Watch", 6: "Mac", 7: "el simulador", 8: "el simulador", 9: "el simulador", 11: "Vision Pro", 12: "el simulador"]

    /// Lo que tiene todo iPhone que llega a iOS 15: pedirlo no deja a nadie fuera.
    private static let enTodos: Set = ["arm64", "armv7", "accelerometer", "auto-focus-camera", "bluetooth-le", "camera-flash", "front-facing-camera", "gamekit", "gps", "gyroscope", "healthkit", "location-services", "magnetometer", "metal",
                                       "microphone", "opengles-1", "opengles-2", "opengles-3", "peer-peer", "sms", "still-camera", "telephony", "video-camera", "wifi"]

    /// El sistema abre el Info.plist de la app y el de cada paquete de dentro sin mirar nada. Uno que se infla al abrirse cerraría AleStore.
    static func revisarListas(de app: URL) throws
    {
        for x in Self.archivos(de: app) where x.nombre == "Info.plist" && Self.leer(app, x).map({ Valor.sana($0) }) == false
        {
            throw NoSePudo(codigo: "IPA-010", detalle: "\(x) no se puede abrir sin riesgo.")
        }
    }
    
    /// Mira la app entera sin tocarla: solo lee sus listas y la cabecera de sus programas. `iOS`: el del aparato donde va, si se sabe.
    static func analizar(_ carpeta: URL, iOS: String? = nil) -> Analisis
    {
        var a = Analisis()
        let archivos = Self.archivos(de: carpeta), (piezas, rotas) = Self.piezas(de: carpeta)
        let info = { (ruta: String) in Self.leer(carpeta, ruta.isEmpty ? "Info.plist" : ruta + "/Info.plist").flatMap(Valor.diccionario(plist:)) }
        guard let deLaApp = info("") else
        {
            a.hallazgos = [Hallazgo("IPA-001", detalle: "Su Info.plist falta o no se puede leer.")]
            return a
        }
        a.hallazgos = rotas

        // cada paquete y cada programa suelto; los que no se dejan leer también son partes
        for (ruta, programa) in piezas.map({ ($0.ruta, Optional($0.programa)) }) + rotas.map({ ($0.parte, nil) })
        {
            let suya = ruta.isEmpty ? deLaApp : info(ruta) ?? [:], tipos = ["appex": "extension", "app": "app_anidada", "framework": "biblioteca"]
            let esPaquete = ruta.isEmpty || programa.map { $0 != ruta } ?? Self.paquetes.contains(ruta.tipo)
            var punto: String?
            if case .grupo(let x)? = suya["NSExtension"] { punto = x["NSExtensionPointIdentifier"]?.comoTexto }
            // las que van en Extensions, desde iOS 16, lo dicen en otro sitio
            if case .grupo(let x)? = suya["EXAppExtensionAttributes"] { punto = punto ?? x["EXExtensionPointIdentifier"]?.comoTexto }
            let p = programa.flatMap { Self.leer(carpeta, $0) }.flatMap { Programa($0, comprobar: false, resumir: false) }
            a.partes.append(Analisis.Parte(ruta: ruta, tipo: ruta.isEmpty ? "app" : esPaquete ? tipos[ruta.tipo] ?? "paquete" : "suelto",
                                           nombre: [suya["CFBundleDisplayName"], suya["CFBundleName"]].lazy.compactMap { $0?.comoTexto }.first { !$0.isEmpty && !Self.marcador($0) } ?? (ruta.isEmpty ? carpeta.lastPathComponent : ruta).sinTipo,
                                           identificador: suya["CFBundleIdentifier"]?.comoTexto, punto: punto, minimo: suya["MinimumOSVersion"]?.comoTexto ?? p?.delIphone?.minimo, programa: p))
        }
        a.partes.sort { Self.vaAntes($0.ruta, $1.ruta) }

        let id = deLaApp["CFBundleIdentifier"]?.comoTexto ?? ""
        for p in a.partes { a.hallazgos += Self.queLePasa(a: p, app: id) }
        // dos extensiones iguales lo siguen siendo al firmarlas: se ofrece quitar la segunda. Una biblioteca se mira al planear, que la app cambia de identificador
        let extensiones = a.partes.filter { $0.tipo == "extension" && !$0.ruta.contains(".app/") }.map { ($0.ruta, $0.identificador ?? "") }
        a.hallazgos += Self.repetidos(extensiones).map { Hallazgo("IPA-018", parte: $0.ruta, detalle: $0.porque) }
        if case .lista(let x)? = deLaApp["CFBundleSupportedPlatforms"], case let dice = x.compactMap(\.comoTexto), !dice.isEmpty, !dice.contains(Self.plataforma)
        {
            a.hallazgos.append(Hallazgo("IPA-011", detalle: "Dice que es para \(dice.joined(separator: ", "))."))
        }
        if let iOS, let pide = deLaApp["MinimumOSVersion"]?.comoTexto, Self.esMenor(iOS, que: pide) { a.hallazgos.append(Hallazgo("IPA-003", detalle: "Pide iOS \(pide) y este tiene iOS \(iOS).")) }

        // la app entra, y esa parte no aparece
        if let iOS
        {
            for p in a.partes where p.tipo == "extension" && !p.ruta.contains(".app/")
            {
                guard let pide = p.minimo, Self.esMenor(iOS, que: pide) else { continue }
                a.hallazgos.append(Hallazgo("IPA-017", parte: p.ruta, detalle: "\(p.nombre) pide iOS \(pide) y este tiene iOS \(iOS): esa parte no va a aparecer."))
            }
        }

        a.hallazgos += Self.bibliotecasQueFaltan(a.partes, archivos)
        a.aparato = Self.exige(deLaApp["UIRequiredDeviceCapabilities"]).filter { !Self.enTodos.contains($0) }
        if !a.aparato.isEmpty { a.hallazgos.append(Hallazgo("IPA-014", detalle: a.aparato.joined(separator: ", "))) }
        a.llaves = archivos.filter(Self.esLlave)
        a.hallazgos += a.llaves.map { Hallazgo("CERT-004", parte: $0, detalle: $0) }

        // lo que está mal en una parte que se puede quitar, junto: la que se quita es la extensión entera
        for p in a.partes where Self.parteQuitable(p.ruta) == p.ruta
        {
            let suyos = a.hallazgos.filter { Self.parteQuitable($0.parte) == p.ruta && Self.bloquea($0.codigo) && Self.clase(de: $0.codigo, parte: $0.parte, clave: $0.clave) == .parcial }
            if !suyos.isEmpty { a.sobrantes.append(Analisis.Sobrante(parte: p, motivos: suyos)) }
        }
        return a
    }

    /// La extensión o la app de dentro que habría que quitar para quitar esto. Nada si es de la propia app.
    static func parteQuitable(_ ruta: String) -> String?
    {
        let partes = ruta.split(separator: "/", omittingEmptySubsequences: false)
        return partes.firstIndex { $0.hasSuffix(".appex") || $0.hasSuffix(".app") }.map { partes[...$0].joined(separator: "/") }
    }

    private static func queLePasa(a p: Analisis.Parte, app: String) -> [Hallazgo]
    {
        var salen: [Hallazgo] = []
        let quien = p.ruta.isEmpty ? "" : p.ruta + ": "
        func anota(_ codigo: String, _ detalle: String) { salen.append(Hallazgo(codigo, parte: p.ruta, detalle: quien + detalle)) }
        // lo de dentro de otra app es de esa app: el código de una de reloj no es para un iPhone, y no tiene por qué serlo
        let deOtra = p.ruta.contains(".app/") || p.tipo == "app_anidada"

        // necesitaría su propio perfil, y Apple no se lo da a esta cuenta desde aquí: se instala sin ella, como en la tienda
        if p.tipo == "app_anidada", !p.ruta.contains(".app/") { salen.append(Hallazgo("ENT-008", parte: p.ruta, detalle: "Es \(p.nombre).")) }
        if ["app", "extension"].contains(p.tipo), !deOtra
        {
            let id = p.identificador ?? ""
            if Self.marcador(id) { anota("IPA-013", "su identificador es «\(id)».") }
            else if id.isEmpty || id.utf8.count > 155 || !id.utf8.allSatisfy({ (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || [45, 46, 95].contains($0) })
            {
                // sin identificador, una extensión no la quiere el iPhone; se puede quitar, y la app sigue
                anota(p.tipo == "app" ? "IPA-001" : "IPA-006", id.isEmpty ? "no dice su identificador." : "su identificador no es válido: \(id.debugDescription).")
            }
            else if p.tipo == "extension", !Self.esDe(id, app: app) { anota("IPA-002", "se llama «\(id)» y la app, «\(app)».") }
        }

        guard let x = p.programa else { return salen }
        if x.cabeceras.contains(where: \.cifrado) { anota("IPA-007", "su código viene cifrado.") }
        if x.permisosPeligrosos { anota("IPA-006", "sus permisos no se pueden abrir sin riesgo.") }
        if ["app", "extension"].contains(p.tipo), !deOtra, let porque = Self.noEsParaEste(x) { anota("IPA-011", porque) }
        return salen
    }

    /// Por qué un iPhone no carga este programa. Nada si lo carga.
    private static func noEsParaEste(_ x: Programa) -> String?
    {
        guard let suya = x.delIphone else { return "solo trae código para \(x.arquitecturas.sorted().joined(separator: ", "))." }
        if suya.plataformas.isEmpty || suya.plataformas.contains(Self.aparato) { return nil }
        return "está hecho para \(Set(suya.plataformas.map { Self.plataformas[$0] ?? "otro aparato" }).sorted().joined(separator: ", "))."
    }

    /// Las bibliotecas de su propio paquete que un programa pide y no vienen. Con una que haga falta, iOS cierra la app al abrirla. Las de iOS van con su ruta
    /// entera y no se miran.
    private static func bibliotecasQueFaltan(_ partes: [Analisis.Parte], _ archivos: [String]) -> [Hallazgo]
    {
        // una que no es para este aparato está como si no estuviera
        let conCodigo = partes.filter { $0.programa != nil }, noSirven = conCodigo.filter { Self.noEsParaEste($0.programa!) != nil }.map(\.ruta)
        let hay = Dictionary(grouping: archivos.filter { x in !noSirven.contains { !$0.isEmpty && (x == $0 || x.hasPrefix($0 + "/")) } }, by: \.nombre)
        let buscaEnIOS = conCodigo.contains { $0.programa?.delIphone?.rutas.contains { $0.hasPrefix("/usr/lib/swift") } == true }
        return conCodigo.filter { !$0.ruta.contains(".app/") && $0.tipo != "app_anidada" }.compactMap { p in
            let faltan = (p.programa?.delIphone?.bibliotecas ?? []).filter { !$0.opcional }.map(\.ruta).filter { pide in
                let partes = pide.split(separator: "/").map(String.init)
                guard let desde = partes.first, ["@rpath", "@executable_path", "@loader_path"].contains(desde), let nombre = partes.last else { return false }
                // las de Swift vienen con iOS desde el 12.2
                if buscaEnIOS, nombre.hasPrefix("libswift") { return false }
                // el sitio exacto depende de quién la cargue: basta con que venga en algún lado con ese nombre y esa carpeta
                let cola = "/" + partes.dropFirst().filter { ![".", ".."].contains($0) }.joined(separator: "/")
                return !(hay[nombre] ?? []).contains { ("/" + $0).hasSuffix(cola) }
            }
            return faltan.isEmpty ? nil : Hallazgo("IPA-012", parte: p.ruta, detalle: "\(p.ruta.isEmpty ? p.nombre : p.ruta) pide \(faltan.prefix(10).joined(separator: ", ")), y no viene\(faltan.count > 1 ? "n" : "").")
        }
    }

    /// Una lista, o cada cosa con un sí o un no.
    private static func exige(_ x: Valor?) -> [String]
    {
        if case .grupo(let d)? = x { return d.filter { $0.value == .booleano(true) }.keys.sorted() }
        return x?.textos ?? []
    }

    /// Por su nombre: la llave con que SideStore y sus parientes firmaban, cualquier otra de firma, y el emparejamiento de un iPhone.
    private static func esLlave(_ ruta: String) -> Bool
    {
        let x = ruta.nombre.lowercased()
        return ["p12", "pfx", "mobiledevicepairing", "mobiledevicepair"].contains(x.tipo) || x == "altcertificate.der"
    }

    static func esMenor(_ a: String, que b: String) -> Bool
    {
        let numeros = { (x: String) in x.split(separator: ".").map { Int($0) ?? 0 } }
        var (x, y) = (numeros(a), numeros(b))
        while x.count < y.count { x.append(0) }
        while y.count < x.count { y.append(0) }
        return x.lexicographicallyPrecedes(y)
    }

    /// Los permisos con que viene firmada una app o una extensión, leídos con el lector de aquí: el de CodeSignKit se fía de los largos que trae el programa, y
    /// con uno imposible cierra la app.
    static func permisos(de carpeta: URL) -> [String: Valor]
    {
        guard let nombre = Self.leer(carpeta, "Info.plist").flatMap(Valor.diccionario(plist:))?["CFBundleExecutable"]?.comoTexto, !nombre.contains("/") else { return [:] }
        return Self.leer(carpeta, nombre).flatMap { Programa($0, comprobar: false, resumir: false) }?.permisos ?? [:]
    }
}
