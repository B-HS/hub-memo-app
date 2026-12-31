import Foundation

/// A list of memos.
public enum PagesView: Hashable, Sendable {
    case all, archive, publications
    /// What the user has let others into, and what others have let the user into.
    case shared
    case trash
    /// Memos that others are made of.
    case templates
    case folder(String)
    case tags(TagsView)
}

/// `names` are the tags that a memo must have, or one of them with `isAny`. Without any name every memo with a tag is in the list.
public struct TagsView: Hashable, Sendable, Codable {
    public var names: [String]
    public var excluded: [String]
    public var isAny: Bool

    public init(names: [String] = [], excluded: [String] = [], isAny: Bool = false) {
        self.names = names
        self.excluded = excluded
        self.isAny = isAny
    }

    func contains(_ page: MemoPage) -> Bool {
        if excluded.contains(where: page.hasTag) { return false }
        if names.isEmpty { return !page.tags.isEmpty }
        return isAny ? names.contains(where: page.hasTag) : names.allSatisfy(page.hasTag)
    }

    /// The same choice of tags as the conditions of a smart folder.
    public var filter: MemoFilter {
        var conditions: [MemoCondition] = []
        if !names.isEmpty { conditions.append(.tag(isAny ? .any : .all, names)) }
        if !excluded.isEmpty { conditions.append(.tag(.none, excluded)) }
        return MemoFilter(conditions)
    }
}

/// `month` and `year` carry what the heading names: `2026-11` and `2025`. `others` are all that are not pinned, where nothing is grouped.
public enum SectionKey: Hashable, Sendable {
    case pinned, others, today, yesterday, week, month
    case monthOf(String)
    case year(String)
}

public struct PageSection: Identifiable, Hashable, Sendable {
    public var key: SectionKey
    public var pages: [MemoPage]
    public var id: SectionKey { key }

    public init(key: SectionKey, pages: [MemoPage]) {
        self.key = key
        self.pages = pages
    }
}

public struct ListOrder: Hashable, Sendable {
    public var sort: MemoSort
    public var isGrouped: Bool

    /// How a list is shown: as its folder says, and otherwise as the settings do. The app groups lists by date until the user turns it off.
    public init(folder: MemoPage?, settings: MemoSettings) {
        sort = folder?.style?.sort ?? MemoSort(settings.defaultSort)
        isGrouped = folder?.style?.groupsByDate ?? settings.groupsLists ?? true
    }

    public init(sort: MemoSort, isGrouped: Bool) {
        self.sort = sort
        self.isGrouped = isGrouped
    }
}

private func newest(_ time: @escaping (MemoPage) -> String) -> (MemoPage, MemoPage) -> Bool {
    { left, right in
        let (one, other) = (time(left), time(right))
        return one == other ? right.id.precedes(left.id) : other.precedes(one)
    }
}

extension MemoPage {
    func hasExpired(at now: String) -> Bool { expiresAt.map { !now.precedes($0) } ?? false }
    /// What was deleted itself. The trash of somebody else is not for the user, although the page was.
    var isTrashRoot: Bool { id == trashRootId && isOwn }
}

extension PageMap {
    /// What the trash still holds although nobody sees it there. It takes up space until the trash is emptied.
    public var expiredCount: Int {
        let now = Moment.now
        return values.count { $0.isTrashRoot && $0.hasExpired(at: now) }
    }

    /// The pages of a list. In the trash those are what was deleted itself, without what went there together with it and without what has
    /// expired.
    public func list(_ view: PagesView) -> [MemoPage] {
        switch view {
        case .trash:
            let now = Moment.now
            return values.filter { $0.isTrashRoot && !$0.hasExpired(at: now) }.sorted(by: newest { $0.trashedAt ?? "" })
        case .archive: return values.filter(isArchiveRoot).sorted(by: newest { $0.archivedAt ?? "" })
        case .templates: return values.filter { $0.isMemoTemplate && $0.isOwn }.sorted(by: newest(\.updatedAt))
        case .publications: return values.filter { $0.isPublished && $0.isOwn && $0.trashedAt == nil }.sorted(by: newest(\.updatedAt))
        case .shared: return values.filter { $0.isSharedRoot && $0.isListed }.sorted(by: newest(\.updatedAt))
        case .all: return values.filter { $0.isMemo && $0.isListed }.sorted(by: newest(\.updatedAt))
        case .folder(let id): return values.filter { $0.isMemo && $0.isListed && isPage($0, within: id) }.sorted(by: newest(\.updatedAt))
        case .tags(let tags): return values.filter { $0.kind == .page && $0.isListed && tags.contains($0) }.sorted(by: newest(\.updatedAt))
        }
    }

