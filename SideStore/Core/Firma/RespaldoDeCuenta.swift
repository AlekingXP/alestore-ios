//
//  RespaldoDeCuenta.swift
//  AleStore
//

import Foundation
#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif

/// El archivo con que la persona se lleva su cuenta a otro iPhone. Dentro van su correo, su llave de firma y, si quiere, su clave de Apple, y lo normal es
/// que acabe en una nube: lo único que lo protege es la clave que le pone.
enum RespaldoDeCuenta
{
    /// Los de antes de la 0.1.8 empiezan sin más por la sal, y siempre con las mismas vueltas. Los de ahora dicen qué son y cuántas llevan.
    private static let marca = Data("ALESTORE".utf8) + [2]
    private static let vueltasDeAntes = 10_000
    static let largoDeClave = 8
    
    /// Por qué no vale la clave que alguien elige para el archivo.
    enum Pega: Equatable
    {
        case corta, distinta, laDeApple
        
        var explicada: String
        {
            switch self
            {
            case .corta: return NSLocalizedString("The password needs at least 8 characters.", comment: "")
            case .distinta: return NSLocalizedString("The two passwords are not the same.", comment: "")
            case .laDeApple: return NSLocalizedString("Do not use your Apple account password: whoever gets the file could try it.", comment: "")
            }
        }
    }
    
    static func pega(clave: String, otraVez: String, laDeApple: String?) -> Pega?
    {
        if clave.count < Self.largoDeClave { return .corta }
        if let laDeApple, clave == laDeApple { return .laDeApple }
        return clave == otraVez ? nil : .distinta
    }
    
    static func cerrar(_ datos: Data, clave: String, vueltas: Int = Firma.vueltasDeClave) throws -> Data
    {
        guard !clave.isEmpty else { throw Firma.P12.Falla.sinClave }
        let sal = Firma.alAzar(16), n = UInt32(vueltas)
        let cabecera = Self.marca + [24, 16, 8, 0].map { UInt8(truncatingIfNeeded: n >> $0) } + sal
        // la cabecera va sellada también: bajarle las vueltas a un archivo robado lo estropea
        let caja = try AES.GCM.seal(datos, using: SymmetricKey(data: Firma.derivar(clave: Data(clave.utf8), sal: sal, vueltas: vueltas)), authenticating: cabecera)
        return cabecera + caja.combined!
    }
    
    static func abrir(_ archivo: Data, clave: String) throws -> Data
    {
        let b = Data(archivo), deAhora = b.starts(with: Self.marca), donde = deAhora ? Self.marca.count + 4 : 0
        guard b.count > donde + 16 + 28 else { throw Firma.P12.Falla.noLoEntiende }
        guard !clave.isEmpty else { throw Firma.P12.Falla.claveMala }
        let vueltas = deAhora ? b[Self.marca.count ..< donde].reduce(0) { $0 << 8 | Int($1) } : Self.vueltasDeAntes
        let llave = SymmetricKey(data: try Firma.derivar(clave: Data(clave.utf8), sal: Data(b[donde ..< donde + 16]), vueltas: vueltas))
        do { return try AES.GCM.open(AES.GCM.SealedBox(combined: Data(b[(donde + 16)...])), using: llave, authenticating: deAhora ? Data(b[..<(donde + 16)]) : Data()) }
        catch { throw Firma.P12.Falla.claveMala }
    }
}
