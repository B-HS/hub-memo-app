import MemoKit
import SwiftUI

/// What the keyboard does in a table.
enum GridCommand {
    /// Goes to another cell. `isWider` keeps the first one, so that everything in between is chosen.
    case move(GridKey, isToEdge: Bool, isWider: Bool)
    case next(isBack: Bool)
    /// Enter, F2 and the space bar.
    case press
    case open
    case clear
    case chooseAll
    case narrow
    case fold(isOpen: Bool)
    case copy(isCut: Bool)
    case paste(String)
}

/// Where the user goes on after writing into a cell.
enum GridStep { case down, next, former, stay }

/// What is written into a cell. `nil` for the text means that it goes on from what is there.
struct GridWriting: Equatable {
    var cell: GridCell
    var text: String
}

#if os(macOS)
    /// The text view that has the keyboard as long as a table is used. It lies over the chosen cell and shows only while something is written, so that a
    /// syllable of Hangul begins in it with the first key.
    struct GridField: NSViewRepresentable {
        let isWriting: Bool
        /// What stands in it when the user begins to write without typing.
        let text: String
        /// Whether typing writes into the cell. Otherwise the letter goes to `onLetter`.
        let isTyped: Bool
        let isReadOnly: Bool
        let hasLines: Bool
        let isMono: Bool
        let label: String
        let onCommand: (GridCommand) -> Bool
        let onLetter: (String) -> Void
        let onStart: () -> Void
        let onEnd: (String, GridStep) -> Void
        let onCancel: () -> Void
        let onBlur: () -> Void

        func makeNSView(context: Context) -> GridTextView {
            let view = GridTextView(frame: .zero)
            view.isRichText = false
            view.isAutomaticQuoteSubstitutionEnabled = false
            view.isAutomaticDashSubstitutionEnabled = false
            view.isAutomaticTextReplacementEnabled = false
            view.textContainer?.lineFragmentPadding = 0
            view.textContainerInset = NSSize(width: 10, height: 9)
            view.allowsUndo = true
            view.focusRingType = .none
            return view
        }

        func updateNSView(_ view: GridTextView, context: Context) {
            view.rules = self
            view.font = (isMono ? TextFace.mono : .sans).platformFont(12)
            view.textColor = Tone.ink.platform
            view.insertionPointColor = Tone.ink.platform
            view.backgroundColor = Tone.popover.platform
            view.setAccessibilityLabel(label)
            view.show(isWriting, text)
        }
    }

    final class GridTextView: NSTextView {
        var rules: GridField?
        private var isWriting = false
        /// Whether the writing began in this view, which has the letter already.
        private var hasStarted = false

        fileprivate func show(_ isWriting: Bool, _ text: String) {
            if window != nil, window?.firstResponder !== self { Task { window?.makeFirstResponder(self) } }
            guard self.isWriting != isWriting else { return }
            self.isWriting = isWriting
            if isWriting, !hasStarted {
                string = text
                setSelectedRange(NSRange(location: (text as NSString).length, length: 0))
            }
            hasStarted = false
            if !isWriting { empty() }
            drawsBackground = isWriting
            insertionPointColor = isWriting ? Tone.ink.platform : .clear
            needsDisplay = true
        }

        private func empty() {
            inputContext?.discardMarkedText()
            string = ""
            undoManager?.removeAllActions(withTarget: self)
        }

        /// A press goes to the cells while nothing is written.
        override func hitTest(_ point: NSPoint) -> NSView? { isWriting ? super.hitTest(point) : nil }

        private func start() {
            guard !isWriting else { return }
            (isWriting, hasStarted) = (true, true)
            drawsBackground = true
            insertionPointColor = Tone.ink.platform
            rules?.onStart()
        }

        override func insertText(_ string: Any, replacementRange: NSRange) {
            start()
            super.insertText(string, replacementRange: replacementRange)
        }

        override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
            start()
            super.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange)
        }

        private func end(_ step: GridStep) {
            guard isWriting else { return }
            unmarkText()
            let text = string
            isWriting = false
            empty()
            drawsBackground = false
            rules?.onEnd(text, step)
        }

        override func resignFirstResponder() -> Bool {
            end(.stay)
            rules?.onBlur()
            return super.resignFirstResponder()
        }

        override func keyDown(with event: NSEvent) {
            guard let rules, !hasMarkedText() else { return super.keyDown(with: event) }
            let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
            if isWriting { return write(event, flags, rules) }
            if let command = Self.command(event, flags) {
                if rules.isReadOnly, Self.isChange(command) { return }
                if rules.onCommand(command) { return }
            }
            let letters = event.charactersIgnoringModifiers ?? ""
            guard !rules.isReadOnly, flags.isDisjoint(with: [.command, .control]), !letters.isEmpty, letters.unicodeScalars.allSatisfy({ $0.value >= 32 && $0.value < 0xF700 })
            else { return }
            if rules.isTyped { super.keyDown(with: event) } else { rules.onLetter(event.characters ?? "") }
        }

        private func write(_ event: NSEvent, _ flags: NSEvent.ModifierFlags, _ rules: GridField) {
            switch event.specialKey {
            case .carriageReturn?, .enter?:
                if flags == .shift, rules.hasLines { insertNewlineIgnoringFieldEditor(nil) } else { end(.down) }
            case .tab?: end(.next)
            case .backTab?: end(.former)
            default:
                guard event.keyCode == 53 else { return super.keyDown(with: event) }
                isWriting = false
                empty()
                drawsBackground = false
                rules.onCancel()
            }
        }

        private static func isChange(_ command: GridCommand) -> Bool {
            switch command {
            case .press, .clear, .paste, .copy(isCut: true): true
            default: false
            }
        }

        private static func command(_ event: NSEvent, _ flags: NSEvent.ModifierFlags) -> GridCommand? {
            let (isWider, isToEdge) = (flags.contains(.shift), flags.contains(.command) || flags.contains(.control))
            if flags.contains(.option), event.specialKey == .leftArrow || event.specialKey == .rightArrow { return .fold(isOpen: event.specialKey == .rightArrow) }
            switch event.specialKey {
            case .upArrow?: return .move(.up, isToEdge: isToEdge, isWider: isWider)
            case .downArrow?: return .move(.down, isToEdge: isToEdge, isWider: isWider)
            case .leftArrow?: return .move(.left, isToEdge: isToEdge, isWider: isWider)
            case .rightArrow?: return .move(.right, isToEdge: isToEdge, isWider: isWider)
            case .home?: return .move(.home, isToEdge: isToEdge, isWider: isWider)
            case .end?: return .move(.end, isToEdge: isToEdge, isWider: isWider)
            case .pageUp?: return .move(.pageUp, isToEdge: isToEdge, isWider: isWider)
            case .pageDown?: return .move(.pageDown, isToEdge: isToEdge, isWider: isWider)
            case .tab?: return .next(isBack: false)
            case .backTab?: return .next(isBack: true)
            case .carriageReturn?, .enter?: return isToEdge ? .open : .press
            case .f2?: return .press
            case .delete?, .deleteForward?, .backspace?: return .clear
            default: break
            }
            if event.keyCode == 53 { return .narrow }
            return event.characters == " " && flags.isEmpty ? .press : nil
        }

        override func selectAll(_ sender: Any?) { if isWriting { super.selectAll(sender) } else { _ = rules?.onCommand(.chooseAll) } }
        override func copy(_ sender: Any?) { if isWriting { super.copy(sender) } else { _ = rules?.onCommand(.copy(isCut: false)) } }
        override func cut(_ sender: Any?) { if isWriting { super.cut(sender) } else { _ = rules?.onCommand(.copy(isCut: rules?.isReadOnly == false)) } }

        override func paste(_ sender: Any?) {
            if isWriting { return pasteAsPlainText(sender) }
            guard rules?.isReadOnly == false, let text = Clipboard.text else { return }
            _ = rules?.onCommand(.paste(text))
        }

        override func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
            switch item.action {
            case #selector(copy(_:)), #selector(selectAll(_:)): true
            case #selector(cut(_:)), #selector(paste(_:)): rules?.isReadOnly == false
            default: super.validateUserInterfaceItem(item)
            }
        }
    }
#else
    /// Writes into the chosen cell. It is there only for that.
    struct GridField: View {
        let text: String
        let hasLines: Bool
        let isMono: Bool
        let keyboard: UIKeyboardType
        let label: String
        let onEnd: (String, GridStep) -> Void
        @State private var draft: String?
        @State private var isDone = false
        @FocusState private var isFocused: Bool

        var body: some View {
            let shown = Binding(get: { draft ?? text }, set: { draft = $0 })
            Group {
                if hasLines { TextField("", text: shown, axis: .vertical) } else { TextField("", text: shown) }
            }
            .textFieldStyle(.plain)
            .font(.memo(12, .regular, isMono ? .mono : .sans))
            .foregroundStyle(.ink)
            .keyboardType(keyboard)
            .textInputAutocapitalization(keyboard == .default ? nil : .never)
            .submitLabel(.done)
            .focused($isFocused)
            .onSubmit { finish(.stay) }
            .onChange(of: isFocused) { if !isFocused { finish(.stay) } }
            .onAppear { isFocused = true }
            .accessibilityLabel(label)
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .background(.popover)
        }

        private func finish(_ step: GridStep) {
            guard !isDone else { return }
            isDone = true
            onEnd(draft ?? text, step)
        }
    }
#endif
