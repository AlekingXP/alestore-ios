//
//  UINavigationBarAppearance+TintColor.swift
//  AltStore
//
//  Created by Riley Testut on 4/4/23.
//  Copyright © 2023 Riley Testut. All rights reserved.
//

@preconcurrency import UIKit

extension UINavigationBarAppearance
{
    func configureWithTintColor(_ tintColor: UIColor)
    {
        let buttonAppearance = UIBarButtonItemAppearance(style: .plain)
        buttonAppearance.normal.titleTextAttributes = [.foregroundColor: tintColor]
        self.buttonAppearance = buttonAppearance
        
        let backButtonImage = UIImage(systemName: "chevron.backward")?.withTintColor(tintColor, renderingMode: .alwaysOriginal)
        self.setBackIndicatorImage(backButtonImage, transitionMaskImage: backButtonImage)
    }
}

extension UINavigationItem
{
    /// Para las pantallas de Ajustes con fondo claro. En iOS 26 la barra no tiene color propio, y el título blanco de Ajustes no se ve sobre ellas. Antes la
    /// barra era morada, y ahí el blanco se lee.
    func useReadableTitle()
    {
        #if !os(tvOS)
        guard #available(iOS 26.0, *) else { return }
        let appearance = UINavigationBarAppearance()
        appearance.configureWithDefaultBackground()
        self.standardAppearance = appearance
        self.scrollEdgeAppearance = appearance
        #endif
    }
}
