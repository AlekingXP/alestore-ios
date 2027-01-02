//
//  Permisos.swift
//  AleStore
//

import Foundation

// Qué queda en la firma de lo que una app pide, según lo que su perfil autoriza. Nada de aquí concede algo que el perfil no traiga.

extension Firma
{
    static let grupos = "com.apple.security.application-groups"
    static let llavero = "keychain-access-groups"
    /// Donde la firma le dice a la app con qué nombre quedó su grupo. AltStore abrió esa costumbre y varias apps la leen.
    static let claveDeGrupos = "ALTAppGroups"
    
    enum Juicio: String, Sendable
    {
        case queda, ajustada, parcial, fuera
    }
    
    struct Resuelta: Equatable, Sendable
    {
        var valor: Valor?
        var juicio: Juicio
        var perdidos: [String] = []
        /// Los que traían un hueco sin rellenar (`$(…)`). No son permisos: ni se firman ni se le piden a Apple.
        var marcados: [String] = []
        var nota = ""
    }
    
    /// ¿Cabe `x` en lo que dice el perfil? El perfil puede terminar en `*`. Se mira byte por byte, como iOS: para Swift son iguales dos textos con la
    /// misma tilde escrita de dos formas.
    static func pasa(_ x: String, _ y: String) -> Bool
    {
        return y.utf8.last == UInt8(ascii: "*") ? x.utf8.starts(with: y.utf8.dropLast()) : x.utf8.elementsEqual(y.utf8)
    }
    
    /// ¿El `application-identifier` de un perfil cubre este identificador?
    static func cubre(_ patron: String, _ id: String) -> Bool
    {
        return Self.pasa(id, patron.firstIndex(of: ".").map { String(patron[patron.index(after: $0)...]) } ?? patron)
    }
    
    /// ¿El identificador de una extensión es de esta app? Tiene que ser el de la app, un punto y algo más.
    static func esDe(_ id: String, app: String) -> Bool
    {
        let minusculas = { (x: String) in x.utf8.map { (65...90).contains($0) ? $0 + 32 : $0 } }
        let (i, a) = (minusculas(id), minusculas(app))
        return i.count > a.count + 1 && i.starts(with: a) && i[a.count] == UInt8(ascii: ".")
    }
    
    /// Permisos que Apple se reserva: ningún perfil de terceros los trae.
    static func reservada(_ clave: String) -> Bool
    {
        let sueltas: Set = ["platform-application", "task_for_pid-allow", "run-unsigned-code", "dynamic-codesigning", "com.apple.system-task-ports", "seatbelt-profiles"]
        return clave.hasPrefix("com.apple.private.") || clave.hasPrefix("com.apple.springboard.") || sueltas.contains(clave)
    }
    
    /// `ABCDE12345.algo` con el prefijo de otro equipo, pasado al de este.
    static func alEquipo(_ x: String, _ prefijo: String) -> String?
    {
        guard let punto = x.firstIndex(of: ".") else { return nil }
        let suyo = x[..<punto]
        guard suyo.utf8.count == 10, suyo != prefijo, suyo.utf8.allSatisfy({ (65...90).contains($0) || (48...57).contains($0) }) else { return nil }
        return prefijo + x[punto...]
    }
    
    /// Un grupo de llavero va siempre detrás del prefijo de quien firma. Si lo de delante no es un equipo (`$(AppIdentifierPrefix)`, `TEAMID`), se
    /// cambia hasta el primer punto, como hacía SideStore: quien ya tenía la app así firmada sigue viendo lo que guardó en ella.
    static func alLlavero(_ x: String, _ prefijo: String) -> String?
    {
        guard let punto = x.firstIndex(of: "."), x[..<punto] != prefijo, x.index(after: punto) < x.endIndex, !x.hasPrefix("com.apple.") else { return nil }
        return prefijo + x[punto...]
    }
    
    /// El almacén de ajustes de iCloud. Como el llavero, va detrás del prefijo del equipo.
    private static let ajustesDeICloud = "com.apple.developer.ubiquity-kvstore-identifier"
    
