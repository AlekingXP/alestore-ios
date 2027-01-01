#if canImport(CryptoKit)
import CryptoKit
#endif
import Foundation

/// Lo que tiene que haber en una raíz, con el SHA-256 de cada archivo. Se guarda junto a los datos y viaja con ellos en un respaldo.
struct Manifiesto: Codable, Equatable {
    struct Ficha: Codable, Equatable {
        var clase: String
        var bytes = 0
        var sha256: String?
        var destino: String?
    }

    static let archivo = ".semilla manifiesto.json"
    var semilla: Semilla
    var fichas: [String: Ficha]

    /// El que corresponde a una semilla, sin mirar el disco.
    init(_ semilla: Semilla, _ raiz: Raiz) {
        self.semilla = semilla
        self.fichas = semilla.piezas(raiz).reduce(into: [:]) { sale, pieza in
            switch pieza.clase {
            case .carpeta: sale[pieza.ruta] = Ficha(clase: "carpeta")
            case .enlace(let destino): sale[pieza.ruta] = Ficha(clase: "enlace", destino: destino)
            case .archivo, .texto:
                let x = semilla.contenido(pieza, raiz)
                sale[pieza.ruta] = Ficha(clase: "archivo", bytes: x.count, sha256: SHA256.hash(data: x).enHexadecimal)
            }
        }
    }

    /// Lo que de verdad hay en el disco, con lo oculto y sin seguir los enlaces.
    static func mirar(_ carpeta: URL) -> [String: Ficha] {
        var sale: [String: Ficha] = [:]
        func entra(_ ruta: String) {
            let nombres = (try? FileManager.default.contentsOfDirectory(atPath: carpeta.appendingPathComponent(ruta).path)) ?? []
            for nombre in nombres where !ruta.isEmpty || (Semilla.esSuya(nombre) && nombre != archivo && !Base.esSuya(nombre)) {
                let suya = ruta.isEmpty ? nombre : ruta + "/" + nombre
                let sitio = carpeta.appendingPathComponent(suya)
                switch (try? FileManager.default.attributesOfItem(atPath: sitio.path))?[.type] as? FileAttributeType {
                case .typeDirectory?:
                    sale[suya] = Ficha(clase: "carpeta")
                    entra(suya)
                case .typeSymbolicLink?:
                    sale[suya] = Ficha(clase: "enlace", destino: try? FileManager.default.destinationOfSymbolicLink(atPath: sitio.path))
                default:
                    let x = try? resumen(sitio)
                    sale[suya] = Ficha(clase: x == nil ? "ilegible" : "archivo", bytes: x?.bytes ?? 0, sha256: x?.sha256)
                }
            }
        }
        entra("")
        return sale
    }

    /// Por trozos: el widget tiene muy poca memoria.
    static func resumen(_ sitio: URL) throws -> (sha256: String, bytes: Int) {
        let f = try FileHandle(forReadingFrom: sitio)
        defer { try? f.close() }
        var (h, n) = (SHA256(), 0)
        while let x = try f.read(upToCount: 1 << 18), !x.isEmpty {
            h.update(data: x)
            n += x.count
        }
        return (h.finalize().enHexadecimal, n)
    }
}

extension Sequence where Element == UInt8 {
    var enHexadecimal: String { map { String(format: "%02x", $0) }.joined() }
}

/// Qué se encontró al comprobar una raíz contra su manifiesto.
struct Revision: Codable, Equatable {
    var raiz: Raiz
    /// La generación de los datos que hay. Nada si no hay manifiesto o no se puede leer.
    var generacion: Int?
    var miradas = 0
    var faltan: [String] = []
    var cambiaron: [String] = []
    /// Cosas de otra generación que tenían que haberse ido: es lo que deja una restauración que mezcla en vez de reemplazar.
    var sobran: [String] = []

    var bien: Bool { generacion != nil && faltan.isEmpty && cambiaron.isEmpty && sobran.isEmpty }

    /// Recalcula el resumen de cada archivo y lo compara con el manifiesto, y el manifiesto con lo que dice su semilla: uno cambiado a mano se nota.
    /// `conSemilla` rehace los archivos en memoria, y a un widget eso no le cabe.
    init(_ raiz: Raiz, en carpeta: URL, base: Base.Lectura?, preferencia: String?, conSemilla: Bool = true) {
        self.raiz = raiz
        let guardado = (try? Data(contentsOf: carpeta.appendingPathComponent(Manifiesto.archivo))).flatMap { try? JSONDecoder().decode(Manifiesto.self, from: $0) }
        let hay = Manifiesto.mirar(carpeta)
        miradas = hay.count
        guard let guardado = guardado else {
            faltan = ["el manifiesto"] + (hay.isEmpty ? ["todo lo demás"] : [])
            return
        }
        generacion = guardado.semilla.generacion
        if conSemilla, guardado != Manifiesto(guardado.semilla, raiz) { cambiaron.append("el manifiesto") }
        for (ruta, ficha) in guardado.fichas {
            if let x = hay[ruta] { if x != ficha { cambiaron.append(ruta) } } else { faltan.append(ruta) }
        }
        sobran = hay.keys.filter { guardado.fichas[$0] == nil }.sorted()
        if raiz != .documentos {
            anota("la base de datos", base.map { $0 == Base.esperada(guardado.semilla) }, base.map { "tiene \($0.filas) filas de \(Base.filas)" })
            anota("el valor de UserDefaults", preferencia.map { $0 == guardado.semilla.valor(raiz.rawValue) }, nil)
        }
        faltan.sort()
        cambiaron.sort()
    }

    private mutating func anota(_ que: String, _ igual: Bool?, _ detalle: String?) {
        miradas += igual == nil ? 0 : 1
        switch igual {
        case nil: faltan.append(que)
        case false?: cambiaron.append(detalle.map { que + ", que " + $0 } ?? que)
        case true?: break
        }
    }
}
