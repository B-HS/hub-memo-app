import MemoKit
import SwiftUI

/// Opens and closes the parts of a row. One without parts leaves the room for it.
struct BranchToggle: View {
    let row: MemoPage
    let isOpen: Bool?
    @Environment(MemoSession.self) private var session
    @Environment(\.words) private var words

    var body: some View {
        if let isOpen {
            Button { session.setRow(row.id, isOpen: !isOpen) } label: {
                Icon(.chevronRight, size: 14).rotationEffect(.degrees(isOpen ? 90 : 0)).foregroundStyle(.mutedInk).frame(width: 20, height: 20).contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(words("database.partsFold", ["name": .text(words.name(of: row))]))
            .accessibilityValue(isOpen ? "1" : "0")
        } else {
            Color.clear.frame(width: 20, height: 20)
        }
    }
}

/// The name of a row, quiet when it has none.
struct RowTitle: View {
    let page: MemoPage
    var isWrapped = false
    @Environment(\.words) private var words

    var body: some View {
        Text(verbatim: words.name(of: page)).fontWeight(.medium).foregroundStyle(page.title.isEmpty ? Tone.mutedInk : .ink).lineLimit(isWrapped ? nil : 1)
            .multilineTextAlignment(.leading)
    }
}

/// The picture of a row: its cover, the first one in its text, or the first one in a property. A cover from another site is left out, because the app
/// shows no pictures of others.
private struct CardPicture: View {
    let page: MemoPage
    let card: CardLook

    private var fileId: String? {
        switch card.picture {
        case .content: page.digest?.imageId
        case .cover: if case .file(let id, _)? = page.cover { id } else { nil }
        case .property: RowValue(page.values[card.propertyId ?? ""] ?? .null)?.files.first
        case .none: nil
        }
    }

    private var height: Double {
        switch card.size {
        case .small: 96
        case .medium: 128
        case .large: 176
        }
    }

    var body: some View {
        if card.picture == .cover, case .color(let name)? = page.cover {
            framed { Rectangle().fill((OptionColor(rawValue: name) ?? .gray).paint.faded(0.6)) }
        } else if let fileId {
            let offset = if case .file(_, let offset)? = page.cover, card.picture == .cover { offset } else { 0.5 }
            framed { WithFile(fileId) { CoverPicture(file: $0, offset: offset, isFitted: card.isFitted) }.id(fileId) }
        }
    }

    private func framed(@ViewBuilder _ content: () -> some View) -> some View {
        VStack(spacing: 0) {
            ZStack { content() }.frame(height: height).clipped()
            Hairline()
        }
        .accessibilityHidden(true)
    }
}

/// A row as a card, for boards and galleries. A press opens the row.
struct RowCard: View {
    let page: MemoPage
    /// The properties below the title. Those without a value are left out.
    let properties: [MemoProperty]
    var card = CardLook(raw: [:])
    var color: OptionColor?
    var isOpened = false
    var isReadOnly = false
    let onOpen: () -> Void
    @Environment(\.words) private var words

