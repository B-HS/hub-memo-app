import SwiftUI

extension EnvironmentValues {
    /// Whether the name, the control and the words of a setting have room beside each other.
    @Entry var hasWideSettings = false
}

/// One setting: its name, its control and what it does.
struct SettingsLine<Control: View>: View {
    private static var nameWidth: Double { 256 }

    let label: String
    let hint: String
    var controlWidth = 232.0
    /// Whether the control is small enough to stand at the end of the words on a phone.
    var isSmall = false
    @ViewBuilder let control: () -> Control
    @Environment(\.hasWideSettings) private var isWide

    init(_ label: String, hint: String, controlWidth: Double = 232, isSmall: Bool = false, @ViewBuilder control: @escaping () -> Control) {
        self.label = label
        self.hint = hint
        self.isSmall = isSmall
        self.controlWidth = controlWidth
        self.control = control
    }

    var body: some View {
        VStack(spacing: 0) {
            if isWide {
                HStack(spacing: 0) {
                    name.padding(.horizontal, Hand.side).frame(width: Self.nameWidth - 1, alignment: .leading)
                    Color.clear.frame(width: 1, height: 1)
                    control().padding(.horizontal, 8).frame(width: controlWidth, alignment: .leading)
                    words.padding(.horizontal, 8).frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.vertical, 6)
                .background(alignment: .leading) { Hairline(isVertical: true).padding(.leading, Self.nameWidth - 1) }
            } else if isSmall, Platform.isPhone {
                HStack(spacing: 16) {
                    VStack(alignment: .leading, spacing: 2) {
                        name
                        words
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    control()
                }
                .padding(.horizontal, Hand.side)
                .padding(.vertical, 12)
            } else {
                VStack(alignment: .leading, spacing: Platform.isPhone ? 10 : 6) {
                    name
                    control()
                    words
                }
                .padding(.horizontal, Hand.side)
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Hairline()
        }
        .background(.card)
        .accessibilityElement(children: .contain)
    }

    private var name: some View { Text(verbatim: label).text(.xs, .medium, lineHeight: 18).foregroundStyle(.ink) }
    private var words: some View { Text(verbatim: hint).text(.xxs, lineHeight: 16).foregroundStyle(.mutedInk) }
}

struct SettingSwitch: View {
    let label: String
    let hint: String
    let isOn: Bool
    let onChange: (Bool) -> Void

    init(_ label: String, hint: String, isOn: Bool, onChange: @escaping (Bool) -> Void) {
        self.label = label
        self.hint = hint
        self.isOn = isOn
        self.onChange = onChange
    }

    var body: some View { SettingsLine(label, hint: hint, isSmall: true) { BoxSwitch(label: label, isOn: isOn, onChange: onChange) } }
}

/// One of a few, all of which are in sight.
struct SettingChoice<Value: Hashable>: View {
    let label: String
    let hint: String
    let options: [(value: Value, name: String)]
    let value: Value
    let onChange: (Value) -> Void

    init(_ label: String, hint: String, options: [(value: Value, name: String)], value: Value, onChange: @escaping (Value) -> Void) {
        self.label = label
        self.hint = hint
        self.options = options
        self.value = value
        self.onChange = onChange
    }

    var body: some View {
        SettingsLine(label, hint: hint, controlWidth: 288) {
            Segments(label: label, options: options.map { ($0.value, .text($0.name)) }, value: value, onChange: onChange)
        }
    }
}

/// Something that is done from the settings rather than chosen.
struct SettingButton: View {
    let label: String
    let hint: String
    let action: String
    var icon: IconName?
    let onPress: () -> Void

    init(_ label: String, hint: String, action: String, icon: IconName? = nil, onPress: @escaping () -> Void) {
        self.label = label
        self.hint = hint
        self.action = action
        self.icon = icon
        self.onPress = onPress
    }

    var body: some View {
        SettingsLine(label, hint: hint, isSmall: true) {
            BoxButton(action, icon: icon, look: .outline, size: .sm, action: onPress).accessibilityLabel("\(label): \(action)")
        }
    }
}
