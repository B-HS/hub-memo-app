import Foundation

public enum SettingsSection: String, CaseIterable, Hashable, Sendable {
    case general, writing, calendar, notifications, lock, offline, ai, connect, transfer, webhooks, developer
}

/// One time that an event happens.
public struct EventPlace: Hashable, Sendable {
    public var uid: String
    public var date: String

    public init(uid: String, date: String) {
        self.uid = uid
        self.date = date
    }
}

/// What stands in the column of the list.
public enum ListView: Hashable, Sendable {
    case pages(PagesView)
    /// Every file of the memos, or those of one kind.
    case files(kind: String?)
    /// What is still to do in the databases whose rows are tasks.
    case tasks
    /// The events of the calendar and the dates of the memos. Without a day it is today.
    case calendar(day: String?, event: EventPlace?)

    public static let all = ListView.pages(.all)
}

/// Everything that the user has, as a table. `words` is what its names have to have.
public struct Library: Hashable, Sendable {
    public enum Kind: String, CaseIterable, Sendable { case all, page, folder, database }
    public enum Sort: String, CaseIterable, Sendable { case editedAt, createdAt, title, folder }

    public var kind: Kind = .all
    public var sort: Sort = .editedAt
    public var isReversed = false
    public var words = ""

    public init(kind: Kind = .all, sort: Sort = .editedAt, isReversed: Bool = false, words: String = "") {
        self.kind = kind
        self.sort = sort
        self.isReversed = isReversed
        self.words = words
    }
}

/// What a memo shows besides itself: the list of what was done with it, or how it was at one time.
public enum HistoryPlace: Hashable, Sendable {
    case list, now
    case version(String)
}

public struct PagePlace: Hashable, Sendable {
    public var pageId: String
    /// The list that it was opened from.
    public var view: ListView?
    public var history: HistoryPlace?
    /// Which view of a database is shown.
    public var viewId: String?
    /// Which row of a database is open beside it.
    public var rowId: String?
    public var fileId: String?
    public var threadId: String?
    public var blockId: String?

    public init(
        pageId: String, view: ListView? = nil, history: HistoryPlace? = nil, viewId: String? = nil, rowId: String? = nil, fileId: String? = nil,
        threadId: String? = nil, blockId: String? = nil
    ) {
        self.pageId = pageId
        self.view = view
        self.history = history
        self.viewId = viewId
        self.rowId = rowId
        self.fileId = fileId
        self.threadId = threadId
        self.blockId = blockId
    }
}

/// A screen of the app. The addresses are those of the web, so that a link works in both.
public enum MemoRoute: Hashable, Sendable, Codable {
    /// The list of folders on a phone, and all memos elsewhere.
    case home
    /// The screen that begins a day.
    case start
    case library(Library)
    case settings(SettingsSection?, webhookId: String?)
    case asks(id: String?)
    case list(ListView)
    case page(PagePlace)
    case inbox
    case quickNote
    case invite(token: String?)
}

extension MemoRoute {
    public static let site = URL(string: "https://memo.gumyo.net")!
    /// The scheme of the app itself, for what other apps and widgets open.
    public static let scheme = "gumyomemo"

