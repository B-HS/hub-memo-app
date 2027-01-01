import MemoKit
import SwiftUI

/// What the user can do with memos and folders. Everything shows at once and reaches the hub later.
struct MemoCommands {
    let session: MemoSession
    let navigator: Navigator
    let toasts: Toasts
    let words: Words
    /// Opens a screen in a window of its own, where the device can have several.
    let openWindow: ((MemoRoute) -> Void)?

    var store: MemoStore { session.store }
    private var pages: PageMap { store.pages }

    /// Names a memo or a folder. The default folder is named in the language of the app, and a page without a title gets a name too.
    func name(_ page: MemoPage) -> String { words.name(of: page) }

    // MARK: - Making

    private func create(_ kind: PageKind, in parentId: String?, _ title: String, filter: MemoFilter? = nil) -> String {
        let place = NewPage.Place(parentId: parentId, position: pages.lastPosition(in: parentId))
        let page = NewPage(kind: kind, place: place, title: title, filter: filter)
        store.change(.createPage(page))
        return page.id
    }

    /// Without a folder the memo goes to the default one. Returns the id of the new memo.
    func createMemo(in folderId: String? = nil, title: String = "") -> String {
        let id: String
        if let parentId = folderId ?? pages.notesFolder?.id { id = create(.page, in: parentId, title) } else {
            let page = NewPage(title: title)
            store.change(.createPage(page))
            id = page.id
        }
        session.origins.note(id)
        return id
    }

    func createFolder(in parentId: String?, _ name: String) -> String { create(.folder, in: parentId, name) }
    func createDatabase(in parentId: String?, _ name: String) -> String { create(.database, in: parentId, name) }
    func createSmartFolder(_ name: String, _ filter: MemoFilter) -> String { create(.smartFolder, in: nil, name, filter: filter) }

    func changeSmartFolder(_ folder: MemoPage, _ name: String, _ filter: MemoFilter) { update(folder, ["title": .string(name), "filter": filter.json]) }

    /// Makes a memo where the list is and opens it.
    func openNewMemo(in folderId: String? = nil, view: ListView = .all) {
        navigator.open(.page(createMemo(in: folderId), in: view))
    }

    // MARK: - Changing

    func update(_ page: MemoPage, _ changes: [String: JSON]) { store.change(.updatePage(id: page.id, changes: changes)) }
    func rename(_ page: MemoPage, _ title: String) { update(page, ["title": .string(title)]) }
    func togglePin(_ page: MemoPage) { update(page, ["isPinned": .bool(!page.isPinned)]) }
    /// Notes where the user is now, as the place where the memo was written.
    func addOrigin(_ page: MemoPage) {
        Task { if await !session.origins.noteHere(page.id, at: page.createdAt) { toasts.fail(words(session.origins.isRefused ? "app.origin.refused" : "app.origin.missing")) } }
    }

    func toggleReadOnly(_ page: MemoPage) { update(page, ["isReadOnly": .bool(!page.isReadOnly)]) }
    func setIcon(_ page: MemoPage, _ icon: PageIcon?) { update(page, ["icon": icon?.json ?? .null]) }

    /// The hub replaces the whole style, so what does not change goes along.
    func changeStyle(_ page: MemoPage, _ changes: [String: JSON]) { update(page, ["style": (page.style?.raw ?? [:]).merging(changes)]) }

    func setCover(_ page: MemoPage, _ cover: PageCover?) { update(page, ["cover": cover?.json ?? .null]) }

    /// `verification` is left out when it stays as it is.
    func setCheck(_ page: MemoPage, ownerId: String?, verification: JSON?) {
        var changes: [String: JSON] = ["ownerId": .optional(ownerId)]
        if let verification { changes["verification"] = verification }
        update(page, changes)
    }

    func pin(_ chosen: [MemoPage], _ isPinned: Bool) {
        store.change(chosen.map { .updatePage(id: $0.id, changes: ["isPinned": .bool(isPinned)]) })
    }

    func toggleFavorite(_ page: MemoPage) {
        store.change(.favoritePage(id: page.id, position: page.favoritePosition == nil ? pages.lastFavoritePosition : nil))
    }

    /// Puts pages at the end of a folder, in the order they are given in.
    func move(_ moved: [MemoPage], into parentId: String?) {
        var position = pages.lastPosition(in: parentId)
        var operations: [MemoOperation] = []
        for page in moved {
            operations.append(.movePage(id: page.id, parentId: parentId, position: position))
            position = Position.after(position)
        }
        store.change(operations)
    }

    func place(_ placement: PagePlacement) {
        store.change(.movePage(id: placement.page.id, parentId: placement.parentId, position: placement.position))
    }

