//
//  Motor.swift
//  AleStore
//

import CodeSignKit
import Foundation

extension Firma
{
    struct NoSePudo: LocalizedError
    {
        let codigo: String
        let detalle: String
        
        var errorDescription: String? { [Contrato.errores[self.codigo]?.usuario, self.detalle].compactMap { $0 }.joined(separator: " ") + " (\(self.codigo))" }
        var recoverySuggestion: String? { Contrato.errores[self.codigo]?.recomendacion }
        
        /// El motor anterior la firmaría igual, pero para nada: el iPhone la rechaza, la app no vuelve a abrir, o su firmador se cae con ella.
        var esDefinitivo: Bool { self.codigo.hasPrefix("PROFILE") || ["GROUP-002", "GROUP-010", "ACCOUNT-003", "IPA-006"].contains(self.codigo) }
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
    }
    
    /// Compone los permisos de cada parte, firma de adentro hacia afuera y comprueba lo que quedó.
    static func firmar(_ e: Encargo, avance: (Double) -> Void = { _ in }) throws -> Resultado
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
        hallazgos += Self.gruposRotos(filas, permisos)
        if let g = e.imprescindible, !(permisos[""]?[Self.grupos]?.textos ?? []).contains(where: { $0.hasPrefix(g) })
        {
            throw NoSePudo(codigo: "GROUP-002", detalle: "Sin «\(g)» en su firma, la app no abriría.")
        }
        
        // hasta aquí no se ha tocado nada: si algo no cuadraba, la app queda como llegó
        for (ruta, perfil) in e.perfiles
        {
            let suya = ruta.isEmpty ? e.carpeta : e.carpeta.appendingPathComponent(ruta)
            try Self.anotarGrupos(permisos[ruta]?[Self.grupos]?.textos ?? [], en: suya.appendingPathComponent("Info.plist"), infos[ruta] ?? Data())
            try perfil.bytes.write(to: suya.appendingPathComponent("embedded.mobileprovision"), options: .atomic)
        }
        avance(0.1)
        
        try Self.sellar(e.carpeta, p12: e.p12, permisos: permisos) { avance(0.1 + $0 * 0.6) }
        
        var r = Self.comprobar(e)
        // lo que se lee de la firma tiene que ser lo que se quiso poner
        for (ruta, previstos) in permisos.sorted(by: { $0.key < $1.key })
        {
            guard let p = r.partes.first(where: { $0.paquete == ruta && ["app", "extension"].contains($0.tipo) }), p.permisos != previstos else { continue }
            r.bien = false
            r.hallazgos.append(Hallazgo("ENT-003", parte: ruta, detalle: "Los permisos leídos de la firma no son los que se compusieron."))
        }
        r.filas = filas
        r.hallazgos = hallazgos + r.hallazgos
        avance(1)
        return r
    }
    
    /// Mira una app ya firmada, la haya firmado quien la haya firmado: cada parte por separado y, si está la original, qué cambió.
    /// No detiene la instalación: lo que encuentra va en el informe, y quien decide es el iPhone.
    static func comprobar(_ e: Encargo) -> Resultado
    {
        let revision = Self.revisar(Self.fichas(de: e.carpeta, comprobar: true), conPerfilDeLaApp: e.conPerfilDeLaApp)
        var bien = revision.bien
        var hallazgos = revision.hallazgos
        
        var (comparacion, archivos): (Comparacion?, Archivos?) = (nil, nil)
        if let original = e.original
        {
            let c = Self.comparar(Self.fichas(de: original, comprobar: false), revision.partes)
            let a = Self.archivos(antes: original, despues: e.carpeta, quitadas: e.quitadas, libres: e.libres, propios: e.propios)
            let raros = a.inesperados.map { "\($0.ruta) (\($0.que))" } + c.partes.filter { $0.codigoIntacto == false }.map { "\($0.ruta) (su código cambió)" }
            if !raros.isEmpty
            {
                bien = false
                hallazgos.append(Hallazgo("VERIFY-006", detalle: raros.prefix(10).joined(separator: "; ")))
            }
            (comparacion, archivos) = (c, a)
        }
        return Resultado(filas: [], hallazgos: hallazgos, partes: revision.partes, comparacion: comparacion, archivos: archivos, bien: bien)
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
    
    /// Un grupo solo sirve si la app y la extensión que lo pedían quedan las dos con el mismo.
    static func gruposRotos(_ filas: [Fila], _ permisos: [String: [String: Valor]]) -> [Hallazgo]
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
            let rotos = pide("").intersection(pide(ruta)).filter { quedo($0, en: "") != quedo($0, en: ruta) }.sorted()
            return rotos.isEmpty ? nil : Hallazgo("GROUP-003", parte: ruta, clave: Self.grupos, detalle: rotos.joined(separator: ", "))
        }
    }
}