    private static func readId(_ text: String?) -> String? {
        guard let text, (1...64).contains(text.utf8.count),
            text.utf8.allSatisfy({ (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 95 || $0 == 45 })
        else { return nil }
        return text
    }

    /// Reads an address of the web app, with or without its site.
    public init?(address: String) {
        guard let parts = URLComponents(string: address), parts.host == nil || parts.host == Self.site.host || parts.scheme == Self.scheme else {
            return nil
        }
        let path = parts.path.split(separator: "/").map(String.init)
        guard path.first == "app" else { return nil }
        let query = Query(parts.queryItems ?? [])
        self.init(path: Array(path.dropFirst()), query: query, fragment: parts.fragment)
    }

    private init?(path: [String], query: Query, fragment: String?) {
        guard let segment = path.first else { self = .home; return }
        let id = path.count > 1 ? path[1] : nil
        guard path.count <= 2 || (segment == "settings" && path.count == 3) else { return nil }

        switch (segment, id) {
        case ("quick", nil): self = .quickNote
        case ("invite", nil): self = .invite(token: fragment)
        case ("inbox", nil): self = .inbox
        case ("home", nil): self = .start
        case ("library", nil):
            self = .library(
                Library(
                    kind: query["kind"].flatMap(Library.Kind.init) ?? .all, sort: query["sort"].flatMap(Library.Sort.init) ?? .editedAt,
                    isReversed: query["reversed"] != nil, words: String((query["q"] ?? "").prefix(200))
                ))
        case ("settings", nil): self = .settings(nil, webhookId: nil)
        case ("settings", let name?):
            guard let section = SettingsSection(rawValue: name) else { return nil }
            let webhookId = path.count == 3 ? Self.readId(path[2]) : nil
            guard path.count == 2 || (section == .webhooks && webhookId != nil) else { return nil }
            self = .settings(section, webhookId: webhookId)
        case ("ask", let id):
            guard id == nil || Self.readId(id) != nil else { return nil }
            self = .asks(id: id)
        case ("tags", nil): self = .list(.pages(.tags(query.tags)))
        case ("tasks", nil): self = .list(.tasks)
        case ("calendar", nil): self = .list(query.calendar)
        case ("files", nil): self = .list(.files(kind: Self.readId(query["kind"])))
        case ("f", let id?):
            guard let id = Self.readId(id) else { return nil }
            self = .list(.pages(.folder(id)))
        case ("p", let id?):
            guard let id = Self.readId(id) else { return nil }
            self = .page(
                PagePlace(
                    pageId: id, view: query.place, history: query.history, viewId: Self.readId(query["view"]), rowId: Self.readId(query["row"]),
                    fileId: Self.readId(query["file"]), threadId: Self.readId(query["thread"]), blockId: Self.readId(fragment)
                ))
        case (let name, nil):
            guard let view = Self.plainView(name) else { return nil }
            self = .list(.pages(view))
        default: return nil
        }
    }

    private static func plainView(_ name: String) -> PagesView? {
        switch name {
        case "all": .all
        case "archive": .archive
        case "publications": .publications
        case "shared": .shared
        case "trash": .trash
        case "templates": .templates
        default: nil
        }
    }

    private struct Query {
        let items: [URLQueryItem]
        init(_ items: [URLQueryItem]) { self.items = items }

        subscript(name: String) -> String? { items.first { $0.name == name }.map { $0.value ?? "" } }
        private func all(_ name: String) -> [String] { items.filter { $0.name == name }.compactMap(\.value) }

        var tags: TagsView { TagsView(names: all("tag"), excluded: all("not"), isAny: self["any"] != nil) }

        var calendar: ListView {
            let date = self["on"].flatMap { Day.isDay($0) ? $0 : nil }
            let event = self["event"].flatMap { uid in uid.isEmpty || uid.utf16.count > 255 ? nil : date.map { EventPlace(uid: uid, date: $0) } }
            return .calendar(day: self["day"].flatMap { Day.isDay($0) ? $0 : nil } ?? date, event: event)
        }

        /// The list that a memo was opened from.
        var place: ListView? {
            guard let name = MemoRoute.readId(self["in"]), name != "inbox" else { return nil }
            switch name {
            case "files": return .files(kind: MemoRoute.readId(self["kind"]))
            case "tasks": return .tasks
            case "tags": return .pages(.tags(tags))
            case "calendar":
                guard case .calendar(let day, _) = calendar else { return nil }
                return .calendar(day: day, event: nil)
            default: return .pages(MemoRoute.plainView(name) ?? .folder(name))
            }
        }

        var history: HistoryPlace? {
            guard let value = self["history"] else { return nil }
            if value == "now" { return .now }
            return MemoRoute.readId(value).map(HistoryPlace.version) ?? .list
        }
    }

    /// The path of the web app.
    public var address: String {
        var parts = URLComponents()
        let (path, items, fragment) = describe()
        parts.path = path.isEmpty ? "/app" : "/app/\(path)"
        parts.queryItems = items.isEmpty ? nil : items
        parts.fragment = fragment
        return parts.string ?? "/app"
    }

    public var url: URL { URL(string: address, relativeTo: Self.site)?.absoluteURL ?? Self.site }

    private func describe() -> (path: String, items: [URLQueryItem], fragment: String?) {
        switch self {
        case .home: ("", [], nil)
        case .start: ("home", [], nil)
        case .inbox: ("inbox", [], nil)
        case .quickNote: ("quick", [], nil)
        case .invite(let token): ("invite", [], token)
        case .asks(let id): (id.map { "ask/\($0)" } ?? "ask", [], nil)
        case .settings(let section, let webhookId):
            (["settings", section?.rawValue, webhookId].compactMap(\.self).joined(separator: "/"), [], nil)
        case .library(let library):
            (
                "library",
                [
                    library.kind == .all ? nil : URLQueryItem(name: "kind", value: library.kind.rawValue),
                    library.sort == .editedAt ? nil : URLQueryItem(name: "sort", value: library.sort.rawValue),
                    library.isReversed ? URLQueryItem(name: "reversed", value: "1") : nil,
                    library.words.isEmpty ? nil : URLQueryItem(name: "q", value: library.words),
                ].compactMap(\.self), nil
            )
        case .list(let view): (view.name.isId ? "f/\(view.name.text)" : view.name.text, view.items, nil)
        case .page(let place): describe(place)
        }
    }

    private func describe(_ place: PagePlace) -> (String, [URLQueryItem], String?) {
        var items: [URLQueryItem] = []
        if let view = place.view {
            items.append(URLQueryItem(name: "in", value: view.name.text))
            if case .calendar(let day, _) = view { items += ListView.calendar(day: day, event: nil).items } else { items += view.items }
        }
        switch place.history {
        case .list?: items.append(URLQueryItem(name: "history", value: ""))
        case .now?: items.append(URLQueryItem(name: "history", value: "now"))
        case .version(let id)?: items.append(URLQueryItem(name: "history", value: id))
        case nil: break
        }
        for (name, value) in [("view", place.viewId), ("row", place.rowId), ("file", place.fileId), ("thread", place.threadId)] {
            if let value { items.append(URLQueryItem(name: name, value: value)) }
        }
        return ("p/\(place.pageId)", items, place.blockId)
    }

    public static func page(_ id: String, in view: ListView? = nil) -> MemoRoute { .page(PagePlace(pageId: id, view: view)) }
}

extension ListView {
    fileprivate var name: (text: String, isId: Bool) {
        switch self {
        case .files: ("files", false)
        case .tasks: ("tasks", false)
        case .calendar: ("calendar", false)
        case .pages(let view):
            switch view {
            case .all: ("all", false)
            case .archive: ("archive", false)
            case .publications: ("publications", false)
            case .shared: ("shared", false)
            case .trash: ("trash", false)
            case .templates: ("templates", false)
            case .tags: ("tags", false)
            case .folder(let id): (id, true)
            }
        }
    }

