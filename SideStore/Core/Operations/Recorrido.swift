//
//  Recorrido.swift
//  AleStore
//

import Foundation
import SideSign

extension UserDefaults
{
    /// Las apps cuyo lugar ocupa ahora mismo el ayudante de respaldos, y qué se estaba haciendo. Sirve para volver a ponerlas si AleStore se cierra a mitad.
    var ayudantesPuestos: [String: String]
    {
        get { self.dictionary(forKey: "ayudantesPuestos") as? [String: String] ?? [:] }
        set { self.set(newValue, forKey: "ayudantesPuestos") }
    }
}

extension InstallAppOperationContext
{
    /// Instala la app o al ayudante, y apunta quién quedó en ese lugar del teléfono. Va por el identificador con que entra: al instalar o actualizar no se sabe antes
    /// qué había ahí.
    func ocupar(_ app: String, conElAyudante: Bool, _ instalar: () async throws -> Void) async throws
    {
        if conElAyudante { self.ponerAyudante(app) } else { try self.exigirQueSeTermine(app) }
        // figuraba como desactivada y seguía puesta, con sus datos de hoy: no le falta nada del respaldo. Se guarda aparte al hacer el siguiente, por si acaso
        let nuncaSeFue = !conElAyudante && self.figurabaInactiva && AppsApuntadas.enSuLugar(app) == .laApp
        try await instalar()
        guard !conElAyudante else { return }
        self.quitarAyudante(app)
        if nuncaSeFue, self.vuelta == nil, let respaldos = FileManager.default.appBackupsDirectory { Respaldo.apuntarVuelta(respaldos, app: app, entera: false) }
        self.darPorDevuelto(app)
    }
    
    /// Se apunta antes de mandarlo: si el envío se corta, no se sabe quién quedó.
    func ponerAyudante(_ app: String)
    {
        (self.ayudantePuesto, self.lugarDelAyudante) = (true, app)
        UserDefaults.standard.ayudantesPuestos[app] = self.queSeHace
        AppsApuntadas.seAcabaDePoner(app)
    }
    
    /// El ayudante se quedó a mitad de devolver los datos, y solo él puede terminar. Firmar encima dejaría la app con una mezcla, y otro respaldo se guardaría en
    /// lugar del que se quería restaurar. Si la persona ya borró ese respaldo no hay con qué terminar: firmarla es la única salida.
    func exigirQueSeTermine(_ app: String) throws
    {
        FileManager.default.olvidarAyudanteSiYaNoEsta(app)
        guard let hacia = UserDefaults.standard.ayudantesPuestos[app], ["restaurar", "activar"].contains(hacia) else { return }
        guard let respaldos = FileManager.default.appBackupsDirectory, Respaldo.hay(respaldos, app: app) else { return }
        switch self.operacion
        {
        case .restore?, .activate?: return
        default: throw Firma.NoSePudo(codigo: "BACKUP-008", detalle: Self.aMediasDeVolver)
        }
    }
    
    fileprivate static let aMediasDeVolver = "Se quedó a mitad de devolver los datos, y solo él puede dejarlos enteros. Tu respaldo está intacto: termina de restaurarla."
    
    /// La app de verdad ya está puesta, con los datos que le devolvió el ayudante: desde aquí su respaldo no es lo único que queda de ellos.
    private func darPorDevuelto(_ app: String)
    {
        guard let vuelta = self.vuelta, let respaldos = FileManager.default.appBackupsDirectory else { return }
        Respaldo.apuntarVuelta(respaldos, app: app, entera: !vuelta.omitidos.contains(where: \.necesario))
    }
    
    /// La app volvió a su lugar, o ya no hay ninguna.
    func quitarAyudante(_ app: String)
    {
        self.ayudantePuesto = false
        UserDefaults.standard.ayudantesPuestos[app] = nil
    }
}

