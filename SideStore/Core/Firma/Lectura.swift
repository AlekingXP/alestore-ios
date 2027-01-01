//
//  Lectura.swift
//  AleStore
//

import Foundation

// Cómo se cuenta un informe de firma: con qué palabras, en qué orden y de quién es cada problema. La pantalla y el texto que se comparte salen de aquí, para
// que digan lo mismo. Va solo en español: los textos del contrato no están en otro idioma, y traducir la mitad dejaba el informe mezclado.

extension Firma
{
    /// La palabra del contrato con ese nombre. Un informe de una versión más nueva puede traer una que esta no conoce: sale tal cual.
    static func palabra(_ id: String, de lista: [Palabra]) -> Palabra { lista.first { $0.id == id } ?? Palabra(id: id, nombre: id, queEs: "") }

    /// Una fecha en español aunque el iPhone esté en otro idioma, con la hora como se escribe en el país de la persona.
    static func fecha(_ x: Date, conHora: Bool = false) -> String
    {
        let pais = (Locale.current as NSLocale).object(forKey: .countryCode) as? String
        let f = DateFormatter()
        f.locale = Locale(identifier: pais.map { "es_" + $0 } ?? "es")
        f.dateStyle = .long
        f.timeStyle = conHora ? .short : .none
        return f.string(from: x)
    }

    struct Lectura: Sendable
    {
        let informe: Informe

        init(_ informe: Informe) { self.informe = informe }

        /// Un dato con su nombre.
        struct Dato: Equatable, Sendable
        {
            let nombre: String
            let valor: String
            /// Un identificador o un valor que se copia tal cual: va con letra de ancho fijo.
            var literal = false
        }

        /// Una etapa del camino de una app. Que una se cumpla no dice nada de la siguiente.
        struct Etapa: Equatable, Sendable
        {
            let id: String
            let nombre: String
            /// Nada: nadie lo ha comprobado.
            let si: Bool?
            let dice: String

            var respuesta: String { Lectura.respuesta(self.si) }
        }

        /// Por qué no quedó instalada, si se llegó a mandar.
        struct Parada: Equatable, Sendable
        {
            let titulo: String
            let que: String
            /// De quién es el problema. Vacío si no es un problema: la persona la canceló.
            let quien: String
            let queHacer: String
            let codigo: String?
            /// Lo que dijo el sistema, tal cual.
            let mensaje: String
        }

        /// Un aviso, con todo lo que le pasa por lo mismo junto.
        struct Aviso: Identifiable, Equatable, Sendable
        {
            let codigo: String
            let gravedad: String
            let bloquea: Bool
            let que: String
            let quien: String
            let queHacer: String
            let detalles: [String]

            var id: String { self.codigo }
            /// La gravedad con palabras: el icono y el color no los oye quien usa VoiceOver.
            var enPalabras: String { self.bloquea ? "Grave, impide instalarla" : ["grave": "Grave", "aviso": "Aviso"][self.gravedad] ?? "Dato" }
        }

        /// El camino de un grupo desde que la app lo pide. El primer «no» es donde se perdió.
        struct Camino: Identifiable, Equatable, Sendable
        {
            let parte: String
            let pedido: String
            /// Cómo se llama en la cuenta, si es con otro nombre.
            let nombre: String?
            let pasos: [Etapa]

            var id: String { "\(self.parte)|\(self.pedido)" }
            var quedo: Bool? { self.pasos.first { $0.id == "enLaFirma" }?.si }
            
            /// Hasta dónde llegó, en una frase.
            var dice: String
            {
                switch self.pasos.first(where: { $0.si == false })?.id
                {
                case "enLaCuenta": return "No está en tu cuenta de Apple."
                case "asignado": return "Está en tu cuenta de Apple, pero no puesto en el identificador de esta parte."
                case "enElPerfil": return "El perfil no lo autoriza."
                case "enLaFirma": return "El perfil lo autoriza, pero no quedó en la firma."
                case "enElInfo": return "Quedó en la firma, pero su nombre no está anotado en la app."
                default: return self.quedo == true ? "El perfil lo autoriza y quedó en la firma." : "No se sabe si quedó en la firma."
                }
            }
        }

