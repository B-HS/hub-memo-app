import MemoKit
import SwiftUI

nonisolated extension PageIcon {
    /// The symbols that can stand before the name of a page, by the names that the hub keeps.
    static let symbols: KeyValuePairs<String, IconName> = [
        "file-text": .fileText, "book": .book, "bookmark": .bookmark, "calendar": .calendar, "check": .circleCheck, "list-todo": .listTodo,
        "clock": .clock, "flag": .flag, "target": .target, "star": .star, "heart": .heart, "bell": .bell, "briefcase": .briefcase,
        "building": .building2, "house": .house, "users": .users, "user": .user, "message": .messageSquare, "mail": .mail, "phone": .phone,
        "map-pin": .mapPin, "plane": .plane, "car": .car, "train": .trainFront, "bike": .bike, "utensils": .utensils, "coffee": .coffee,
        "cart": .shoppingCart, "gift": .gift, "wallet": .wallet, "receipt": .receipt, "chart": .chartColumn, "database": .database,
        "server": .server, "code": .code, "terminal": .terminal, "bug": .bug, "wrench": .wrench, "key": .keyRound, "lightbulb": .lightbulb,
        "graduation": .graduationCap, "flask": .flaskConical, "music": .music, "camera": .camera, "film": .film, "game": .gamepad2,
        "dumbbell": .dumbbell, "leaf": .leaf, "sun": .sun, "moon": .moon, "paw": .pawPrint, "sparkles": .sparkles,
    ]

    static func symbol(named name: String) -> IconName? { symbols.first { $0.key == name }?.value }
}

nonisolated extension OptionColor {
    /// The color of a symbol before a name.
    var symbolTone: Tone {
        switch self {
        case .gray: Tone(0x62748E, 0x62748E)
        case .brown: Tone(0x953D00, 0xB75000)
        case .orange: Tone(0xFD6E00, 0xFD6E00)
        case .yellow: Tone(0xF99C00, 0xF99C00)
        case .green: Tone(0x00A544, 0x00A544)
        case .blue: Tone(0x3080FF, 0x3080FF)
        case .purple: Tone(0xAC4BFF, 0xAC4BFF)
        case .pink: Tone(0xF6339A, 0xF6339A)
        case .red: Tone(0xFB2C36, 0xFB2C36)
        }
    }
}

/// What stands before the name of a page.
struct PageIconView: View {
    let icon: PageIcon?
    /// Stands there for a page without an icon, or with one that this app does not know.
    var fallback: IconName?
    var size: Double = 14

    var body: some View {
        switch icon {
        case .emoji(let value):
            Text(verbatim: value).font(.system(size: size * 0.88)).fixedSize().frame(width: size, height: size).accessibilityHidden(true)
        case .picture(let data):
            if let image = PlatformImage(data: data) {
                Image(platform: image).resizable().scaledToFill().frame(width: size, height: size).clipped().accessibilityHidden(true)
            }
        case .symbol(let name, let color):
            if let symbol = PageIcon.symbol(named: name) {
                if let color { Icon(symbol, size: size).foregroundStyle(color.symbolTone) } else { Icon(symbol, size: size) }
            } else if let fallback {
                Icon(fallback, size: size)
            }
        case nil: if let fallback { Icon(fallback, size: size) }
        }
    }
}
