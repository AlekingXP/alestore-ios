//
//  DestinoDeEnlace.swift
//  AleStore
//

import Foundation

/// A quién se le entrega algo por un enlace: solo a otra app de este iPhone, por su esquema. Nunca a una dirección de internet, ni a algo que la abra.
enum DestinoDeEnlace
{
    /// Llevan lo que reciben fuera del iPhone: una página, un correo, un mensaje, una llamada, un atajo. Los navegadores tienen además esquemas propios que
    /// abren cualquier página, y las tiendas como esta bajan lo que diga su enlace.
    private static let fuera: Set = ["file", "ftp", "ftps", "data", "blob", "javascript", "about", "mailto", "message", "sms", "imessage", "tel", "telprompt", "facetime", "facetime-audio", "webcal", "maps",
                                     "shortcuts", "workflow", "itms", "itms-apps", "itms-services", "firefox", "firefox-focus", "brave", "ddgquicklink", "ws", "wss", "x-web-search", "duckduckgo", "vivaldi",
                                     "ymail", "airmail", "readdle-spark", "protonmail", "tg", "telegram", "sgnl", "signal", "line", "viber", "skype", "discord", "slack", "instagram"]
    private static let deFamilia = ["alestore", "sidestore", "altstore", "googlechrome", "googlegmail", "ms-outlook", "whatsapp", "fb-messenger", "opera", "microsoft-edge"]
    
    /// El esquema de una app, en minúsculas, si se le puede entregar algo.
    static func esquema(_ x: String) -> String?
    {
        let e = x.lowercased()
        guard (2 ... 41).contains(e.utf8.count), let primera = e.utf8.first, (97 ... 122).contains(primera),
              e.utf8.allSatisfy({ (97 ... 122).contains($0) || (48 ... 57).contains($0) || $0 == 43 || $0 == 45 || $0 == 46 }) else { return nil }
        // cualquiera que lo nombre abre páginas: x-safari-https, microsoft-edge-http…
        return e.contains("http") || Self.fuera.contains(e) || Self.deFamilia.contains(where: e.hasPrefix) ? nil : e
    }
    
    /// La dirección que resulta de rellenar una plantilla, y el esquema de quien la va a recibir. Cada valor entra codificado: no puede añadir nada.
    static func rellenar(_ plantilla: String, con valores: [String: String]) -> (quien: String, direccion: URL)?
    {
        guard let corte = plantilla.range(of: "://"), let quien = Self.esquema(String(plantilla[..<corte.lowerBound])),
              case let resto = String(plantilla[corte.upperBound...]), Self.soloNombraLosDatos(resto), !Self.llevaAInternet(resto) else { return nil }
        var texto = plantilla
        for (hueco, valor) in valores { texto = texto.replacingOccurrences(of: hueco, with: Self.codificar(valor)) }
        // de fuera llega ya descodificada: lo que no cabe en una dirección se vuelve a codificar
        return (URL(string: texto) ?? texto.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed.union(CharacterSet(charactersIn: "%#"))).flatMap(URL.init(string:))).map { (quien, $0) }
    }
    
    /// De la plantilla solo vale cómo se llama cada dato. Un campo ya escrito, como un destinatario o un teléfono, haría de ella un mensaje listo para quien
    /// puso el enlace, sea cual sea la app que lo manda.
    private static func soloNombraLosDatos(_ resto: String) -> Bool
    {
        let partes = resto.split(separator: "?", omittingEmptySubsequences: false)
        guard partes.count == 2, !partes[0].contains("$("), !resto.contains("#") else { return false }
        return partes[1].split(separator: "&", omittingEmptySubsequences: false).allSatisfy { campo in
            let x = campo.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            return x.count == 2 && !x[0].isEmpty && !x[0].contains("$") && x[1].hasPrefix("$(") && x[1].hasSuffix(")") && x[1].dropFirst(2).dropLast().utf8.allSatisfy { (65 ... 90).contains($0) || (48 ... 57).contains($0) || $0 == 95 }
        }
    }
    
    static func codificar(_ x: String) -> String
    {
        return x.addingPercentEncoding(withAllowedCharacters: CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")) ?? ""
    }
    
    /// Una app que abre direcciones serviría de puente. Se mira también lo que venga codificado varias veces.
    private static func llevaAInternet(_ x: String) -> Bool
    {
        var texto = x
        for _ in 0 ..< 4
        {
            if texto.contains("://") || texto.lowercased().contains("http") { return true }
            guard let otro = texto.removingPercentEncoding, otro != texto else { return false }
            texto = otro
        }
        return true
    }
}
