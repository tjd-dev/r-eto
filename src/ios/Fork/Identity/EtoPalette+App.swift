//
//  EtoPalette+App.swift
//  Fork - the Blob Identity colours as SwiftUI and UIKit colours.
//
//  The numbers live in EtoPalette.swift (harness-tested). Here they become
//  sRGB `Color`s and `UIColor`s, and the tokens that change with the
//  appearance become dynamic colours: ink is #1A1A1E on light and graphite
//  #626270 on dark (every mark the app draws; the icon's own #34343C is
//  only for Icon Composer), the accent lifts from #0000EE to #3366FF, and
//  the plate runs white to #ECEEF3 or #2A2A31 to #0E0E12.
//

import SwiftUI
import UIKit

extension EtoRGB {
    /// This colour in sRGB, opaque.
    var color: Color {
        Color(.sRGB, red: red, green: green, blue: blue, opacity: 1)
    }

    var uiColor: UIColor {
        UIColor(red: CGFloat(red), green: CGFloat(green), blue: CGFloat(blue), alpha: 1)
    }
}

extension EtoAppearance {
    init(_ scheme: ColorScheme) {
        self = scheme == .dark ? .dark : .light
    }
}

extension EtoPalette {
    /// A colour that follows the trait collection's light or dark style.
    static func dynamicUIColor(light: EtoRGB, dark: EtoRGB) -> UIColor {
        UIColor { traits in
            traits.userInterfaceStyle == .dark ? dark.uiColor : light.uiColor
        }
    }

    /// A field's colour in the app (dark ink is graphite, never the icon's).
    static func uiColor(_ paint: EtoPaint) -> UIColor {
        dynamicUIColor(light: rgb(paint, .light), dark: rgb(paint, .dark))
    }

    static func color(_ paint: EtoPaint) -> Color {
        Color(uiColor: uiColor(paint))
    }

    /// A field's colour for a known scheme (the Canvas marks resolve it
    /// themselves, so a render outside a window still picks the right ink).
    static func color(_ paint: EtoPaint, _ scheme: ColorScheme) -> Color {
        rgb(paint, EtoAppearance(scheme)).color
    }

    /// Link blue, lifted in dark.
    static var accentUIColor: UIColor { dynamicUIColor(light: accent, dark: accentDark) }
    static var accentColor: Color { Color(uiColor: accentUIColor) }
    /// Use with an opacity behind selected or highlighted content.
    static var accentWashColor: Color { Color(uiColor: dynamicUIColor(light: accentWash, dark: accentDark)) }

    static var plateTopUIColor: UIColor { dynamicUIColor(light: plateLightTop, dark: plateDarkTop) }
    static var plateBottomUIColor: UIColor { dynamicUIColor(light: plateLightBottom, dark: plateDarkBottom) }

    /// The icon plate, top to bottom, for a scheme.
    static func plateGradient(_ scheme: ColorScheme) -> LinearGradient {
        let appearance = EtoAppearance(scheme)
        return LinearGradient(colors: [plateTop(appearance).color, plateBottom(appearance).color],
                              startPoint: .top, endPoint: .bottom)
    }
}
