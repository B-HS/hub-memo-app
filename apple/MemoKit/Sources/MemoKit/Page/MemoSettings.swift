import Foundation

public enum WeekStart: String, CaseIterable, Sendable { case sunday, monday }
public enum ShortcutSet: String, CaseIterable, Sendable { case notes, notion }
public enum MathResults: String, CaseIterable, Sendable { case suggest, insert, off }
/// What the text of a new memo starts with. `title` is what the hub has before anybody chooses, and means the same as `body` here.
public enum FirstLine: String, CaseIterable, Sendable { case title, heading, subheading, body }
public enum StartPage: String, CaseIterable, Sendable { case all, home, library, calendar, last }

/// What the user has chosen for all memos. `client` belongs to the apps, which share it.
public struct MemoSettings: RawObject {
    public var raw: JSON
    public init(raw: JSON = [:]) { self.raw = raw }

    private var client: JSON { raw["client"] }

    public var weekStartsOn: WeekStart { raw["weekStartsOn"].string.flatMap(WeekStart.init) ?? .sunday }
    public var defaultSort: SortField { raw["defaultSort"].string.flatMap(SortField.init) ?? .editedAt }
    public var firstLine: FirstLine { raw["firstLine"].string.flatMap(FirstLine.init) ?? .title }
    /// Where days begin and end.
    public var timeZone: String { raw["timeZone"].string ?? "Asia/Seoul" }
    /// Whether a quick note goes below the last one.
    public var continuesQuickNote: Bool { raw["continuesQuickNote"].bool ?? false }
    /// Whether a checked item goes to the end of its list.
    public var sortsCheckedItems: Bool { raw["sortsCheckedItems"].bool ?? false }
    /// Whether a word after `#` becomes a tag when a space follows.
    public var detectsTags: Bool { raw["detectsTags"].bool ?? true }
    /// Whether what is shown outside the app leaves out what a memo is called.
    public var hidesTitles: Bool { raw["hidesTitles"].bool ?? false }
    /// Whether nobody can call the user with an `@`.
    public var mutesMentions: Bool { raw["mutesMentions"].bool ?? false }
    /// Whether the events of the calendar show up here. Missing until the user has chosen.
    public var showsCalendar: Bool? { raw["showsCalendar"].bool }
    /// The names of those that the user has chosen.
    public var chosen: [String] { raw["chosen"].strings ?? [] }

    /// Whether the answer of a sum is shown behind it, written down at once, or neither. Somebody who had turned the answers off before there
    /// were three choices still has them off.
    public var mathResults: MathResults {
        if client["showsResults"].bool == false, !chosen.contains("mathResults") { return .off }
        return raw["mathResults"].string.flatMap(MathResults.init) ?? .suggest
    }

    public var groupsLists: Bool? { client["groupsLists"].bool }
    /// Whether the lists that are no folder show cards.
    public var showsGallery: Bool { client["showsGallery"].bool ?? false }
    /// Whether the headings of a memo stay beside its text.
    public var showsContents: Bool { client["showsContents"].bool ?? false }
    public var shortcuts: ShortcutSet { client["shortcuts"].string.flatMap(ShortcutSet.init) ?? .notes }
    /// Whether the menus copy the id of a page, for whoever writes programs with the API.
    public var copiesIds: Bool { client["copiesIds"].bool ?? false }
    /// What the app shows when it opens.
    public var startPage: StartPage { client["startPage"].string.flatMap(StartPage.init) ?? .all }
    /// The addresses of the views that the sidebar has.
    public var pins: [String] { client["pins"].strings ?? [] }

    /// The same settings with some of them changed. What is under `client` is merged, as the hub does it.
    public func merging(_ changes: [String: JSON]) -> MemoSettings {
        var changes = changes
        if let own = changes["client"]?.object { changes["client"] = client.merging(own) }
        var next = raw
        for (name, value) in changes { next[name] = value }
        return MemoSettings(raw: next)
    }

    /// Whether a list shows cards. A folder keeps it for itself, and the settings have it for every other list.
    public func isGallery(_ folder: MemoPage?) -> Bool { folder.map { $0.style?.isGallery ?? false } ?? showsGallery }
}
