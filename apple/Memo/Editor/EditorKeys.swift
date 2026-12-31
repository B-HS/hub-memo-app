import MemoKit
import SwiftUI

/// The keys for the look of the text, as on the web. Those of the Notes app or of Notion come on top, as the user has chosen.
struct EditorKey {
    let key: String
    let modifiers: EventModifiers
    let run: (BodyEditor) -> Void

    private init(_ key: String, _ modifiers: EventModifiers, _ run: @escaping (BodyEditor) -> Void) {
        self.key = key
        self.modifiers = modifiers
        self.run = run
    }

    private static let shared: [EditorKey] = [
        EditorKey("b", .command) { $0.toggleMark("bold") },
        EditorKey("i", .command) { $0.toggleMark("italic") },
        EditorKey("u", .command) { $0.toggleMark("underline") },
        EditorKey("e", .command) { $0.toggleMark("code") },
        EditorKey("s", [.command, .shift]) { $0.toggleMark("strike") },
        EditorKey("7", [.command, .shift]) { $0.toggleList("orderedList") },
        EditorKey("8", [.command, .shift]) { $0.toggleList("bulletList") },
        EditorKey("9", [.command, .shift]) { $0.toggleList("taskList") },
        EditorKey("k", .command) { $0.isLinking = true },
        EditorKey("\r", .command) { $0.toggleCheck() },
    ]

    private static let notes: [EditorKey] = [
        EditorKey("h", [.command, .shift]) { $0.toggleHeading(1) },
        EditorKey("j", [.command, .shift]) { $0.toggleHeading(2) },
        EditorKey("b", [.command, .shift]) { $0.setKind("paragraph") },
        EditorKey("l", [.command, .shift]) { $0.toggleList("taskList") },
        EditorKey("u", [.command, .shift]) { $0.toggleCheck() },
    ]

    private static let notion: [EditorKey] = [
        EditorKey("h", [.command, .shift]) { $0.toggleMark("highlight", ["color": .string(MarkerColor.current.rawValue)]) },
        EditorKey("0", [.command, .option]) { $0.setKind("paragraph") },
        EditorKey("1", [.command, .option]) { $0.setKind("heading", level: 1) },
        EditorKey("2", [.command, .option]) { $0.setKind("heading", level: 2) },
        EditorKey("3", [.command, .option]) { $0.setKind("heading", level: 3) },
        EditorKey("4", [.command, .option]) { $0.toggleList("taskList") },
        EditorKey("5", [.command, .option]) { $0.toggleList("bulletList") },
        EditorKey("6", [.command, .option]) { $0.toggleList("orderedList") },
        EditorKey("7", [.command, .option]) { $0.wrap("details") },
        EditorKey("8", [.command, .option]) { $0.setKind("codeBlock") },
    ]

    static func all(_ set: ShortcutSet) -> [EditorKey] { (set == .notes ? notes : notion) + shared }
}
