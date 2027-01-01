//
//  ExportPairingFileHandler.swift
//  SideStore
//
//  Created by Magesh K on 20/09/26.
//  Copyright © 2026 SideStore. All rights reserved.
//

import UIKit

/// Otra app pide el emparejamiento por un enlace. Una página web también puede abrir ese enlace: no sale nada sin que la persona diga que sí, y solo hacia
/// otra app de este iPhone.
@MainActor
public enum ExportPairingFileHandler {
    public static func handle(urlname: String) {
        guard let topVC = UIApplication.shared.topViewController() else { return }

        guard let quien = DestinoDeEnlace.esquema(urlname) else {
            debugLog("[ExportPairingFileHandler] Rejected: the link does not point to an app.")
            Self.avisar(NSLocalizedString("The link was rejected", comment: ""), NSLocalizedString("It asked for your pairing file, but not for another app on this iPhone. Nothing was sent.", comment: ""), en: topVC)
            return
        }
        guard let pairingContent = PairingFileManager.shared.fetchPairingFile() else {
            debugLog("[ExportPairingFileHandler] Failed to find active pairing file")
            Self.avisar(NSLocalizedString("Failed to find Pairing File!", comment: ""), nil, en: topVC)
            return
        }

        let mensaje = String(format: NSLocalizedString("The app that opens «%@» links will receive it. With it, a computer on your network can manage this iPhone as if you had trusted it.\n\nContinue only if you just asked for this in that app.", comment: ""), quien)
        Secreto.preguntar(NSLocalizedString("Give your pairing file to another app?", comment: ""), mensaje, si: NSLocalizedString("Give Pairing File", comment: ""), en: topVC) {
            let datos = Data(pairingContent.utf8).base64EncodedString()
            guard let destino = DestinoDeEnlace.rellenar(quien + "://pairingFile?data=$(BASE64_PAIRING)", con: ["$(BASE64_PAIRING)": datos]) else {
                Self.avisar(NSLocalizedString("Failed to initialize callback URL!", comment: ""), nil, en: topVC)
                return
            }
            Self.abrir(destino, en: topVC)
        }
    }

    /// Abre la otra app con lo que pidió. Si ninguna atiende ese enlace, se dice: lo entregado no llegó a nadie.
    static func abrir(_ destino: (quien: String, direccion: URL), en pantalla: UIViewController) {
        debugLog("[DeepLinks] Opening \(Tapar.direccion(destino.direccion))")
        UIApplication.shared.open(destino.direccion) { seAbrio in
            guard !seAbrio else { return }
            Self.avisar(NSLocalizedString("Nothing was sent", comment: ""), String(format: NSLocalizedString("No app on this iPhone opens «%@» links.", comment: ""), destino.quien), en: pantalla)
        }
    }

    static func avisar(_ texto: String, _ detalle: String?, en pantalla: UIViewController) {
        ToastView(text: texto, detailText: detalle).show(in: pantalla)
    }
}
