import MemoKit
import SwiftUI

/// The views of a database in the text of a memo. They are its own, so what is chosen here does not change the database.
struct EmbeddedDatabase<Fallback: View>: View {
    private static var maxHeight: Double { 448 }

    /// The memo with the block.
    let pageId: String
    let blockId: String
    let database: MemoPage
    let isEditable: Bool
    /// What stands there as long as no view is known.
    @ViewBuilder let fallback: () -> Fallback
    @State private var viewId: String?
    @State private var state = ViewState()
    @DatabaseTools private var tools
    @Environment(MemoStore.self) private var store
    @Environment(Navigator.self) private var navigator
    @Environment(\.isOnPaper) private var isOnPaper
    @Environment(\.words) private var words

    var body: some View {
        let views = store.views.embedded(in: pageId, blockId, store.sources)
        if let view = views.first(where: { $0.id == viewId }) ?? views.first, let shown = shown(view) {
            let name = words.name(of: database)
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    Button(action: open) {
                        Hovering { isHovered in
                            HStack(spacing: 8) {
                                Icon(.table2, size: 14).foregroundStyle(.mutedInk)
                                Text(verbatim: name).text(.xs, .semibold).underline(isHovered).foregroundStyle(.ink).lineLimit(1)
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 12)
                            .frame(maxHeight: .infinity)
                            .contentShape(.rect)
                        }
                    }
                    .buttonStyle(.plain)
                    if !isOnPaper { BarIconButton(words("database.openWhole"), .maximize2, line: .none, width: 36, action: open) }
                }
                .frame(height: BarHeight.section - 1)
                .background(.card)
                if !isOnPaper { ViewToolbar(shown: shown, views: views) { viewId = $0 } }
                ViewBody(shown: shown).frame(height: height(of: shown))
                if !isOnPaper { ViewFoot(shown: shown, isBounded: false) }
            }
            .background(.background)
            .overlay { Rectangle().strokeBorder(.border).allowsHitTesting(false) }
            .padding(.vertical, 2)
            .refreshing(shown.stored)
            .accessibilityElement(children: .contain)
            .accessibilityLabel(name)
        } else {
            fallback()
        }
    }

    private func open() { navigator.open(.page(PagePlace(pageId: database.id))) }

    private func shown(_ view: MemoView) -> ShownView? {
        ShownView(
            view, state: state, tools: tools, isLocked: !isEditable || database.isReadOnly || !database.isEditable, isReadOnly: !database.isFillable || database.trashedAt != nil
        ) { rowId in navigator.open(.page(PagePlace(pageId: database.id, rowId: rowId))) }
    }

    /// As high as what it shows, up to what still lets the text around it be seen. What it shows scrolls by itself, so its height is worked out from the rows.
    private func height(of shown: ShownView) -> Double {
        let count = Double(shown.shown.rows.count)
        let groups = Double(shown.shown.groups?.count ?? 0)
        let wanted: Double =
            switch shown.view.type {
            case .table: 36 * (count + 2) + 36 * groups + 1
            case .list: max(120, 37 * count + 36 * groups + 1)
            case .map:
                switch shown.view.look.mapHeight {
                case .small: 240
                case .medium: 360
                case .large: 448
                }
            default: Self.maxHeight
            }
        return min(max(wanted, 108), Self.maxHeight)
    }
}

/// Asks which database to show in the text, or for the name of a new one.
struct EmbedDialog: View {
    /// The memo that gets it.
    let pageId: String
    let onInsert: (JSON) -> Void
    @State private var isNew = false
    @State private var isBusy = false
    @DatabaseTools private var tools
    @Texts private var texts
    @Environment(MemoStore.self) private var store
    @Environment(\.dismissFloating) private var dismiss
    @Environment(\.words) private var words

    var body: some View {
        if isNew {
            NameStep(title: words("database.create"), label: words("database.name"), submitLabel: words("createFolderSubmit"), text: "", onBack: { isNew = false }, onSubmit: embedNew)
        } else {
            let found = store.pages.values.filter { $0.isDatabase && $0.isListed }.sorted { words.name(of: $0).localizedCompare(words.name(of: $1)) == .orderedAscending }
                .flatMap { store.sources.list(of: $0.id) }
            DialogFrame(words("blockName.database"), description: words("database.embedDescription")) {
                VStack(spacing: 0) {
                    FormLine(words("database.create"), .plus) { isNew = true }
                    Hairline()
                    BoundedScroll(360) {
                        VStack(spacing: 0) {
                            ForEach(found) { source in
                                PickRow(isChosen: false) {
                                    isBusy = true
                                    Task {
                                        _ = await embed(source, as: "pageLink")
                                        isBusy = false
                                    }
                                } label: {
                                    Icon(.table2, size: 14).foregroundStyle(.mutedInk)
                                    Text(verbatim: texts.name(of: source)).lineLimit(1)
                                }
                                Hairline()
                            }
                        }
                    }
                }
                .allowsHitTesting(!isBusy)
            }
        }
    }

    /// The hub keeps the views of a text, so it needs a connection.
    private func embed(_ source: MemoSource, as kind: String) async -> Bool {
        let blockId = UUID().uuidString.lowercased()
        guard await tools.askAfterSending({}) != nil, await tools.addView(.table, to: pageId, sourceId: source.id, blockId: blockId) != nil else { return false }
        onInsert(["type": .string(kind), "attrs": ["id": .string(blockId), "pageId": .string(source.databaseId)]])
        dismiss()
        return true
    }

    private func embedNew(_ name: String) async -> Bool {
        let databaseId = tools.memo.createDatabase(in: pageId, name)
        guard await tools.askAfterSending({}) != nil else { return false }
        if store.sources.list(of: databaseId).isEmpty { await store.sync() }
        guard let source = store.sources.list(of: databaseId).first else { return false }
        return await embed(source, as: "childPage")
    }
}
