import MemoKit
import SwiftUI

/// The memos that point to this one, below its text. They are asked for when the user opens the list, so that reading a memo costs the hub nothing
/// more.
struct PageBacklinks: View {
    let pageId: String
    @State private var isOpen = false
    @State private var links: [Backlink]?
    @State private var hasFailed = false
    @Environment(MemoSession.self) private var session
    @Environment(\.words) private var words

    var body: some View {
        VStack(spacing: 0) {
            Button {
                isOpen.toggle()
                if isOpen { Task { await load() } }
            } label: {
                Hovering { isHovered in
                    HStack(spacing: 6) {
                        Icon(.chevronRight, size: 14).rotationEffect(.degrees(isOpen ? 90 : 0))
                        Text(verbatim: words("backlink.title")).text(.xxs)
                        if let links { Text(verbatim: links.count == Backlink.limit ? "\(Backlink.limit)+" : String(links.count)).text(.xxs, .regular, .mono) }
                        Spacer(minLength: 0)
                        if isOpen, links == nil, !hasFailed { Spinner() }
                    }
                    .foregroundStyle(.mutedInk)
                    .padding(.horizontal, 12)
                    .frame(height: 32)
                    .background(isHovered ? .muted.faded(0.4) : Tone.clear)
                    .contentShape(.rect)
                }
            }
            .buttonStyle(.plain)
            .accessibilityValue(words(isOpen ? "menuExpand" : "menuCollapse"))
            if isOpen, hasFailed || links != nil {
                Hairline()
                content.background(.card)
            }
        }
        .overlay { Rectangle().strokeBorder(.border).allowsHitTesting(false) }
    }

    @ViewBuilder private var content: some View {
        if let links, !links.isEmpty {
            VStack(spacing: 0) {
                ForEach(Array(links.enumerated()), id: \.offset) { index, link in
                    if index > 0 { Hairline() }
                    BacklinkRow(link: link)
                }
            }
        } else {
            HStack(spacing: 8) {
                Text(verbatim: words(hasFailed ? "backlink.failed" : "backlink.none")).text(.xs, lineHeight: 20).foregroundStyle(.mutedInk)
                if hasFailed { BoxButton(words("retry"), look: .outline, size: .xs) { Task { await load() } } }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
    }

    private func load() async {
        hasFailed = false
        do { links = try await session.hub.readBacklinks(of: pageId) } catch { hasFailed = links == nil }
    }
}

private struct BacklinkRow: View {
    let link: Backlink
    @Environment(MemoStore.self) private var store
    @Environment(Navigator.self) private var navigator
    @Environment(\.words) private var words

    var body: some View {
        Button { navigator.open(.page(PagePlace(pageId: link.pageId, blockId: link.blockId))) } label: {
            Hovering { isHovered in
                HStack(alignment: .top, spacing: 8) {
                    Icon(.fileText, size: 14).foregroundStyle(.mutedInk).padding(.top, 3)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: store.pages[link.pageId].map(words.name) ?? (link.title.isEmpty ? words("nameless") : link.title))
                            .text(.xs, .medium, lineHeight: 20).foregroundStyle(.ink).lineLimit(1)
                        if !link.text.isEmpty { Text(verbatim: link.text).text(.xxs, lineHeight: 16).foregroundStyle(.mutedInk).lineLimit(2) }
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(isHovered ? .muted.faded(0.4) : Tone.clear)
                .contentShape(.rect)
            }
        }
        .buttonStyle(.plain)
    }
}