        /// Lo que pasó con una capacidad que la app pide.
        struct Capacidad: Identifiable, Equatable, Sendable
        {
            enum Quedo: Sendable { case entera, conCambios, enParte, fuera }

            let id: Int
            let nombre: String
            let parte: String
            let quedo: Quedo
            /// Qué pedía, qué autoriza el perfil y qué quedó. Vacío si era un sí y quedó en sí.
            let valores: [Dato]
            let nota: String

            var enPalabras: String
            {
                switch self.quedo
                {
                case .entera: return "Se conserva"
                case .conCambios: return "Se conserva con cambios"
                case .enParte: return "Se conserva solo una parte"
                case .fuera: return "No queda en la firma"
                }
            }
        }

        /// Una parte de la app, ya revisada.
        struct Revisada: Identifiable, Equatable, Sendable
        {
            let id: Int
            let nombre: String
            let que: String
            /// Nada: nadie la revisó.
            let bien: Bool?
            let fallas: [String]
            /// Una biblioteca o un programa suelto: hay apps con cientos, y si pasan basta con contarlas.
            let menor: Bool
        }

        /// Los permisos de una parte antes y después de firmarla.
        struct Cambios: Identifiable, Equatable, Sendable
        {
            struct Permiso: Equatable, Sendable
            {
                let clave: String
                /// Nada: no lo llevaba, o no se sabe.
                let antes: String?
                let despues: String?
                let que: String
            }

            let parte: String
            let permisos: [Permiso]
            var id: String { self.parte }
        }

        static func respuesta(_ x: Bool?) -> String { x.map { $0 ? "Sí" : "No" } ?? "Sin comprobar" }
    }
}

// MARK: - Arriba: el estado, las etapas y los datos

extension Firma.Lectura
{
    var estado: Firma.Palabra { Firma.palabra(self.informe.resumen.rawValue, de: Firma.Contrato.estados) }

    /// Hasta cuándo abre. Los informes de antes de la 0.1.8 solo lo llevan en el perfil de cada parte: manda el que caduca primero.
    var vence: Date? { self.informe.expira ?? self.informe.partes.compactMap(\.perfil?.expira).min().map { Date(timeIntervalSince1970: TimeInterval($0)) } }

    func vencida(en momento: Date = Date()) -> Bool { self.vence.map { $0 < momento } ?? false }

    var etapas: [Etapa]
    {
        let x = self.informe
        let nombres = ["recibida": "Recibida", "analizada": "Analizada", "firmada": "Firmada", "instalada": "Instalada", "abre": "Abre", "funciona": "Funciona"]
        return x.etapas.map { e in
            let dice: String
            switch (e.id, e.si)
            {
            case ("firmada", true?): dice = "La revisión de la firma pasó."
            case ("firmada", false?): dice = "La revisión encontró algo que lo impide."
            case ("firmada", nil): dice = "Nadie la revisó entera."
            case ("instalada", true?): dice = "El iPhone la aceptó."
            case ("instalada", false?):
                switch x.rechazo?.quien ?? (x.rechazo == nil ? "" : "iphone")
                {
                case "": dice = "Se detuvo antes de mandarla al iPhone."
                case "iphone": dice = "El iPhone no la aceptó."
                case "conexion": dice = "Se perdió la conexión con el iPhone."
                case "cancelada": dice = "Se canceló antes de terminar."
                default: dice = "No quedó instalada, y no se sabe por qué."
                }
            case ("instalada", nil): dice = "Todavía no se sabe."
            case ("abre", nil), ("funciona", nil): dice = x.instalada == false ? "Antes tiene que instalarse." : e.id == "abre" ? "Se sabe al abrirla en el iPhone." : "Se sabe al usarla."
            default: dice = ""
            }
            return Etapa(id: e.id, nombre: nombres[e.id] ?? e.id, si: e.si, dice: dice)
        }
    }

    /// Las que se enseñan. Que se recibió y se analizó ya lo dice tener informe.
    var aLaVista: [Etapa] { self.etapas.filter { !["recibida", "analizada"].contains($0.id) } }

