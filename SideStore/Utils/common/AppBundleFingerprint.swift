//
//  AppBundleFingerprint.swift
//  SideStore
//
//  Created by Magesh K on 14/9/26.
//  Copyright © 2026 SideStore. All rights reserved.
//

import Foundation

public enum AppBundleFingerprint {
    /// Por lo que lleva dentro cada archivo, también los ocultos. Hasta la 0.1.7 salía del nombre y el tamaño: dos versiones de una app con un archivo cambiado
    /// del mismo tamaño compartían copia, y se firmaba la vieja. Las guardadas entonces siguen valiendo, con su nombre de siempre, hasta la próxima instalación.
    public static func compute(for bundleURL: URL) -> String? {
        Firma.huella(carpeta: bundleURL).map { "v2-" + $0 }
    }
}
