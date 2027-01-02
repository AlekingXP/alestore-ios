//
//  Mensaje.swift
//  AleStore
//

import Foundation
#if canImport(CryptoKit)
import CryptoKit
import Security
#else
import Crypto
import CryptoExtras
#endif

// El mensaje firmado que va dentro de la firma de un programa, y el que envuelve un perfil: quién lo hizo y sobre qué. Se lee aquí, y no con CodeSignKit,
// porque llega en paquetes de cualquiera y su lector aborta la app entera si un largo no cuadra. Aquí, lo que no cuadra no es nada.

extension Firma
{
    /// Un trozo de DER. Entiende también el largo sin decir de BER, que es como escribe Apple los suyos.
    struct Der
    {
        let marca: UInt8
        /// Con su cabecera, y solo lo que guarda.
        let entero: Range<Int>
        let dentro: Range<Int>
        
        static func leer(_ b: [UInt8], _ r: Range<Int>, hondo: Int = 0) -> Der?
        {
            guard hondo < 24, r.count >= 2, r.upperBound <= b.count, b[r.lowerBound] & 0x1f != 0x1f else { return nil }
            let marca = b[r.lowerBound]
            var en = r.lowerBound + 2
            var largo = Int(b[en - 1])
            if largo == 0x80
            {
                guard marca & 0x20 != 0 else { return nil }
                var fin = en
                while fin + 2 <= r.upperBound // sigue hasta dos ceros
                {
                    if b[fin] == 0, b[fin + 1] == 0 { return Der(marca: marca, entero: r.lowerBound ..< fin + 2, dentro: en ..< fin) }
                    guard let x = Self.leer(b, fin ..< r.upperBound, hondo: hondo + 1) else { return nil }
                    fin = x.entero.upperBound
                }
                return nil
            }
            if largo > 0x80
            {
                let cuantos = largo & 0x7f
                guard cuantos <= 4, en + cuantos <= r.upperBound else { return nil }
                largo = b[en ..< en + cuantos].reduce(0) { $0 << 8 | Int($1) }
                en += cuantos
            }
            guard largo <= r.upperBound - en else { return nil }
            return Der(marca: marca, entero: r.lowerBound ..< en + largo, dentro: en ..< en + largo)
        }
        
        /// ¿Cuadran los largos de todo lo que hay dentro, hasta el fondo?
        static func sano(_ b: [UInt8], _ x: Der) -> Bool
        {
            return x.marca & 0x20 == 0 || Self.hijos(b, x.dentro)?.allSatisfy { Self.sano(b, $0) } ?? false
        }
        
        /// Lo que hay dentro, en orden. Nada si algo no cuadra o sobra.
        static func hijos(_ b: [UInt8], _ r: Range<Int>) -> [Der]?
        {
            var (salen, en): ([Der], Int) = ([], r.lowerBound)
            while en < r.upperBound
            {
                guard let x = Self.leer(b, en ..< r.upperBound) else { return nil }
                salen.append(x)
                en = x.entero.upperBound
            }
            return salen
        }
    }
    
    /// De un certificado, lo que hace falta para saber de quién es y comprobar lo que firmó.
    struct Certificado: Sendable
    {
        let der: Data
        let nombre: String
        let equipo: String?
        let vence: Date?
        /// Por qué con él no se firman apps. Nada si sirve.
        let noFirma: String?
        fileprivate let titular: [UInt8]
        fileprivate let emisor: [UInt8]
        fileprivate let serie: [UInt8]
        fileprivate let clave: [UInt8]
        /// Lo que firmó su emisor, y cómo.
        private let cuerpo: Data
        private let sello: Data
        private let algoritmo: [UInt8]
        
        init?(der: Data)
        {
            let b = Array(der)
            guard let x = Der.leer(b, 0 ..< b.count) else { return nil }
            self.init(b, x)
        }
        
