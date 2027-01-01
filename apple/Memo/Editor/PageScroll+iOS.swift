#if os(iOS)
    import MemoKit
    import SwiftUI

    /// Scrolls the head of a memo and its text together. Only the part of the text that can be seen is drawn.
    struct PageScroll: UIViewRepresentable {
        let editor: BodyEditor
        let parts: PageParts
        let layout: PageLayout
        let shortcuts: ShortcutSet
        let label: String
        @Binding var metrics: ThumbMetrics
        let scroller: PageScroller

        func makeUIView(context: Context) -> MemoTextView {
            let text = MemoTextView(editor: editor)
            text.onScroll = { metrics in
                Task { self.metrics = metrics }
            }
            scroller.scroll = { [weak text] place in text?.setContentOffset(CGPoint(x: 0, y: place), animated: false) }
            editor.view = text
            editor.showEverything()
            return text
        }

        func updateUIView(_ text: MemoTextView, context: Context) {
            text.layoutRules = layout
            text.setParts(parts.with(context.environment))
            let isDark = context.environment.colorScheme == .dark
            text.overrideUserInterfaceStyle = isDark ? .dark : .light
            text.backgroundColor = layout.paper(isDark: isDark)
            text.isEditable = editor.isEditable
            text.shortcuts = shortcuts
            text.accessibilityLabel = label
            text.floatingRoom = context.environment.floatingRoom
            var values = context.environment
            values.floatingRoom = 0
            text.slots.surroundings.values = values
        }
    }

    /// The text of a cell, a column or another part of a block. It is as high as its lines.
    struct PartView: UIViewRepresentable {
        let editor: BodyEditor
        let isEditable: Bool

        func makeUIView(context: Context) -> MemoTextView {
            let text = MemoTextView(editor: editor)
            // A text view that does not scroll only lays out what fits into it, so its later lines would never be measured.
            text.panGestureRecognizer.isEnabled = false
            text.contentInsetAdjustmentBehavior = .never
            text.textContainerInset = .zero
            editor.view = text
            editor.showEverything()
            return text
        }

        func updateUIView(_ text: MemoTextView, context: Context) {
            if editor.view !== text {
                editor.view = text
                editor.showEverything()
            }
            text.isEditable = isEditable
            text.slots.surroundings.values = context.environment
        }

        /// The text view asks for the empty row behind its last line too, which would push the text up.
        func sizeThatFits(_ proposal: ProposedViewSize, uiView: MemoTextView, context: Context) -> CGSize? {
            proposal.replacingUnspecifiedDimensions(by: CGSize(width: 0, height: editor.height))
        }
    }

    extension PageLayout {
        /// The lines of the paper, which are at the lower and the right edge of each square.
        fileprivate func paper(isDark: Bool) -> UIColor {
            guard let step = paperStep else { return .clear }
            let line = Tone.ink.faded(0.09).platform.resolvedColor(with: UITraitCollection(userInterfaceStyle: isDark ? .dark : .light))
            let square = UIGraphicsImageRenderer(size: CGSize(width: step, height: step)).image { _ in
                line.setFill()
                UIRectFillUsingBlendMode(CGRect(x: 0, y: step - 1, width: step, height: 1), .normal)
                if hasColumns { UIRectFillUsingBlendMode(CGRect(x: step - 1, y: 0, width: 1, height: step), .normal) }
            }
            return UIColor(patternImage: square)
        }
    }

    final class MemoTextView: UITextView {
        private let editor: BodyEditor
        private let content = NSTextContentStorage()
        private let lines = LineProvider()
        let slots: BlockSlots
        private let head = UIHostingController(rootView: AnyView(EmptyView()))
        private let foot = UIHostingController(rootView: AnyView(EmptyView()))
        private let side = UIHostingController(rootView: AnyView(EmptyView()))
        private var parts = PageParts()
        private var headHeight = 0.0
        private var footHeight = 0.0
        private var coverHeight = 0.0
        private var sideHeight = 0.0
        private var hasSide = false
        private var lastWidth = 0.0
        var layoutRules = PageLayout() { didSet { if layoutRules != oldValue { setNeedsLayout() } } }
        var shortcuts = ShortcutSet.notes
        var onScroll: (ThumbMetrics) -> Void = { _ in }
        /// Stands by itself with every block in its place, as paper needs it.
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
            delegate = self

            backgroundColor = .clear
            alwaysBounceVertical = true
            showsVerticalScrollIndicator = false
            keyboardDismissMode = .interactive
            smartQuotesType = .no
            smartDashesType = .no
            smartInsertDeleteType = .no
            allowsEditingTextAttributes = false
            tintColor = Tone.ink.platform
            if editor.part == nil {
                for host in [head, foot, side] {
                    host.view.backgroundColor = .clear
                    host.sizingOptions = []
                    host.safeAreaRegions = []
                    addSubview(host.view)
                }
            }

            let press = UITapGestureRecognizer(target: self, action: #selector(pressMarker))
            press.delegate = self
            addGestureRecognizer(press)
            addInteraction(UIDropInteraction(delegate: self))
        }

        @available(*, unavailable) required init?(coder: NSCoder) { fatalError("init(coder:)") }

        // MARK: - Layout

        /// A part is as high as its text and never scrolls, although the empty row behind its last line would let it.
        override var contentOffset: CGPoint {
            get { super.contentOffset }
            set { super.contentOffset = editor.part == nil ? newValue : .zero }
        }

        override var bounds: CGRect {
            get { super.bounds }
            set { super.bounds = editor.part == nil ? newValue : CGRect(origin: .zero, size: newValue.size) }
        }

        private var inner: Double { layoutRules.inner(of: bounds.width) }

        func setParts(_ parts: PageParts) {
            self.parts = parts
            head.rootView = parts.top(layoutRules, width: bounds.width) { [weak self] height in
                guard let self, coverHeight != height else { return }
                coverHeight = height
                setNeedsLayout()
            } onHeight: { [weak self] height in
                guard let self, headHeight != height else { return }
                headHeight = height
                setNeedsLayout()
            }
            hasSide = parts.side != nil && layoutRules.showsSide(in: bounds.width)
            side.view.isHidden = !hasSide
            side.rootView = hasSide ? parts.beside { [weak self] height in
                guard let self, sideHeight != height else { return }
                sideHeight = height
                setNeedsLayout()
            } : AnyView(EmptyView())
            foot.view.isHidden = parts.foot == nil
            foot.rootView = parts.bottom(inner: inner) { [weak self] height in
                guard let self, footHeight != height else { return }
                footHeight = height
                setNeedsLayout()
            }
        }

        /// How much of the lower end something floats over.
        var floatingRoom = 0.0 { didSet { if floatingRoom != oldValue { setNeedsLayout() } } }

        override func layoutSubviews() {
            if showsEverything {
                super.layoutSubviews()
                if textContainerInset != .zero { textContainerInset = .zero }
                return placeBlocks()
            }
            if editor.part != nil {
                super.layoutSubviews()
                if contentOffset != .zero { contentOffset = .zero }
                return placeBlocks()
            }
            if lastWidth != bounds.width {
                lastWidth = bounds.width
                setParts(parts)
            }
            let left = layoutRules.left(of: bounds.width)
            let below = layoutRules.top + (parts.foot == nil ? 0 : footHeight + 16)
            let inset = UIEdgeInsets(top: headHeight + 16, left: left, bottom: below, right: bounds.width - left - inner)
            if textContainerInset != inset { textContainerInset = inset }
            head.view.frame = CGRect(x: 0, y: 0, width: bounds.width, height: headHeight)
            super.layoutSubviews()
            if parts.foot != nil { foot.view.frame = CGRect(x: left, y: contentSize.height - below + 16, width: inner, height: footHeight) }
            if hasSide {
                side.view.frame = layoutRules.sideFrame(in: bounds.width, below: coverHeight, height: sideHeight)
                let missing = side.view.frame.maxY + layoutRules.top - contentSize.height
                if contentInset.bottom != max(floatingRoom, missing) { contentInset.bottom = max(floatingRoom, missing) }
            } else if contentInset.bottom != floatingRoom {
                contentInset.bottom = floatingRoom
            }
            onScroll(ThumbMetrics(offset: contentOffset.y, visible: bounds.height, content: contentSize.height, end: contentSize.height - below))
            placeBlocks()
        }

        func placeBlocks() {
            guard let textLayoutManager, bounds.width > 0 else { return }
            let origin = CGPoint(x: textContainerInset.left, y: textContainerInset.top)
            slots.place(in: self, textLayoutManager, origin: origin, visible: bounds.offsetBy(dx: -origin.x, dy: -origin.y))
            guard editor.part != nil else { return }
            textLayoutManager.ensureLayout(for: textLayoutManager.documentRange)
            editor.setHeight(lines.height(of: textLayoutManager))
        }

        // MARK: - Typing

        override func insertText(_ text: String) { if editor.shouldChange(selectedRange, text) { super.insertText(text) } }

        override func replace(_ range: UITextRange, withText text: String) {
            let place = NSRange(
                location: offset(from: beginningOfDocument, to: range.start), length: offset(from: range.start, to: range.end))
            if editor.shouldChange(place, text) { super.replace(range, withText: text) }
        }

        override func deleteBackward() { if !editor.removeBackward() { super.deleteBackward() } }

        override var keyCommands: [UIKeyCommand]? {
            let keys = EditorKey.all(shortcuts).map { key in
                var flags: UIKeyModifierFlags = []
                if key.modifiers.contains(.command) { flags.insert(.command) }
                if key.modifiers.contains(.shift) { flags.insert(.shift) }
                if key.modifiers.contains(.option) { flags.insert(.alternate) }
                if key.modifiers.contains(.control) { flags.insert(.control) }
                return UIKeyCommand(input: Self.arrows[key.key] ?? key.key, modifierFlags: flags, action: #selector(runKey))
            }
            let own = [
                UIKeyCommand(input: "\t", modifierFlags: [], action: #selector(runKey)),
                UIKeyCommand(input: "\t", modifierFlags: .shift, action: #selector(runKey)),
                UIKeyCommand(input: "\r", modifierFlags: .shift, action: #selector(runKey)),
            ]
            let choosing = editor.query == nil ? [] : Self.choiceKeys.keys.map { UIKeyCommand(input: $0, modifierFlags: [], action: #selector(chooseByKey)) }
            for command in own + choosing { command.wantsPriorityOverSystemBehavior = true }
            return editor.isEditable ? choosing + keys + own : []
        }

        private static let arrows = [EditorKey.up: UIKeyCommand.inputUpArrow, EditorKey.down: UIKeyCommand.inputDownArrow]
        private static let choiceKeys: [String: ChoiceKey] = [
            UIKeyCommand.inputUpArrow: .up, UIKeyCommand.inputDownArrow: .down, UIKeyCommand.inputEscape: .close,
        ]

        @objc private func chooseByKey(_ command: UIKeyCommand) {
            guard let key = command.input.flatMap({ Self.choiceKeys[$0] }), editor.takeKey?(key) != true, key != .close else { return }
            let place = selectedTextRange.flatMap { position(from: $0.start, in: key == .up ? .up : .down, offset: 1) }
            if let place { selectedTextRange = textRange(from: place, to: place) }
        }

        @objc private func runKey(_ command: UIKeyCommand) {
            let flags = command.modifierFlags
            if command.input == "\r", flags == .shift { return editor.breakSoftly() }
            if command.input == "\t" {
                if flags.isEmpty, editor.takeKey?(.take) == true || editor.acceptResult() { return }
                if !editor.state.isInItem, editor.block?.step(from: editor, by: flags == .shift ? -1 : 1) == true { return }
                if editor.state.isInItem || flags == .shift { return editor.indent(isDeeper: flags != .shift) }
                return editor.insert("\t")
            }
            var modifiers: EventModifiers = []
            if flags.contains(.command) { modifiers.insert(.command) }
            if flags.contains(.shift) { modifiers.insert(.shift) }
            if flags.contains(.alternate) { modifiers.insert(.option) }
            if flags.contains(.control) { modifiers.insert(.control) }
            EditorKey.all(shortcuts).first { (Self.arrows[$0.key] ?? $0.key) == command.input && $0.modifiers == modifiers }?.run(editor)
        }

        // MARK: - The clipboard and undoing

        override func copy(_ sender: Any?) { editor.copy() }

        override func cut(_ sender: Any?) {
            copy(sender)
            editor.cut()
        }

        override func paste(_ sender: Any?) { editor.paste() }
        override func pasteAndMatchStyle(_ sender: Any?) { if let text = Clipboard.text { editor.insert(text) } }
        override var undoManager: UndoManager? { editor.undoManager }

        // MARK: - Presses

        @objc private func pressMarker(_ recognizer: UITapGestureRecognizer) {
            let point = recognizer.location(in: self)
            if let marker = marker(at: point) { marker() } else if let place = letter(at: point) { _ = editor.press(at: place, isStrong: false) }
            UISelectionFeedbackGenerator().selectionChanged()
        }

        private func marker(at point: CGPoint) -> (() -> Void)? {
            guard let (start, x) = lines.line(at: place(of: point), in: self) else { return nil }
            return editor.pressMarker(at: x, of: textContainer.size.width, line: editor.text.index(at: start))
        }

        /// The letter whose shape is under a point.
        private func letter(at point: CGPoint) -> Int? {
            guard let range = characterRange(at: point), !range.isEmpty, firstRect(for: range).insetBy(dx: -2, dy: -2).contains(point) else { return nil }
            return offset(from: beginningOfDocument, to: range.start)
        }

        func frame(ofLine index: Int) -> (frame: CGRect, row: Double)? { lines.frame(at: editor.text.start(of: index), in: self) }

        private func place(of point: CGPoint) -> CGPoint { CGPoint(x: point.x - textContainerInset.left, y: point.y - textContainerInset.top) }
    }

    extension MemoTextView: UIGestureRecognizerDelegate {
        /// Takes a press only where something can be pressed, so that every other one moves the caret.
        override func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard recognizer.delegate === self, recognizer is UITapGestureRecognizer else { return super.gestureRecognizerShouldBegin(recognizer) }
            let point = recognizer.location(in: self)
            if marker(at: point) != nil { return true }
            guard let place = letter(at: point) else { return false }
            if editor.isPressed(place) { return true }
            // The press moves the caret as well.
            editor.openThread(at: place)
            return false
        }

        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool { true }
    }

    extension MemoTextView: UITextViewDelegate {
        func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool { editor.shouldChange(range, text) }
        func textViewDidChange(_ textView: UITextView) { editor.didChange() }
        func textViewDidChangeSelection(_ textView: UITextView) { editor.didChoose() }
        func textViewDidBeginEditing(_ textView: UITextView) { editor.isFocused = true }
        func textViewDidEndEditing(_ textView: UITextView) { editor.isFocused = false }
    }

    extension MemoTextView: EditorView {
        var letters: NSTextStorage { content.textStorage ?? textStorage }

        var chosen: NSRange {
            get { selectedRange }
            set { if newValue != selectedRange { selectedRange = newValue } }
        }

        var isComposing: Bool { markedTextRange != nil }
        func change(_ work: () -> Void) { content.performEditingTransaction(work) }
        func setTyping(_ attributes: [NSAttributedString.Key: Any]) { typingAttributes = attributes }
        func setCaretHidden(_ isHidden: Bool) { tintColor = (isHidden ? Tone.clear : .ink).platform }

        func showCaret() {
            guard editor.part != nil else { return scrollRangeToVisible(selectedRange) }
            guard let end = selectedTextRange?.end, let page = editor.root.view as? UITextView, page.window != nil else { return }
            page.scrollRectToVisible(page.convert(caretRect(for: end), from: self).insetBy(dx: 0, dy: -12), animated: false)
        }

        func showTop(of range: Range<Int>) { show(range) { _ in 16 } }
        func showMiddle(of range: Range<Int>) { show(range) { $0 / 2 } }

        /// Scrolls until letters stand as far below the top as `margin` says for the height of the page.
        private func show(_ range: Range<Int>, _ margin: (Double) -> Double) {
            guard let page = (editor.root.view as? UITextView), let frame = frame(of: range) else { return }
            page.layoutIfNeeded()
            let place = page.convert(frame, from: nil).minY - margin(page.bounds.height)
            page.setContentOffset(CGPoint(x: 0, y: min(max(0, page.contentSize.height - page.bounds.height), max(0, place))), animated: true)
        }

        func frame(of range: Range<Int>) -> CGRect? {
            guard let start = position(from: beginningOfDocument, offset: range.lowerBound) else { return nil }
            guard !range.isEmpty, let end = position(from: start, offset: range.count), let letters = textRange(from: start, to: end) else {
                return convert(caretRect(for: start), to: nil)
            }
            return convert(firstRect(for: letters), to: nil)
        }

        func finishComposing() { if markedTextRange != nil { unmarkText() } }
        func takeFocus() { becomeFirstResponder() }
        func leaveFocus() { resignFirstResponder() }
    }

    extension MemoTextView: UIDropInteractionDelegate {
        func dropInteraction(_ interaction: UIDropInteraction, canHandle session: any UIDropSession) -> Bool {
            editor.isEditable && editor.root.takeFiles != nil && !session.canLoadObjects(ofClass: NSString.self)
        }

        func dropInteraction(_ interaction: UIDropInteraction, sessionDidUpdate session: any UIDropSession) -> UIDropProposal { UIDropProposal(operation: .copy) }

        func dropInteraction(_ interaction: UIDropInteraction, performDrop session: any UIDropSession) {
            if let (start, _) = lines.line(at: place(of: session.location(in: self)), in: self) {
                let place = editor.text.range(of: editor.text.index(at: start)).upperBound
                editor.choose(place..<place)
            }
            editor.root.takeFiles?(editor, PastedFiles(session.items.map(\.itemProvider)))
        }
    }
#endif
