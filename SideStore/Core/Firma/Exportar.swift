//
//  Exportar.swift
//  AleStore
//

import Foundation

// El informe para enseñárselo a alguien: sin la cuenta, sin equipos, sin nombres de personas y sin nada que señale a un iPhone. Las reglas son las de `sanear`
// en la tienda (alestore/api/src/diagnostico.ts), más lo que solo aparece en un teléfono: rutas, UUID y nombres de perfiles.

extension Firma.Informe
{
    /// Para una máquina, el mismo informe con su resultado aparte. Para una persona, un texto con lo mismo que enseña la pantalla.
    func compartido() throws -> (json: Data, texto: String)
    {
        var copia = self
        // los de antes de la 0.1.8 solo lo llevaban dentro de cada parte, como un número
        copia.expira = Firma.Lectura(self).vence

        var tapado = Firma.Tapado(self)
        var limpio = tapado.grupo(try JSONDecoder().decode([String: Firma.Valor].self, from: Self.codificador.encode(copia)))
        let lectura = Firma.Lectura(try Self.lector.decode(Self.self, from: JSONEncoder().encode(limpio)))
        limpio["resultado"] = lectura.resultado

        let escribe = JSONEncoder()
        escribe.outputFormatting = Self.codificador.outputFormatting
        return (try escribe.encode(limpio), lectura.texto)
    }

    /// Deja en una carpeta los dos archivos que se comparten y dice dónde quedaron.
    func paraCompartir(en carpeta: URL) throws -> [URL]
    {
        let hecho = try self.compartido()
        let sitio = carpeta.appendingPathComponent(self.nombreDeArchivo)
        let archivos = [(sitio.appendingPathExtension("txt"), Data(hecho.texto.utf8)), (sitio.appendingPathExtension("json"), hecho.json)]
        for (url, bytes) in archivos { try bytes.write(to: url, options: .atomic) }
        return archivos.map(\.0)
    }
    
    /// Cómo se llaman los archivos que se comparten, sin la extensión.
    var nombreDeArchivo: String
    {
        let nombre = self.app.nombre.components(separatedBy: CharacterSet(charactersIn: "/\\:").union(.controlCharacters).union(.newlines)).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        return "Informe de firma" + (nombre.isEmpty ? "" : ", " + nombre.prefix(60))
    }
}

// MARK: - Qué se tapa

extension Firma
{
    /// Tapa siempre lo mismo con la misma palabra, y cosas distintas con palabras distintas: quien ayuda tiene que poder ver que la app venía firmada por otro.
    struct Tapado
    {
        private var equipos: [String: String] = [:]
        private var titulares: [String: String] = [:]
        private var perfiles: [String: String] = [:]
        /// Nombres de personas y de perfiles que también pueden salir dentro de una frase, del más largo al más corto.
        private var sueltos: [(regla: NSRegularExpression, pon: String)] = []

        init(_ x: Informe)
        {
            let suya = x.partes.first { $0.tipo == "app" }
            let lados = (x.comparacion?.partes ?? []).sorted { ($0.tipo == "app" ? 0 : 1) < ($1.tipo == "app" ? 0 : 1) }

            let firman = [x.equipo, suya?.firma?.equipo, suya?.perfil?.equipo] + lados.map { $0.despues?.equipo }
            Self.repartir(firman, lados.map { $0.antes?.equipo }, x.partes.flatMap { [$0.firma?.equipo, $0.certificado?.equipo, $0.perfil?.equipo] }, como: "equipo", en: &self.equipos)
            Self.repartir([suya?.certificado?.nombre] + lados.map { $0.despues?.certificado }, lados.map { $0.antes?.certificado }, x.partes.map { $0.certificado?.nombre }, como: "titular", en: &self.titulares)

            let tipos = ["empresa": "<perfil de empresa>", "app-store": "<perfil de App Store>", "gratuito": "<perfil gratuito>", "desarrollo": "<perfil de desarrollo>", "adhoc": "<perfil ad hoc>"]
            for p in x.partes { if let q = p.perfil, !q.nombre.isEmpty { self.perfiles[q.nombre] = tipos[q.tipo] ?? "<perfil>" } }
            for l in lados { if let q = l.antes?.perfil, !q.isEmpty, self.perfiles[q] == nil { self.perfiles[q] = "<perfil original>" } }

            var nombres: [String: String] = [:]
            for (entero, palabra) in self.titulares
            {
                let (tipo, persona) = Self.partido(entero)
                self.titulares[entero] = tipo + palabra
                nombres[entero] = tipo + palabra
                if persona != entero, persona != "Created via API" { nombres[persona] = palabra }
            }
            nombres.merge(self.perfiles) { $1 }
            for (nombre, palabra) in nombres.sorted(by: { ($1.key.count, $0.key) < ($0.key.count, $1.key) }) where nombre.count > 3 && !x.app.nombre.contains(nombre)
            {
                // una sola palabra también puede ser un trozo de un identificador, y ahí no es el nombre de nadie
                let comoEsta = NSRegularExpression.escapedPattern(for: nombre)
                let regla = nombre.contains(" ") ? "(?i)" + comoEsta : "(?<![\\w.])" + comoEsta + "(?![\\w.]*\\w)"
                if let x = try? NSRegularExpression(pattern: regla) { self.sueltos.append((x, NSRegularExpression.escapedTemplate(for: palabra))) }
            }
        }

