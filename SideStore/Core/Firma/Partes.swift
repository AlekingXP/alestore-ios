//
//  Partes.swift
//  AleStore
//

import Foundation

// La revisión de lo firmado, parte por parte: la app, cada extensión, cada biblioteca y cada programa suelto. Los nombres de los campos y
// los criterios son los del motor de la tienda (alestore/nucleo/src/partes.rs): un informe de un motor se lee igual que el del otro.

extension Firma
{
    struct Hallazgo: Codable, Equatable, Sendable
    {
        var codigo: String
        var gravedad: String
        var usuario: String
        var tecnica: String
        var componente: String
        var recomendacion: String
        var parte: String
        var clave: String
        var detalle: String
        
        init(_ codigo: String, parte: String = "", clave: String = "", detalle: String = "")
        {
            let e = Contrato.errores[codigo] ?? Fallo(gravedad: "aviso", usuario: codigo, tecnica: "", componente: "", recomendacion: "", motor: "", origen: "", bloquea: false, clase: "", enParte: "", quien: "motor")
            self.codigo = codigo
            self.gravedad = e.gravedad
            self.usuario = e.usuario
            self.tecnica = e.tecnica
            self.componente = e.componente
            self.recomendacion = e.recomendacion
            self.parte = parte
            self.clave = clave
            self.detalle = detalle
        }
    }
    
    struct Revision: Codable, Equatable, Sendable
    {
        var que: String
        var bien: Bool
        /// Sin eso el iPhone no instala la app o no carga la parte. Lo demás se anota y ya.
        var grave: Bool
        var detalle: String
    }
    
    struct Parte: Codable, Sendable
    {
        struct Datos: Codable, Sendable
        {
            var identificador: String
            var equipo: String?
            var cdhash: String
            var version: UInt32
            var resumen: String
            var local: Bool
            var principal: Bool
            var der: Bool
            var derIgual: Bool
            var derFormato: String
            var casillasRotas: [String]
            var alterado: String?
        }
        struct Certificado: Codable, Sendable
        {
            var nombre: String
            var equipo: String?
            var vencido: Bool
        }
        struct SuPerfil: Codable, Sendable
        {
            var nombre = ""
            var equipo: String?
            var idApp: String?
            var tipo = ""
            var expira: Int64?
            var vencido = true
            var traeElCertificado = false
            /// Permisos de la firma que el perfil no trae: con uno, iOS no instala la app (0xe8008016).
            var noAutoriza: [String]?
            /// Por qué sus bytes no son los que Apple firmó. Nada si no se miró.
            var alterado: String?
            var error: String?
        }
        
        var ruta: String
        var paquete: String
        var tipo: String
        var identificador: String?
        var arquitecturas: [String]
        var firmado: Bool
        var firma: Datos?
        var certificado: Certificado?
        var permisos: [String: Valor]?
        var perfil: SuPerfil?
        var recursos: [String]
        var contenido: String
        var revisiones: [Revision]?
        var estado: String?
        /// El certificado que la firmó. Sirve para comparar y no sale en el informe.
        var huella: Data?
        
        enum CodingKeys: String, CodingKey
        {
            case ruta, paquete, tipo, identificador, arquitecturas, firmado, firma, certificado, permisos, perfil, recursos, contenido, revisiones, estado
        }
    }
}

// MARK: - La ficha de cada parte

extension Firma
{
    /// Las carpetas que forman un paquete con sello propio.
    static let paquetes: Set = ["app", "appex", "framework", "bundle", "xpc"]
    
    /// Cuántos programas se revisan uno por uno. Una app con Python dentro trae unos cientos. El tope es el de la tienda, y si sobra alguno se dice.
    static let maxPartes = 5_000
    
    /// Las partes de una app, y los programas que no se miraron por pasarse del tope.
    struct Fichas: Sendable
    {
        var partes: [Parte]
        var sinMirar: [String] = []
    }
    
