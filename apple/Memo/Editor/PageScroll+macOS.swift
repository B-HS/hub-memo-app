#if os(macOS)
    import MemoKit
    import SwiftUI

    /// Scrolls the head of a memo and its text together. Only the part of the text that can be seen is drawn.
    struct PageScroll: NSViewRepresentable {
        let editor: BodyEditor
        let parts: PageParts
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
            page.setParts(parts.with(context.environment))
            scroll.appearance = NSAppearance(named: context.environment.colorScheme == .dark ? .darkAqua : .aqua)
            page.text.isEditable = editor.isEditable
            page.text.shortcuts = shortcuts
            page.text.setAccessibilityLabel(label)
            page.text.slots.surroundings.values = context.environment
            page.setSurroundings(context.environment)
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
        var layoutRules = PageLayout() {
            didSet {
                guard layoutRules != oldValue else { return }
                needsLayout = true
                needsDisplay = true
            }
        }
        var onScroll: (ThumbMetrics) -> Void = { _ in }
        private let editor: BodyEditor
        private let head = NSHostingView(rootView: AnyView(EmptyView()))
        private let foot = NSHostingView(rootView: AnyView(EmptyView()))
        private let side = NSHostingView(rootView: AnyView(EmptyView()))
        private var parts = PageParts()
        private var coverHeight = 0.0
        private var sideHeight = 0.0
        private var headHeight = 0.0
        private var footHeight = 0.0
        private let handle: BlockHandleState
        private let handleView: NSHostingView<AnyView>
        private let dropLine = NSView()
        private var observers: [any NSObjectProtocol] = []

        init(editor: BodyEditor) {
            self.editor = editor
            text = MemoTextView(editor: editor)
            handle = BlockHandleState(editor: editor)
            handleView = NSHostingView(rootView: AnyView(EmptyView()))
            super.init(frame: .zero)
            addSubview(head)
            addSubview(text)
            addSubview(foot)
            addSubview(side)
            addSubview(handleView)
            addSubview(dropLine)
            handleView.isHidden = true
            dropLine.isHidden = true
            dropLine.wantsLayer = true
            handle.place = { [weak self] in self?.placeHandle($0) }
            handle.drop = { [weak self] in self?.findDrop(near: $0) }
            handle.showDrop = { [weak self] in self?.showDrop($0) }
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
        }

        func setSurroundings(_ values: EnvironmentValues) { handleView.rootView = AnyView(BlockHandle(state: handle).environment(\.self, values)) }

        override func mouseMoved(with event: NSEvent) {
            super.mouseMoved(with: event)
            guard !handle.isBusy, editor.isEditable else { return }
            let point = text.convert(event.locationInWindow, from: nil)
            handle.show(text.lineIndex(at: point).map(editor.text.unit(at:)))
        }

        override func mouseExited(with event: NSEvent) {
            super.mouseExited(with: event)
            if !handle.isBusy { handle.show(nil) }
        }

        private func placeHandle(_ unit: BodyUnit?) {
            guard let unit, let place = text.frame(ofLine: unit.lines.lowerBound) else { return handleView.isHidden = true }
            let isMarked = editor.text.lines[unit.lines.lowerBound].path.last.map { $0.list != nil || $0.kind == "details" } ?? false
            let left = editor.indent(of: unit.lines.lowerBound) - (isMarked ? 48 : 24)
            handleView.frame = CGRect(
                x: text.frame.minX + left, y: text.frame.minY + place.frame.minY + (min(place.row, 36) - 24) / 2, width: 24, height: 24)
            handleView.isHidden = false
        }

        /// The edge of a block that is nearest to a height in the window, as SwiftUI counts it.
        private func findDrop(near height: Double) -> BlockHandleState.Drop? {
            guard let content = window?.contentView else { return nil }
            let y = Double(text.convert(CGPoint(x: 0, y: content.isFlipped ? height : content.bounds.height - height), from: content).y)
            var best: (drop: BlockHandleState.Drop, distance: Double)?
            for (index, unit) in editor.text.units.enumerated() where !editor.isHidden(index) {
                guard let first = text.frame(ofLine: unit.lines.lowerBound) else { continue }
                let last = unit.lines.reversed().lazy.compactMap { self.text.frame(ofLine: $0) }.first ?? first
                for (isAfter, edge) in [(false, Double(first.frame.minY)), (true, Double(last.frame.maxY))] where abs(edge - y) < best?.distance ?? .infinity {
                    best = (BlockHandleState.Drop(unit: unit, isAfter: isAfter, y: edge), abs(edge - y))
                }
            }
            return best?.drop
        }

        private func showDrop(_ drop: BlockHandleState.Drop?) {
            guard let drop else { return dropLine.isHidden = true }
            let left = editor.indent(of: drop.unit.lines.lowerBound)
            dropLine.frame = CGRect(x: text.frame.minX + left, y: text.frame.minY + drop.y, width: text.frame.width - left, height: 1)
            effectiveAppearance.performAsCurrentDrawingAppearance { dropLine.layer?.backgroundColor = Tone.signal.platform.cgColor }
            dropLine.isHidden = false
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

        func setParts(_ parts: PageParts) {
            self.parts = parts
            head.rootView = parts.top(layoutRules, width: clipSize.width) { [weak self] height in
                guard let self, coverHeight != height else { return }
                coverHeight = height
                arrange()
            } onHeight: { [weak self] height in
                guard let self, headHeight != height else { return }
                headHeight = height
                arrange()
            }
            hasSide = parts.side != nil && layoutRules.showsSide(in: clipSize.width)
            side.isHidden = !hasSide
            side.rootView = hasSide ? parts.beside { [weak self] height in
                guard let self, sideHeight != height else { return }
                sideHeight = height
                arrange()
            } : AnyView(EmptyView())
            foot.isHidden = parts.foot == nil
            foot.rootView = parts.bottom(inner: inner) { [weak self] height in
                guard let self, footHeight != height else { return }
                footHeight = height
                arrange()
            }
        }

        /// The lines of the paper, which are at the lower and the right edge of each square.
        override func draw(_ dirty: NSRect) {
            guard let step = layoutRules.paperStep else { return }
            Tone.ink.faded(0.09).platform.setFill()
            for index in Int(dirty.minY / step)...Int(dirty.maxY / step) { NSRect(x: dirty.minX, y: Double(index + 1) * step - 1, width: dirty.width, height: 1).fill(using: .sourceOver) }
            guard layoutRules.hasColumns else { return }
            for index in Int(dirty.minX / step)...Int(dirty.maxX / step) { NSRect(x: Double(index + 1) * step - 1, y: dirty.minY, width: 1, height: dirty.height).fill(using: .sourceOver) }
        }

        private var clipSize: CGSize { enclosingScrollView?.contentView.bounds.size ?? .zero }
        private var inner: Double { layoutRules.inner(of: clipSize.width) }
        private var lastWidth = 0.0
        private var end = 0.0
        private var hasSide = false

        override func layout() {
            super.layout()
            arrange()
        }

        private func arrange() {
            let inner = inner
            guard inner > 0 else { return }
            if lastWidth != clipSize.width {
                lastWidth = clipSize.width
                setParts(parts)
            }
            let left = layoutRules.left(of: clipSize.width)
            head.frame = CGRect(x: 0, y: 0, width: clipSize.width, height: headHeight)
            let top = headHeight + 16
            if text.frame.origin != CGPoint(x: left, y: top) { text.setFrameOrigin(CGPoint(x: left, y: top)) }
            if text.frame.width != inner { text.setFrameSize(CGSize(width: inner, height: text.frame.height)) }
            var bottom = text.frame.maxY
            if parts.foot != nil {
                foot.frame = CGRect(x: left, y: bottom + 16, width: inner, height: footHeight)
                bottom = foot.frame.maxY
            }
            if hasSide {
                side.frame = layoutRules.sideFrame(in: clipSize.width, below: coverHeight, height: sideHeight)
                bottom = max(bottom, side.frame.maxY)
            }
            end = bottom
            let height = max(clipSize.height, bottom + layoutRules.top)
            if frame.size != CGSize(width: clipSize.width, height: height) { setFrameSize(CGSize(width: clipSize.width, height: height)) }
            tellMetrics()
        }

        private func tellMetrics() {
            guard let clip = enclosingScrollView?.contentView else { return }
            onScroll(ThumbMetrics(offset: clip.bounds.minY, visible: clip.bounds.height, content: frame.height, end: end))
            text.placeBlocks()
        }

        /// A press below the text goes on writing at its end.
        override func mouseDown(with event: NSEvent) {
            let point = convert(event.locationInWindow, from: nil)
            guard point.y > text.frame.maxY, parts.foot == nil || !foot.frame.contains(point), editor.isEditable else { return super.mouseDown(with: event) }
            editor.focusEnd()
        }
    }

    final class MemoTextView: NSTextView {
        private let editor: BodyEditor
        private let content = NSTextContentStorage()
        private let lines = LineProvider()
        let slots: BlockSlots
        var shortcuts = ShortcutSet.notes
        /// Places every block, also those that cannot be seen, as paper needs it.
        var showsEverything = false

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
            slots.place(in: self, textLayoutManager, origin: textContainerOrigin, visible: editor.part == nil && !showsEverything ? visibleRect : bounds)
            guard editor.part != nil else { return }
            textLayoutManager.ensureLayout(for: textLayoutManager.documentRange)
            editor.setHeight(lines.height(of: textLayoutManager))
        }

        func lineIndex(at point: CGPoint) -> Int? { lines.line(at: point, in: self).map { editor.text.index(at: $0.place) } }
        func frame(ofLine index: Int) -> (frame: CGRect, row: Double)? { lines.frame(at: editor.text.start(of: index), in: self) }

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
            if editor.acceptResult() { return }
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
            let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
            if flags.isEmpty, let key = Self.choiceKeys[event.keyCode], editor.takeKey?(key) == true { return }
            if event.keyCode == 36, flags.contains(.shift), !hasMarkedText() { return editor.breakSoftly() }
            if !flags.isEmpty, runShortcut(event) { return }
            super.keyDown(with: event)
        }

        private static let choiceKeys: [UInt16: ChoiceKey] = [126: .up, 125: .down, 36: .take, 76: .take, 48: .take, 53: .close]

        override func performKeyEquivalent(with event: NSEvent) -> Bool {
            window?.firstResponder === self && runShortcut(event) || super.performKeyEquivalent(with: event)
        }

        private func runShortcut(_ event: NSEvent) -> Bool {
            guard editor.isEditable else { return false }
            var modifiers: EventModifiers = []
            if event.modifierFlags.contains(.command) { modifiers.insert(.command) }
            if event.modifierFlags.contains(.shift) { modifiers.insert(.shift) }
            if event.modifierFlags.contains(.option) { modifiers.insert(.option) }
            if event.modifierFlags.contains(.control) { modifiers.insert(.control) }
            let letter = event.characters(byApplyingModifiers: [])?.lowercased()
            guard let key = EditorKey.all(shortcuts).first(where: { $0.key == letter && $0.modifiers == modifiers }) else { return false }
            key.run(editor)
            return true
        }

        // MARK: - The clipboard and undoing

        override func copy(_ sender: Any?) { editor.copy() }

        override func cut(_ sender: Any?) {
            copy(sender)
            editor.cut()
        }

        override func paste(_ sender: Any?) { editor.paste() }
        override func pasteAsPlainText(_ sender: Any?) { if let text = Clipboard.text { editor.insert(text) } }
        override var undoManager: UndoManager? { editor.undoManager }
        @objc func undo(_ sender: Any?) { editor.undo() }
        @objc func redo(_ sender: Any?) { editor.redo() }

        /// What services and an iPhone nearby give.
        override func validRequestor(forSendType sendType: NSPasteboard.PasteboardType?, returnType: NSPasteboard.PasteboardType?) -> Any? {
            let isFile = returnType.map { $0 == .pdf || NSImage.imageTypes.contains($0.rawValue) } ?? false
            guard isFile, sendType == nil, editor.isEditable, editor.root.takeFiles != nil else { return super.validRequestor(forSendType: sendType, returnType: returnType) }
            return self
        }

        override func readSelection(from board: NSPasteboard) -> Bool {
            if let takeFiles = editor.root.takeFiles, let files = PastedFiles(board) {
                takeFiles(editor, files)
                return true
            }
            guard editor.isEditable, let text = board.string(forType: .string) else { return false }
            editor.insert(text)
            return true
        }

        override func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
            switch item.action {
            case #selector(undo(_:)): editor.undoManager.canUndo
            case #selector(redo(_:)): editor.undoManager.canRedo
            case #selector(paste(_:)): editor.isEditable
            default: super.validateUserInterfaceItem(item)
            }
        }

        // MARK: - Files

        override var acceptableDragTypes: [NSPasteboard.PasteboardType] { super.acceptableDragTypes + [.fileURL, .png, .tiff] }

        override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
            isOverFiles(sender) ? .copy : super.draggingEntered(sender)
        }

        override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
            isOverFiles(sender) ? .copy : super.draggingUpdated(sender)
        }

        private func isOverFiles(_ sender: any NSDraggingInfo) -> Bool {
            editor.isEditable && editor.root.takeFiles != nil && PastedFiles(sender.draggingPasteboard) != nil
        }

        override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
            guard editor.isEditable, let takeFiles = editor.root.takeFiles, let files = PastedFiles(sender.draggingPasteboard) else {
                return super.performDragOperation(sender)
            }
            let point = convert(sender.draggingLocation, from: nil)
            if let (start, _) = lines.line(at: point, in: self) {
                let place = editor.text.range(of: editor.text.index(at: start)).upperBound
                editor.choose(place..<place)
            }
            takeFiles(editor, files)
            return true
        }

        // MARK: - The pointer and the focus

        override func mouseDown(with event: NSEvent) {
            let point = convert(event.locationInWindow, from: nil)
            if let (start, x) = lines.line(at: point, in: self),
                let press = editor.pressMarker(at: x, of: bounds.width, line: editor.text.index(at: start))
            {
                return press()
            }
            if event.clickCount == 1, let place = letter(at: point), editor.press(at: place, isStrong: event.modifierFlags.contains(.command)) { return }
            super.mouseDown(with: event)
        }

        /// The letter whose shape is under a point.
        private func letter(at point: CGPoint) -> Int? {
            guard let window else { return nil }
            let place = window.convertPoint(toScreen: convert(point, to: nil))
            let index = characterIndex(for: place)
            guard index != NSNotFound, index < letters.length else { return nil }
            return firstRect(forCharacterRange: NSRange(location: index, length: 1), actualRange: nil).insetBy(dx: -1, dy: -2).contains(place) ? index : nil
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

        func showTop(of range: Range<Int>) { show(range) { _ in 16 } }
        func showMiddle(of range: Range<Int>) { show(range) { $0 / 2 } }

        /// Scrolls until letters stand as far below the top as `margin` says for the height of the page.
        private func show(_ range: Range<Int>, _ margin: (Double) -> Double) {
            scrollRangeToVisible(NSRange(range))
            guard let scroll = enclosingScrollView, let frame = frame(of: range), let content = window?.contentView else { return }
            let clip = scroll.contentView
            let top = frame.minY - content.convert(clip.convert(clip.bounds, to: nil), from: nil).minY
            let most = max(0, (scroll.documentView?.frame.height ?? 0) - clip.bounds.height)
            clip.scroll(to: CGPoint(x: 0, y: min(most, max(0, clip.bounds.minY + top - margin(clip.bounds.height)))))
            scroll.reflectScrolledClipView(clip)
        }

        func finishComposing() {
            guard hasMarkedText() else { return }
            inputContext?.discardMarkedText()
            unmarkText()
        }

        func takeFocus() { window?.makeFirstResponder(self) }
        func leaveFocus() { window?.makeFirstResponder(nil) }
    }
#endif
