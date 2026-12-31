//
//  AleStoreDeVerdad.swift
//  AleStore
//

import Foundation
import SideSign

extension InstallAppOperationContext
{
    /// Lo que se está firmando es la propia AleStore, y no otra app con su nombre.
    var esAleStoreDeVerdad: Bool { self.targetAppBundle?.isAltStoreApp == true }
}