    var datos: [Dato]
    {
        let x = self.informe
        var salen = x.app.identificador == x.app.identificadorFirmado
            ? [Dato(nombre: "Identificador", valor: x.app.identificador, literal: true)]
            : [Dato(nombre: "Identificador original", valor: x.app.identificador, literal: true), Dato(nombre: "Identificador firmado", valor: x.app.identificadorFirmado, literal: true)]

        salen.append(Dato(nombre: "Motor de firma", valor: x.firmoCon == "anterior" ? "El anterior, de SideStore" : "El de AleStore"))
        salen.append(Dato(nombre: "Versión del motor", valor: "AleStore\(x.version.isEmpty ? "" : " " + x.version), contrato \(x.contrato)"))
        salen.append(Dato(nombre: "Revisión de la firma", valor: x.bien.map { $0 ? "Pasó entera" : "No pasó" } ?? "Nadie la revisó entera"))
        if let que = ["instalar": "Firmarla para instalarla", "firmar": "Volver a firmarla", "renovar": "Renovarla"][x.operacion] { salen.append(Dato(nombre: "Qué se hizo", valor: que)) }
        salen.append(Dato(nombre: "Fecha", valor: Firma.fecha(x.cuando, conHora: true)))
        if let r = x.renovada { salen.append(Dato(nombre: "Última renovación", valor: Firma.fecha(r, conHora: true))) }
        salen.append(Dato(nombre: self.vencida() ? "Venció" : "Vence", valor: self.vence.map { Firma.fecha($0) + (self.vencida() && x.expira == nil ? ", si no la renovaste después" : "") } ?? "No se sabe"))
        if let cuenta = ["gratuita": "Gratuita", "de_pago": "De pago"][x.cuenta] { salen.append(Dato(nombre: "Cuenta de Apple", valor: cuenta)) }
        if let c = x.clasificacion
        {
            let p = Firma.palabra(c.rawValue, de: Firma.Contrato.clasificaciones)
            salen.append(Dato(nombre: "Lo que se esperaba", valor: [p.nombre + ".", p.queEs].filter { $0 != "." && !$0.isEmpty }.joined(separator: " ")))
        }
        return salen
    }
}

// MARK: - Qué falló y qué hacer

extension Firma.Lectura
{
    var parada: Parada?
    {
        guard let r = self.informe.rechazo else { return nil }
        let e = r.codigo.flatMap { Firma.Contrato.errores[$0] }
        switch r.quien ?? "iphone"
        {
        case "iphone":
            return Parada(titulo: "LO QUE DIJO EL IPHONE", que: r.significa ?? e?.usuario ?? "No la aceptó, y no dice por qué.", quien: self.quien(r.codigo ?? ""),
                          queHacer: e?.recomendacion ?? "Vuelve a firmarla. Si se repite, comparte este informe.", codigo: r.codigo, mensaje: r.mensaje)
        case "conexion":
            return Parada(titulo: "NO SE LLEGÓ AL IPHONE", que: "Se perdió la conexión con el iPhone mientras se mandaba la app." + (self.informe.bien == true ? " La firma pasó su revisión." : ""),
                          quien: Firma.palabra("aparato", de: Firma.Contrato.quienes).nombre + ": la conexión", queHacer: "Enciende el túnel en WireGuard, comprueba que hay Wi-Fi y vuelve a intentarlo.",
                          codigo: r.codigo, mensaje: r.mensaje)
        case "cancelada":
            return Parada(titulo: "SE CANCELÓ", que: "La instalación se detuvo antes de terminar.", quien: "", queHacer: "Vuelve a instalarla cuando quieras.", codigo: r.codigo, mensaje: r.mensaje)
        default:
            return Parada(titulo: "NO QUEDÓ INSTALADA", que: r.significa ?? "Algo falló al instalarla.", quien: self.quien(r.codigo ?? ""),
                          queHacer: e?.recomendacion ?? "Vuelve a intentarlo. Si se repite, comparte este informe.", codigo: r.codigo, mensaje: r.mensaje)
        }
    }

    /// De quién es el problema de un código, con las palabras del contrato.
    func quien(_ codigo: String) -> String
    {
        // el iPhone no da la razón: echarle la culpa al motor sería adivinar
        if codigo == "VERIFY-001", self.informe.rechazo?.codigo == codigo { return "No se sabe: el iPhone no dice por qué" }
        return Firma.Contrato.errores[codigo].map { Firma.palabra($0.quien, de: Firma.Contrato.quienes).nombre } ?? "No se sabe"
    }

