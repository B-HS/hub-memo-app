import MemoKit
import SwiftUI

/// How large the text of every memo is on this device.
enum TextScale: String, CaseIterable, Codable {
    case small, normal, large, larger

    var factor: Double {
        switch self {
        case .small: 0.875
        case .normal: 1
        case .large: 1.125
        case .larger: 1.25
        }
    }
}

/// How one memo is shown on this device alone. The hub keeps nothing of it.
struct DeviceLook: Codable, Equatable {
    static let zooms = 60.0...240.0
    static let zoomStep = 10.0

    var theme = Theme.system
    var zoom = 100.0
}

@Observable final class DeviceLooks {
    private var looks: [String: DeviceLook]
    var textScale: TextScale { didSet { defaults.set(textScale.rawValue, forKey: DeviceKey.textScale) } }
    private let defaults: UserDefaults

    init(_ defaults: UserDefaults) {
        self.defaults = defaults
        looks = defaults.data(forKey: DeviceKey.pageLooks).flatMap { try? JSONDecoder().decode([String: DeviceLook].self, from: $0) } ?? [:]
        textScale = defaults.string(forKey: DeviceKey.textScale).flatMap(TextScale.init) ?? .normal
    }

    subscript(id: String) -> DeviceLook {
        get { looks[id] ?? DeviceLook() }
        set {
            looks[id] = newValue == DeviceLook() ? nil : newValue
            defaults.set(try? JSONEncoder().encode(looks), forKey: DeviceKey.pageLooks)
        }
    }

    /// How many times larger than usual the text of a memo is.
    func scale(of page: MemoPage) -> Double { textScale.factor * self[page.id].zoom / 100 * (page.style?.isSmall == true ? 0.875 : 1) }
}
