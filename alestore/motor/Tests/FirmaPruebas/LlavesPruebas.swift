import CodeSignKit
import Foundation
import Testing
#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif
@testable import Firma

/// La llave privada de una prueba, tal como va dentro de un .p12.
private func llave(_ x: Taller.Llave) throws -> Data { ASN1Helper.decodePEM(String(decoding: try Data(contentsOf: x.clave), as: UTF8.self))! }

/// ¿Lo abre openssl con esa clave? Solo si lo que saca es de verdad la llave.
private func openssl(_ t: Taller, _ p12: Data, _ clave: String) throws -> Bool
{
    let sitio = t.sitio.appendingPathComponent(UUID().uuidString + ".p12")
    try p12.write(to: sitio)
    let r = try Taller.corre(["openssl", "pkcs12", "-in", sitio.path, "-passin", "stdin", "-nodes"], entrada: Data((clave + "\n").utf8))
    return r.bien && String(decoding: r.salida, as: UTF8.self).contains("PRIVATE KEY")
}

private let pocas = 500 // las de verdad tardan, y aquí se prueba el formato

@Suite struct Certificados
{
    @Test func elP12PideSuClave() throws
    {
        let t = try Taller(); defer { t.limpiar() }
        let suya = try llave(Taller.buena)
        for clave in ["una clave larga", "ñandú €uro 😀", "x"]
        {
            let p12 = try Firma.P12.cifrar(certificado: Taller.buena.der, llave: suya, clave: clave, vueltas: pocas)
            #expect(try openssl(t, p12, clave), "\(clave)")
            #expect(try !openssl(t, p12, clave + "."))
            #expect(try !openssl(t, p12, ""))
            // ni la llave ni el nombre de su dueño se ven en el archivo
            #expect(p12.range(of: suya.suffix(64)) == nil && p12.range(of: Data("Apple Development".utf8)) == nil)
            
            let abierto = try Firma.P12.abrir(p12, clave: clave)
            #expect(abierto.certificado == Taller.buena.der && abierto.llave == suya)
            #expect(throws: Firma.P12.Falla.claveMala) { try Firma.P12.abrir(p12, clave: clave + ".") }
            #expect(throws: Firma.P12.Falla.claveMala) { try Firma.P12.abrir(p12, clave: "") }
            // el lector que ya llevaba la app también lo abre: es el que usan otras
            let otro = try PKCS12Parser(p12Data: p12, password: clave)
            #expect(otro.privateKeyDER == suya && otro.leafCertificate?.rawDER == Taller.buena.der)
        }
        #expect(throws: Firma.P12.Falla.sinClave) { try Firma.P12.cifrar(certificado: Taller.buena.der, llave: suya, clave: "") }
    }
    
    @Test func dosVecesNoSaleIgual() throws
    {
        let suya = try llave(Taller.buena)
        let dos = try (0 ..< 2).map { _ in try Firma.P12.cifrar(certificado: Taller.buena.der, llave: suya, clave: "a", vueltas: pocas) }
        #expect(dos[0] != dos[1] && Firma.P12.vueltas(de: dos[0]) == pocas && Firma.vueltasDeClave >= 600_000)
        #expect(Firma.claveDeUnUso() != Firma.claveDeUnUso() && Firma.claveDeUnUso().count == 32)
    }
    