    /// Un aviso por código. Primero lo que bloquea, luego lo grave.
    var avisos: [Aviso]
    {
        let x = self.informe
        var juntos: [(primero: Firma.Hallazgo, detalles: [(que: String, partes: [String])])] = []
        for h in x.hallazgos
        {
            // la respuesta del iPhone ya va aparte, con lo que hay que hacer
            if let r = x.rechazo, h.codigo == r.codigo, h.parte.isEmpty, h.clave.isEmpty, h.detalle == r.significa ?? "" { continue }
            let i = juntos.firstIndex { $0.primero.codigo == h.codigo } ?? juntos.endIndex
            if i == juntos.endIndex { juntos.append((h, [])) }

            // sin su nombre, «Apple no dejó activarla» no dice cuál
            var que = h.detalle
            if h.codigo.hasPrefix("ENT"), let nombre = Firma.Contrato.capacidad(de: h.clave)?.nombre, !que.contains(nombre) { que = que.isEmpty ? nombre : "\(nombre): \(que)" }
            if que == h.usuario { que = "" }
            if que.isEmpty, h.parte.isEmpty { continue }

            if let j = juntos[i].detalles.firstIndex(where: { $0.que == que })
            {
                if !juntos[i].detalles[j].partes.contains(h.parte) { juntos[i].detalles[j].partes.append(h.parte) }
            }
            else { juntos[i].detalles.append((que, [h.parte])) }
        }

        let peso = { (h: Firma.Hallazgo) in Firma.bloquea(h.codigo) ? 0 : ["grave": 1, "aviso": 2][h.gravedad] ?? 3 }
        return juntos.enumerated().sorted { (peso($0.element.primero), $0.offset) < (peso($1.element.primero), $1.offset) }.map { _, a in
            Aviso(codigo: a.primero.codigo, gravedad: a.primero.gravedad, bloquea: Firma.bloquea(a.primero.codigo), que: a.primero.usuario, quien: self.quien(a.primero.codigo),
                  queHacer: a.primero.recomendacion, detalles: a.detalles.map(self.escrito))
        }
    }

    /// Lo que le pasa solo a la app va sin decirlo. Si no, se nombra cada parte.
    private func escrito(_ d: (que: String, partes: [String])) -> String
    {
        if d.partes == [""] { return d.que }
        let nombres = d.partes.map(self.nombre(de:)).joined(separator: ", ")
        return d.que.isEmpty ? nombres : "\(nombres): \(d.que)"
    }

    /// Cómo se llama una parte: la app por su nombre, una extensión por el de su carpeta y lo demás por el de su archivo.
    func nombre(de parte: String) -> String
    {
        if parte.isEmpty || self.informe.partes.contains(where: { $0.tipo == "app" && $0.ruta == parte }) { return self.informe.app.nombre }
        let suya = ((parte as NSString).deletingLastPathComponent as NSString).lastPathComponent
        return suya.hasSuffix(".appex") || suya.hasSuffix(".app") ? suya : (parte as NSString).lastPathComponent
    }
}

// MARK: - Grupos y capacidades

extension Firma.Lectura
{
    var grupos: [Camino]
    {
        // de un informe que no trae el camino solo se cuenta lo que se sabe
        let loTrae = self.informe.grupos?.isEmpty == false
        return self.rutas.map { r in
            let pasos: [(String, String, Bool?)] = [
                ("enLaCuenta", "Está en tu cuenta de Apple", r.enLaCuenta), ("asignado", "Está puesto en el identificador de la app", r.asignado),
                ("enElPerfil", "Lo autoriza el perfil", r.enElPerfil), ("enLaFirma", "Quedó en la firma", r.enLaFirma), ("enElInfo", "Su nombre quedó anotado en la app", r.enElInfo)
            ]
            return Camino(parte: r.parte, pedido: r.pedido, nombre: r.nombre == r.pedido ? nil : r.nombre, pasos: pasos.filter { loTrae || $0.2 != nil }.map { Etapa(id: $0.0, nombre: $0.1, si: $0.2, dice: "") })
        }
    }

