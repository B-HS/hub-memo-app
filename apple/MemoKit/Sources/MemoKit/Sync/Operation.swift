import Foundation

public struct NewPage: Codable, Hashable, Sendable {
    public var id: String
    public var kind: PageKind
    /// Without a place the hub puts a page into the default folder, for a device that has not read the folders yet.
    public var place: Place?
    public var title: String
    public var filter: MemoFilter?
    public var isTemplate: Bool?
    public var sourceId: String?
    public var values: [String: JSON]?

    public struct Place: Codable, Hashable, Sendable {
        public var parentId: String?
        public var position: String

        public init(parentId: String?, position: String) {
            self.parentId = parentId
            self.position = position
        }
    }

    public init(
        id: String = UUID().uuidString.lowercased(), kind: PageKind = .page, place: Place? = nil, title: String = "", filter: MemoFilter? = nil,
        isTemplate: Bool? = nil, sourceId: String? = nil, values: [String: JSON]? = nil
    ) {
        self.id = id
        self.kind = kind
        self.place = place
        self.title = title
        self.filter = filter
        self.isTemplate = isTemplate
        self.sourceId = sourceId
        self.values = values
    }

    public var json: JSON {
        var page: [String: JSON] = ["id": .string(id), "kind": .string(kind.rawValue), "title": .string(title)]
        if let place {
            page["parentId"] = .optional(place.parentId)
            page["position"] = .string(place.position)
        }
        if let filter { page["filter"] = filter.json }
        if let isTemplate { page["isTemplate"] = .bool(isTemplate) }
        if let sourceId { page["sourceId"] = .string(sourceId) }
        if let values { page["values"] = .object(values) }
        return .object(page)
    }
}

/// A change of the tree, as the hub takes it. Text is not among them.
public enum MemoOperation: Codable, Hashable, Sendable {
    case createPage(NewPage)
    /// `null` empties a field, and what is missing stays.
    case updatePage(id: String, changes: [String: JSON])
    case movePage(id: String, parentId: String?, position: String)
    case favoritePage(id: String, position: String?)
    case trashPage(id: String)
    case restorePage(id: String)
    /// Takes everything below the page along.
    case archivePage(id: String)
    case unarchivePage(id: String)
    /// Changes what a row has in some properties, and leaves the others alone.
    case setValues(id: String, values: [String: JSON])
    /// Lets relations of a row lead to more or fewer rows. The others stay, whoever has added them.
    case changeRelations(id: String, values: [String: RelationChange])
    case updateView(id: String, changes: [String: JSON])
    /// What the user has chosen only for themselves. `null` goes back to what the view says.
    case setPreference(viewId: String, JSON)

    public var pageId: String? {
        switch self {
        case .createPage(let page): page.id
        case .updatePage(let id, _), .movePage(let id, _, _), .favoritePage(let id, _), .trashPage(let id), .restorePage(let id),
            .archivePage(let id), .unarchivePage(let id), .setValues(let id, _), .changeRelations(let id, _):
            id
        case .updateView, .setPreference: nil
        }
    }

    public var json: JSON {
        func page(_ type: String, _ id: String, _ more: [String: JSON] = [:]) -> JSON {
            .object(["type": .string(type), "pageId": .string(id)].merging(more) { $1 })
        }
        return switch self {
        case .createPage(let page): ["type": "page.create", "page": page.json]
        case .updatePage(let id, let changes): page("page.update", id, ["changes": .object(changes)])
        case .movePage(let id, let parentId, let position):
            page("page.move", id, ["parentId": .optional(parentId), "position": .string(position)])
        case .favoritePage(let id, let position): page("page.favorite", id, ["position": .optional(position)])
        case .trashPage(let id): page("page.trash", id)
        case .restorePage(let id): page("page.restore", id)
        case .archivePage(let id): page("page.archive", id)
        case .unarchivePage(let id): page("page.unarchive", id)
        case .setValues(let id, let values): page("value.set", id, ["values": .object(values)])
        case .changeRelations(let id, let values): page("relation.change", id, ["values": .object(values.mapValues(\.json))])
        case .updateView(let id, let changes): ["type": "view.update", "viewId": .string(id), "changes": .object(changes)]
        case .setPreference(let id, let preference):
            .object(["type": "preference.set", "viewId": .string(id), "preference": preference])
        }
    }
}

/// A change that the hub may not have yet. `id` lets it happen once however often it is sent.
public struct QueuedOperation: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var order: Int
    public var changedAt: String
    public var operation: MemoOperation

    public init(id: String = UUID().uuidString.lowercased(), order: Int, changedAt: String, operation: MemoOperation) {
        self.id = id
        self.order = order
        self.changedAt = changedAt
        self.operation = operation
    }

    var json: JSON { .object((operation.json.object ?? [:]).merging(["id": .string(id)]) { $1 }) }
}