    fileprivate var items: [URLQueryItem] {
        switch self {
        case .files(let kind?): [URLQueryItem(name: "kind", value: kind)]
        case .calendar(let day, let event):
            [
                day.map { URLQueryItem(name: "day", value: $0) }, event.map { URLQueryItem(name: "event", value: $0.uid) },
                event.map { URLQueryItem(name: "on", value: $0.date) },
            ].compactMap(\.self)
        case .pages(.tags(let tags)):
            tags.names.map { URLQueryItem(name: "tag", value: $0) } + tags.excluded.map { URLQueryItem(name: "not", value: $0) }
                + (tags.isAny ? [URLQueryItem(name: "any", value: "1")] : [])
        default: []
        }
    }
}

extension MemoPage {
    /// Where a page opens. Folders open as a list, and a row without a list beside it, because its place is in its database.
    public func route(in view: ListView = .all) -> MemoRoute {
        if isDatabase { return .page(PagePlace(pageId: id)) }
        if kind != .page { return .list(.pages(.folder(id))) }
        let isAside = view == .pages(.trash) || view == .pages(.archive)
        return .page(PagePlace(pageId: id, view: sourceId == nil || isAside ? view : nil))
    }
}

extension PageMap {
    /// The list beside the memo that an address opens. An address that names no list gets the one that the memo is in.
    public func view(for route: MemoRoute) -> ListView {
        if case .list(let view) = route { return view }
        guard case .page(let place) = route else { return .all }
        if let view = place.view { return view }
        guard let page = self[place.pageId] else { return .all }
        if page.trashedAt != nil { return .pages(.trash) }
        if page.archivedAt != nil { return .pages(.archive) }
        guard let folder = folder(of: page) else { return page.isOwn ? .all : .pages(.shared) }
        return .pages(.folder(folder.id))
    }
}

extension MemoRoute {
    /// A route is kept as its address, for windows that come back after a restart.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        self = MemoRoute(address: try container.decode(String.self)) ?? .home
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(address)
    }
}