    /// Los grupos que el perfil autoriza, los pidiera la app o no.
    var gruposAutorizados: [String]
    {
        let suyos = self.informe.capacidades.filter { $0.clave == Firma.grupos }.flatMap { $0.autorizado?.textos ?? [] }
        return Set(suyos).sorted()
    }

    /// Los informes de antes, y los del motor anterior, no traen el camino: se saca de lo que dicen de cada parte.
    private var rutas: [Firma.Informe.RutaDeGrupo]
    {
        let x = self.informe
        if let suyas = x.grupos, !suyas.isEmpty { return suyas }

        let filas = x.capacidades.filter { $0.clave == Firma.grupos }
        if !filas.isEmpty
        {
            return filas.flatMap { f in
                (f.pedido?.textos ?? []).map { g -> Firma.Informe.RutaDeGrupo in
                    let nombre = f.renombres?.first { $0.pedido == g }?.autorizado ?? g
                    return .init(parte: f.parte, pedido: g, nombre: nombre, enElPerfil: (f.autorizado?.textos ?? []).contains { Firma.pasa(nombre, $0) },
                                 enLaFirma: (f.queda?.textos ?? []).contains(nombre), codigo: f.codigo)
                }
            }
        }
        return (x.comparacion?.partes ?? []).flatMap { p -> [Firma.Informe.RutaDeGrupo] in
            guard let g = p.permisos.first(where: { $0.clave == Firma.grupos }) else { return [] }
            let quedan = g.despues?.textos ?? []
            return (g.antes?.textos ?? []).map { pedido in
                let nombre = quedan.first { $0 == pedido } ?? quedan.first { Firma.sinSufijo($0, x.equipo) == Firma.sinSufijo(pedido, x.equipo) }
                return .init(parte: p.tipo == "app" ? "" : (p.ruta as NSString).deletingLastPathComponent, pedido: pedido, nombre: nombre, enLaFirma: nombre != nil)
            }
        }
    }

    var capacidades: [Capacidad]
    {
        return self.informe.capacidades.enumerated().map { i, f in
            let quedo: Capacidad.Quedo = f.resultado == "compatible" ? .entera : f.queda == nil ? .fuera : f.autorizada == "parcial" ? .enParte : .conCambios
            var valores: [Dato] = []
            // los grupos tienen su propio sitio, con su camino entero
            if f.clave != Firma.grupos, let pide = f.pedido
            {
                if pide != f.queda
                {
                    valores = [Dato(nombre: "Pide", valor: pide.legible, literal: true), Dato(nombre: "Autoriza el perfil", valor: f.autorizado?.legible ?? "Nada", literal: true),
                               Dato(nombre: "Quedó", valor: f.queda?.legible ?? "Nada", literal: true)]
                }
                else if pide != .booleano(true) { valores = [Dato(nombre: "Quedó", valor: pide.legible, literal: true)] }
            }
            let nota = [quedo == .entera ? "" : f.nota, quedo == .fuera ? f.sinElla ?? "" : ""].filter { !$0.isEmpty }.joined(separator: " ")
            return Capacidad(id: i, nombre: f.nombre, parte: f.parte.isEmpty ? "" : self.nombre(de: f.parte), quedo: quedo, valores: valores, nota: nota)
        }
    }
}

// MARK: - Partes, permisos y archivos

extension Firma.Lectura
{
    var partes: [Revisada]
    {
        let tipos = ["app": "App", "extension": "Extensión", "biblioteca": "Biblioteca", "app_anidada": "App dentro de la app"]
        return self.informe.partes.enumerated().map { i, p in
            Revisada(id: i, nombre: self.nombre(de: p.ruta), que: tipos[p.tipo] ?? "Programa", bien: p.estado.map { $0 == "bien" },
                     fallas: (p.revisiones ?? []).filter { !$0.bien }.map(\.detalle), menor: !["app", "extension", "app_anidada"].contains(p.tipo))
        }
    }