    private static func paquete(de carpeta: String) -> String
    {
        var c = carpeta
        while !c.isEmpty, !Self.paquetes.contains(c.tipo) { c = c.carpeta }
        return c
    }
    
    /// Qué programas se revisan si hay más de los que caben: antes que ninguno, los de la app y sus extensiones. Sin ellos no se puede revisar lo demás.
    static func lasQueCaben(_ rutas: [String], tope: Int = Self.maxPartes) -> (caben: [String], fuera: [String])
    {
        let dePrimera = { (r: String) in r.carpeta.isEmpty || r.carpeta.hasSuffix(".appex") }
        let todas = rutas.count > tope ? rutas.filter(dePrimera) + rutas.filter { !dePrimera($0) } : rutas
        return (Self.enOrden(Array(todas.prefix(tope))), Self.enOrden(Array(todas.dropFirst(tope))))
    }
    
    /// Los programas de una app, cada uno con lo que dice su firma, y los paquetes a los que les falta el suyo. Con `comprobar` se mira además si la firma
    /// cuadra con sus bytes.
    static func fichas(de carpeta: URL, comprobar: Bool, tope: Int = Self.maxPartes, avance: (Double) -> Void = { _ in }) -> Fichas
    {
        let (todos, carpetas) = Self.contenido(de: carpeta)
        var infos: [String: [String: Valor]] = [:]
        func info(_ deQuien: String) -> [String: Valor]
        {
            if let x = infos[deQuien] { return x }
            let x = Self.leer(carpeta, deQuien.isEmpty ? "Info.plist" : deQuien + "/Info.plist").flatMap(Valor.diccionario(plist:)) ?? [:]
            infos[deQuien] = x
            return x
        }
        // lo que empieza como un programa, y lo que un paquete dice que es el suyo aunque no lo sea o no esté
        let (caben, fuera) = Self.lasQueCaben(todos.filter { Self.pareceUnPrograma(carpeta.path + "/" + $0) }, tope: tope)
        let prometidos = (Set(carpetas.compactMap { c -> String? in
            guard ["app", "appex", "framework"].contains(c.tipo) else { return nil }
            let suyo = info(c)["CFBundleExecutable"]?.comoTexto
            return suyo == nil && c.tipo == "framework" ? nil : c + "/" + (suyo ?? c.sinTipo)
        })).subtracting(caben).subtracting(fuera)
        
        // todo lo que hay dentro lo sella la app, y otra vez la extensión o la biblioteca donde esté: se resume una vez, antes de empezar
        let raiz = carpeta.path + "/", hayLista = comprobar && access(raiz + "_CodeSignature/CodeResources", F_OK) == 0
        let resumenes = hayLista ? Dictionary(zip(todos, Self.aLaVez(todos.count, avance: { avance($0 * 0.5) }) { Self.sha256(raiz + todos[$0]) })) { $1 } : [:]
        var salen: [Parte] = []
        for (i, ruta) in Self.enOrden(caben + prometidos).enumerated()
        {
            defer { avance((hayLista ? 0.5 : 0) + Double(i + 1) / Double(caben.count + prometidos.count) * (hayLista ? 0.5 : 1)) }
            let bytes = prometidos.contains(ruta) ? nil : Self.leer(carpeta, ruta)
            if let bytes, Programa.esObjeto(bytes) || Programa.esParaCompilar(bytes) { continue }
            let p = bytes.flatMap { Programa($0, comprobar: comprobar) } ?? .ausente
            let suCarpeta = ruta.carpeta, nombre = ruta.nombre
            let junto = { (x: String) in suCarpeta.isEmpty ? x : suCarpeta + "/" + x }
            let suyo = prometidos.contains(ruta) || info(suCarpeta)["CFBundleExecutable"]?.comoTexto == nombre
            
            let tipo: String
            switch (suyo, suCarpeta.tipo)
            {
            case (false, _): tipo = "suelto"
            case (_, _) where suCarpeta.isEmpty: tipo = "app"
            case (_, "appex"): tipo = "extension"
            case (_, "framework"): tipo = "biblioteca"
            case (_, "app"): tipo = "app_anidada"
            default: tipo = "paquete"
            }
            
            var parte = Parte(ruta: ruta, paquete: suyo ? suCarpeta : Self.paquete(de: suCarpeta), tipo: tipo, identificador: suyo ? info(suCarpeta)["CFBundleIdentifier"]?.comoTexto : nil,
                              arquitecturas: p.arquitecturas.sorted(), firmado: p.firmado, permisos: p.permisos, recursos: [], contenido: p.contenido)
            var recursos: [String] = []
            if comprobar, suyo, bytes != nil
            {
                recursos = Self.recursos(de: carpeta, paquete: suCarpeta, programa: nombre, todos: todos, resumenes: resumenes)
                // lo que el programa guarda de su Info.plist y de su lista de recursos tiene que ser lo que hay
                for s in p.sellos
                {
                    for (sello, archivo) in [(s.info, "Info.plist"), (s.recursos, "_CodeSignature/CodeResources")]
                    {
                        if Self.leer(carpeta, junto(archivo)).map({ Programa.resumir($0, tipo: s.tipo) }) != sello { recursos.append("\(archivo) no es el que se selló") }
                    }
                }
            }
            parte.recursos = Array(recursos.prefix(40))
            if p.firmado
            {
                parte.firma = Parte.Datos(identificador: p.identificador, equipo: p.equipo, cdhash: p.cdhash, version: p.version, resumen: p.resumen, local: p.local, principal: p.principal,
                                          der: p.der, derIgual: p.derIgual, derFormato: p.derFormato, casillasRotas: p.casillasRotas, alterado: p.alterado)
            }
            if let c = p.certificado
            {
                parte.certificado = Parte.Certificado(nombre: c.nombre, equipo: c.equipo, vencido: c.vence.map { $0 < Date() } ?? true)
                parte.huella = c.der
            }
            if ["app", "extension", "app_anidada"].contains(tipo), let x = Self.leer(carpeta, junto("embedded.mobileprovision"))
            {
                parte.perfil = Perfil(x).map { q in
                    Parte.SuPerfil(nombre: q.nombre, equipo: q.equipo, idApp: q.idApp, tipo: q.tipo, expira: q.expira.map { Int64($0.timeIntervalSince1970) }, vencido: q.vencido(),
                                   // el certificado que firmó esta parte tiene que estar entre los del perfil: es lo que mira el iPhone
                                   traeElCertificado: parte.huella.map(q.certificados.contains) ?? false,
                                   noAutoriza: (p.permisos ?? [:]).filter { $0.key != "com.apple.developer.team-identifier" && !Self.autoriza($0.value, da: q.permisos[$0.key]) }.keys.sorted(),
                                   alterado: comprobar ? q.alterado : nil)
                } ?? Parte.SuPerfil(error: "no trae una lista válida")
            }
            salen.append(parte)
        }
        return Fichas(partes: salen, sinMirar: fuera)
    }
    
