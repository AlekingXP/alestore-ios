//
//  Motor.swift
//  AleStore
//

import CodeSignKit
#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif
import Foundation

extension Firma
{
    struct NoSePudo: LocalizedError
    {
        let codigo: String
        let detalle: String
        
        var errorDescription: String? { [Contrato.errores[self.codigo]?.usuario, self.detalle].compactMap { $0 }.joined(separator: " ") + " (\(self.codigo))" }
        var recoverySuggestion: String? { Contrato.errores[self.codigo]?.recomendacion }
        
        /// Un fallo que no trae código propio: la firma no terminó, y se dice si fue por falta de sitio.
        static func alFirmar(_ error: Error) -> NoSePudo
        {
            if let x = error as? NoSePudo { return x }
            return NoSePudo(codigo: Self.sinSitio(error) ? "SIGN-002" : "SIGN-001", detalle: error.localizedDescription)
        }
        
        static func sinSitio(_ error: Error) -> Bool
        {
            let e = error as NSError
            if e.domain == NSCocoaErrorDomain, e.code == CocoaError.fileWriteOutOfSpace.rawValue { return true }
            if e.domain == NSPOSIXErrorDomain, [Int(ENOSPC), Int(EDQUOT)].contains(e.code) { return true }
            return (e.userInfo[NSUnderlyingErrorKey] as? Error).map(Self.sinSitio) ?? false
        }
    }
    
    /// Una app lista para firmar: sus Info.plist ya tienen los identificadores nuevos.
    struct Encargo: Sendable
    {
        var carpeta: URL
        /// La app tal como llegó, para comparar. Si no está, no hay comparación.
        var original: URL?
        var p12: Data
        /// El perfil y lo que pide cada parte, por su carpeta dentro de la app. La app misma es "".
        var perfiles: [String: Perfil]
        var pedidos: [String: [String: Valor]]
        /// Las partes que llegaron sin ningún permiso en su firma: no dicen qué necesitan, y eso no es lo mismo que no necesitar nada.
        var sinDeclarar: Set<String> = []
        /// Por qué el perfil no trae algo que se pidió, y con qué nombre se registró cada grupo en la cuenta, si ya se sabe.
        var faltas: [String: Falta] = [:]
        var nombres: [String: String] = [:]
        /// El equipo de quien firmó la app que llegó. Una cuenta gratuita deja su sufijo en los grupos, y ese sufijo no es parte del nombre.
        var origen = ""
        /// Cómo se llama, sin el sufijo de la cuenta, un grupo sin el que la app no abre. Es el caso de la propia AleStore, que busca el suyo por ese
        /// comienzo. Si su perfil no trae ninguno así, no se firma: instalarla sería dejar a la persona sin ella.
        var imprescindible: String?
        /// Los grupos y llaveros que son de otra app. No pueden acabar en esta firma, los ponga quien los ponga.
        var ajeno: @Sendable (String) -> Bool = { _ in false }
        var conPerfilDeLaApp = false
        var quitadas: [String] = []
        /// Claves de Info.plist que la persona cambió, y archivos que AleStore añade a propósito.
        var libres: Set<String> = []
        var propios: Set<String> = []
    }
    
    struct Resultado: Sendable
    {
        var filas: [Fila]
        var hallazgos: [Hallazgo]
        var partes: [Parte]
        var comparacion: Comparacion?
        var archivos: Archivos?
        var bien: Bool
        
        /// Lo firmado, si la revisión no encontró nada que impida instalarlo. Con un solo fallo confirmado no hay app que mandar, la haya firmado quien la haya
        /// firmado.
        func exigir(_ carpeta: URL) throws -> Aprobada
        {
            let graves = self.hallazgos.filter { Firma.bloquea($0.codigo) }
            if let x = graves.first
            {
                let donde = x.parte.isEmpty ? "" : "\(x.parte): "
                throw NoSePudo(codigo: x.codigo, detalle: donde + x.detalle + (graves.count > 1 ? " Y \(graves.count - 1) más, en el informe." : ""))
            }
            guard self.bien, let suyo = self.partes.first(where: { $0.tipo == "app" })?.firma?.cdhash, !suyo.isEmpty else { throw NoSePudo(codigo: "VERIFY-001", detalle: "") }
            return Aprobada(carpeta: carpeta, cdhash: suyo, rastro: Aprobada.rastro(de: carpeta))
        }
    }
    
