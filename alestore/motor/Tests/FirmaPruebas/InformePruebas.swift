import Foundation
import Testing
@testable import Firma

// Lo que se enseña de un informe y lo que se comparte. Las personas, los equipos y los iPhone de aquí son inventados.

private let widget = "PlugIns/W.appex"

/// Una parte firmada, con el perfil y el certificado que se digan.
private func parte(_ ruta: String, _ tipo: String, equipo: String = "ABCDE12345", titular: String = "Apple Development: Ana Pérez (QWERT12345)", perfil: Firma.Parte.SuPerfil? = nil, permisos: [String: Firma.Valor]? = nil,
                   fallas: [Firma.Revision] = [], estado: String? = "bien") -> Firma.Parte
{
    let cdhash = "2adac6b53dda61ee57c1b01dc9f4b63bcda1ca97"
    return Firma.Parte(ruta: ruta, paquete: ["app", "suelto"].contains(tipo) ? "" : (ruta as NSString).deletingLastPathComponent, tipo: tipo, identificador: "com.ejemplo.agenda", arquitecturas: ["arm64"], firmado: true,
                       firma: .init(identificador: "com.ejemplo.agenda.\(equipo)", equipo: equipo, cdhash: cdhash, version: 0x20400, resumen: "sha256", local: false, principal: true, der: true, derIgual: true,
                                    derFormato: "actual", casillasRotas: [], alterado: nil),
                       certificado: .init(nombre: titular, equipo: equipo, vencido: false), permisos: permisos, perfil: perfil, recursos: [], contenido: "ff00", revisiones: fallas, estado: estado)
}

/// Una app que llegó firmada por otra persona y que AleStore firmó con un perfil puesto a mano, con todo lo privado que puede traer un informe.
private func completo() -> Firma.Informe
{
    let de = { (equipo: String) in ["application-identifier": Firma.Valor.texto("\(equipo).com.ejemplo.agenda"), Firma.grupos: .textos(["group.com.ejemplo.agenda.\(equipo)"])] }
    let perfil = Firma.Parte.SuPerfil(nombre: "Perfil de Ana Pérez para el trabajo", equipo: "ABCDE12345", idApp: "PREFI12345.com.ejemplo.agenda", tipo: "adhoc", expira: 1_830_000_000, vencido: false, traeElCertificado: true)
    let antes = [parte("Agenda", "app", equipo: "ZZZZZ99999", titular: "iPhone Distribution: Taller Ejemplo S.L. (ZZZZZ99999)", permisos: de("ZZZZZ99999")), parte(widget + "/W", "extension", equipo: "ZZZZZ99999", titular: "iPhone Distribution: Taller Ejemplo S.L. (ZZZZZ99999)")]
    let despues = [parte("Agenda", "app", perfil: perfil, permisos: de("ABCDE12345")), parte(widget + "/W", "extension", perfil: perfil), parte("Frameworks/Red.framework/Red", "biblioteca")]
    
    var x = Firma.Informe(version: "0.1.8", cuando: Date(timeIntervalSince1970: 1_798_700_000), operacion: "instalar", cuenta: "de_pago", equipo: "ABCDE12345",
                          app: .init(nombre: "Agenda", version: "1.2", identificador: "com.ejemplo.agenda", identificadorFirmado: "com.ejemplo.agenda.ABCDE12345", firmada: true),
                          capacidades: [
                            Firma.Fila(parte: "", id: "grupos", nombre: "App Groups", clave: Firma.grupos, pedido: .textos(["group.com.ejemplo.agenda"]), autorizada: "si", autorizado: .textos(["group.com.ejemplo.agenda.ABCDE12345"]),
                                       queda: .textos(["group.com.ejemplo.agenda.ABCDE12345"]), resultado: "advertencia", codigo: "GROUP-006", nota: "En la cuenta tiene otro nombre.", sinElla: nil,
                                       renombres: [.init(pedido: "group.com.ejemplo.agenda", autorizado: "group.com.ejemplo.agenda.ABCDE12345")]),
                            Firma.Fila(parte: "", id: "push", nombre: "Push Notifications", clave: "aps-environment", pedido: .texto("production"), autorizada: "no", autorizado: nil, queda: nil, resultado: "incompatible",
                                       codigo: "ENT-011", nota: "Apple contestó: team 'Ana Pérez (Personal Team)' (ID ABCDE12345) no puede.", sinElla: "No llegan avisos del servidor."),
                            Firma.Fila(parte: widget, id: "healthkit", nombre: "HealthKit", clave: "com.apple.developer.healthkit", pedido: .booleano(true), autorizada: "si", autorizado: .booleano(true), queda: .booleano(true),
                                       resultado: "compatible", codigo: nil, nota: "", sinElla: nil)
                          ],
                          partes: despues, comparacion: Firma.comparar(.init(partes: antes), despues), archivos: Firma.Archivos(antes: 10, despues: 12, iguales: 7, programasFirmados: 3), bien: true)
    x.hallazgos = [
        Firma.Hallazgo("PROFILE-007"),
        Firma.Hallazgo("ENT-011", clave: "aps-environment", detalle: "Apple no dejó activarla: la cuenta ana.perez+apple@ejemplo.com no puede."),
        Firma.Hallazgo("ACCOUNT-003", detalle: "La firmó el equipo LMNOP67890, y la cuenta que está dentro es del ABCDE12345."),
        Firma.Hallazgo("GROUP-006", clave: Firma.grupos, detalle: "En la cuenta, «group.com.ejemplo.agenda» se llama «group.com.ejemplo.agenda.ABCDE12345»."),
        Firma.Hallazgo("GROUP-006", parte: widget, clave: Firma.grupos, detalle: "En la cuenta, «group.com.ejemplo.agenda» se llama «group.com.ejemplo.agenda.ABCDE12345».")
    ]
    x.anotar(rechazo: "InstallApp(ApplicationVerificationFailed: 0xe8008012 (This provisioning profile cannot be installed on this device.)) /private/var/mobile/Containers/Data/Application/1B2C3D4E-1111-2222-3333-444455556666/tmp/Agenda de Ana.ipa, UDID 00008110-000A1B2C3D4E5F60, token eyJhbGciOiJIUzI1NiIsInR5cCI6")
    x.rechazo?.quien = "iphone"
    x.expira = Date(timeIntervalSince1970: 1_830_000_000)
    return x
}