    /// Compara un paquete con la lista que se selló (`_CodeSignature/CodeResources`): qué falta, qué cambió y qué se agregó.
    private static func recursos(de carpeta: URL, paquete: String, programa: String, todos: [String], resumenes: [String: Data?]) -> [String]
    {
        let raiz = paquete.isEmpty ? "" : paquete + "/"
        guard let lista = Self.leer(carpeta, raiz + "_CodeSignature/CodeResources") else { return [] }
        guard let sellados = Self.sellados(lista) else { return ["CodeResources no se puede leer"] }
        
        // En un iPhone, lo de dentro de una biblioteca o una extensión se sella archivo por archivo, igual que lo demás: uno de más ahí también
        // invalida la app. Solo se salta lo que va dentro de un paquete sellado entero, con su `cdhash`, y lo que la firma de Apple no mira.
        let enteros = sellados.filter { $0.value.cdhash != nil }.map { $0.key + "/" }
        let sobra = { (r: String) in
            r != programa && r != "Info.plist" && r != "PkgInfo" && !r.hasPrefix("_CodeSignature/") && !r.hasSuffix(".DS_Store") && !r.hasSuffix("locversion.plist")
                && !Self.esResto(r) && !r.split(separator: "/").contains("SC_Info") && !enteros.contains(where: r.hasPrefix)
        }
        var (cambiados, deMas, faltan): ([String], [String], [String: Sellado]) = ([], [], sellados)
        for ruta in Self.dentro(de: paquete, todos)
        {
            guard let suyo = faltan.removeValue(forKey: ruta) else
            {
                if sobra(ruta) { deMas.append(ruta) }
                continue
            }
            guard let resumen = suyo.hash2, cambiados.count <= 20 else { continue }
            // sin la lista de la app no se resumió nada antes
            if (resumenes[raiz + ruta] ?? Self.sha256(carpeta.path + "/" + raiz + ruta)) != resumen { cambiados.append(ruta) }
        }
        let perdidos = Self.enOrden(faltan.filter { $0.value.hash2 != nil && $0.value.optional != true }.map(\.key))
        return perdidos.prefix(20).map { "falta \($0)" } + cambiados.map { "cambió \($0)" } + deMas.prefix(10).map { "se agregó \($0)" }
    }
}