    /// Una app firmada y revisada entera, sin nada que impida instalarla. Solo sale de `Resultado.exigir`. Sin ella no se empaqueta, no se exporta, no se
    /// manda y no se instala nada.
    struct Aprobada: Sendable
    {
        let carpeta: URL
        /// El resumen de la firma de la app. Cubre su programa, su Info.plist y la lista de todo lo demás.
        let cdhash: String
        /// Qué archivos había, cuánto medían y cuándo se escribió cada uno. Leerlos enteros otra vez tarda lo que tardó revisarlos; esto delata igual a un paso que
        /// toque la app después.
        private let rastro: String
        
        fileprivate init(carpeta: URL, cdhash: String, rastro: String) { (self.carpeta, self.cdhash, self.rastro) = (carpeta, cdhash, rastro) }
        
        /// Lo que se va a mandar tiene que ser lo que se revisó: ni otra carpeta, ni la misma vuelta a firmar, ni con un archivo tocado.
        func comprobar(_ otra: URL) throws
        {
            let suya = { (x: URL) in x.resolvingSymlinksInPath().standardizedFileURL.path }
            guard suya(otra) == suya(self.carpeta), Firma.programa(de: otra)?.cdhash == self.cdhash, Self.rastro(de: otra) == self.rastro else { throw NoSePudo(codigo: "VERIFY-003", detalle: otra.lastPathComponent) }
        }
        
        fileprivate static func rastro(de carpeta: URL) -> String
        {
            var h = SHA256()
            for ruta in Firma.archivos(de: carpeta)
            {
                var s = stat()
                guard lstat(carpeta.appendingPathComponent(ruta).path, &s) == 0 else { continue }
                #if canImport(Darwin)
                let cuando = s.st_mtimespec
                #else
                let cuando = s.st_mtim
                #endif
                h.update(data: Data("\(ruta)\0\(s.st_size)\0\(cuando.tv_sec).\(cuando.tv_nsec)\n".utf8))
            }
            return h.finalize().hex
        }
    }
    
    /// El programa principal de un paquete, con lo que dice su firma.
    static func programa(de carpeta: URL) -> Programa?
    {
        guard let nombre = Self.leer(carpeta, "Info.plist").flatMap(Valor.diccionario(plist:))?["CFBundleExecutable"]?.comoTexto, !nombre.contains("/") else { return nil }
        return Self.leer(carpeta, nombre).flatMap { Programa($0, comprobar: false) }
    }
    
    /// El equipo de quien firmó una app, tal como llegó. Vacío si no se sabe.
    static func equipo(de carpeta: URL) -> String
    {
        guard let p = Self.programa(de: carpeta) else { return "" }
        return p.permisos?["com.apple.developer.team-identifier"]?.comoTexto ?? p.equipo ?? ""
    }
    
    /// Lo que quedaría en la firma de cada parte.
    struct Plan: Sendable
    {
        var filas: [Fila] = []
        var hallazgos: [Hallazgo] = []
        var permisos: [String: [String: Valor]] = [:]
        fileprivate var infos: [String: Data] = [:]
    }
    