    /// «Se revisaron la app, 2 extensiones y 14 bibliotecas. Todas pasaron.» Vacío si no se revisó nada.
    var recuento: String
    {
        let todas = self.partes
        guard !todas.isEmpty else { return "" }

        let cuantas = { (tipos: [String]) in self.informe.partes.filter { tipos.contains($0.tipo) }.count }
        let contar = { (n: Int, una: String, varias: String) in n == 0 ? nil : n == 1 ? "1 \(una)" : "\(n) \(varias)" }
        let extensiones = cuantas(["extension"]), bibliotecas = cuantas(["biblioteca"]), apps = cuantas(["app_anidada"])
        let otros = todas.count - extensiones - bibliotecas - apps - cuantas(["app"])
        var lista = [cuantas(["app"]) > 0 ? "la app" : nil, contar(extensiones, "extensión", "extensiones"), contar(bibliotecas, "biblioteca", "bibliotecas"),
                     contar(apps, "app de dentro", "apps de dentro"), contar(otros, "programa suelto", "programas sueltos")].compactMap { $0 }
        let ultimo = lista.removeLast()
        let que = lista.isEmpty ? ultimo : lista.joined(separator: ", ") + " y " + ultimo

        let mal = todas.filter { $0.bien == false }.count, sinMirar = todas.filter { $0.bien == nil }.count
        let como = mal > 0 ? (mal == 1 ? "1 no pasó." : "\(mal) no pasaron.") : sinMirar > 0 ? (sinMirar == 1 ? "1 quedó sin revisar." : "\(sinMirar) quedaron sin revisar.") : todas.count == 1 ? "Pasó." : "Todas pasaron."
        return "\(todas.count == 1 ? "Se revisó" : "Se revisaron") \(que). \(como)"
    }

    /// Los permisos de la app y de cada extensión, antes y después. Sin la app original solo se sabe el después.
    var permisos: [Cambios]
    {
        let palabras = ["igual": "Igual", "agregada": "Se agregó", "quitada": "Se quitó", "cambiada": "Cambió"]
        if let c = self.informe.comparacion
        {
            return c.partes.filter { ["app", "extension"].contains($0.tipo) }.map { p in
                let suyos = p.permisos.isEmpty ? [] : p.permisos.map { Cambios.Permiso(clave: $0.clave, antes: $0.antes?.legible, despues: $0.despues?.legible, que: palabras[$0.clase] ?? $0.clase) }
                return Cambios(parte: self.nombre(de: p.tipo == "app" ? "" : (p.ruta as NSString).deletingLastPathComponent) + (p.clase == "quitada" ? " (se quitó)" : ""), permisos: suyos)
            }.filter { !$0.permisos.isEmpty }
        }
        return self.informe.partes.filter { ["app", "extension"].contains($0.tipo) && !($0.permisos ?? [:]).isEmpty }.map { p in
            Cambios(parte: self.nombre(de: p.paquete), permisos: (p.permisos ?? [:]).sorted { $0.key < $1.key }.map { .init(clave: $0.key, antes: nil, despues: $0.value.legible, que: "No se sabe si cambió") })
        }
    }

    /// Lo que la firma cambió en los archivos. Vacío si no estaba la app original para comparar.
    var archivos: [String]
    {
        guard let a = self.informe.archivos else { return [] }
        var salen = ["Archivos que quedaron iguales: \(a.iguales). Programas firmados: \(a.programasFirmados)."]
        if self.informe.comparacion?.cuenta["con_codigo_cambiado"] == 0 { salen.append("El código de sus programas es el mismo de antes.") }
        if a.quitadosConSuExtension > 0 { salen.append("Archivos que se fueron con las extensiones quitadas: \(a.quitadosConSuExtension).") }
        return salen
    }

    /// Los archivos que cambiaron sin que se esperara.
    var inesperados: [String] { (self.informe.archivos?.inesperados ?? []).map { "\($0.ruta) (\($0.que))" } }
}

// MARK: - El intento junto a lo instalado

extension Firma.Archivador
{
    /// Los intentos que vinieron después de lo que hay instalado y no llegaron a instalarse. Uno más viejo ya no dice nada: lo que hay lo reemplazó.
    func pendientes() -> [Firma.Informe]
    {
        return self.intentos.todos().filter { x in self.uno(x.id).map { x.cuando > max($0.cuando, $0.renovada ?? $0.cuando) } ?? true }
    }

    func pendiente(de id: String) -> Firma.Informe?
    {
        guard let x = self.intentos.uno(id) else { return nil }
        return self.uno(id).map { x.cuando > max($0.cuando, $0.renovada ?? $0.cuando) } ?? true ? x : nil
    }