// MARK: - La revisión

extension Firma
{
    /// Revisa una por una las partes de una app ya firmada: lo que un iPhone exige de cada programa antes de dejarlo correr.
    /// `conPerfilDeLaApp`: la persona eligió firmar las extensiones con el perfil de la app, así que su identificador no será el del perfil.
    static func revisar(_ fichas: Fichas, conPerfilDeLaApp: Bool = false) -> (partes: [Parte], hallazgos: [Hallazgo], bien: Bool)
    {
        let app = fichas.partes.first { $0.tipo == "app" }
        let (equipo, idApp) = (app?.firma?.equipo ?? "", app?.identificador ?? "")
        var hallazgos = app == nil ? [Hallazgo("VERIFY-004", detalle: "No se encontró el programa de la app en el paquete firmado.")] : []
        var todas = app != nil
        if !fichas.sinMirar.isEmpty
        {
            // con este aviso el resultado queda pendiente: lo que no se miró no se da por bueno
            let (n, hay) = (fichas.sinMirar.count, fichas.partes.count + fichas.sinMirar.count)
            hallazgos.append(Hallazgo("VERIFY-008", detalle: "Se revisaron \(hay - n) programas de \(hay). Quedan \(n): \(fichas.sinMirar.prefix(5).joined(separator: ", "))\(n > 5 ? "…" : ".")"))
        }
        
        func conRevisiones(_ p: Parte, _ revisiones: [Revision], _ estado: String) -> Parte
        {
            var x = p
            (x.revisiones, x.estado) = (revisiones, estado)
            return x
        }
        let repetidos = Self.repetidos(fichas.partes.filter { ["app", "extension", "app_anidada", "biblioteca"].contains($0.tipo) }.map { ($0.paquete, $0.identificador ?? "") })
        let salen = fichas.partes.map { p -> Parte in
            var revisiones: [Revision] = []
            func anota(_ que: String, _ bien: Bool, grave: Bool = true, _ detalle: String) { revisiones.append(Revision(que: que, bien: bien, grave: grave, detalle: bien ? "" : detalle)) }
            
            let firmada = p.firma?.local == false && p.huella != nil
            let suya = p.firma?.local == true ? "Lleva una firma local, sin certificado." : "Su firma no se puede leer: \(p.firma?.alterado ?? "no trae su certificado")."
            anota("firma", firmada, p.firmado ? suya : p.arquitecturas.isEmpty ? "Su programa falta o está dañado." : "No lleva firma.")
            if firmada, let f = p.firma
            {
                let porque = f.alterado.map { "Su código no es el que se firmó: \($0)" }
                    ?? (f.casillasRotas.isEmpty ? "Su lista de recursos no cuadra: \(p.recursos.prefix(5).joined(separator: "; "))" : "Lo que guarda la firma no coincide con su resumen: \(f.casillasRotas.joined(separator: ", "))")
                anota("integridad", f.alterado == nil && f.casillasRotas.isEmpty && p.recursos.isEmpty, porque)
                // iOS no carga dentro de una app código firmado por otro equipo
                anota("mismo_firmante", p.huella == app?.huella && f.equipo == equipo && !equipo.isEmpty, "La firmó otro certificado u otro equipo («\(f.equipo ?? "")»); la app es de «\(equipo)».")
                anota("certificado", p.certificado?.vencido != true, "El certificado con que se firmó está vencido.")
                anota("resumen", f.resumen == "sha256", "Su directorio de código usa \(f.resumen), no SHA-256.")
                
                // lo de dentro de otra app (una de reloj) necesitaría sus propios perfiles: eso se avisa aparte
                if ["app", "extension"].contains(p.tipo), !p.ruta.contains(".app/")
                {
                    Self.revisarIdentidad(de: p, f, idApp: idApp, conPerfilDeLaApp: conPerfilDeLaApp, anota: anota)
                }
                else
                {
                    anota("sin_permisos", p.permisos?.isEmpty ?? true, "Lleva permisos propios y no es la app ni una de sus extensiones: ningún perfil los respalda.")
                }
            }
            
            if p.tipo != "suelto", let x = repetidos.first(where: { $0.ruta == p.paquete }) { anota("identificador_propio", false, x.porque) }
            
            let fallas = revisiones.filter { !$0.bien && $0.grave }
            if !fallas.isEmpty
            {
                todas = false
                let que = Set(fallas.map(\.que))
                // un certificado vencido lo es para todas las partes: se dice una vez, en la app
                if que == ["certificado"], p.tipo != "app", app?.certificado?.vencido == true { return conRevisiones(p, revisiones, "falla") }
                let suPerfil = p.perfil?.tipo == "empresa" ? "PROFILE-004" : p.perfil?.alterado != nil ? "PROFILE-005" : p.perfil?.vencido == true ? "PROFILE-003" : "VERIFY-005"
                let codigo = que == ["certificado"] ? "CERT-001" : que == ["perfil"] ? suPerfil : !que.isDisjoint(with: ["perfil", "identidad", "prefijo_de_la_app"]) ? "VERIFY-005"
                    : que == ["autorizados"] ? "ENT-003" : que == ["identificador_propio"] ? "IPA-018" : "VERIFY-004"
                hallazgos.append(Hallazgo(codigo, parte: p.ruta, detalle: fallas.map(\.detalle).joined(separator: " ")))
            }
            return conRevisiones(p, revisiones, fallas.isEmpty ? "bien" : "falla")
        }
        return (salen, hallazgos, todas)
    }
    
