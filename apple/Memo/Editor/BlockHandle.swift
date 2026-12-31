#if os(macOS)
    import MemoKit
    import SwiftUI

    /// The block under the pointer, and where it goes when it is dragged.
    @Observable final class BlockHandleState {
        struct Drop {
            let unit: BodyUnit
            let isAfter: Bool
            /// From the top of the text.
            let y: Double
        }

        @ObservationIgnored let editor: BodyEditor
        private(set) var unit: BodyUnit?
        var isOpen = false
        var isDragged = false
        /// What the page does, which knows where the lines are.
        @ObservationIgnored var place: (BodyUnit?) -> Void = { _ in }
        @ObservationIgnored var drop: (Double) -> Drop? = { _ in nil }
        @ObservationIgnored var showDrop: (Drop?) -> Void = { _ in }

        init(editor: BodyEditor) { self.editor = editor }

        var isBusy: Bool { isOpen || isDragged }

        func show(_ unit: BodyUnit?) {
            if unit != self.unit { self.unit = unit }
            place(unit)
        }
    }

    /// Moves, copies or removes the block under the pointer. It can be dragged, and a press opens its menu.
    struct BlockHandle: View {
        @Bindable var state: BlockHandleState
        @DatabaseTools private var tools
        @Environment(Toasts.self) private var toasts
        @Environment(\.words) private var words

        private var editor: BodyEditor { state.editor }

        var body: some View {
            Hovering { isHovered in
                Icon(.gripVertical, size: 14).foregroundStyle(isHovered || state.isBusy ? Tone.ink : .mutedInk).frame(width: 24, height: 24)
                    .background(isHovered || state.isBusy ? Tone.muted : .clear, in: .rect(cornerRadius: 2))
                    .contentShape(.rect)
            }
            .gesture(
                DragGesture(minimumDistance: 4, coordinateSpace: .global)
                    .onChanged { drag in
                        state.isDragged = true
                        state.showDrop(state.drop(drag.location.y))
                    }
                    .onEnded { drag in
                        state.showDrop(nil)
                        state.isDragged = false
                        if let unit = state.unit, let drop = state.drop(drag.location.y) {
                            editor.moveGroup(editor.group(around: unit), beside: drop.unit, isAfter: drop.isAfter)
                        }
                        state.show(nil)
                    }
            )
            .simultaneousGesture(TapGesture().onEnded { open() })
            .box(isPresented: $state.isOpen, alignsEnd: false) { MenuFrame { MenuRows(actions: actions) } }
            .onChange(of: editor.changeCount) { if !state.isBusy { state.show(nil) } }
            .accessibilityElement()
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel(words("blockHandle"))
            .accessibilityAction { open() }
        }

        /// Shows what the menu is about. Several chosen blocks stay chosen when the handle is one of theirs.
        private func open() {
            guard let unit = state.unit else { return }
            if editor.group(around: unit) == unit { editor.chooseGroup(unit) }
            editor.view?.takeFocus()
            state.isOpen = true
        }

        private var actions: [MenuAction] {
            guard let unit = state.unit, editor.text.lines.indices.contains(unit.lines.upperBound - 1) else { return [] }
            let group = editor.group(around: unit)
            let line = editor.text.lines[group.lines.lowerBound]
            func act(_ work: @escaping () -> Void) -> () -> Void {
                {
                    work()
                    state.show(nil)
                }
            }
            var actions = [
                MenuAction("up", words("blockMoveUp"), .arrowUp, isDisabled: editor.text.neighbor(of: group, isDown: false) == nil, action: act {
                    editor.moveGroup(group, isDown: false)
                }),
                MenuAction("down", words("blockMoveDown"), .arrowDown, isDisabled: editor.text.neighbor(of: group, isDown: true) == nil, action: act {
                    editor.moveGroup(group, isDown: true)
                }),
                MenuAction("copy", words("blockDuplicate"), .copy, action: act { editor.duplicateGroup(group) }),
                MenuAction("move", words("moveBlocks.open"), .fileOutput, action: act { editor.root.moveRequest = editor.names(of: group) }),
            ]
            if group == unit {
                let key = line.blockId
                if editor.root.marks.canTalk {
                    actions.append(MenuAction("comment", words("comment.add"), .messageSquarePlus, action: act { editor.root.marks.onStart(ThreadPlace(blockId: key)) }))
                }
                actions.append(
                    MenuAction("link", words("blockLink.copy"), .link2, action: act {
                        Clipboard.copy(MemoRoute.page(PagePlace(pageId: editor.body.pageId, blockId: key)).url.absoluteString)
                        toasts.show(Toast(text: words("blockLink.copied"), kind: .success))
                    }))
                if editor.canShare(unit) { actions.append(MenuAction("share", words("synced.make"), .repeat2, action: act { editor.share(unit) })) }
                if let found = editor.convertible(unit) {
                    let pageId = editor.body.pageId
                    actions.append(
                        MenuAction("convert", words("database.convertBlock"), .database, action: act { Task { await tools.convertBlock(found.blockId, of: pageId, named: found.title) } }))
                }
            }
            return actions + [MenuAction("remove", words("remove"), .trash2, isDestructive: true, action: act { editor.removeGroup(group) })]
        }
    }
#endif
