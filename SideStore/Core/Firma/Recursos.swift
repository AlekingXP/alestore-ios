//
//  Recursos.swift
//  AleStore
//

import CodeSignKit
import Foundation
#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif

// La lista de recursos de un paquete (`_CodeSignature/CodeResources`): qué archivos trae y con qué resumen. Lleva escritas las reglas de siempre, las de
// CodeSignKit; lo que cambia es que se hace en una vuelta. La de allí vuelve a listar y a resumir todo por cada paquete que va dentro de otro.

extension Firma
{
    /// Los dos resúmenes con que se sella un archivo.
    struct Resumido: Sendable
    {
        let sha1: Data
        let sha256: Data
        
        init?(_ ruta: String)
        {
            var (a, b) = (Insecure.SHA1(), SHA256())
            guard Firma.recorrer(ruta, { a.update(bufferPointer: $0); b.update(bufferPointer: $0) }) else { return nil }
            (self.sha1, self.sha256) = (Data(a.finalize()), Data(b.finalize()))
        }
    }
    
    /// Los de una app mientras se firma. Lo que va dentro de una extensión lo sellan ella y la app: se lee una vez.
    struct Resumenes
    {
        private let raiz: String
        private var suyos: [String: Resumido] = [:]
        
        init(_ carpeta: URL) { self.raiz = carpeta.path + "/" }
        
        mutating func de(_ rutas: [String]) throws -> [Resumido]
        {
            let (raiz, faltan) = (self.raiz, rutas.filter { self.suyos[$0] == nil })
            for (ruta, x) in zip(faltan, Firma.aLaVez(faltan.count) { Resumido(raiz + faltan[$0]) })
            {
                guard let x else { throw NoSePudo(codigo: "IPA-001", detalle: "No se puede leer \(ruta).") }
                self.suyos[ruta] = x
            }
            return rutas.compactMap { self.suyos[$0] }
        }
        
        /// El archivo cambió: lo que se sabía de él ya no vale.
        mutating func olvidar(_ ruta: String) { self.suyos[ruta] = nil }
    }
    
    /// Restos de una firma vieja en la raíz de un paquete: un enlace a la lista de recursos, que se usó hace años, y el recibo de la App Store. La firma de
    /// Apple no los sella y la de la tienda no los copia.
    static let restosDeFirma: Set = ["CodeResources", "_MASReceipt"]
    
    /// ¿Es uno de esos restos? La ruta va desde su paquete, o desde la app.
    static func esResto(_ ruta: String) -> Bool { ruta == "CodeResources" || ruta.hasPrefix("_MASReceipt/") }
    static func esResto(deLaApp ruta: String) -> Bool
    {
        guard ruta.hasSuffix("CodeResources") || ruta.contains("_MASReceipt/") else { return false }
        if Self.esResto(ruta) { return true }
        let partes = ruta.split(separator: "/").map(String.init)
        return partes.indices.dropFirst().contains { Self.paquetes.contains(partes[$0 - 1].tipo) && Self.esResto(partes[$0...].joined(separator: "/")) }
    }
    
    enum TratoDeRecurso { case fuera, dentro, opcional }
    
    /// Qué hacen las reglas con un archivo del paquete. `viejas`: las de la primera lista, que iOS ya no mira y las herramientas de Apple siguen escribiendo.
    static func trato(_ ruta: String, viejas: Bool = false) -> TratoDeRecurso
    {
        let termina = { (x: String) in ruta.utf8.suffix(x.utf8.count).elementsEqual(x.utf8) }
        if !viejas, ["Info.plist", "PkgInfo", ".DS_Store"].contains(ruta) || termina("/.DS_Store") { return .fuera }
        // lo que va en la carpeta de un idioma
        var (barra, idioma) = (0, false)
        for (i, c) in ruta.utf8.enumerated() where c == UInt8(ascii: "/")
        {
            if i - barra >= 6, ruta.utf8.dropFirst(i - 6).prefix(6).elementsEqual(".lproj".utf8) { idioma = true; break }
            barra = i + 1
        }
        guard idioma else { return .dentro }
        if termina(".lproj/locversion.plist") { return .fuera }
        // el de base no se puede quitar; los demás sí, y la app sigue valiendo
        return ruta.utf8.starts(with: "Base.lproj/".utf8) ? .dentro : .opcional
    }
    
    /// La lista de recursos de un paquete: los archivos que tiene dentro, como rutas desde él, con su resumen. Ni su programa ni su propio sello van en ella.
    static func listaDeRecursos(_ archivos: [(ruta: String, resumen: Resumido)]) throws -> Data
    {
        // se escribe a mano: con decenas de miles de archivos, el sistema tarda en hacerla más que en resumirlos
        var (viejos, nuevos) = ("", "")
        let dato = { (d: Data) in "<data>\(d.base64EncodedString())</data>" }
        for (x, r) in archivos
        {
            let (vieja, nueva) = (Self.trato(x, viejas: true), Self.trato(x)), clave = "\t\t<key>\(Self.escapado(x))</key>\n\t\t"
            let quizas = { (t: TratoDeRecurso) in t == .opcional ? "<key>optional</key><true/>" : "" }
            if vieja != .fuera { viejos += clave + (vieja == .opcional ? "<dict><key>hash</key>\(dato(r.sha1))\(quizas(vieja))</dict>\n" : dato(r.sha1) + "\n") }
            if nueva != .fuera { nuevos += clave + "<dict><key>hash2</key>\(dato(r.sha256))\(quizas(nueva))</dict>\n" }
        }
        let reglas = try PropertyListSerialization.data(fromPropertyList: ["rules": Constants.defaultCodeResourcesRules, "rules2": Constants.defaultCodeResourcesRules2], format: .xml, options: 0)
        guard let sitio = reglas.range(of: Data("<dict>\n".utf8))?.upperBound else { throw NoSePudo(codigo: "SIGN-001", detalle: "No se pudo escribir la lista de recursos.") }
        return reglas[..<sitio] + Data("\t<key>files</key>\n\t<dict>\n\(viejos)\t</dict>\n\t<key>files2</key>\n\t<dict>\n\(nuevos)\t</dict>\n".utf8) + reglas[sitio...]
    }
    
    private static func escapado(_ x: String) -> String
    {
        guard x.utf8.contains(where: { "&<>".utf8.contains($0) }) else { return x }
        return x.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
    }
    
    /// Lo que una lista de recursos dice de cada archivo.
    struct Sellado: Decodable
    {
        var hash2: Data?
        var optional: Bool?
        /// Un paquete de dentro sellado entero, con la huella de su programa y no archivo por archivo.
        var cdhash: Data?
    }
    private struct Lista: Decodable { var files2: [String: Sellado] }
    
    /// Nada si no se entiende.
    static func sellados(_ lista: Data) -> [String: Sellado]? { Valor.sana(lista) ? (try? PropertyListDecoder().decode(Lista.self, from: lista))?.files2 : nil }
}