extension PageMap {
    /// Shows what the pages look like once the hub has carried out a waiting change of a user. It follows the rules of the hub, whose answer
    /// replaces the guess.
    public mutating func apply(_ queued: QueuedOperation, sources: SourceMap = [:], userId: String? = nil) {
        let changedAt = queued.changedAt
        if case .createPage(let new) = queued.operation { return create(new, at: changedAt, sources: sources, userId: userId) }
        guard let id = queued.operation.pageId, let page = self[id] else { return }

        switch queued.operation {
        case .updatePage(_, let changes): update(page, changes, at: changedAt, userId: userId)
        case .setValues(_, let values):
            for (name, value) in values { self[id]?.values[name] = value.isNull ? nil : value }
            touch(id, at: changedAt, userId: userId)
        case .changeRelations(_, let values): changeRelations(of: id, values, in: sources)
        case .movePage(_, let parentId, let position):
            // A row that goes somewhere else is a memo like the others from then on.
            if page.parentId != parentId {
                self[id]?.sourceId = nil
                self[id]?.itemNumber = nil
            }
            self[id]?.parentId = parentId
            self[id]?.position = position
        case .favoritePage(_, let position): self[id]?.favoritePosition = position
        case .trashPage: trash(page, at: changedAt)
        case .restorePage: restore(page)
        case .archivePage where page.archivedAt == nil && page.trashedAt == nil: setArchived(page, at: changedAt)
        case .unarchivePage where page.archivedAt != nil && page.trashedAt == nil: setArchived(page, at: nil)
        default: break
        }
    }

    private mutating func touch(_ id: String, at changedAt: String, userId: String?) {
        self[id]?.updatedAt = changedAt
        self[id]?.updatedBy = userId
    }

    private func isGone(_ id: String?) -> Bool { id.flatMap { self[$0] }?.trashedAt != nil }

    private mutating func create(_ new: NewPage, at changedAt: String, sources: SourceMap, userId: String?) {
        guard self[new.id] == nil else { return }
        var page = MemoPage(
            id: new.id, kind: new.kind, parentId: new.place?.parentId, position: new.place?.position ?? Position.first, title: new.title,
            createdAt: changedAt)
        page.filter = new.filter
        page.sourceId = new.sourceId
        page.isTemplate = new.isTemplate ?? false
        page.createdBy = userId
        page.updatedBy = userId
        page.share = new.place?.parentId.flatMap { self[$0] }?.share
        if isGone(page.parentId) {
            page.parentId = notesFolder?.id
            page.share = nil
            page.position = lastPosition(in: page.parentId)
        }
        let values = (new.values ?? [:]).filter { !$0.value.isNull }
        page.values = values.filter { $0.value["relation"].array == nil }
        self[page.id] = page
        changeRelations(
            of: page.id, values.compactMapValues { $0["relation"].strings.map { RelationChange(add: $0) } }, in: sources)
    }

    private mutating func update(_ page: MemoPage, _ changes: [String: JSON], at changedAt: String, userId: String?) {
        var next = page
        for (name, value) in changes {
            switch name {
            case "title": next.title = value.string ?? ""
            case "icon": next.iconSource = value
            case "cover": next.coverSource = value
            case "origin": next.originSource = value
            case "isPinned": next.isPinned = value.bool ?? false
            case "isReadOnly": next.isReadOnly = value.bool ?? false
            case "isTemplate": next.isTemplate = value.bool ?? false
            case "style": next.style = value.isNull ? nil : PageStyle(raw: value)
            case "filter": next.filter = value.read()
            case "ownerId": next.ownerId = value.string
            case "verification":
                next.verification = value.isNull ? nil : PageVerification(until: value["until"].string, by: userId, at: changedAt)
            default: break
            }
        }
        self[page.id] = next
        if next.title != page.title { touch(page.id, at: changedAt, userId: userId) }
    }

    private mutating func trash(_ page: MemoPage, at changedAt: String) {
        guard page.trashedAt == nil else { return }
        for other in values where other.trashedAt == nil && (other.id == page.id || isPage(other, within: page.id)) {
            self[other.id]?.trashedAt = changedAt
            self[other.id]?.trashRootId = page.id
        }
    }

    private mutating func restore(_ page: MemoPage) {
        guard page.trashedAt != nil else { return }
        let isPlaceLeft = page.parentId.map { self[$0] != nil && !isGone($0) } ?? true
        let restored = values.filter { $0.trashRootId == page.trashRootId && ($0.id == page.id || isPage($0, within: page.id)) }
        for other in restored {
            self[other.id]?.trashedAt = nil
            self[other.id]?.expiresAt = nil
            self[other.id]?.trashRootId = nil
        }
        let notesId = notesFolder?.id
        if !isPlaceLeft { self[page.id]?.parentId = notesId }
    }

    /// Changes the page and what is below it, as long as it is in the archive for the same reason.
    private mutating func setArchived(_ page: MemoPage, at changedAt: String?) {
        let children = PlaceGroups(grouping: values, by: \.parentId)
        var open = [page.id]
        while let id = open.popLast() {
            self[id]?.archivedAt = changedAt
            for child in children[id] ?? [] where child.trashedAt == nil && child.archivedAt == page.archivedAt { open.append(child.id) }
        }
    }
}

extension ViewMap {
    mutating func apply(_ queued: QueuedOperation) {
        switch queued.operation {
        case .updateView(let id, let changes):
            if let raw = self[id]?.raw { self[id]?.raw = raw.merging(changes) }
        case .setPreference(let id, let preference): self[id]?.raw["preference"] = preference
        default: break
        }
    }
}
