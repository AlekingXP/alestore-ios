import Foundation

/// Lo que se comparte: un JSON con lo que la app demostró y con lo que le ha pasado. No dice de quién es el iPhone ni con qué cuenta se firmó.
struct Resultado: Codable {
    struct Aparato: Codable {
        var modelo: String
        var ios: String
        var simulador: Bool
    }
    struct Perfil: Codable {
        var vence: Date?
        var comodin: Bool
        var permisos: [String]
    }
    struct Compartido: Codable {
        struct Lectura: Codable {
            var contador: Int
            var datos: Bool?
            var cuando: Date
        }
        var grupo: String?
        var esElDelCodigo: Bool
        var contador: Int?
        var widget: Lectura?
    }

    var formato = 1
    var hecho: Date
    var identificador: String
    var version: String
    var aparato: Aparato
    /// Cuántas pruebas están bien, mal o por hacer.
    var resumen: [String: Int]
    var pruebas: [Veredicto]
    var datos: [Revision]
    var llavero: String?
    var compartido: Compartido
    var perfil: Perfil?
    var cuentas: [String: Int]
    var historial: [Diario.Hecho]

    init(_ laboratorio: Laboratorio, _ x: Alrededor, hecho: Date, identificador: String, version: String, aparato: Aparato, perfil: Perfil?) {
        self.hecho = hecho
        self.identificador = identificador
        self.version = version
        self.aparato = aparato
        self.perfil = perfil
        pruebas = laboratorio.veredictos(x)
        resumen = pruebas.reduce(into: ["bien": 0, "mal": 0, "falta": 0]) { $0[$1.estado.rawValue, default: 0] += 1 }
        datos = laboratorio.revisiones
        llavero = laboratorio.llavero
        compartido = Compartido(grupo: x.grupo, esElDelCodigo: x.esElDelCodigo, contador: x.contador, widget: x.widget.map { .init(contador: $0.contador, datos: $0.datos, cuando: $0.cuando) })
        cuentas = laboratorio.diario.cuentas
        historial = laboratorio.diario.hechos
    }

    /// `equipos`: los que se conocen por el perfil. Su nombre va pegado al del grupo y al de la app cuando firma una cuenta gratuita.
    func json(sinEquipos equipos: [String]) throws -> Data {
        let formato = JSONEncoder()
        formato.dateEncodingStrategy = .iso8601
        formato.outputFormatting = [.prettyPrinted, .sortedKeys]
        return Data(Resultado.limpio(String(decoding: try formato.encode(self), as: UTF8.self), equipos).utf8)
    }

    /// Quita lo que diría de quién es: los equipos, y lo que tenga forma de equipo, de UUID, de identificador de aparato o de correo.
    static func limpio(_ texto: String, _ equipos: [String]) -> String {
        var x = texto
        for equipo in equipos where !equipo.isEmpty { x = x.replacingOccurrences(of: equipo, with: "EQUIPO") }
        let formas = [
            (#"[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}"#, "UUID"),
            (#"\b[0-9A-Fa-f]{8}-[0-9A-Fa-f]{16}\b|\b[0-9a-f]{40}\b"#, "APARATO"),
            (#"[\w.+-]+@[\w-]+\.[\w.-]+"#, "CORREO"),
            // diez letras mayúsculas y cifras, con al menos una de cada
            (#"\b(?=[A-Z0-9]*[0-9])(?=[A-Z0-9]*[A-Z])[A-Z0-9]{10}\b"#, "EQUIPO"),
        ]
        for (forma, queda) in formas { x = x.replacingOccurrences(of: forma, with: queda, options: .regularExpression) }
        return x
    }
}