        fileprivate init?(_ b: [UInt8], _ x: Der)
        {
            guard x.marca == 0x30, let tres = Der.hijos(b, x.dentro), tres.map(\.marca) == [0x30, 0x30, 3], var campos = Der.hijos(b, tres[0].dentro) else { return nil }
            if campos.first?.marca == 0xa0 { campos.removeFirst() } // la versión
            guard campos.count >= 6, campos.prefix(6).map(\.marca) == [2, 0x30, 0x30, 0x30, 0x30, 0x30], campos.dropFirst(6).allSatisfy({ (0x81...0xa3).contains($0.marca) }),
                  Der.sano(b, x), let fechas = Der.hijos(b, campos[3].dentro), fechas.count == 2,
                  // con qué se firmó va dicho dos veces, dentro y fuera de lo firmado; y el sello ocupa bytes enteros
                  b[tres[1].entero].elementsEqual(b[campos[1].entero]), b[tres[2].dentro].first == 0
            else { return nil }
            self.der = Data(b[x.entero])
            self.serie = Array(b[campos[0].entero])
            self.emisor = Array(b[campos[2].entero])
            self.titular = Array(b[campos[4].entero])
            self.cuerpo = Data(b[tres[0].entero])
            self.sello = Data(b[tres[2].dentro].dropFirst())
            self.algoritmo = Der.hijos(b, tres[1].dentro)?.first.map { Array(b[$0.dentro]) } ?? []
            self.clave = Array(b[campos[5].entero])
            self.vence = Self.fecha(b, fechas[1])
            self.noFirma = Self.porQueNoFirma(b, llave: campos[5], extensiones: campos.last!)
            
            var quien: [[UInt8]: String] = [:]
            for grupo in Der.hijos(b, campos[4].dentro) ?? []
            {
                for uno in Der.hijos(b, grupo.dentro) ?? []
                {
                    guard let par = Der.hijos(b, uno.dentro), par.count == 2 else { continue }
                    quien[Array(b[par[0].dentro])] = String(decoding: b[par[1].dentro], as: UTF8.self)
                }
            }
            self.equipo = quien[[0x55, 4, 11]]
            self.nombre = quien[[0x55, 4, 3]] ?? self.equipo ?? ""
        }
        
        func exigirQueFirme() throws
        {
            if let porque = self.noFirma { throw NoSePudo(codigo: "CERT-006", detalle: "Es «\(self.nombre)»: \(porque).") }
        }
        
        /// El que dice para qué sirve y no nombra firmar código es de un servidor. Y las apps de iPhone solo se firman con llaves RSA.
        private static func porQueNoFirma(_ b: [UInt8], llave: Der, extensiones: Der) -> String?
        {
            let hijos = { (x: Der?) -> [Der] in x.flatMap { Der.hijos(b, $0.dentro) } ?? [] }
            let numero = { (x: Der?) -> [UInt8] in x.map { Array(b[$0.dentro]) } ?? [] }
            guard numero(hijos(hijos(llave).first).first) == [0x2a, 0x86, 0x48, 0x86, 0xf7, 0x0d, 1, 1, 1] else { return "su llave no es RSA, que es la que usa Apple para firmar apps" }
            let todas = extensiones.marca == 0xa3 ? hijos(hijos(extensiones).first) : []
            guard let usos = todas.map(hijos).first(where: { numero($0.first) == [0x55, 0x1d, 0x25] })?.last.flatMap({ Der.leer(b, $0.dentro) }) else { return nil }
            let firmar: [[UInt8]] = [[0x2b, 6, 1, 5, 5, 7, 3, 3], [0x55, 0x1d, 0x25, 0]] // firmar código, o cualquier cosa
            return hijos(usos).contains { firmar.contains(numero($0)) } ? nil : "es de los que usa un servidor, por ejemplo para mandar avisos"
        }
        
        private static func fecha(_ b: [UInt8], _ x: Der) -> Date?
        {
            let cifras = b[x.dentro].filter { (48...57).contains($0) }.map { Int($0) - 48 }
            let corto = x.marca == 0x17, n = corto ? 2 : 4
            guard cifras.count >= n + 10 else { return nil }
            let par = { (i: Int) in cifras[i] * 10 + cifras[i + 1] }
            var c = DateComponents()
            c.timeZone = TimeZone(secondsFromGMT: 0)
            c.year = corto ? par(0) + (par(0) < 50 ? 2000 : 1900) : par(0) * 100 + par(2)
            (c.month, c.day, c.hour, c.minute, c.second) = (par(n), par(n + 2), par(n + 4), par(n + 6), par(n + 8))
            return Calendar(identifier: .gregorian).date(from: c)
        }
        
        /// ¿Lo firmó la llave de este otro? De los que no van con RSA, que Apple usa para otras cosas, no se dice nada.
        fileprivate func loEmitio(_ x: Certificado) -> Bool
        {
            let rsa: [UInt8] = [0x2a, 0x86, 0x48, 0x86, 0xf7, 0x0d, 1, 1]
            // el certificado raíz de Apple es de 2006 y va con SHA-1
            return ![rsa + [5], rsa + [11]].contains(self.algoritmo) || x.hizo(self.sello, de: self.cuerpo, conSHA1: self.algoritmo.last == 5)
        }
        
