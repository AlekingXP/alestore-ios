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
    private static let paquetes: Set = ["app", "appex", "framework", "bundle", "xpc"]
    
    /// Lo que hay dentro de una carpeta, como rutas desde ella y en orden. El sistema las da ya relativas. Comparar rutas enteras falla en un
    /// iPhone: /var y /private/var son la misma carpeta y cada llamada contesta con una de las dos.
    static func contenido(de carpeta: URL) -> (archivos: [String], carpetas: [String])
    {
        let todo = ((try? FileManager.default.subpathsOfDirectory(atPath: carpeta.path)) ?? []).sorted { $0.utf8.lexicographicallyPrecedes($1.utf8) }
        let carpetas = Set(todo.filter { (try? carpeta.appendingPathComponent($0).resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true })
        return (todo.filter { !carpetas.contains($0) }, todo.filter(carpetas.contains))
    }
    
    static func archivos(de carpeta: URL) -> [String] { Self.contenido(de: carpeta).archivos }
    
    static func leer(_ carpeta: URL, _ ruta: String) -> Data?
    {
        return try? Data(contentsOf: carpeta.appendingPathComponent(ruta), options: .mappedIfSafe)
    }
    
    private static func cabeza(_ url: URL) -> Data
    {
        guard let x = try? FileHandle(forReadingFrom: url) else { return Data() }
        defer { try? x.close() }
        return (try? x.read(upToCount: 4)) ?? Data()
    }
    
    private static func paquete(de carpeta: String) -> String
    {
        var c = carpeta
        while !c.isEmpty, !Self.paquetes.contains((c as NSString).pathExtension) { c = (c as NSString).deletingLastPathComponent }
        return c
    }
    
    /// Qué programas se revisan si hay más de los que caben: antes que ninguno, los de la app y sus extensiones. Sin ellos no se puede revisar lo demás.
    /// El tope cuenta los que de verdad se leen: una app con miles de .class de Java, que empiezan igual, no se queda sin revisar.
    static func lasQueCaben<T>(_ rutas: [String], tope: Int = 400, leer: (String) -> T?) -> [(ruta: String, leido: T)]
    {
        let dePrimera = { (r: String) in !r.contains("/") || (r as NSString).deletingLastPathComponent.hasSuffix(".appex") }
        var caben: [(ruta: String, leido: T)] = []
        for r in rutas.filter(dePrimera) + rutas.filter({ !dePrimera($0) }) where caben.count < tope
        {
            if let x = leer(r) { caben.append((r, x)) }
        }
        return caben.sorted { $0.ruta.utf8.lexicographicallyPrecedes($1.ruta.utf8) }
    }
    
    /// Los programas de una app, cada uno con lo que dice su firma. Con `comprobar` se mira además si la firma cuadra con sus bytes.
    static func fichas(de carpeta: URL, comprobar: Bool) -> [Parte]
    {
        let todos = Self.archivos(de: carpeta)
        var infos: [String: [String: Valor]] = [:]
        var resumenes: [String: Data] = [:]
        var salen: [Parte] = []
        
        let programa = { (ruta: String) -> Programa? in
            guard Programa.pareceUno(Self.cabeza(carpeta.appendingPathComponent(ruta))), let bytes = Self.leer(carpeta, ruta), !Programa.esObjeto(bytes) else { return nil }
            return Programa(bytes, comprobar: comprobar) ?? Programa(ilegible: bytes)
        }
        for (ruta, p) in Self.lasQueCaben(todos, leer: programa)
        {
            let suCarpeta = (ruta as NSString).deletingLastPathComponent
            let nombre = (ruta as NSString).lastPathComponent
            let junto = { (x: String) in suCarpeta.isEmpty ? x : suCarpeta + "/" + x }
            
            if infos[suCarpeta] == nil { infos[suCarpeta] = Self.leer(carpeta, junto("Info.plist")).flatMap(Valor.diccionario(plist:)) ?? [:] }
            let info = infos[suCarpeta] ?? [:]
            let suyo = info["CFBundleExecutable"]?.comoTexto == nombre
            
            let tipo: String
            switch (suyo, (suCarpeta as NSString).pathExtension)
            {
            case (false, _): tipo = "suelto"
            case (_, _) where suCarpeta.isEmpty: tipo = "app"
            case (_, "appex"): tipo = "extension"
            case (_, "framework"): tipo = "biblioteca"
            case (_, "app"): tipo = "app_anidada"
            default: tipo = "paquete"
            }
            
            var parte = Parte(ruta: ruta, paquete: suyo ? suCarpeta : Self.paquete(de: suCarpeta), tipo: tipo, identificador: suyo ? info["CFBundleIdentifier"]?.comoTexto : nil,
                              arquitecturas: p.arquitecturas.sorted(), firmado: p.firmado, permisos: p.permisos, recursos: [], contenido: p.contenido)
            var recursos: [String] = []
            if comprobar, suyo
            {
                recursos = Self.recursos(de: carpeta, paquete: suCarpeta, programa: nombre, todos: todos, resumenes: &resumenes)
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
                                   noAutoriza: (p.permisos ?? [:]).filter { $0.key != "com.apple.developer.team-identifier" && !Self.autoriza($0.value, da: q.permisos[$0.key]) }.keys.sorted())
                } ?? Parte.SuPerfil(error: "no trae una lista válida")
            }
            salen.append(parte)
        }
        return salen
    }
    
    /// Compara un paquete con la lista que se selló (`_CodeSignature/CodeResources`): qué falta, qué cambió y qué se agregó.
    private static func recursos(de carpeta: URL, paquete: String, programa: String, todos: [String], resumenes: inout [String: Data]) -> [String]
    {
        let raiz = paquete.isEmpty ? "" : paquete + "/"
        guard let lista = Self.leer(carpeta, raiz + "_CodeSignature/CodeResources") else { return [] }
        guard case .grupo(let sellados)? = Valor.diccionario(plist: lista)?["files2"] else { return ["CodeResources no se puede leer"] }
        
        var mal: [String] = []
        let suyos = Set(todos.filter { $0.hasPrefix(raiz) }.map { String($0.dropFirst(raiz.count)) })
        for (ruta, v) in sellados.sorted(by: { $0.key < $1.key })
        {
            guard mal.count <= 20 else { break }
            guard case .grupo(let e) = v, case .datos(let resumen)? = e["hash2"] else { continue }
            if !suyos.contains(ruta)
            {
                if e["optional"] != .booleano(true) { mal.append("falta \(ruta)") }
                continue
            }
            let entera = raiz + ruta
            if resumenes[entera] == nil { resumenes[entera] = Self.leer(carpeta, entera).map { Programa.resumir($0, tipo: 2) } }
            if resumenes[entera] != resumen { mal.append("cambió \(ruta)") }
        }
        
        // En un iPhone, lo de dentro de una biblioteca o una extensión se sella archivo por archivo, igual que lo demás: uno de más ahí también
        // invalida la app. Solo se salta lo que va dentro de un paquete sellado entero, con su `cdhash`.
        let enteros = sellados.filter { if case .grupo(let e) = $0.value { return e["cdhash"] != nil } else { return false } }.map { $0.key + "/" }
        let deMas = suyos.filter { r in
            sellados[r] == nil && r != programa && r != "Info.plist" && r != "PkgInfo" && !r.hasPrefix("_CodeSignature/") && !r.hasSuffix(".DS_Store") && !r.hasSuffix("locversion.plist")
                && !r.split(separator: "/").contains("SC_Info") && !enteros.contains(where: r.hasPrefix)
        }
        return mal + deMas.sorted().prefix(10).map { "se agregó \($0)" }
    }
}

