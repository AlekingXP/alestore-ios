//
//  ActualizacionPropia.swift
//  AleStore
//

import Foundation

/// AleStore se pone al día sola. Su ficha no vive en la tienda: sale de la última versión publicada en GitHub
/// y se suma al catálogo como una app más, así «Mis apps» la ofrece con el mismo botón Actualizar que a las demás.
/// La ficha la escribe alestore/ficha_propia.py al publicar cada versión.
enum ActualizacionPropia
{
    /// Si GitHub no contesta o la ficha no es la esperada, el catálogo queda como llegó.
    static func sumar(a catalogo: Data) async -> Data
    {
        var pedido = URLRequest(url: AppConstants.Sources.aleStoreOwnAppURL)
        pedido.cachePolicy = .reloadIgnoringLocalCacheData
        pedido.timeoutInterval = 6
        
        guard let (datos, respuesta) = try? await URLSession.shared.data(for: pedido),
              (respuesta as? HTTPURLResponse)?.statusCode == 200,
              let ficha = (try? JSONSerialization.jsonObject(with: datos)) as? [String: Any],
              ficha["bundleIdentifier"] as? String == StoreApp.altstoreAppID,
              let versiones = ficha["versions"] as? [[String: Any]], !versiones.isEmpty,
              var raiz = (try? JSONSerialization.jsonObject(with: catalogo)) as? [String: Any]
        else { return catalogo }
        
        // Solo vale un IPA publicado en el repositorio de AleStore y con su huella, que se comprueba al bajarlo.
        let enSuSitio = versiones.allSatisfy { version in
            let enlace = version["downloadURL"] as? String ?? ""
            let huella = version["sha256"] as? String ?? ""
            return enlace.hasPrefix(AppConstants.Sources.aleStoreOwnDownloadsPrefix) && huella.count == 64
        }
        guard enSuSitio else { return catalogo }
        
        var apps = raiz["apps"] as? [[String: Any]] ?? []
        // Si un día la tienda trae su propia ficha de AleStore, manda la tienda.
        guard !apps.contains(where: { $0["bundleIdentifier"] as? String == StoreApp.altstoreAppID }) else { return catalogo }
        
        apps.append(ficha)
        raiz["apps"] = apps
        return (try? JSONSerialization.data(withJSONObject: raiz)) ?? catalogo
    }
}