    /// Compone los permisos de cada parte sin tocar nada: qué se quedaría y qué se perdería, y por qué.
    static func planear(_ e: Encargo) throws -> Plan
    {
        var (filas, hallazgos, permisos): ([Fila], [Hallazgo], [String: [String: Valor]]) = ([], [], [:])
        var infos: [String: Data] = [:]
        for (ruta, perfil) in e.perfiles.sorted(by: { $0.key < $1.key })
        {
            guard let bytes = Self.leer(e.carpeta, (ruta.isEmpty ? "" : ruta + "/") + "Info.plist"), let id = Valor.diccionario(plist: bytes)?["CFBundleIdentifier"]?.comoTexto else
            {
                throw NoSePudo(codigo: "IPA-001", detalle: "No se puede leer \(ruta.isEmpty ? "" : ruta + "/")Info.plist.")
            }
            var nombres = e.nombres
            if let g = e.imprescindible, let suyo = perfil.permisos[Self.grupos]?.textos?.first(where: { $0.hasPrefix(g) })
            {
                // con otra cuenta llega con el sufijo de la anterior: vale el que autoriza este perfil
                for x in e.pedidos[ruta]?[Self.grupos]?.textos ?? [] where x.hasPrefix(g) && nombres[x] == nil { nombres[x] = suyo }
            }
            let c = Self.componer(ruta: ruta, id: id, pide: e.pedidos[ruta] ?? [:], perfil: perfil, origen: e.origen, faltas: e.faltas, nombres: nombres)
            infos[ruta] = Data(bytes)
            permisos[ruta] = c.permisos
            if e.sinDeclarar.contains(ruta) { hallazgos.append(Hallazgo("ENT-001", parte: ruta, detalle: "Llegó sin permisos en su firma.")) }
            filas += c.filas
            hallazgos += c.hallazgos
        }
        // el iPhone no la instalaría: se sabe antes de gastar la firma, con los identificadores que ya llevan el equipo
        if let x = Self.repetidos(Self.identificadores(de: e.carpeta, infos)).first { throw NoSePudo(codigo: "IPA-018", detalle: x.porque) }
        hallazgos += Self.gruposRotos(filas, permisos, sinSaber: e.sinDeclarar)
        if let g = e.imprescindible, !(permisos[""]?[Self.grupos]?.textos ?? []).contains(where: { $0.hasPrefix(g) })
        {
            throw NoSePudo(codigo: "GROUP-002", detalle: "Sin «\(g)» en su firma, la app no abriría.")
        }
        return Plan(filas: filas, hallazgos: hallazgos, permisos: permisos, infos: infos)
    }
    
    /// Con qué identificador queda la app, cada extensión y cada biblioteca, por su carpeta.
    private static func identificadores(de carpeta: URL, _ infos: [String: Data]) -> [(ruta: String, id: String)]
    {
        let bibliotecas = Self.contenido(de: carpeta).carpetas.filter { $0.tipo == "framework" }.compactMap { ruta in Self.leer(carpeta, ruta + "/Info.plist").map { (ruta, $0) } }
        return (infos.map { ($0.key, $0.value) } + bibliotecas).compactMap { ruta, info in Valor.diccionario(plist: info)?["CFBundleIdentifier"]?.comoTexto.map { (ruta, $0) } }
    }
    
    /// Deja en cada parte su perfil y, en su Info.plist, el nombre de sus grupos. Es lo que va antes de firmar, firme quien firme.
    static func preparar(_ e: Encargo, _ plan: Plan) throws
    {
        for (ruta, perfil) in e.perfiles
        {
            let suya = ruta.isEmpty ? e.carpeta : e.carpeta.appendingPathComponent(ruta)
            try Self.anotarGrupos(plan.permisos[ruta]?[Self.grupos]?.textos ?? [], en: suya.appendingPathComponent("Info.plist"), plan.infos[ruta] ?? Data())
            try perfil.bytes.write(to: suya.appendingPathComponent("embedded.mobileprovision"), options: .atomic)
        }
    }
    
    /// Planea, firma de adentro hacia afuera y comprueba lo que quedó. Lo que encuentra va en el resultado; quien lo use tiene que pasar por `exigir`.
    static func firmar(_ e: Encargo, avance: (Double) -> Void = { _ in }) throws -> Resultado
    {
        // si algo no cuadra se sabe aquí, y la app queda como llegó
        let plan = try Self.planear(e)
        try Self.preparar(e, plan)
        avance(0.1)
        
        // revisar tarda tanto como firmar: cada mitad de la barra es una cosa
        try Self.sellar(e.carpeta, p12: e.p12, permisos: plan.permisos) { avance(0.1 + $0 * 0.4) }
        return Self.comprobar(e, plan: plan) { avance(0.5 + $0 * 0.5) }
    }
    