    /// `$(AppIdentifierPrefix)com.x` solo puede querer decir una cosa: el prefijo de quien firma. Devuelve lo de detrás.
    private static func trasElPrefijo(_ x: String) -> String?
    {
        let marca = ["$(AppIdentifierPrefix)", "$(TeamIdentifierPrefix)", "${AppIdentifierPrefix}", "${TeamIdentifierPrefix}"].first(where: x.hasPrefix)
        return marca.map { String(x.dropFirst($0.count)) }.flatMap { $0.isEmpty || Self.marcador($0) ? nil : $0 }
    }
    
    /// El nombre de un grupo sin el sufijo que le puso una cuenta gratuita: la que firma (`equipo`) o la que firmó la app que llegó (`origen`).
    static func sinSufijo(_ x: String, _ equipo: String, _ origen: String = "") -> String
    {
        var x = Array(x.utf8)
        let colas = [equipo, origen].filter { !$0.isEmpty }.map { Array(("." + $0).utf8) }
        while let cola = colas.first(where: { x.count >= $0.count && x.suffix($0.count).elementsEqual($0) }) { x.removeLast(cola.count) }
        return String(decoding: x, as: UTF8.self)
    }
    
    /// El nombre de un grupo sin ningún equipo detrás, sea de quien sea: diez letras mayúsculas o cifras. Solo vale para reconocer el que ya tenía una app: por
    /// sí solo no dice que dos grupos sean el mismo, que un autor puede llamar `group.x.PRODUCTION` a otro suyo.
    static func sinNingunEquipo(_ x: String) -> String
    {
        var x = x[...]
        while let punto = x.lastIndex(of: "."), x[..<punto].contains(".")
        {
            let cola = x[x.index(after: punto)...].utf8
            guard cola.count == 10, cola.allSatisfy({ (65...90).contains($0) || (48...57).contains($0) }) else { break }
            x = x[..<punto]
        }
        return String(x)
    }
    
    /// Un permiso en «no» o con la lista vacía: es lo que deja Xcode al activar una capacidad sin marcar nada. No pide nada, así que no se puede perder.
    static func noPideNada(_ x: Valor?) -> Bool { x == .booleano(false) || x?.textos?.isEmpty == true }
    
    /// Para cada grupo que el perfil no autoriza, el autorizado que es el mismo con otro nombre. Si se sabe con cuál se registró (`sabidos`), es ese. Si no,
    /// el que lleva detrás el equipo que firma (`group.x` → `group.x.ABCDE12345`). Uno que solo empieza igual es de otra app: ponerlo le abriría sus datos.
    /// Un autorizado es de un solo pedido, el que más se le parece: entre `group.x` y `group.x.Datos`, `group.x.Datos.ABCDE12345` es del segundo.
    static func renombres(_ perdidos: [String], pedidos: [String], da: Valor?, equipo: String, origen: String = "", sabidos: [String: String] = [:]) -> [Renombre]
    {
        let autorizados = (da?.textos ?? []).filter { !$0.hasSuffix("*") }
        let mismo = { (y: String, x: String) in y.utf8.elementsEqual(x.utf8) }
        let esSuyo = { (y: String, x: String) in mismo(y, x) || mismo(Self.sinSufijo(y, equipo), Self.sinSufijo(x, equipo, origen)) }
        // con dos igual de parecidos, el último: los dos motores tienen que elegir el mismo
        let pedidoDe = { (y: String) in
            pedidos.filter { esSuyo(y, $0) }.reduce(nil as String?) { mejor, x in
                guard let mejor else { return x }
                return (mismo(y, x) ? 1 : 0, x.utf8.count) >= (mismo(y, mejor) ? 1 : 0, mejor.utf8.count) ? x : mejor
            }
        }
        return perdidos.compactMap { x in
            let sabido = sabidos[x].flatMap { autorizados.contains($0) ? $0 : nil }
            let suyo = sabido ?? autorizados.filter { y in !mismo(y, x) && pedidoDe(y).map { mismo($0, x) } == true }.min { $0.utf8.count < $1.utf8.count }
            return suyo.map { Renombre(pedido: x, autorizado: $0) }
        }
    }
    