/// Nada de esto puede salir del teléfono.
private let privado = ["Ana Pérez", "Ana P", "Taller Ejemplo", "Perfil de", "ABCDE12345", "ZZZZZ99999", "LMNOP67890", "PREFI12345", "QWERT12345", "ejemplo.com", "ana.perez", "/private", "/var/", "Containers", "de Ana",
                       "1B2C3D4E", "444455556666", "00008110", "eyJ"]

@Suite struct Compartir
{
    @Test func noDiceDeQuienEsNiEnQueIPhoneEsta() throws
    {
        let x = try completo().compartido()
        let json = String(decoding: x.json, as: UTF8.self)
        for y in privado { #expect(!json.contains(y), "en el JSON: \(y)"); #expect(!x.texto.contains(y), "en el texto: \(y)") }
        // y lo que sirve para ayudar sigue ahí
        for y in ["0xe8008012", "ApplicationVerificationFailed", "com.ejemplo.agenda", "PROFILE-006", "GROUP-006", "<ruta>", "<iphone>", "<correo>", "<secreto>"] { #expect(json.contains(y), "falta \(y)") }
    }
    
    /// Quien ayuda tiene que poder ver que la app venía firmada por otro.
    @Test func elQueFirmaYElDeAntesSonDosPalabras() throws
    {
        let x = try completo().compartido()
        let y = try Firma.Informe.lector.decode(Firma.Informe.self, from: x.json)
        let app = try #require(y.comparacion?.partes.first { $0.tipo == "app" })
        #expect(app.antes?.equipo == "<equipo original>" && app.despues?.equipo == "<equipo que firma>" && y.equipo == "<equipo que firma>")
        #expect(app.antes?.certificado == "iPhone Distribution: <titular original>" && app.despues?.certificado == "Apple Development: <titular que firma>")
        #expect(y.partes[0].perfil?.nombre == "<perfil ad hoc>" && y.partes[0].certificado?.nombre == "Apple Development: <titular que firma>")
        #expect(app.permisos.first { $0.clave == "application-identifier" }?.antes == .texto("<equipo original>.com.ejemplo.agenda"))
        #expect(y.app.identificadorFirmado == "com.ejemplo.agenda.<equipo que firma>")
        // un tercero que solo sale en una frase también tiene la suya
        let frase = try #require(y.hallazgos.first { $0.codigo == "ACCOUNT-003" }?.detalle)
        #expect(frase.contains("es del <equipo que firma>") && frase.contains("<equipo ") && !frase.contains("<equipo original>"))
        
        // si la firmaba el mismo, es la misma palabra: también eso ayuda
        var z = completo()
        z.comparacion = Firma.comparar(.init(partes: z.partes), z.partes)
        let mismo = try Firma.Informe.lector.decode(Firma.Informe.self, from: z.compartido().json)
        #expect(mismo.comparacion?.partes.first { $0.tipo == "app" }?.antes?.equipo == "<equipo que firma>")
    }
    
    /// Cada frase, con lo que tiene que quedar. Las seis primeras son las de `sanear` en la tienda.
    @Test(arguments: [
        ("Pide permiso a ana.perez+apple@ejemplo.com antes", "Pide permiso a <correo> antes"),
        ("El iPhone 00008110-000A1B2C3D4E5F60 no está", "El iPhone <iphone> no está"),
        ("Uno viejo: 0123456789abcdef0123456789abcdef01234567.", "Uno viejo: <iphone>."),
        ("lleva eyJhbGciOiJIUzI1NiIsInR5cCI6 dentro", "lleva <secreto> dentro"),
        ("Apple Development: Luis Mora (ABCDEFGHIJ)", "Apple Development: <titular>"),
        ("El grupo group.com.ejemplo.uno.KLMNO67890", "El grupo group.com.ejemplo.uno.<equipo 1>"),
        ("La firmó «iPhone Developer: luis@ejemplo.com (ABCDE12345)», y no esta cuenta.", "La firmó «iPhone Developer: <titular>», y no esta cuenta."),
        ("KLMNO67890.com.ejemplo.uno no cubre com.ejemplo.dos", "<equipo 1>.com.ejemplo.uno no cubre com.ejemplo.dos"),
        ("KLMNO67890 y PQRST12345, y otra vez KLMNO67890", "<equipo 1> y <equipo 2>, y otra vez <equipo 1>"),
        ("Es del equipo KLMNOPQRST", "Es del equipo <equipo 1>"),
        ("No profiles for team 'Luis Mora' matching 'x'", "No profiles for team '<equipo>' matching 'x'"),
        ("There is no App ID on team Luis Mora (Personal Team).", "There is no App <equipo personal>."),
        ("está en /private/var/mobile/Library/Application Support/Uno/dos.plist, y no se lee", "está en <ruta>, y no se lee"),
        ("no se abrió «/var/mobile/Containers/Shared/AppGroup/1/Mi app, de Luis.ipa» hoy", "no se abrió «<ruta>» hoy"),
        ("no se abrió /var/mobile/Containers/Shared/Mi app de Luis.ipa hoy", "no se abrió <ruta> hoy"),
        ("de file:///Users/luis/Escritorio/x.ipa a otro sitio", "de <ruta> a otro sitio"),
        ("NSFilePath=/tmp/1/2, y más", "NSFilePath=<ruta>, y más"),
        ("1B2C3D4E-1111-2222-3333-444455556666/x", "<uuid>/x"),
        ("token_eyJhbGciOiJIUzI1NiIsInR5cCI6_", "token_<secreto>"),
        ("-----BEGIN PRIVATE KEY-----\nMIIB\n-----END PRIVATE KEY----- fin", "<secreto> fin")
    ]) func cadaFrase(_ caso: (String, String))
    {
        var t = Firma.Tapado(Firma.Informe(version: "", cuando: Date(), operacion: "", cuenta: "", equipo: "", app: .init(nombre: "", version: "", identificador: "", identificadorFirmado: "", firmada: false)))
        #expect(t.texto(caso.0) == caso.1)
        // pasarlo dos veces no lo estropea
        #expect(t.texto(caso.1) == caso.1)
    }
    
    /// Lo que se parece a algo privado y no lo es. Un informe con esto tapado no serviría de nada.
    @Test(arguments: ["VERIFICADO", "PROFILE-006 y 0xe8008015", "ApplicationVerificationFailed", "com.apple.developer.associated-domains", "PlugIns/widget.appex/Info.plist (cambió)", "@rpath/Red.framework/Red", "/usr/lib/swift/libswiftCore.dylib",
                      "Es un aviso de CALENDARIO y nada más", "Falta Frameworks/Uno.framework/Uno", "group.com.ejemplo.agenda", "Versión 16.4 o posterior"])
    func loQueNoSeTapa(_ x: String)
    {
        var t = Firma.Tapado(completo())
        #expect(t.texto(x == "VERIFICADO" ? "Estado: VERIFICADO" : x) == (x == "VERIFICADO" ? "Estado: VERIFICADO" : x))
    }
    
    @Test func elNombreYLaVersionDeLaAppNoSeTapan() throws
    {
        var x = completo()
        x.app.nombre = "CALENDARIO"
        x.app.version = "2026123101"
        var y = try Firma.Informe.lector.decode(Firma.Informe.self, from: x.compartido().json)
        #expect(y.app.nombre == "CALENDARIO" && y.app.version == "2026123101")
        // la huella de un programa mide como un identificador de iPhone viejo, y no lo es
        #expect(y.partes[0].firma?.cdhash == "2adac6b53dda61ee57c1b01dc9f4b63bcda1ca97")
        
        // un perfil que se llama como la app no puede tapar el nombre de la app
        x.app.nombre = "Agenda"
        x.partes[0].perfil?.nombre = "Agenda"
        y = try Firma.Informe.lector.decode(Firma.Informe.self, from: x.compartido().json)
        #expect(y.app.nombre == "Agenda" && y.partes[0].perfil?.nombre == "<perfil ad hoc>")
        // y un equipo conocido se tapa también ahí: una app con el equipo en el nombre
        x.app.nombre = "Agenda ABCDE12345"
        #expect(try !String(decoding: x.compartido().json, as: UTF8.self).contains("ABCDE12345"))
    }
    
    /// Un permiso puede traer cualquier cosa dentro, también diccionarios.
    @Test func seTapaTambienLoDeDentroDeUnPermiso() throws
    {
        var x = completo()
        x.partes[0].permisos = ["algo": .grupo(["uno": .lista([.texto("ZZZZZ99999.com.x"), .entero(3)]), "mi_token": .texto("abcdef"), "ana@ejemplo.com": .booleano(true)])]
        let y = try Firma.Informe.lector.decode(Firma.Informe.self, from: x.compartido().json)
        #expect(y.partes[0].permisos == ["algo": .grupo(["uno": .lista([.texto("<equipo original>.com.x"), .entero(3)]), "mi_token": .texto("<oculto>"), "<correo>": .booleano(true)])])
    }
    
    /// Todo lo de la sección 15 del encargo, en los dos archivos.
    @Test func llevaTodoLoQueTieneQueLlevar() throws
    {
        let x = try completo().compartido()
        guard case .grupo(let r)? = try JSONDecoder().decode([String: Firma.Valor].self, from: x.json)["resultado"], case .grupo(let motor)? = r["motor"], case .lista(let etapas)? = r["etapas"] else { Issue.record("falta el resultado"); return }
        #expect(r["estado"] == .texto("bloqueado") && r["nombre"] == .texto("BLOQUEADO") && r["expira"] == .texto("2027-12-28T13:20:00Z"))
        #expect(motor == ["nombre": .texto("alestore"), "version": .texto("0.1.8"), "contrato": .entero(Int64(Firma.Contrato.version))])
        let suyas = etapas.map { e -> String in if case .grupo(let y) = e { return "\(y["id"]?.comoTexto ?? "")=\(y["estado"]?.comoTexto ?? "")" } else { return "" } }
        #expect(suyas == ["recibida=si", "analizada=si", "firmada=si", "instalada=no", "abre=pendiente", "funciona=pendiente"])
        
        for y in ["Agenda 1.2", "BLOQUEADO", "Identificador original: com.ejemplo.agenda", "Identificador firmado: com.ejemplo.agenda.<equipo que firma>", "Motor de firma: El de AleStore", "Versión del motor: AleStore 0.1.8, contrato 3", "Fecha:",
                  "Vence:", "de 2027", "Revisión de la firma: Pasó entera", "Firmada: sí", "Instalada: no. El iPhone no la aceptó.", "Abre: sin comprobar", "Funciona: sin comprobar", "group.com.ejemplo.agenda, lo pide la app.",
                  "En la cuenta se llama group.com.ejemplo.agenda.<equipo que firma>.", "Quedó en la firma: sí", "El perfil autoriza:", "Push Notifications: no queda en la firma.", "HealthKit, en W.appex: se conserva.",
                  "Se revisaron la app, 1 extensión y 1 biblioteca. Todas pasaron.", "W.appex", "application-identifier (cambió): antes <equipo original>.com.ejemplo.agenda; después <equipo que firma>.com.ejemplo.agenda",
                  "De quién es: La cuenta de Apple.", "Qué hacer:", "LO QUE DIJO EL IPHONE", "Archivos que quedaron iguales: 7."]
        {
            #expect(x.texto.contains(y), "falta en el texto: \(y)")
        }
        #expect(!x.texto.contains("—") && !x.texto.contains("\n\n\n"))
    }
    
    /// Una firma buena no es una app instalada y funcionando.
    @Test func unaFirmaBuenaNoDiceQueLaAppFunciona() throws
    {
        var x = completo()
        (x.rechazo, x.hallazgos, x.instalada) = (nil, [], nil)
        #expect(Firma.Lectura(x).estado.nombre == "VERIFICADO")
        #expect(Firma.Lectura(x).aLaVista.map(\.respuesta) == ["Sí", "Sin comprobar", "Sin comprobar", "Sin comprobar"])
        x.instalada = true
        #expect(Firma.Lectura(x).aLaVista.map(\.respuesta) == ["Sí", "Sí", "Sin comprobar", "Sin comprobar"])
        let texto = try x.compartido().texto.lowercased()
        for y in ["funciona igual", "abre igual", "todo funciona", "ya funciona"] { #expect(!texto.contains(y)) }
    }
    
    @Test func losArchivosTienenUnNombreQueSePuedeEscribir() throws
    {
        var x = completo()
        #expect(x.nombreDeArchivo == "Informe de firma, Agenda")
        x.app.nombre = "../Uno/dos:tres\n" + String(repeating: "a", count: 200)
        #expect(!x.nombreDeArchivo.contains("/") && !x.nombreDeArchivo.contains(":") && !x.nombreDeArchivo.contains("\n") && x.nombreDeArchivo.count < 90)
        x.app.nombre = ""
        #expect(x.nombreDeArchivo == "Informe de firma")
        
        let t = try Taller(); defer { t.limpiar() }
        x.app.nombre = "Agenda 24/7"
        let hechos = try x.paraCompartir(en: t.sitio)
        #expect(hechos.map(\.lastPathComponent) == ["Informe de firma, Agenda 24 7.txt", "Informe de firma, Agenda 24 7.json"])
        #expect(try String(contentsOf: hechos[0], encoding: .utf8).hasPrefix("INFORME DE FIRMA DE ALESTORE"))
        // una carpeta que no existe es un error que se puede decir, no un informe perdido
        #expect(throws: (any Error).self) { try x.paraCompartir(en: t.sitio.appendingPathComponent("no/esta")) }
    }
}

@Suite struct Leer
{
    /// Uno guardado por la 0.1.7, tal cual lo dejó: se lee, dice cuándo vence y se puede compartir.
    @Test func unInformeDeLaVersionAnteriorSeSigueLeyendo() throws
    {
        let bytes = try Data(contentsOf: Taller.muestras.appendingPathComponent("informe-0.1.7.json"))
        let x = try Firma.Informe.lector.decode(Firma.Informe.self, from: bytes)
        #expect(x.contrato == 2 && x.expira == nil && x.grupos == nil && x.rechazo?.quien == nil)
        
        let l = Firma.Lectura(x)
        #expect(l.vence == Date(timeIntervalSince1970: 1_799_214_808))
        // entonces se daba por hecho que lo decía el iPhone
        #expect(l.parada?.titulo == "LO QUE DIJO EL IPHONE" && l.parada?.quien == "El certificado o el perfil" && l.parada?.codigo == "PROFILE-006")
        #expect(l.grupos.map(\.parte) == ["", "PlugIns/widget.appex"])
        #expect(l.grupos[0].nombre == "group.com.ejemplo.agenda.ABCDE12345" && l.grupos[0].quedo == true)
        #expect(l.grupos[0].pasos.map(\.id) == ["enElPerfil", "enLaFirma"] && l.grupos[0].dice == "El perfil lo autoriza y quedó en la firma.")
        
        let y = try x.compartido()
        #expect(!y.texto.contains("ABCDE12345") && !y.texto.contains("ZZZZZ99999"))
        #expect(try Firma.Informe.lector.decode(Firma.Informe.self, from: y.json).expira == l.vence)
    }
    
    /// El problema de cada código es de alguien, con las palabras del contrato.
    @Test func cadaAvisoDiceDeQuienEs()
    {
        var x = completo()
        x.rechazo = nil
        x.hallazgos = Firma.Contrato.errores.keys.sorted().map { Firma.Hallazgo($0) }
        let nombres = Set(Firma.Contrato.quienes.map(\.nombre))
        let avisos = Firma.Lectura(x).avisos
        #expect(avisos.count == Firma.Contrato.errores.count)
        for a in avisos { #expect(nombres.contains(a.quien) && !a.queHacer.isEmpty && ["Grave", "Aviso", "Dato", "Grave, impide instalarla"].contains(a.enPalabras), "\(a.codigo)") }
        #expect(avisos.first { $0.codigo == "ENT-011" }?.quien == "La cuenta de Apple" && avisos.first { $0.codigo == "IPA-003" }?.quien == "iOS")
        // primero lo que bloquea, al final los datos
        #expect(avisos.first?.bloquea == true && avisos.last?.enPalabras == "Dato")
        let orden = avisos.map { $0.bloquea ? 0 : ["grave": 1, "aviso": 2][$0.gravedad] ?? 3 }
        #expect(orden == orden.sorted())
    }
    
    /// «No fue posible verificar su integridad» no dice por qué. Culpar al motor sería adivinar.
    @Test func siElIPhoneNoDicePorQueNoSeCulpaANadie()
    {
        var x = completo()
        (x.rechazo, x.hallazgos) = (nil, [])
        x.anotar(rechazo: "En este momento no fue posible verificar su integridad.")
        #expect(x.rechazo?.codigo == "VERIFY-001")
        let l = Firma.Lectura(x)
        #expect(l.parada?.quien == "No se sabe: el iPhone no dice por qué" && l.parada?.queHacer.isEmpty == false)
        // la respuesta del iPhone va una vez, no otra más en la lista
        #expect(l.avisos.isEmpty)
        
        // si fue la revisión la que no pudo, es del motor
        (x.rechazo, x.hallazgos) = (nil, [.init("VERIFY-001")])
        #expect(Firma.Lectura(x).avisos.map(\.quien) == ["El motor de AleStore"])
        
        // un mensaje que nadie conoce
        x.rechazo = .init(mensaje: "algo raro", codigo: nil, significa: nil, quien: "iphone")
        #expect(Firma.Lectura(x).parada?.quien == "No se sabe" && Firma.Lectura(x).parada?.mensaje == "algo raro")
    }
    
    /// Perder la conexión, cancelar y que el iPhone diga que no son tres cosas distintas.
    @Test func cadaFormaDeNoQuedarInstalada()
    {
        var x = completo()
        x.hallazgos = []
        let ve = { (quien: String?) -> (String, String, String) in
            x.rechazo = .init(mensaje: "x", codigo: nil, significa: nil, quien: quien)
            let l = Firma.Lectura(x)
            return (l.parada?.titulo ?? "", l.parada?.quien ?? "", l.etapas.first { $0.id == "instalada" }?.dice ?? "")
        }
        #expect(ve("iphone") == ("LO QUE DIJO EL IPHONE", "No se sabe", "El iPhone no la aceptó."))
        #expect(ve("conexion") == ("NO SE LLEGÓ AL IPHONE", "El aparato: la conexión", "Se perdió la conexión con el iPhone."))
        #expect(ve("cancelada") == ("SE CANCELÓ", "", "Se canceló antes de terminar."))
        #expect(ve("sin_saber") == ("NO QUEDÓ INSTALADA", "No se sabe", "No quedó instalada, y no se sabe por qué."))
        
        // bloqueada antes de mandarla: nadie la rechazó
        (x.rechazo, x.bien, x.instalada) = (nil, false, false)
        let l = Firma.Lectura(x)
        #expect(l.parada == nil && l.aLaVista.map(\.dice) == ["La revisión encontró algo que lo impide.", "Se detuvo antes de mandarla al iPhone.", "Antes tiene que instalarse.", "Antes tiene que instalarse."])
    }
    
    @Test func losAvisosIgualesVanJuntos()
    {
        var x = completo()
        x.rechazo = nil
        x.hallazgos = [.init("GROUP-006", clave: Firma.grupos, detalle: "uno"), .init("ENT-010", clave: "aps-environment", detalle: "Apple no la da."), .init("GROUP-006", parte: widget, clave: Firma.grupos, detalle: "uno"),
                       .init("GROUP-006", parte: widget, clave: Firma.grupos, detalle: "dos"), .init("PROFILE-007")]
        let a = Firma.Lectura(x).avisos
        #expect(a.map(\.codigo) == ["GROUP-006", "ENT-010", "PROFILE-007"])
        #expect(a[0].detalles == ["Agenda, W.appex: uno", "W.appex: dos"])
        // sin su nombre, «Apple no la da» no dice cuál
        #expect(a[1].detalles == ["Push Notifications: Apple no la da."] && a[2].detalles.isEmpty)
    }
    
    @Test func elCaminoDeCadaGrupoDiceDondeSePerdio()
    {
        var x = completo()
        x.grupos = [.init(parte: "", pedido: "group.a", nombre: "group.a", enLaCuenta: true, asignado: true, enElPerfil: false, enLaFirma: false, enElInfo: false, codigo: "GROUP-012")]
        let g = Firma.Lectura(x).grupos
        #expect(g.count == 1 && g[0].nombre == nil && g[0].quedo == false)
        #expect(g[0].pasos.count == 5 && g[0].pasos.first { $0.si == false }?.nombre == "Lo autoriza el perfil" && g[0].dice == "El perfil no lo autoriza.")
        // uno que nadie comprobó no sale como bueno
        x.grupos = [.init(parte: widget, pedido: "group.a")]
        #expect(Firma.Lectura(x).grupos[0].dice == "No se sabe si quedó en la firma." && Firma.Lectura(x).grupos[0].quedo == nil)
        
        // el motor anterior solo deja la comparación
        (x.grupos, x.capacidades) = (nil, [])
        let y = Firma.Lectura(x).grupos
        #expect(y.map(\.pedido) == ["group.com.ejemplo.agenda.ZZZZZ99999"] && y[0].quedo == false)
    }
    
    @Test func seCuentaLoQueSeReviso()
    {
        var x = completo()
        #expect(Firma.Lectura(x).recuento == "Se revisaron la app, 1 extensión y 1 biblioteca. Todas pasaron.")
        x.partes.append(parte("Frameworks/Otra.framework/Otra", "biblioteca", fallas: [.init(que: "firma", bien: false, grave: true, detalle: "No lleva firma.")], estado: "falla"))
        x.partes.append(parte("ayuda", "suelto"))
        let l = Firma.Lectura(x)
        #expect(l.recuento == "Se revisaron la app, 1 extensión, 2 bibliotecas y 1 programa suelto. 1 no pasó.")
        #expect(l.partes.filter { $0.bien != true }.map(\.fallas) == [["No lleva firma."]])
        x.partes = [parte("Agenda", "app")]
        #expect(Firma.Lectura(x).recuento == "Se revisó la app. Pasó.")
        x.partes = [parte("Agenda", "app", estado: nil)]
        #expect(Firma.Lectura(x).recuento == "Se revisó la app. 1 quedó sin revisar.")
        x.partes = []
        #expect(Firma.Lectura(x).recuento.isEmpty)
    }
    
    @Test func losPermisosAntesYDespues()
    {
        var x = completo()
        let p = Firma.Lectura(x).permisos
        #expect(p.map(\.parte) == ["Agenda"] && p[0].permisos.map(\.que) == ["Cambió", "Cambió"])
        // sin la app original no se inventa el antes
        x.comparacion = nil
        let q = Firma.Lectura(x).permisos
        #expect(q.map(\.parte) == ["Agenda"] && q[0].permisos.allSatisfy { $0.antes == nil && $0.despues != nil })
    }
    
    /// Un intento que no llegó a instalarse no se confunde con lo que hay en el teléfono, y uno viejo no cuenta.
    @Test func elIntentoVaAparteDeLoInstalado() throws
    {
        let t = try Taller(); defer { t.limpiar() }
        let a = Firma.Archivador(carpeta: t.sitio.appendingPathComponent("informes"))
        var hay = completo()
        (hay.rechazo, hay.instalada) = (nil, true)
        try a.guardar(hay)
        #expect(a.pendientes().isEmpty && a.pendiente(de: hay.id) == nil)
        
        var intento = completo()
        intento.cuando = hay.cuando.addingTimeInterval(60)
        try a.intentos.guardar(intento)
        #expect(a.pendientes().map(\.id) == [hay.id] && a.pendiente(de: hay.id)?.instalada == false)
        #expect(a.todos().count == 1 && a.uno(hay.id)?.instalada == true)
        
        // después se renovó: la última operación ya no es esa
        hay.renovada = intento.cuando.addingTimeInterval(60)
        try a.guardar(hay)
        #expect(a.pendientes().isEmpty && a.pendiente(de: hay.id) == nil)
        
        // una app que nunca llegó a instalarse solo tiene su intento
        a.borrar(hay.id)
        #expect(a.pendientes().count == 1 && a.pendiente(de: hay.id) != nil)
    }
    
    /// La fila de «Mis apps» dice lo último que pasó, también cuando el informe cambia, y nunca toma un intento por lo instalado.
    @Test func laMarcaDeCadaApp() throws
    {
        let t = try Taller(); defer { t.limpiar() }
        let a = Firma.Archivador(carpeta: t.sitio.appendingPathComponent("informes")), m = Firma.Marcas(a)
        #expect(m.de("x") == nil)
        
        var hay = completo()
        (hay.rechazo, hay.hallazgos, hay.instalada) = (nil, [], true)
        try a.guardar(hay)
        var otra = hay
        otra.app.identificadorFirmado = "com.otra.app"
        otra.hallazgos = [.init("ENT-010")]
        try a.guardar(otra)
        #expect(m.de(hay.id) == .init(resumen: .verificado, esIntento: false) && m.de("com.otra.app") == .init(resumen: .advertencias, esIntento: false) && m.de("com.nadie") == nil)
        
        var intento = completo()
        intento.cuando = hay.cuando.addingTimeInterval(60)
        try a.intentos.guardar(intento)
        #expect(m.de(hay.id) == .init(resumen: .bloqueado, esIntento: true) && m.de("com.otra.app")?.esIntento == false)
        
        // se renovó después: vuelve a contar lo instalado, y se nota que el informe cambió
        hay.renovada = intento.cuando.addingTimeInterval(60)
        hay.hallazgos = [.init("ENT-001")]
        try a.guardar(hay)
        #expect(m.de(hay.id) == .init(resumen: .pendiente, esIntento: false))
        a.borrar(hay.id)
        #expect(m.de(hay.id)?.esIntento == true)
    }
    
    /// Antes de borrar un grupo de la cuenta se dice qué apps lo llevan: las que lo tienen puesto, no las que solo lo pidieron.
    @Test func lasAppsQueLlevanUnGrupo() throws
    {
        let t = try Taller(); defer { t.limpiar() }
        let a = Firma.Archivador(carpeta: t.sitio.appendingPathComponent("informes"))
        let grupo = "group.com.ejemplo.notas.ABCDE12345"
        #expect(a.apps(conGrupo: grupo).isEmpty)
        
        func guarda(_ nombre: String, _ cambia: (inout Firma.Informe) -> Void) throws
        {
            var x = completo()
            (x.app.nombre, x.app.identificadorFirmado, x.comparacion, x.capacidades) = (nombre, "com.ejemplo.\(nombre).ABCDE12345", nil, [])
            cambia(&x)
            try a.guardar(x)
        }
        let fila = { (queda: [String]?) in
            Firma.Fila(parte: "PlugIns/w.appex", id: "grupos", nombre: "App Groups", clave: Firma.grupos, pedido: .textos([grupo]), autorizada: "si", autorizado: .textos([grupo]), queda: queda.map { .textos($0) }, resultado: "compatible", nota: "")
        }
        try guarda("b") { $0.capacidades = [fila([grupo, "group.com.ejemplo.otro.ABCDE12345"])] }
        try guarda("sinEl") { $0.capacidades = [fila(nil)] }
        try guarda("conOtro") { $0.capacidades = [fila(["group.com.ejemplo.notas"])] }
        // el motor anterior no hace filas: solo la comparación de antes y después
        try guarda("a") { $0.comparacion = Firma.comparar(.init(partes: [parte("A", "app")]), [parte("A", "app", permisos: [Firma.grupos: .textos([grupo])])]) }
        try guarda("loPerdio") { $0.comparacion = Firma.comparar(.init(partes: [parte("A", "app", permisos: [Firma.grupos: .textos([grupo])])]), [parte("A", "app")]) }
        #expect(a.apps(conGrupo: grupo) == ["a", "b"])
        #expect(a.apps(conGrupo: "group.com.ejemplo.nadie").isEmpty)
        
        // y al revés: los de cada parte por su identificador, cada una con los suyos
        #expect(a.grupos(deLaParte: "com.ejemplo.agenda.widget") == nil)
        try guarda("dos") { x in
            var (app, widget) = (parte("D", "app", permisos: [Firma.grupos: .textos([grupo])]), parte("D/PlugIns/w.appex/w", "extension", permisos: [:]))
            (app.identificador, widget.identificador) = ("com.ejemplo.dos.ABCDE12345", "com.ejemplo.dos.ABCDE12345.widget")
            x.partes = [app, widget]
        }
        #expect(a.grupos(deLaParte: "com.ejemplo.dos.ABCDE12345") == [grupo])
        #expect(a.grupos(deLaParte: "com.ejemplo.dos.ABCDE12345.widget") == [])
        #expect(a.grupos(deLaParte: "com.ejemplo.dos") == nil)
    }
}

@Suite struct Avisar
{
    /// Lo que manda quien explica el error: la explicación, qué hacer y el código. No se repite nada y se dice de quién es.
    @Test func unErrorExplicadoSoloSumaDeQuienEs()
    {
        let que = "Ese iPhone no está en el perfil. " + Firma.Contrato.errores["PROFILE-006"]!.recomendacion + " (PROFILE-006)"
        let a = Firma.AvisoDeError(que)
        #expect(a.que == que && a.queHacer.isEmpty && a.quien == "El certificado o el perfil")
        #expect(a.texto == que + "\nDe quién es: El certificado o el perfil.")
    }
    
    /// El motor lanza su frase y aparte lo que hay que hacer: el aviso enseña las dos.
    @Test func loQueHayQueHacerSaleSiempre()
    {
        let x = Firma.NoSePudo(codigo: "PROFILE-003", detalle: "Es el que se eligió para esta app.")
        let a = Firma.AvisoDeError(x.localizedDescription, sugerencia: x.recoverySuggestion)
        #expect(a.que.hasPrefix("El perfil está vencido.") && a.queHacer == x.recoverySuggestion && a.quien == "El certificado o el perfil")
        // aunque quien lo lance se olvide de la sugerencia
        #expect(Firma.AvisoDeError(x.localizedDescription).queHacer == x.recoverySuggestion)
    }
    
    /// Si el mensaje crudo del iPhone llega hasta aquí, se explica en vez de enseñarlo.
    @Test func elTextoTecnicoNoSeEnsena()
    {
        for crudo in ["InstallApp: ApplicationVerificationFailed: 0xe8008015 (A valid provisioning profile for this executable was not found.)", "installd: DeviceOSVersionTooLow (needs 18.0)"]
        {
            let a = Firma.AvisoDeError(crudo)
            #expect(!a.texto.contains("InstallApp") && !a.texto.contains("0xe") && !a.texto.contains("needs") && !a.queHacer.isEmpty && !a.quien.isEmpty, "\(a.texto)")
        }
        #expect(Firma.AvisoDeError("installd: DeviceOSVersionTooLow").quien == "iOS")
        // cuando el iPhone no da la razón, no se culpa a nadie
        #expect(Firma.AvisoDeError("no fue posible verificar su integridad").quien == "No se sabe: el iPhone no dice por qué")
        #expect(Firma.AvisoDeError(Firma.NoSePudo(codigo: "VERIFY-001", detalle: "").localizedDescription).quien == "El motor de AleStore")
    }
    
    /// Un error que no es de la firma se queda como está, con su sugerencia si la trae.
    @Test func loQueNoEsDelContratoNoSeToca()
    {
        #expect(Firma.AvisoDeError("El correo no está bien escrito.").texto == "El correo no está bien escrito.")
        #expect(Firma.AvisoDeError("No hay red.", sugerencia: "Conéctate.").texto == "No hay red.\nConéctate.")
        #expect(Firma.AvisoDeError.codigo(en: "algo (OTRA-001) y (iPhone)") == nil && Firma.AvisoDeError.codigo(en: "(IPA-001) y luego (IPA-002)") == "IPA-002" && Firma.AvisoDeError.codigo(en: "sin cerrar (IPA-001") == nil)
    }
    
    @Test func unCorteDeLaConexionNoEsUnaRespuestaDelIPhone()
    {
        for x in ["AfcError: Broken pipe (os error 32)", "early eof", "Connection reset by peer", "No route to host"] { #expect(Firma.esDeConexion(x), "\(x)") }
        for x in ["ApplicationVerificationFailed: 0xe8008015", "no fue posible verificar su integridad", "DeviceOSVersionTooLow", ""] { #expect(!Firma.esDeConexion(x), "\(x)") }
    }
    
    @Test func elErrorSabeQueInformeLoCuenta()
    {
        let x = Firma.con(informe: "com.x.ABCDE12345", Firma.NoSePudo(codigo: "GROUP-002", detalle: "Falta uno.")) as NSError
        #expect(x.userInfo[Firma.claveDeInforme] as? String == "com.x.ABCDE12345")
        #expect(x.localizedDescription.contains("GROUP-002") && x.localizedRecoverySuggestion == Firma.Contrato.errores["GROUP-002"]?.recomendacion)
        #expect(Firma.con(informe: "x", CancellationError()) is CancellationError)
    }
}