    /// Mira una app ya firmada, la haya firmado quien la haya firmado: cada parte por separado, si quedó lo que se había planeado y, si está la original, qué
    /// cambió. `exacto`: firmó este motor, que no añade nada por su cuenta. El anterior copia de más del perfil.
    static func comprobar(_ e: Encargo, plan: Plan? = nil, exacto: Bool = true, avance: (Double) -> Void = { _ in }) -> Resultado
    {
        let hastaAqui = e.original == nil ? 1 : 0.5
        let revision = Self.revisar(Self.fichas(de: e.carpeta, comprobar: true) { avance($0 * hastaAqui) }, conPerfilDeLaApp: e.conPerfilDeLaApp)
        var bien = revision.bien
        var hallazgos = (plan?.hallazgos ?? []) + revision.hallazgos + Self.gruposMalAnotados(e, revision.partes) + Self.ajenos(e, revision.partes)
        var filas = plan?.filas ?? []
        if let plan
        {
            hallazgos += Self.diferencias(plan.permisos, revision.partes, exacto: exacto)
            // en el informe va lo que de verdad lleva la firma
            for i in filas.indices { filas[i].queda = revision.partes.first { $0.paquete == filas[i].parte && ["app", "extension"].contains($0.tipo) }?.permisos?[filas[i].clave] }
        }
        
        var (comparacion, archivos): (Comparacion?, Archivos?) = (nil, nil)
        if let original = e.original
        {
            let c = Self.comparar(Self.fichas(de: original, comprobar: false), revision.partes)
            let a = Self.archivos(antes: original, despues: e.carpeta, quitadas: e.quitadas, libres: e.libres, propios: e.propios) { avance(0.5 + $0 * 0.5) }
            let raros = a.inesperados.map { "\($0.ruta) (\($0.que))" } + c.partes.filter { $0.codigoIntacto == false }.map { "\($0.ruta) (su código cambió)" }
            if !raros.isEmpty
            {
                bien = false
                hallazgos.append(Hallazgo("VERIFY-006", detalle: raros.prefix(10).joined(separator: "; ")))
            }
            (comparacion, archivos) = (c, a)
        }
        return Resultado(filas: filas, hallazgos: hallazgos, partes: revision.partes, comparacion: comparacion, archivos: archivos, bien: bien && !hallazgos.contains { Self.bloquea($0.codigo) })
    }
    
    /// En qué se distingue la firma de lo que se quiso poner, con el nombre de cada cosa.
    static func diferencias(_ previstos: [String: [String: Valor]], _ partes: [Parte], exacto: Bool) -> [Hallazgo]
    {
        let nombres = { (claves: [String]) in claves.sorted().map { Contrato.capacidad(de: $0)?.nombre ?? $0 }.joined(separator: ", ") }
        return previstos.sorted { $0.key < $1.key }.flatMap { ruta, quiso -> [Hallazgo] in
            guard let hay = partes.first(where: { $0.paquete == ruta && ["app", "extension"].contains($0.tipo) })?.permisos else
            {
                return quiso.isEmpty ? [] : [Hallazgo("VERIFY-004", parte: ruta, detalle: "No se encontró su programa, o quedó sin permisos en la firma.")]
            }
            var sale: [Hallazgo] = []
            let perdidos = (quiso[Self.grupos]?.textos ?? []).filter { !(hay[Self.grupos]?.textos ?? []).contains($0) }
            if !perdidos.isEmpty { sale.append(Hallazgo("GROUP-014", parte: ruta, clave: Self.grupos, detalle: "Falta \(perdidos.joined(separator: ", ")).")) }
            
            /// ¿Está en `a` todo lo que dice `b`?
            func cabe(_ b: Valor, en a: Valor?) -> Bool
            {
                if case .lista = b, let xs = b.textos, let ys = a?.textos { return xs.allSatisfy(ys.contains) }
                return a == b
            }
            let faltan = quiso.keys.filter { $0 != Self.grupos && !cabe(quiso[$0]!, en: hay[$0]) }
            if !faltan.isEmpty { sale.append(Hallazgo("ENT-003", parte: ruta, clave: faltan.count == 1 ? faltan[0] : "", detalle: "No quedó como se había previsto: \(nombres(faltan)).")) }
            let sobran = hay.keys.filter { !faltan.contains($0) && !cabe(hay[$0]!, en: quiso[$0]) }
            if !sobran.isEmpty { sale.append(Hallazgo(exacto ? "ENT-003" : "VERIFY-007", parte: ruta, clave: sobran.count == 1 ? sobran[0] : "", detalle: "Lleva algo que nadie pidió: \(nombres(sobran)).")) }
            return sale
        }
    }
    
    private static func ajenos(_ e: Encargo, _ partes: [Parte]) -> [Hallazgo]
    {
        return partes.flatMap { p in
            [Self.grupos, Self.llavero].compactMap { clave in
                let mal = (p.permisos?[clave]?.textos ?? []).filter(e.ajeno)
                return mal.isEmpty ? nil : Hallazgo("ENT-003", parte: p.paquete, clave: clave, detalle: "Entraría en los datos de otra app: \(mal.joined(separator: ", ")).")
            }
        }
    }
    
