import Foundation

/// How a memo is published. The hub takes all of it together, so what the app does not know goes back as it was.
public struct Publication: RawObject {
    public enum Theme: String, CaseIterable, Sendable { case auto, light, dark }

    /// What the hub takes when somebody publishes.
    private static let settings = [
        "slug", "audience", "expiresAt", "includesChildren", "isIndexed", "allowsDuplicate", "showsPath", "theme", "title", "description", "imageFileId",
    ]

    public var raw: JSON
    public init(raw: JSON) { self.raw = raw }

    /// What a memo is published with as long as the user has not chosen anything.
    public init() {
        raw = [
            "slug": "", "audience": "anyone", "expiresAt": .null, "includesChildren": true, "isIndexed": false, "allowsDuplicate": false, "showsPath": true,
            "theme": "auto", "title": .null, "description": .null, "imageFileId": .null,
        ]
    }

    public var pageId: String { raw["pageId"].string ?? "" }
    public var createdAt: String { raw["createdAt"].string ?? "" }
    public var slug: String { get { raw["slug"].string ?? "" } set { raw["slug"] = .string(newValue) } }
    /// Whether nobody needs an account to see it.
    public var isForEverybody: Bool { get { raw["audience"].string == "anyone" } set { raw["audience"] = newValue ? "anyone" : "signed_in" } }
    /// From then on nobody finds it any more.
    public var expiresAt: String? { get { raw["expiresAt"].string } set { raw["expiresAt"] = .optional(newValue) } }
    public var includesChildren: Bool { get { raw["includesChildren"].bool ?? false } set { raw["includesChildren"] = .bool(newValue) } }
    public var isIndexed: Bool { get { raw["isIndexed"].bool ?? false } set { raw["isIndexed"] = .bool(newValue) } }
    public var allowsDuplicate: Bool { get { raw["allowsDuplicate"].bool ?? false } set { raw["allowsDuplicate"] = .bool(newValue) } }
    public var showsPath: Bool { get { raw["showsPath"].bool ?? false } set { raw["showsPath"] = .bool(newValue) } }
    public var theme: Theme { get { raw["theme"].string.flatMap(Theme.init) ?? .auto } set { raw["theme"] = .string(newValue.rawValue) } }
    /// What an address shows in a message. Without them it is what the memo has itself.
    public var title: String? { get { raw["title"].string } set { raw["title"] = .optional(newValue) } }
    public var description: String? { get { raw["description"].string } set { raw["description"] = .optional(newValue) } }
    public var imageFileId: String? { get { raw["imageFileId"].string } set { raw["imageFileId"] = .optional(newValue) } }

    /// The last day on which it can be seen, in the time zone of the device.
    public var lastDay: String? {
        get { expiresAt.flatMap(Moment.read).map { Day.of($0.addingTimeInterval(-0.001)) } }
        set { expiresAt = newValue.flatMap { Day.start(Day.adding(1, to: $0)) }.map(Moment.write) }
    }

    public func hasEnded(at now: Date = .now) -> Bool { expiresAt.flatMap(Moment.read).map { $0 <= now } ?? false }

    /// The page that visitors see. The published memo itself needs no id.
    public func address(of pageId: String? = nil) -> URL { MemoRoute.site.appending(path: "p/\(slug)" + (pageId.map { "/\($0)" } ?? "")) }

    /// What somebody puts into the HTML of their own site to show a published memo there.
    public func embedCode(title: String) -> String {
        let name = [("&", "&amp;"), ("\"", "&quot;"), ("<", "&lt;"), (">", "&gt;")].reduce(title) { $0.replacingOccurrences(of: $1.0, with: $1.1) }
        return "<iframe src=\"\(MemoRoute.site.appending(path: "embed/\(slug)").absoluteString)\" title=\"\(name)\" width=\"100%\" height=\"600\" loading=\"lazy\" style=\"border: 0\"></iframe>"
    }

    /// Only the settings. Without a slug the hub makes one.
    var request: JSON { .object(Dictionary(uniqueKeysWithValues: Self.settings.filter { $0 != "slug" || !slug.isEmpty }.map { ($0, raw[$0]) })) }

    // MARK: - Addresses

    public static let maxSlug = 80

    /// Whether the hub takes an address of this form. It alone knows which ones are taken.
    public static func isSlug(_ text: String) -> Bool { (3...maxSlug).contains(text.count) && text.wholeMatch(of: /[a-z0-9]+(?:-[a-z0-9]+)*/) != nil }

    /// Turns what was typed into the form of an address.
    public static func slug(from text: String) -> String { String(text.lowercased().replacing(/[\s_]+/, with: "-").prefix(maxSlug)) }
}

/// How often a published page was opened.
public struct Visits: Decodable, Hashable, Sendable {
    public struct VisitDay: Decodable, Hashable, Sendable {
        public var date: String
        public var count: Int
    }

    /// How far back the owner looks.
    public static let dayCount = 30

    public var total: Int
    var days: [VisitDay]

    /// Every day up to today. The hub leaves out those on which nobody came.
    public func days(upTo today: String) -> [VisitDay] {
        let counts = Dictionary(days.map { ($0.date, $0.count) }) { $1 }
        return (0..<Self.dayCount).map { index in
            let date = Day.adding(index + 1 - Self.dayCount, to: today)
            return VisitDay(date: date, count: counts[date] ?? 0)
        }
    }
}

extension HubClient {
    /// Everything that the user has published.
    public func readPublications() async throws -> [Publication] {
        let found: [JSON] = try await send(.get, "/api/memo/publications")
        return found.map(Publication.init)
    }

    /// Publishes a memo or changes how.
    public func publish(_ pageId: String, _ publication: Publication) async throws -> Publication {
        Publication(raw: try await send(.put, Self.pagePath(pageId, "publication"), body: publication.request))
    }

    public func stopPublishing(_ pageId: String) async throws { try await perform(.delete, Self.pagePath(pageId, "publication")) }
    public func readVisits(of pageId: String) async throws -> Visits { try await send(.get, Self.pagePath(pageId, "views"), query: ["days": String(Visits.dayCount)]) }
}

extension PageMap {
    /// The publication that shows a memo: its own, or that of the nearest one above it that includes what is below.
    public func publication(of page: MemoPage, in publications: [Publication]) -> Publication? {
        let way = wayUp(from: page.id).map { place in publications.first { $0.pageId == place.id } }
        if let own = way.first, let own { return own }
        return way.compactMap { $0 }.first(where: \.includesChildren)
    }

    /// Whether others may see a page: it is of somebody else, or it or something above it is shared.
    public func isShared(_ page: MemoPage) -> Bool { !page.isOwn || wayUp(from: page.id).contains(where: \.isShared) }
}