    var body: some View {
        let buttons = properties.filter { $0.automationId != nil }
        Hovering { isHovered in
            VStack(alignment: .leading, spacing: 0) {
                Button(action: onOpen) { content.frame(maxWidth: .infinity, alignment: .topLeading).contentShape(.rect) }.buttonStyle(.plain)
                    .accessibilityAddTraits(isOpened ? .isSelected : [])
                if !buttons.isEmpty {
                    FlowLayout(spacing: 4, lineSpacing: 4) { ForEach(buttons) { RowButton(page: page, property: $0, isDisabled: isReadOnly) } }.padding([.horizontal, .bottom], 10)
                }
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .background(color?.rowFill ?? .card)
            .overlay { Rectangle().strokeBorder(isOpened ? Tone.ink : isHovered ? .ink.faded(0.4) : .border).allowsHitTesting(false) }
        }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 0) {
            if card.picture != .none { CardPicture(page: page, card: card) }
            VStack(alignment: .leading, spacing: 6) {
                RowTitle(page: page, isWrapped: true).text(.xs, lineHeight: 18)
                ForEach(properties) { property in
                    if let value = page.value(of: property) {
                        HStack(spacing: 6) {
                            ValueView(property: property, value: value, isWrapped: true)
                            if property.type == .checkbox { Text(verbatim: property.name) }
                        }
                        .text(.xxs)
                        .foregroundStyle(.mutedInk)
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
        }
    }
}

/// Shows the rows that a long group keeps back.
struct MoreRowsButton: View {
    let count: Int
    let action: () -> Void
    @Environment(\.words) private var words

    var body: some View {
        if count > 0 { BoxButton(words("database.cardsMore", ["count": .count(count)]), look: .ghost, size: .sm, isWide: true, action: action) }
    }
}

/// The line above the rows of a group. A press folds them away.
struct GroupHead: View {
    let key: GroupKey
    let grouping: ViewGrouping
    let count: Int
    let isOpen: Bool
    let onToggle: () -> Void
    /// `nil` when nobody can put a row into the group.
    var onCreate: (() -> Void)?
    @Texts private var texts
    @Environment(\.planeSize) private var planeSize
    @Environment(\.words) private var words

    var body: some View {
        let name = texts.name(of: key, in: grouping)
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                Button(action: onToggle) {
                    Hovering { isHovered in
                        HStack(spacing: 8) {
                            Icon(.chevronRight, size: 14).rotationEffect(.degrees(isOpen ? 90 : 0)).foregroundStyle(.mutedInk)
                            GroupLabel(key: key, view: grouping)
                            CountText(count)
                        }
                        .padding(.horizontal, 12)
                        .frame(maxHeight: .infinity)
                        .background(isHovered ? Tone.muted.faded(0.6) : .clear)
                        .contentShape(.rect)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(words("database.groupFold", ["name": .text(name)]))
                .accessibilityValue(isOpen ? "1" : "0")
                if let onCreate { BarIconButton(words("database.groupAdd", ["name": .text(name)]), .plus, line: .none, action: onCreate) }
                Spacer(minLength: 0)
            }
            .frame(height: BarHeight.section - 1)
            Hairline()
        }
        .frame(width: planeSize.width > 0 ? planeSize.width : nil)
        .background(.muted.mixed(0.35, with: .background))
        .sticksToSide()
    }
}

// MARK: - Lists and galleries

/// The rows of a view as plain lines, which leaves the most room for titles.
struct DatabaseList: View {
    let view: ShownView
    let lines: [RowLine]
    /// The rows among which each one can change its place.
    let rows: [MemoPage]
    let drag: RowDrag
    let colors: RowColors
    @Environment(\.planeSize) private var planeSize

    private static let depthStep = 20.0

    var body: some View {
        let isTree = view.source.parentProperty != nil
        let isNarrow = planeSize.width < 640
        LazyVStack(spacing: 0) {
            ForEach(lines) { line in
                VStack(spacing: 0) {
                    HStack(spacing: 0) {
                        if isTree { BranchToggle(row: line.page, isOpen: line.isOpen).padding(.leading, 12 + Double(line.depth) * Self.depthStep) }
                        Button { view.onRowOpen(line.page.id) } label: {
                            Hovering { isHovered in
                                content(line.page, isNarrow: isNarrow)
                                    .padding(.leading, isTree ? 6 : isNarrow ? 16 : 20)
                                    .padding(.trailing, isNarrow ? 16 : 20)
                                    .padding(.vertical, 8)
                                    .frame(maxWidth: .infinity, minHeight: 39, alignment: .leading)
                                    .background(line.page.id == view.openedRowId ? Tone.ink.faded(0.08) : colors.color(of: line.page)?.rowFill ?? (isHovered ? .muted.faded(0.4) : .clear))
                                    .contentShape(.rect)
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(line.page.id == view.openedRowId ? .isSelected : [])
                        let buttons = view.properties.filter { $0.automationId != nil }
                        if !buttons.isEmpty {
                            HStack(spacing: 4) { ForEach(buttons) { RowButton(page: line.page, property: $0, isDisabled: view.isReadOnly) } }.padding(.leading, 8)
                                .padding(.trailing, isNarrow ? 8 : 20)
                        }
                    }
                    Hairline()
                }
                .actionMenu { view.actions(for: line.page, among: view.isSorted ? [] : view.neighbors(of: line.page, in: rows)) }
                .rowMoves(view, drag, line.page, among: rows)
            }
        }
        .frame(width: planeSize.width > 0 ? planeSize.width : nil)
    }

    @ViewBuilder private func content(_ page: MemoPage, isNarrow: Bool) -> some View {
        let values = view.properties.filter { page.value(of: $0) != nil }
        if isNarrow {
            VStack(alignment: .leading, spacing: 4) {
                RowTitle(page: page, isWrapped: true).text(.xs, lineHeight: 18)
                if !values.isEmpty {
                    FlowLayout(spacing: 12, lineSpacing: 4) { ForEach(values) { ValueView(property: $0, value: page.value(of: $0)) } }.text(.xxs).foregroundStyle(.mutedInk)
                }
            }
        } else {
            HStack(spacing: 16) {
                RowTitle(page: page).text(.xs).frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 12) { ForEach(values) { ValueView(property: $0, value: page.value(of: $0)).fixedSize() } }.text(.xxs).foregroundStyle(.mutedInk)
                    .frame(maxWidth: planeSize.width * 0.6, alignment: .trailing).fixedSize(horizontal: true, vertical: false).clipped()
            }
        }
    }
}

/// The rows of a view as cards side by side.
struct DatabaseGallery: View {
    let view: ShownView
    let shown: [MemoPage]
    let rows: [MemoPage]
    let drag: RowDrag
    let colors: RowColors
    @Environment(\.planeSize) private var planeSize

    private var minWidth: Double {
        switch view.view.look.card.size {
        case .small: 144
        case .medium: 208
        case .large: 304
        }
    }

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: min(minWidth, max(1, planeSize.width - 32))), spacing: 12, alignment: .top)], spacing: 12) {
            ForEach(shown) { page in
                RowCard(
                    page: page, properties: view.properties, card: view.view.look.card, color: colors.color(of: page), isOpened: page.id == view.openedRowId,
                    isReadOnly: view.isReadOnly
                ) { view.onRowOpen(page.id) }
                .actionMenu { view.actions(for: page, among: view.isSorted ? [] : rows) }
                .rowMoves(view, drag, page, among: rows, isSideways: true)
            }
        }
        .padding(planeSize.width < 640 ? 16 : 20)
        .frame(width: planeSize.width > 0 ? planeSize.width : nil)
    }
}