    /// Lo que puede quedar de un permiso pedido según lo que el perfil autoriza. `prefijo` es el del equipo que firma.
    static func resolver(_ clave: String, pide: Valor, da: Valor?, prefijo: String) -> Resuelta
    {
        let conPrefijo = clave == Self.llavero || clave == Self.ajustesDeICloud
        let todos = pide.textos ?? []
        let marcados = todos.filter { Self.marcador($0, grupo: clave == Self.grupos) && !(conPrefijo && Self.trasElPrefijo($0) != nil) }
        let xs = todos.filter { !marcados.contains($0) }
        let hueco = marcados.isEmpty ? "" : "Trae un hueco que nadie rellenó: \(marcados.joined(separator: ", "))."
        if !marcados.isEmpty, xs.isEmpty { return Resuelta(juicio: .fuera, marcados: marcados, nota: hueco) }
        
        guard let da else
        {
            return Resuelta(juicio: .fuera, marcados: marcados, nota: Self.reservada(clave) ? "Apple se la reserva: ningún perfil de desarrollador la trae." : "El perfil no la trae.")
        }
        guard pide.textos != nil, let ys = da.textos else
        {
            return pide == .booleano(false) || pide == da
                ? Resuelta(valor: pide, juicio: .queda)
                : Resuelta(juicio: .fuera, marcados: marcados, nota: "El perfil la trae con otro valor.")
        }
        // en estos el valor lo fija el perfil: con otro, iOS no instala la app
        if ["aps-environment", "com.apple.developer.aps-environment"].contains(clave), xs.count == 1, ys.count == 1, !Self.pasa(xs[0], ys[0])
        {
            return Resuelta(valor: da, juicio: .ajustada, nota: "La app pedía «\(xs[0])» y el perfil solo da «\(ys[0])»: queda el del perfil.")
        }
        
        let cabe = { (x: String) in ys.contains { Self.pasa(x, $0) } }
        var (quedan, viejos, perdidos, pasados, rellenos): ([String], [String], [String], Int, Int) = ([], [], [], 0, 0)
        for x in xs
        {
            if conPrefijo, let resto = Self.trasElPrefijo(x)
            {
                let n = prefijo + "." + resto
                guard cabe(n) else { perdidos.append(x); continue }
                // las versiones viejas cortaban por el primer punto: quien ya tenía la app así firmada guardó sus claves con ese otro nombre
                if clave == Self.llavero, let v = Self.alLlavero(x, prefijo), v != n, cabe(v) { viejos.append(v) }
                quedan.append(n)
                rellenos += 1
            }
            else if cabe(x) { quedan.append(x) }
            else if let n = Self.alEquipo(x, prefijo) ?? (clave == Self.llavero ? Self.alLlavero(x, prefijo) : nil), cabe(n)
            {
                quedan.append(n)
                pasados += 1
            }
            else { perdidos.append(x) }
        }
        for v in viejos where !quedan.contains(v) { quedan.append(v) }
        
        let falta = !perdidos.isEmpty || !marcados.isEmpty
        let valor: Valor?
        if case .texto = pide { valor = quedan.first.map(Valor.texto) }
        else { valor = quedan.isEmpty && falta ? nil : .textos(quedan) }
        
        if falta
        {
            let no = perdidos.isEmpty ? "" : "El perfil no autoriza: \(perdidos.joined(separator: ", "))."
            return Resuelta(valor: valor, juicio: quedan.isEmpty ? .fuera : .parcial, perdidos: perdidos, marcados: marcados, nota: [no, hueco].filter { !$0.isEmpty }.joined(separator: " "))
        }
        if rellenos > 0 { return Resuelta(valor: valor, juicio: .ajustada, nota: "Traía el equipo sin rellenar: se puso el que firma.") }
        return pasados > 0
            ? Resuelta(valor: valor, juicio: .ajustada, nota: "Llevaba el prefijo de otro equipo: pasa al del equipo que firma.")
            : Resuelta(valor: valor, juicio: .queda)
    }
    
    /// ¿Cabe un permiso ya firmado en lo que el perfil autoriza? Es lo que iOS comprueba al instalar: sin ajustes ni excepciones.
    static func autoriza(_ firmado: Valor, da: Valor?) -> Bool
    {
        guard let da else { return false }
        if let xs = firmado.textos, let ys = da.textos { return xs.allSatisfy { x in ys.contains { Self.pasa(x, $0) } } }
        return firmado == .booleano(false) || firmado == da
    }
}

// MARK: - Con qué permisos se firma una parte

