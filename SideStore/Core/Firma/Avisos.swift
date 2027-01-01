//
//  Avisos.swift
//  AleStore
//

import Foundation

// Lo que dice el aviso que salta cuando algo falla. Aquí no hay pantalla: lo pinta ToastView.

extension Firma
{
    /// Qué pasó, qué hacer y de quién es. El texto técnico no va: se queda en Ajustes › Errores.
    struct AvisoDeError: Equatable, Sendable
    {
        let que: String
        /// Vacío si `que` ya lo dice.
        let queHacer: String
        /// Con las palabras del contrato. Vacío si el error no lleva un código suyo.
        let quien: String
        
        /// `texto`: lo que dice el error, con su código al final si alguien lo explicó por el camino, o el mensaje crudo del iPhone.
        init(_ texto: String, sugerencia: String? = nil)
        {
            var (que, hacer, codigo) = (texto, sugerencia ?? "", Self.codigo(en: texto))
            if codigo == nil, let x = Contrato.deMensaje(texto)
            {
                (que, codigo) = ("\(x.significa) (\(x.codigo))", x.codigo)
                hacer = Contrato.errores[x.codigo]?.recomendacion ?? ""
            }
            if hacer.isEmpty { hacer = codigo.flatMap { Contrato.errores[$0]?.recomendacion } ?? "" }
            self.que = que
            self.queHacer = hacer.isEmpty || que.contains(hacer) ? "" : hacer
            
            // si el iPhone no dio la razón, no se culpa a nadie
            let sinRazon = codigo == "VERIFY-001" && Contrato.mensajesDeIOS.contains { $0.codigo == codigo && que.contains($0.significa) }
            self.quien = sinRazon ? "No se sabe: el iPhone no dice por qué" : codigo.flatMap { Contrato.errores[$0] }.map { Firma.palabra($0.quien, de: Contrato.quienes).nombre } ?? ""
        }
        
        /// Cada cosa en su renglón.
        var texto: String { [self.que, self.queHacer, self.quien.isEmpty ? "" : "De quién es: \(self.quien)."].filter { !$0.isEmpty }.joined(separator: "\n") }
        
        /// El último código del contrato que nombra un texto, como «… (PROFILE-006)».
        static func codigo(en texto: String) -> String?
        {
            return texto.split(separator: "(").compactMap { x in
                let dentro = x.prefix { $0 != ")" }
                return dentro.count < x.count && Contrato.errores[String(dentro)] != nil ? String(dentro) : nil
            }.last
        }
    }
    
    /// ¿Es un corte de la conexión con el iPhone, y no una respuesta suya? Son las palabras del sistema para un túnel que se cayó.
    static func esDeConexion(_ mensaje: String) -> Bool
    {
        let t = mensaje.lowercased()
        return ["broken pipe", "brokenpipe", "connection reset", "connectionreset", "connection refused", "connectionrefused", "early eof", "unexpectedeof", "no route to host", "network is unreachable", "network is down", "socket is not connected"]
            .contains(where: t.contains)
    }
    
    /// Con qué clave lleva un error el identificador firmado de la app cuyo informe lo cuenta entero: el aviso abre ese informe.
    static let claveDeInforme = "ALEInformeDeFirma"
    
    /// El mismo error, sabiendo qué informe lo cuenta. Una cancelación se queda como está: quien la recibe la reconoce por su tipo.
    static func con(informe id: String, _ error: Error) -> Error
    {
        if error is CancellationError { return error }
        let suyo = error as NSError
        var mas: [String: Any] = [NSLocalizedDescriptionKey: suyo.localizedDescription, Self.claveDeInforme: id]
        if let x = (error as? LocalizedError)?.recoverySuggestion ?? suyo.localizedRecoverySuggestion { mas[NSLocalizedRecoverySuggestionErrorKey] = x }
        return NSError(domain: suyo.domain, code: suyo.code, userInfo: suyo.userInfo.merging(mas) { $1 })
    }
}
