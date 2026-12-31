import CoreText
import SwiftUI

nonisolated enum TextSize: Double, Sendable {
    case xxxs = 9
    case xxs = 11
    case xs = 12
    case sm = 14
    case base = 16
    case lg = 18
    case xl = 20
    case xxl = 24
}

nonisolated enum TextWeight: String, Sendable {
    case regular = "Regular"
    case medium = "Medium"
    case semibold = "SemiBold"
}

nonisolated enum TextFace: String, Sendable {
    case sans = "Pretendard"
    case mono = "JetBrainsMono"
    case serif

    /// How high a line of the font is by itself, for a size of 1.
    var naturalLine: Double {
        switch self {
        case .sans: 1.193
        case .mono: 1.32
        case .serif: 1.2
        }
    }

    func platformFont(_ size: Double, _ weight: TextWeight = .regular) -> PlatformFont {
        if self == .serif { return Self.serifFont(size, weight) }
        return PlatformFont(name: "\(rawValue)-\(weight.rawValue)", size: size) ?? .systemFont(ofSize: size)
    }

    private static func serifFont(_ size: Double, _ weight: TextWeight) -> PlatformFont {
        let system = PlatformFont.systemFont(ofSize: size, weight: weight == .regular ? .regular : weight == .medium ? .medium : .semibold)
        guard let descriptor = system.fontDescriptor.withDesign(.serif) else { return system }
        #if os(macOS)
            return NSFont(descriptor: descriptor, size: size) ?? system
        #else
            return UIFont(descriptor: descriptor, size: size)
        #endif
    }

    /// Makes the fonts of the app known to the system, once for each process.
    static let areRegistered: Bool = {
        let addresses = ["otf", "ttf"].flatMap { Bundle.main.urls(forResourcesWithExtension: $0, subdirectory: nil) ?? [] }
        CTFontManagerRegisterFontURLs(addresses as CFArray, .process, true, nil)
        return !addresses.isEmpty
    }()
}

extension Font {
    static func memo(_ size: Double, _ weight: TextWeight = .regular, _ face: TextFace = .sans) -> Font { Font(face.platformFont(size, weight)) }
}

private struct TextLook: ViewModifier {
    let size: Double
    let weight: TextWeight
    let face: TextFace
    let lineHeight: Double?

    func body(content: Content) -> some View {
        let space = max(0, (lineHeight ?? 0) - size * face.naturalLine)
        content.font(.memo(size, weight, face)).lineSpacing(space).padding(.vertical, space / 2)
    }
}

extension View {
    /// Letters of the design system. `lineHeight` is for texts of several lines.
    func text(_ size: TextSize, _ weight: TextWeight = .regular, _ face: TextFace = .sans, lineHeight: Double? = nil) -> some View {
        modifier(TextLook(size: size.rawValue, weight: weight, face: face, lineHeight: lineHeight))
    }
}