        /// El que firma, el que firmaba antes, y los demás con su número.
        private static func repartir(_ firman: [String?], _ antes: [String?], _ otros: [String?], como: String, en salen: inout [String: String])
        {
            let hay = { (x: [String?]) in x.compactMap { $0 }.filter { !$0.isEmpty } }
            if let x = hay(firman).first { salen[x] = "<\(como) que firma>" }
            if let x = hay(antes).first(where: { salen[$0] == nil }) { salen[x] = "<\(como) original>" }
            for x in hay(firman) + hay(antes) + hay(otros) where salen[x] == nil { salen[x] = "<\(como) \(salen.count + 1)>" }
        }

        /// «Apple Development: Nombre Apellido (ABCDE12345)»: el tipo sirve, el nombre no.
        private static func partido(_ x: String) -> (tipo: String, persona: String)
        {
            let n = x as NSString
            guard let r = Self.certificado.firstMatch(in: x, range: NSRange(location: 0, length: n.length)), r.range.location == 0 else { return ("", x) }
            let resto = n.substring(from: r.range(at: 2).location)
            return (n.substring(with: r.range(at: 1)) + ": ", resto.replacingOccurrences(of: " *\\([A-Za-z0-9]*\\)$", with: "", options: .regularExpression))
        }

        // MARK: Las reglas

        private static func regla(_ x: String) -> NSRegularExpression { try! NSRegularExpression(pattern: x) }

        /// Las mismas claves que tapa la tienda. «clave» a secas no entra: en estos informes es el nombre de un permiso, no una contraseña.
        private static let secreta = Self.regla("(?i)clave_|_clave|contrase|secret|token|cookie|password|p12|privad|authorization|dispositivos")
        private static let huella = Self.regla("^[0-9a-f]{40}$")
        private static let certificado = Self.regla("(?<![A-Za-z0-9])((?:Apple|iPhone|iOS|Mac) (?:Development|Distribution|Developer)): (?!<)((?:[^\\n(»”\"]*\\([A-Za-z0-9]{1,10}\\))|[^\\n]*)")
        private static let diez = Self.regla("(?<![A-Za-z0-9])[A-Z0-9]{10}(?![A-Za-z0-9])")

