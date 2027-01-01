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
}
