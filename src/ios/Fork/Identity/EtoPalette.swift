//
//  EtoPalette.swift
//  Fork - the Blob Identity colours as plain numbers.
//
//  Single source for the live Canvas marks, the icon script, the asset
//  catalog values and the tests. Values come from the owner's "Blob Identity"
//  canvas (Palette & Motion board, 2026-11-07). Foundation-only so the
//  harness tests it.
//
//  Ink has three tones: `ink` on light, `iconInkDark` for the Icon Composer
//  document's dark fill (the canvas's #34343C), and `inkDark` for every mark
//  the app itself draws in dark mode (the pill, the Eto page tile, the launch
//  image), lifted to graphite so it reads against black and the glass capsule
//  (the owner's decision of 2026-11-07).
//

import Foundation

/// An sRGB colour with 0...1 components.
struct EtoRGB: Equatable, Hashable, Sendable {
    var red: Double
    var green: Double
    var blue: Double

    init(red: Double, green: Double, blue: Double) {
        self.red = red
        self.green = green
        self.blue = blue
    }

    /// `0xRRGGBB`.
    init(hex: UInt32) {
        red = Double((hex >> 16) & 0xFF) / 255
        green = Double((hex >> 8) & 0xFF) / 255
        blue = Double(hex & 0xFF) / 255
    }

    /// "#RRGGBB", upper case.
    var hex: String {
        func byte(_ v: Double) -> Int { Int((min(max(v, 0), 1) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", byte(red), byte(green), byte(blue))
    }

    /// WCAG relative luminance.
    var relativeLuminance: Double {
        func linear(_ c: Double) -> Double {
            c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }

    /// WCAG contrast ratio, always >= 1.
    static func contrast(_ a: EtoRGB, _ b: EtoRGB) -> Double {
        let la = a.relativeLuminance, lb = b.relativeLuminance
        let (hi, lo) = la >= lb ? (la, lb) : (lb, la)
        return (hi + 0.05) / (lo + 0.05)
    }

    /// Linear blend in sRGB space, `t` from this colour (0) to `other` (1).
    func mixed(with other: EtoRGB, t: Double) -> EtoRGB {
        let t = min(max(t, 0), 1)
        return EtoRGB(red: red + (other.red - red) * t,
                      green: green + (other.green - green) * t,
                      blue: blue + (other.blue - blue) * t)
    }
}

/// One field of the mark. Named after the canvas's swatches.
enum EtoPaint: String, CaseIterable, Sendable {
    case ink
    case flightOrange
    case lagoon
    case butter
    case ultramarine
}

enum EtoAppearance: Sendable {
    case light
    case dark
}

enum EtoPalette {
    static let white = EtoRGB(hex: 0xFFFFFF)
    /// The anchor field on light.
    static let ink = EtoRGB(hex: 0x1A1A1E)
    /// The Icon Composer document's dark fill for the ink field.
    static let iconInkDark = EtoRGB(hex: 0x34343C)
    /// Ink for marks the app draws itself in dark mode.
    static let inkDark = EtoRGB(hex: 0x626270)
    static let flightOrange = EtoRGB(hex: 0xFC3D21)
    static let lagoon = EtoRGB(hex: 0x0F9B8E)
    static let butter = EtoRGB(hex: 0xF4C95D)
    static let ultramarine = EtoRGB(hex: 0x4166F5)

    /// The app accent: the blue of an unvisited link in early browsers. The
    /// marks keep `ultramarine`, which the app icon is drawn in. On black, link
    /// blue is too dim for text, so dark uses the web-safe #3366FF.
    static let accent = EtoRGB(hex: 0x0000EE)
    static let accentDark = EtoRGB(hex: 0x3366FF)
    /// For pale fills. A wash of `accent` itself turns lavender on white.
    static let accentWash = EtoRGB(hex: 0x0080FF)

    /// The icon plate, top to bottom.
    static let plateLightTop = white
    static let plateLightBottom = EtoRGB(hex: 0xECEEF3)
    static let plateDarkTop = EtoRGB(hex: 0x2A2A31)
    static let plateDarkBottom = EtoRGB(hex: 0x0E0E12)

    /// The colour a field is drawn in. `forIcon` picks the document's dark
    /// ink instead of the in-app graphite.
    static func rgb(_ paint: EtoPaint, _ appearance: EtoAppearance, forIcon: Bool = false) -> EtoRGB {
        switch paint {
        case .ink:
            switch appearance {
            case .light: return ink
            case .dark: return forIcon ? iconInkDark : inkDark
            }
        case .flightOrange: return flightOrange
        case .lagoon: return lagoon
        case .butter: return butter
        case .ultramarine: return ultramarine
        }
    }

    static func plateTop(_ appearance: EtoAppearance) -> EtoRGB {
        appearance == .light ? plateLightTop : plateDarkTop
    }

    static func plateBottom(_ appearance: EtoAppearance) -> EtoRGB {
        appearance == .light ? plateLightBottom : plateDarkBottom
    }
}