    /// Las apps firmadas con ese grupo puesto. Si se borra de la cuenta, se quedan sin lo que comparten la próxima vez que se firmen.
    func apps(conGrupo grupo: String) -> [String]
    {
        return self.todos().filter { $0.gruposPuestos.contains(grupo) }.map(\.app.nombre).sorted()
    }

    /// Los grupos que lleva la app o la extensión con ese identificador, según la última firma que la nombra. Nada: ninguna la nombra, y no se sabe.
    func grupos(deLaParte identificador: String) -> Set<String>?
    {
        let suya = self.todos().lazy.flatMap(\.partes).first { $0.identificador == identificador && $0.permisos != nil }
        return suya.map { Set($0.permisos?[Firma.grupos]?.textos ?? []) }
    }
}

extension Firma.Informe
{
    /// Los grupos que quedaron en la firma, entre la app y sus extensiones. Los informes del motor anterior solo lo dicen en la comparación.
    var gruposPuestos: Set<String>
    {
        let filas = self.capacidades.filter { $0.clave == Firma.grupos }.compactMap(\.queda)
        let comparados = (self.comparacion?.partes ?? []).flatMap(\.permisos).filter { $0.clave == Firma.grupos }.compactMap(\.despues)
        return Set((filas + comparados).flatMap { $0.textos ?? [] })
    }
}

extension Firma
{
    /// Cómo quedó lo último que se hizo con una app: lo que enseña su fila en «Mis apps».
    struct Marca: Equatable, Sendable
    {
        let resumen: Resumen
        /// Es de un intento que no llegó a instalarse. La app que hay en el teléfono es otra.
        let esIntento: Bool
    }
    
    /// Las marcas de todas las apps. Las filas se pintan muchas veces, así que solo se vuelve a leer el informe que cambió.
    final class Marcas: @unchecked Sendable
    {
        private struct Leido
        {
            let fecha: Date
            let id: String
            let cuando: Date
            let resumen: Resumen
        }
        
        private let informes: Archivador
        private let candado = NSLock()
        private var leidos: [String: Leido] = [:]
        
        init(_ informes: Archivador) { self.informes = informes }
        
        func de(_ id: String) -> Marca?
        {
            return self.candado.withLock {
                let suyo = self.leer(self.informes.carpeta, id), intento = self.leer(self.informes.intentos.carpeta, id)
                // la misma regla que `pendientes`: un intento cuenta si vino después de lo que hay
                if let intento, suyo.map({ intento.cuando > $0.cuando }) ?? true { return Marca(resumen: intento.resumen, esIntento: true) }
                return suyo.map { Marca(resumen: $0.resumen, esIntento: false) }
            }
        }
        
        private func leer(_ carpeta: URL, _ id: String) -> Leido?
        {
            let archivos = (try? FileManager.default.contentsOfDirectory(at: carpeta, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
            for url in archivos where url.pathExtension == "json"
            {
                let fecha = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
                if self.leidos[url.path]?.fecha != fecha
                {
                    let x = (try? Data(contentsOf: url)).flatMap { try? Informe.lector.decode(Informe.self, from: $0) }
                    self.leidos[url.path] = x.map { Leido(fecha: fecha, id: $0.id, cuando: max($0.cuando, $0.renovada ?? $0.cuando), resumen: $0.resumen) }
                }
                if let x = self.leidos[url.path], x.id == id { return x }
            }
            return nil
        }
    }
}

// MARK: - Un permiso, para leerlo

extension Firma.Valor
{
    var legible: String
    {
        switch self
        {
        case .texto(let x): return x.isEmpty ? "Vacío" : x
        case .booleano(let x): return x ? "Sí" : "No"
        case .entero(let x): return String(x)
        case .real(let x): return String(x)
        case .datos(let x): return "<\(x.count) bytes>"
        case .fecha(let x): return Firma.fecha(x, conHora: true)
        case .lista(let x): return x.isEmpty ? "Vacío" : x.map(\.legible).joined(separator: "\n")
        case .grupo(let x): return x.isEmpty ? "Vacío" : x.sorted { $0.key < $1.key }.map { "\($0.key): \($0.value.legible)" }.joined(separator: "\n")
        }
    }
}
