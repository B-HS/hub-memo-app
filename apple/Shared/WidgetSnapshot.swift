import Foundation

/// What the widgets show. The app writes it down whenever something changes, so that a widget never has to open the memos or ask the hub.
/// Of a locked memo it has the name and nothing of its text.
nonisolated struct WidgetSnapshot: Codable, Equatable, Sendable {
    nonisolated struct Memo: Codable, Equatable, Sendable, Identifiable {
        var id: String
        var title: String
        var preview: String
        var changedAt: Date
        var isLocked: Bool
        var isPinned: Bool
    }

    /// Something to do on a day, or that rings then.
    nonisolated struct Task: Codable, Equatable, Sendable, Identifiable {
        var id: String
        var title: String
        /// `2027-02-03`
        var day: String
        /// Missing for what has no time.
        var at: Date?
        /// The database that it is in.
        var place: String?
    }

    /// The words of the widgets, in the language that the user has chosen in the app.
    nonisolated struct Labels: Codable, Equatable, Sendable {
        var today = "오늘 할 일"
        var recent = "최근 메모"
        var noTasks = "오늘까지 할 일이 없습니다."
        var noMemos = "메모가 없습니다."
        var overdue = "지남"
        var quickNote = "빠른 메모"
        var signedOut = "앱을 열어 로그인하세요."
    }

    var language = "ko"
    var labels = Labels()
    var isSignedIn = false
    /// The user wants no titles where others can see them, which is the lock screen.
    var hidesTitles = false
    /// The one that was changed last comes first.
    var memos: [Memo] = []
    /// Those of today and of the next days, and those that are late.
    var tasks: [Task] = []

    static let memoCount = 20
    /// For how many days a widget goes on by itself when nobody opens the app.
    static let dayCount = 7

    /// What is still to do on a day: what is late, then what has a time.
    func tasks(on day: String) -> [Task] {
        tasks.filter { $0.day == day || $0.day < day && $0.at == nil }.sorted { one, other in
            if one.day != other.day { return one.day < other.day }
            return (one.at ?? .distantFuture, one.title) < (other.at ?? .distantFuture, other.title)
        }
    }

    // MARK: - Where it is

    private static var file: URL { AppGroup.folder.appending(path: "widgets.json") }

    static func read() -> WidgetSnapshot? { (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(WidgetSnapshot.self, from: $0) } }

    func write() throws {
        try FileManager.default.createDirectory(at: AppGroup.folder, withIntermediateDirectories: true)
        #if os(iOS)
            try JSONEncoder().encode(self).write(to: Self.file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        #else
            try JSONEncoder().encode(self).write(to: Self.file, options: .atomic)
        #endif
    }
}