    /// El Info.plist le dice a la app con qué nombre quedó su grupo. Si nombra uno que la firma no lleva, la app lo pide y el iPhone no se lo da.
    private static func gruposMalAnotados(_ e: Encargo, _ partes: [Parte]) -> [Hallazgo]
    {
        return e.perfiles.keys.sorted().compactMap { ruta in
            let anotados = Self.leer(e.carpeta, (ruta.isEmpty ? "" : ruta + "/") + "Info.plist").flatMap(Valor.diccionario(plist:))?[Self.claveDeGrupos]?.textos ?? []
            let lleva = partes.first { $0.paquete == ruta && ["app", "extension"].contains($0.tipo) }?.permisos?[Self.grupos]?.textos ?? []
            let mal = anotados.filter { !lleva.contains($0) }
            return mal.isEmpty ? nil : Hallazgo("GROUP-014", parte: ruta, clave: Self.grupos, detalle: "Su Info.plist nombra \(mal.joined(separator: ", ")), y su firma no lo lleva.")
        }
    }
    
    /// Escribe en el Info.plist con qué nombre quedó el grupo, que es donde la app puede leerlo sin abrir su propia firma.
    private static func anotarGrupos(_ grupos: [String], en info: URL, _ bytes: Data) throws
    {
        var formato = PropertyListSerialization.PropertyListFormat.binary
        guard var d = try PropertyListSerialization.propertyList(from: bytes, options: [], format: &formato) as? [String: Any] else { return }
        if grupos.isEmpty, d[Self.claveDeGrupos] == nil { return }
        d[Self.claveDeGrupos] = grupos.isEmpty ? nil : grupos
        try PropertyListSerialization.data(fromPropertyList: d, format: formato, options: 0).write(to: info, options: .atomic)
    }
    
    /// Un grupo solo sirve si la app y la extensión que lo pedían quedan las dos con el mismo. `sinSaber`: las partes que llegaron sin permisos en su firma.
    static func gruposRotos(_ filas: [Fila], _ permisos: [String: [String: Valor]], sinSaber: Set<String> = []) -> [Hallazgo]
    {
        func quedo(_ g: String, en ruta: String) -> String?
        {
            let suyos = permisos[ruta]?[Self.grupos]?.textos ?? []
            if suyos.contains(g) { return g }
            let renombres = filas.first { $0.parte == ruta && $0.clave == Self.grupos }?.renombres ?? []
            return renombres.first { $0.pedido == g && suyos.contains($0.autorizado) }?.autorizado
        }
        let pide = { (ruta: String) in Set(filas.first { $0.parte == ruta && $0.clave == Self.grupos }?.pedido?.textos ?? []) }
        return permisos.keys.filter { !$0.isEmpty }.sorted().compactMap { ruta in
            let (deLaApp, suyos) = (pide(""), pide(ruta))
            let rotos = deLaApp.intersection(suyos).filter { quedo($0, en: "") != quedo($0, en: ruta) }.sorted()
            if !rotos.isEmpty { return Hallazgo("GROUP-003", parte: ruta, clave: Self.grupos, detalle: rotos.joined(separator: ", ")) }
            // ya venían así: ningún nombre se cambia, pero quien la use tiene que saber que esa parte no verá lo de la app. De una app que llegó sin firma no
            // se sabe qué grupos pide, y no se dice que no pida ninguno
            guard !suyos.isEmpty, deLaApp.isDisjoint(with: suyos), !(deLaApp.isEmpty && sinSaber.contains("")) else { return nil }
            let lista = { (x: Set<String>) in x.sorted().joined(separator: ", ") }
            let mayusculas = Set(deLaApp.map { $0.lowercased() }).isDisjoint(with: Set(suyos.map { $0.lowercased() })) ? "" : " Solo se distinguen en las mayúsculas, y para el iPhone son otros."
            return Hallazgo("GROUP-016", parte: ruta, clave: Self.grupos, detalle: "La app \(deLaApp.isEmpty ? "no pide ninguno" : "pide \(lista(deLaApp))") y esta parte pide \(lista(suyos)).\(mayusculas)")
        }
    }
}

// MARK: - Sellar

