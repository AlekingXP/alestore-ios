//
//  ActualizacionPropia.swift
//  AleStore
//

import Foundation

/// Lo que AleStore le suma al catálogo de la tienda antes de leerlo.
///
/// Su propia ficha no vive en la tienda: sale de la última versión publicada en GitHub y entra como una app más,
/// así «Mis apps» la ofrece con el mismo botón Actualizar que a las demás. La escribe alestore/ficha_propia.py.
///
/// Y mientras la tienda no mande novedades, salen del catálogo: una por app, con su última versión.
enum ActualizacionPropia
{
    /// Si el catálogo no se entiende, queda como llegó.
    static func sumar(a catalogo: Data) async -> Data
    {
        guard var raiz = (try? JSONSerialization.jsonObject(with: catalogo)) as? [String: Any] else { return catalogo }
        
        var apps = raiz["apps"] as? [[String: Any]] ?? []
        // Si un día la tienda trae su propia ficha de AleStore, manda la tienda.
        if !apps.contains(where: { $0["bundleIdentifier"] as? String == StoreApp.altstoreAppID }), let ficha = await Self.fichaPropia()
        {
            apps.append(ficha)
            raiz["apps"] = apps
        }
        
        if (raiz["news"] as? [[String: Any]] ?? []).isEmpty
        {
            raiz["news"] = Self.novedades(de: apps)
        }
        
        return (try? JSONSerialization.data(withJSONObject: raiz)) ?? catalogo
    }
    
    /// Sin respuesta de GitHub, o con una ficha que no es la esperada, no hay ficha.
    private static func fichaPropia() async -> [String: Any]?
    {
        var pedido = URLRequest(url: AppConstants.Sources.aleStoreOwnAppURL)
        pedido.cachePolicy = .reloadIgnoringLocalCacheData
        pedido.timeoutInterval = 6
        
        guard let (datos, respuesta) = try? await URLSession.shared.data(for: pedido),
              (respuesta as? HTTPURLResponse)?.statusCode == 200,
              let ficha = (try? JSONSerialization.jsonObject(with: datos)) as? [String: Any],
              ficha["bundleIdentifier"] as? String == StoreApp.altstoreAppID,
              let versiones = ficha["versions"] as? [[String: Any]], !versiones.isEmpty
        else { return nil }
        
        // Solo vale un IPA publicado en el repositorio de AleStore y con su huella, que se comprueba al bajarlo.
        let enSuSitio = versiones.allSatisfy { version in
            let enlace = version["downloadURL"] as? String ?? ""
            let huella = version["sha256"] as? String ?? ""
            return enlace.hasPrefix(AppConstants.Sources.aleStoreOwnDownloadsPrefix) && huella.count == 64
        }
        
        return enSuSitio ? ficha : nil
    }
    
    /// Cada novedad lleva a su app, que sale debajo con su botón.
    private static func novedades(de apps: [[String: Any]]) -> [[String: Any]]
    {
        return apps.compactMap { app -> [String: Any]? in
            guard let identificador = app["bundleIdentifier"] as? String,
                  let nombre = app["name"] as? String,
                  let version = (app["versions"] as? [[String: Any]])?.first,
                  let numero = version["version"] as? String,
                  let fecha = version["date"] as? String
            else { return nil }
            
            let notas = (version["localizedDescription"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let texto = notas.isEmpty ? (app["subtitle"] as? String ?? app["localizedDescription"] as? String ?? "") : notas
            
            // los nombres llegan a veces con espacios de más
            let limpio = nombre.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            
            var novedad: [String: Any] = [
                "identifier": "alestore.novedad.\(identificador).\(numero)",
                "title": "\(limpio) \(numero)",
                "caption": texto,
                "date": fecha,
                "appID": identificador,
                "notify": false,
            ]
            if let color = app["tintColor"] as? String
            {
                novedad["tintColor"] = color
            }
            return novedad
        }
    }
}
