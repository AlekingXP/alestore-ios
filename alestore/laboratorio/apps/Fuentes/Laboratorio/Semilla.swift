import Foundation

/// Las carpetas de la app que se siembran y se comprueban.
enum Raiz: String, Codable, CaseIterable {
    case documentos = "Documents", biblioteca = "Library", grupo = "App Group"
}

/// Los datos desechables con que la app D se prueba a sí misma. Salen todos de un número: con él se sabe qué tiene que haber en cada archivo sin guardar
/// una copia en ningún sitio.
struct Semilla: Codable, Equatable {
    var numero: Int
    /// Sube cada vez que la persona cambia los datos a propósito. Dice si lo que hay es lo de antes del cambio o lo de después.
    var generacion = 1

    static func nueva() -> Semilla { Semilla(numero: Int.random(in: 1...999_999_999)) }

    /// Lo que se guarda en UserDefaults y en el llavero.
    func valor(_ sitio: String) -> String { "semilla \(numero), generación \(generacion), \(sitio)" }

    struct Pieza {
        enum Clase { case archivo(bytes: Int), texto(String), carpeta, enlace(String) }
        let ruta: String
        let clase: Clase
    }

    static let grande = 5 << 20
    /// Todo lo sembrado empieza así, para no confundirlo con lo que la app o iOS pongan al lado.
    static func esSuya(_ nombre: String) -> Bool { nombre.hasPrefix("semilla") || nombre.hasPrefix(".semilla") }

    /// Lo que va en cada raíz. Va suelto en ella y no en una carpeta propia: lo que un respaldo descuidado se salta es lo oculto del primer nivel.
    func piezas(_ raiz: Raiz) -> [Pieza] {
        [
            Pieza(ruta: "semilla.txt", clase: .texto(valor(raiz.rawValue))),
            Pieza(ruta: ".semilla oculta.txt", clase: .texto(valor("oculta en " + raiz.rawValue))),
            Pieza(ruta: "semilla vacía.dat", clase: .texto("")),
            Pieza(ruta: "semilla de Año Nuevo, café y ñandú.txt", clase: .texto(valor("con tildes y espacios"))),
            Pieza(ruta: "semilla grande.bin", clase: .archivo(bytes: raiz == .biblioteca ? 64 << 10 : Semilla.grande)),
            Pieza(ruta: ".semilla en carpeta oculta", clase: .carpeta),
            Pieza(ruta: ".semilla en carpeta oculta/dentro.txt", clase: .texto(valor("dentro de una carpeta oculta"))),
            Pieza(ruta: ".semilla en carpeta oculta/más adentro", clase: .carpeta),
            Pieza(ruta: ".semilla en carpeta oculta/más adentro/.también oculto", clase: .archivo(bytes: 700)),
            Pieza(ruta: "semilla en carpeta vacía", clase: .carpeta),
            Pieza(ruta: "semilla enlace", clase: .enlace("semilla.txt")),
            // uno distinto en cada generación: al volver a una anterior, este tiene que irse y el suyo que volver
            Pieza(ruta: "semilla de la generación \(generacion).txt", clase: .texto(valor("solo de esta generación"))),
        ]
    }

    func contenido(_ pieza: Pieza, _ raiz: Raiz) -> Data {
        switch pieza.clase {
        case .texto(let x): return Data(x.utf8)
        case .archivo(let cuantos): return bytes(raiz.rawValue + "/" + pieza.ruta, cuantos)
        case .carpeta, .enlace: return Data()
        }
    }

    /// Siempre los mismos bytes para la misma pieza y generación. Es SplitMix64: corto, y no depende de la versión del sistema.
    func bytes(_ que: String, _ cuantos: Int) -> Data {
        var estado = UInt64(truncatingIfNeeded: numero) ^ UInt64(truncatingIfNeeded: generacion) << 40
        for x in que.precomposedStringWithCanonicalMapping.utf8 { estado = (estado ^ UInt64(x)) &* 0x100_0000_01B3 }
        var sale = [UInt64](repeating: 0, count: (cuantos + 7) / 8)
        for i in sale.indices {
            estado &+= 0x9E37_79B9_7F4A_7C15
            var z = estado
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            sale[i] = (z ^ (z >> 31)).littleEndian
        }
        return sale.withUnsafeBytes { Data($0.prefix(cuantos)) }
    }

    /// Escribe las piezas de una raíz, quitando antes las que hubiera, y deja su manifiesto al lado.
    func sembrar(_ raiz: Raiz, en carpeta: URL) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: carpeta, withIntermediateDirectories: true)
        for nombre in try fm.contentsOfDirectory(atPath: carpeta.path) where Semilla.esSuya(nombre) && !Base.esSuya(nombre) {
            try fm.removeItem(at: carpeta.appendingPathComponent(nombre))
        }
        for pieza in piezas(raiz) {
            let sitio = carpeta.appendingPathComponent(pieza.ruta)
            switch pieza.clase {
            case .carpeta: try fm.createDirectory(at: sitio, withIntermediateDirectories: true)
            case .enlace(let destino): try fm.createSymbolicLink(atPath: sitio.path, withDestinationPath: destino)
            case .archivo, .texto: try contenido(pieza, raiz).write(to: sitio)
            }
        }
        try JSONEncoder().encode(Manifiesto(self, raiz)).write(to: carpeta.appendingPathComponent(Manifiesto.archivo), options: .atomic)
    }
}