extension Firma
{
    struct Renombre: Codable, Equatable, Sendable
    {
        let pedido: String
        let autorizado: String
    }
    
    /// Una capacidad de una parte: qué pidió la app, qué da el perfil y qué quedó en la firma.
    struct Fila: Codable, Equatable, Sendable
    {
        var parte: String
        var id: String
        var nombre: String
        var clave: String
        var pedido: Valor?
        var autorizada: String
        var autorizado: Valor?
        var queda: Valor?
        var resultado: String
        var codigo: String?
        var nota: String
        var sinElla: String?
        var renombres: [Renombre]?
    }
    
    /// Por qué un permiso pedido no llegó al perfil: la cuenta no lo admite, o Apple no lo puso.
    struct Falta: Equatable, Sendable
    {
        var codigo: String
        var detalle: String
    }
    
    struct Compuesta: Sendable
    {
        var permisos: [String: Valor]
        var filas: [Fila]
        var hallazgos: [Hallazgo]
        var renombres: [Renombre]
    }
    
    /// Por qué el perfil no trae un permiso que la app pide: Apple se lo reserva, la cuenta no lo admite, el perfil es para muchas apps, o no lo trae y ya.
    static func porQueNo(_ clave: String, _ perfil: Perfil) -> String
    {
        if Self.reservada(clave) { return "ENT-004" }
        if clave == Self.grupos { return perfil.idApp.hasSuffix("*") ? "GROUP-013" : "GROUP-002" }
        return perfil.gratuito && !Contrato.sinDato.contains(clave) && Contrato.capacidad(de: clave)?.gratis == false ? "ENT-010" : "ENT-002"
    }
    
