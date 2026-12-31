import MemoKit
import SwiftUI

/// What the menu bar does with the window in front, and the keys for it.
struct MemoMenus: SwiftUI.Commands {
    @FocusedValue(Navigator.self) private var navigator
    @FocusedValue(\.memoCommands) private var commands
    @FocusedValue(\.find) private var find
    @Environment(\.openWindow) private var openWindow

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
        CommandGroup(after: .textEditing) { Button(name("find.open")) { find?() }.keyboardShortcut("f").disabled(find == nil) }
        #if os(macOS)
            CommandGroup(replacing: .appSettings) {
                Button(name("app.settings")) { navigator?.open(.settings(nil, webhookId: nil)) }.keyboardShortcut(",").disabled(navigator == nil)
            }
        #endif
        CommandGroup(before: .toolbar) {
            Button(name("search")) { navigator?.dialog = .search }.keyboardShortcut("k").disabled(navigator == nil)
            Button(name("app.back")) { navigator?.goBack() }.keyboardShortcut("[").disabled(navigator?.past.isEmpty ?? true)
            Button(name("app.forward")) { navigator?.goForward() }.keyboardShortcut("]").disabled(navigator?.future.isEmpty ?? true)
            Divider()
        }
    }

    private func name(_ key: String) -> String { (commands?.words ?? Words(.preferred))(key) }
}

extension FocusedValues {
    @Entry var memoCommands: MemoCommands?
    /// Opens the search in the memo that shows.
    @Entry var find: (() -> Void)?
}
