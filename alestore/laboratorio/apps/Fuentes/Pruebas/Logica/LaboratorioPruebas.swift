import Foundation
import Testing
@testable import Laboratorio

@Suite struct LaboratorioPruebas {
    @Test func alEmpezarSiembraYTodoCuadra() throws {
        let t = try Telefono()
        try t.abrir()
        #expect(t.hechos == [.primera])
        #expect(t.app.revisiones.map { $0.raiz } == [.documentos, .biblioteca, .grupo])
        #expect(t.enteros)
        // 12 piezas en cada raíz, y en las dos últimas además la base y el valor de UserDefaults
        #expect(t.app.revisiones.map { $0.miradas } == [12, 14, 14])
        #expect(t.estado(.datos) == .bien)
        for x in [Prueba.cierre, .reinicio, .renovacion, .respaldo, .desactivar] { #expect(t.estado(x) == .falta, "\(x)") }
        // lo que se pidió que hubiera
        let hay = Manifiesto.mirar(t.documentos)
        #expect(hay[".semilla oculta.txt"]?.clase == "archivo")
        #expect(hay["semilla vacía.dat"]?.bytes == 0)
        #expect(hay["semilla de Año Nuevo, café y ñandú.txt"] != nil)
        #expect(hay["semilla grande.bin"]?.bytes == 5 << 20)
        #expect(hay[".semilla en carpeta oculta/más adentro/.también oculto"]?.bytes == 700)
        #expect(hay["semilla enlace"]?.destino == "semilla.txt")
        #expect(FileManager.default.fileExists(atPath: t.biblioteca.appendingPathComponent("Application Support/semilla.sqlite-wal").path))
        #expect(!FileManager.default.fileExists(atPath: t.documentos.appendingPathComponent("semilla.sqlite").path))
    }

    @Test func cerrarReiniciarYRenovar() throws {
        let t = try Telefono()
        try t.abrir()
        try t.abrir()
        #expect(t.hechos == [.primera, .apertura])
        #expect(t.estado(.cierre) == .bien)
        #expect(t.estado(.reinicio) == .falta)

        t.reiniciar()
        try t.abrir()
        #expect(t.hechos.suffix(2) == [.reinicio, .apertura])
        #expect(t.estado(.reinicio) == .bien)

        t.vence = t.vence! + 7 * 86400
        try t.abrir()
        #expect(t.hechos.suffix(2) == [.renovacion, .apertura])
        #expect(t.estado(.renovacion) == .bien)
        try t.abrir()
        #expect(t.hechos.last == .apertura && t.hechos.dropLast().last == .apertura)
    }

    /// AleStore renueva poniendo solo el perfil nuevo: dentro de la app sigue el viejo.
    @Test func renovadaSinReinstalarSeNotaAlVencer() throws {
        let t = try Telefono()
        try t.abrir()
        t.hora = t.vence! + 3600
        try t.abrir()
        #expect(t.hechos.contains(.renovacion))
        #expect(t.detalle(.renovacion).contains("sigue abriendo"))
        // se cuenta una vez, no en cada apertura
        try t.abrir()
        #expect(t.hechos.filter { $0 == .renovacion }.count == 1)
    }

    /// Al activar o restaurar, AleStore firma otra vez y el perfil es otro. Eso no demuestra que renovar ande.
    @Test func firmarOtraVezPorUnRespaldoNoEsRenovar() throws {
        let t = try Telefono()
        try t.abrir()
        let respaldo = try t.respaldar()
        try t.quitar()
        try t.restaurar(respaldo)
        t.instalar()
        t.vence! += 86400
        t.reiniciar()
        try t.abrir()
        #expect(t.hechos == [.primera, .reactivacion, .reinicio, .apertura])
        #expect(t.estado(.desactivar) == .bien && t.estado(.renovacion) == .falta)
        // firmarla otra vez, sin respaldo por medio, sí
        t.instalar()
        t.vence! += 86400
        try t.abrir()
        #expect(t.hechos.suffix(3) == [.instalacion, .renovacion, .apertura])
        #expect(t.estado(.renovacion) == .bien)
    }

    @Test func elRelojQueSeAjustaNoEsOtroArranque() throws {
        let t = try Telefono()
        try t.abrir()
        t.arranque += 40
        try t.abrir()
        #expect(!t.hechos.contains(.reinicio))
        // con el identificador del arranque manda él, diga lo que diga la hora
        t.sesion = "A"
        try t.abrir()
        t.arranque += 9000
        try t.abrir()
        #expect(!t.hechos.contains(.reinicio))
        t.sesion = "B"
        try t.abrir()
        #expect(t.hechos.contains(.reinicio))
    }

    @Test func respaldarSinRestaurarNoDemuestraNada() throws {
        let t = try Telefono()
        try t.abrir()
        _ = try t.respaldar()
        t.instalar()
        try t.abrir()
        #expect(t.hechos == [.primera, .instalacion, .apertura])
        #expect(t.estado(.respaldo) == .falta && t.estado(.desactivar) == .falta)
    }

    @Test func respaldarCambiarYRestaurar() throws {
        let t = try Telefono()
        try t.abrir()
        let respaldo = try t.respaldar()
        t.instalar()
        try t.abrir()
        try t.app.cambiar()
        #expect(t.app.diario.semilla.generacion == 2)
        #expect(t.enteros)

        try t.restaurar(respaldo)
        t.instalar()
        try t.abrir()
        #expect(t.app.diario.semilla.generacion == 1)
        #expect(t.enteros)
        #expect(t.hechos.contains(.restauracion) && t.hechos.contains(.cambio), "el historial de después del respaldo se conserva")
        #expect(t.estado(.respaldo) == .bien)
        #expect(t.estado(.desactivar) == .falta)
        // y no se repite al abrirla otra vez
        try t.abrir()
        #expect(t.hechos.filter { $0 == .restauracion }.count == 1)
        #expect(t.estado(.respaldo) == .bien)
    }

    @Test func restaurarSinHaberCambiadoNadaNoBasta() throws {
        let t = try Telefono()
        try t.abrir()
        let respaldo = try t.respaldar()
        try t.abrir()
        try t.restaurar(respaldo)
        try t.abrir()
        #expect(t.hechos.contains(.restauracion))
        #expect(t.estado(.respaldo) == .falta)
        #expect(t.detalle(.respaldo).contains("no demuestra"))
    }

    /// Lo que un respaldo descuidado pierde tiene que salir con su nombre.
    @Test(arguments: [(Telefono.Descuido.saltaOcultos, "el manifiesto"), (.dejaElWAL, "40 filas de 60"), (.sinPreferencias, "UserDefaults")])
    func unRespaldoDescuidadoSeNota(_ descuido: Telefono.Descuido, _ dice: String) throws {
        let t = try Telefono()
        try t.abrir()
        let respaldo = try t.respaldar(descuido)
        try t.app.cambiar()
        try t.restaurar(respaldo)
        try t.abrir()
        #expect(!t.enteros)
        #expect(t.dicen(dice), "\(t.app.revisiones)")
        #expect(t.estado(.respaldo) == .mal)
        #expect(t.estado(.datos) == .mal)
    }

    @Test func restaurarEncimaDejaMezclaYSeNota() throws {
        let t = try Telefono()
        try t.abrir()
        let respaldo = try t.respaldar()
        try t.app.cambiar()
        try t.restaurar(respaldo, encima: true)
        try t.abrir()
        #expect(t.app.revisiones.contains { $0.sobran == ["semilla de la generación 2.txt"] }, "\(t.app.revisiones)")
        #expect(t.estado(.respaldo) == .mal)
    }

    @Test func siUnaRaizNoVuelveSeNota() throws {
        let t = try Telefono()
        try t.abrir()
        let respaldo = try t.respaldar(.seSaltaElGrupo)
        try t.app.cambiar()
        try t.restaurar(respaldo)
        try t.abrir()
        #expect(t.dicen("la generación: es la 2"), "\(t.app.revisiones)")
        #expect(t.estado(.respaldo) == .mal)
    }

    @Test func desactivarYActivar() throws {
        let t = try Telefono()
        try t.abrir()
        let respaldo = try t.respaldar()
        try t.quitar()
        try t.restaurar(respaldo)
        t.instalar()
        try t.abrir()
        #expect(t.hechos == [.primera, .reactivacion, .apertura])
        #expect(t.enteros)
        #expect(t.estado(.desactivar) == .bien)
        #expect(t.estado(.respaldo) == .falta)
    }

    @Test func activarConUnRespaldoViejoEsPerderAlgo() throws {
        let t = try Telefono()
        try t.abrir()
        let viejo = try t.respaldar()
        try t.app.cambiar()
        try t.quitar()
        try t.restaurar(viejo)
        t.instalar()
        try t.abrir()
        #expect(t.enteros, "los datos viejos están enteros")
        #expect(t.estado(.desactivar) == .mal, "pero no son los últimos")
    }

    @Test func activarSinDatosSeNotaYSigueSirviendo() throws {
        let t = try Telefono()
        try t.abrir()
        try t.quitar()
        t.instalar()
        try t.abrir()
        #expect(t.hechos == [.primera, .sinDatos, .apertura])
        #expect(t.estado(.desactivar) == .mal)
        #expect(t.estado(.datos) == .bien, "se sembró otra vez")
        #expect(t.app.diario.semilla.generacion == 2)
        try t.abrir()
        #expect(t.estado(.cierre) == .bien && t.estado(.desactivar) == .mal)
    }

    @Test func unArchivoCambiadoABorradoOAgregado() throws {
        let t = try Telefono()
        try t.abrir()
        try Data("otra cosa".utf8).write(to: t.documentos.appendingPathComponent(".semilla oculta.txt"))
        try FileManager.default.removeItem(at: t.biblioteca.appendingPathComponent("semilla enlace"))
        try Data().write(to: t.carpetaDelGrupo(t.grupo!).appendingPathComponent("semilla que nadie puso"))
        t.app.comprobar()
        #expect(t.app.revisiones[0].cambiaron == [".semilla oculta.txt"])
        #expect(t.app.revisiones[1].faltan == ["semilla enlace"])
        #expect(t.app.revisiones[2].sobran == ["semilla que nadie puso"])
        #expect(t.estado(.datos) == .mal)
        try t.abrir()
        #expect(t.estado(.cierre) == .mal)
    }

    @Test func unManifiestoCambiadoAManoSeNota() throws {
        let t = try Telefono()
        try t.abrir()
        let (archivo, manifiesto) = (t.documentos.appendingPathComponent("semilla.txt"), t.documentos.appendingPathComponent(Manifiesto.archivo))
        try Data("puesto a mano".utf8).write(to: archivo)
        var m = try JSONDecoder().decode(Manifiesto.self, from: Data(contentsOf: manifiesto))
        m.fichas["semilla.txt"] = Manifiesto.mirar(t.documentos)["semilla.txt"]
        try JSONEncoder().encode(m).write(to: manifiesto)
        t.app.comprobar()
        #expect(t.app.revisiones[0].cambiaron == ["el manifiesto"])
    }

    @Test func sinGrupoSeDiceYLoDemasSigue() throws {
        let t = try Telefono()
        t.grupo = nil
        try t.abrir()
        #expect(t.app.revisiones.map { $0.raiz } == [.documentos, .biblioteca])
        #expect(t.estado(.grupo) == .mal && t.estado(.datos) == .bien)
        // si otra firma sí lo da, se siembra y no cuenta como una pérdida
        t.grupo = "group.com.ejemplo.alestoreprueba"
        t.instalar()
        try t.abrir()
        #expect(t.app.revisiones.count == 3 && t.enteros)
        #expect(t.estado(.cierre) != .mal)
    }

    @Test func otroNombreDeGrupoQuedaDicho() throws {
        let t = try Telefono()
        try t.abrir()
        t.grupo = "group.com.ejemplo.alestoreprueba.ABCDE12345"
        t.instalar()
        try t.abrir()
        #expect(t.hechos.contains(.otroGrupo))
        #expect(t.enteros)
    }

    @Test func sinLlaveroSeSigueSabiendoLoPrincipal() throws {
        let t = try Telefono()
        t.llavero.contesta = false
        try t.abrir()
        #expect(t.app.llavero != nil)
        let respaldo = try t.respaldar()
        try t.app.cambiar()
        try t.restaurar(respaldo)
        try t.abrir()
        #expect(t.hechos.contains(.restauracion))
        #expect(t.estado(.respaldo) == .falta, "sin él no se sabe si se habían cambiado")
        let otro = try t.respaldar()
        try t.quitar()
        try t.restaurar(otro)
        t.instalar()
        try t.abrir()
        #expect(t.estado(.desactivar) == .bien)
    }

    @Test func empezarDeNuevoOlvidaTodo() throws {
        let t = try Telefono()
        try t.abrir()
        try t.app.cambiar()
        try t.abrir()
        try t.app.empezarDeNuevo()
        #expect(t.hechos == [.primera])
        #expect(t.app.diario.semilla.generacion == 1 && t.enteros)
    }

    @Test func elWidgetTieneQueLeerLoMismo() throws {
        let t = try Telefono()
        try t.abrir()
        let dice = { (x: (Int, Bool?)?) in t.app.veredictos(Alrededor(grupo: "g", esElDelCodigo: true, contador: 3, widget: x.map { ($0.0, $0.1, t.hora + 5) })).first { $0.id == .widget }!.estado }
        #expect(dice(nil) == .falta)
        #expect(dice((2, true)) == .falta)
        #expect(dice((3, true)) == .bien)
        #expect(dice((3, nil)) == .bien)
        #expect(dice((3, false)) == .mal)
        // lo vio dañado, pero antes de que los datos cambiaran
        t.hora += 60
        try t.app.cambiar()
        t.hora -= 30
        #expect(dice((3, false)) == .bien)
    }

    @Test func siElGrupoSePierdeSeDice() throws {
        let t = try Telefono()
        try t.abrir()
        t.grupo = nil
        t.instalar()
        try t.abrir()
        #expect(t.hechos.contains(.otroGrupo))
        #expect(t.app.diario.hechos.first { $0.que == .otroGrupo }?.nota.contains("ya no abre") == true)
        #expect(t.estado(.grupo) == .mal && t.enteros)
    }

    @Test func restaurarUnoDeAntesDeEmpezarDeNuevo() throws {
        let t = try Telefono()
        try t.abrir()
        try t.app.cambiar()
        let viejo = try t.respaldar()
        try t.app.empezarDeNuevo()
        let nueva = t.app.diario.semilla
        try t.restaurar(viejo)
        try t.abrir()
        #expect(t.app.diario.semilla.numero != nueva.numero && t.app.diario.semilla.generacion == 2 && t.enteros)
        #expect(t.hechos.contains(.restauracion) && t.estado(.respaldo) == .bien)
    }

    @Test func elLlaveroQueCambiaSeNota() throws {
        let t = try Telefono()
        try t.abrir()
        #expect(t.app.llavero == nil)
        t.llavero.cosas["valor"] = Data("otra cosa".utf8)
        t.app.comprobar()
        #expect(t.app.llavero != nil)
        try t.abrir()
        #expect(t.app.llavero == nil, "al abrir se pone al día")
    }

    @Test func enUnSimuladorLaFirmaNoSeDaPorBuena() throws {
        let t = try Telefono()
        try t.abrir()
        #expect(t.app.veredictos(Alrededor(esSimulador: true)).first { $0.id == .firma }!.estado == .falta)
    }

    @Test func elHistorialNoCreceSinFin() throws {
        var d = Diario(semilla: Semilla(numero: 1))
        for i in 0..<(Diario.tope + 50) { d.anota(.apertura, Date(timeIntervalSince1970: Double(i))) }
        #expect(d.hechos.count == Diario.tope && d.ultimoId == Diario.tope + 50)
    }
}

@Suite struct PiezasPruebas {
    @Test func laBaseDejaFilasEnElWALYLeerlaNoLasMueve() throws {
        let sitio = FileManager.default.temporaryDirectory.appendingPathComponent("base-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: sitio, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: sitio) }
        let (base, wal) = (sitio.appendingPathComponent(Base.archivo), sitio.appendingPathComponent(Base.archivo + "-wal"))
        for generacion in 1...2 {
            let s = Semilla(numero: 7, generacion: generacion)
            try Base.sembrar(s, en: sitio)
            let antes = (try Data(contentsOf: base), try Data(contentsOf: wal))
            #expect(!antes.1.isEmpty)
            for _ in 0..<3 { #expect(Base.leer(en: sitio) == Base.esperada(s)) }
            #expect(try Data(contentsOf: base) == antes.0 && Data(contentsOf: wal) == antes.1)
        }
        try FileManager.default.removeItem(at: wal)
        #expect(Base.leer(en: sitio)?.filas == 40)
        try Data("esto no es una base".utf8).write(to: base)
        #expect(Base.leer(en: sitio) == nil)
    }

    @Test func elSHA256DeLinuxEsElDeVerdad() {
        #expect(SHA256.hash(data: Data()).enHexadecimal == "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
        #expect(SHA256.hash(data: Data("abc".utf8)).enHexadecimal == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        #expect(SHA256.hash(data: Data(repeating: 0x61, count: 1_000_000)).enHexadecimal == "cdc76e5c9914fb9281a1c7e284d73e67f1809a48a497200e046d39ccc7112cd0")
        // por trozos da lo mismo que de una vez
        var h = SHA256()
        for n in [1, 63, 64, 65, 807] { h.update(data: Data(repeating: 0x61, count: n)) }
        #expect(h.finalize().enHexadecimal == SHA256.hash(data: Data(repeating: 0x61, count: 1000)).enHexadecimal)
    }

    @Test func laMismaSemillaDaSiempreLoMismo() {
        let s = Semilla(numero: 7)
        #expect(s.bytes("x", 700) == Semilla(numero: 7).bytes("x", 700))
        #expect(s.bytes("x", 700) != Semilla(numero: 7, generacion: 2).bytes("x", 700))
        #expect(s.bytes("x", 700) != s.bytes("y", 700))
        // Si estos valores cambian, una app D ya instalada creería al actualizarla que sus datos se estropearon. Salieron de escribir lo mismo en Python.
        #expect(Manifiesto(s, .documentos).fichas["semilla grande.bin"]?.sha256 == "f1c5936c218b5d5ad242c5bde9e563ef7a971a942af682cb9c646551e2f269c4")
        #expect(Base.esperada(s).sha256 == "86102568639c4a51c74081134dfe824f200cc26c87bac2faa163771136443105")
    }
}

@Suite struct ResultadoPruebas {
    private func hacer(_ t: Telefono, grupo: String?) -> Resultado {
        Resultado(t.app, Alrededor(grupo: grupo, esElDelCodigo: false, contador: 3, widget: (3, true, t.hora)), hecho: t.hora, identificador: "com.ejemplo.alestoreprueba.d.ABCDE12345", version: "1.1 (2)",
                  aparato: .init(modelo: "iPhone16,2", ios: "26.2", simulador: false), perfil: .init(vence: t.vence, comodin: false, permisos: ["com.apple.security.application-groups"]))
    }

    @Test func seLeeYNoDiceDeQuienEs() throws {
        let t = try Telefono()
        t.grupo = "group.com.ejemplo.alestoreprueba.ABCDE12345"
        try t.abrir()
        t.grupo = "group.com.ejemplo.alestoreprueba.ZZZZZZZZZZ"
        try t.abrir()
        let datos = try hacer(t, grupo: t.grupo).json(sinEquipos: ["ZZZZZZZZZZ"])
        let texto = String(decoding: datos, as: UTF8.self)
        #expect(!texto.contains("ABCDE12345") && !texto.contains("ZZZZZZZZZZ"))
        #expect(texto.contains("group.com.ejemplo.alestoreprueba.EQUIPO") && texto.contains("com.ejemplo.alestoreprueba.d.EQUIPO"))
        // lo que sí hace falta para entenderlo sigue ahí
        let lee = JSONDecoder()
        lee.dateDecodingStrategy = .iso8601
        let x = try lee.decode(Resultado.self, from: datos)
        #expect(x.aparato.modelo == "iPhone16,2" && x.aparato.ios == "26.2" && x.formato == 1)
        #expect(x.pruebas.map { $0.id } == Prueba.allCases)
        #expect(x.resumen.values.reduce(0, +) == Prueba.allCases.count)
        #expect(x.datos.count == 3 && x.historial.count == t.app.diario.hechos.count)
        #expect(x.cuentas["otroGrupo"] == 1 && x.cuentas["apertura"] == 1)
        #expect(x.perfil?.permisos == ["com.apple.security.application-groups"])
    }

    @Test func loQueTieneFormaDePersonalSeVa() {
        let x = Resultado.limpio("a 00008110-000A1B2C3D4E5F60 b 3F2504E0-4F89-11D3-9A0C-0305E82C3301 c alguien@ejemplo.com d Q1W2E3R4T5 e com.apple.security.application-groups 2026-12-31T10:00:00Z iPhone16,2 semilla 123456789", [])
        #expect(x == "a APARATO b UUID c CORREO d EQUIPO e com.apple.security.application-groups 2026-12-31T10:00:00Z iPhone16,2 semilla 123456789")
    }
}
