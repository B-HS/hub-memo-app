import MemoKit
import SwiftUI

/// What the menu bar does with the window in front, and the keys for it.
struct MemoMenus: SwiftUI.Commands {
    @FocusedValue(Navigator.self) private var navigator
    @FocusedValue(\.memoCommands) private var commands
    @FocusedValue(\.find) private var find
    @Environment(\.openWindow) private var openWindow

    #if os(macOS)
        private static let findKeys: EventModifiers = .command
    #else
        /// The system has its own search on Command F there.
        private static let findKeys: EventModifiers = [.command, .shift]
    #endif

    var body: some SwiftUI.Commands {
        CommandGroup(replacing: .newItem) {
            Button(name("createMemo")) { commands?.openNewMemo() }.keyboardShortcut("n", modifiers: .option).disabled(commands == nil)
            Button(name("quickNote")) { navigator?.dialog = .quickNote(QuickNote()) }.keyboardShortcut("n", modifiers: [.option, .shift])
                .disabled(navigator == nil)
            Button(name("createFolder")) { navigator?.dialog = .createFolder(parentId: nil) }.keyboardShortcut("n", modifiers: [.command, .shift])
                .disabled(navigator == nil)
            #if os(macOS)
                Divider()
                Button(name("app.newWindow")) { openWindow(id: "memo") }.keyboardShortcut("n")
            #endif
        }
        CommandGroup(after: .textEditing) { Button(name("find.open")) { find?() }.keyboardShortcut("f", modifiers: Self.findKeys).disabled(find == nil) }
        #if os(macOS)
            CommandGroup(replacing: .appSettings) {
                Button(name("app.settings")) { navigator?.open(.settings(nil, webhookId: nil)) }.keyboardShortcut(",").disabled(navigator == nil)
            }
        #endif
        #if os(macOS)
            CommandGroup(after: .windowSize) {
                Toggle(name("app.float"), isOn: Binding { navigator?.isFloating ?? false } set: { float($0) }).keyboardShortcut("t", modifiers: [.command, .option])
                    .disabled(navigator == nil)
            }
        #endif
        CommandGroup(before: .toolbar) {
            Button(name("search")) { navigator?.dialog = .search }.keyboardShortcut("k").disabled(navigator == nil)
            Button(name("app.back")) { navigator?.goBack() }.keyboardShortcut("[").disabled(navigator?.past.isEmpty ?? true)
            Button(name("app.forward")) { navigator?.goForward() }.keyboardShortcut("]").disabled(navigator?.future.isEmpty ?? true)
            Divider()
        }
    }

    #if os(macOS)
        /// Keeps the window in front over those of other apps, also over one that fills the screen.
        private func float(_ isOn: Bool) {
            navigator?.isFloating = isOn
            NSApp.keyWindow?.level = isOn ? .floating : .normal
            if isOn { NSApp.keyWindow?.collectionBehavior.insert(.fullScreenAuxiliary) } else { NSApp.keyWindow?.collectionBehavior.remove(.fullScreenAuxiliary) }
        }
    #endif

    private func name(_ key: String) -> String { (commands?.words ?? Words(.preferred))(key) }
}

extension FocusedValues {
    @Entry var memoCommands: MemoCommands?
    /// Opens the search in the memo that shows.
    @Entry var find: (() -> Void)?
}