// MARK: - Sellar

extension Firma
{
    private struct Pieza
    {
        /// La carpeta del paquete, o la ruta del programa si va suelto.
        let ruta: String
        let programa: String
        let esPaquete: Bool
    }
    
    /// Lo que lleva firma propia dentro de la app, de lo más hondo a lo de fuera. La app va al final: sella todo lo demás.
    private static func piezas(de carpeta: URL) -> [Pieza]
    {
        // un .class de Java empieza igual que un programa de varias arquitecturas: solo cuenta lo que de verdad se deja leer
        let sirve = { (ruta: String) in Self.leer(carpeta, ruta).map { Programa.pareceUno($0) && !Programa.esObjeto($0) && Programa($0, comprobar: false) != nil } ?? false }
        let (archivos, carpetas) = Self.contenido(de: carpeta)
        
        var salen: [Pieza] = []
        var conPaquete: Set<String> = []
        for ruta in carpetas where Constants.bundleExtensions.contains((ruta as NSString).pathExtension.lowercased())
        {
            guard let nombre = MachOParser.findExecutable(at: carpeta.appendingPathComponent(ruta))?.lastPathComponent, sirve(ruta + "/" + nombre) else { continue }
            salen.append(Pieza(ruta: ruta, programa: ruta + "/" + nombre, esPaquete: true))
            conPaquete.insert(ruta + "/" + nombre)
        }
        let suyo = MachOParser.findExecutable(at: carpeta)?.lastPathComponent ?? ""
        conPaquete.insert(suyo)
        for ruta in archivos where !conPaquete.contains(ruta) && sirve(ruta) { salen.append(Pieza(ruta: ruta, programa: ruta, esPaquete: false)) }
        
        let hondo = { (p: Pieza) in p.ruta.utf8.filter { $0 == UInt8(ascii: "/") }.count }
        return salen.sorted { (hondo($1), $0.ruta) < (hondo($0), $1.ruta) } + [Pieza(ruta: "", programa: suyo, esPaquete: true)]
    }
    
    /// Si uno de los programas de la app no se puede firmar, cuál y por qué. Se mira antes de tocar nada, firme el motor que firme.
    static func danada(_ carpeta: URL) -> NoSePudo?
    {
        return Self.piezas(de: carpeta).lazy.compactMap { p in
            guard let bytes = Self.leer(carpeta, p.programa) else { return NoSePudo(codigo: "IPA-001", detalle: "No está \(p.programa).") }
            return Programa.porQueNoSeFirma(bytes).map { NoSePudo(codigo: "IPA-006", detalle: "\(p.programa): \($0).") }
        }.first
    }
    
    /// Firma cada pieza una sola vez. Los permisos van solo en la app y en sus extensiones: Apple no los admite en una biblioteca.
    static func sellar(_ carpeta: URL, p12: Data, permisos: [String: [String: Valor]], avance: (Double) -> Void = { _ in }) throws
    {
        let firmante = CMSSigner(p12Data: p12)
        guard let equipo = firmante.leafCertificate?.organizationalUnit else { throw NoSePudo(codigo: "CERT-002", detalle: "") }
        
        if let x = Self.danada(carpeta) { throw x }
        let piezas = Self.piezas(de: carpeta)
        for (i, p) in piezas.enumerated()
        {
            let programa = carpeta.appendingPathComponent(p.programa)
            var id = programa.lastPathComponent
            var (info, recursos): (Data?, Data?) = (nil, nil)
            if p.esPaquete
            {
                let suya = p.ruta.isEmpty ? carpeta : carpeta.appendingPathComponent(p.ruta)
                info = try? Data(contentsOf: suya.appendingPathComponent("Info.plist"))
                id = info.flatMap(Valor.diccionario(plist:))?["CFBundleIdentifier"]?.comoTexto ?? id
                let sello = suya.appendingPathComponent("_CodeSignature")
                try? FileManager.default.removeItem(at: sello)
                let lista = try CodeResourcesBuilder(bundleURL: suya, executableName: programa.lastPathComponent).build()
                try FileManager.default.createDirectory(at: sello, withIntermediateDirectories: true)
                try lista.write(to: sello.appendingPathComponent("CodeResources"), options: .atomic)
                recursos = lista
            }
            let suyos = p.esPaquete ? permisos[p.ruta] ?? [:] : [:]
            let firmado = try MachOSigner(binaryData: Data(contentsOf: programa), bundleIdentifier: id, teamIdentifier: equipo, entitlementsXML: suyos.isEmpty ? nil : Valor.xml(suyos),
                                          infoPlistData: info, codeResourcesData: recursos, cmsSigner: firmante).sign()
            try firmado.write(to: programa, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: programa.path)
            avance(Double(i + 1) / Double(piezas.count))
        }
    }
}