extension Firma
{
    struct Pieza: Sendable
    {
        /// La carpeta del paquete, o la ruta del programa si va suelto.
        let ruta: String
        let programa: String
        let esPaquete: Bool
    }
    
    /// Lo que lleva firma propia dentro de la app, de lo más hondo a lo de fuera: la app va al final y sella todo lo demás. Y lo que tendría que llevarla y
    /// no se puede firmar, con el porqué. Cada programa se abre una vez, y solo su cabecera.
    static func piezas(de carpeta: URL) -> (piezas: [Pieza], rotas: [Hallazgo])
    {
        let (archivos, carpetas) = Self.contenido(de: carpeta)
        var (salen, rotas, conPaquete): ([Pieza], [Hallazgo], Set<String>) = ([], [], [])
        
        /// ¿Es un programa, y por qué no se puede firmar? Un .o y una biblioteca para compilar son datos, aunque empiecen igual.
        func mirar(_ ruta: String) -> (esUno: Bool, porque: String?)
        {
            guard Self.pareceUnPrograma(carpeta.path + "/" + ruta), let bytes = Self.leer(carpeta, ruta), !Programa.esObjeto(bytes), !Programa.esParaCompilar(bytes) else { return (false, nil) }
            return (true, Programa.porQueNoSeFirma(bytes))
        }
        
        for ruta in [""] + carpetas
        {
            let tipo = ruta.isEmpty ? "app" : ruta.tipo.lowercased(), raiz = ruta.isEmpty ? "" : ruta + "/"
            guard Constants.bundleExtensions.contains(tipo) else { continue }
            let declarado = Self.leer(carpeta, raiz + "Info.plist").flatMap(Valor.diccionario(plist:))?["CFBundleExecutable"]?.comoTexto
            // si no dice cuál es, el que se llama como su carpeta
            let nombre = declarado ?? (ruta.isEmpty ? carpeta.lastPathComponent : ruta).sinTipo
            let programa = raiz + nombre, x = nombre.isEmpty || nombre.contains("/") ? (esUno: false, porque: nil) : mirar(programa)
            if x.esUno { conPaquete.insert(programa) }
            if x.esUno, x.porque == nil { salen.append(Pieza(ruta: ruta, programa: programa, esPaquete: true)); continue }
            
            // a una app y a una extensión no les puede faltar; a una biblioteca, si dice cuál es. Un .bundle muchas veces nombra uno que no trae
            guard x.esUno || ["app", "appex"].contains(tipo) || (tipo == "framework" && declarado != nil) else { continue }
            let hay = access(carpeta.path + "/" + programa, F_OK) == 0
            rotas.append(Hallazgo(ruta.isEmpty && !hay ? "IPA-001" : "IPA-006", parte: ruta, detalle: "\(programa): \(x.porque ?? (hay ? "no es un programa de iPhone" : "no está"))."))
        }
        // una carpeta con su Info.plist y el programa que nombra también es un paquete, se llame como se llame: la revisión y el iPhone miran que lo selle
        let conInfo = Set(archivos.filter { $0.hasSuffix("/Info.plist") }.map(\.carpeta))
        var nombrado: [String: String] = [:]
        func esDeSuCarpeta(_ ruta: String) -> Bool
        {
            let suya = ruta.carpeta
            guard conInfo.contains(suya) else { return false }
            if nombrado[suya] == nil
            {
                let info = Self.leer(carpeta, suya + "/Info.plist").flatMap(Valor.diccionario(plist:))
                // sin decir cuál, el que se llama como su carpeta, si su nombre tiene final: así lo busca la tienda
                nombrado[suya] = info.map { $0["CFBundleExecutable"]?.comoTexto ?? (suya.tipo.isEmpty ? "" : suya.sinTipo) } ?? ""
            }
            return nombrado[suya] == ruta.nombre
        }
        for ruta in archivos where !conPaquete.contains(ruta)
        {
            let x = mirar(ruta)
            if let porque = x.porque { rotas.append(Hallazgo("IPA-006", parte: ruta, detalle: "\(ruta): \(porque).")) }
            else if x.esUno { let suyo = esDeSuCarpeta(ruta); salen.append(Pieza(ruta: suyo ? ruta.carpeta : ruta, programa: ruta, esPaquete: suyo)) }
        }
        let hondo = { (p: Pieza) in p.ruta.isEmpty ? -1 : p.ruta.utf8.filter { $0 == UInt8(ascii: "/") }.count }
        return (salen.sorted { (hondo($1), $0.ruta) < (hondo($0), $1.ruta) }, rotas)
    }
    