    /// Las piezas que se llaman igual que otra con la que el iPhone las confunde, y por qué: una biblioteca y la app o la extensión que la lleva, o dos extensiones.
    /// Cada pieza va con su carpeta (la app es "") y el identificador con que queda.
    static func repetidos(_ piezas: [(ruta: String, id: String)]) -> [(ruta: String, porque: String)]
    {
        let de = Dictionary(piezas.filter { !$0.id.isEmpty }.map { ($0.ruta, $0.id) }) { x, _ in x }, enOrden = Self.enOrden(Array(de.keys))
        return enOrden.compactMap { ruta in
            let id = de[ruta]!
            if ruta.tipo == "framework", case let duena = Self.parteQueLaLleva(ruta), de[duena] == id { return (ruta, "\(ruta) se llama «\(id)», igual que \(duena.isEmpty ? "la app" : duena).") }
            if ruta.tipo == "appex", let otra = enOrden.prefix(while: { $0 != ruta }).first(where: { $0.tipo == "appex" && de[$0] == id }) { return (ruta, "\(ruta) se llama «\(id)», igual que \(otra).") }
            return nil
        }
    }
    
    /// La extensión o la app de dentro donde va una pieza. Vacío: la propia app.
    private static func parteQueLaLleva(_ ruta: String) -> String
    {
        var c = ruta.carpeta
        while !c.isEmpty, !["app", "appex"].contains(c.tipo) { c = c.carpeta }
        return c
    }
    
