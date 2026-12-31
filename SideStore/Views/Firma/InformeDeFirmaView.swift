//
//  InformeDeFirmaView.swift
//  AleStore
//

import SwiftUI

/// Lo que pasó al firmar una app: cómo quedó, hasta dónde llegó, qué pidió, qué dio Apple y qué dijo el iPhone.
struct InformeDeFirmaView: View
{
    /// Lo que se comparte: un texto para leer y un JSON con todo.
    private struct Compartido: Identifiable
    {
        let id = UUID()
        let archivos: [URL]
    }

    let informe: Firma.Informe
    /// El último intento de esta app, si vino después de este informe y no llegó a instalarse.
    var intento: Firma.Informe?
    /// Este informe es el de un intento, no el de la app que hay en el iPhone.
    var esIntento = false
    /// Cierra la pantalla cuando se abre sola, encima de otra. Dentro de los ajustes se vuelve con el botón de siempre.
    var alCerrar: (() -> Void)?
    /// Vuelve a firmar la app con los grupos que su código nombra. `true`: la persona dijo que la app es suya, con sus nombres originales.
    var alFirmarOtraVez: ((_ gruposOriginales: Bool) -> Void)?

    @State private var paraCompartir: Compartido?
    @State private var preparando = false
    @State private var noSeCompartio = false
    @State private var preguntaSiEsSuya = false

    private var lectura: Firma.Lectura { Firma.Lectura(informe) }

    /// La pantalla lista para presentarla desde UIKit.
    static func pantalla(_ informe: Firma.Informe, intento: Firma.Informe? = nil, esIntento: Bool = false, alFirmarOtraVez: ((_ gruposOriginales: Bool) -> Void)? = nil) -> UIViewController
    {
        weak var suya: UIViewController?
        var vista = InformeDeFirmaView(informe: informe, intento: intento, esIntento: esIntento)
        vista.alCerrar = { suya?.dismiss(animated: true) }
        if let alFirmarOtraVez
        {
            vista.alFirmarOtraVez = { originales in suya?.dismiss(animated: true) { alFirmarOtraVez(originales) } }
        }
        let pantalla = UINavigationController(rootViewController: UIHostingController(rootView: vista))
        // el fondo es oscuro también en modo claro: sin esto, el título salía negro y «Listo», blanco sobre blanco
        pantalla.navigationBar.overrideUserInterfaceStyle = .dark
        pantalla.navigationBar.tintColor = .white
        suya = pantalla
        return pantalla
    }

