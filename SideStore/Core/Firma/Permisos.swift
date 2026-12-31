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
    
    /// Para cada grupo que el perfil no autoriza, el autorizado que es el mismo con otro nombre. Si se sabe con cuál se registró (`sabidos`), es ese.
    /// Si no, el que le añade un sufijo (`group.x` → `group.x.ABCDE12345`). Un autorizado es de un solo pedido, el que más se le parece: entre
    /// `group.x` y `group.x.Datos`, `group.x.Datos.ABCDE12345` es del segundo.
    static func renombres(_ perdidos: [String], pedidos: [String], da: Valor?, sabidos: [String: String] = [:]) -> [Renombre]
    {
        let autorizados = (da?.textos ?? []).filter { !$0.hasSuffix("*") }
        let mismo = { (y: String, x: String) in y.utf8.elementsEqual(x.utf8) }
        let saleDe = { (y: String, x: String) in mismo(y, x) || (y.utf8.starts(with: (x + ".").utf8) && y.utf8.count > x.utf8.count + 1) }
        let pedidoDe = { (y: String) in pedidos.filter { saleDe(y, $0) }.max { $0.utf8.count < $1.utf8.count } }
        return perdidos.compactMap { x in
            let sabido = sabidos[x].flatMap { autorizados.contains($0) ? $0 : nil }
            let suyo = sabido ?? autorizados.filter { y in !mismo(y, x) && pedidoDe(y).map { mismo($0, x) } == true }.min { $0.utf8.count < $1.utf8.count }
            return suyo.map { Renombre(pedido: x, autorizado: $0) }
        }
    }
    
    /// Lo que puede quedar de un permiso pedido según lo que el perfil autoriza. `prefijo` es el del equipo que firma.
    static func resolver(_ clave: String, pide: Valor, da: Valor?, prefijo: String) -> Resuelta
    {
        guard let da else
        {
            return Resuelta(juicio: .fuera, nota: Self.reservada(clave) ? "Apple se la reserva: ningún perfil de desarrollador la trae." : "El perfil no la trae.")
        }
        guard let xs = pide.textos, let ys = da.textos else
        {
            return pide == .booleano(false) || pide == da
                ? Resuelta(valor: pide, juicio: .queda)
                : Resuelta(juicio: .fuera, nota: "El perfil la trae con otro valor.")
        }
        // en estos el valor lo fija el perfil: con otro, iOS no instala la app
        if ["aps-environment", "com.apple.developer.aps-environment"].contains(clave), xs.count == 1, ys.count == 1, !Self.pasa(xs[0], ys[0])
        {
            return Resuelta(valor: da, juicio: .ajustada, nota: "La app pedía «\(xs[0])» y el perfil solo da «\(ys[0])»: queda el del perfil.")
        }
        
        var (quedan, perdidos, pasados): ([String], [String], Int) = ([], [], 0)
        for x in xs
        {
            if ys.contains(where: { Self.pasa(x, $0) }) { quedan.append(x) }
            else if let n = Self.alEquipo(x, prefijo) ?? (clave == Self.llavero ? Self.alLlavero(x, prefijo) : nil), ys.contains(where: { Self.pasa(n, $0) })
            {
                quedan.append(n)
                pasados += 1
            }
            else { perdidos.append(x) }
        }
        
        let valor: Valor?
        if case .texto = pide { valor = quedan.first.map(Valor.texto) }
        else { valor = quedan.isEmpty && !perdidos.isEmpty ? nil : .textos(quedan) }
        
        if !perdidos.isEmpty
        {
            return Resuelta(valor: valor, juicio: quedan.isEmpty ? .fuera : .parcial, perdidos: perdidos, nota: "El perfil no autoriza: \(perdidos.joined(separator: ", ")).")
        }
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
    
    /// Los permisos con que se firma una parte: lo que pide, ajustado a lo que su perfil autoriza. Lo que no cabe sale en `filas` y en
    /// `hallazgos`; no se quita nada sin decirlo. `faltas` dice por qué el perfil no trae un permiso, y `nombres` con cuál se registró cada
    /// grupo en la cuenta, cuando ya se sabe.
    static func componer(ruta: String, id: String, pide: [String: Valor], perfil: Perfil, faltas: [String: Falta] = [:], nombres: [String: String] = [:]) -> Compuesta
    {
        let da = perfil.permisos
        let patron = da["application-identifier"]?.comoTexto ?? ""
        let prefijo = patron.firstIndex(of: ".").map { String(patron[..<$0]) } ?? perfil.equipo
        var sale = Compuesta(permisos: [:], filas: [], hallazgos: [], renombres: [])
        
        for (clave, v) in pide.sorted(by: { $0.key < $1.key }) where !Contrato.delSistema.contains(clave)
        {
            var r = Self.resolver(clave, pide: v, da: da[clave], prefijo: prefijo)
            // la cuenta registró el mismo grupo con otro nombre: va el que el perfil autoriza, nunca uno inventado
            let renombres = clave == Self.grupos ? Self.renombres(r.perdidos, pedidos: v.textos ?? [], da: da[clave], sabidos: nombres) : []
            if !renombres.isEmpty
            {
                var van = r.valor?.textos ?? []
                for x in renombres where !van.contains(x.autorizado) { van.append(x.autorizado) }
                r.valor = .textos(van)
                r.perdidos.removeAll { x in renombres.contains { $0.pedido == x } }
                r.juicio = r.perdidos.isEmpty ? .ajustada : .parcial
                r.nota = "La firma lleva el grupo con el nombre que le dio la cuenta: \(renombres.map { "«\($0.pedido)» → «\($0.autorizado)»" }.joined(separator: "; "))."
                if !r.perdidos.isEmpty { r.nota += " El perfil no autoriza: \(r.perdidos.joined(separator: ", "))." }
                sale.renombres += renombres
            }
            
            let (autorizada, resultado, codigo): (String, String, String?)
            switch r.juicio
            {
            case .queda: (autorizada, resultado, codigo) = ("si", "compatible", nil)
            case .ajustada: (autorizada, resultado, codigo) = ("si", "advertencia", renombres.isEmpty ? "ENT-005" : "GROUP-006")
            case .parcial: (autorizada, resultado, codigo) = ("parcial", "incompatible", clave == Self.grupos ? "GROUP-002" : "ENT-002")
            case .fuera:
                (autorizada, resultado, codigo) = ("no", "incompatible", Self.reservada(clave) ? "ENT-004" : faltas[clave]?.codigo ?? (clave == Self.grupos ? "GROUP-002" : "ENT-002"))
                if let x = faltas[clave], !x.detalle.isEmpty { r.nota = x.detalle }
            }
            if let codigo { sale.hallazgos.append(Hallazgo(codigo, parte: ruta, clave: clave, detalle: r.nota)) }
            
            let capacidad = Contrato.capacidad(de: clave)
            sale.filas.append(Fila(parte: ruta, id: capacidad?.id ?? clave, nombre: capacidad?.nombre ?? clave, clave: clave, pedido: v, autorizada: autorizada, autorizado: da[clave],
                                   queda: r.valor, resultado: resultado, codigo: codigo, nota: r.nota, sinElla: capacidad?.sinElla, renombres: renombres.isEmpty ? nil : renombres))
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
            if valor == .booleano(false) || valor.textos?.isEmpty == true { continue }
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
    /// El orden importa. Primero, lo que ya lleva la app instalada: cambiarle el nombre al renovar la dejaría sin abrir, y al actualizar, sin los
    /// datos que comparte con su widget. Después, el nombre original si ya está en la cuenta. Y si no, el sufijo. Registrar el original solo
    /// se intenta si la persona dijo que la app es suya (`quiereOriginal`): hacerlo con la de otro le quita el nombre a su autor.
    static func nombreDeGrupo(_ pedido: String, equipo: String, instalados: [String], registrados: [String], renueva: Bool, quiereOriginal: Bool = false, propio: Bool = false) -> NombreDeGrupo
    {
        let sufijo = "." + equipo
        // ya lo trae: añadirlo otra vez crea un grupo nuevo y vacío en cada firma
        if pedido.hasSuffix(sufijo) { return NombreDeGrupo(nombre: pedido) }
        
        let original = NombreDeGrupo(nombre: pedido, codigo: "GROUP-007")
        if instalados.contains(pedido) { return original }
        let suyo = instalados.first { x in
            guard x.hasPrefix(pedido + sufijo) else { return false }
            return x.dropFirst(pedido.count).replacingOccurrences(of: sufijo, with: "").isEmpty
        }
        var conSufijo = NombreDeGrupo(nombre: suyo ?? pedido + sufijo, codigo: "GROUP-006")
        // al renovar no se firma, y los grupos de AleStore llevan siempre el sufijo: así los encuentra ella misma
        if renueva || propio { return conSufijo }
        if registrados.contains(pedido), quiereOriginal || suyo == nil { return original }
        conSufijo.intentaOriginal = quiereOriginal
        return conSufijo
    }
}