    /// Los permisos con que se firma una parte: lo que pide, ajustado a lo que su perfil autoriza. Lo que no cabe sale en `filas` y en `hallazgos`; no se
    /// quita nada sin decirlo. `faltas` dice por qué el perfil no trae un permiso (o un grupo, por su nombre); `nombres`, con cuál se registró cada grupo en
    /// la cuenta, cuando ya se sabe; `origen`, el equipo que firmó la app que llegó.
    static func componer(ruta: String, id: String, pide: [String: Valor], perfil: Perfil, origen: String = "", faltas: [String: Falta] = [:], nombres: [String: String] = [:]) -> Compuesta
    {
        let da = perfil.permisos
        let patron = da["application-identifier"]?.comoTexto ?? ""
        let prefijo = patron.firstIndex(of: ".").map { String(patron[..<$0]) } ?? perfil.equipo
        var sale = Compuesta(permisos: [:], filas: [], hallazgos: [], renombres: [])
        
        for (clave, v) in pide.sorted(by: { $0.key < $1.key }) where !Contrato.delSistema.contains(clave)
        {
            if da[clave] == nil, Self.noPideNada(v) { continue }
            var r = Self.resolver(clave, pide: v, da: da[clave], prefijo: prefijo)
            // si el perfil no trae ningún grupo se pierden todos, y se dicen por su nombre
            if clave == Self.grupos, da[clave] == nil { r.perdidos = (v.textos ?? []).filter { !r.marcados.contains($0) } }
            // la cuenta registró el mismo grupo con otro nombre: va el que el perfil autoriza, nunca uno inventado
            let renombres = clave == Self.grupos ? Self.renombres(r.perdidos, pedidos: v.textos ?? [], da: da[clave], equipo: perfil.equipo, origen: origen, sabidos: nombres) : []
            // cada cosa por su nombre: lo que está con otro, lo que no es ni un permiso y lo que no se autoriza
            var dice: [(codigo: String, nota: String)] = []
            if !renombres.isEmpty
            {
                var van = r.valor?.textos ?? []
                for x in renombres where !van.contains(x.autorizado) { van.append(x.autorizado) }
                r.valor = .textos(van)
                r.perdidos.removeAll { x in renombres.contains { $0.pedido == x } }
                r.juicio = r.perdidos.isEmpty && r.marcados.isEmpty ? .ajustada : .parcial
                dice.append(("GROUP-006", "En la cuenta, \(renombres.map { "«\($0.pedido)» se llama «\($0.autorizado)»" }.joined(separator: "; "))."))
                sale.renombres += renombres
            }
            if !r.marcados.isEmpty { dice.append(("ENT-012", "Trae un hueco que nadie rellenó: \(r.marcados.joined(separator: ", ")).")) }
            if clave == Self.grupos, !r.perdidos.isEmpty
            {
                for (codigo, suyos) in Dictionary(grouping: r.perdidos, by: { faltas[$0]?.codigo ?? faltas[clave]?.codigo ?? Self.porQueNo(clave, perfil) }).sorted(by: { $0.key < $1.key })
                {
                    let detalles = suyos.compactMap { faltas[$0]?.detalle }.filter { !$0.isEmpty }
                    dice.append((codigo, detalles.isEmpty ? "El perfil no autoriza: \(suyos.joined(separator: ", "))." : detalles.joined(separator: " ")))
                }
            }
            else if !r.perdidos.isEmpty { dice.append((Self.porQueNo(clave, perfil), "El perfil no autoriza: \(r.perdidos.joined(separator: ", ")).")) }
            else if renombres.isEmpty, r.marcados.isEmpty
            {
                if r.juicio == .ajustada { dice.append(("ENT-005", r.nota)) }
                else if r.juicio != .queda
                {
                    let falta = Self.reservada(clave) ? nil : faltas[clave] ?? (v.textos ?? []).lazy.compactMap { faltas[$0] }.first
                    dice.append((falta?.codigo ?? Self.porQueNo(clave, perfil), falta.map(\.detalle).flatMap { $0.isEmpty ? nil : $0 } ?? r.nota))
                }
            }
            
            let (autorizada, resultado) = switch r.juicio
            {
            case .queda: ("si", "compatible")
            case .ajustada: ("si", "advertencia")
            case .parcial: ("parcial", "incompatible")
            case .fuera: ("no", "incompatible")
            }
            for x in dice { sale.hallazgos.append(Hallazgo(x.codigo, parte: ruta, clave: clave, detalle: x.nota)) }
            
            // la fila lleva lo más serio: lo que se pierde antes que lo que cambia de nombre
            let capacidad = Contrato.capacidad(de: clave)
            sale.filas.append(Fila(parte: ruta, id: capacidad?.id ?? clave, nombre: capacidad?.nombre ?? clave, clave: clave, pedido: v, autorizada: autorizada, autorizado: da[clave],
                                   queda: r.valor, resultado: resultado, codigo: dice.last?.codigo, nota: dice.reversed().map(\.nota).joined(separator: " "), sinElla: capacidad?.sinElla,
                                   renombres: renombres.isEmpty ? nil : renombres))
            if let x = r.valor { sale.permisos[clave] = x }
        }
        
        // Un perfil de otro identificador solo llega aquí si la persona eligió firmar las extensiones con el de la app: entonces manda el suyo.
        // Un comodín no va nunca en la firma.
        sale.permisos["application-identifier"] = .texto(Self.cubre(patron, id) || patron.hasSuffix("*") ? "\(prefijo).\(id)" : patron)
        sale.permisos["com.apple.developer.team-identifier"] = .texto(perfil.equipo)
        if let x = da["get-task-allow"] { sale.permisos["get-task-allow"] = x }
        return sale
    }
}

// MARK: - Qué se le pide a Apple

extension Firma
{
    /// Una capacidad que hay que activar en el identificador de una parte.
    struct Activacion: Equatable, Sendable
    {
        var clave: String
        /// Cómo se llama en el portal de Apple, y el valor que toma ahí.
        var portal: String
        var valor: String
    }
    
    /// De lo que pide una parte, qué se activa en Apple y qué no tiene sentido pedir, con su razón. `deSideSign` da el nombre en el portal de las
    /// que SideSign conoce y el contrato no.
    static func activaciones(_ pide: [String: Valor], gratuita: Bool, deSideSign: (String) -> String?) -> (piden: [Activacion], faltas: [String: Falta])
    {
        var (piden, faltas): ([Activacion], [String: Falta]) = ([], [:])
        for (clave, valor) in pide.sorted(by: { $0.key < $1.key }) where !Contrato.delSistema.contains(clave)
        {
            if Self.noPideNada(valor) { continue }
            let capacidad = Contrato.capacidad(de: clave)
            let portal = Contrato.portal[clave] ?? deSideSign(clave).map { Portal(id: $0, valores: [:]) }
            
            // la tabla de Apple no habla de algunas: esas se piden, y si Apple no las da, se dice
            if gratuita, !Contrato.sinDato.contains(clave), capacidad.map({ !$0.gratis }) ?? (portal != nil)
            {
                faltas[clave] = Falta(codigo: "ENT-010", detalle: "Apple no da «\(capacidad?.nombre ?? clave)» a una cuenta gratuita.")
                continue
            }
            guard let portal, let pone = portal.valores.isEmpty ? "true" : valor.comoTexto.flatMap({ portal.valores[$0] }) else { continue }
            piden.append(Activacion(clave: clave, portal: portal.id, valor: pone))
        }
        return (piden, faltas)
    }
}