    // MARK: - Putting away

    private func kindKey(_ page: MemoPage, _ act: String) -> String {
        page.isDatabase ? "\(act)Database" : page.kind == .page ? "\(act)Memo" : "\(act)Folder"
    }

    func remove(_ chosen: [MemoPage]) {
        guard let first = chosen.first else { return }
        store.change(chosen.map { .trashPage(id: $0.id) })
        let text = chosen.count == 1 ? words(kindKey(first, "deleted")) : words("choice.removed", ["count": .count(chosen.count)])
        toasts.offer(text, words("undo")) { store.change(chosen.map { .restorePage(id: $0.id) }) }
    }

    func restore(_ page: MemoPage) {
        store.change(.restorePage(id: page.id))
        toasts.show(Toast(text: words("restored"), kind: .success))
    }

    func archive(_ page: MemoPage) {
        store.change(.archivePage(id: page.id))
        toasts.offer(words(kindKey(page, "archived")), words("undo")) { store.change(.unarchivePage(id: page.id)) }
    }

    func unarchive(_ page: MemoPage) {
        store.change(.unarchivePage(id: page.id))
        toasts.show(Toast(text: words("unarchived"), kind: .success))
    }

    func changeSettings(_ changes: [String: JSON]) {
        Task {
            do { try await store.changeSettings(changes) } catch { toasts.fail(words("settingsFailed")) }
        }
    }

    // MARK: - What only the hub can do

    /// Copies a page with its text and what is below it.
    func duplicate(_ page: MemoPage) async {
        do {
            try await store.sendEverything()
            let id = try await session.hub.duplicatePage(page.id)
            await store.sync()
            toasts.offer(words("copy.done"), words("copy.open")) { if let copy = store.pages[id] { navigator.open(copy.route()) } }
        } catch {
            let isFull = (error as? HubError)?.code == "MEMO_LIMIT_REACHED"
            toasts.fail(words(store.connection != .online ? "copy.needsConnection" : isFull ? "copy.tooMany" : "copy.failed"))
        }
    }

    private func failTemplate(_ key: String) { toasts.fail(words(store.connection == .online ? key : "template.needsConnection")) }

    /// The memo stays as it is, and a copy of it becomes the template.
    func saveAsTemplate(_ page: MemoPage) async {
        do {
            try await store.sendEverything()
            let id = try await session.hub.duplicatePage(page.id)
            await store.sync()
            store.change(.updatePage(id: id, changes: ["isTemplate": true]))
            toasts.offer(words("template.saved"), words("template.open")) { navigator.open(.page(id, in: .pages(.templates))) }
        } catch {
            failTemplate("template.failed")
        }
    }

    /// Opens the new memo. Without a folder it goes to the default one.
    func createMemo(from template: MemoPage, in folderId: String? = nil, view: ListView = .all) async {
        do {
            try await store.sendEverything()
            let parentId = folderId ?? pages.notesFolder?.id
            let id = try await session.hub.createPage(from: template, in: parentId, at: parentId.map(pages.lastPosition))
            await store.sync()
            navigator.open(.page(id, in: view))
        } catch {
            failTemplate("template.useFailed")
        }
    }

    func openNewTemplate() {
        let place = pages.notesFolder.map { NewPage.Place(parentId: $0.id, position: pages.lastPosition(in: $0.id)) }
        let page = NewPage(place: place, title: "", isTemplate: true)
        store.change(.createPage(page))
        navigator.open(.page(page.id, in: .pages(.templates)))
    }

    func turnBack(_ template: MemoPage) { update(template, ["isTemplate": false]) }

    private func readMarkdown(_ page: MemoPage) async throws -> String {
        try await store.sendEverything()
        return "# \(name(page))\n\n\(try await session.hub.readMarkdown(of: page.id))"
    }

    func copyMarkdown(_ page: MemoPage) async {
        do {
            Clipboard.copy(try await readMarkdown(page))
            toasts.show(Toast(text: words("markdownCopied"), kind: .success))
        } catch {
            toasts.fail(words("markdownFailed"))
        }
    }