    var body: some View
    {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                cabecera
                etapas
                if let intento { elIntento(intento) }
                if let parada = lectura.parada { laParada(parada) }
                loQueHayQueSaber
                grupos
                Group {
                    datos
                    capacidades
                    partes
                    permisos
                    archivos
                    elBotonDeCompartir
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 16)
            .padding(.bottom, 32)
        }
        .background(Color(uiColor: .settingsBackground).ignoresSafeArea())
        .navigationTitle(esIntento ? "Intento de firma" : "Informe de firma")
        #if !os(tvOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            // con su color puesto: iOS 27 no usa el de la barra y sobre el morado los pinta de negro
            ToolbarItem(placement: .navigationBarLeading) {
                if let alCerrar { SwiftUI.Button(action: alCerrar) { Text("Listo").foregroundColor(.white) } }
            }
            ToolbarItem(placement: .navigationBarTrailing) {
                SwiftUI.Button(action: compartir) { Image(systemName: "square.and.arrow.up").foregroundColor(.white) }
                    .disabled(preparando)
                    .accessibilityLabel(Text("Compartir el informe"))
            }
        }
        .alert("¿Esta app la hiciste tú?", isPresented: $preguntaSiEsSuya) {
            SwiftUI.Button("Sí, usar su nombre") { alFirmarOtraVez?(true) }
            SwiftUI.Button("Cancelar", role: .cancel) {}
        } message: {
            Text("Un grupo es de quien lo registra primero. Si la app es de otra persona, registrar su grupo le quita el nombre a su autor. Lo que la app ya compartía con su widget empieza de cero.")
        }
        .sheet(item: $paraCompartir) { ActivityViewController(items: $0.archivos) }
        .alert("No se pudo preparar el informe para compartirlo", isPresented: $noSeCompartio) {
            SwiftUI.Button("Listo", role: .cancel) {}
        } message: {
            Text("Puede que no quede espacio en el iPhone. Libera un poco y vuelve a intentarlo.")
        }
    }

    // MARK: Arriba

    private var cabecera: some View
    {
        VStack(alignment: .leading, spacing: 8) {
            Text(informe.app.nombre)
                .font(.title2.weight(.bold))
                .foregroundColor(.white)
                .accessibilityAddTraits(.isHeader)
            Text([informe.app.version, Firma.fecha(informe.cuando, conHora: true)].filter { !$0.isEmpty }.joined(separator: ", "))
                .font(.subheadline)
                .foregroundColor(.apoyo)
            if esIntento
            {
                Text("Es un intento que no llegó a instalarse. Si ya tenías la app, este no es su informe.")
                    .font(.subheadline)
                    .foregroundColor(.apoyo)
            }
            EstadoDeFirma(estado: informe.resumen)
                .padding(.top, 4)
            Text(lectura.estado.queEs)
                .font(.subheadline)
                .foregroundColor(.apoyo)
            if let caduca
            {
                Text(caduca)
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(lectura.vencida() ? EstadoDeFirma.color(.advertencias) : .white)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 16)
    }

    /// Hasta cuándo abre. Un intento no se instaló, y de un informe viejo con la fecha pasada no se sabe si se renovó después: esa va solo en los datos.
    private var caduca: String?
    {
        guard !esIntento, let dia = lectura.vence.map({ Firma.fecha($0) }) else { return nil }
        if !lectura.vencida() { return "Vence el \(dia)." }
        return informe.expira == nil ? nil : "Venció el \(dia). Renuévala desde «Mis apps»."
    }

    private var etapas: some View
    {
        SeccionDeFirma(titulo: "ETAPAS", nota: "Que la firma esté bien no quiere decir que la app abra. Eso se sabe al probarla en el iPhone.") {
            ForEach(Array(lectura.aLaVista.enumerated()), id: \.offset) { i, e in
                if i > 0 { RayaDeFirma() }
                HStack(alignment: .top, spacing: 12) {
                    IconoDeFirma(nombre: EstadoDeFirma.icono(EstadoDeFirma.como(e.si)), color: EstadoDeFirma.color(EstadoDeFirma.como(e.si)))
                    VStack(alignment: .leading, spacing: 2) {
                        FilaDeFirma {
                            Text(e.nombre)
                                .font(.headline)
                                .foregroundColor(.white)
                        } derecha: {
                            Text(e.respuesta)
                                .font(.subheadline)
                                .foregroundColor(EstadoDeFirma.color(EstadoDeFirma.como(e.si)))
                        }
                        Text(e.dice)
                            .font(.subheadline)
                            .foregroundColor(.apoyo)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .accessibilityElement(children: .combine)
            }
        }
    }

    /// Va junto a lo instalado y dice que es otra cosa.
    private func elIntento(_ x: Firma.Informe) -> some View
    {
        let suya = Firma.Lectura(x)
        return SeccionDeFirma(titulo: "ÚLTIMO INTENTO", nota: "El resto de esta pantalla es de la app que tienes instalada. El intento tiene su propio informe.") {
            VStack(alignment: .leading, spacing: 6) {
                EstadoDeFirma(estado: x.resumen)
                Text("El \(Firma.fecha(x.cuando, conHora: true)) se volvió a intentar, y no llegó a instalarse.")
                    .font(.subheadline)
                    .foregroundColor(.apoyo)
                if let que = suya.parada?.que ?? suya.avisos.first?.que
                {
                    Text(que)
                        .font(.headline)
                        .foregroundColor(.white)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(16)
            .accessibilityElement(children: .combine)

            RayaDeFirma()
            NavigationLink(destination: InformeDeFirmaView(informe: x, esIntento: true)) { OrdenDeFirma(texto: "Ver el informe del intento", lleva: true) }
        }
    }

    private func laParada(_ x: Firma.Lectura.Parada) -> some View
    {
        SeccionDeFirma(titulo: x.titulo) {
            VStack(alignment: .leading, spacing: 8) {
                Text(x.que)
                    .font(.headline)
                    .foregroundColor(.white)
                if !x.quien.isEmpty { conTitulo("De quién es: ", x.quien) }
                conTitulo("Qué hacer: ", x.queHacer)
                if let codigo = x.codigo { literal(codigo) }
                literal(x.mensaje)
                    .seleccionable()
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(16)
        }
    }

    private func conTitulo(_ titulo: String, _ texto: String) -> some View
    {
        (Text(titulo).fontWeight(.semibold) + Text(texto))
            .font(.subheadline)
            .foregroundColor(.apoyo)
    }

    /// Un código, un identificador o lo que dijo el sistema: con letra de ancho fijo, para copiarlo tal cual.
    private func literal(_ texto: String) -> some View
    {
        Text(texto)
            .font(.system(.footnote, design: .monospaced))
            .foregroundColor(.apoyo)
    }

    // MARK: Lo que hay que saber

    @ViewBuilder private var loQueHayQueSaber: some View
    {
        let avisos = lectura.avisos
        if !avisos.isEmpty
        {
            SeccionDeFirma(titulo: "LO QUE HAY QUE SABER") {
                ForEach(avisos) { aviso in
                    if aviso.id != avisos.first?.id { RayaDeFirma() }
                    fila(aviso)
                }
            }
        }
    }

    private func fila(_ x: Firma.Lectura.Aviso) -> some View
    {
        let como = EstadoDeFirma.como(x)
        return HStack(alignment: .top, spacing: 12) {
            IconoDeFirma(nombre: como.icono, color: como.color)
            VStack(alignment: .leading, spacing: 6) {
                Text(x.enPalabras)
                    .font(.footnote.weight(.semibold))
                    .foregroundColor(como.color)
                Text(x.que)
                    .font(.headline)
                    .foregroundColor(.white)
                ForEach(Array(x.detalles.enumerated()), id: \.offset) { _, detalle in
                    Text(detalle)
                        .font(.subheadline)
                        .foregroundColor(.apoyo)
                }
                conTitulo("De quién es: ", x.quien)
                conTitulo("Qué hacer: ", x.queHacer)
                literal(x.codigo)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .accessibilityElement(children: .combine)
    }

    // MARK: Grupos

    /// AleStore busca el suyo por el nombre que lleva su firma, así que en su propio informe no hay nada que decidir.
    private var puedeDecidir: Bool { alFirmarOtraVez != nil && !esIntento && !informe.app.identificadorFirmado.isAltStoreAppID }

    @ViewBuilder private var grupos: some View
    {
        let caminos = lectura.grupos
        let escritos = Set(informe.gruposEscritos.values.flatMap { $0 }).sorted()
        let conOtroNombre = caminos.contains { $0.nombre != nil }
        if !caminos.isEmpty || !escritos.isEmpty
        {
            SeccionDeFirma(titulo: "APP GROUPS", nota: notaDeGrupos(escritos: !escritos.isEmpty, conOtroNombre: conOtroNombre)) {
                if !escritos.isEmpty
                {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("La app nombra un grupo que no declara")
                            .font(.headline)
                            .foregroundColor(.white)
                        literal(escritos.joined(separator: "\n"))
                            .seleccionable()
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(16)
                }
                ForEach(Array(caminos.enumerated()), id: \.offset) { i, g in
                    if i > 0 || !escritos.isEmpty { RayaDeFirma() }
                    camino(g)
                }
                if !lectura.gruposAutorizados.isEmpty
                {
                    RayaDeFirma()
                    dato(Firma.Lectura.Dato(nombre: "El perfil autoriza", valor: lectura.gruposAutorizados.joined(separator: "\n"), literal: true))
                }
                if puedeDecidir, let alFirmarOtraVez
                {
                    if !escritos.isEmpty
                    {
                        RayaDeFirma()
                        SwiftUI.Button(action: { alFirmarOtraVez(false) }) { OrdenDeFirma(texto: "Añadir el grupo y volver a firmar") }
                    }
                    if !escritos.isEmpty || conOtroNombre
                    {
                        RayaDeFirma()
                        SwiftUI.Button(action: { preguntaSiEsSuya = true }) { OrdenDeFirma(texto: "La app es mía: usar el nombre original") }
                    }
                }
            }
        }
    }

    private func notaDeGrupos(escritos: Bool, conOtroNombre: Bool) -> String?
    {
        if escritos
        {
            return "Que el nombre esté escrito en su código es un indicio, no una prueba de que lo use. "
                + (puedeDecidir ? "Añádelo si sabes que la app lo necesita." : "Para añadirlo, mantén pulsada la app en «Mis apps» y abre su informe desde ahí.")
        }
        return conOtroNombre ? "Para iOS, con otro nombre es otro grupo. La app encuentra el suyo solo si lee el nombre desde su firma." : nil
    }

    private func camino(_ g: Firma.Lectura.Camino) -> some View
    {
        let como = EstadoDeFirma.como(g.pasos.contains { $0.si == false } ? false : g.quedo)
        return HStack(alignment: .top, spacing: 12) {
            IconoDeFirma(nombre: EstadoDeFirma.icono(como), color: EstadoDeFirma.color(como))
            VStack(alignment: .leading, spacing: 6) {
                Text(g.parte.isEmpty ? "Lo pide la app" : "Lo pide \(lectura.nombre(de: g.parte))")
                    .font(.headline)
                    .foregroundColor(.white)
                literal(g.pedido)
                if let nombre = g.nombre { conTitulo("En tu cuenta se llama: ", nombre) }
                Text(g.dice)
                    .font(.subheadline)
                    .foregroundColor(.apoyo)
                // el camino entero solo hace falta cuando se perdió: ahí se ve en qué paso
                if como == .bloqueado
                {
                    ForEach(g.pasos, id: \.id) { p in
                        Text(verbatim: "\(p.nombre): \(p.respuesta.lowercased())")
                            .font(.footnote)
                            .foregroundColor(p.si == false ? EstadoDeFirma.color(.bloqueado) : .apoyo)
                    }
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .accessibilityElement(children: .combine)
    }

    // MARK: Datos y capacidades

    private var datos: some View
    {
        SeccionDeFirma(titulo: "DATOS") {
            ForEach(Array(lectura.datos.enumerated()), id: \.offset) { i, d in
                if i > 0 { RayaDeFirma() }
                dato(d)
            }
        }
    }

    /// Lo corto va al lado de su nombre; lo que puede ocupar varios renglones, debajo.
    @ViewBuilder private func dato(_ d: Firma.Lectura.Dato) -> some View
    {
        Group {
            if d.literal || d.valor.count > 32
            {
                VStack(alignment: .leading, spacing: 4) {
                    nombre(de: d)
                    if d.literal { literal(d.valor).seleccionable() } else { valor(de: d) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            else { FilaDeFirma { nombre(de: d) } derecha: { valor(de: d) } }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .accessibilityElement(children: .combine)
    }

    private func nombre(de d: Firma.Lectura.Dato) -> some View
    {
        Text(d.nombre)
            .font(.subheadline.weight(.semibold))
            .foregroundColor(.white)
    }

    private func valor(de d: Firma.Lectura.Dato) -> some View
    {
        Text(d.valor)
            .font(.subheadline)
            .foregroundColor(.apoyo)
    }

    @ViewBuilder private var capacidades: some View
    {
        let suyas = lectura.capacidades
        if !suyas.isEmpty
        {
            SeccionDeFirma(titulo: "CAPACIDADES QUE PIDE LA APP") {
                ForEach(suyas) { c in
                    if c.id > 0 { RayaDeFirma() }
                    capacidad(c)
                }
            }
        }
    }

    private func capacidad(_ c: Firma.Lectura.Capacidad) -> some View
    {
        let como: Firma.Resumen = c.quedo == .entera ? .verificado : c.quedo == .fuera ? .bloqueado : .advertencias
        return VStack(alignment: .leading, spacing: 6) {
            FilaDeFirma {
                Text(c.nombre)
                    .font(.headline)
                    .foregroundColor(.white)
            } derecha: {
                Text(c.enPalabras)
                    .font(.subheadline)
                    .foregroundColor(EstadoDeFirma.color(como))
            }
            if !c.parte.isEmpty
            {
                Text("En \(c.parte)")
                    .font(.footnote)
                    .foregroundColor(.apoyo)
            }
            ForEach(c.valores, id: \.nombre) { v in
                (Text(v.nombre + ": ").fontWeight(.semibold) + Text(v.valor))
                    .font(.system(.footnote, design: .monospaced))
                    .foregroundColor(.apoyo)
            }
            if !c.nota.isEmpty
            {
                Text(c.nota)
                    .font(.subheadline)
                    .foregroundColor(.apoyo)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(16)
        .accessibilityElement(children: .combine)
    }

    // MARK: Partes, permisos y archivos

    @ViewBuilder private var partes: some View
    {
        let todas = lectura.partes
        if !todas.isEmpty
        {
            // hay apps con cientos de bibliotecas: las que pasaron van contadas, y se abren si alguien quiere verlas
            let aLaVista = todas.filter { !$0.menor || $0.bien != true }, menores = todas.filter { $0.menor && $0.bien == true }
            SeccionDeFirma(titulo: "PARTES DE LA APP", nota: "Lo que un iPhone exige de cada programa antes de dejarlo correr: su firma, su contenido, su perfil y sus permisos.") {
                Text(lectura.recuento)
                    .font(.body)
                    .foregroundColor(.white)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(16)
                ForEach(aLaVista) { p in
                    RayaDeFirma()
                    parte(p)
                }
                if !menores.isEmpty
                {
                    RayaDeFirma()
                    DesplegableDeFirma(titulo: menores.count == 1 ? "La otra que pasó" : "Las otras \(menores.count) que pasaron") {
                        ForEach(menores) { p in
                            RayaDeFirma()
                            parte(p)
                        }
                    }
                }
            }
        }
    }

    private func parte(_ p: Firma.Lectura.Revisada) -> some View
    {
        let como = EstadoDeFirma.como(p.bien)
        return HStack(alignment: .top, spacing: 12) {
            IconoDeFirma(nombre: EstadoDeFirma.icono(como), color: EstadoDeFirma.color(como))
            VStack(alignment: .leading, spacing: 4) {
                FilaDeFirma {
                    Text(p.nombre)
                        .font(.headline)
                        .foregroundColor(.white)
                } derecha: {
                    Text(p.bien.map { $0 ? "Pasó" : "No pasó" } ?? "Sin revisar")
                        .font(.subheadline)
                        .foregroundColor(EstadoDeFirma.color(como))
                }
                Text(p.que)
                    .font(.footnote)
                    .foregroundColor(.apoyo)
                ForEach(Array(p.fallas.enumerated()), id: \.offset) { _, falla in
                    Text(falla)
                        .font(.subheadline)
                        .foregroundColor(.apoyo)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var permisos: some View
    {
        let suyos = lectura.permisos
        if !suyos.isEmpty
        {
            SeccionDeFirma(titulo: "PERMISOS ANTES Y DESPUÉS", nota: informe.comparacion == nil ? "No se guardó la app original, así que no se sabe qué llevaba antes." : nil) {
                ForEach(Array(suyos.enumerated()), id: \.offset) { i, c in
                    if i > 0 { RayaDeFirma() }
                    DesplegableDeFirma(titulo: "\(c.parte): \(c.permisos.count == 1 ? "1 permiso" : "\(c.permisos.count) permisos")") {
                        ForEach(c.permisos, id: \.clave) { p in
                            RayaDeFirma()
                            permiso(p)
                        }
                    }
                }
            }
        }
    }

    private func permiso(_ p: Firma.Lectura.Cambios.Permiso) -> some View
    {
        VStack(alignment: .leading, spacing: 4) {
            literal(p.clave)
            Text(p.que)
                .font(.subheadline.weight(.semibold))
                .foregroundColor(.white)
            if p.antes != p.despues, let antes = p.antes { conTitulo("Antes: ", antes) }
            if let despues = p.despues { conTitulo(p.antes == despues ? "Valor: " : "Después: ", despues) }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var archivos: some View
    {
        let lineas = lectura.archivos, raros = lectura.inesperados
        if !lineas.isEmpty
        {
            SeccionDeFirma(titulo: "LO QUE CAMBIÓ LA FIRMA", nota: "Comparada con la app tal como se descargó.") {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(lineas, id: \.self) { linea in
                        Text(linea)
                            .font(.subheadline)
                            .foregroundColor(.white)
                    }
                    if !raros.isEmpty
                    {
                        Text("Cambios que no se esperaban")
                            .font(.headline)
                            .foregroundColor(EstadoDeFirma.color(.bloqueado))
                        literal(raros.prefix(20).joined(separator: "\n"))
                            .seleccionable()
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .padding(16)
            }
        }
    }

    // MARK: Compartir

    private var elBotonDeCompartir: some View
    {
        SeccionDeFirma(titulo: "SI NECESITAS AYUDA", nota: "Va sin tu cuenta, tu equipo de Apple, nombres de personas, rutas ni el identificador de tu iPhone.") {
            SwiftUI.Button(action: compartir) { OrdenDeFirma(texto: preparando ? "Preparando el informe…" : "Compartir el informe") }
                .disabled(preparando)
        }
    }

    /// Tapar lo privado de una app con cientos de partes tarda: se hace fuera de la pantalla.
    private func compartir()
    {
        preparando = true
        Task { @MainActor in
            let suyo = informe
            let archivos = await Task.detached(priority: .userInitiated) { try? suyo.paraCompartir(en: FileManager.default.temporaryDirectory) }.value
            preparando = false
            if let archivos { paraCompartir = Compartido(archivos: archivos) } else { noSeCompartio = true }
        }
    }
}
