import MemoKit
import SwiftUI

/// A row with what rollups and formulas come to, and as the hub has it.
private struct SeenRow {
    let stored: MemoPage
    let storedSource: MemoSource
    let page: MemoPage
    let source: MemoSource

    init(_ page: MemoPage, _ source: MemoSource, _ session: MemoSession) {
        let reader = session.seen.reader(for: source.id)
        (stored, storedSource, self.source) = (page, source, reader.see(source))
        self.page = reader.fill([page], of: source).first ?? page
    }
}

/// The few properties that stand below the title of a row, larger than the others.
struct PinnedProperties: View {
    let page: MemoPage
    let source: MemoSource
    let isEditable: Bool
    /// Nobody changes how the database is made.
    let isLocked: Bool
    @Environment(MemoSession.self) private var session
    @Environment(\.shellWidth) private var width
    @Environment(\.words) private var words

    var body: some View {
        let row = SeenRow(page, source, session)
        let pinned = row.source.pinnedProperties
        if !pinned.isEmpty {
            LazyVGrid(
                columns: Array(repeating: GridItem(.flexible(), spacing: 0, alignment: .top), count: width == .phone ? min(2, pinned.count) : pinned.count), spacing: 0
            ) {
                ForEach(pinned) { property in
                    VStack(alignment: .leading, spacing: 0) {
                        HStack(spacing: 6) {
                            Icon(property.icon, size: 14)
                            Text(verbatim: property.name).text(.xxs).lineLimit(1)
                            Spacer(minLength: 0)
                            PropertyTalkButton(property: property, isHovered: true).frame(height: 14)
                        }
                        .foregroundStyle(.mutedInk)
                        .padding(.horizontal, 10)
                        .padding(.top, 10)
                        RowPropertyValue(row: row, property: property, isEditable: isEditable, isLocked: isLocked, isLarge: true).frame(minHeight: 44)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .background(.card)
                    .overlay(alignment: .trailing) { Hairline(isVertical: true) }
                    .overlay(alignment: .bottom) { Hairline() }
                }
            }
            .overlay(alignment: .leading) { Hairline(isVertical: true) }
            .overlay(alignment: .top) { Hairline() }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(words("database.pinned"))
        }
    }
}

/// What a row has in the properties of its source. Those that stand below the title are not here, and hidden ones come after a press.
struct RowProperties: View {
    let page: MemoPage
    let source: MemoSource
    let isEditable: Bool
    /// Nobody changes how the database is made.
    let isLocked: Bool
    @State private var showsAll = false
    @Environment(MemoSession.self) private var session
    @Environment(Navigator.self) private var navigator
    @Environment(\.shellWidth) private var width
    @Environment(\.words) private var words

    var body: some View {
        let row = SeenRow(page, source, session)
        let pinned = Set(row.source.rowLayout.pinned)
        let properties = row.source.pageProperties.filter { !pinned.contains($0.id) }
        let shown = properties.filter { showsAll || row.source.shows($0, in: row.page) }
        let hiddenCount = properties.count { !row.source.shows($0, in: row.page) }
        VStack(spacing: 0) {
            Hairline()
            ForEach(shown) { property in
                Hovering { isHovered in
                    HStack(alignment: .top, spacing: 0) {
                        name(property)
                        RowPropertyValue(row: row, property: property, isEditable: isEditable, isLocked: isLocked)
                        PropertyTalkButton(property: property, isHovered: isHovered).padding(.top, Platform.isTouched ? 10 : 4)
                    }
                }
                .background(alignment: .leading) { Hairline(isVertical: true).padding(.leading, nameWidth - 1) }
                Hairline()
            }
            if hiddenCount > 0 || !isLocked {
                FlowLayout(spacing: 4, lineSpacing: 4) {
                    if !isLocked {
                        BoxButton(words("database.propertyAdd"), icon: .plus, look: .ghost, size: .xs) { navigator.dialog = .property(sourceId: source.id, nil, viewId: nil) }
                        BoxButton(words("database.pageLayout"), icon: .layoutPanelTop, look: .ghost, size: .xs) { navigator.dialog = .pageLayout(sourceId: source.id) }
                    }
                    if hiddenCount > 0 {
                        BoxButton(
                            showsAll ? words("database.propertiesFold") : words("database.propertiesHidden", ["count": .count(hiddenCount)]), icon: showsAll ? .chevronUp : .chevronDown,
                            look: .ghost, size: .xs
                        ) { showsAll.toggle() }
                    }
                }
                .foregroundStyle(.mutedInk)
                .padding(.vertical, 4)
                .frame(maxWidth: .infinity, alignment: .leading)
                Hairline()
            }
        }
        .refreshing(source)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(words("database.properties"))
    }

