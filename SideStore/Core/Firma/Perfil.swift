//
//  Perfil.swift
//  AleStore
//

import Foundation

extension Firma
{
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
        
        init?(_ bytes: Data)
        {
            // el perfil es un mensaje firmado que lleva la lista tal cual dentro
            guard let desde = bytes.range(of: Data("<?xml".utf8)), let hasta = bytes.range(of: Data("</plist>".utf8), in: desde.lowerBound ..< bytes.endIndex),
                  let d = Valor.diccionario(plist: Data(bytes[desde.lowerBound ..< hasta.upperBound])),
                  case .grupo(let permisos)? = d["Entitlements"], let equipo = d["TeamIdentifier"]?.textos?.first
            else { return nil }
            
            self.bytes = bytes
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
    }
}