        private static let deQuien = "private|var|Users|home|tmp|Volumes|root|mnt"
        private static let corta = "\\s\"'“”«»<>,;)}\\]"
        /// Secretos y rutas. Van antes que los nombres: una ruta con un nombre dentro se tapa entera.
        private static let primeras: [(regla: NSRegularExpression, pon: String)] = [
            (Self.regla("-----BEGIN [A-Z0-9 ]+-----[\\s\\S]*?(?:-----END [A-Z0-9 ]+-----|$)"), "<secreto>"),
            (Self.regla("(?<![A-Za-z0-9])(?:eyJ|v1\\.)[\\w.-]{20,}"), "<secreto>"),
            // entre comillas, la ruta llega hasta la que cierra
            (Self.regla("(?<=[“\"«'])(?:file://)?/(?:\(deQuien))/[^”\"»'\\n]*"), "<ruta>"),
            // un espacio es de la ruta si detrás sigue habiendo carpetas, o un nombre de archivo con su extensión
            (Self.regla("(?:file://|/(?:private/)?var/(?:mobile|containers|folders)/|(?<![\\w.@/<-])/(?:\(deQuien))/)(?:[^\(corta)]| (?=[^\(corta)]*/))*(?:(?: [^/:\(corta)]+){1,8}?\\.(?:ipa|app|appex|plist|mobileprovision|zip|json|txt|p12|framework|dylib)\\b)?"), "<ruta>")
        ]
        private static let segundas: [(regla: NSRegularExpression, pon: String)] = [
            // el nombre de un certificado puede ser un correo: se tapa entero antes de mirar los correos
            (Self.certificado, "$1: <titular>"),
            (Self.regla("[\\w.+-]+@[\\w-]+\\.[\\w.]+"), "<correo>"),
            (Self.regla("(?<![0-9a-fA-F])[0-9a-fA-F]{8}-(?:[0-9a-fA-F]{4}-){3}[0-9a-fA-F]{12}(?![0-9a-fA-F])"), "<uuid>"),
            (Self.regla("(?<![0-9a-fA-F])(?:[0-9a-fA-F]{8}-[0-9a-fA-F]{16}|[0-9a-fA-F]{40})(?![0-9a-fA-F])"), "<iphone>")
        ]
        /// Apple llama al equipo de una persona por su nombre: «team 'Nombre Apellido'», «Nombre Apellido (Personal Team)».
        private static let ultimas: [(regla: NSRegularExpression, pon: String)] = [
            (Self.regla("(?:[^\\s'\"«“‘(<>]+ ){1,5}\\(Personal Team\\)"), "<equipo personal>"),
            (Self.regla("(?i)\\b(team|equipo)( ['\"«“‘])[^'\"»”’<>\\n]{1,80}(['\"»”’])"), "$1$2<equipo>$3")
        ]

        private static func aplicar(_ reglas: [(regla: NSRegularExpression, pon: String)], a x: String) -> String
        {
            return reglas.reduce(x) { t, r in r.regla.stringByReplacingMatches(in: t, range: NSRange(location: 0, length: (t as NSString).length), withTemplate: r.pon) }
        }

        private static func casa(_ r: NSRegularExpression, _ x: String) -> Bool { r.firstMatch(in: x, range: NSRange(location: 0, length: (x as NSString).length)) != nil }

        // MARK: Recorrerlo

        /// Los campos que se sabe qué son se tapan por lo que son, y todo lo demás por lo que parece. `padre` es la clave de fuera.
        mutating func grupo(_ x: [String: Valor], _ padre: String = "") -> [String: Valor]
        {
            var sale: [String: Valor] = [:]
            // en orden, para que dos veces el mismo informe salga igual
            for (k, v) in x.sorted(by: { $0.key < $1.key }) { sale[self.texto(k)] = Self.casa(Self.secreta, k) ? .texto("<oculto>") : self.valor(v, k, padre) }
            return sale
        }

        private mutating func valor(_ v: Valor, _ clave: String, _ padre: String) -> Valor
        {
            switch v
            {
            case .texto(let x): return .texto(self.campo(x, clave, padre))
            case .lista(let x): return .lista(x.map { self.valor($0, clave, padre) })
            case .grupo(let x): return .grupo(self.grupo(x, clave))
            default: return v
            }
        }

        private mutating func campo(_ x: String, _ clave: String, _ padre: String) -> String
        {
            if x.isEmpty { return x }
            switch (padre, clave)
            {
            case ("certificado", "nombre"), ("antes", "certificado"), ("despues", "certificado"): return self.titulares[x] ?? "<titular>"
            case ("perfil", "nombre"), ("antes", "perfil"), ("despues", "perfil"): return self.perfiles[x] ?? "<perfil>"
            // mide lo mismo que el identificador de un iPhone viejo y no lo es: es la huella de un programa
            case (_, "cdhash") where Self.casa(Self.huella, x): return x
            // una app puede llamarse con diez mayúsculas, y una versión ser diez cifras
            case ("app", "nombre"), ("app", "version"): return self.texto(x, libre: true)
            default: return self.texto(x)
            }
        }

