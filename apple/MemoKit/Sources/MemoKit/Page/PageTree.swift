import Foundation

public typealias PageMap = [String: MemoPage]

public struct FolderRow: Identifiable, Hashable, Sendable {
    public var folder: MemoPage
    public var depth: Int
    public var hasChildren: Bool
    public var isExpanded: Bool
    public var id: String { folder.id }
}

/// Places by the one above them, in the order of their neighbors.
public typealias PlaceGroups = [String?: [MemoPage]]

func byPosition(_ left: MemoPage, _ right: MemoPage) -> Bool {
    left.position == right.position ? left.id.precedes(right.id) : left.position.precedes(right.position)
}

extension PageMap {
    /// The page and what is above it, beginning with the page. A circle in broken data ends the way.
    public func wayUp(from pageId: String?) -> [MemoPage] {
        var way: [MemoPage] = []
        var known: Set<String> = []
        var next = pageId
        while let id = next, let page = self[id], known.insert(id).inserted {
            way.append(page)
            next = page.parentId
        }
        return way
    }

    public func isPage(_ page: MemoPage, within folderId: String) -> Bool {
        wayUp(from: page.parentId).contains { $0.id == folderId }
    }

    public func folder(of page: MemoPage) -> MemoPage? { wayUp(from: page.parentId).first(where: \.isFolder) }

    /// The folder or the database that a page is in.
    public func place(of page: MemoPage) -> MemoPage? { wayUp(from: page.parentId).first(where: \.isPlace) }

    public var notesFolder: MemoPage? { values.first(where: \.isNotesFolder) }

    /// Every place that is shown. One whose parent is not shown, such as a database in a memo, goes to the next place above it, so that none
    /// gets out of reach.
    func grouped(where isShown: (MemoPage) -> Bool) -> PlaceGroups {
        let places = values.filter { $0.isListed && isShown($0) }.sorted(by: byPosition)
        let ids = Set(places.map(\.id))
        return PlaceGroups(grouping: places) { place in wayUp(from: place.parentId).first { ids.contains($0.id) }?.id }
    }

    public var foldersByParent: PlaceGroups { grouped { $0.isFolder && $0.isOwn } }
    /// The same with the databases, which stand among the folders.
    public var placesByParent: PlaceGroups { grouped { $0.isPlace && $0.isOwn } }
    /// The folders and the databases of others that the user may see.
    public var receivedPlaces: PlaceGroups { grouped { $0.isPlace && !$0.isOwn } }

    /// The folders of the one who shares a page, as far as the user may see them.
    public func folders(ofSpace spaceId: String) -> PlaceGroups { grouped { $0.isFolder && $0.share?.spaceId == spaceId } }

    /// Counts the pages in every folder, those of the folders below it included, and the rows of every database.
    public var countsByFolder: [String: Int] {
        var counts: [String: Int] = [:]
        for page in values where page.kind == .page && page.isListed {
            if page.sourceId != nil {
                if let parentId = page.parentId { counts[parentId, default: 0] += 1 }
                continue
            }
            for folder in wayUp(from: page.parentId) where folder.isFolder { counts[folder.id, default: 0] += 1 }
        }
        return counts
    }

    /// Smart folders have no place in the tree.
    public var smartFolders: [MemoPage] { values.filter { $0.isSmartFolder && $0.isListed }.sorted(by: byPosition) }

    public func lastPosition(in parentId: String?) -> String {
        Position.after(values.lazy.filter { $0.parentId == parentId }.map(\.position).max { $0.precedes($1) })
    }

    public var lastFavoritePosition: String {
        Position.after(values.lazy.compactMap(\.favoritePosition).max { $0.precedes($1) })
    }

    /// The memos that stand beside one in its folder, itself included.
    public func siblings(of page: MemoPage) -> [MemoPage] {
        guard page.isMemo, page.isListed else { return [] }
        return values.filter { $0.isMemo && $0.isListed && $0.parentId == page.parentId }
    }

    // MARK: - What the user may do