    func saveMarkdown(_ page: MemoPage) async {
        do {
            let file = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).md")
            try Data(try await readMarkdown(page).utf8).write(to: file)
            try FileSaver.save(file, "\(name(page)).md")
        } catch {
            toasts.fail(words("markdownFailed"))
        }
    }

    /// Gives the memo to another app.
    func send(_ page: MemoPage) async {
        do {
            let text = try await readMarkdown(page)
            // A memo is a file for some apps and letters for others, and only the file has its name.
            let file = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).md")
            try Data(text.utf8).write(to: file)
            FileSaver.send([try FileSaver.named(file, "\(name(page)).md")])
        } catch {
            toasts.fail(words("markdownFailed"))
        }
    }

    // MARK: - Versions

    /// The hub keeps the versions, so all of this needs a connection. Returns whether it worked.
    private func changeVersions(_ work: () async throws -> Void) async -> Bool {
        do {
            try await work()
            return true
        } catch {
            toasts.fail(words("versionFailed"))
            return false
        }
    }

    func keepVersion(of pageId: String, as name: String) async {
        if await changeVersions({ try await store.history(of: pageId).keep(as: name) }) { toasts.show(Toast(text: words("versionKept"), kind: .success)) }
    }

    func renameVersion(_ id: String, of pageId: String, to name: String) async {
        _ = await changeVersions { try await store.history(of: pageId).rename(id, to: name) }
    }

    func removeVersion(_ id: String, of pageId: String) async -> Bool { await changeVersions { try await store.history(of: pageId).remove(id) } }

    func restoreVersion(_ id: String, of pageId: String) async -> Bool {
        guard await changeVersions({ try await store.history(of: pageId).restore(id) }) else { return false }
        toasts.offer(words("versionRestored"), words("undo")) {
            Task { _ = await changeVersions { try await store.history(of: pageId).undoRestore() } }
        }
        return true
    }

    // MARK: - Pins of the sidebar

    private static let maxPins = 30

    func isPinned(_ route: MemoRoute) -> Bool { store.settings.pins.contains(route.address) }

    func togglePinned(_ route: MemoRoute) {
        let (pins, address) = (store.settings.pins, route.address)
        if !pins.contains(address), pins.count >= Self.maxPins { return toasts.fail(words("pinView.full")) }
        let next = pins.contains(address) ? pins.filter { $0 != address } : pins + [address]
        changeSettings(["client": ["pins": .array(next.map(JSON.string))]])
    }
}

/// Gives a view what it needs for `MemoCommands`.
@propertyWrapper struct Commands: DynamicProperty {
    @Environment(MemoSession.self) private var session
    @Environment(Navigator.self) private var navigator
    @Environment(Toasts.self) private var toasts
    @Environment(\.words) private var words
    @Environment(\.openWindow) private var openWindow
    @Environment(\.supportsMultipleWindows) private var hasWindows

    var wrappedValue: MemoCommands {
        MemoCommands(
            session: session, navigator: navigator, toasts: toasts, words: words, openWindow: hasWindows ? { openWindow(id: "memo", value: $0) } : nil)
    }
}

extension Words {
    func name(of page: MemoPage) -> String {
        if page.isNotesFolder { return self("notesFolder") }
        let title = page.title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !title.isEmpty { return title }
        if page.isDatabase { return self("database.nameless") }
        return self(page.kind == .page ? "nameless" : "namelessFolder")
    }

    /// What a list of tags is called: `#a #b`, and a line before those that must not be there.
    func title(of tags: TagsView) -> String {
        if tags.names.isEmpty, tags.excluded.isEmpty { return self("allTags") }
        return (tags.names.map { "#\($0)" } + tags.excluded.map { "-#\($0)" }).joined(separator: " ")
    }

    func title(of view: ListView, in pages: PageMap) -> String {
        switch view {
        case .files: self("files")
        case .tasks: self("tasks")
        case .calendar: self("calendar")
        case .pages(let view):
            switch view {
            case .all: self("allMemos")
            case .archive: self("archive")
            case .publications: self("publications")
            case .shared: self("shared")
            case .trash: self("trash")
            case .templates: self("templates")
            case .tags(let tags): title(of: tags)
            case .folder(let id): pages[id].map(name) ?? self("folders")
            }
        }
    }

    /// What a pinned address is called. `nil` for one whose page is gone.
    func title(ofAddress address: String, in pages: PageMap) -> String? {
        guard let route = MemoRoute(address: address) else { return nil }
        switch route {
        case .start: return self("home.title")
        case .library(let library):
            let parts = [self("library.title"), library.kind == .all ? "" : self("library.kind.\(library.kind.rawValue)"), library.words]
            return parts.filter { !$0.isEmpty }.joined(separator: " · ")
        case .list(.pages(.folder(let id))): return title(ofPage: id, in: pages)
        case .page(let place): return title(ofPage: place.pageId, in: pages)
        case .list(let view): return title(of: view, in: pages)
        default: return nil
        }
    }

    private func title(ofPage id: String, in pages: PageMap) -> String? {
        guard let page = pages[id], page.trashedAt == nil else { return nil }
        return name(of: page)
    }
}
