import MemoCore
import MemoKit
import SwiftUI

/// What is drawn around the letters of a line. It goes along as an attribute of them.
nonisolated final class LineLook: NSObject {
    /// Something around several lines, such as a quote. Each line draws its part.
    struct Box {
        enum Kind: Equatable {
            case quote, callout, code, paint
            /// Has a bar at its beginning.
            case mark(Tone, Double)
        }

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

    /// A place for a view of its own, which goes along with the line.
    struct Slot: Hashable {
        enum Kind: Hashable { case block, codeHead, codeFoot, calloutIcon }

        let kind: Kind
        /// The line, or the callout whose first line this is.
        let key: String
        /// Beside the text of the line.
        var left: Double
        var right: Double
        /// How far below the top of the letters it begins, or below their bottom with `isBelow`.
        var top: Double
        var height: Double
        var isBelow = false
        var width: Double?

        var id: String { "\(kind) \(key)" }
    }

    var boxes: [Box] = []
    var slots: [Slot] = []
    var marker: Marker?
    /// The item, or the block that folds, which a press on the marker changes.
    var markerKey: String?
    /// Where the text begins and ends.
    var left = 0.0
    var right = 0.0
    var before = 0.0
    var after = 0.0
    var lineHeight = 24.0
    var hasRule = false
    var isDivider = false
    /// A heading that can hide what is below it has a mark at its end.
    var foldEnd: Bool?
    var isHidden = false
    var placeholder: String?
    /// Where others are in the line, as places in its letters.
    var cursors: [LineStates.Company] = []
}

/// What a version says about a block: that it was added or removed, or who has written it.
nonisolated enum BodyChangeMark: Equatable {
    case added, removed
    case written(by: Int)

    /// Reads it from the attributes of a block.
    init?(_ values: JSON) {
        switch values["change"].string {
        case "added": self = .added
        case "removed": self = .removed
        default:
            guard let author = values["author"].int else { return nil }
            self = .written(by: author)
        }
    }

    var tone: Tone? {
        switch self {
        case .added: .success
        case .removed: .destructive
        case .written(let author): Tone.people[author % Tone.people.count]
        }
    }

    /// How wide the bar before the block is.
    var width: Double { if case .written = self { 3 } else { 4 } }
    /// How strong the color behind the block is.
    var share: Double { if case .written = self { 0.14 } else { 0.2 } }
}

nonisolated extension NSAttributedString.Key {
    static let lineLook = NSAttributedString.Key("net.gumyo.memo.line")
    /// Letters of code within a line, which stand in a box.
    static let codeBox = NSAttributedString.Key("net.gumyo.memo.code")
    /// The name of a button. The value says whether its work is still going on.
    static let buttonBox = NSAttributedString.Key("net.gumyo.memo.button")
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
