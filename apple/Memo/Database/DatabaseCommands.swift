import MemoKit
import SwiftUI

/// One cell with what it is to have.
struct CellChange {
    var page: MemoPage
    var property: MemoProperty
    var value: RowValue?
}

/// What the user can do with databases.
///
/// Rows show at once and work without a connection, and so does how a view looks. Properties and options need the hub, because two devices that change
/// them apart would give the values another meaning.
struct DatabaseCommands {
    let memo: MemoCommands

    var store: MemoStore { memo.store }
    var hub: HubClient { memo.session.hub }
    var words: Words { memo.words }
    var toasts: Toasts { memo.toasts }

    private static let titleLength = 1000

    // MARK: - Rows

    /// Returns the id of the new row. `values` count more than the defaults of the properties.
    func createRow(in source: MemoSource, _ values: [String: JSON] = [:], title: String = "") -> String {
        let place = NewPage.Place(parentId: source.databaseId, position: store.pages.lastPosition(in: source.databaseId))
        let page = NewPage(
            place: place, title: title, sourceId: source.id, values: source.beginnings.merging(values) { $1 }.filter { !$0.value.isNull })
        store.change(.createPage(page))
        return page.id
    }

    /// Only what differs goes to the hub in a relation, because other devices may add rows at the same time.
    private func operations(_ changes: [CellChange]) -> [MemoOperation] {
        var order: [String] = []
        var cells: [String: [CellChange]] = [:]
        for change in changes {
            if cells[change.page.id] == nil { order.append(change.page.id) }
            cells[change.page.id, default: []].append(change)
        }
        return order.flatMap { id -> [MemoOperation] in
            var found: [MemoOperation] = []
            var (relations, values): ([String: RelationChange], [String: JSON]) = ([:], [:])
            for cell in cells[id] ?? [] {
                switch cell.property.type {
                case .title:
                    let title = (cell.value?.text ?? "").split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: " ")
                    found.append(.updatePage(id: id, changes: ["title": .string(String(title.prefix(Self.titleLength)))]))
                case .relation:
                    relations[cell.property.id] = RelationChange(from: cell.page.value(of: cell.property)?.related ?? [], to: cell.value?.related ?? [])
                default: values[cell.property.id] = cell.value?.json ?? .null
                }
            }
            if !relations.isEmpty { found.append(.changeRelations(id: id, values: relations)) }
            if !values.isEmpty { found.append(.setValues(id: id, values: values)) }
            return found
        }
    }

    func changeCell(_ page: MemoPage, _ property: MemoProperty, _ value: RowValue?) {
        store.change(operations([CellChange(page: page, property: property, value: value)]))
    }

    /// Changes several cells, and offers to take that back, because it is easy to hit more than was meant. `message` says what that comes to.
    func changeCells(_ changes: [CellChange], message: String? = nil) {
        let real = changes.filter { $0.page.value(of: $0.property) != $0.value }
        guard !real.isEmpty else { return }
        let former = real.map { CellChange(page: $0.page, property: $0.property, value: $0.page.value(of: $0.property)) }
        store.change(operations(real))
        if real.count == 1, message == nil { return }
        toasts.offer(message ?? words("database.cellsChanged", ["count": .count(real.count)]), words("undo")) {
            // A relation is told by what it leads to now, so the rows are read again.
            store.change(operations(former.map { CellChange(page: store.pages[$0.page.id] ?? $0.page, property: $0.property, value: $0.value) }))
        }
    }

    func removeRows(_ rows: [MemoPage]) {
        guard !rows.isEmpty else { return }
        store.change(rows.map { .trashPage(id: $0.id) })
        toasts.offer(words("database.rowsRemoved", ["count": .count(rows.count)]), words("undo")) { store.change(rows.map { .restorePage(id: $0.id) }) }
    }

    // MARK: - Asking the hub

    private static let refusals = [
        "NETWORK": "needsConnection", "MEMO_NAME_TAKEN": "nameTaken", "MEMO_LIMIT_REACHED": "limit", "MEMO_PAGE_READ_ONLY": "locked",
        "MEMO_FORMULA_INVALID": "formulaInvalid", "MEMO_LAST_VIEW": "lastView", "MEMO_LAST_SOURCE": "lastSource", "MEMO_TREE_CYCLE": "sourceBelowItself",
        "MEMO_TREE_TOO_DEEP": "sourceTooDeep", "MEMO_FOLDER_HAS_FOLDERS": "folderHasFolders", "MEMO_ROWS_ARE_PAGES": "folderHasFolders",
    ]

    /// `nil` when it did not work. The user is told why.
    func ask<Answer>(_ request: () async throws -> Answer) async -> Answer? {
        do { return try await request() } catch {
            let code = (error as? HubError)?.code ?? (error is URLError ? "NETWORK" : "")
            toasts.fail(words("database.\(Self.refusals[code] ?? "failed")"))
            return nil
        }
    }

    @discardableResult func changeSource(_ request: () async throws -> MemoSource) async -> MemoSource? {
        guard let source = await ask(request) else { return nil }
        await store.receive(MemoStructure(sources: [source]))
        return source
    }

    /// Asks for something that the hub does with what this device has written.
    func askAfterSending<Answer>(_ request: () async throws -> Answer) async -> Answer? {
        await ask {
            try await store.sendEverything()
            return try await request()
        }
    }

    // MARK: - Sources

    /// The rows are at the hub before it, and the app asks for them and for the views afterwards.
    func moveSource(_ id: String, to databaseId: String) async -> MemoSource? {
        guard let moved = await askAfterSending({ try await hub.moveSource(id, to: databaseId) }) else { return nil }
        await store.receive(MemoStructure(sources: [moved]))
        await store.sync()
        return moved
    }

    /// Makes a database of a folder. Nothing takes this back.
    func convertFolder(_ id: String) async -> Bool {
        guard await askAfterSending({ try await hub.convertFolder(id) }) != nil else { return false }
        await store.sync()
        return true
    }

    /// Makes a database of a table or a list in a text.
    func convertBlock(_ blockId: String, of pageId: String, named title: String) async {
        let id = UUID().uuidString.lowercased()
        guard await askAfterSending({ try await hub.convertBlock(blockId, of: pageId, to: id, title: title) }) != nil else { return }
        await store.sync()
    }

    /// The hub replaces all settings, so what does not change goes along.
    @discardableResult func changeSettings(of source: MemoSource, _ changes: [String: JSON]) async -> MemoSource? {
        await changeSource { try await hub.changeSource(source.id, ["settings": source.settings.merging(changes).withoutNulls]) }
    }

    // MARK: - Properties

    func removeProperty(_ property: MemoProperty) async {
        guard await changeSource({ try await hub.removeProperty(property.id) }) != nil else { return }
        toasts.offer(words("database.propertyRemoved", ["name": .text(property.name)]), words("undo")) {
            Task { await changeSource { try await hub.restoreProperty(property.id) } }
        }
    }

    /// Returns the id of the new option.
    func addOption(_ name: String, to property: MemoProperty) async -> String? {
        let id = UUID().uuidString.lowercased()
        let colors = OptionColor.allCases
        var option: JSON = ["id": .string(id), "name": .string(name), "color": .string(colors[property.options.count % colors.count].rawValue)]
        if property.type == .status { option = option.merging(["group": .string(StatusGroup.todo.rawValue)]) }
        return await changeSource { try await hub.addOption(to: property.id, option) } == nil ? nil : id
    }

    // MARK: - Views

    func addView(_ type: ViewType, to pageId: String, sourceId: String?, blockId: String? = nil, name: String = "", config: JSON? = nil) async -> MemoView? {
        var view: [String: JSON] = [
            "id": .string(UUID().uuidString.lowercased()), "pageId": .string(pageId), "name": .string(name), "type": .string(type.rawValue),
        ]
        if let sourceId { view["sourceId"] = .string(sourceId) }
        if let blockId { view["blockId"] = .string(blockId) }
        if let config { view["config"] = config }
        guard let added = await ask({ try await hub.addView(.object(view)) }) else { return nil }
        await store.receive(MemoStructure(views: [added]))
        return added
    }

    /// The hub also copies the views of a dashboard, so the app asks for them.
    func duplicateView(_ view: MemoView) async -> MemoView? {
        guard let copy = await ask({ try await hub.duplicateView(view.id) }) else { return nil }
        await store.receive(MemoStructure(views: [copy]))
        if view.type == .dashboard { await store.sync() }
        return copy
    }

    /// The views of a dashboard go with it.
    func removeView(_ view: MemoView) async {
        guard await ask({ try await hub.removeView(view.id) }) != nil else { return }
        await store.receive(MemoStructure(deletedViewIds: [view.id] + store.views.values.filter { $0.blockId == view.id }.map(\.id)))
    }

    func changeView(_ view: MemoView, _ changes: [String: JSON]) { store.change(.updateView(id: view.id, changes: changes)) }

    /// The hub replaces the whole configuration, so what does not change goes along.
    func changeLook(of view: MemoView, _ change: (inout ViewConfig) -> Void) {
        var look = view.look
        change(&look)
        changeView(view, ["config": .object((look.raw.object ?? [:]).filter { !$0.value.isNull })])
    }

    // MARK: - What a view leaves out

    /// At first only the user sees that, so that a look at something does not change the view for everybody.
    func choose(_ view: MemoView, filter: MemoFilter? = nil, sorts: [RowSort]? = nil) {
        store.change(.setPreference(viewId: view.id, view.preferring(filter: filter, sorts: sorts)))
    }

    func clearChoice(_ view: MemoView) { choose(view, filter: MemoFilter(), sorts: []) }
    /// Goes back to what the view says.
    func dropChoice(_ view: MemoView) { store.change(.setPreference(viewId: view.id, .null)) }

    func shareChoice(_ view: MemoView) {
        var look = view.look
        (look.filter, look.sorts) = (view.filter, view.sorts)
        store.change(.updateView(id: view.id, changes: ["config": look.raw]), .setPreference(viewId: view.id, .null))
    }

    // MARK: - Templates

    func createTemplate(in source: MemoSource) -> String {
        let place = NewPage.Place(parentId: source.databaseId, position: store.pages.lastPosition(in: source.databaseId))
        let page = NewPage(place: place, title: "", isTemplate: true, sourceId: source.id)
        store.change(.createPage(page))
        return page.id
    }

    /// `nil` when it did not work. Then the user can go on with an empty row.
    func createRow(of template: MemoPage, in source: MemoSource, _ values: [String: JSON], onEmptyRow: @escaping () -> Void) async -> String? {
        do {
            try await store.sendEverything()
            let id = try await hub.addRow(of: template, to: source, at: store.pages.lastPosition(in: source.databaseId), values: values)
            await store.sync()
            return id
        } catch {
            toasts.show(
                Toast(text: words("database.templateFailed"), kind: .error, actionLabel: words("database.templateNone"), action: onEmptyRow))
            return nil
        }
    }

    // MARK: - Tables of other apps

    func saveCsv(of source: MemoSource, _ view: MemoView, named name: String) async {
        do {
            try await store.sendEverything()
            let file = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).csv")
            try (try await hub.readCsv(of: source.id, view.id)).write(to: file)
            try FileSaver.save(file, "\(name).csv")
        } catch {
            toasts.fail(words("database.csvFailed"))
        }
    }

    /// Sends the pieces one after the other. When one fails, the rows of those before it stay.
    func importCsv(_ table: CsvTable, to sourceId: String, onProgress: (Int) -> Void) async -> (rowCount: Int, lostCount: Int, isComplete: Bool) {
        var (rowCount, lostCount, isComplete) = (0, 0, false)
        do {
            try await store.sendEverything()
            for piece in table.pieces {
                let receipt = try await hub.addCsv(piece.csv, id: UUID().uuidString.lowercased(), to: sourceId)
                rowCount += receipt.rowCount
                lostCount += receipt.lostCount
                await store.receive(MemoStructure(sources: [receipt.source]))
                onProgress(rowCount)
            }
            isComplete = true
        } catch { Log.error("CSV 를 넣지 못했다", error) }
        await store.sync()
        return (rowCount, lostCount, isComplete)
    }
}

/// Gives a view what it needs for `DatabaseCommands`.
@propertyWrapper struct DatabaseTools: DynamicProperty {
    @Commands private var commands
    var wrappedValue: DatabaseCommands { DatabaseCommands(memo: commands) }
}