    /// Con un byte cambiado no se abre. Hay unos pocos en su envoltorio que no guardan nada: con uno de esos, lo que sale es lo mismo.
    @Test func unP12CambiadoNoDaOtraLlave() throws
    {
        let suya = try llave(Taller.buena), p12 = try Firma.P12.cifrar(certificado: Taller.buena.der, llave: suya, clave: "a", vueltas: pocas)
        var igual = 0
        for i in 0 ..< p12.count
        {
            var otro = p12
            otro[i] ^= 0x55
            guard let x = try? Firma.P12.abrir(otro, clave: "a") else { continue }
            igual += 1
            #expect(x.certificado == Taller.buena.der && x.llave == suya, "el byte \(i)")
        }
        #expect(igual * 50 < p12.count, "\(igual) de \(p12.count)")
        for n in [0, 1, 40, p12.count / 2, p12.count - 1] { #expect(throws: Firma.P12.Falla.self) { try Firma.P12.abrir(p12.prefix(n), clave: "a") } }
    }
    
    /// Los que hace openssl hoy son del mismo formato. Los de CodeSignKit van en claro y no llevan sello: esos los lee CodeSignKit.
    @Test func entiendeLosDeOpenssl() throws
    {
        let t = try Taller(); defer { t.limpiar() }
        let r = try Taller.corre(["openssl", "pkcs12", "-export", "-in", Taller.otra.cert.path, "-inkey", Taller.otra.clave.path, "-passout", "pass:clave", "-name", "Prueba"])
        #expect(r.bien && Firma.P12.loEntiende(r.salida))
        let abierto = try Firma.P12.abrir(r.salida, clave: "clave")
        #expect(try abierto.certificado == Taller.otra.der && abierto.llave == llave(Taller.otra))
        #expect(!Firma.P12.loEntiende(Taller.otra.p12))
        #expect(throws: Firma.P12.Falla.noLoEntiende) { try Firma.P12.abrir(Taller.otra.p12, clave: "clave") }
    }
    
    @Test func lasLlavesSeQuitanDeTodaLaApp() throws
    {
        let t = try Taller(); defer { t.limpiar() }
        let app = try t.app("capacidades")
        #expect(try Firma.quitarLlaves(de: app).isEmpty)
        let antes = Firma.archivos(de: app)
        for x in ["ALTCertificate.p12", "PlugIns/W.appex/ALTCertificate.der", "Frameworks/altcertificate.P12"]
        {
            let sitio = app.appendingPathComponent(x)
            try FileManager.default.createDirectory(at: sitio.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Taller.buena.p12.write(to: sitio)
        }
        // un .p12 de la propia app no es asunto nuestro: puede ser el certificado con que habla con su servidor
        try Data([1]).write(to: app.appendingPathComponent("cliente.p12"))
        #expect(try Firma.quitarLlaves(de: app) == ["ALTCertificate.p12", "Frameworks/altcertificate.P12", "PlugIns/W.appex/ALTCertificate.der"])
        #expect(Firma.archivos(de: app) == (antes + ["cliente.p12"]).sorted { $0.utf8.lexicographicallyPrecedes($1.utf8) })
    }
}

@Suite struct Cuenta
{
    private let datos = Data(#"{"email":"persona@ejemplo.com"}"#.utf8)
    
    /// Como los hacía la 0.1.7: la sal, y detrás la caja.
    private func deAntes(_ clave: String) throws -> Data
    {
        let sal = Firma.alAzar(16)
        return try sal + AES.GCM.seal(self.datos, using: SymmetricKey(data: Firma.derivar(clave: Data(clave.utf8), sal: sal, vueltas: 10_000))).combined!
    }
    
    @Test func elRespaldoSeAbreConSuClaveYSoloAsi() throws
    {
        for x in [try RespaldoDeCuenta.cerrar(self.datos, clave: "una clave", vueltas: pocas), try self.deAntes("una clave")]
        {
            #expect(try RespaldoDeCuenta.abrir(x, clave: "una clave") == self.datos)
            #expect(x.range(of: Data("persona".utf8)) == nil)
            #expect(throws: Firma.P12.Falla.claveMala) { try RespaldoDeCuenta.abrir(x, clave: "otra clave") }
            #expect(throws: Firma.P12.Falla.claveMala) { try RespaldoDeCuenta.abrir(x, clave: "") }
            for i in stride(from: 0, to: x.count, by: 3)
            {
                var otro = x
                otro[i] ^= 1
                #expect(throws: Firma.P12.Falla.self, "el byte \(i)") { try RespaldoDeCuenta.abrir(otro, clave: "una clave") }
            }
            #expect(throws: Firma.P12.Falla.noLoEntiende) { try RespaldoDeCuenta.abrir(x.prefix(20), clave: "una clave") }
        }
        #expect(throws: Firma.P12.Falla.sinClave) { try RespaldoDeCuenta.cerrar(self.datos, clave: "") }
    }
    
    /// El guion con que se abre en una computadora tiene que entender los dos.
    @Test func elGuionDeLaComputadoraAbreLosDos() throws
    {
        guard try Taller.corre(["python3", "-c", "import cryptography"]).bien else { return }
        let t = try Taller(); defer { t.limpiar() }
        let guion = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../../scripts/sideconf/decrypt_sideconf.py").standardizedFileURL
        for x in [try RespaldoDeCuenta.cerrar(self.datos, clave: "una clave", vueltas: pocas), try self.deAntes("una clave")]
        {
            let (sitio, sale) = (t.sitio.appendingPathComponent("a.sideconf"), t.sitio.appendingPathComponent("a.json"))
            try x.write(to: sitio)
            try? FileManager.default.removeItem(at: sale)
            let bien = try Taller.corre(["python3", guion.path, sitio.path, "--guardar", sale.path], entrada: Data("una clave\n".utf8))
            #expect(bien.bien && (try? Data(contentsOf: sale)) == self.datos)
            // lo que enseña no lleva los secretos, y con otra clave no hay nada que enseñar
            #expect(!String(decoding: bien.salida, as: UTF8.self).contains("persona@ejemplo.com"))
            #expect(try !Taller.corre(["python3", guion.path, sitio.path], entrada: Data("otra clave\n".utf8)).bien)
            // la clave no se acepta como argumento: quedaría en el historial
            #expect(try !Taller.corre(["python3", guion.path, sitio.path, "una clave"]).bien)
        }
    }
    
    @Test func laClaveDelArchivoTieneQueServir()
    {
        #expect(RespaldoDeCuenta.pega(clave: "1234567", otraVez: "1234567", laDeApple: nil) == .corta)
        #expect(RespaldoDeCuenta.pega(clave: "12345678", otraVez: "12345679", laDeApple: nil) == .distinta)
        #expect(RespaldoDeCuenta.pega(clave: "la de Apple", otraVez: "la de Apple", laDeApple: "la de Apple") == .laDeApple)
        #expect(RespaldoDeCuenta.pega(clave: "12345678", otraVez: "12345678", laDeApple: "otra") == nil)
    }
    
    @Test func losLimitesDependenDeLaCuenta()
    {
        #expect(LimitesDeCuenta.de(gratuita: true) == .gratuita && LimitesDeCuenta.gratuita.appsActivas == 3 && LimitesDeCuenta.gratuita.identificadoresPorSemana == 10 && LimitesDeCuenta.gratuita.diasDeValidez == 7)
        // de una cuenta de pago Apple no publica un número: no se promete ninguno
        #expect(LimitesDeCuenta.de(gratuita: false).appsActivas == nil && LimitesDeCuenta.dePago.noCabe(ocupan: 90) == nil)
        #expect(LimitesDeCuenta.gratuita.noCabe(ocupan: 2) == nil)
        // quien viene de la 0.1.7 puede tener cinco
        #expect([0, 3, 4, 5].map { LimitesDeCuenta.gratuita.sobran(ocupan: $0) } == [0, 0, 1, 2] && LimitesDeCuenta.dePago.sobran(ocupan: 90) == 0)
        #expect(LimitesDeCuenta.gratuita.noCabe(ocupan: 3)?.codigo == "ACCOUNT-002")
        #expect(LimitesDeCuenta.gratuita.noCabe(ocupan: 1, pide: 3)?.errorDescription?.contains("Esta ocupa 3") == true)
    }
}

@Suite struct Enlaces
{
    @Test func soloSeEntregaAUnaApp()
    {
        for x in ["livecontainer", "stikdebug", "Mi-App.v2+x"] { #expect(DestinoDeEnlace.esquema(x) == x.lowercased(), "\(x)") }
        for x in ["", "a", "http", "HTTPS", "https://malo.example/?x=", "app://", "app:", "mi app", "9app", "app\n", "ñu", "file", "mailto", "sms", "tel", "shortcuts", "x-safari-https", "microsoft-edge-http",
                  "googlechromes", "firefox", "googlegmail", "ms-outlook", "whatsapp", "whatsapp-consumer", "tg", "x-web-search", "opera-http", "opera", "duckduckgo", "vivaldi", "alestore", "alestore-com.ejemplo", "sidestore", "altstore-classic", "itms-services", String(repeating: "a", count: 42)]
        {
            #expect(DestinoDeEnlace.esquema(x) == nil, "\(x)")
        }
    }
    
    @Test func laPlantillaNoPuedeLlevarloAInternet()
    {
        let con = ["$(BASE64_CERT)": "ab+/=&x=$(PASSWORD)", "$(PASSWORD)": "clave"]
        let bien = DestinoDeEnlace.rellenar("livecontainer://certificate?cert=$(BASE64_CERT)&password=$(PASSWORD)", con: con)
        #expect(bien?.quien == "livecontainer")
        // cada valor es un valor: no puede añadir otro campo ni colar otro hueco
        let suyos = bien.flatMap { URLComponents(url: $0.direccion, resolvingAgainstBaseURL: false)?.queryItems }
        #expect(suyos?.map(\.name) == ["cert", "password"] && suyos?.map(\.value) == ["ab+/=&x=$(PASSWORD)", "clave"])
        
        for x in ["https://malo.example/?c=$(BASE64_CERT)", "$(BASE64_CERT)://x", "sidestore://install?url=x", "livecontainer:x", "livecontainer", "",
                  "livecontainer://open?url=https://malo.example/$(BASE64_CERT)", "livecontainer://open?url=https%3A%2F%2Fmalo.example%2F", "app://open?url=https%253A%252F%252Fmalo.example", "app://open?u=ftp%3A%2F%2Fmalo"]
        {
            #expect(DestinoDeEnlace.rellenar(x, con: con) == nil, "\(x)")
        }
    }
    
    /// Un correo o un mensaje ya escrito para quien puso el enlace: a la persona solo le faltaría tocar Enviar. No depende de conocer la app.
    @Test func laPlantillaNoPuedeEscribirUnMensaje()
    {
        let con = ["$(BASE64_CERT)": "CERT", "$(PASSWORD)": "CLAVE"]
        for x in ["cert=$(BASE64_CERT)&password=$(PASSWORD)", "c=$(BASE64_CERT)", "data=$(BASE64_PAIRING)"] { #expect(DestinoDeEnlace.rellenar("mi-firmador://certificado?" + x, con: con) != nil, "\(x)") }
        for x in ["to=alguien&body=$(BASE64_CERT)+$(PASSWORD)", "body=$(BASE64_CERT)+$(PASSWORD)", "phone=123&text=$(BASE64_CERT)", "text=$(BASE64_CERT)&to=", "text=mira%20$(BASE64_CERT)", "$(BASE64_CERT)", "$(BASE64_CERT)=x", "=$(BASE64_CERT)",
                  "a=$(BASE64_CERT)&", "a=$(BASE64_CERT)#b", "a=$(BASE64_CERT)?b=$(PASSWORD)", "a=$(BASE64_CERT)$(PASSWORD)", "a=b", ""]
        {
            #expect(DestinoDeEnlace.rellenar("mi-correo://nuevo?" + x, con: con) == nil && DestinoDeEnlace.rellenar("mi-correo://nuevo?" + x, con: [:]) == nil, "\(x)")
        }
        for x in ["mi-correo://alguien@ejemplo.com/$(BASE64_CERT)", "mi-correo://$(BASE64_CERT)?c=$(PASSWORD)", "mi-correo://nuevo"] { #expect(DestinoDeEnlace.rellenar(x, con: con) == nil, "\(x)") }
    }
    
    @Test func loQueSeRegistraNoLlevaElSecreto()
    {
        let x = URL(string: "alestore://certificate?callback_template=livecontainer%3A%2F%2Fx%3Fc%3DSECRETO#SECRETO")
        #expect(Tapar.direccion(x) == "alestore://certificate?…")
        #expect(Tapar.direccion(URL(string: "https://persona:SECRETO@ejemplo.com/a/b.ipa")) == "https://ejemplo.com/a/b.ipa")
        #expect(Tapar.direccion(URL(fileURLWithPath: "/var/mobile/Containers/SECRETO/App.ipa")) == "file:…/App.ipa" && Tapar.direccion(nil) == "ninguna")
        #expect(Tapar.udid("00008110-000A1B2C3D4E5F60") == "…5F60" && Tapar.udid("1234") == "…" && Tapar.udid(nil) == "ninguno")
        let falla = "Error Domain=NSURLErrorDomain UserInfo={NSErrorFailingURLStringKey=http://192.168.1.20:8080/00008110-000A1B2C3D4E5F60/com.ejemplo.app/}"
        #expect(Tapar.udids(en: falla) == falla.replacingOccurrences(of: "00008110-000A1B2C3D4E5F60", with: "…5F60"))
        let viejo = String(repeating: "0a", count: 18)
        #expect(Tapar.udids(en: "{\"UDID\": \"\(viejo)beef\"} y el commit \(viejo)beef") == "{\"UDID\": \"…beef\"} y el commit \(viejo)beef")
        #expect(Tapar.udids(en: "00008110 sin nada que tapar") == "00008110 sin nada que tapar" && Tapar.udids(en: "") == "")
        #expect(Tapar.correo("persona@ejemplo.com") == "p…@ejemplo.com" && Tapar.correo("sin arroba") == "…" && Tapar.correo("") == "ninguno")
    }
}

/// Un llavero en memoria. Puede estar cerrado, como el del iPhone antes de desbloquearlo la primera vez, o cerrarse a mitad.
private final class Caja: CajaDeSecretos
{
    var suyos: [String: Data]
    var quedan: Int
    init(_ x: [String: String] = [:], quedan: Int = .max) { (self.suyos, self.quedan) = (x.mapValues { Data($0.utf8) }, quedan) }
    private func abrir() throws { guard self.quedan > 0 else { throw CocoaError(.fileReadNoPermission) }; self.quedan -= 1 }
    func nombres() throws -> [String] { try self.abrir(); return self.suyos.keys.sorted() }
    func leer(_ x: String) throws -> Data? { try self.abrir(); return self.suyos[x] }
    func poner(_ d: Data, _ x: String) throws { try self.abrir(); self.suyos[x] = d }
    var textos: [String: String] { self.suyos.mapValues { String(decoding: $0, as: UTF8.self) } }
}

@Suite struct Guardados
{
    private let habia = ["appleIDPassword": "clave", "signingCertificate": "p12", "importedCert_1": "otro", "deviceUDID": "de otro aparato"]
    
    @Test func losSecretosSeMudanUnaVezYNoSeBorraNada()
    {
        let (vieja, nueva) = (Caja(self.habia), Caja())
        #expect(MudanzaDeSecretos.hacer(de: vieja, a: nueva))
        // el número del aparato se vuelve a preguntar: el de iCloud puede ser el de otro
        #expect(nueva.textos == ["appleIDPassword": "clave", "signingCertificate": "p12", "importedCert_1": "otro", MudanzaDeSecretos.marca: "1"])
        #expect(vieja.textos == self.habia)
        // al cerrar sesión se borra aquí, y lo de iCloud no puede volver solo
        nueva.suyos["appleIDPassword"] = nil
        #expect(MudanzaDeSecretos.hacer(de: vieja, a: nueva) && nueva.suyos["appleIDPassword"] == nil)
    }
    
    @Test func conElLlaveroCerradoSeVuelveAIntentar()
    {
        for n in 0 ..< 20
        {
            let (vieja, nueva) = (Caja(self.habia), Caja(quedan: n))
            let hecho = MudanzaDeSecretos.hacer(de: vieja, a: nueva)
            #expect(hecho == (nueva.suyos[MudanzaDeSecretos.marca] != nil), "\(n)")
            nueva.quedan = .max
            #expect(MudanzaDeSecretos.hacer(de: vieja, a: nueva) && nueva.suyos.count == 4 && vieja.textos == self.habia, "\(n)")
        }
        #expect(!MudanzaDeSecretos.hacer(de: Caja(self.habia, quedan: 0), a: Caja()))
    }
    
    @Test func loQueYaHayEnEsteAparatoManda()
    {
        let nueva = Caja(["appleIDPassword": "la de ahora"])
        #expect(MudanzaDeSecretos.hacer(de: Caja(self.habia), a: nueva) && nueva.textos["appleIDPassword"] == "la de ahora" && nueva.textos["signingCertificate"] == "p12")
    }
    
    private func carpetas(_ t: Taller) throws -> Emparejamientos
    {
        let docs = t.sitio.appendingPathComponent("Documents")
        try FileManager.default.createDirectory(at: docs, withIntermediateDirectories: true)
        return Emparejamientos(documentos: docs, carpeta: t.sitio.appendingPathComponent("Emparejamientos"))
    }
    
    @Test func losEmparejamientosSalenDeDocumentos() throws
    {
        let t = try Taller(); defer { t.limpiar() }
        let e = try self.carpetas(t), nombres = ["A.plist", "B.plist"]
        #expect(e.mudar(nombres).isEmpty)
        for (x, y) in [("A.plist", "a"), ("B.plist", "vieja"), ("iPhone_rp.plist", "suelto"), ("notas.txt", "de la persona")] { try Data(y.utf8).write(to: e.documentos.appendingPathComponent(x)) }
        try e.guardar(Data("la de ahora".utf8), "B.plist")
        #expect(e.mudar(nombres) == ["A.plist"])
        #expect(try String(contentsOf: e.sitio("A.plist"), encoding: .utf8) == "a" && String(contentsOf: e.sitio("B.plist"), encoding: .utf8) == "la de ahora")
        #expect(try FileManager.default.contentsOfDirectory(atPath: e.documentos.path).sorted() == ["iPhone_rp.plist", "notas.txt"])
        #expect(e.olvidados.map(\.lastPathComponent) == ["iPhone_rp.plist"])
        
        // si no se puede guardar en su sitio, el de Documentos no se borra
        let sinSitio = Emparejamientos(documentos: e.documentos, carpeta: e.documentos.appendingPathComponent("notas.txt"))
        try Data("a".utf8).write(to: e.documentos.appendingPathComponent("A.plist"))
        #expect(sinSitio.mudar(nombres).isEmpty && FileManager.default.fileExists(atPath: e.documentos.appendingPathComponent("A.plist").path))
    }
    
    @Test func borrarlosLosBorraTodos() throws
    {
        let t = try Taller(); defer { t.limpiar() }
        let e = try self.carpetas(t)
        try e.guardar(Data("a".utf8), "A.plist")
        for x in ["A.plist", Emparejamientos.deLaComputadora, "iPhone_rp.plist", "notas.txt"] { try Data("x".utf8).write(to: e.documentos.appendingPathComponent(x)) }
        e.borrar(["A.plist"])
        #expect(try FileManager.default.contentsOfDirectory(atPath: e.documentos.path) == ["notas.txt"] && !FileManager.default.fileExists(atPath: e.carpeta.path))
    }
    
    /// El que se comparte vive en su carpeta y se va con ella. Un archivo de la persona no es de nadie más.
    @Test func loQueSeComparteNoSeQueda() throws
    {
        let t = try Taller(); defer { t.limpiar() }
        let x = try ArchivoParaCompartir.crear(Data("llave".utf8), nombre: "AleStore - iPhone/de \"alguien\".p12", en: t.sitio)
        #expect(x.lastPathComponent == "AleStore - iPhone-de \"alguien\".p12" && FileManager.default.fileExists(atPath: x.path))
        #expect(try ArchivoParaCompartir.crear(Data(), nombre: "../../fuera", en: t.sitio).deletingLastPathComponent().deletingLastPathComponent().path == t.sitio.path)
        let suyo = t.sitio.appendingPathComponent("suyo.txt")
        try Data("x".utf8).write(to: suyo)
        for uno in [x, suyo, nil] { ArchivoParaCompartir.borrar(uno) }
        #expect(!FileManager.default.fileExists(atPath: x.deletingLastPathComponent().path) && FileManager.default.fileExists(atPath: suyo.path))
        
        // al arrancar se va lo que quedó a medias hace rato, y lo que acaba de empezar no
        #if canImport(Darwin)
        // aquí cuenta cuándo llegó a la carpeta, y esa fecha no se puede inventar: se adelanta el reloj
        #expect(ArchivoParaCompartir.vaciarTemporales(t.sitio).isEmpty)
        #expect(ArchivoParaCompartir.vaciarTemporales(t.sitio, ahora: Date(timeIntervalSinceNow: 7200)).contains("suyo.txt"))
        #expect(try FileManager.default.contentsOfDirectory(atPath: t.sitio.path).isEmpty)
        #else
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -7200)], ofItemAtPath: suyo.path)
        #expect(ArchivoParaCompartir.vaciarTemporales(t.sitio) == ["suyo.txt"])
        #expect(try FileManager.default.contentsOfDirectory(atPath: t.sitio.path).count == 1)
        #endif
    }
    
    @Test func losRegistrosViejosSeBorran() throws
    {
        let t = try Taller(); defer { t.limpiar() }
        let ahora = Date()
        for (nombre, dias) in [("hoy.log", 0.0), ("ayer.log", 1), ("viejo.log", 8), ("notas.txt", 90)]
        {
            let x = t.sitio.appendingPathComponent(nombre)
            try Data("x".utf8).write(to: x)
            try FileManager.default.setAttributes([.modificationDate: ahora.addingTimeInterval(-dias * 86400)], ofItemAtPath: x.path)
        }
        #expect(RegistrosViejos.podar(t.sitio, ahora: ahora) == ["viejo.log"])
        #expect(try FileManager.default.contentsOfDirectory(atPath: t.sitio.path).sorted() == ["ayer.log", "hoy.log", "notas.txt"])
        #expect(RegistrosViejos.podar(t.sitio.appendingPathComponent("no existe")).isEmpty)
    }
    
    /// El Apple TV ofrecía lo exportado en una dirección fija, a cualquiera de la red, y guardaba lo que llegaba con el nombre que dijera quien lo mandaba.
    @Test func elPaseDeRedPideSuCodigo()
    {
        let (x, otro) = (PaseDeRed(), PaseDeRed())
        #expect(x.codigo.count == 8 && x.codigo != otro.codigo)
        for bien in ["GET /\(x.codigo) HTTP/1.1\r\nHost: a\r\n", "POST /\(x.codigo)/upload HTTP/1.1\r\n", "GET /\(x.codigo)/ HTTP/1.1"] { #expect(x.vale(bien), "\(bien)") }
        for mal in ["GET / HTTP/1.1\r\n", "GET /\(otro.codigo) HTTP/1.1\r\n", "GET /\(x.codigo)x HTTP/1.1", "GET / HTTP/1.1\r\nReferer: /\(x.codigo) \r\n", "", "GET"] { #expect(!x.vale(mal), "\(mal)") }
        for (llega, queda) in [("a.ipa", "a.ipa"), ("../../Library/x.plist", "x.plist"), ("C:\\fakepath\\b.zip", "b.zip"), ("..", "archivo"), ("", "archivo"), ("carpeta/", "carpeta"), ("a\u{0}b", "ab")] { #expect(PaseDeRed.nombre(llega) == queda, "\(llega)") }
    }
}
