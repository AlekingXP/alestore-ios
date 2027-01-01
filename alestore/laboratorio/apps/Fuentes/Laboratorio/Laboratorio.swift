import Foundation

/// Un sitio donde guardar valores sueltos: UserDefaults, el llavero o, en las pruebas, un diccionario.
protocol Cajon {
    func leer(_ clave: String) -> Data?
    /// Con nada, lo borra. Contesta si se pudo.
    @discardableResult func poner(_ clave: String, _ x: Data?) -> Bool
}

/// Lo que el laboratorio le pide al iPhone.
struct Sistema {
    var documentos: URL
    var biblioteca: URL
    /// La carpeta compartida, si la firma la da.
    var grupo: () -> URL?
    var preferencias: Cajon
    var preferenciasDelGrupo: () -> Cajon?
    var llavero: Cajon
    var vista: () -> Vista
    /// El número que el disco le dio a un archivo o a una carpeta. Una copia, aunque diga lo mismo, tiene otro.
    var numero: (URL) -> UInt64? = { ((try? FileManager.default.attributesOfItem(atPath: $0.path))?[.systemFileNumber] as? NSNumber)?.uint64Value }
}

/// Siembra los datos, los comprueba y lleva la cuenta de lo que le pasa a la app. No sabe nada de pantallas.
final class Laboratorio {
    private let sistema: Sistema
    private(set) var diario = Diario(semilla: Semilla(numero: 0))
    private(set) var revisiones: [Revision] = []
    /// Nada si el llavero contesta. Es la causa, dicha para quien mira la pantalla.
    private(set) var llavero: String?

    init(_ sistema: Sistema) { self.sistema = sistema }

    private var sitioDelDiario: URL { sistema.biblioteca.appendingPathComponent("Application Support/PruebaD/diario.json") }
    private var sitioDelTestigo: URL { sistema.biblioteca.appendingPathComponent("Application Support/PruebaD/testigo") }
    private var raices: [(raiz: Raiz, carpeta: URL)] {
        [(.documentos, sistema.documentos), (.biblioteca, sistema.biblioteca)] + (sistema.grupo().map { [(.grupo, $0)] } ?? [])
    }

    /// Al abrir la app: averigua qué pasó desde la última vez, comprueba los datos y lo apunta. Lo que falte por sembrar lo siembra.
    func abrir() throws {
        let leido = { (x: Data?) in x.flatMap { try? JSONDecoder().decode(Diario.self, from: $0) } }
        let (datos, llavero) = (leido(try? Data(contentsOf: sitioDelDiario)), leido(sistema.llavero.leer("diario")))
        let (nuevo, sabido) = Diario.alAbrir(datos: datos, llavero: llavero, ahora: sistema.vista(), testigo: sistema.numero(sitioDelTestigo))
        diario = nuevo

        // primero se mira y después se siembra: al revés, unos datos perdidos parecerían recién puestos
        let perdidos = datos == nil && llavero != nil
        if !perdidos { comprobar() }
        diario.cierra(desde: sabido, datos: perdidos ? false : loQueHabiaEstaBien(datos))
        if perdidos { diario.semilla.generacion += 1 }
        for (raiz, carpeta) in raices where perdidos || datos == nil || (raiz == .grupo && !estaSembrado(carpeta)) { try sembrar(raiz, en: carpeta) }
        comprobar()
        if datos == nil && !perdidos { diario.cierra(desde: sabido, datos: revisiones.allSatisfy(\.bien)) }
        try guardar()
    }

    /// Una carpeta compartida que aparece después de sembrar no es una pérdida: es que antes no había grupo, o que ahora es otro.
    private func loQueHabiaEstaBien(_ datos: Diario?) -> Bool {
        let grupoNuevo = datos?.ultima?.grupo == nil || datos?.ultima?.grupo != diario.ultima?.grupo
        return revisiones.allSatisfy { $0.bien || ($0.raiz == .grupo && grupoNuevo && $0.generacion == nil) }
    }

    private func estaSembrado(_ carpeta: URL) -> Bool { FileManager.default.fileExists(atPath: carpeta.appendingPathComponent(Manifiesto.archivo).path) }

