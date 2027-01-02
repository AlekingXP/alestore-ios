//
//  UIColor+AltStore.swift
//  AltStore
//
//  Created by Riley Testut on 5/9/19.
//  Copyright © 2019 Riley Testut. All rights reserved.
//

@preconcurrency import UIKit

public extension UIColor
{
    private static func namedColor(_ name: String) -> UIColor? {
        return UIColor(named: name, in: .main, compatibleWith: nil)
    }

    static var altPrimary: UIColor {
        #if WIDGET_EXTENSION
        return defaultAltPrimary
        #else
        return ThemeManager.shared.primaryColor
        #endif
    }
    static let defaultAltPrimary = namedColor("Primary")!
    static let deltaPrimary = namedColor("DeltaPrimary")
    static let clipPrimary = namedColor("ClipPrimary")
    
    static let refreshRed = namedColor("RefreshRed")!
    static let refreshOrange = namedColor("RefreshOrange")!
    static let refreshYellow = namedColor("RefreshYellow")!
    static let refreshGreen = namedColor("RefreshGreen")!

    static let altBackground = namedColor("Background")!

    static var settingsBackground: UIColor {
        return namedColor("SettingsBackground")!
    }

    static var settingsHighlighted: UIColor {
        return namedColor("SettingsHighlighted")!
    }

    static let altInvertedPrimary = namedColor("SettingsHighlighted")!
}

public extension UIColor
{
    private static let brightnessMaxThreshold = 0.85
    private static let brightnessMinThreshold = 0.35

    private static let saturationBrightnessThreshold = 0.5

    var adjustedForDisplay: UIColor {
        guard self.isTooBright || self.isTooDark else { return self }

        return UIColor { traits in
            var hue: CGFloat = 0
            var saturation: CGFloat = 0
            var brightness: CGFloat = 0
            guard self.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: nil) else { return self }

            brightness = min(brightness, UIColor.brightnessMaxThreshold)

            if traits.userInterfaceStyle == .dark
            {
                // Only raise brightness when in dark mode.
                brightness = max(brightness, UIColor.brightnessMinThreshold)
            }

            let color = UIColor(hue: hue, saturation: saturation, brightness: brightness, alpha: 1.0)
            return color
        }
    }

    var isTooBright: Bool {
        var saturation: CGFloat = 0
        var brightness: CGFloat = 0

        guard self.getHue(nil, saturation: &saturation, brightness: &brightness, alpha: nil) else { return false }

        let isTooBright = (brightness >= UIColor.brightnessMaxThreshold && saturation <= UIColor.saturationBrightnessThreshold)
        return isTooBright
    }

    var isTooDark: Bool {
        var brightness: CGFloat = 0
        guard self.getHue(nil, saturation: nil, brightness: &brightness, alpha: nil) else { return false }

        let isTooDark = brightness <= UIColor.brightnessMinThreshold
        return isTooDark
    }

    /// La letra que se lee sobre este color: blanca, o negra si el blanco no llega a 3 a 1. Pasa con el verde, el amarillo y el naranja de los días que
    /// quedan, y con el color de algunas apps.
    var readableText: UIColor {
        return UIColor { traits in
            var (red, green, blue, alpha): (CGFloat, CGFloat, CGFloat, CGFloat) = (0, 0, 0, 0)
            // debajo de uno casi transparente puede haber cualquier cosa
            guard self.resolvedColor(with: traits).getRed(&red, green: &green, blue: &blue, alpha: &alpha), alpha > 0.5 else { return .white }

            return 1.05 / (UIColor.luminance(red, green, blue) + 0.05) < 3 ? .black : .white
        }
    }

    /// El mismo color, para escribir con él sobre el fondo de la app: aclarado de noche u oscurecido de día, solo hasta que se lea (4,5 a 1). El de una fuente puede ser
    /// cualquiera, y el morado de AleStore se quedaba de noche en 4,3.
    var readableOnBackground: UIColor {
        return UIColor { traits in
            var (red, green, blue): (CGFloat, CGFloat, CGFloat) = (0, 0, 0)
            guard self.resolvedColor(with: traits).getRed(&red, green: &green, blue: &blue, alpha: nil) else { return self }

            // los dos fondos son casi blanco y casi negro
            let isDark = traits.userInterfaceStyle == .dark
            let (background, target): (CGFloat, CGFloat) = isDark ? (0.005, 1) : (0.86, 0)
            for step in 0 ..< 20
            {
                let amount = CGFloat(step) / 20
                let mixed = [red, green, blue].map { $0 + (target - $0) * amount }
                let luminance = UIColor.luminance(mixed[0], mixed[1], mixed[2])
                guard (max(luminance, background) + 0.05) / (min(luminance, background) + 0.05) >= 4.5 else { continue }
                return UIColor(red: mixed[0], green: mixed[1], blue: mixed[2], alpha: 1)
            }
            return isDark ? .white : .black
        }
    }

    private static func luminance(_ red: CGFloat, _ green: CGFloat, _ blue: CGFloat) -> CGFloat
    {
        func linear(_ x: CGFloat) -> CGFloat { return x <= 0.03928 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }
}