    /// What was put into the archive itself, without what went there together with it.
    private func isArchiveRoot(_ page: MemoPage) -> Bool {
        guard page.archivedAt != nil, page.trashedAt == nil else { return false }
        guard let parentId = page.parentId else { return true }
        return self[parentId]?.archivedAt != page.archivedAt
    }

    /// The memos of the user that fit the conditions of a smart folder. `isCertain` is false when the hub has to be asked, because a
    /// condition is about what this device does not know.
    public func list(_ filter: MemoFilter, in calendar: MemoCalendar) -> (pages: [MemoPage], isCertain: Bool) {
        var (pages, isCertain) = ([MemoPage](), true)
        for page in values where page.kind == .page && page.isListed && page.isOwn {
            switch filter.fits(page, in: calendar) {
            case true?: pages.append(page)
            case false?: break
            case nil: isCertain = false
            }
        }
        return (pages, isCertain)
    }

    public var favorites: [MemoPage] {
        values.filter { $0.favoritePosition != nil && $0.isListed }.sorted {
            let (one, other) = ($0.favoritePosition ?? "", $1.favoritePosition ?? "")
            return one == other ? $0.id.precedes($1.id) : one.precedes(other)
        }
    }

    /// The memos that the user wants on this device, those in the chosen folders and databases included.
    public func chosen(_ ids: Set<String>) -> [MemoPage] {
        ids.isEmpty ? [] : values.filter { $0.kind == .page && $0.isListed && wayUp(from: $0.id).contains { ids.contains($0.id) } }
    }

    /// The memos that this device keeps with their text: those that the user wants there, the favorites, the pinned ones and those edited
    /// last.
    public func keptIds(recentCount: Int, chosenIds: Set<String>) -> [String] {
        let memos = values.filter { $0.kind == .page && $0.isListed }.sorted(by: newest(\.updatedAt))
        let favorites = favorites.filter { $0.kind == .page }
        var known: Set<String> = []
        return (chosen(chosenIds) + favorites + memos.filter(\.isPinned) + Array(memos.prefix(recentCount))).map(\.id).filter { known.insert($0).inserted }
    }
}

extension [MemoPage] {
    public func sorted(by sort: MemoSort, name: (MemoPage) -> String) -> [MemoPage] {
        func order(_ left: MemoPage, _ right: MemoPage) -> ComparisonResult {
            let result = sort.field == .title
                ? name(left).localizedStandardCompare(name(right))
                : compare(left.time(for: sort.field), right.time(for: sort.field))
            return result == .orderedSame ? compare(left.id, right.id) : result
        }
        func compare(_ left: String, _ right: String) -> ComparisonResult {
            left == right ? .orderedSame : left.precedes(right) ? .orderedAscending : .orderedDescending
        }
        let wanted: ComparisonResult = sort.direction == .asc ? .orderedAscending : .orderedDescending
        return sorted { order($0, $1) == wanted }
    }

    /// Puts sorted pages under headings, pinned ones first. Titles have no dates to group by.
    public func grouped(today: String, order: ListOrder) -> [PageSection] {
        let hasDates = order.isGrouped && order.sort.field != .title
        var sections: [PageSection] = []
        var places: [SectionKey: Int] = [:]
        for page in self {
            let key = page.isPinned ? .pinned : hasDates ? SectionKey(moment: page.time(for: order.sort.field), today: today) : .others
            if let place = places[key] {
                sections[place].pages.append(page)
            } else {
                places[key] = sections.count
                sections.append(PageSection(key: key, pages: [page]))
            }
        }
        return sections.filter { $0.key == .pinned } + sections.filter { $0.key != .pinned }
    }
}

extension SectionKey {
    init(moment: String, today: String) {
        let day = Moment.day(moment)
        switch Day.between(day, today) {
        case ...0: self = .today
        case 1: self = .yesterday
        case ...7: self = .week
        case ...30: self = .month
        default: self = day.prefix(4) == today.prefix(4) ? .monthOf(String(day.prefix(7))) : .year(String(day.prefix(4)))
        }
    }
}

extension TagsView {
    /// A press on a tag takes it in, the next one leaves its memos out, and the one after that lets go of it.
    public func pressing(_ name: String) -> TagsView {
        var next = self
        func isOther(_ tag: String) -> Bool { !TagName.isSame(tag, name) }
        if !names.allSatisfy(isOther) {
            next.names = names.filter(isOther)
            next.excluded.append(name)
        } else if !excluded.allSatisfy(isOther) {
            next.excluded = excluded.filter(isOther)
        } else {
            next.names.append(name)
        }
        return next
    }
}
