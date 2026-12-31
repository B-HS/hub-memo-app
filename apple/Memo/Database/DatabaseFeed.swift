import MemoKit
import SwiftUI

/// The rows of a view one below the other, with what is written in them.
struct DatabaseFeed: View {
    let view: ShownView
    let rows: [MemoPage]
    let colors: RowColors
    @Environment(\.planeSize) private var planeSize
    @Environment(\.words) private var words

    var body: some View {
        LazyVStack(spacing: 16) {
            ForEach(rows) { page in
                VStack(alignment: .leading, spacing: 0) {
                    head(page)
                    Hairline()
                    FeedText(page: page) { view.onRowOpen(page.id) }.padding(.horizontal, 16).padding(.vertical, 12)
                }
                .background(.card)
                .overlay { Rectangle().strokeBorder(page.id == view.openedRowId ? Tone.ink : .border).allowsHitTesting(false) }
                .actionMenu { view.actions(for: page) }
                .accessibilityElement(children: .contain)
                .accessibilityLabel(words.name(of: page))
            }
        }
        .padding(planeSize.width < 640 ? 16 : 20)
        .frame(maxWidth: 768)
        .frame(width: planeSize.width)
    }

    private func head(_ page: MemoPage) -> some View {
        let values = view.properties.filter { page.value(of: $0) != nil }
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Button { view.onRowOpen(page.id) } label: {
                    Hovering { Text(verbatim: words.name(of: page)).text(.sm, .semibold, lineHeight: 21).underline($0).foregroundStyle(page.title.isEmpty ? Tone.mutedInk : .ink).multilineTextAlignment(.leading) }
                }
                .buttonStyle(.plain)
                Spacer(minLength: 0)
                MemoTime(moment: page.updatedAt)
            }
            if !values.isEmpty {
                FlowLayout(spacing: 12, lineSpacing: 6) {
                    ForEach(values) { property in
                        HStack(spacing: 6) {
                            ValueView(property: property, value: page.value(of: property), isWrapped: true)
                            if property.type == .checkbox { Text(verbatim: property.name) }
                        }
                    }
                }
                .text(.xxs)
                .foregroundStyle(.mutedInk)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(colors.color(of: page)?.rowFill ?? .clear)
    }
}

/// The beginning of a text. It is read once it comes onto the screen.
private struct FeedText: View {
    private static let maxHeight = 480.0

    let page: MemoPage
    let onOpen: () -> Void
    @State private var memoBody: MemoBody?
    @State private var editor: BodyEditor?
    @Environment(MemoSession.self) private var session
    @Environment(MemoStore.self) private var store
    @Environment(\.colorScheme) private var scheme
    @Environment(\.words) private var words

    var body: some View {
        Group {
            if page.isLocked {
                note("feed.locked")
            } else if let editor {
                if editor.text.lines.allSatisfy({ $0.kind == "paragraph" && $0.runs.isEmpty }) {
                    note("feed.empty")
                } else {
                    VStack(alignment: .leading, spacing: 12) {
                        PartText(editor: editor).frame(maxHeight: Self.maxHeight, alignment: .top).clipped()
                        if editor.height > Self.maxHeight {
                            Button(action: onOpen) { Hovering { Text(verbatim: words("feed.open")).text(.xs, .medium).underline($0) } }.buttonStyle(.plain)
                        }
                    }
                }
            } else {
                switch memoBody?.status {
                case .missing: note("feed.offline")
                case .outdated: note("bodyOutdated")
                default: RowSkeleton(count: 2).accessibilityLabel(words("feed.loading", ["name": .text(words.name(of: page))]))
                }
            }
        }
        .frame(maxWidth: .infinity, minHeight: 24, alignment: .leading)
        .onAppear { if memoBody == nil, !page.isLocked { memoBody = store.openBody(page.id) } }
        .onChange(of: memoBody?.status, initial: true) { prepare() }
        .onChange(of: scheme) { editor?.styler = styler }
        .onChange(of: ArtRoom.shared.arrivals) { editor?.refreshFormulas() }
        .onDisappear {
            editor?.close()
            editor = nil
            if let memoBody { store.closeBody(memoBody) }
            memoBody = nil
        }
    }

    private var styler: LineStyler { LineStyler.of(page, scale: session.looks.scale(of: page), store: store, words: words, isDark: scheme == .dark) }

    private func prepare() {
        guard editor == nil, let memoBody, memoBody.status == .ready else { return }
        let next = BodyEditor(body: memoBody, styler: styler)
        next.isEditable = false
        editor = next
    }

    private func note(_ key: String) -> some View { Text(verbatim: words(key)).text(.xs, lineHeight: 20).foregroundStyle(.mutedInk) }
}