        /// ¿Hizo la llave de este certificado esta firma? Solo RSA, que es lo que Apple da para apps de iPhone.
        fileprivate func hizo(_ sello: Data, de mensaje: Data, conSHA1: Bool = false) -> Bool
        {
            // la llave, sin su envoltorio
            guard let r = Der.leer(self.clave, 0 ..< self.clave.count), let partes = Der.hijos(self.clave, r.dentro), partes.count == 2, partes[1].marca == 3, partes[1].dentro.count > 1 else { return false }
            #if canImport(CryptoKit)
            guard let llave = SecKeyCreateWithData(Data(self.clave[partes[1].dentro].dropFirst()) as CFData, [kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeyClass: kSecAttrKeyClassPublic] as CFDictionary, nil)
            else { return false }
            return SecKeyVerifySignature(llave, conSHA1 ? .rsaSignatureMessagePKCS1v15SHA1 : .rsaSignatureMessagePKCS1v15SHA256, mensaje as CFData, sello as CFData, nil)
            #else
            // con una llave que no entiende, swift-crypto suelta dos veces la misma memoria y tumba el programa: se le dan ya sus dos números
            guard let suya = Der.leer(self.clave, partes[1].dentro.dropFirst()), let numeros = Der.hijos(self.clave, suya.dentro), numeros.map(\.marca) == [2, 2],
                  let llave = try? _RSA.Signing.PublicKey(n: Data(self.clave[numeros[0].dentro]), e: Data(self.clave[numeros[1].dentro])), llave.keySizeInBits >= 2048
            else { return false }
            let suyo = _RSA.Signing.RSASignature(rawRepresentation: sello)
            return conSHA1 ? llave.isValidSignature(suyo, for: Insecure.SHA1.hash(data: mensaje), padding: .insecurePKCS1v1_5) : llave.isValidSignature(suyo, for: SHA256.hash(data: mensaje), padding: .insecurePKCS1v1_5)
            #endif
        }
    }
    
    struct Mensaje
    {
        /// Quien firmó, no cualquiera que venga adjunto.
        let firmante: Certificado?
        /// Lo firmado, si va dentro del propio mensaje. En un perfil va; la firma de un programa habla de lo que tiene fuera.
        let contenido: Data?
        private let adjuntos: [Certificado]
        private let atributos: [UInt8]
        private let resumen: [UInt8]?
        private let huellas: [Data]?
        /// Con qué se resumió lo firmado: SHA-256, o SHA-1 en los perfiles de Apple.
        private let conSHA256: Bool
        private let conSHA1: Bool
        private let sello: Data
        
        init?(_ datos: Data)
        {
            let b = Array(datos)
            let (pkcs7, rsa): ([UInt8], [UInt8]) = ([0x2a, 0x86, 0x48, 0x86, 0xf7, 0x0d, 1, 7], [0x2a, 0x86, 0x48, 0x86, 0xf7, 0x0d, 1, 1])
            // qué es cada cosa va dicho con un número; el de un algoritmo es el primero de los suyos
            let numero = { (x: Der?) -> [UInt8] in x?.marca == 6 ? Array(b[x!.dentro]) : [] }
            let algoritmo = { (x: Der?) -> [UInt8] in x?.marca == 0x30 ? numero(Der.hijos(b, x!.dentro)?.first) : [] }
            guard let raiz = Der.leer(b, 0 ..< b.count), raiz.marca == 0x30, let caja = Der.hijos(b, raiz.dentro), caja.count == 2, numero(caja[0]) == pkcs7 + [2], caja[1].marca == 0xa0,
                  let mensaje = Der.leer(b, caja[1].dentro), mensaje.marca == 0x30, let partes = Der.hijos(b, mensaje.dentro), partes.count >= 4,
                  partes[0].marca == 2, Array(b[partes[0].dentro]) == [1], partes[1].marca == 0x31, algoritmo(partes[2]) == pkcs7 + [1], let firmas = partes.last, firmas.marca == 0x31,
                  let suya = Der.hijos(b, firmas.dentro)?.first, suya.marca == 0x30, let f = Der.hijos(b, suya.dentro), f.count >= 6,
                  f[0].marca == 2, Array(b[f[0].dentro]) == [1], f[1].marca == 0x30, f[3].marca == 0xa0, [rsa + [1], rsa + [11]].contains(algoritmo(f[4])), Der.hijos(b, f[4].dentro)?.last?.marca == 5, f[5].marca == 4
            else { return nil }
            
            // con uno que no se pueda leer basta: iOS los usa todos para llegar hasta Apple
            var certificados: [Certificado] = []
            for x in partes where x.marca == 0xa0
            {
                guard let todos = Der.hijos(b, x.dentro) else { return nil }
                for y in todos
                {
                    guard let c = Certificado(b, y) else { return nil }
                    certificados.append(c)
                }
            }
            let quien = (Der.hijos(b, f[1].dentro) ?? []).map { Array(b[$0.entero]) }
            self.firmante = certificados.first { quien == [$0.emisor, $0.serie] }
            self.adjuntos = certificados
            // lo dice dos veces: en la lista del mensaje y en la firma
            let usa = { (x: [UInt8]) in [Der.hijos(b, partes[1].dentro)?.first, f[2]].allSatisfy { algoritmo($0) == x } }
            self.conSHA256 = usa([0x60, 0x86, 0x48, 1, 0x65, 3, 4, 2, 1])
            self.conSHA1 = usa([0x2b, 0x0e, 3, 2, 0x1a])
            let dentro = Der.hijos(b, partes[2].dentro)?.dropFirst().first.flatMap { $0.marca == 0xa0 ? Der.hijos(b, $0.dentro)?.first : nil }
            // de una vez, o en trozos seguidos
            self.contenido = dentro.flatMap { x in x.marca == 4 ? Data(b[x.dentro]) : x.marca == 0x24 ? Der.hijos(b, x.dentro)?.reduce(into: Data()) { $0 += b[$1.dentro] } : nil }
            self.sello = Data(b[f[5].dentro])
            // se firman como conjunto (0x31), aunque dentro del mensaje vayan con otra marca
            self.atributos = Self.conjunto(Array(b[f[3].dentro]))
            
            var (resumen, huellas): ([UInt8]?, [Data]?) = (nil, nil)
            for a in Der.hijos(b, f[3].dentro) ?? []
            {
                guard let par = Der.hijos(b, a.dentro), par.count == 2, let valor = Der.hijos(b, par[1].dentro)?.first else { continue }
                switch Array(b[par[0].dentro])
                {
                case [0x2a, 0x86, 0x48, 0x86, 0xf7, 0x0d, 1, 9, 4]: resumen = Array(b[valor.dentro])
                // la lista de Apple con la huella de cada directorio de código
                case [0x2a, 0x86, 0x48, 0x86, 0xf7, 0x63, 0x64, 9, 1]:
                    guard case .lista(let x)? = Valor.diccionario(plist: Data(b[valor.dentro]))?["cdhashes"] else { huellas = []; continue }
                    huellas = x.compactMap { if case .datos(let y) = $0 { return y } else { return nil } }
                default: continue
                }
            }
            (self.resumen, self.huellas) = (resumen, huellas)
        }
        