// MARK: - La revisión

extension Firma
{
    /// Revisa una por una las partes de una app ya firmada: lo que un iPhone exige de cada programa antes de dejarlo correr.
    /// `conPerfilDeLaApp`: la persona eligió firmar las extensiones con el perfil de la app, así que su identificador no será el del perfil.
    static func revisar(_ partes: [Parte], conPerfilDeLaApp: Bool = false) -> (partes: [Parte], hallazgos: [Hallazgo], bien: Bool)
    {
        let app = partes.first { $0.tipo == "app" }
        let (equipo, idApp) = (app?.firma?.equipo ?? "", app?.identificador ?? "")
        var hallazgos = app == nil ? [Hallazgo("VERIFY-004", detalle: "No se encontró el programa de la app en el paquete firmado.")] : []
        var todas = app != nil
        
        let salen = partes.map { p -> Parte in
            var revisiones: [Revision] = []
            func anota(_ que: String, _ bien: Bool, grave: Bool = true, _ detalle: String) { revisiones.append(Revision(que: que, bien: bien, grave: grave, detalle: bien ? "" : detalle)) }
            
            let firmada = p.firma?.local == false && p.huella != nil
            anota("firma", firmada, p.firmado ? "Lleva una firma local, sin certificado." : "No lleva firma.")
            if firmada, let f = p.firma
            {
                let porque = f.alterado.map { "Su código no es el que se firmó: \($0)" }
                    ?? (f.casillasRotas.isEmpty ? "Su lista de recursos no cuadra: \(p.recursos.prefix(5).joined(separator: "; "))" : "Lo que guarda la firma no coincide con su resumen: \(f.casillasRotas.joined(separator: ", "))")
                anota("integridad", f.alterado == nil && f.casillasRotas.isEmpty && p.recursos.isEmpty, porque)
                // iOS no carga dentro de una app código firmado por otro equipo
                anota("mismo_firmante", p.huella == app?.huella && f.equipo == equipo && !equipo.isEmpty, "La firmó otro certificado u otro equipo («\(f.equipo ?? "")»); la app es de «\(equipo)».")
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
            
            let fallas = revisiones.filter { !$0.bien && $0.grave }
            if !fallas.isEmpty
            {
                todas = false
                let que = Set(fallas.map(\.que))
                let codigo = !que.isDisjoint(with: ["perfil", "identidad", "prefijo_de_la_app"]) ? "VERIFY-005" : que == ["autorizados"] ? "ENT-003" : "VERIFY-004"
                hallazgos.append(Hallazgo(codigo, parte: p.ruta, detalle: fallas.map(\.detalle).joined(separator: " ")))
            }
            var x = p
            x.revisiones = revisiones
            x.estado = fallas.isEmpty ? "bien" : "falla"
            return x
        }
        return (salen, hallazgos, todas)
    }
    
    private static func revisarIdentidad(de p: Parte, _ f: Parte.Datos, idApp: String, conPerfilDeLaApp: Bool, anota: (String, Bool, Bool, String) -> Void)
    {
        let id = p.identificador ?? ""
        let suya = p.permisos?["application-identifier"]?.comoTexto ?? ""
        if let q = p.perfil, q.error == nil
        {
            anota("perfil", !q.vencido && q.traeElCertificado && q.equipo == f.equipo, true,
                  q.vencido ? "Su perfil está vencido." : !q.traeElCertificado ? "Su perfil no incluye el certificado con que se firmó." : "Su perfil es del equipo «\(q.equipo ?? "")» y la firma dice «\(f.equipo ?? "")».")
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
    static func comparar(_ antes: [Parte], _ despues: [Parte]) -> Comparacion
    {
        let a = Dictionary(antes.map { ($0.ruta, $0) }) { x, _ in x }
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
    
    /// ¿Son el mismo archivo, byte por byte? Nada si alguno no se deja leer. Va por trozos: un juego trae archivos de varios GB, y con los dos
    /// enteros a la vez no caben en lo que un iPhone le deja a una app.
    private static func sonIguales(_ a: URL, _ b: URL) -> Bool?
    {
        let (x, y) = (open(a.path, O_RDONLY), open(b.path, O_RDONLY))
        defer
        {
            if x >= 0 { close(x) }
            if y >= 0 { close(y) }
        }
        var (s, t) = (stat(), stat())
        guard x >= 0, y >= 0, fstat(x, &s) == 0, fstat(y, &t) == 0 else { return nil }
        guard s.st_size == t.st_size else { return false }
        
        let trozo = min(1 << 20, Int(s.st_size) + 1)
        var (p, q) = ([UInt8](repeating: 0, count: trozo), [UInt8](repeating: 0, count: trozo))
        func llenar(_ de: Int32, _ en: inout [UInt8]) -> Int?
        {
            var n = 0
            while n < trozo
            {
                let leidos = en.withUnsafeMutableBytes { read(de, $0.baseAddress! + n, trozo - n) }
                if leidos < 0 { return nil }
                if leidos == 0 { break }
                n += leidos
            }
            return n
        }
        while true
        {
            guard let n = llenar(x, &p), let m = llenar(y, &q) else { return nil }
            if n != m || memcmp(p, q, n) != 0 { return false }
            if n < trozo { return true }
        }
    }
    
    /// Lo que este motor escribe en un `Info.plist`: lo necesita para abrir la app y para saber si está instalada.
    static let editables: Set = ["CFBundleIdentifier", claveDeGrupos, "CFBundleURLTypes", "UTExportedTypeDeclarations", "BGTaskSchedulerPermittedIdentifiers", "NSExtension", "DTXcode", "DTXcodeBuild", "ALTCertificateID"]
    
    /// Qué archivos cambió la firma, comparando la app original con la firmada. `libres`: claves de Info.plist que la persona pidió cambiar.
    /// `propios`: archivos que AleStore añade a propósito. `quitadas`: carpetas de extensiones que se quitaron.
    static func archivos(antes original: URL, despues firmada: URL, quitadas: [String] = [], libres: Set<String> = [], propios: Set<String> = []) -> Archivos
    {
        let (na, nd) = (Set(Self.archivos(de: original)), Set(Self.archivos(de: firmada)))
        var r = Archivos(antes: na.count, despues: nd.count)
        let deFirma = { (x: String) in ("/" + x).hasSuffix("/embedded.mobileprovision") || ("/" + x).contains("/_CodeSignature/") }
        func raro(_ ruta: String, _ que: String) { if r.inesperados.count < 40 { r.inesperados.append(.init(ruta: ruta, que: que)) } }
        
        for x in na.union(nd).sorted()
        {
            switch (na.contains(x), nd.contains(x))
            {
            case (true, true):
                let (a, b) = (original.appendingPathComponent(x), firmada.appendingPathComponent(x))
                guard let iguales = Self.sonIguales(a, b) else { raro(x, "no se pudo leer"); continue }
                if iguales { r.iguales += 1 }
                else if deFirma(x) { r.deLaFirma += 1 }
                else if Programa.pareceUno(Self.cabeza(a)), Programa.pareceUno(Self.cabeza(b)) { r.programasFirmados += 1 } // que su código sea el mismo se mira parte por parte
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
                else if deFirma(x) { r.deLaFirma += 1 }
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
