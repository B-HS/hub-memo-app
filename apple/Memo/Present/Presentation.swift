import MemoCore
import MemoKit
import SwiftUI

/// Shows the text of a memo part by part over the whole window. Its dividers are where one part ends.
struct Presentation: View {
    let page: MemoPage
    @State private var text: MemoBody?
    @State private var slides: [MemoCore.Body] = []
    @State private var index = 0
    @State private var isFull = false
    /// Counts the times that somebody else has changed the text meanwhile.
    @State private var round = 0
    @State private var listener = UUID()
    @Environment(MemoStore.self) private var store
    @Environment(Navigator.self) private var navigator
    @Environment(\.words) private var words

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                if slides.indices.contains(index) {
                    SlideText(core: slides[index], page: page, title: index == 0 ? words.name(of: page) : nil, label: place).id([round, index])
                } else if text?.status == .ready || text == nil {
                    Color.clear
                } else {
                    RowSkeleton(count: 4)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            foot
        }
        .background { Rectangle().fill(.background).ignoresSafeArea() }
        .background { keys }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(words("present.title", ["name": .text(words.name(of: page))]))
        .accessibilityAddTraits(.isModal)
        .onAppear {
            let text = store.openBody(page.id)
            text.listen(listener) { _ in readSlides() }
            self.text = text
        }
        .onChange(of: text?.status == .ready, initial: true) { readSlides() }
        .onDisappear {
            if let text {
                text.stopListening(listener)
                store.closeBody(text)
            }
            setFull(false)
        }
    }

    private func readSlides() {
        guard text?.status == .ready, let next = try? text?.core.slides() else { return }
        slides = next
        index = min(index, max(0, next.count - 1))
        round += 1
    }

    private var place: String { words("present.place", ["count": .count(slides.count), "index": .count(index + 1)]) }

    private var foot: some View {
        VStack(spacing: 0) {
            Hairline()
            HStack(spacing: 4) {
                Text(verbatim: "\(index + 1) / \(max(1, slides.count))").text(.xs).monospacedDigit().foregroundStyle(.mutedInk).accessibilityLabel(place)
                Spacer(minLength: 0)
                IconButton(words("present.previous"), .chevronLeft) { go(-1) }.disabled(index == 0)
                IconButton(words("present.next"), .chevronRight) { go(1) }.disabled(index >= slides.count - 1)
                #if os(macOS)
                    IconButton(words("present.fullscreen"), isFull ? .minimize : .maximize) { setFull(!isFull) }
                #endif
                IconButton(words("present.close"), .x) { navigator.presented = nil }
            }
            .padding(.horizontal, 12)
            .frame(height: 48)
        }
        .background { Rectangle().fill(.background).ignoresSafeArea(edges: .bottom) }
    }

    /// The keys that go from one part to another, wherever the window has its focus.
    private var keys: some View {
        ZStack {
            ForEach([KeyEquivalent.rightArrow, .pageDown, .space], id: \.character) { key in step(key) { go(1) } }
            ForEach([KeyEquivalent.leftArrow, .pageUp], id: \.character) { key in step(key) { go(-1) } }
            step(.space, .shift) { go(-1) }
            step(.home) { index = 0 }
            step(.end) { index = max(0, slides.count - 1) }
            step(.escape) { navigator.presented = nil }
        }
        .opacity(0)
        .accessibilityHidden(true)
    }

    private func step(_ key: KeyEquivalent, _ modifiers: EventModifiers = [], _ action: @escaping () -> Void) -> some View {
        Button("", action: action).keyboardShortcut(key, modifiers: modifiers)
    }

    private func go(_ step: Int) { index = min(max(0, index + step), max(0, slides.count - 1)) }

    private func setFull(_ wanted: Bool) {
        #if os(macOS)
            guard wanted != isFull, let window = NSApplication.shared.keyWindow ?? NSApplication.shared.mainWindow else { return }
            if window.styleMask.contains(.fullScreen) != wanted { window.toggleFullScreen(nil) }
            isFull = wanted
        #endif
    }
}

/// One part of a memo as those who listen see it: large, and in the middle when there is little of it. It is only read.
private struct SlideText: View {
    let core: MemoCore.Body
    let page: MemoPage
    let title: String?
    let label: String
    @State private var editor: BodyEditor?
    @State private var width = 0.0
    @State private var lead = 0.0
    @State private var metrics = ThumbMetrics()
    @State private var scroller = PageScroller()
    @Environment(MemoStore.self) private var store
    @Environment(\.colorScheme) private var scheme
    @Environment(\.words) private var words

    private var zoom: Double { width >= 1280 ? 1.9 : width >= 768 ? 1.5 : 1.1 }

    var body: some View {
        ZStack(alignment: .topTrailing) {
            if let editor {
                PageScroll(
                    editor: editor, parts: PageParts(head: AnyView(head)), layout: PageLayout(isNarrow: true, scale: zoom, lead: lead),
                    shortcuts: store.settings.shortcuts, label: label, metrics: $metrics, scroller: scroller)
                    .background { InlineHost(editor: editor) }
                    .frame(maxWidth: PageLayout.maxWidth * zoom)
                    .frame(maxWidth: .infinity)
                ScrollThumb(metrics: metrics) { scroller.scroll($0) }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
        .onGeometryChange(for: Double.self) { $0.size.width } action: { width in
            self.width = width
            show()
        }
        .onChange(of: metrics) { _, metrics in
            guard metrics.end > 0 else { return }
            let next = max(0, (metrics.visible - (metrics.end - lead) - 24) / 2).rounded()
            if abs(next - lead) > 1 { lead = next }
        }
        .onChange(of: scheme) { editor?.styler = styler }
        .onChange(of: ArtRoom.shared.arrivals) { editor?.refreshFormulas() }
        .onDisappear {
            editor?.close()
            editor = nil
        }
    }

    private var head: some View {
        Group {
            if let title { Text(verbatim: title).font(.system(size: 30 * zoom, weight: .semibold)).tracking(-0.75).foregroundStyle(.ink).frame(maxWidth: .infinity, alignment: .leading) }
        }
    }

    private var styler: LineStyler { LineStyler.of(page, scale: zoom, store: store, words: words, isDark: scheme == .dark) }

    private func show() {
        if let editor {
            editor.styler = styler
            return
        }
        guard width > 0 else { return }
        let next = BodyEditor(body: MemoBody(viewing: core, of: page.id), styler: styler, isUnfolded: true)
        next.isEditable = false
        editor = next
    }
}