    private static func revisarIdentidad(de p: Parte, _ f: Parte.Datos, idApp: String, conPerfilDeLaApp: Bool, anota: (String, Bool, Bool, String) -> Void)
    {
        let id = p.identificador ?? ""
        let suya = p.permisos?["application-identifier"]?.comoTexto ?? ""
        if let q = p.perfil, q.error == nil
        {
            let malo = q.tipo == "empresa" ? "Su perfil es de empresa: solo sirve dentro de esa empresa." : q.alterado.map { "Su perfil no es el que Apple firmó: \($0)." }
                ?? (q.vencido ? "Su perfil está vencido." : !q.traeElCertificado ? "Su perfil no incluye el certificado con que se firmó." : q.equipo != f.equipo ? "Su perfil es del equipo «\(q.equipo ?? "")» y la firma dice «\(f.equipo ?? "")»." : nil)
            anota("perfil", malo == nil, true, malo ?? "")
            let patron = q.idApp ?? ""
            let prefijo = patron.split(separator: ".", maxSplits: 1).first.map(String.init) ?? ""
            let cuadra = !id.isEmpty && Self.cubre(patron, id) && suya == "\(prefijo).\(id)" && p.permisos?["com.apple.developer.team-identifier"]?.comoTexto == q.equipo
            let deLaApp = conPerfilDeLaApp && p.tipo == "extension"
            anota("identidad", cuadra, !deLaApp, "Sus permisos dicen «\(suya)»; su identificador es «\(id)» y su perfil cubre «\(patron)»." + (deLaApp ? " Es lo esperado: se eligió firmar las extensiones con el perfil de la app." : ""))
            let sobran = q.noAutoriza ?? []
            anota("autorizados", sobran.isEmpty, true, "Lleva permisos que su perfil no autoriza: \(sobran.joined(separator: ", ")).")
        }
        else { anota("perfil", false, true, p.perfil?.error.map { "Su perfil no se puede leer: \($0)" } ?? "No lleva un perfil dentro.") }
        
        anota("permisos_en_der", f.der && f.derIgual, true, f.der ? "Sus permisos en XML y en DER no dicen lo mismo." : "No trae los permisos en el formato DER que iOS 15 exige.")
        anota("programa_principal", f.principal, false, "No va marcado como el programa principal de su paquete.")
        if p.tipo == "extension" { anota("prefijo_de_la_app", Self.esDe(id, app: idApp), true, "Su identificador («\(id)») no empieza con el de la app («\(idApp)»): el iPhone la rechaza.") }
    }
}

// MARK: - Antes y después

extension Firma
{
    struct Comparacion: Codable, Sendable
    {
        struct Lado: Codable, Sendable
        {
            var firmado: Bool
            var local: Bool?
            var equipo: String?
            var certificado: String?
            var identificador: String?
            var identificadorDeLaFirma: String?
            var perfil: String?
            var cdhash: String?
            
            init(_ p: Parte)
            {
                self.firmado = p.firmado
                self.local = p.firma?.local
                self.equipo = p.firma?.equipo
                self.certificado = p.certificado?.nombre
                self.identificador = p.identificador
                self.identificadorDeLaFirma = p.firma?.identificador
                self.perfil = p.perfil?.nombre
                self.cdhash = p.firma?.cdhash
            }
        }
        struct Permiso: Codable, Sendable
        {
            var clave: String
            var antes: Valor?
            var despues: Valor?
            var clase: String
        }
        struct Cambio: Codable, Sendable
        {
            var ruta: String
            var tipo: String
            var clase: String
            var antes: Lado?
            var despues: Lado?
            var codigoIntacto: Bool?
            var permisos: [Permiso]
        }
        
