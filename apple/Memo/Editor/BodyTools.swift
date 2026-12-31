import MemoKit
import SwiftUI

/// Puts a table into the text, or makes one of the chosen lines, and changes the one that the caret is in.
struct TableButton: View {
    let editor: BodyEditor
    var line = CellLine.trailing
    var width = 36.0
    var place = FloatingPlace.below
    @Environment(\.words) private var words

    private var table: TableCommands? {
        var editor: BodyEditor? = editor
        while let current = editor {
            if let block = current.block, let commands = TableCommands(block) { return commands }
            editor = current.block?.editor
        }
        return nil
    }

    var body: some View {
        let state = editor.state
        if let table {
            BoxMenu(place: place, alignsEnd: false) {
                MenuRows(actions: table.actions(words))
            } label: { isOpen in
                BarIconFace(.table2, line: line, isActive: true, isOpen: isOpen, width: width)
            }
            .accessibilityLabel(words("blockName.table"))
            .disabled(!editor.isEditable)
        } else {
            BarIconButton(words(state.canMakeTable ? "tableAction.fromText" : "blockName.table"), .table2, line: line, width: width) {
                if state.canMakeTable { editor.makeTable() } else { BlockCommand.run("table", in: editor) }
            }
            .disabled(!editor.isEditable || state.kind == "codeBlock")
        }
    }
}

/// Changes the memo at large: its headings, its checklists and the columns around the caret.
struct TextToolsButton: View {
    private static let maxColumns = 5

    let editor: BodyEditor
    var line = CellLine.trailing
    var width = 36.0
    var place = FloatingPlace.below
    @Environment(\.words) private var words

    var body: some View {
        BoxMenu(place: place) {
            MenuRows(actions: actions)
        } label: { isOpen in
            BarIconFace(.ellipsis, line: line, isOpen: isOpen, width: width)
        }
        .accessibilityLabel(words("tool.open"))
    }

    private var actions: [MenuAction] {
        let (state, root) = (editor.state, editor.root)
        let canChange = editor.isEditable
        var actions = [
            MenuAction("foldAll", words("tool.foldAll"), isDisabled: !root.state.hasHeadings) { root.foldAll(true) },
            MenuAction("unfoldAll", words("tool.unfoldAll"), isDisabled: !root.state.hasHeadings) { root.foldAll(false) },
        ]
        actions += ChecklistAction.allCases.map { action in
            MenuAction(
                action.rawValue, words("tool.\(action.rawValue)"), isDestructive: action == .removeChecked, isDisabled: !canChange || !state.hasChecklist,
                isApart: action == .checkAll
            ) { editor.change(action) }
        }
        if state.columnCount > 0 {
            actions += ColumnAction.allCases.map { action in
                MenuAction(
                    action.rawValue, words("tool.\(action.rawValue)"), isDestructive: action == .columnRemove,
                    isDisabled: !canChange || action == .columnAdd && state.columnCount == Self.maxColumns, isApart: action == .columnAdd
                ) { editor.change(action) }
            }
        }
        return actions
    }
}

/// The things that have to be chosen or made before they can stand in the text, for a finger.
struct InsertButton: View {
    let editor: BodyEditor
    @Environment(\.words) private var words

    var body: some View {
        BoxMenu(place: .above, alignsEnd: false) {
            MenuRows(
                actions: InsertKind.allCases.filter { !$0.isOfWholeMemo || !editor.isWithinShared }.map { kind in
                    MenuAction(kind.rawValue, words("blockName.\(kind.rawValue)"), kind.icon) { editor.root.insertRequest = kind }
                })
        } label: { isOpen in
            BarIconFace(.paperclip, line: .leading, isOpen: isOpen, width: 48)
        }
        .accessibilityLabel(words("insertMenu"))
    }
}
