//
//  Informe.swift
//  AleStore
//

import Foundation

extension Firma
{
    /// Lo que pasó al firmar una app: qué pidió, qué dio Apple, qué quedó y qué dijo el iPhone. Se guarda uno por app, el último.
    struct Informe: Codable, Sendable, Identifiable
    {
        struct App: Codable, Sendable
        {
            var nombre: String
            var version: String
            var identificador: String
            var identificadorFirmado: String
            /// Traía permisos dentro cuando llegó. Sin ellos no declara nada y solo hay indicios.
            var firmada: Bool
        }
        struct Rechazo: Codable, Sendable
        {
            var mensaje: String
            var codigo: String?
            var significa: String?
        }
        
        var contrato = Contrato.version
        var motor = "aparato"
        /// `alestore`, o `anterior` si firmó el motor heredado de SideStore.
        var firmoCon = "alestore"
        var version: String
        var cuando: Date
        /// `instalar`, `firmar` o `renovar`.
        var operacion: String
        /// `gratuita`, `de_pago` o vacío si no se sabe.
        var cuenta: String
        var equipo: String
        var app: App
        var capacidades: [Fila] = []
        var partes: [Parte] = []
        var comparacion: Comparacion?
        var archivos: Archivos?
        var hallazgos: [Hallazgo] = []
        /// Grupos que el código de cada parte nombra y nadie declara. La app misma es "".
        var gruposEscritos: [String: [String]] = [:]
        /// La revisión de lo firmado pasó entera. Nada si no se revisó.
        var bien: Bool?
        /// Nada mientras no se sepa: al instalarse a sí misma, AleStore se cierra antes de enterarse.
        var instalada: Bool?
        var rechazo: Rechazo?
        
        var id: String { self.app.identificadorFirmado }
        
        /// `sinVerificar`: se firmó entera, pero la app no dice qué necesita. Es lo corriente en un paquete sin firma.
        enum Estado: String, Sendable { case bien, sinVerificar, avisos, falla }
        
        var estado: Estado
        {
            if self.bien == false || self.rechazo != nil || self.hallazgos.contains(where: { $0.gravedad == "grave" }) { return .falla }
            let avisos = self.hallazgos.filter { $0.gravedad == "aviso" }
            if avisos.isEmpty { return .bien }
            return avisos.allSatisfy { $0.codigo == "ENT-001" } ? .sinVerificar : .avisos
        }
        
        mutating func anotar(rechazo mensaje: String)
        {
            let x = Contrato.deMensaje(mensaje)
            self.instalada = false
            self.rechazo = Rechazo(mensaje: String(mensaje.prefix(600)), codigo: x?.codigo, significa: x?.significa)
            if let x { self.hallazgos.append(Hallazgo(x.codigo, detalle: x.significa)) }
        }
        
        static let codificador: JSONEncoder = {
            let x = JSONEncoder()
            x.keyEncodingStrategy = .convertToSnakeCase
            x.dateEncodingStrategy = .iso8601
            x.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            return x
        }()
        static let lector: JSONDecoder = {
            let x = JSONDecoder()
            x.keyDecodingStrategy = .convertFromSnakeCase
            x.dateDecodingStrategy = .iso8601
            return x
        }()
        
        /// El informe para enseñárselo a alguien: sin el equipo de la cuenta, sin el nombre del titular y sin rutas del teléfono.
        func saneado() throws -> Data
        {
            var x = self
            x.equipo = ""
            var texto = String(decoding: try Self.codificador.encode(x), as: UTF8.self)
            let titulares = Set(self.partes.compactMap(\.certificado?.nombre) + (self.comparacion?.partes ?? []).flatMap { [$0.antes?.certificado, $0.despues?.certificado] }.compactMap { $0 })
            for t in titulares.sorted(by: { $0.count > $1.count }) where t.count > 3 { texto = texto.replacingOccurrences(of: t, with: "<titular>") }
            var equipos = Set([self.equipo])
            for p in self.partes { equipos.formUnion([p.firma?.equipo, p.perfil?.equipo].compactMap { $0 }) }
            for p in self.comparacion?.partes ?? [] { equipos.formUnion([p.antes?.equipo, p.despues?.equipo].compactMap { $0 }) }
            for t in equipos where t.count > 5 { texto = texto.replacingOccurrences(of: t, with: "<equipo>") }
            return Data(texto.utf8)
        }
    }
    
    /// Donde se guardan los informes: uno por app, por su identificador firmado.
    struct Archivador: Sendable
    {
        let carpeta: URL
        
        private func sitio(_ id: String) -> URL
        {
            let limpio = id.map { $0.isLetter || $0.isNumber || $0 == "." || $0 == "-" ? $0 : "_" }
            return self.carpeta.appendingPathComponent(String(limpio) + ".json")
        }
        
        func guardar(_ x: Informe) throws
        {
            try FileManager.default.createDirectory(at: self.carpeta, withIntermediateDirectories: true)
            try Informe.codificador.encode(x).write(to: self.sitio(x.id), options: .atomic)
        }
        
        func uno(_ id: String) -> Informe?
        {
            return (try? Data(contentsOf: self.sitio(id))).flatMap { try? Informe.lector.decode(Informe.self, from: $0) }
        }
        
        func todos() -> [Informe]
        {
            let archivos = (try? FileManager.default.contentsOfDirectory(at: self.carpeta, includingPropertiesForKeys: nil)) ?? []
            return archivos.filter { $0.pathExtension == "json" }.compactMap { (try? Data(contentsOf: $0)).flatMap { try? Informe.lector.decode(Informe.self, from: $0) } }.sorted { $0.cuando > $1.cuando }
        }
        
        func hay(_ id: String) -> Bool { FileManager.default.fileExists(atPath: self.sitio(id).path) }
        func borrar(_ id: String) { try? FileManager.default.removeItem(at: self.sitio(id)) }
    }
    
    /// Lo que se va sabiendo mientras se prepara una app. Sus extensiones se preparan a la vez, por eso el candado.
    final class Registro: @unchecked Sendable
    {
        private let candado = NSLock()
        private var suyos: [Hallazgo] = []
        private var porque: [String: Falta] = [:]
        private var fuera: [String] = []
        private var conQueNombre: [String: String] = [:]
        
        init() {}
        
        var hallazgos: [Hallazgo] { self.candado.withLock { self.suyos } }
        var faltas: [String: Falta] { self.candado.withLock { self.porque } }
        /// Las carpetas de las extensiones que se quitaron.
        var quitadas: [String] { self.candado.withLock { self.fuera } }
        /// Con qué nombre se registró en la cuenta cada grupo que pide la app.
        var nombres: [String: String] { self.candado.withLock { self.conQueNombre } }
        
        func anotar(_ x: Hallazgo) { self.candado.withLock { if !self.suyos.contains(x) { self.suyos.append(x) } } }
        func falta(_ clave: String, _ x: Falta) { self.candado.withLock { self.porque[clave] = x } }
        /// Anota con qué nombre queda un grupo y devuelve el que vale: el del primero que lo pidió. La app y sus extensiones tienen que quedar con el
        /// mismo, o dejan de compartir.
        func nombrar(_ grupo: String, _ registrado: String) -> String
        {
            return self.candado.withLock {
                if let ya = self.conQueNombre[grupo] { return ya }
                self.conQueNombre[grupo] = registrado
                return registrado
            }
        }
        func quitada(_ ruta: String, _ x: Hallazgo)
        {
            self.anotar(x)
            self.candado.withLock { self.fuera.append(ruta) }
        }
    }
}
