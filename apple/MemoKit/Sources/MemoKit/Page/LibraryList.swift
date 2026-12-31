import Foundation

public struct LibraryRow: Identifiable, Hashable, Sendable {
    public var page: MemoPage
    public var name: String
    /// The folder or the database that the page is in.
    public var place: MemoPage?
    public var placeName: String
    public var id: String { page.id }
}

extension Library {
    /// The first press on a column gives letters from the first one, and times from the newest.
    public var isAscending: Bool { (sort == .title || sort == .folder) != isReversed }

    /// The same table after a press on the head of a column.
    public func sorted(by sort: Sort) -> Library {
        var next = self
        next.isReversed = sort == self.sort && !isReversed
        next.sort = sort
        return next
    }

    fileprivate func fits(_ page: MemoPage) -> Bool {
        switch kind {
        case .all: page.isMemo || page.isPlace
        case .page: page.kind == .page
        case .folder: page.kind == .folder
        case .database: page.kind == .database
        }
    }

    fileprivate func isBefore(_ left: LibraryRow, _ right: LibraryRow) -> Bool {
        let result = switch sort {
        case .title: left.name.localizedStandardCompare(right.name)
        case .folder:
            left.placeName == right.placeName
                ? left.name.localizedStandardCompare(right.name) : left.placeName.localizedStandardCompare(right.placeName)
        case .createdAt: Self.compare(left.page.createdAt, right.page.createdAt)
        case .editedAt: Self.compare(left.page.updatedAt, right.page.updatedAt)
        }
        if result == .orderedSame { return left.id.precedes(right.id) }
        return result == (isAscending ? .orderedAscending : .orderedDescending)
    }

    private static func compare(_ left: String, _ right: String) -> ComparisonResult {
        left == right ? .orderedSame : left.precedes(right) ? .orderedAscending : .orderedDescending
    }
}

extension PageMap {
    /// Everything of the user and of those who share with them, without the rows of databases, which belong to their database.
    public func list(_ library: Library, name: (MemoPage) -> String) -> [LibraryRow] {
        let words = library.words.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return values.compactMap { page -> LibraryRow? in
            guard page.isListed, page.sourceId == nil, library.fits(page) else { return nil }
            let title = name(page)
            guard words.isEmpty || ([title] + page.tags).contains(where: { $0.lowercased().contains(words) }) else { return nil }
            let place = place(of: page)
            return LibraryRow(page: page, name: title, place: place, placeName: place.map(name) ?? "")
        }.sorted(by: library.isBefore)
    }

    /// The memos that the user has to look over again, because the time that they were checked for has passed.
    public func overdueChecks(of userId: String, on today: String) -> [MemoPage] {
        values.filter { $0.isListed && $0.isCheckOver(on: today) && ($0.ownerId ?? $0.verification?.by) == userId }.sorted(by: byPosition)
    }
}
