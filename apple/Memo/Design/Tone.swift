import SwiftUI

#if os(macOS)
    import AppKit
#else
    import UIKit
#endif

/// A color of Sharpening, in light and in dark.
nonisolated struct Tone: ShapeStyle, Hashable, Sendable {
    nonisolated struct Paint: Hashable, Sendable {
        var red: Double
        var green: Double
        var blue: Double
        var alpha: Double

        init(red: Double, green: Double, blue: Double, alpha: Double) {
            (self.red, self.green, self.blue, self.alpha) = (red, green, blue, alpha)
        }

        init(_ hex: UInt32, _ alpha: Double = 1) {
            self.init(red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255, alpha: alpha)
        }
    }

    var light: Paint
    var dark: Paint

    init(light: Paint, dark: Paint) {
        self.light = light
        self.dark = dark
    }

    init(_ light: UInt32, _ dark: UInt32) { self.init(light: Paint(light), dark: Paint(dark)) }

    func resolve(in environment: EnvironmentValues) -> Color.Resolved {
        let paint = environment.colorScheme == .dark ? dark : light
        return Color.Resolved(
            colorSpace: .sRGB, red: Float(paint.red), green: Float(paint.green), blue: Float(paint.blue), opacity: Float(paint.alpha))
    }

    /// The same color, of which only a part covers what is behind it.
    func faded(_ share: Double) -> Tone {
        func fade(_ paint: Paint) -> Paint { Paint(red: paint.red, green: paint.green, blue: paint.blue, alpha: paint.alpha * share) }
        return Tone(light: fade(light), dark: fade(dark))
    }

    /// `color-mix(in oklab, self share, other)`
    func mixed(_ share: Double, with other: Tone) -> Tone {
        Tone(light: light.mixed(share, with: other.light), dark: dark.mixed(share, with: other.dark))
    }

    var platform: PlatformColor {
        #if os(macOS)
            NSColor(name: nil) { appearance in
                let paint = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
                return NSColor(srgbRed: paint.red, green: paint.green, blue: paint.blue, alpha: paint.alpha)
            }
        #else
            UIColor { traits in
                let paint = traits.userInterfaceStyle == .dark ? dark : light
                return UIColor(red: paint.red, green: paint.green, blue: paint.blue, alpha: paint.alpha)
            }
        #endif
    }

    var color: Color {
        #if os(macOS)
            Color(nsColor: platform)
        #else
            Color(uiColor: platform)
        #endif
    }
}

nonisolated extension Tone.Paint {
    private var oklab: SIMD3<Double> {
        func linear(_ value: Double) -> Double { value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4) }
        let (red, green, blue) = (linear(red), linear(green), linear(blue))
        let long = cbrt(0.4122214708 * red + 0.5363325363 * green + 0.0514459929 * blue)
        let medium = cbrt(0.2119034982 * red + 0.6806995451 * green + 0.1073969566 * blue)
        let short = cbrt(0.0883024619 * red + 0.2817188376 * green + 0.6299787005 * blue)
        return SIMD3(
            0.2104542553 * long + 0.7936177850 * medium - 0.0040720468 * short,
            1.9779984951 * long - 2.4285922050 * medium + 0.4505937099 * short,
            0.0259040371 * long + 0.7827717662 * medium - 0.8086757660 * short)
    }

    private init(oklab: SIMD3<Double>, alpha: Double) {
        func cube(_ value: Double) -> Double { value * value * value }
        func gamma(_ value: Double) -> Double {
            let value = min(max(value, 0), 1)
            return value <= 0.0031308 ? value * 12.92 : 1.055 * pow(value, 1 / 2.4) - 0.055
        }
        let long = cube(oklab.x + 0.3963377774 * oklab.y + 0.2158037573 * oklab.z)
        let medium = cube(oklab.x - 0.1055613458 * oklab.y - 0.0638541728 * oklab.z)
        let short = cube(oklab.x - 0.0894841775 * oklab.y - 1.2914855480 * oklab.z)
        self.init(
            red: gamma(4.0767416621 * long - 3.3077115913 * medium + 0.2309699292 * short),
            green: gamma(-1.2684380046 * long + 2.6097574011 * medium - 0.3413193965 * short),
            blue: gamma(-0.0041960863 * long - 0.7034186147 * medium + 1.7076147010 * short), alpha: alpha)
    }

    func mixed(_ share: Double, with other: Self) -> Self {
        let total = alpha * share + other.alpha * (1 - share)
        guard total > 0 else { return Self(0, 0) }
        return Self(oklab: (oklab * alpha * share + other.oklab * other.alpha * (1 - share)) / total, alpha: total)
    }
}

