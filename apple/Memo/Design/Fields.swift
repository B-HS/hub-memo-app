import SwiftUI

/// A box that can be ticked. `nil` is for some of several.
struct Checkbox: View {
    let label: String
    let isOn: Bool?
    var size: Double = 16
    let onChange: (Bool) -> Void

    var body: some View {
        let isFilled = isOn != false
        Button { onChange(isOn != true) } label: {
            RoundedRectangle(cornerRadius: 2)
                .fill(isFilled ? Tone.strong : .clear)
                .overlay { RoundedRectangle(cornerRadius: 2).strokeBorder(isFilled ? Tone.strong : .field) }
                .overlay { if isFilled { Icon(isOn == nil ? .minus : .check, size: 12).foregroundStyle(.onStrong) } }
                .frame(width: size, height: size)
                .contentShape(.rect.inset(by: -6))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityAddTraits(.isToggle)
        .accessibilityValue(isOn == true ? "1" : "0")
    }
}

/// A line to write into.
struct TextBox: View {
    let label: String
    @Binding var text: String
    var placeholder = ""
    var icon: IconName?
    var isSecret = false
    var hasError = false
    var onSubmit: () -> Void = {}
    /// Runs when the user goes on to something else.
    var onLeave: () -> Void = {}
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: 8) {
            if let icon { Icon(icon, size: 14).foregroundStyle(.mutedInk) }
            field
                .textFieldStyle(.plain)
                .text(.xs)
                .foregroundStyle(.ink)
                .focused($isFocused)
                .onSubmit(onSubmit)
                .onChange(of: isFocused) { if !isFocused { onLeave() } }
                .accessibilityLabel(label)
        }
        .padding(.horizontal, 10)
        .frame(height: 32)
        .overlay { RoundedRectangle(cornerRadius: 2).strokeBorder(hasError ? Tone.destructive : isFocused ? .ring : .field) }
        .contentShape(.rect)
        .onTapGesture { isFocused = true }
    }

    @ViewBuilder private var field: some View {
        let prompt = Text(verbatim: placeholder).foregroundStyle(.mutedInk)
        if isSecret { SecureField("", text: $text, prompt: prompt) } else { TextField("", text: $text, prompt: prompt) }
    }
}

/// Several lines to write into.
struct TextArea: View {
    let label: String
    @Binding var text: String
    var placeholder = ""
    var lines = 5
    var hasError = false
    /// Runs when the user goes on to something else.
    var onLeave: () -> Void = {}
    @FocusState private var isFocused: Bool

    var body: some View {
        TextField("", text: $text, prompt: Text(verbatim: placeholder).foregroundStyle(.mutedInk), axis: .vertical)
            .textFieldStyle(.plain)
            .text(.xs, lineHeight: 18)
            .foregroundStyle(.ink)
            .lineLimit(lines...max(lines, 12))
            .focused($isFocused)
            .onChange(of: isFocused) { if !isFocused { onLeave() } }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .overlay { RoundedRectangle(cornerRadius: 2).strokeBorder(hasError ? Tone.destructive : isFocused ? .ring : .field) }
            .contentShape(.rect)
            .onTapGesture { isFocused = true }
            .accessibilityLabel(label)
    }
}

/// A switch between on and off.
struct BoxSwitch: View {
    let label: String
    let isOn: Bool
    let onChange: (Bool) -> Void

    var body: some View {
        Button { onChange(!isOn) } label: {
            RoundedRectangle(cornerRadius: 2)
                .fill(isOn ? Tone.strong : .muted)
                .overlay { RoundedRectangle(cornerRadius: 2).strokeBorder(isOn ? Tone.strong : .field) }
                .overlay(alignment: isOn ? .trailing : .leading) {
                    RoundedRectangle(cornerRadius: 1).fill(isOn ? Tone.onStrong : .mutedInk).frame(width: 14, height: 14).padding(3)
                }
                .frame(width: 36, height: 20)
                .animation(.easeOut(duration: 0.15), value: isOn)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityAddTraits(.isToggle)
        .accessibilityValue(isOn ? "1" : "0")
    }
}
