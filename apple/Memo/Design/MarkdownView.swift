import MemoKit
import SwiftUI

/// A part of a text in Markdown, as it stands below the one before it.
private struct MarkdownBlock: Identifiable {
    enum Kind: Equatable {
        case paragraph, code, rule
        case heading(Int)
        case table
    }

    let id: Int
    var kind = Kind.paragraph
    var text = AttributedString()
    /// How many lists it lies in.
    var depth = 0
    /// Stands before the first line of an item.
    var marker: String?
    var isQuoted = false
    /// The rows of a table, the first of which names the columns.
    var rows: [[AttributedString]] = []

    static func read(_ markdown: String) -> [MarkdownBlock] {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .full, failurePolicy: .returnPartiallyParsedIfPossible)
        guard let whole = try? AttributedString(markdown: markdown, options: options) else { return [MarkdownBlock(id: 0, text: AttributedString(markdown))] }
        var blocks: [MarkdownBlock] = []
        var (lastItem, lastTable, lastRow): (Int?, Int?, Int?) = (nil, nil, nil)
        for (intent, range) in whole.runs[\.presentationIntent] {
            let text = AttributedString(whole[range])
            let parts = intent?.components ?? []
            if let table = parts.first(where: { if case .table = $0.kind { true } else { false } }) {
                let row = parts.first { part in
                    switch part.kind {
                    case .tableRow, .tableHeaderRow: true
                    default: false
                    }
                }
                if table.identity != lastTable { blocks.append(MarkdownBlock(id: blocks.count, kind: .table)) }
                if table.identity != lastTable || row?.identity != lastRow { blocks[blocks.count - 1].rows.append([]) }
                blocks[blocks.count - 1].rows[blocks[blocks.count - 1].rows.count - 1].append(text)
                (lastTable, lastRow) = (table.identity, row?.identity)
                continue
            }
            var block = MarkdownBlock(id: blocks.count, text: text)
            for part in parts {
                switch part.kind {
                case .header(let level): block.kind = .heading(level)
                case .codeBlock:
                    block.kind = .code
                    if block.text.characters.last?.isNewline == true { block.text.characters.removeLast() }
                case .thematicBreak: block.kind = .rule
                case .blockQuote: block.isQuoted = true
                case .orderedList, .unorderedList: block.depth += 1
                default: break
                }
            }
            if let index = parts.firstIndex(where: { if case .listItem = $0.kind { true } else { false } }), case .listItem(let number) = parts[index].kind {
                if parts[index].identity != lastItem {
                    let isOrdered = parts.indices.contains(index + 1) && parts[index + 1].kind == .orderedList
                    block.marker = isOrdered ? "\(number)." : "\u{2022}"
                }
                lastItem = parts[index].identity
            }
            blocks.append(block)
        }
        return blocks
    }
}

/// Shows a text in Markdown: what somebody says, or what the AI answers.
struct MarkdownView: View {
    enum Size {
        case comment, answer

        var letters: TextSize { self == .comment ? .xs : .sm }
        var line: Double { self == .comment ? 18 : 23 }
        var gap: Double { self == .comment ? 6 : 10 }
    }

    let markdown: String
    var size = Size.comment
    /// Shows the letters of a link in another way. `nil` leaves it as it is.
    var restyle: (URL) -> AttributeContainer? = { _ in nil }

    var body: some View {
        VStack(alignment: .leading, spacing: size.gap) { ForEach(MarkdownBlock.read(markdown)) { show($0) } }
            .foregroundStyle(.ink)
            .tint(Tone.ink.color)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func show(_ block: MarkdownBlock) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            if block.depth > 0 {
                Text(verbatim: block.marker ?? "").text(size.letters, lineHeight: size.line).monospacedDigit().foregroundStyle(.mutedInk)
                    .frame(minWidth: 16, alignment: .trailing)
            }
            content(block)
        }
        .padding(.leading, Double(max(0, block.depth - 1)) * 18 + (block.isQuoted ? 10 : 0))
        .overlay(alignment: .leading) { if block.isQuoted { Rectangle().fill(.border).frame(width: 2) } }
    }

    @ViewBuilder private func content(_ block: MarkdownBlock) -> some View {
        switch block.kind {
        case .paragraph: Text(styled(block.text)).text(size.letters, lineHeight: size.line)
        case .heading(let level): Text(styled(block.text)).text(level < 3 && size == .answer ? .base : size.letters, .semibold, lineHeight: size.line).accessibilityAddTraits(.isHeader)
        case .rule: Hairline()
        case .code:
            ThinScroll(.horizontal) { Text(verbatim: String(block.text.characters)).text(.xxs, .regular, .mono, lineHeight: 17).padding(10).fixedSize() }
                .background(.muted.faded(0.45))
                .overlay { Rectangle().strokeBorder(.border) }
        case .table: table(block.rows)
        }
    }

    private func table(_ rows: [[AttributedString]]) -> some View {
        ThinScroll(.horizontal) {
            Grid(alignment: .topLeading, horizontalSpacing: 0, verticalSpacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.offset) { index, cells in
                    GridRow {
                        ForEach(Array(cells.enumerated()), id: \.offset) { _, cell in
                            Text(styled(cell)).text(.xxs, index == 0 ? .semibold : .regular, lineHeight: 17)
                                .padding(.horizontal, 8).padding(.vertical, 4)
                                .frame(maxWidth: 240, maxHeight: .infinity, alignment: .topLeading)
                                .background(index == 0 ? Tone.muted.faded(0.45) : .clear)
                                .overlay(alignment: .trailing) { Hairline(isVertical: true) }
                                .overlay(alignment: .bottom) { Hairline() }
                        }
                    }
                }
            }
            .overlay(alignment: .top) { Hairline() }
            .overlay(alignment: .leading) { Hairline(isVertical: true) }
        }
    }

    private func styled(_ text: AttributedString) -> AttributedString {
        var text = text
        for (link, range) in text.runs[\.link] {
            guard let link else { continue }
            if let look = restyle(link) { text[range].mergeAttributes(look) } else { text[range].underlineStyle = .single }
        }
        for (intent, range) in text.runs[\.inlinePresentationIntent] where intent?.contains(.code) == true {
            text[range].font = .memo(size.letters.rawValue - 1, .regular, .mono)
            text[range].backgroundColor = Tone.muted.faded(0.6).color
        }
        return text
    }
}
