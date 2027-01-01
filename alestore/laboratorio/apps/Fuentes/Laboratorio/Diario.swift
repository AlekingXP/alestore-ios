import Foundation

/// Lo que se ve al abrir la app, antes de sacar ninguna conclusión. En un iPhone lo dice el sistema; en Linux, la prueba.
struct Vista: Codable, Equatable {
    var ahora: Date
    var version: String
    /// La carpeta donde iOS puso la app. Es otra cada vez que se instala, también encima de sí misma.
    var paquete: String
    /// El número que el disco le dio a la carpeta de sus datos. Solo es otro si la app se quitó y se volvió a instalar.
    var casa: UInt64?
    /// Cuándo arrancó el iPhone y, si iOS lo deja leer, el identificador de ese arranque.
    var arranque: Date?
    var sesion: String?
    /// Cuándo vence el perfil que la app lleva dentro.
    var vence: Date?
    var grupo: String?

    /// La hora de arranque se calcula restando, y se mueve un poco cuando iOS ajusta el reloj: dos minutos no son otro arranque.
    func esOtroArranque(que antes: Vista) -> Bool {
        if let a = sesion, let b = antes.sesion { return a != b }
        guard let a = arranque, let b = antes.arranque else { return false }
        return abs(a.timeIntervalSince(b)) > 120
    }
}

/// Lo que le ha ido pasando a la app. Hay dos copias: una con los datos, que vuelve atrás si se restaura un respaldo, y otra en el llavero, que no entra en
/// ningún respaldo. Si no dicen lo mismo, los datos volvieron de un respaldo más viejo que lo último que pasó.
struct Diario: Codable, Equatable {
    enum Que: String, Codable, CaseIterable {
        case primera, apertura, reinicio, renovacion, instalacion, reactivacion, restauracion, sinDatos, otroGrupo, cambio

        var nombre: String {
            switch self {
            case .primera: return "Se abrió por primera vez"
            case .apertura: return "Se abrió"
            case .reinicio: return "Se reinició el iPhone"
            case .renovacion: return "Se renovó la firma"
            case .instalacion: return "Se instaló encima"
            case .reactivacion: return "Se quitó y se instaló otra vez"
            case .restauracion: return "Se restauró un respaldo"
            case .sinDatos: return "Volvió sin sus datos"
            case .otroGrupo: return "Cambió la carpeta compartida"
            case .cambio: return "Se cambiaron los datos"
            }
        }
    }

    struct Hecho: Codable, Equatable, Identifiable {
        var id: Int
        var que: Que
        var cuando: Date
        /// Cómo estaban los datos después. Nada si todavía no se han comprobado.
        var datos: Bool?
        /// Solo en una restauración: si entre el respaldo y ella se cambiaron los datos. Sin eso, que estén bien no demuestra que hayan vuelto.
        var habiaCambios: Bool?
        /// Solo al activar: si lo que volvió era más viejo que lo último.
        var perdio: Bool?
        var nota = ""
    }

    static let tope = 200
    var semilla: Semilla
    var hechos: [Hecho] = []
    /// Cuántas veces ha pasado cada cosa, también las que ya no caben en la lista.
    var cuentas: [String: Int] = [:]
    var ultima: Vista?
    /// El número que el disco le dio a un archivo testigo. Una copia tiene otro: así se sabe que los datos volvieron de un respaldo.
    var testigo: UInt64?
    /// El vencimiento del que ya se contó que la app sigue abriendo pasada su fecha.
    var vencidoContado: Date?

    var ultimoId: Int { hechos.last?.id ?? 0 }

    mutating func anota(_ que: Que, _ cuando: Date, nota: String = "", habiaCambios: Bool? = nil, perdio: Bool? = nil) {
        hechos.append(Hecho(id: ultimoId + 1, que: que, cuando: cuando, habiaCambios: habiaCambios, perdio: perdio, nota: nota))
        cuentas[que.rawValue, default: 0] += 1
        if hechos.count > Diario.tope { hechos.removeFirst(hechos.count - Diario.tope) }
    }

    /// Apunta cómo estaban los datos en todo lo que se acaba de descubrir.
    mutating func cierra(desde id: Int, datos: Bool) {
        for i in hechos.indices where hechos[i].id > id { hechos[i].datos = datos && hechos[i].perdio != true }
    }

    /// La última vez que se abrió sin que hubiera pasado nada más: ni reinicio, ni instalación, ni respaldo.
    var soloSeCerro: Hecho? {
        hechos.last { x in x.que == .apertura && !hechos.contains { $0.cuando == x.cuando && ![.apertura, .renovacion].contains($0.que) } }
    }
}

