//
//  P12.swift
//  AleStore
//

import CodeSignKit
import Foundation
#if canImport(CommonCrypto)
import CommonCrypto
import CryptoKit
#else
import Crypto
import CryptoExtras
#endif

extension Firma
{
    /// Lo que cuesta probar una clave contra un archivo robado. Es lo que recomienda OWASP para PBKDF2 con SHA-256.
    static let vueltasDeClave = 600_000
    
    /// Saca una llave de una clave escrita por una persona, a propósito despacio.
    static func derivar(clave: Data, sal: Data, vueltas: Int, bytes: Int = 32) throws -> Data
    {
        // con cero vueltas no hay nada que derivar, y con miles de millones un archivo tramposo deja la app colgada
        guard !clave.isEmpty, !sal.isEmpty, (1 ... 10_000_000).contains(vueltas) else { throw P12.Falla.noLoEntiende }
        #if canImport(CommonCrypto)
        var sale = Data(count: bytes)
        let estado = sale.withUnsafeMutableBytes { s in
            sal.withUnsafeBytes { q in
                clave.withUnsafeBytes { c in
                    CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), c.bindMemory(to: CChar.self).baseAddress, clave.count, q.bindMemory(to: UInt8.self).baseAddress, sal.count,
                                         CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), UInt32(vueltas), s.bindMemory(to: UInt8.self).baseAddress, bytes)
                }
            }
        }
        guard Int(estado) == Int(kCCSuccess) else { throw P12.Falla.noLoEntiende }
        return sale
        #else
        return try KDF.Insecure.PBKDF2.deriveKey(from: clave, salt: sal, using: .sha256, outputByteCount: bytes, unsafeUncheckedRounds: vueltas).withUnsafeBytes { Data($0) }
        #endif
    }
    
    static func alAzar(_ cuantos: Int) -> Data { Data((0 ..< cuantos).map { _ in UInt8.random(in: .min ... .max) }) }
    
    /// Una clave para usarla una vez. Solo letras y números: viaja dentro de un enlace.
    static func claveDeUnUso() -> String
    {
        let letras = Array("ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz23456789")
        return String((0 ..< 32).map { _ in letras.randomElement()! })
    }
    
    /// Un certificado con su llave privada, cifrado de verdad con una clave. CodeSignKit recibe la clave y no la usa: su .p12 lo abre cualquiera, con la que
    /// sea. Es el mismo formato que hace OpenSSL 3: la llave con PBKDF2 y AES-256, y un sello que dice si la clave es buena.
    enum P12
    {
        enum Falla: LocalizedError, Equatable
        {
            case sinClave, claveMala, noLoEntiende
            
            var errorDescription: String?
            {
                switch self
                {
                case .sinClave: return "El archivo lleva tu llave privada: necesita una clave."
                case .claveMala: return "La clave no es la de este archivo, o el archivo está dañado."
                case .noLoEntiende: return "El archivo no es un certificado con su llave, o está cifrado de otra manera."
                }
            }
        }
        
        private typealias A = ASN1Helper
        private static let hmacConSHA256 = ASN1Helper.encodeOID("1.2.840.113549.2.9")
        private static let deQuienEs = ASN1Helper.encodeOID("1.2.840.113549.1.9.21")
        
        static func cifrar(certificado: Data, llave: Data, clave: String, vueltas: Int = Firma.vueltasDeClave) throws -> Data
        {
            guard !clave.isEmpty else { throw Falla.sinClave }
            // con esta marca, quien lo abre sabe que la llave es la de ese certificado
            let marca = A.set(A.sequence(Self.deQuienEs + A.set(A.octetString(Data(Insecure.SHA1.hash(data: certificado))))))
            
            let suCertificado = A.sequence(A.oidX509Certificate + A.contextual(0, content: A.octetString(certificado)))
            let conCertificado = A.sequence(A.sequence(A.oidCertBag + A.contextual(0, content: suCertificado) + marca))
            let (como, cifrado) = try Self.cerrar(conCertificado, clave: clave, vueltas: vueltas)
            let uno = A.sequence(A.oidEncryptedData + A.contextual(0, content: A.sequence(A.integer(0) + A.sequence(A.oidData + como + A.contextual(0, content: cifrado, constructed: false)))))
            
            let (comoLlave, llaveCifrada) = try Self.cerrar(Self.pkcs8(llave), clave: clave, vueltas: vueltas)
            let conLlave = A.sequence(A.sequence(A.oidPkcs8ShroudedKeyBag + A.contextual(0, content: A.sequence(comoLlave + A.octetString(llaveCifrada))) + marca))
            let otro = A.sequence(A.oidData + A.contextual(0, content: A.octetString(conLlave)))
            
            let dentro = A.sequence(uno + otro), sal = Firma.alAzar(16)
            let sello = Data(HMAC<SHA256>.authenticationCode(for: dentro, using: Self.paraElSello(clave, sal: sal, vueltas: vueltas)))
            let mac = A.sequence(A.sequence(A.algorithmIdentifier(oidData: A.oidSHA256) + A.octetString(sello)) + A.octetString(sal) + A.integer(vueltas))
            return A.sequence(A.integer(3) + A.sequence(A.oidData + A.contextual(0, content: A.octetString(dentro))) + mac)
        }
        
        /// Lee un .p12 de este formato. Antes de descifrar nada comprueba el sello: con una clave mala se sabe enseguida, y no se confunde con un archivo roto.
        static func abrir(_ p12: Data, clave: String) throws -> (certificado: Data, llave: Data)
        {
            let b = Array(p12)
            guard let x = Self.partes(b) else { throw Falla.noLoEntiende }
            guard !clave.isEmpty, HMAC<SHA256>.isValidAuthenticationCode(Data(b[x.sello]), authenticating: Data(b[x.dentro]), using: Self.paraElSello(clave, sal: Data(b[x.sal]), vueltas: x.vueltas)) else { throw Falla.claveMala }
            
            var (certificado, llave): (Data?, Data?) = (nil, nil)
            func mirar(_ bolsas: [UInt8]) throws
            {
                guard let raiz = Der.leer(bolsas, 0 ..< bolsas.count), let todas = Der.hijos(bolsas, raiz.dentro) else { throw Falla.noLoEntiende }
                for una in todas
                {
                    guard let suyo = Der.hijos(bolsas, una.dentro), suyo.count >= 2, let valor = Der.leer(bolsas, suyo[1].dentro) else { throw Falla.noLoEntiende }
                    let clase = Data(bolsas[suyo[0].entero])
                    if clase == A.oidCertBag, certificado == nil, let par = Der.hijos(bolsas, valor.dentro), par.count == 2, let der = Der.leer(bolsas, par[1].dentro) { certificado = Data(bolsas[der.dentro]) }
                    else if clase == A.oidPkcs8ShroudedKeyBag, llave == nil, let par = Der.hijos(bolsas, valor.dentro), par.count == 2 { llave = try Self.descifrar(bolsas, par[0], Data(bolsas[par[1].dentro]), clave: clave) }
                }
            }
            for trozo in x.trozos
            {
                switch trozo
                {
                case .claro(let r): try mirar(Array(b[r]))
                case .cifrado(let como, let r): try mirar(Array(Self.descifrar(b, como, Data(b[r]), clave: clave)))
                }
            }
            guard let certificado, let llave else { throw Falla.noLoEntiende }
            return (certificado, llave)
        }
        
        /// ¿Es de este formato? Los de antes, los de Windows y los del Mac llegan con otros cifrados, y los lee CodeSignKit.
        static func loEntiende(_ p12: Data) -> Bool { Self.partes(Array(p12)) != nil }
        
        /// Cuánto cuesta probar una clave con este archivo. Nada si no es de este formato.
        static func vueltas(de p12: Data) -> Int? { Self.partes(Array(p12))?.vueltas }
        
        /// ¿Va cifrado de verdad? Hasta la 0.1.7 la clave era el número de serie, que está a la vista en la propia app, y probar otra no costaba nada.
        static func resiste(_ p12: Data) -> Bool { (Self.vueltas(de: p12) ?? 0) >= 100_000 }
        
        // MARK: Por dentro
        
        private enum Trozo { case claro(Range<Int>), cifrado(Der, Range<Int>) }
        
        private static func partes(_ b: [UInt8]) -> (dentro: Range<Int>, trozos: [Trozo], sello: Range<Int>, sal: Range<Int>, vueltas: Int)?
        {
            func contenido(_ x: Der) -> (clase: Data, valor: Der)?
            {
                guard let par = Der.hijos(b, x.dentro), par.count == 2, let valor = Der.leer(b, par[1].dentro) else { return nil }
                return (Data(b[par[0].entero]), valor)
            }
            guard let raiz = Der.leer(b, 0 ..< b.count), raiz.marca == 0x30, let tres = Der.hijos(b, raiz.dentro), tres.count == 3, b[tres[0].entero].elementsEqual([2, 1, 3]), let seguro = contenido(tres[1]), seguro.clase == A.oidData,
                  let lista = Der.leer(b, seguro.valor.dentro), let suyos = Der.hijos(b, lista.dentro),
                  let mac = Der.hijos(b, tres[2].dentro), mac.count == 3, let resumen = Der.hijos(b, mac[0].dentro), resumen.count == 2, let con = Der.hijos(b, resumen[0].dentro)?.first,
                  Data(b[con.entero]) == A.oidSHA256, let vueltas = Self.numero(b[mac[2].dentro])
            else { return nil }
            var trozos: [Trozo] = []
            for x in suyos
            {
                guard let (clase, valor) = contenido(x) else { return nil }
                if clase == A.oidData { trozos.append(.claro(valor.dentro)) }
                else if clase == A.oidEncryptedData, let par = Der.hijos(b, valor.dentro), par.count == 2, let tres = Der.hijos(b, par[1].dentro), tres.count == 3, Self.receta(b, tres[1]) != nil { trozos.append(.cifrado(tres[1], tres[2].dentro)) }
                else { return nil }
            }
            return (seguro.valor.dentro, trozos, resumen[1].dentro, mac[1].dentro, vueltas)
        }
        
        private static func numero(_ x: ArraySlice<UInt8>) -> Int?
        {
            guard (1 ... 5).contains(x.count), x.first! < 0x80 else { return nil }
            let n = x.reduce(0) { $0 << 8 | Int($1) }
            return (1 ... 10_000_000).contains(n) ? n : nil
        }
        
        /// Con qué sal, cuántas vueltas y qué comienzo se cifró un trozo. Nada si no es PBKDF2 con SHA-256 y AES-256.
        private static func receta(_ b: [UInt8], _ x: Der) -> (sal: Data, vueltas: Int, comienzo: Data)?
        {
            guard let par = Der.hijos(b, x.dentro), par.count == 2, Data(b[par[0].entero]) == A.oidPBES2, let dos = Der.hijos(b, par[1].dentro), dos.count == 2,
                  let deriva = Der.hijos(b, dos[0].dentro), deriva.count == 2, Data(b[deriva[0].entero]) == A.oidPBKDF2, let suyos = Der.hijos(b, deriva[1].dentro), suyos.count >= 3,
                  let con = suyos.last.flatMap({ Der.hijos(b, $0.dentro) })?.first, Data(b[con.entero]) == Self.hmacConSHA256, let vueltas = Self.numero(b[suyos[1].dentro]),
                  let cifra = Der.hijos(b, dos[1].dentro), cifra.count == 2, Data(b[cifra[0].entero]) == A.oidAES256CBC, cifra[1].dentro.count == 16
            else { return nil }
            return (Data(b[suyos[0].dentro]), vueltas, Data(b[cifra[1].dentro]))
        }
        
        private static func cerrar(_ datos: Data, clave: String, vueltas: Int) throws -> (como: Data, cifrado: Data)
        {
            let (sal, comienzo) = (Firma.alAzar(16), Firma.alAzar(16))
            let cifrado = try Self.aes(datos, llave: Firma.derivar(clave: Data(clave.utf8), sal: sal, vueltas: vueltas), comienzo: comienzo, cierra: true)
            let deriva = A.sequence(A.oidPBKDF2 + A.sequence(A.octetString(sal) + A.integer(vueltas) + A.algorithmIdentifier(oidData: Self.hmacConSHA256)))
            return (A.sequence(A.oidPBES2 + A.sequence(deriva + A.sequence(A.oidAES256CBC + A.octetString(comienzo)))), cifrado)
        }
        
        private static func descifrar(_ b: [UInt8], _ como: Der, _ cifrado: Data, clave: String) throws -> Data
        {
            guard let x = Self.receta(b, como) else { throw Falla.noLoEntiende }
            return try Self.aes(cifrado, llave: Firma.derivar(clave: Data(clave.utf8), sal: x.sal, vueltas: x.vueltas), comienzo: x.comienzo, cierra: false)
        }
        
        private static func aes(_ datos: Data, llave: Data, comienzo: Data, cierra: Bool) throws -> Data
        {
            #if canImport(CommonCrypto)
            var (sale, largo) = (Data(count: datos.count + kCCBlockSizeAES128), 0)
            let cabe = sale.count
            let estado = sale.withUnsafeMutableBytes { s in
                datos.withUnsafeBytes { d in
                    llave.withUnsafeBytes { k in
                        comienzo.withUnsafeBytes { v in
                            CCCrypt(CCOperation(cierra ? kCCEncrypt : kCCDecrypt), CCAlgorithm(kCCAlgorithmAES), CCOptions(kCCOptionPKCS7Padding), k.baseAddress, llave.count, v.baseAddress,
                                    d.baseAddress, datos.count, s.baseAddress, cabe, &largo)
                        }
                    }
                }
            }
            guard Int(estado) == Int(kCCSuccess) else { throw Falla.claveMala }
            return Data(sale.prefix(largo))
            #else
            let (k, v) = (SymmetricKey(data: llave), try AES._CBC.IV(ivBytes: comienzo))
            do { return try cierra ? AES._CBC.encrypt(datos, using: k, iv: v) : AES._CBC.decrypt(datos, using: k, iv: v) } catch { throw Falla.claveMala }
            #endif
        }
        
        /// La llave del sello (RFC 7292, apéndice B.2, con SHA-256). En este formato la clave va en UTF-16 y termina en dos ceros.
        private static func paraElSello(_ clave: String, sal: Data, vueltas: Int) -> SymmetricKey
        {
            func llenar(_ x: [UInt8]) -> [UInt8] { x.isEmpty ? [] : (0 ..< (x.count + 63) / 64 * 64).map { x[$0 % x.count] } }
            let letras: [UInt8] = clave.utf16.flatMap { x -> [UInt8] in [UInt8(x >> 8), UInt8(x & 0xff)] } + [0, 0]
            var x = SHA256.hash(data: Data([UInt8](repeating: 3, count: 64) + llenar(Array(sal)) + llenar(letras)))
            for _ in 1 ..< max(vueltas, 1)
            {
                var otra = SHA256()
                x.withUnsafeBytes { otra.update(bufferPointer: $0) }
                x = otra.finalize()
            }
            return SymmetricKey(data: Data(x))
        }
        
        /// La llave de un certificado de Apple llega a veces suelta, y dentro de un .p12 tiene que decir de qué clase es.
        private static func pkcs8(_ llave: Data) -> Data
        {
            let b = Array(llave)
            let marcas = Der.leer(b, 0 ..< b.count).flatMap { Der.hijos(b, $0.dentro) }?.map(\.marca) ?? []
            if marcas.count >= 3, marcas[0] == 2, marcas[1] == 0x30 { return llave }
            return A.sequence(A.integer(0) + A.algorithmIdentifier(oidData: A.oidRsaEncryption) + A.octetString(llave))
        }
    }
}