    /// Si uno de los programas de la app no se puede firmar, cuál y por qué. Se mira antes de tocar nada, firme el motor que firme.
    static func danada(_ carpeta: URL) -> NoSePudo? { Self.danada(Self.piezas(de: carpeta).rotas) }
    
    private static func danada(_ rotas: [Hallazgo]) -> NoSePudo?
    {
        return rotas.first.map { NoSePudo(codigo: $0.codigo, detalle: $0.detalle + (rotas.count > 1 ? " Y \(rotas.count - 1) más." : "")) }
    }
    
    /// Firma cada pieza una sola vez. Los permisos van solo en la app y en sus extensiones: Apple no los admite en una biblioteca.
    static func sellar(_ carpeta: URL, p12: Data, permisos: [String: [String: Valor]], avance: (Double) -> Void = { _ in }) throws
    {
        let firmante = CMSSigner(p12Data: p12)
        guard let hoja = firmante.leafCertificate, let equipo = hoja.organizationalUnit else { throw NoSePudo(codigo: "CERT-002", detalle: "") }
        if let vence = hoja.notAfter, vence < Date() { throw NoSePudo(codigo: "CERT-001", detalle: "Venció el \(ISO8601DateFormatter().string(from: vence).prefix(10)).") }
        try Certificado(der: hoja.rawDER)?.exigirQueFirme()
        let (piezas, rotas) = Self.piezas(de: carpeta)
        if let x = Self.danada(rotas) { throw x }
        
        // cada paquete estrena su sello, y lo que dejó otra firma en su raíz no se sella
        let paquetes = piezas.filter(\.esPaquete).map { $0.ruta.isEmpty ? "" : $0.ruta + "/" }
        for x in paquetes.flatMap({ p in Self.restosDeFirma.union(["_CodeSignature"]).map { carpeta.appendingPathComponent(p + $0) } })
        {
            var s = stat()
            if lstat(x.path, &s) == 0 { try FileManager.default.removeItem(at: x) }
        }
        // los sellos que se irán poniendo: el de cada paquete ya está cuando le toca al que lo lleva dentro
        let archivos = Self.enOrden(Self.archivos(de: carpeta) + paquetes.map { $0 + "_CodeSignature/CodeResources" })
        var resumenes = Resumenes(carpeta)
        for (i, p) in piezas.enumerated()
        {
            let programa = carpeta.appendingPathComponent(p.programa)
            var id = programa.lastPathComponent
            var (info, recursos): (Data?, Data?) = (nil, nil)
            if p.esPaquete
            {
                let raiz = p.ruta.isEmpty ? "" : p.ruta + "/", sello = carpeta.appendingPathComponent(raiz + "_CodeSignature"), suyo = programa.lastPathComponent
                info = try? Data(contentsOf: carpeta.appendingPathComponent(raiz + "Info.plist"))
                id = info.flatMap(Valor.diccionario(plist:))?["CFBundleIdentifier"]?.comoTexto ?? id
                let dentro = Self.dentro(de: p.ruta, archivos).filter { $0 != suyo && $0 != "_CodeSignature/CodeResources" }
                let lista = try Self.listaDeRecursos(Array(zip(dentro, resumenes.de(dentro.map { raiz + $0 }))))
                try FileManager.default.createDirectory(at: sello, withIntermediateDirectories: true)
                try lista.write(to: sello.appendingPathComponent("CodeResources"), options: .atomic)
                recursos = lista
            }
            let suyos = p.esPaquete ? permisos[p.ruta] ?? [:] : [:]
            let firmado = try MachOSigner(binaryData: Programa.conLoDeDetras(Data(contentsOf: programa, options: Self.sinTraerlo)), bundleIdentifier: id, teamIdentifier: equipo, entitlementsXML: suyos.isEmpty ? nil : Valor.xml(suyos),
                                          infoPlistData: info, codeResourcesData: recursos, cmsSigner: firmante).sign()
            try firmado.write(to: programa, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: programa.path)
            resumenes.olvidar(p.programa)
            avance(Double(i + 1) / Double(piezas.count))
        }
    }
}
