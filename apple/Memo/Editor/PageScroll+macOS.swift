#if os(macOS)
    import MemoKit
    import SwiftUI

    /// Scrolls the head of a memo and its text together. Only the part of the text that can be seen is drawn.
    struct PageScroll: NSViewRepresentable {
        let editor: BodyEditor
        let head: AnyView
        let layout: PageLayout
        let shortcuts: ShortcutSet
        let label: String
        @Binding var metrics: ThumbMetrics
        let scroller: PageScroller

        func makeNSView(context: Context) -> NSScrollView {
            let scroll = NSScrollView()
            scroll.drawsBackground = false
            scroll.hasVerticalScroller = false
            scroll.automaticallyAdjustsContentInsets = false
            let page = PageView(editor: editor)
            scroll.documentView = page
            scroll.contentView.postsBoundsChangedNotifications = true
            page.watch(scroll)
            page.onScroll = { metrics in
                Task { self.metrics = metrics }
            }
            scroller.scroll = { [weak scroll] place in
                guard let scroll else { return }
                scroll.contentView.scroll(to: CGPoint(x: 0, y: place))
                scroll.reflectScrolledClipView(scroll.contentView)
            }
            editor.view = page.text
            editor.showEverything()
            return scroll
        }

        func updateNSView(_ scroll: NSScrollView, context: Context) {
            guard let page = scroll.documentView as? PageView else { return }
            page.layoutRules = layout
            page.setHead(AnyView(head.environment(\.self, context.environment)))
            page.text.isEditable = editor.isEditable
            page.text.shortcuts = shortcuts
            page.text.setAccessibilityLabel(label)
            page.text.slots.surroundings.values = context.environment
        }
    }

    /// The text of a cell, a column or another part of a block. It is as high as its lines.
    struct PartView: NSViewRepresentable {
        let editor: BodyEditor
        let isEditable: Bool

        func makeNSView(context: Context) -> MemoTextView {
            let text = MemoTextView(editor: editor)
            text.isVerticallyResizable = false
            editor.view = text
            editor.showEverything()
            return text
        }

        func updateNSView(_ text: MemoTextView, context: Context) {
            if editor.view !== text {
                editor.view = text
                editor.showEverything()
            }
            text.isEditable = isEditable
            text.slots.surroundings.values = context.environment
        }
    }

    final class PageView: NSView {
        let text: MemoTextView
        var layoutRules = PageLayout() { didSet { if layoutRules != oldValue { needsLayout = true } } }
        var onScroll: (ThumbMetrics) -> Void = { _ in }
        private let editor: BodyEditor
        private let head = NSHostingView(rootView: AnyView(EmptyView()))
        private var headView = AnyView(EmptyView())
        private var headHeight = 0.0
        private var observers: [any NSObjectProtocol] = []

        init(editor: BodyEditor) {
            self.editor = editor
            text = MemoTextView(editor: editor)
            super.init(frame: .zero)
            addSubview(head)
            addSubview(text)
        }

        @available(*, unavailable) required init?(coder: NSCoder) { fatalError("init(coder:)") }

        isolated deinit { for observer in observers { NotificationCenter.default.removeObserver(observer) } }

        override var isFlipped: Bool { true }

        func watch(_ scroll: NSScrollView) {
            text.postsFrameChangedNotifications = true
            scroll.contentView.postsFrameChangedNotifications = true
            let changes: [(Notification.Name, NSView)] = [
                (NSView.frameDidChangeNotification, text), (NSView.frameDidChangeNotification, scroll.contentView),
                (NSView.boundsDidChangeNotification, scroll.contentView),
            ]
            observers = changes.map { name, view in
                NotificationCenter.default.addObserver(forName: name, object: view, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated {
                        if name == NSView.boundsDidChangeNotification { self?.tellMetrics() } else { self?.arrange() }
                    }
                }
            }
        }

        func setHead(_ view: AnyView) {
            headView = view
            head.rootView = AnyView(
                view.frame(width: inner).fixedSize(horizontal: false, vertical: true)
                    .onGeometryChange(for: Double.self) { $0.size.height } action: { [weak self] height in
                        guard let self, headHeight != height else { return }
                        headHeight = height
                        arrange()
                    })
        }

        private var clipSize: CGSize { enclosingScrollView?.contentView.bounds.size ?? .zero }
        private var inner: Double { layoutRules.inner(of: clipSize.width) }
        private var lastInner = 0.0

        override func layout() {
            super.layout()
            arrange()
        }

        private func arrange() {
            let inner = inner
            guard inner > 0 else { return }
            if lastInner != inner {
                lastInner = inner
                setHead(headView)
            }
            let left = (clipSize.width - inner) / 2
            head.frame = CGRect(x: left, y: layoutRules.top, width: inner, height: headHeight)
            let top = layoutRules.top + headHeight + 16
            if text.frame.origin != CGPoint(x: left, y: top) { text.setFrameOrigin(CGPoint(x: left, y: top)) }
            if text.frame.width != inner { text.setFrameSize(CGSize(width: inner, height: text.frame.height)) }
            let height = max(clipSize.height, text.frame.maxY + layoutRules.top)
            if frame.size != CGSize(width: clipSize.width, height: height) { setFrameSize(CGSize(width: clipSize.width, height: height)) }
            tellMetrics()
        }

        private func tellMetrics() {
            guard let clip = enclosingScrollView?.contentView else { return }
            onScroll(ThumbMetrics(offset: clip.bounds.minY, visible: clip.bounds.height, content: frame.height))
            text.placeBlocks()
        }

        /// A press below the text goes on writing at its end.
        override func mouseDown(with event: NSEvent) {
            guard convert(event.locationInWindow, from: nil).y > text.frame.maxY, editor.isEditable else { return super.mouseDown(with: event) }
            editor.focusEnd()
        }
    }

    final class MemoTextView: NSTextView {
        private let editor: BodyEditor
        private let content = NSTextContentStorage()
        private let lines = LineProvider()
        let slots: BlockSlots
        var shortcuts = ShortcutSet.notes

        init(editor: BodyEditor) {
            self.editor = editor
            slots = BlockSlots(editor: editor)
            let container = NSTextContainer(size: CGSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
            container.widthTracksTextView = true
            container.lineFragmentPadding = 0
            let layout = NSTextLayoutManager()
            layout.textContainer = container
            content.addTextLayoutManager(layout)
            super.init(frame: .zero, textContainer: container)
            layout.delegate = lines
            content.delegate = lines
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))

            isVerticallyResizable = true
            isHorizontallyResizable = false
            minSize = CGSize(width: 0, height: 24)
            maxSize = CGSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
            textContainerInset = .zero
            drawsBackground = false
            isRichText = true
            importsGraphics = false
            allowsUndo = false
            usesFontPanel = false
            usesRuler = false
            isAutomaticQuoteSubstitutionEnabled = false
            isAutomaticDashSubstitutionEnabled = false
            isAutomaticTextReplacementEnabled = false
            isAutomaticLinkDetectionEnabled = false
            isAutomaticDataDetectionEnabled = false
            insertionPointColor = Tone.ink.platform
            selectedTextAttributes = [.backgroundColor: Tone.selection.platform]
        }

        @available(*, unavailable) required init?(coder: NSCoder) { fatalError("init(coder:)") }

        // MARK: - Layout

        override func layout() {
            super.layout()
            placeBlocks()
        }

        override func setFrameSize(_ size: NSSize) {
            super.setFrameSize(size)
            if editor.part != nil { placeBlocks() }
        }

        func placeBlocks() {
            guard let textLayoutManager, bounds.width > 0 else { return }
            slots.place(in: self, textLayoutManager, origin: textContainerOrigin, visible: editor.part == nil ? visibleRect : bounds)
            guard editor.part != nil else { return }
            textLayoutManager.ensureLayout(for: textLayoutManager.documentRange)
            editor.setHeight(Double(textLayoutManager.usageBoundsForTextContainer.height))
        }

        // MARK: - Typing

        override func shouldChangeText(in range: NSRange, replacementString: String?) -> Bool {
            guard let replacementString else { return true }
            return editor.shouldChange(range, replacementString) && super.shouldChangeText(in: range, replacementString: replacementString)
        }

        override func didChangeText() {
            super.didChangeText()
            editor.didChange()
        }

        override func unmarkText() {
            super.unmarkText()
            editor.didChange()
        }

        override func setSelectedRanges(_ ranges: [NSValue], affinity: NSSelectionAffinity, stillSelecting: Bool) {
            super.setSelectedRanges(ranges, affinity: affinity, stillSelecting: stillSelecting)
            if !stillSelecting { editor.didChoose() }
        }

        override func deleteBackward(_ sender: Any?) { if !editor.removeBackward() { super.deleteBackward(sender) } }
        override func insertTab(_ sender: Any?) {
            if editor.state.isInItem { return editor.indent(isDeeper: true) }
            if editor.block?.step(from: editor, by: 1) != true { editor.insert("\t") }
        }

        override func insertBacktab(_ sender: Any?) {
            if !editor.state.isInItem, editor.block?.step(from: editor, by: -1) == true { return }
            editor.indent(isDeeper: false)
        }

        override func moveUp(_ sender: Any?) { move(isUp: true) { super.moveUp(sender) } }
        override func moveDown(_ sender: Any?) { move(isUp: false) { super.moveDown(sender) } }
        override func moveLeft(_ sender: Any?) { move(isUp: true) { super.moveLeft(sender) } }
        override func moveRight(_ sender: Any?) { move(isUp: false) { super.moveRight(sender) } }

        /// Goes from the edge of a part to what is around it, and from the text into a block with parts.
        private func move(isUp: Bool, _ move: () -> Void) {
            let before = selectedRange()
            move()
            if selectedRange() == before, before.length == 0 { editor.block?.leave(editor, isUp: isUp) }
            if selectedRange() != before, let block = editor.blockAtCaret, !block.parts.isEmpty { block.focusFirst(atEnd: isUp) }
        }
        override func insertLineBreak(_ sender: Any?) { editor.breakSoftly() }

        override func keyDown(with event: NSEvent) {
            if event.keyCode == 36, event.modifierFlags.contains(.shift), !hasMarkedText() { return editor.breakSoftly() }
            super.keyDown(with: event)
        }

        override func performKeyEquivalent(with event: NSEvent) -> Bool {
            guard window?.firstResponder === self, editor.isEditable else { return super.performKeyEquivalent(with: event) }
            var modifiers: EventModifiers = []
            if event.modifierFlags.contains(.command) { modifiers.insert(.command) }
            if event.modifierFlags.contains(.shift) { modifiers.insert(.shift) }
            if event.modifierFlags.contains(.option) { modifiers.insert(.option) }
            let letter = event.characters(byApplyingModifiers: [])?.lowercased()
            guard let key = EditorKey.all(shortcuts).first(where: { $0.key == letter && $0.modifiers == modifiers }) else {
                return super.performKeyEquivalent(with: event)
            }
            key.run(editor)
            return true
        }

        // MARK: - The clipboard and undoing

        override func copy(_ sender: Any?) { Clipboard.copy(editor.chosenText) }

        override func cut(_ sender: Any?) {
            copy(sender)
            editor.cut()
        }

        override func paste(_ sender: Any?) { if let text = NSPasteboard.general.string(forType: .string) { editor.insert(text) } }
        override func pasteAsPlainText(_ sender: Any?) { paste(sender) }
        override var undoManager: UndoManager? { editor.undoManager }
        @objc func undo(_ sender: Any?) { editor.undo() }
        @objc func redo(_ sender: Any?) { editor.redo() }

        override func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
            switch item.action {
            case #selector(undo(_:)): editor.undoManager.canUndo
            case #selector(redo(_:)): editor.undoManager.canRedo
            case #selector(paste(_:)): editor.isEditable
            default: super.validateUserInterfaceItem(item)
            }
        }

        // MARK: - The pointer and the focus

        override func mouseDown(with event: NSEvent) {
            let point = convert(event.locationInWindow, from: nil)
            if let (start, x) = lines.line(at: point, in: self),
                let press = editor.pressMarker(at: x, of: bounds.width, line: editor.text.index(at: start))
            {
                return press()
            }
            super.mouseDown(with: event)
        }

        override func mouseMoved(with event: NSEvent) {
            super.mouseMoved(with: event)
            guard editor.part == nil, let (start, _) = lines.line(at: convert(event.locationInWindow, from: nil), in: self) else { return editor.hover(nil) }
            let line = editor.text.lines[editor.text.index(at: start)]
            editor.hover(line.isHeading && line.path.isEmpty ? line.key : nil)
        }

        override func mouseExited(with event: NSEvent) {
            super.mouseExited(with: event)
            editor.hover(nil)
        }

        override func becomeFirstResponder() -> Bool {
            let isDone = super.becomeFirstResponder()
            if isDone {
                editor.isFocused = true
                editor.didChoose()
            }
            return isDone
        }

        override func resignFirstResponder() -> Bool {
            let isDone = super.resignFirstResponder()
            if isDone {
                editor.isFocused = false
                editor.didChoose()
            }
            return isDone
        }
    }

    extension MemoTextView: EditorView {
        var letters: NSTextStorage { content.textStorage ?? NSTextStorage() }

        var chosen: NSRange {
            get { selectedRange() }
            set { if newValue != selectedRange() { setSelectedRange(newValue) } }
        }

        var isComposing: Bool { hasMarkedText() }

        func change(_ work: () -> Void) {
            content.performEditingTransaction(work)
            needsDisplay = true
        }

        func setTyping(_ attributes: [NSAttributedString.Key: Any]) { typingAttributes = attributes }
        func setCaretHidden(_ isHidden: Bool) { insertionPointColor = (isHidden ? Tone.clear : .ink).platform }

        func frame(of range: Range<Int>) -> CGRect? {
            guard let window, let content = window.contentView else { return nil }
            let frame = content.convert(window.convertFromScreen(firstRect(forCharacterRange: NSRange(range), actualRange: nil)), from: nil)
            return content.isFlipped ? frame : CGRect(x: frame.minX, y: content.bounds.height - frame.maxY, width: frame.width, height: frame.height)
        }

        func showCaret() { scrollRangeToVisible(selectedRange()) }

        func showTop(of range: Range<Int>) {
            scrollRangeToVisible(NSRange(range))
            guard let scroll = enclosingScrollView, let frame = frame(of: range), let content = window?.contentView else { return }
            let clip = scroll.contentView
            let top = frame.minY - content.convert(clip.convert(clip.bounds, to: nil), from: nil).minY
            let most = max(0, (scroll.documentView?.frame.height ?? 0) - clip.bounds.height)
            clip.scroll(to: CGPoint(x: 0, y: min(most, max(0, clip.bounds.minY + top - 16))))
            scroll.reflectScrolledClipView(clip)
        }

        func takeFocus() { window?.makeFirstResponder(self) }
        func leaveFocus() { window?.makeFirstResponder(nil) }
    }
#endif