        private static func conjunto(_ x: [UInt8]) -> [UInt8]
        {
            if x.count < 0x80 { return [0x31, UInt8(x.count)] + x }
            let largo = withUnsafeBytes(of: UInt32(x.count).bigEndian) { Array($0.drop { $0 == 0 }) }
            return [0x31, 0x80 | UInt8(largo.count)] + largo + x
        }
        
        /// Por qué este mensaje no respalda estos directorios de código. Nada si los respalda. `huellas`: la de cada uno.
        func porQueNo(principal: Data, huellas todas: [Data]) -> String?
        {
            guard self.conSHA256 else { return "el mensaje firmado no usa SHA-256" }
            guard let quien = self.firmante else { return "no viene el certificado de quien firmó" }
            guard self.resumen == Array(SHA256.hash(data: principal)) else { return "el mensaje firmado es de otro directorio de código" }
            if let suyas = self.huellas, !Set(todas).isSubset(of: suyas) { return "el mensaje firmado no nombra este directorio de código" }
            // con los adjuntos llega iOS hasta Apple: cada uno tiene que venir con su emisor. El de quien firma la app puede venir solo
            if self.adjuntos.contains(where: { x in x.der != quien.der && !self.adjuntos.contains { $0.titular == x.emisor } }) { return "falta el emisor de un certificado adjunto" }
            return self.porQueNoLoFirmo(quien)
        }
        
        /// Por qué lo que lleva dentro no es lo que se firmó. Nada si lo es.
        func porQueNoLoDeDentro() -> String?
        {
            guard self.conSHA256 || self.conSHA1 else { return "usa un resumen que no se conoce" }
            guard let contenido = self.contenido else { return "no trae dentro lo que se firmó" }
            guard let quien = self.firmante else { return "no viene el certificado de quien firmó" }
            guard self.resumen == (self.conSHA256 ? Array(SHA256.hash(data: contenido)) : Array(Insecure.SHA1.hash(data: contenido))) else { return "lo que dice cambió después de firmarse" }
            return self.porQueNoLoFirmo(quien)
        }
        
        private func porQueNoLoFirmo(_ quien: Certificado) -> String?
        {
            // un adjunto tiene que ser el que firmó su emisor. Que falte el emisor no lo hace falso: en los perfiles viejos de Apple va otra raíz
            let malo = self.adjuntos.contains { x in self.adjuntos.first { $0.titular == x.emisor }.map { !x.loEmitio($0) } ?? false }
            if malo { return "un certificado adjunto no es el que era" }
            return quien.hizo(self.sello, de: Data(self.atributos), conSHA1: self.conSHA1) ? nil : "la firma no la hizo la llave de su certificado"
        }
}
}