    /// Whether the user may move the page, put it away or delete it. The page that somebody was invited to can only be left.
    public func canLeavePlace(_ page: MemoPage) -> Bool {
        if page.isOwn { return true }
        guard page.isEditable, let parentId = page.parentId, let parent = self[parentId] else { return false }
        return parent.takesPages
    }

    /// The folder that a page goes to, if that lets others see the page who do not see it now.
    public func newlyShared(_ page: MemoPage, in folderId: String?) -> MemoPage? {
        guard let folderId, let folder = self[folderId], folder.isOwn, let shared = wayUp(from: folderId).first(where: \.isShared) else { return nil }
        return wayUp(from: page.parentId).contains { $0.id == shared.id } ? nil : folder
    }

    /// Whether a page can go into a folder, or with `nil` to the top. It stays with its owner, and does not go into itself.
    public func canMove(_ page: MemoPage, into folderId: String?) -> Bool {
        guard canLeavePlace(page), !page.isNotesFolder else { return false }
        guard let folderId else { return page.isOwn && page.isPlace }
        guard let folder = self[folderId] else { return false }
        return folder.isFolder && folder.takesPages && folder.share?.spaceId == page.share?.spaceId && folder.id != page.id
            && !isPage(folder, within: page.id)
    }
}

/// Rows of the tree of folders as far as they are open.
public func listFolderRows(_ groups: PlaceGroups, isOpen: (String) -> Bool, parentId: String? = nil, depth: Int = 0) -> [FolderRow] {
    (groups[parentId] ?? []).flatMap { folder in
        let hasChildren = groups[folder.id] != nil
        let isExpanded = hasChildren && isOpen(folder.id)
        let row = FolderRow(folder: folder, depth: depth, hasChildren: hasChildren, isExpanded: isExpanded)
        return isExpanded ? [row] + listFolderRows(groups, isOpen: isOpen, parentId: folder.id, depth: depth + 1) : [row]
    }
}

/// Where a page is put with regard to another one.
public enum PageSpot: Sendable {
    case before, inside, after

    private static let edge = 0.25

    /// Which of the spots of a row the pointer is on. Only a folder has the one in the middle.
    public init?(ratio: Double, canGoBeside: Bool, canGoInside: Bool) {
        switch (canGoBeside, canGoInside) {
        case (false, false): return nil
        case (false, true): self = .inside
        case (true, false): self = ratio < 0.5 ? .before : .after
        case (true, true):
            if ratio < Self.edge { self = .before } else { self = ratio > 1 - Self.edge ? .after : .inside }
        }
    }
}

public struct PagePlacement: Sendable {
    public var page: MemoPage
    public var parentId: String?
    public var position: String
}

extension PageMap {
    /// Puts a folder or a database next to another one. `nil` where it cannot go.
    public func placement(of page: MemoPage, beside target: MemoPage, isAfter: Bool) -> PagePlacement? {
        guard page.id != target.id, page.isPlace, !page.isNotesFolder else { return nil }
        guard page.parentId == target.parentId ? canLeavePlace(page) : canMove(page, into: target.parentId) else { return nil }

        let neighbors = values
            .filter { $0.id == target.id || ($0.parentId == target.parentId && $0.id != page.id && $0.trashedAt == nil) }
            .sorted(by: byPosition)
        let index = (neighbors.firstIndex { $0.id == target.id } ?? 0) + (isAfter ? 1 : 0)
        let last = index > 0 ? neighbors[index - 1].position : nil
        let next = index < neighbors.count ? neighbors[index].position : nil
        return PagePlacement(page: page, parentId: target.parentId, position: Position.between(last, next == last ? nil : next))
    }

    /// Puts a place one step up or down among its neighbors.
    public func step(of page: MemoPage, isDown: Bool) -> PagePlacement? {
        let siblings = placesByParent.values.first { $0.contains { $0.id == page.id } } ?? []
        guard let index = siblings.firstIndex(where: { $0.id == page.id }) else { return nil }
        let other = index + (isDown ? 1 : -1)
        guard siblings.indices.contains(other), siblings[other].parentId == page.parentId else { return nil }
        return placement(of: page, beside: siblings[other], isAfter: isDown)
    }
}
