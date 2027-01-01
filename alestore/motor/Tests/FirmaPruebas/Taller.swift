import CodeSignKit
import Foundation
@testable import Firma

/// Certificados, perfiles y apps inventados para las pruebas. Nada de esto sale de una cuenta de Apple.
struct Taller
{
    let sitio: URL
    
    struct Llave: Sendable
    {
        let p12: Data
        let der: Data
        let cert: URL
        let clave: URL
    }
    
    static let muestras = Bundle.module.resourceURL!.appendingPathComponent("Muestras")
    static let buena = try! Llave.nueva("ABCDE12345")
    static let otra = try! Llave.nueva("ZZZZZ99999")
    
    init() throws
    {
        self.sitio = FileManager.default.temporaryDirectory.appendingPathComponent("firma-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: self.sitio, withIntermediateDirectories: true)
    }
    
    func limpiar() { try? FileManager.default.removeItem(at: self.sitio) }
    
    @discardableResult
    static func corre(_ x: [String], entrada: Data? = nil) throws -> (salida: Data, bien: Bool)
    {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        p.arguments = x
        let (sale, entra) = (Pipe(), Pipe())
        p.standardOutput = sale
        p.standardError = FileHandle.nullDevice
        p.standardInput = entra
        try p.run()
        if let entrada { entra.fileHandleForWriting.write(entrada) }
        try entra.fileHandleForWriting.close()
        let datos = sale.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return (datos, p.terminationStatus == 0)
    }
    
    /// Copia una muestra a una carpeta propia, como la app que acaba de llegar.
    func app(_ muestra: String, _ nombre: String = "A.app") throws -> URL
    {
        let x = self.sitio.appendingPathComponent(nombre)
        try FileManager.default.copyItem(at: Self.muestras.appendingPathComponent(muestra), to: x)
        return x
    }
    
    /// Un perfil. Lleva su mensaje firmado alrededor si openssl sabe hacerlo; el motor de la tienda lo exige. `cabecera`: lo que cambia fuera de sus permisos.
    func perfil(_ id: String, _ mas: [String: Any] = [:], llave: Llave = Self.buena, equipo: String = "ABCDE12345", dias: Double = 6, gratuito: Bool = true, cabecera: [String: Any] = [:]) throws -> Firma.Perfil
    {
        var derechos: [String: Any] = ["application-identifier": "\(equipo).\(id)", "com.apple.developer.team-identifier": equipo, "get-task-allow": true, "keychain-access-groups": ["\(equipo).*"]]
        derechos.merge(mas) { $1 }
        let lista: [String: Any] = [
            "Name": "Prueba \(id)", "UUID": UUID().uuidString, "TeamName": "Prueba", "TeamIdentifier": [equipo], "CreationDate": Date(), "ExpirationDate": Date(timeIntervalSinceNow: dias * 86400),
            "LocalProvision": gratuito, "DeveloperCertificates": [llave.der], "ProvisionedDevices": ["00008110-000A"], "Entitlements": derechos
        ]
        let xml = try PropertyListSerialization.data(fromPropertyList: lista.merging(cabecera) { $1 }, format: .xml, options: 0)
        let cms = try Self.corre(["openssl", "cms", "-sign", "-binary", "-nodetach", "-outform", "DER", "-signer", llave.cert.path, "-inkey", llave.clave.path], entrada: xml)
        return Firma.Perfil(cms.bien && !cms.salida.isEmpty ? cms.salida : xml)!
    }
}

extension Taller.Llave
{
    /// `vencida`: con un certificado que ya no vale. `usos`: para qué dice que sirve.
    static func nueva(_ equipo: String, vencida: Bool = false, usos: String = "critical,codeSigning") throws -> Self
    {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("llave-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        let (cert, clave) = (d.appendingPathComponent("c.pem"), d.appendingPathComponent("k.pem"))
        // con los usos que lleva uno de Apple: sin ellos, codesign no lo acepta ni para probar
        let pide = "[req]\ndistinguished_name=n\nx509_extensions=x\nprompt=no\n[n]\nCN=Apple Development: Prueba (XXXXX)\nOU=\(equipo)\nO=Prueba\n[x]\nbasicConstraints=critical,CA:false\nkeyUsage=critical,digitalSignature\nextendedKeyUsage=\(usos)\n"
            // solo `openssl ca` deja elegir las dos fechas en todas las versiones
            + "[ca]\ndefault_ca=a\n[a]\ndatabase=\(d.path)/hechos\nnew_certs_dir=\(d.path)\nserial=\(d.path)/serie\ndefault_md=sha256\npolicy=p\nx509_extensions=x\n[p]\ncommonName=supplied\norganizationalUnitName=supplied\norganizationName=supplied\n"
        let ajustes = d.appendingPathComponent("pide.cnf")
        try Data(pide.utf8).write(to: ajustes)
        if vencida
        {
            try Data().write(to: d.appendingPathComponent("hechos"))
            try Data("01\n".utf8).write(to: d.appendingPathComponent("serie"))
            let pedido = d.appendingPathComponent("r.pem").path
            let hecho = try Taller.corre(["openssl", "req", "-new", "-newkey", "rsa:2048", "-nodes", "-keyout", clave.path, "-out", pedido, "-config", ajustes.path]).bien
                && Taller.corre(["openssl", "ca", "-batch", "-selfsign", "-notext", "-config", ajustes.path, "-keyfile", clave.path, "-in", pedido, "-out", cert.path, "-startdate", "20200101000000Z", "-enddate", "20200201000000Z"]).bien
            precondition(hecho, "hace falta openssl")
        }
        else
        {
            let hecho = try Taller.corre(["openssl", "req", "-x509", "-newkey", "rsa:2048", "-nodes", "-keyout", clave.path, "-out", cert.path, "-days", "30", "-config", ajustes.path])
            precondition(hecho.bien, "hace falta openssl")
        }
        let der = ASN1Helper.decodePEM(String(decoding: try Data(contentsOf: cert), as: UTF8.self))!
        let privada = ASN1Helper.decodePEM(String(decoding: try Data(contentsOf: clave), as: UTF8.self))!
        return Self(p12: try PKCS12Builder.build(certificateDER: der, privateKeyDER: privada), der: der, cert: cert, clave: clave)
    }
}
