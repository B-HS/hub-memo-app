import SwiftUI

/// A box that can be ticked. `nil` is for some of several.
struct Checkbox: View {
    let label: String
    let isOn: Bool?
    var size: Double = Platform.isPhone ? 22 : 16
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
        .frame(height: Hand.field)
        .overlay { RoundedRectangle(cornerRadius: 2).strokeBorder(hasError ? Tone.destructive : isFocused ? .ring : .field) }
        .contentShape(.rect)
        .onTapGesture { isFocused = true }
    }

    @ViewBuilder private var field: some View {
        let prompt = Text(verbatim: placeholder).foregroundStyle(.mutedInk)
        if isSecret { SecureField("", text: $text, prompt: prompt) } else { TextField("", text: $text, prompt: prompt) }
    }
}

/// Several lines to write into. It grows with its text up to `maxLines`.
struct TextArea: View {
    let label: String
    @Binding var text: String
    var placeholder = ""
    var lines = 5
    var maxLines = 12
    var hasError = false
    var isAutoFocused = false
    /// Where the caret is, for what follows it.
    var selection: Binding<TextSelection?>?
    /// Runs when the user goes on to something else.
    var onLeave: () -> Void = {}
    /// Sees each key before the text does.
    var onKey: (KeyPress) -> KeyPress.Result = { _ in .ignored }
    @State private var ownSelection: TextSelection?
    @FocusState private var isFocused: Bool

    var body: some View {
        field
            .foregroundStyle(.ink)
            .focused($isFocused)
            .onChange(of: isFocused) { if !isFocused { onLeave() } }
            .onKeyPress(phases: [.down, .repeat], action: onKey)
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .overlay { RoundedRectangle(cornerRadius: 2).strokeBorder(hasError ? Tone.destructive : isFocused ? .ring : .field) }
            .contentShape(.rect)
            .onTapGesture { isFocused = true }
            .onAppear { if isAutoFocused { isFocused = true } }
            .accessibilityLabel(label)
    }

    private var range: ClosedRange<Int> { lines...max(lines, maxLines) }

    @ViewBuilder private var field: some View {
        #if os(macOS)
            // A field of the Mac would end with the return key. This one takes it as a new line, and the hidden text gives it its height.
            Text(verbatim: text.isEmpty || text.last?.isNewline == true ? text + " " : text)
                .text(.xs, lineHeight: 18)
                .lineLimit(range)
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .hidden()
                .overlay {
                    TextEditor(text: $text, selection: selection ?? $ownSelection)
                        .text(.xs, lineHeight: 18)
                        .scrollContentBackground(.hidden)
                        .scrollIndicators(.never)
                        .padding(.horizontal, -5)
                }
                .overlay(alignment: .topLeading) {
                    if text.isEmpty { Text(verbatim: placeholder).text(.xs, lineHeight: 18).foregroundStyle(.mutedInk).allowsHitTesting(false).accessibilityHidden(true) }
                }
        #else
            TextField("", text: $text, selection: selection ?? $ownSelection, prompt: Text(verbatim: placeholder).foregroundStyle(.mutedInk), axis: .vertical)
                .textFieldStyle(.plain)
                .text(.xs, lineHeight: 18)
                .lineLimit(range)
        #endif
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
                    RoundedRectangle(cornerRadius: 1).fill(isOn ? Tone.onStrong : .mutedInk).frame(width: Platform.isPhone ? 24 : 14, height: Platform.isPhone ? 24 : 14).padding(3)
                }
                .frame(width: Platform.isPhone ? 54 : 36, height: Platform.isPhone ? 30 : 20)
                .animation(.easeOut(duration: 0.15), value: isOn)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityAddTraits(.isToggle)
        .accessibilityValue(isOn ? "1" : "0")
    }
}
