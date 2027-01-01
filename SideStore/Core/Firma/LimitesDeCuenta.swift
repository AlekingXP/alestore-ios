//
//  LimitesDeCuenta.swift
//  AleStore
//

import Foundation

/// Lo que Apple deja hacer a cada clase de cuenta. AleStore no lo cambia ni lo esquiva: lo dice antes de firmar, para no descubrirlo cuando el iPhone
/// rechaza la app.
struct LimitesDeCuenta: Equatable, Sendable
{
    /// Cuántas apps firmadas con la cuenta admite a la vez un iPhone. AleStore es una de ellas. Nada: Apple no dice un número.
    let appsActivas: Int?
    /// Cuántos identificadores nuevos se pueden registrar cada siete días. Cada app gasta uno, y cada extensión otro.
    let identificadoresPorSemana: Int?
    /// Lo que dura una app antes de tener que renovarla.
    let diasDeValidez: Int
    
    static let gratuita = LimitesDeCuenta(appsActivas: 3, identificadoresPorSemana: 10, diasDeValidez: 7)
    static let dePago = LimitesDeCuenta(appsActivas: nil, identificadoresPorSemana: nil, diasDeValidez: 365)
    static func de(gratuita: Bool) -> LimitesDeCuenta { gratuita ? .gratuita : .dePago }
    
    /// Cuántas sobran si ya hay más activas de las que caben. Le pasa a quien viene de la 0.1.7, que en algunos iOS no las contaba.
    func sobran(ocupan: Int) -> Int { self.appsActivas.map { max(0, ocupan - $0) } ?? 0 }
    
    /// Lo que se le dice a la persona si una app nueva no cabe. `ocupan`: los sitios de las que ya están activas; `pide`: los de la nueva.
    func noCabe(ocupan: Int, pide: Int = 1) -> Firma.NoSePudo?
    {
        guard let tope = self.appsActivas, ocupan + pide > tope else { return nil }
        let mas = pide > 1 ? " Esta ocupa \(pide), porque sus extensiones también cuentan." : ""
        return Firma.NoSePudo(codigo: "ACCOUNT-002", detalle: "Con tu cuenta caben \(tope) a la vez y ya hay \(ocupan).\(mas) Si alguna ya la borraste del iPhone, quítala también de «Mis apps».")
    }
}