    /// Recalcula todo lo sembrado y lo compara con su manifiesto.
    func comprobar() {
        revisiones = raices.map { raiz, carpeta in Laboratorio.revisar(raiz, en: carpeta, preferencias: raiz == .grupo ? sistema.preferenciasDelGrupo() : sistema.preferencias) }
        // todas tienen que ser de la misma generación: si no, un respaldo volvió a medias
        if let i = revisiones.indices.first(where: { revisiones[$0].generacion != nil && revisiones[$0].generacion != diario.semilla.generacion }) {
            revisiones[i].cambiaron.append("la generación: es la \(revisiones[i].generacion ?? 0) y tenía que ser la \(diario.semilla.generacion)")
        }
        switch sistema.llavero.leer("valor").map({ String(decoding: $0, as: UTF8.self) }) {
        case nil: llavero = "El llavero no tiene lo que se guardó en él. Pasa si la firma otro equipo o si la firma no trae el permiso."
        case diario.semilla.valor("llavero")?: llavero = nil
        default: llavero = "El llavero guarda otra cosa, no lo último que se puso en él."
        }
    }

    static func revisar(_ raiz: Raiz, en carpeta: URL, preferencias: Cajon?, conSemilla: Bool = true) -> Revision {
        let base = raiz == .documentos ? nil : Base.leer(en: Laboratorio.carpeta(deLaBase: raiz, carpeta))
        return Revision(raiz, en: carpeta, base: base, preferencia: preferencias?.leer("semilla").map { String(decoding: $0, as: UTF8.self) }, conSemilla: conSemilla)
    }

    private static func carpeta(deLaBase raiz: Raiz, _ carpeta: URL) -> URL { raiz == .biblioteca ? carpeta.appendingPathComponent("Application Support") : carpeta }

    private func sembrar(_ raiz: Raiz, en carpeta: URL) throws {
        try diario.semilla.sembrar(raiz, en: carpeta)
        guard raiz != .documentos else { return }
        let suya = Laboratorio.carpeta(deLaBase: raiz, carpeta)
        try FileManager.default.createDirectory(at: suya, withIntermediateDirectories: true)
        try Base.sembrar(diario.semilla, en: suya)
        (raiz == .grupo ? sistema.preferenciasDelGrupo() : sistema.preferencias)?.poner("semilla", Data(diario.semilla.valor(raiz.rawValue).utf8))
    }

    /// Cambia todo lo sembrado, para que se note si un respaldo de antes vuelve de verdad.
    func cambiar() throws {
        diario.semilla.generacion += 1
        diario.anota(.cambio, sistema.vista().ahora, nota: "Los datos pasaron a la generación \(diario.semilla.generacion).")
        for (raiz, carpeta) in raices { try sembrar(raiz, en: carpeta) }
        comprobar()
        diario.cierra(desde: diario.ultimoId - 1, datos: revisiones.allSatisfy(\.bien))
        try guardar()
    }

    /// Olvida el historial y siembra otra vez, como recién instalada.
    func empezarDeNuevo() throws {
        try? FileManager.default.removeItem(at: sitioDelDiario)
        sistema.llavero.poner("diario", nil)
        try abrir()
    }

    /// Las dos copias dicen lo mismo. La del llavero se escribe la última: si algo se corta en medio, la otra se ve como más nueva y no como una restauración.
    private func guardar() throws {
        try FileManager.default.createDirectory(at: sitioDelDiario.deletingLastPathComponent(), withIntermediateDirectories: true)
        if !FileManager.default.fileExists(atPath: sitioDelTestigo.path) { try Data("Se compara el número que le dio el disco.".utf8).write(to: sitioDelTestigo) }
        diario.testigo = sistema.numero(sitioDelTestigo)
        let x = try JSONEncoder().encode(diario)
        try x.write(to: sitioDelDiario, options: .atomic)
        let sePudo = sistema.llavero.poner("diario", x) && sistema.llavero.poner("valor", Data(diario.semilla.valor("llavero").utf8))
        llavero = sePudo ? nil : "El llavero no deja guardar nada con esta firma. Sin él no se sabe si un respaldo que vuelve es el último."
    }

    func veredictos(_ x: Alrededor) -> [Veredicto] { Veredicto.todos(diario, revisiones, x) }
}