        /// `libre`: no se busca en él un equipo que no se conozca.
        mutating func texto(_ x: String, libre: Bool = false) -> String
        {
            // casi todo son palabras del propio informe («compatible», «igual»), y ahí no cabe nada de nadie
            if x.utf8.count < 4 || x.utf8.allSatisfy({ (97...122).contains($0) || [45, 46, 95].contains($0) }) { return x }
            let t = Self.aplicar(Self.segundas, a: Self.aplicar(self.sueltos, a: Self.aplicar(Self.primeras, a: x)))
            return Self.aplicar(Self.ultimas, a: self.sinEquipos(t, libre: libre))
        }

        private mutating func sinEquipos(_ x: String, libre: Bool) -> String
        {
            let n = x as NSString
            var (sale, desde) = ("", 0)
            for r in Self.diez.matches(in: x, range: NSRange(location: 0, length: n.length)).map(\.range)
            {
                let t = n.substring(with: r)
                if self.equipos[t] == nil
                {
                    guard !libre, Self.pareceEquipo(t, en: n, r) else { continue }
                    self.equipos[t] = "<equipo \(self.equipos.count + 1)>"
                }
                sale += n.substring(with: NSRange(location: desde, length: r.location - desde)) + (self.equipos[t] ?? "")
                desde = r.location + r.length
            }
            return sale + n.substring(from: desde)
        }

        /// Uno que no venía en ningún campo: Apple los nombra dentro de sus mensajes. Mezcla letras y cifras, o está donde va un equipo. Una palabra de diez
        /// mayúsculas no lo es por serlo.
        private static func pareceEquipo(_ t: String, en n: NSString, _ r: NSRange) -> Bool
        {
            if r.length == n.length { return true }
            if t.contains(where: \.isLetter), t.contains(where: \.isNumber), !t.hasPrefix("0X") { return true }
            let antes = n.substring(to: r.location), despues = n.substring(from: r.location + r.length)
            return Self.casa(Self.sigue, despues) || Self.casa(Self.precede, antes) || (antes.hasSuffix("(") && despues.hasPrefix(")"))
        }

        /// El prefijo de un identificador (ABCDE12345.com.ejemplo.app), el sufijo de un grupo, o detrás de la palabra «equipo».
        private static let sigue = Self.regla("^\\.[A-Za-z0-9*]")
        private static let precede = Self.regla("(?:group\\.[A-Za-z0-9.-]+\\.|(?i:equipo|team|team id)[ :«'\"“‘(]{0,3})$")
    }
}

// MARK: - Lo que se lee

extension Firma.Lectura
{
    /// Lo mismo que se ve arriba en la pantalla, para quien lea el archivo sin la app.
    var resultado: Firma.Valor
    {
        let etapas = self.etapas.map { e in
            Firma.Valor.grupo(["id": .texto(e.id), "nombre": .texto(e.nombre), "estado": .texto(e.si.map { $0 ? "si" : "no" } ?? "pendiente"), "dice": .texto(e.dice)])
        }
        var x: [String: Firma.Valor] = [
            "estado": .texto(self.informe.resumen.rawValue), "nombre": .texto(self.estado.nombre), "que_es": .texto(self.estado.queEs), "etapas": .lista(etapas),
            "motor": .grupo(["nombre": .texto(self.informe.firmoCon), "version": .texto(self.informe.version), "contrato": .entero(Int64(self.informe.contrato))])
        ]
        x["expira"] = self.vence.map { .texto(ISO8601DateFormatter().string(from: $0)) }
        return .grupo(x)
    }

    var texto: String
    {
        let app = self.informe.app
        var salen = ["INFORME DE FIRMA DE ALESTORE", "", "\(app.nombre) \(app.version)", self.estado.nombre, self.estado.queEs]
        for (titulo, lineas) in self.secciones where !lineas.isEmpty { salen += ["", titulo] + lineas }
        salen += ["", "Se puede compartir: no lleva tu cuenta, tu equipo de Apple, nombres de personas, rutas ni el identificador de tu iPhone.", ""]
        return salen.joined(separator: "\n")
    }
    
