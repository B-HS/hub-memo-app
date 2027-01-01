#if os(macOS)
    import Carbon.HIToolbox
    import MemoKit
    import SwiftUI

    /// Keys that work in every app.
    nonisolated struct HotKey: Codable, Hashable, Sendable {
        var code: UInt32
        /// As Carbon counts them.
        var modifiers: UInt32
        /// The key as it is written on the keyboard.
        var name: String

        static let quickNote = HotKey(code: UInt32(kVK_ANSI_N), modifiers: UInt32(controlKey | optionKey), name: "N")
        static let search = HotKey(code: UInt32(kVK_ANSI_K), modifiers: UInt32(controlKey | optionKey), name: "K")

        private static let signs: [(flag: NSEvent.ModifierFlags, key: Int, sign: String)] = [
            (.control, controlKey, "⌃"), (.option, optionKey, "⌥"), (.shift, shiftKey, "⇧"), (.command, cmdKey, "⌘"),
        ]
        private static let names: [Int: String] = [
            kVK_Space: "Space", kVK_Return: "↩", kVK_Tab: "⇥", kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
        ]

        init(code: UInt32, modifiers: UInt32, name: String) { (self.code, self.modifiers, self.name) = (code, modifiers, name) }

        /// Nothing for keys that would be missed while typing.
        init?(_ event: NSEvent) {
            let held = Self.signs.filter { event.modifierFlags.contains($0.flag) }
            guard held.contains(where: { $0.key != shiftKey }) else { return nil }
            let letter = event.charactersIgnoringModifiers?.uppercased() ?? ""
            self.init(
                code: UInt32(event.keyCode), modifiers: UInt32(held.reduce(0) { $0 | $1.key }), name: Self.names[Int(event.keyCode)] ?? letter)
        }

        var shown: String { Self.signs.filter { modifiers & UInt32($0.key) != 0 }.map(\.sign).joined() + name }
    }

    /// What the keys do, and which ones the user has chosen. Without keys the system hears nothing of it.
    enum HotKeyAct: UInt32, CaseIterable {
        case quickNote = 1
        case search

        private var place: String { self == .quickNote ? DeviceKey.quickNoteKeys : DeviceKey.searchKeys }

        var keys: HotKey? {
            get {
                guard let kept = UserDefaults.standard.data(forKey: place) else { return self == .quickNote ? .quickNote : .search }
                return try? JSONDecoder().decode(HotKey?.self, from: kept)
            }
            nonmutating set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: place) }
        }
    }

    /// Tells the system which keys belong to the app.
    final class HotKeys {
        static let shared = HotKeys()
        private static let signature = OSType(0x4D45_4D4F)

        private var held: [HotKeyAct: EventHotKeyRef] = [:]
        private var handler: EventHandlerRef?
        private var onPress: (HotKeyAct) -> Void = { _ in }

        func begin(_ onPress: @escaping (HotKeyAct) -> Void) {
            self.onPress = onPress
            guard handler == nil else { return }
            var kind = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(), hearHotKey, 1, &kind, nil, &handler)
            hold()
        }

        fileprivate func press(_ number: UInt32) { if let act = HotKeyAct(rawValue: number) { onPress(act) } }

        /// Whether the system has given all of them. Another app can have the same.
        @discardableResult
        func hold() -> Bool {
            release()
            var isGood = true
            for act in HotKeyAct.allCases {
                guard let keys = act.keys else { continue }
                var ref: EventHotKeyRef?
                let id = EventHotKeyID(signature: Self.signature, id: act.rawValue)
                let status = RegisterEventHotKey(keys.code, keys.modifiers, id, GetApplicationEventTarget(), 0, &ref)
                if status == noErr, let ref { held[act] = ref } else { isGood = false }
            }
            return isGood
        }

        /// While the user chooses keys, pressing them must reach the field.
        func release() {
            for ref in held.values { UnregisterEventHotKey(ref) }
            held = [:]
        }
    }

    /// The system calls it on the main thread. It has to be a plain function, because C knows no actors.
    nonisolated private func hearHotKey(_ next: EventHandlerCallRef?, _ event: EventRef?, _ data: UnsafeMutableRawPointer?) -> OSStatus {
        var id = EventHotKeyID()
        GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
        let number = id.id
        MainActor.assumeIsolated { HotKeys.shared.press(number) }
        return noErr
    }

    /// Takes the next keys that are pressed.
    struct HotKeyField: View {
        let label: String
        let act: HotKeyAct
        @State private var keys: HotKey?
        @State private var isListening = false
        @State private var monitor: Any?
        @Environment(Toasts.self) private var toasts
        @Environment(\.words) private var words

        init(_ label: String, act: HotKeyAct) {
            (self.label, self.act) = (label, act)
            _keys = State(initialValue: act.keys)
        }

        var body: some View {
            HStack(spacing: 4) {
                Button { if isListening { stop() } else { listen() } } label: {
                    Hovering { isHovered in
                        Text(verbatim: isListening ? words("app.menuBar.press") : keys?.shown ?? words("app.menuBar.noKeys")).text(.xs, .regular, keys == nil || isListening ? .sans : .mono)
                            .foregroundStyle(isListening ? .signal : keys == nil ? .mutedInk : .ink)
                            .padding(.horizontal, 10)
                            .frame(minWidth: 128, minHeight: 32)
                            .background(isHovered ? Tone.muted.faded(0.6) : .card)
                            .overlay { Rectangle().strokeBorder(isListening ? .signal : .field) }
                            .contentShape(.rect)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(label)
                .accessibilityValue(keys?.shown ?? words("app.menuBar.noKeys"))
                IconButton(words("app.menuBar.clear"), .x, size: .sm) { choose(nil) }.disabled(keys == nil)
            }
            .onDisappear(perform: stop)
        }

        private func listen() {
            HotKeys.shared.release()
            isListening = true
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
                if Int(event.keyCode) == kVK_Escape { stop() } else if let keys = HotKey(event) { choose(keys) }
                return nil
            }
        }

        private func stop() {
            guard let monitor else { return }
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
            isListening = false
            HotKeys.shared.hold()
        }

        private func choose(_ next: HotKey?) {
            act.keys = next
            keys = next
            stop()
            if !HotKeys.shared.hold() { toasts.fail(words("app.menuBar.taken")) }
        }
    }
#endif
