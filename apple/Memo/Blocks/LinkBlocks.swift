import MemoKit
import SwiftUI

/// Another memo, as a line that leads to it.
struct PageBlock: View {
    let model: BlockModel
    @Environment(MemoStore.self) private var store
    @Environment(Navigator.self) private var navigator
    @Environment(\.words) private var words

    var body: some View {
        let page = model.attributes["pageId"].string.flatMap { store.pages[$0] }
        if let page, page.isDatabase, let owner = model.editor?.body.pageId, let blockId = model.attributes["id"].string {
            EmbeddedDatabase(pageId: owner, blockId: blockId, database: page, isEditable: model.isEditable) { line(page) }.id(blockId)
        } else {
            line(page)
        }
    }

    @ViewBuilder private func line(_ page: MemoPage?) -> some View {
        if let page {
            Button { navigator.open(page.route()) } label: {
                Hovering { isHovered in
                    HStack(spacing: 8) {
                        PageIconView(icon: page.icon, fallback: page.isFolder ? .folder : page.isDatabase ? .table2 : .fileText, size: 16)
                            .foregroundStyle(.mutedInk)
                        Text(verbatim: words.name(of: page)).text(.sm, .medium).underline(true, color: Tone.border.color).foregroundStyle(.ink).lineLimit(1)
                    }
                    .frame(height: 28)
                    .padding(.horizontal, 4)
                    .background(isHovered ? Tone.ink.faded(0.05) : .clear)
                    .contentShape(.rect)
                }
            }
            .buttonStyle(.plain)
        } else {
            HStack(spacing: 8) {
                Icon(.fileText, size: 16)
                Text(verbatim: words("memoUnknownTitle")).text(.sm)
            }
            .foregroundStyle(.mutedInk)
            .frame(height: 28)
            .padding(.horizontal, 4)
        }
    }
}

/// A page on the web with what it says about itself. Its picture stays out, because asking for it would tell the other site who reads the memo.
struct BookmarkBlock: View {
    let model: BlockModel
    @Environment(\.openURL) private var openURL
    @Environment(\.words) private var words

    var body: some View {
        if let url = model.attributes["url"].string.flatMap(BodyLink.read).flatMap(URL.init), let host = url.host() {
            let place = host.replacing(/^www\./, with: "") + (url.path().count > 1 ? url.path(percentEncoded: false) : "")
            let title = model.attributes["title"].string ?? ""
            let name = title.isEmpty ? place : title
            let text = model.attributes["description"].string ?? ""
            HStack(spacing: 0) {
                Button { openURL(url) } label: {
                    Hovering { isHovered in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: name).text(.xs, .medium, lineHeight: 20).foregroundStyle(.ink).lineLimit(1)
                            if !text.isEmpty { Text(verbatim: text).text(.xxs, lineHeight: 16).foregroundStyle(.mutedInk).lineLimit(2) }
                            HStack(spacing: 6) {
                                Icon(.link2, size: 12)
                                Text(verbatim: place).text(.xxs, lineHeight: 16).lineLimit(1)
                            }
                            .foregroundStyle(.mutedInk)
                        }
                        .multilineTextAlignment(.leading)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(isHovered ? Tone.muted.faded(0.6) : .clear)
                        .contentShape(.rect)
                    }
                }
                .buttonStyle(.plain)
                if model.isEditable {
                    Hairline(isVertical: true)
                    Button { model.remove() } label: {
                        Hovering { isHovered in
                            Icon(.trash2, size: 14).foregroundStyle(.ink).frame(width: 28).frame(maxHeight: .infinity)
                                .background(isHovered ? Tone.muted.faded(0.6) : .clear).contentShape(.rect)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(words("bookmarkRemove", ["name": .text(name)]))
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .background(.card)
            .overlay { Rectangle().strokeBorder(.border) }
            .padding(.vertical, 2)
        }
    }
}