// MARK: - Con qué nombre se registra un grupo

extension Firma
{
    struct NombreDeGrupo: Equatable, Sendable
    {
        var nombre: String
        /// Lo que hay que contar en el informe, si hay algo que contar.
        var codigo: String?
        /// Antes de quedarse con `nombre`, se puede pedir a Apple el nombre original.
        var intentaOriginal = false
    }
    
    /// Un grupo es de quien lo registró primero en Apple. Por eso SideStore le añade el sufijo del equipo a todos; para iOS ese ya es otro grupo.
    ///
    /// El orden importa. Primero, lo que ya lleva la app instalada: cambiarle el nombre al renovar la dejaría sin abrir, y al actualizar, sin los datos que
    /// comparte con su widget. Después, el nombre original si ya está en la cuenta. Y si no, el sufijo. Registrar el original solo se intenta si la persona
    /// dijo que la app es suya (`quiereOriginal`): hacerlo con la de otro le quita el nombre a su autor. Si la app llegó firmada por otra cuenta (`origen`),
    /// el sufijo de esa cuenta no es parte del nombre: se cambia, no se encadena. `otros`: los que no pueden ser este aunque se parezcan, como los demás que pide la misma parte.
    static func nombreDeGrupo(_ pedido: String, equipo: String, origen: String = "", instalados: [String], registrados: [String], renueva: Bool, quiereOriginal: Bool = false, propio: Bool = false, otros: [String] = []) -> NombreDeGrupo
    {
        let sufijo = "." + equipo
        // ya lo trae: añadirlo otra vez crea un grupo nuevo y vacío en cada firma
        if pedido.hasSuffix(sufijo) { return NombreDeGrupo(nombre: pedido) }
        
        let base = origen == equipo ? pedido : Self.sinSufijo(pedido, origen)
        if let x = [pedido, base].first(where: instalados.contains) { return NombreDeGrupo(nombre: x, codigo: "GROUP-007") }
        // primero el que se llama igual; y si no, sin distinguir mayúsculas: hay una corrección que las cambia por las del identificador de la app, y ese es el que
        // tiene instalado. Al revés, una app y un widget con grupos que solo cambian en eso acabarían los dos con el de la app
        var suyo = [pedido, base].lazy.compactMap { nombre in
            let quedan = instalados.filter { $0.lowercased() != nombre.lowercased() }
            return quedan.first { Self.sinSufijo($0, equipo) == nombre } ?? quedan.first { Self.sinSufijo($0, equipo).lowercased() == nombre.lowercased() }
        }.first
        // la versión nueva puede venir de otro sitio, con el equipo de un tercero detrás, o la que lo traía puede ser la que ya está puesta: sigue siendo el que ya
        // tiene, si no puede ser otro de sus grupos
        let pelado = Self.sinNingunEquipo(base)
        if suyo == nil, !otros.contains(where: { $0 != pedido && Self.sinNingunEquipo($0) == pelado })
        {
            suyo = instalados.first { Self.sinNingunEquipo($0) == pelado }
        }
        var conSufijo = NombreDeGrupo(nombre: suyo ?? base + sufijo, codigo: "GROUP-006")
        // al renovar no se firma, y los grupos de AleStore llevan siempre el sufijo: así los encuentra ella misma
        if renueva || propio { return conSufijo }
        if registrados.contains(base), quiereOriginal || suyo == nil { return NombreDeGrupo(nombre: base, codigo: "GROUP-007") }
        conSufijo.intentaOriginal = quiereOriginal
        return conSufijo
    }
}