        var cuenta: [String: Int]
        var partes: [Cambio]
    }
    
    /// El antes y el después de cada parte: quién la firmaba y quién la firma, sus permisos uno por uno, y si su código quedó igual.
    static func comparar(_ antes: Fichas, _ despues: [Parte]) -> Comparacion
    {
        let a = Dictionary(antes.partes.map { ($0.ruta, $0) }) { x, _ in x }
        let d = Dictionary(despues.map { ($0.ruta, $0) }) { x, _ in x }
        let partes = Set(a.keys).union(d.keys).sorted { $0.utf8.lexicographicallyPrecedes($1.utf8) }.map { ruta -> Comparacion.Cambio in
            guard let x = a[ruta], let y = d[ruta] else
            {
                return Comparacion.Cambio(ruta: ruta, tipo: a[ruta]?.tipo ?? d[ruta]?.tipo ?? "", clase: d[ruta] == nil ? "quitada" : "agregada",
                                          antes: a[ruta].map(Comparacion.Lado.init), despues: d[ruta].map(Comparacion.Lado.init), codigoIntacto: nil, permisos: [])
            }
            let (px, py) = (x.permisos ?? [:], y.permisos ?? [:])
            let permisos = Set(px.keys).union(py.keys).sorted().map { k in
                Comparacion.Permiso(clave: k, antes: px[k], despues: py[k], clase: px[k] == py[k] ? "igual" : px[k] == nil ? "agregada" : py[k] == nil ? "quitada" : "cambiada")
            }
            // la firma no puede cambiar lo que el programa hace: sus secciones tienen que ser las mismas
            return Comparacion.Cambio(ruta: ruta, tipo: y.tipo, clase: "firmada", antes: .init(x), despues: .init(y), codigoIntacto: x.contenido == y.contenido, permisos: permisos)
        }
        
        let de = { (c: String) in partes.filter { $0.clase == c }.count }
        let permisos = { (c: String) in partes.flatMap(\.permisos).filter { $0.clase == c }.count }
        return Comparacion(cuenta: [
            "partes": partes.count, "firmadas": de("firmada"), "quitadas": de("quitada"), "agregadas": de("agregada"), "con_codigo_cambiado": partes.filter { $0.codigoIntacto == false }.count,
            "permisos_iguales": permisos("igual"), "permisos_cambiados": permisos("cambiada"), "permisos_quitados": permisos("quitada"), "permisos_agregados": permisos("agregada")
        ], partes: partes)
    }
    
    struct Archivos: Codable, Sendable
    {
        struct Info: Codable, Sendable { var ruta: String; var claves: [String] }
        struct Raro: Codable, Sendable { var ruta: String; var que: String }
        
        var antes = 0
        var despues = 0
        var iguales = 0
        var deLaFirma = 0
        var programasFirmados = 0
        var infoEditado: [Info] = []
        var quitadosConSuExtension = 0
        var agregadosPorLaApp: [String] = []
        var inesperados: [Raro] = []
    }
    
    /// Lo que este motor escribe en un `Info.plist`: lo necesita para abrir la app y para saber si está instalada.
    static let editables: Set = ["CFBundleIdentifier", claveDeGrupos, "CFBundleURLTypes", "UTExportedTypeDeclarations", "BGTaskSchedulerPermittedIdentifiers", "NSExtension", "DTXcode", "DTXcodeBuild", "ALTCertificateID"]
    
    private static func esDeCompilar(_ carpeta: URL, _ ruta: String) -> Bool { Self.leer(carpeta, ruta).map { Programa.esObjeto($0) || Programa.esParaCompilar($0) } ?? false }
    
