import MemoCore
import MemoKit
import SwiftUI

/// What is drawn around the letters of a line. It goes along as an attribute of them.
nonisolated final class LineLook: NSObject {
    /// Something around several lines, such as a quote. Each line draws its part.
    struct Box {
        enum Kind { case quote, callout, code, paint, synced }

        let kind: Kind
        let left: Double
        let right: Double
        let fill: Tone
        /// How far the box reaches over the text of its first line, and under that of its last one. `nil` where it goes on.
        let top: Double?
        let bottom: Double?
    }

    enum Marker {
        case square, disc, dash
        case number(String)
        case checkbox(isChecked: Bool)
        case fold(isOpen: Bool)
    }

    var boxes: [Box] = []
    var marker: Marker?
    /// The item, or the block that folds, which a press on the marker changes.
    var markerKey: String?
    /// Where the text begins and ends.
    var left = 0.0
    var right = 0.0
    var before = 0.0
    var after = 0.0
    var lineHeight = 24.0
    /// The picture at the start of a callout, with the place where its box begins.
    var icon: (icon: PageIcon?, left: Double)?
    var hasRule = false
    var isDivider = false
    /// Stands in the place of something that the app does not show.
    var notice: String?
    var placeholder: String?
}

nonisolated extension NSAttributedString.Key {
    static let lineLook = NSAttributedString.Key("net.gumyo.memo.line")
    /// Letters of code within a line, which stand in a box.
    static let codeBox = NSAttributedString.Key("net.gumyo.memo.code")
}

nonisolated extension OptionColor {
    private var inkSource: Tone {
        switch self {
        case .gray: Tone(0x62748E, 0x62748E)
        case .brown: Tone(0x953D00, 0x953D00)
        case .orange: Tone(0xF05100, 0xF05100)
        case .yellow: Tone(0xE17100, 0xE17100)
        case .green: Tone(0x009A37, 0x009A37)
        case .blue: Tone(0x155DFC, 0x155DFC)
        case .purple: Tone(0x980FFA, 0x980FFA)
        case .pink: Tone(0xE60076, 0xE60076)
        case .red: Tone(0xE7000B, 0xE7000B)
        }
    }

    /// The color of letters.
    var ink: Tone { inkSource.mixed(0.7, with: .ink) }

    /// What lies behind letters, before it is made lighter.
    var paint: Tone {
        switch self {
        case .gray: Tone(0x90A1B9, 0x90A1B9)
        case .brown: Tone(0x953D00, 0x953D00)
        case .orange: Tone(0xFF6900, 0xFF6900)
        case .yellow: Tone(0xFFBA00, 0xFFBA00)
        case .green: Tone(0x00C850, 0x00C850)
        case .blue: Tone(0x2B7FFF, 0x2B7FFF)
        case .purple: Tone(0xAD46FF, 0xAD46FF)
        case .pink: Tone(0xF6339A, 0xF6339A)
        case .red: Tone(0xFB2C36, 0xFB2C36)
        }
    }

    init?(_ json: JSON) {
        guard let name = json.string, let color = OptionColor(rawValue: name) else { return nil }
        self = color
    }
}