    private var nameWidth: Double { width == .phone ? 128 : 160 }

    private func name(_ property: MemoProperty) -> some View {
        Button { navigator.dialog = .property(sourceId: source.id, property.id, viewId: nil) } label: {
            Hovering { isHovered in
                HStack(spacing: 8) {
                    Icon(property.icon, size: 14)
                    Text(verbatim: property.name).text(.xs).lineLimit(1)
                    Spacer(minLength: 0)
                }
                .foregroundStyle(isHovered && !isLocked ? Tone.ink : .mutedInk)
                .padding(.horizontal, 4)
                .frame(width: nameWidth, height: Platform.isTouched ? 44 : 32)
                .contentShape(.rect)
            }
        }
        .buttonStyle(.plain)
        .disabled(isLocked)
    }
}

/// What an open row has in one property, with a way to change it in place.
private struct RowPropertyValue: View {
    let row: SeenRow
    let property: MemoProperty
    let isEditable: Bool
    let isLocked: Bool
    var isLarge = false
    @State private var isEditing = false
    @DatabaseTools private var tools
    @Environment(\.people) private var people
    @Environment(\.openURL) private var openURL
    @Environment(\.words) private var words

    private var isFixed: Bool { !isEditable || !property.isWritten }
    private var value: RowValue? { row.page.value(of: property) }
    private var filling: TemplateFilling? { row.stored.isTemplate ? row.storedSource.filling(of: property.id, in: row.stored.id) : nil }

    var body: some View {
        HStack(spacing: 0) {
            content.frame(maxWidth: .infinity, minHeight: isLarge ? 44 : Platform.isTouched ? 44 : 32, alignment: .leading)
            if case .url(let text)? = value, let url = URL(string: text.contains("://") ? text : "https://\(text)") {
                IconButton(words("database.openLink"), .externalLink, size: .sm) { openURL(url) }
            }
            if row.stored.isTemplate, isEditable, !isLocked, !TemplateFilling.choices(for: property.type).isEmpty { fillings }
        }
        .box(isPresented: Binding(get: { isEditing && !property.isTextEdited }, set: { if !$0 { isEditing = false } }), alignsEnd: false) {
            ValueForm(rowId: row.page.id, property: property, isLocked: isLocked)
        }
    }

    @ViewBuilder private var content: some View {
        let related = value?.related ?? []
        if isEditing, property.isTextEdited {
            LineField(text: value?.written ?? "", hasLines: property.type == .text, isLarge: isLarge, label: property.name) { text in
                isEditing = false
                guard let text, case .value(let next) = WrittenValue.read(text, as: property) else { return }
                tools.changeCell(row.stored, property, next)
            }
        } else if !related.isEmpty {
            HStack(alignment: .top, spacing: 4) {
                RelatedRows(page: row.stored, propertyId: property.id, ids: related)
                if !isFixed { IconButton(words("database.edit", ["name": .text(property.name)]), .pencil, size: .xs, action: press) }
            }
            .padding(.leading, 10)
            .padding(.trailing, 4)
            .padding(.vertical, 6)
        } else if property.automationId != nil {
            RowButton(page: row.page, property: property, isDisabled: !isEditable).padding(.horizontal, 10)
        } else if isFixed {
            shown
        } else {
            Button(action: press) {
                Hovering { isHovered in
                    shown.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading).background(isHovered ? Tone.muted.faded(0.4) : .clear).contentShape(.rect)
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(words("database.edit", ["name": .text(property.name)]))
            .accessibilityAddTraits(property.type == .checkbox && value?.isChecked == true ? .isSelected : [])
        }
    }

    private var shown: some View {
        Group {
            if let filling {
                Text(verbatim: words("database.filling.\(filling.rawValue)")).foregroundStyle(.ink)
            } else if value == nil, property.type != .checkbox {
                Text(verbatim: words("database.empty")).foregroundStyle(.mutedInk)
            } else {
                ValueView(property: property, value: value, isWrapped: true)
            }
        }
        .text(isLarge ? .sm : .xs)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
    }

    private func press() {
        switch property.type {
        case .checkbox: tools.changeCell(row.stored, property, value?.isChecked == true ? nil : .checkbox(true))
        case .person where people.isEmpty: tools.changeCell(row.stored, property, value == nil ? .person([tools.store.userId]) : nil)
        default: if property.hasEditor(among: people) { isEditing = true }
        }
    }

    /// Lets a template leave a property open until somebody makes a row of it.
    private var fillings: some View {
        let label = words("database.fillingOf", ["name": .text(property.name)])
        let choices: [TemplateFilling?] = [nil] + TemplateFilling.choices(for: property.type)
        return BoxMenu {
            MenuRows(
                actions: choices.map { choice in
                    MenuAction(choice?.rawValue ?? "none", words(choice.map { "database.filling.\($0.rawValue)" } ?? "database.fillingNone"), isOn: choice == filling) {
                        Task { await tools.changeSettings(of: row.storedSource, ["templates": row.storedSource.fillings(setting: property.id, of: row.stored.id, to: choice)]) }
                    }
                })
        } label: { _ in
            Icon(.calendarClock, size: 14).foregroundStyle(filling == nil ? Tone.mutedInk : .ink).frame(width: 28, height: 28).contentShape(.rect)
        }
        .accessibilityLabel(label)
        .help(label)
    }
}

/// Writes a value where it stands. `onEnd` gets nothing when the user gives up.
private struct LineField: View {
    let hasLines: Bool
    let isLarge: Bool
    let label: String
    let onEnd: (String?) -> Void
    @State private var draft: String
    @State private var isDone = false
    @FocusState private var isFocused: Bool