extension Diario {
    /// Qué pasó desde la última vez, comparando el diario que hay con los datos, el del llavero y lo que se ve ahora. Devuelve el diario ya al día y el
    /// último hecho que ya se sabía. `testigo` es el número del archivo testigo, si está.
    static func alAbrir(datos: Diario?, llavero: Diario?, ahora: Vista, testigo: UInt64?) -> (diario: Diario, sabido: Int) {
        guard let datos = datos else {
            guard var d = llavero, let antes = d.ultima else {
                var d = Diario(semilla: .nueva())
                d.anota(.primera, ahora.ahora)
                d.ultima = ahora
                return (d, 0)
            }
            // el llavero la recuerda y sus datos no están
            let sabido = d.ultimoId
            d.anota(.sinDatos, ahora.ahora, nota: "La app volvió vacía. Si la borraste tú, es lo normal. Si la activaste desde AleStore, su respaldo no volvió.")
            d.loQueCambio(desde: antes, a: ahora)
            return (d, sabido)
        }

        // Después de «Empezar de nuevo» la semilla es otra. Si vuelven unos datos de antes, los dos historiales no se pueden juntar: manda el que vino.
        let deOtraSemilla = llavero.map { $0.semilla.numero != datos.semilla.numero } ?? false
        // si son de la misma, el más largo de los dos: después de restaurar, el que vino con los datos no sabe lo que pasó más tarde
        var d = !deOtraSemilla && (llavero?.ultimoId ?? 0) > datos.ultimoId ? llavero! : datos
        let sabido = d.ultimoId
        let antes = (deOtraSemilla ? llavero?.ultima : d.ultima) ?? ahora
        let esViejo = datos.ultimoId < sabido || deOtraSemilla
        let esCopia = testigo != nil && datos.testigo != nil && testigo != datos.testigo
        let seQuito = antes.casa != nil && ahora.casa != nil && antes.casa != ahora.casa
        d.semilla = datos.semilla

        if esViejo || esCopia {
            let cambios = llavero == nil ? nil : deOtraSemilla || d.hechos.contains { $0.id > datos.ultimoId && $0.que == .cambio }
            if seQuito {
                // al desactivar se guarda lo último: si lo que vuelve es más viejo, algo se perdió
                d.anota(.reactivacion, ahora.ahora, nota: esViejo ? "Lo que volvió es de antes de lo último que hiciste con ella: su respaldo no se había puesto al día." : "Se quitó, se instaló otra vez y volvió su respaldo.", perdio: esViejo)
            } else {
                let sinDemostrar = " No se habían cambiado desde el respaldo, así que no demuestra que volvieran."
                d.anota(.restauracion, ahora.ahora, nota: "Volvieron los datos de la generación \(datos.semilla.generacion)." + (cambios == true ? "" : cambios == nil ? " El llavero no contesta, y sin él no se sabe si se habían cambiado." : sinDemostrar), habiaCambios: cambios)
            }
        } else if antes.paquete != ahora.paquete {
            d.anota(.instalacion, ahora.ahora, nota: antes.version == ahora.version ? "Se instaló encima, con los datos en su sitio." : "Se instaló encima: de la versión \(antes.version) a la \(ahora.version).")
        }
        d.loQueCambio(desde: antes, a: ahora)
        return (d, sabido)
    }

    private mutating func loQueCambio(desde antes: Vista, a ahora: Vista) {
        if let vence = ahora.vence {
            if let suyo = antes.vence, vence != suyo {
                // al restaurar o activar también se firma otra vez: eso no demuestra que renovar ande
                let porOtraCosa = hechos.last.map { $0.cuando == ahora.ahora && [.restauracion, .reactivacion, .sinDatos].contains($0.que) } ?? false
                if !porOtraCosa { anota(.renovacion, ahora.ahora, nota: "El perfil vencía el \(Diario.dia(suyo)) y ahora vence el \(Diario.dia(vence)).") }
            } else if ahora.ahora > vence, vencidoContado != vence {
                // renovar sin reinstalar no toca el perfil de dentro: que abra ya vencido es la única señal
                anota(.renovacion, ahora.ahora, nota: "Su perfil venció el \(Diario.dia(vence)) y la app sigue abriendo: se renovó sin instalarla otra vez.")
                vencidoContado = vence
            }
        }
        if let suyo = antes.grupo, ahora.grupo != suyo {
            let dice = ahora.grupo.map { "La carpeta compartida es otra: antes «\(suyo)» y ahora «\($0)». Lo que había en la primera no se ve." }
            anota(.otroGrupo, ahora.ahora, nota: dice ?? "La carpeta compartida «\(suyo)» ya no abre: esta firma no la trae.")
        }
        if ahora.esOtroArranque(que: antes) { anota(.reinicio, ahora.ahora, nota: "El iPhone se apagó y volvió a encenderse.") }
        anota(.apertura, ahora.ahora)
        ultima = ahora
    }

    static func dia(_ x: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "es")
        f.dateFormat = "d 'de' MMMM 'a las' HH:mm"
        return f.string(from: x)
    }
}