/// Recorre los pasos de una operación. Hasta que el ayudante de respaldos entra en el lugar de la app se puede cancelar en cualquiera; desde ahí se termina o se
/// deshace. Pase lo que pase, no queda la app firmada en temporales y queda dicho qué se intentó.
struct Recorrido<Resultado>: @unchecked Sendable
{
    let context: InstallAppOperationContext
    /// Hace un paso. `cuenta`: si suma en la barra de la operación; los de deshacer no están en su lista.
    let paso: @Sendable (PipelineStep, _ cuenta: Bool) async throws -> Resultado?
    /// Cuántas veces se intenta volver a poner la app, y cuánto se espera entre una y otra.
    var (veces, espera) = (3, 2.0)
    
    init(_ context: InstallAppOperationContext, paso: @escaping @Sendable (PipelineStep, Bool) async throws -> Resultado?) { (self.context, self.paso) = (context, paso) }
    
    func hacer(_ pasos: [PipelineExecutionStep]) async throws -> Resultado?
    {
        defer { self.context.vaciarTemporal() }
        let entraElAyudante = pasos.firstIndex { $0.step == .useBackupApp } ?? pasos.endIndex
        do
        {
            // renovar solo cambia perfiles, y quitar la app es otra forma de salir de ahí
            if let app = self.context.installedApp?.resignedBundleIdentifier, pasos.contains(where: { [.resignApp, .useBackupApp].contains($0.step) }) { try self.context.exigirQueSeTermine(app) }
            var ultimo: Resultado?
            for x in pasos[..<entraElAyudante]
            {
                try Task.checkCancellation()
                ultimo = try await self.dar(x.step) ?? ultimo
            }
            guard entraElAyudante < pasos.endIndex else { return ultimo }
            try Task.checkCancellation()
            // en otra tarea: cancelar esta ya no la corta
            let resto = Array(pasos[entraElAyudante...]), hasta = ultimo
            return try await Task.detached {
                var ultimo = hasta
                for x in resto { ultimo = try await self.dar(x.step) ?? ultimo }
                return ultimo
            }.value
        }
        catch
        {
            let final = await Task.detached { await self.deshacer(error) }.value
            await self.context.anotarIntento(final)
            throw final is Firma.NoSePudo ? final : Firma.explicar(final)
        }
    }
    
    private func dar(_ x: PipelineStep) async throws -> Resultado?
    {
        if let dice = x.title { self.context.onStep(dice) }
        return try await self.paso(x, true)
    }
    
    /// Deja el teléfono como estaba antes de empezar, si el ayudante ya había entrado. Devuelve con qué error hay que quedarse.
    private func deshacer(_ error: Error) async -> Error
    {
        var desactivaba = false
        if case .deactivate? = self.context.operacion { desactivaba = true }
        // si no se quitó, no está inactiva
        if desactivaba, self.context.respaldoConfirmado != nil { _ = try? await self.paso(.markAppActive, false) }
        guard self.context.ayudantePuesto else { return error }
        // la app ya entró, y lo que se cortó fue la respuesta: no hay a quién sacar de su lugar
        if let app = self.context.lugarDelAyudante, FileManager.default.olvidarAyudanteSiYaNoEsta(app)
        {
            self.context.ayudantePuesto = false
            if case .activate? = self.context.operacion { _ = try? await self.paso(.markAppActive, false) }
            return error
        }
        if self.context.restauracionAMedias
        {
            return Firma.NoSePudo(codigo: "BACKUP-008", detalle: InstallAppOperationContext.aMediasDeVolver)
        }
        
        // si la app no estaba puesta (una desactivada) se quita el ayudante, y sus datos siguen en el respaldo
        let vuelta: [PipelineStep] = self.context.estabaPuesta ? [.useSignedApp, .sendApp, .installApp, .cacheSigningCert, .cacheResignedMetadata] : [.uninstallApp]
        var ultimo: Error = error
        for vez in 1 ... self.veces
        {
            if vez > 1 { try? await Task.sleep(nanoseconds: UInt64(self.espera * 1e9)) }
            do
            {
                for x in vuelta { _ = try await self.paso(x, false) }
                return error
            }
            catch { ultimo = error }
        }
        return Firma.NoSePudo(codigo: "BACKUP-008", detalle: "\(error.localizedDescription) Al volver a poner la app: \(ultimo.localizedDescription)")
    }
}