    init(text: String, hasLines: Bool, isLarge: Bool, label: String, onEnd: @escaping (String?) -> Void) {
        self.hasLines = hasLines
        self.isLarge = isLarge
        self.label = label
        self.onEnd = onEnd
        _draft = State(initialValue: text)
    }

    var body: some View {
        Group { if hasLines { TextField("", text: $draft, axis: .vertical) } else { TextField("", text: $draft) } }
            .textFieldStyle(.plain)
            .text(isLarge ? .sm : .xs)
            .foregroundStyle(.ink)
            .focused($isFocused)
            .onSubmit { finish(draft) }
            .onKeyPress(.escape) {
                finish(nil)
                return .handled
            }
            .onChange(of: isFocused) { if !isFocused { finish(draft) } }
            .onAppear { isFocused = true }
            .accessibilityLabel(label)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .frame(maxHeight: .infinity)
            .background(.popover)
            .overlay { Rectangle().strokeBorder(.ring).allowsHitTesting(false) }
    }

    private func finish(_ text: String?) {
        guard !isDone else { return }
        isDone = true
        onEnd(text)
    }
}

/// The rows that a relation leads to, each a way to it. When there are more than the row knows of, a press asks the hub for the rest.
private struct RelatedRows: View {
    /// The most that a row knows of.
    private static let known = 100

    let page: MemoPage
    let propertyId: String
    let ids: [String]
    @State private var found: [RelatedRow]?
    @State private var cursor: String?
    @State private var isBusy = false
    @State private var hasFailed = false
    @Texts private var texts
    @Environment(MemoSession.self) private var session
    @Environment(MemoStore.self) private var store
    @Environment(Navigator.self) private var navigator
    @Environment(\.words) private var words

    var body: some View {
        let rows = found?.map { (id: $0.id, name: $0.title.isEmpty ? texts.page($0.id) : $0.title) } ?? ids.map { (id: $0, name: texts.page($0)) }
        VStack(alignment: .leading, spacing: 4) {
            FlowLayout(spacing: 4, lineSpacing: 4) {
                ForEach(rows, id: \.id) { row in
                    Button { navigator.open(store.pages[row.id]?.route() ?? .page(row.id)) } label: { RowChip(name: row.name) }.buttonStyle(.plain)
                }
            }
            if page.related(by: propertyId).count >= Self.known, found == nil || cursor != nil {
                BoxButton(words(hasFailed ? "database.relatedFailed" : "database.relatedMore"), look: .ghost, size: .xs, isBusy: isBusy, action: load)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onChange(of: ids) { (found, cursor) = (nil, nil) }
    }

    private func load() {
        isBusy = true
        Task {
            do {
                let more = try await session.hub.readRelated(to: page.id, by: propertyId, after: cursor)
                (found, cursor, hasFailed) = ((found ?? []) + more.rows, more.nextCursor, false)
            } catch { hasFailed = true }
            isBusy = false
        }
    }
}
