//
//  TextosDeRespaldo.swift
//  AleStore
//

import Foundation

/// Lo que se le dice a la persona sobre el respaldo de una app: antes, qué se guarda y qué no; al terminar, qué no entró.
enum TextosDeRespaldo
{
    /// Lo que entra y lo que no, igual antes de desactivar que antes de respaldar. Lo que no entra no depende de AleStore: iOS no deja leerlo.
    static var queSeGuarda: String
    {
        return NSLocalizedString("Saved: its documents, its settings and what it shares with its widget.\n\nNot saved: the passwords and sessions it keeps in the keychain, what is only in iCloud or on its server, its temporary files, and anything iOS doesn't allow reading. You may have to sign in to the app again.", comment: "")
    }

    private static var elAyudante: String
    {
        return NSLocalizedString("The backup helper opens for a moment in the place of the app. Keep the iPhone unlocked and don't close AleStore until you are back here.", comment: "")
    }

    static func antesDeDesactivar(_ app: String) -> (titulo: String, mensaje: String)
    {
        let que = NSLocalizedString("AleStore backs up its data and then removes the app from your iPhone. When you activate it again, its data comes back from that backup.", comment: "")
        return (String(format: NSLocalizedString("Deactivate “%@”?", comment: ""), app), [que, self.queSeGuarda, self.elAyudante].joined(separator: "\n\n"))
    }

    static var antesDeRespaldar: String
    {
        let que = NSLocalizedString("This replaces the previous backup of this app, once the new one has been checked.", comment: "")
        return [que, self.queSeGuarda, self.elAyudante].joined(separator: "\n\n")
    }

    /// `incompleto`: falta algo que la app puede necesitar. Eso no se dice de pasada.
    static func alTerminar(_ app: String, _ respaldo: Respaldo.Manifiesto) -> (titulo: String, mensaje: String, incompleto: Bool)
    {
        let archivos = respaldo.fichas.filter { $0.clase == .archivo }.count
        let entro = String(format: NSLocalizedString("%1$lld files went in, %2$@.", comment: ""), Int64(archivos), Respaldo.legible(respaldo.bytes))
        let faltan = respaldo.omitidos.filter(\.necesario), sobran = respaldo.omitidos.count - faltan.count

        let sinImportancia = sobran == 0 ? "" : sobran == 1 ? NSLocalizedString("1 file the app doesn't need was left out.", comment: "")
            : String(format: NSLocalizedString("%lld files the app doesn't need were left out.", comment: ""), Int64(sobran))
        if faltan.isEmpty
        {
            return (String(format: NSLocalizedString("Backup of “%@” done", comment: ""), app), [entro, sinImportancia].filter { !$0.isEmpty }.joined(separator: " "), false)
        }

        // con muchos, los primeros y cuántos más: la lista entera está en el informe del respaldo
        var lista = faltan.prefix(6).map { "\($0.ruta) (\($0.porque))" }
        if faltan.count > lista.count { lista.append(String(format: NSLocalizedString("and %lld more", comment: ""), Int64(faltan.count - lista.count))) }
        let no = faltan.count == 1 ? NSLocalizedString("1 file could not be copied:", comment: "") : String(format: NSLocalizedString("%lld files could not be copied:", comment: ""), Int64(faltan.count))
        let luego = NSLocalizedString("What depends on them won't come back when you restore. If the app is still installed, unlock the iPhone and make the backup again.", comment: "")
        return (String(format: NSLocalizedString("The backup of “%@” is not complete", comment: ""), app), ["\(no)\n\(lista.joined(separator: "\n"))", luego, entro].joined(separator: "\n\n"), true)
    }
}
