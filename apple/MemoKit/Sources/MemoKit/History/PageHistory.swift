import Foundation
import MemoCore
import Observation

/// What a version has changed in the one before it.
public struct VersionComparison: Sendable {
    /// The text with what was added and what was removed.
    public var body: Body
    /// Without the blocks in which nothing is different.
    public var changed: Body
    public var title: String
    /// The title from before, if it was another one.
    public var formerTitle: String?
    public var addedLines: Int
    public var removedLines: Int
    public var lineCount: Int { addedLines + removedLines }
}

/// Something that was read, or a word on why it is not there.
public enum Reading<Value: Sendable>: Sendable {
    case waiting, failed
    /// It has a kind of block that this app does not know.
    case outdated
    case ready(Value)
}

/// What was done with a memo, and its versions. The hub keeps them, so all of it needs a connection.
@MainActor @Observable public final class PageHistory {
    /// What the history needs of the store.
    struct Links {
        /// Makes versions of what was written just now.
        var leaveVersions: () async -> Void
        var sendEverything: () async throws -> Void
        var sync: () async -> Void
    }

    /// Every version is the whole text, so the search for authors ends somewhere.
    private static let maxAuthorVersions = 20

    public let pageId: String
    public private(set) var entries: [HistoryEntry] = []
    public private(set) var isRead = false
    public private(set) var isReading = false
    public private(set) var hasFailed = false
    public var hasMore: Bool { cursor != nil }
    /// By the version.
    public private(set) var comparisons: [String: Reading<VersionComparison>] = [:]
    public private(set) var authors: [String: Reading<AuthoredBody>] = [:]

    private var cursor: String?
    @ObservationIgnored private var texts: [String: Task<VersionText, any Error>] = [:]
    @ObservationIgnored private var comparedWith: [String: String?] = [:]
    @ObservationIgnored private let api: any HistoryAPI
    @ObservationIgnored private let links: Links

    init(pageId: String, api: any HistoryAPI, links: Links) {
        self.pageId = pageId
        self.api = api
        self.links = links
    }

    // MARK: - The list

    /// Reads the list anew, with what was written just now in it.
    public func refresh() async {
        guard !isReading else { return }
        isReading = true
        defer { isReading = false }
        await links.leaveVersions()
        await read(after: nil)
    }

    public func readMore() async {
        guard !isReading, let cursor else { return }
        isReading = true
        defer { isReading = false }
        await read(after: cursor)
    }

    private func read(after last: String?) async {
        do {
            let answer = try await api.readHistory(of: pageId, after: last)
            entries = last == nil ? answer.items : entries + answer.items
            (cursor, isRead, hasFailed) = (answer.nextCursor, true, false)
        } catch {
            hasFailed = true
        }
    }

    public func version(_ id: String) -> MemoVersion? { entries.versions.first { $0.id == id } }

    /// Whether the list has to go on for a version and the one before it to be there.
    public func lacks(_ id: String) -> Bool { !isRead || hasMore && entries.versionBefore(id) == nil }

    /// Reads on until a version and the one before it are there, so that the two can be compared.
    private func reach(_ id: String) async {
        if !isRead { await refresh() }
        while isRead, !hasFailed, lacks(id) { await readMore() }
    }

    // MARK: - Texts

    /// A version never changes, apart from its name.
    private func readText(of id: String) async throws -> VersionText {
        if let task = texts[id] { return try await task.value }
        let task = Task { [api, pageId] in try await api.readVersion(id, of: pageId) }
        texts[id] = task
        do { return try await task.value } catch {
            texts[id] = nil
            throw error
        }
    }

    /// Finds out what a version has changed. Nothing happens when that is known.
    public func compare(_ id: String) async {
        await reach(id)
        guard version(id) != nil, !lacks(id) else { return }
        let earlierId = entries.versionBefore(id)?.id
        if case .ready = comparisons[id], comparedWith[id] == .some(earlierId) { return }
        comparisons[id] = .waiting
        comparedWith[id] = .some(earlierId)
        do {
            let later = try await readText(of: id)
            var earlier: VersionText?
            if let earlierId { earlier = try await readText(of: earlierId) }
            guard max(later.schemaVersion, earlier?.schemaVersion ?? 0) <= MemoBody.schemaVersion else { return comparisons[id] = .outdated }
            let (former, now) = (earlier?.update, later.update)
            let found = try await Task.detached(priority: .userInitiated) { try compareBodies(earlier: former, later: now) }.value
            let formerTitle = earlier?.version.title
            comparisons[id] = .ready(
                VersionComparison(
                    body: found.body, changed: found.changed, title: later.version.title,
                    formerTitle: formerTitle == later.version.title ? nil : formerTitle, addedLines: Int(found.addedLines),
                    removedLines: Int(found.removedLines)))
        } catch {
            comparisons[id] = .failed
        }
    }

    /// Finds out who has written the lines of a version.
    public func findAuthors(of id: String) async {
        if case .ready = authors[id] { return }
        let versions = entries.versions
        guard let index = versions.firstIndex(where: { $0.id == id }) else { return }
        authors[id] = .waiting
        do {
            let newest = try await readText(of: id)
            guard newest.schemaVersion <= MemoBody.schemaVersion else { return authors[id] = .outdated }
            let search = try AuthorSearch(update: newest.update, name: newest.version.userName)
            for version in versions.dropFirst(index + 1).prefix(Self.maxAuthorVersions) where search.isOpen() {
                let text = try await readText(of: version.id)
                guard text.schemaVersion <= MemoBody.schemaVersion else { break }
                try await Task.detached(priority: .userInitiated) { try search.readEarlier(update: text.update, name: text.version.userName) }.value
            }
            authors[id] = .ready(try search.finish())
        } catch {
            authors[id] = .failed
        }
    }

    // MARK: - What the user does

    public func keep(as name: String) async throws {
        try await links.sendEverything()
        try await api.keepVersion(of: pageId, as: name)
        await refresh()
    }

    public func rename(_ id: String, to name: String) async throws {
        try await api.renameVersion(id, of: pageId, to: name.isEmpty ? nil : name)
        entries = entries.map { entry in
            guard case .version(var version) = entry, version.id == id else { return entry }
            version.name = name.isEmpty ? nil : name
            return .version(version)
        }
    }

    public func remove(_ id: String) async throws {
        try await api.removeVersion(id, of: pageId)
        entries.removeAll { $0.version?.id == id }
        (comparisons[id], authors[id]) = (nil, nil)
    }

    public func restore(_ id: String) async throws {
        try await links.sendEverything()
        try await api.restoreVersion(id, of: pageId)
        await links.sync()
        await refresh()
    }

    /// What was there until just now is the last version that the hub left before it restored another one.
    public func undoRestore() async throws {
        let answer = try await api.readHistory(of: pageId, after: nil)
        guard let former = answer.items.versions.first(where: { $0.reason == .restore }) else { throw HubError.invalidResponse }
        try await restore(former.id)
    }
}