nonisolated extension Tone {
    static let sidebar = Tone(0xE3E3E3, 0x000000)
    static let background = Tone(0xF0F0F0, 0x0E0E0E)
    static let card = Tone(0xFFFFFF, 0x161616)
    static let ink = Tone(0x0A0A0A, 0xF2F2F2)
    static let popover = Tone(0xFFFFFF, 0x171717)
    static let strong = Tone(0x171717, 0xFFFFFF)
    static let onStrong = Tone(0xFAFAFA, 0x171717)
    static let muted = Tone(0xF5F5F5, 0x262626)
    static let mutedInk = Tone(0x5E5E5E, 0xA1A1A1)
    static let secondaryFill = Tone(0xF5F5F5, 0x262626)
    static let onSecondaryFill = Tone(0x171717, 0xF2F2F2)
    static let signal = Tone(0xE4572E, 0xF06A43)
    static let onSignal = Tone(0xFFFFFF, 0xFFFFFF)
    static let destructive = Tone(0xD92D20, 0xF0685B)
    static let warning = Tone(0xC98512, 0xE6B03C)
    static let success = Tone(0x168A56, 0x2CC987)
    static let info = Tone(0x1E6EC7, 0x58A6FF)
    static let border = Tone(light: Paint(0xC8C8C8), dark: Paint(0xFFFFFF, 0.15))
    static let field = border
    static let ring = Tone(0x737373, 0x737373)
    static let selection = Tone(light: Paint(0xE4572E, 0.2), dark: Paint(0xE4572E, 0.2))
    static let sidebarInk = Tone(0x4D4D4D, 0xF2F2F2)
    static let sidebarAccent = Tone(0xD0D0D0, 0x1D1D1D)
    static let onSidebarAccent = Tone(0x171717, 0xF2F2F2)
    /// For the parts of a chart or the curves of a graph, one after the other.
    static let chart = [
        Tone(0xF54900, 0x1447E6), Tone(0x009689, 0x00BC7D), Tone(0x104E64, 0xFE9A00), Tone(0xFFB900, 0xAD46FF), Tone(0xFE9A00, 0xFF2056),
    ]
    /// For the people who write in the same memo.
    static let people = [
        Tone(0x195CC7, 0x195CC7), Tone(0x067132, 0x067132), Tone(0x7F36BC, 0x7F36BC), Tone(0xBD1F44, 0xBD1F44), Tone(0x8C541F, 0x8C541F),
        Tone(0x006B79, 0x006B79),
    ]
    /// Letters on the color of somebody.
    static let onPeople = Tone(0xFFFFFF, 0xFFFFFF)
    static let clear = Tone(light: Paint(0, 0), dark: Paint(0, 0))
    static let shade = Tone(light: Paint(0, 0.55), dark: Paint(0, 0.55))
}

/// Lets a view name a tone as it names the styles of the system. `background`, `clear` and `selection` mean something else there.
nonisolated extension ShapeStyle where Self == Tone {
    static var sidebar: Tone { Tone.sidebar }
    static var card: Tone { Tone.card }
    static var ink: Tone { Tone.ink }
    static var popover: Tone { Tone.popover }
    static var strong: Tone { Tone.strong }
    static var onStrong: Tone { Tone.onStrong }
    static var muted: Tone { Tone.muted }
    static var mutedInk: Tone { Tone.mutedInk }
    static var secondaryFill: Tone { Tone.secondaryFill }
    static var onSecondaryFill: Tone { Tone.onSecondaryFill }
    static var signal: Tone { Tone.signal }
    static var onSignal: Tone { Tone.onSignal }
    static var destructive: Tone { Tone.destructive }
    static var warning: Tone { Tone.warning }
    static var success: Tone { Tone.success }
    static var info: Tone { Tone.info }
    static var border: Tone { Tone.border }
    static var field: Tone { Tone.field }
    static var ring: Tone { Tone.ring }
    static var sidebarInk: Tone { Tone.sidebarInk }
    static var sidebarAccent: Tone { Tone.sidebarAccent }
    static var onSidebarAccent: Tone { Tone.onSidebarAccent }
    static var shade: Tone { Tone.shade }
}
