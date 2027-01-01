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
    /// Se apunta antes de mandarlo: si el envío se corta, no se sabe quién quedó.
    func ponerAyudante(_ app: String)
    {
        self.ayudantePuesto = true
        UserDefaults.standard.ayudantesPuestos[app] = self.queSeHace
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
        if self.context.restauracionAMedias
        {
            return Firma.NoSePudo(codigo: "BACKUP-008", detalle: "Se quedó a mitad de devolver los datos, y solo él puede dejarlos enteros. Tu respaldo está intacto: vuelve a restaurarlo.")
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