    /// Qué archivos cambió la firma, comparando la app original con la firmada. `libres`: claves de Info.plist que la persona pidió cambiar.
    /// `propios`: archivos que AleStore añade a propósito. `quitadas`: carpetas de extensiones que se quitaron.
    static func archivos(antes original: URL, despues firmada: URL, quitadas: [String] = [], libres: Set<String> = [], propios: Set<String> = [], avance: (Double) -> Void = { _ in }) -> Archivos
    {
        let (na, nd) = (Self.archivos(de: original), Self.archivos(de: firmada))
        var r = Archivos(antes: na.count, despues: nd.count)
        let deFirma = { (x: String) in ("/" + x).hasSuffix("/embedded.mobileprovision") || ("/" + x).contains("/_CodeSignature/") }
        func raro(_ ruta: String, _ que: String) { if r.inesperados.count < 40 { r.inesperados.append(.init(ruta: ruta, que: que)) } }
        
        // las dos listas van en el mismo orden: se recorren a la par
        var (pares, i, j): ([(ruta: String, estaba: Bool, esta: Bool)], Int, Int) = ([], 0, 0)
        while i < na.count || j < nd.count
        {
            let estaba = i < na.count && (j == nd.count || !Self.vaAntes(nd[j], na[i])), esta = j < nd.count && (i == na.count || !Self.vaAntes(na[i], nd[j]))
            pares.append((estaba ? na[i] : nd[j], estaba, esta))
            (i, j) = (i + (estaba ? 1 : 0), j + (esta ? 1 : 0))
        }
        let (raizA, raizB, todos) = (original.path + "/", firmada.path + "/", pares)
        let sonIguales = Self.aLaVez(pares.count, avance: avance) { todos[$0].estaba && todos[$0].esta ? Self.sonIguales(raizA + todos[$0].ruta, raizB + todos[$0].ruta) : nil }
        for ((x, estaba, esta), iguales) in zip(pares, sonIguales)
        {
            switch (estaba, esta)
            {
            case (true, true):
                let (a, b) = (raizA + x, raizB + x)
                guard let iguales else { raro(x, "no se pudo leer"); continue }
                if iguales { r.iguales += 1 }
                else if deFirma(x) { r.deLaFirma += 1 }
                // que su código sea el mismo se mira parte por parte. Un .o y uno para compilar no son ninguna parte: nadie los firma, y no pueden cambiar
                else if Self.pareceUnPrograma(a), Self.pareceUnPrograma(b), ![original, firmada].contains(where: { Self.esDeCompilar($0, x) }) { r.programasFirmados += 1 }
                else if x == "Info.plist" || x.hasSuffix(".appex/Info.plist"), let da = Self.leer(original, x).flatMap(Valor.diccionario(plist:)), let db = Self.leer(firmada, x).flatMap(Valor.diccionario(plist:))
                {
                    let claves = Set(da.keys).union(db.keys).filter { da[$0] != db[$0] }.sorted()
                    if claves.allSatisfy({ Self.editables.contains($0) || libres.contains($0) }) { r.infoEditado.append(.init(ruta: x, claves: claves)) }
                    else { raro(x, "cambió") }
                }
                else if propios.contains(x) { r.agregadosPorLaApp.append(x) }
                // al quitar extensiones hay que quitarlas también de esta lista
                else if x == "SC_Info/Manifest.plist" { r.deLaFirma += 1 }
                else { raro(x, "cambió") }
            
            case (true, false):
                if quitadas.contains(where: { x.hasPrefix($0 + "/") }) { r.quitadosConSuExtension += 1 }
                else if deFirma(x) || Self.esResto(deLaApp: x) { r.deLaFirma += 1 }
                else { raro(x, "se quitó") }
            
            default:
                if deFirma(x) { r.deLaFirma += 1 }
                else if propios.contains(x) { r.agregadosPorLaApp.append(x) }
                else { raro(x, "se agregó") }
            }
        }
        return r
    }
}
