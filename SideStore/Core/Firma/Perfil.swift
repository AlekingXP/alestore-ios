//
//  Perfil.swift
//  AleStore
//

import Foundation

extension Firma
{
    /// Hasta cuándo abre una app: hasta que venza lo primero, uno de sus perfiles o el certificado con que se firmó.
    static func vence(_ perfiles: [Date?], certificado: Date?) -> Date? { (perfiles + [certificado]).compactMap { $0 }.min() }
    
    /// Lo que un perfil de Apple autoriza: a quién, para qué identificador, con qué permisos y hasta cuándo.
    struct Perfil: Sendable
    {
        let nombre: String
        let equipo: String
        let permisos: [String: Valor]
        let certificados: [Data]
        let dispositivos: [String]
        let expira: Date?
        let gratuito: Bool
        let deEmpresa: Bool
        let bytes: Data
        /// La lista tal como iba en el archivo.
        let contenido: Data
        
        init?(_ bytes: Data)
        {
            // el perfil es un mensaje firmado que lleva la lista tal cual dentro
            guard let desde = bytes.range(of: Data("<?xml".utf8)), let hasta = bytes.range(of: Data("</plist>".utf8), in: desde.lowerBound ..< bytes.endIndex),
                  case let lista = Data(bytes[desde.lowerBound ..< hasta.upperBound]), let d = Valor.diccionario(plist: lista),
                  case .grupo(let permisos)? = d["Entitlements"], let equipo = d["TeamIdentifier"]?.textos?.first
            else { return nil }
            
            self.bytes = bytes
            self.contenido = lista
            self.permisos = permisos
            self.equipo = equipo
            self.nombre = d["Name"]?.comoTexto ?? ""
            self.dispositivos = d["ProvisionedDevices"]?.textos ?? []
            self.gratuito = d["LocalProvision"] == .booleano(true)
            self.deEmpresa = d["ProvisionsAllDevices"] == .booleano(true)
            if case .fecha(let x)? = d["ExpirationDate"] { self.expira = x } else { self.expira = nil }
            if case .lista(let x)? = d["DeveloperCertificates"]
            {
                self.certificados = x.compactMap { if case .datos(let y) = $0 { return y } else { return nil } }
            }
            else { self.certificados = [] }
        }
        
        var idApp: String { self.permisos["application-identifier"]?.comoTexto ?? "" }
        
        var tipo: String
        {
            if self.deEmpresa { return "empresa" }
            if self.dispositivos.isEmpty { return "app-store" }
            if self.gratuito { return "gratuito" }
            return self.permisos["get-task-allow"] == .booleano(true) ? "desarrollo" : "adhoc"
        }
        
        func vencido(en momento: Date = Date()) -> Bool { self.expira.map { $0 < momento } ?? true }
        
        /// ¿Sirve en este iPhone? En la cuenta puede estar con otras mayúsculas.
        func incluye(iPhone: String) -> Bool { self.dispositivos.contains { $0.caseInsensitiveCompare(iPhone) == .orderedSame } }
        
        /// Por qué no es el que se firmó: su mensaje no cuadra, o lo firmado no es la lista que se leyó. Nada si lo es. Que lo firmara Apple solo lo mira el
        /// iPhone.
        var alterado: String?
        {
            guard let mensaje = Mensaje(self.bytes) else { return "su mensaje firmado no se puede leer" }
            // la lista acaba en un salto de línea que no se guarda aparte
            if let suyo = mensaje.contenido, suyo.prefix(self.contenido.count) != self.contenido || suyo.count > self.contenido.count + 2 { return "lo que dice no es lo que se firmó" }
            return mensaje.porQueNoLoDeDentro()
        }
}
}
