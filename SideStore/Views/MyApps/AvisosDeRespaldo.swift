//
//  AvisosDeRespaldo.swift
//  AleStore
//

import UIKit

extension MyAppsViewController
{
    /// Desactivar quita la app del iPhone, y sus datos quedan solo en el respaldo. Antes se dice qué se guarda y qué no.
    func confirmDeactivation(of installedApp: InstalledApp, accept: @escaping () -> Void, cancel: @escaping () -> Void)
    {
        let texto = TextosDeRespaldo.antesDeDesactivar(installedApp.name)
        let alerta = UIAlertController(title: texto.titulo, message: texto.mensaje, preferredStyle: .alert)
        alerta.addAction(UIAlertAction(title: NSLocalizedString("Cancel", comment: ""), style: .cancel) { _ in cancel() })
        alerta.addAction(UIAlertAction(title: NSLocalizedString("Back Up and Deactivate", comment: ""), style: .destructive) { _ in accept() })
        self.present(alerta, animated: true)
    }

    /// Al terminar: cuánto entró y qué se quedó fuera. Si falta algo que la app puede necesitar, se queda en pantalla hasta que la persona lo lea.
    func showBackupResult(for installedApp: InstalledApp)
    {
        let leer = { (installedApp.name, FileManager.default.backupDirectoryURL(for: installedApp)) }
        let (nombre, carpeta) = installedApp.managedObjectContext?.performAndWait(leer) ?? leer()
        guard let carpeta, let respaldo = try? Respaldo.manifiesto(de: carpeta) else { return }

        let texto = TextosDeRespaldo.alTerminar(nombre, respaldo)
        DispatchQueue.main.async {
            guard texto.incompleto else
            {
                ToastView(text: texto.titulo, detailText: texto.mensaje).show(in: self)
                return
            }
            let alerta = UIAlertController(title: texto.titulo, message: texto.mensaje, preferredStyle: .alert)
            alerta.addAction(.ok)
            (self.presentedViewController ?? self).present(alerta, animated: true)
        }
    }

    /// Al activar una app cuyo respaldo ya no estaba. Su informe lo dice, pero quien la abre y la ve vacía no va a mirarlo.
    func warnIfActivatedWithoutBackup(_ installedApp: InstalledApp)
    {
        let leer = { (installedApp.name, installedApp.resignedBundleIdentifier) }
        let (nombre, id) = installedApp.managedObjectContext?.performAndWait(leer) ?? leer()
        guard let informe = Firma.informes.uno(id), informe.hallazgos.contains(where: { $0.codigo == "BACKUP-006" }) else { return }

        let texto = TextosDeRespaldo.sinRespaldo(nombre)
        DispatchQueue.main.async {
            let alerta = UIAlertController(title: texto.titulo, message: texto.mensaje, preferredStyle: .alert)
            alerta.addAction(.ok)
            (self.presentedViewController ?? self).present(alerta, animated: true)
        }
    }

    #if !os(tvOS)
    /// Comprimir un respaldo de varios GB tarda: se hace aparte, con un aviso delante, y al terminar se pregunta dónde guardarlo.
    func exportBackupAsZip(for installedApp: InstalledApp)
    {
        let (id, nombre) = (installedApp.resignedBundleIdentifier, installedApp.name)
        // los renglones vacíos son el sitio del indicador
        let espera = UIAlertController(title: String(format: NSLocalizedString("Compressing the backup of “%@”", comment: ""), nombre),
                                       message: NSLocalizedString("If it is large, it can take several minutes. Keep AleStore open.", comment: "") + "\n\n\n", preferredStyle: .alert)
        let indicador = UIActivityIndicatorView(style: .medium)
        indicador.translatesAutoresizingMaskIntoConstraints = false
        indicador.startAnimating()
        espera.view.addSubview(indicador)
        NSLayoutConstraint.activate([
            indicador.centerXAnchor.constraint(equalTo: espera.view.centerXAnchor),
            indicador.bottomAnchor.constraint(equalTo: espera.view.bottomAnchor, constant: -20)
        ])

        self.present(espera, animated: true) {
            Task { @MainActor in
                let hecho = await Task.detached(priority: .userInitiated) { Result { try FileManager.default.comprimirRespaldo(de: id, nombre: nombre) } }.value
                espera.dismiss(animated: true) {
                    switch hecho
                    {
                    case .success(let zip): self.present(UIDocumentPickerViewController(forExporting: [zip], asCopy: true), animated: true)
                    case .failure(let error): ToastView(error: error, opensLog: true).show(in: self)
                    }
                }
            }
        }
    }
    #endif
}