    private var secciones: [(titulo: String, lineas: [String])]
    {
        return [
            ("ETAPAS", self.aLaVista.map { "\($0.nombre): \($0.respuesta.lowercased()). \($0.dice)" }),
            (self.parada?.titulo ?? "", self.escrita(self.parada)),
            ("LO QUE HAY QUE SABER", self.avisos.flatMap(Self.escrito)),
            ("DATOS", self.datos.map(Self.escrito)),
            ("APP GROUPS", self.gruposEscritos),
            ("CAPACIDADES QUE PIDE LA APP", self.capacidades.flatMap(Self.escrita)),
            ("PARTES DE LA APP", self.partesEscritas),
            ("PERMISOS ANTES Y DESPUÉS", self.permisos.flatMap(Self.escritos)),
            ("LO QUE CAMBIÓ LA FIRMA", self.archivosEscritos)
        ]
    }
    
    /// Un valor con varios renglones, en uno solo.
    private static func enLinea(_ x: String) -> String { x.replacingOccurrences(of: "\n", with: ", ") }
    
    private static func escrito(_ x: Dato) -> String { "\(x.nombre): \(Self.enLinea(x.valor))" }
    
    private func escrita(_ x: Parada?) -> [String]
    {
        guard let x else { return [] }
        var salen = [x.que]
        if !x.quien.isEmpty { salen.append("De quién es: \(x.quien).") }
        salen.append("Qué hacer: \(x.queHacer)")
        if let codigo = x.codigo { salen.append("Código: \(codigo)") }
        salen.append("Mensaje: \(Self.enLinea(x.mensaje))")
        return salen
    }
    
    private static func escrito(_ x: Aviso) -> [String]
    {
        var salen = ["\(x.enPalabras). \(x.que) (\(x.codigo))"]
        for y in x.detalles { salen.append("  " + Self.enLinea(y)) }
        salen.append("  De quién es: \(x.quien).")
        salen.append("  Qué hacer: \(x.queHacer)")
        return salen
    }
    
    private var gruposEscritos: [String]
    {
        var salen: [String] = []
        for g in self.grupos
        {
            let quien = g.parte.isEmpty ? "la app" : self.nombre(de: g.parte)
            salen.append("\(g.pedido), lo pide \(quien).")
            if let nombre = g.nombre { salen.append("  En la cuenta se llama \(nombre).") }
            salen.append("  " + g.dice)
            for p in g.pasos { salen.append("  \(p.nombre): \(p.respuesta.lowercased()).") }
        }
        if !self.gruposAutorizados.isEmpty { salen.append("El perfil autoriza: \(self.gruposAutorizados.joined(separator: ", ")).") }
        return salen
    }
    
    private static func escrita(_ x: Capacidad) -> [String]
    {
        let donde = x.parte.isEmpty ? "" : ", en \(x.parte)"
        var salen = ["\(x.nombre)\(donde): \(x.enPalabras.lowercased())."]
        for y in x.valores { salen.append("  " + Self.escrito(y)) }
        if !x.nota.isEmpty { salen.append("  " + Self.enLinea(x.nota)) }
        return salen
    }
    
    private var partesEscritas: [String]
    {
        if self.informe.partes.isEmpty { return [] }
        var salen = [self.recuento]
        // las bibliotecas que pasaron ya están en la cuenta
        for p in self.partes where !p.menor || p.bien != true
        {
            let como = p.bien.map { $0 ? "pasó" : "no pasó" } ?? "sin revisar"
            salen.append("\(p.nombre) (\(p.que.lowercased())): \(como).")
            for y in p.fallas { salen.append("  " + Self.enLinea(y)) }
        }
        return salen
    }
    
    private static func escritos(_ x: Cambios) -> [String]
    {
        var salen = [x.parte]
        for p in x.permisos
        {
            var valores = p.despues ?? ""
            if p.antes != p.despues { valores = [p.antes.map { "antes " + $0 }, p.despues.map { "después " + $0 }].compactMap { $0 }.joined(separator: "; ") }
            salen.append("  \(p.clave) (\(p.que.lowercased())): \(Self.enLinea(valores))")
        }
        return salen
    }
    
    private var archivosEscritos: [String]
    {
        if self.inesperados.isEmpty { return self.archivos }
        return self.archivos + ["Cambios que no se esperaban:"] + self.inesperados.prefix(20).map { "  " + $0 }
    }
}
