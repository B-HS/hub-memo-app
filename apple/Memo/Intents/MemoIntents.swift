import AppIntents
@preconcurrency import CoreSpotlight
import MemoKit
import UniformTypeIdentifiers

/// A memo as Shortcuts, Siri and Spotlight know it. Of a locked one they know the name and nothing of its text.
nonisolated struct MemoEntity: IndexedEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "메모"
    static let defaultQuery = MemoQuery()

    let id: String
    @Property(title: "제목") var title: String
    @Property(title: "글의 앞부분") var preview: String

    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(title)", subtitle: "\(preview)") }

    var attributeSet: CSSearchableItemAttributeSet {
        let set = CSSearchableItemAttributeSet(contentType: .text)
        set.displayName = title
        set.contentDescription = preview
        return set
    }

    init(id: String, title: String, preview: String) {
        self.id = id
        self.title = title
        self.preview = preview
    }
}

extension MemoEntity {
    @MainActor init(_ page: MemoPage, _ words: Words) {
        self.init(id: page.id, title: words.name(of: page), preview: page.isLocked ? words("lock.preview") : page.snippet ?? "")
    }
}

nonisolated struct MemoQuery: EntityStringQuery {
    private static let count = 30

    @MainActor private static func list(_ choose: @MainActor (MemoStore, Words) -> [MemoPage]) async throws -> [MemoEntity] {
        let (session, words) = try await IntentHelp.open()
        return choose(session.store, words).map { MemoEntity($0, words) }
    }

    func entities(for identifiers: [String]) async throws -> [MemoEntity] {
        try await Self.list { store, _ in identifiers.compactMap { store.pages[$0] }.filter { $0.isMemo && $0.trashedAt == nil } }
    }

    func entities(matching string: String) async throws -> [MemoEntity] {
        try await Self.list { store, words in
            Array(store.pages.search(string, [], in: MemoCalendar(weekStartsOn: store.settings.weekStartsOn), name: words.name(of:)).filter(\.isMemo).prefix(Self.count))
        }
    }

    func suggestedEntities() async throws -> [MemoEntity] {
        try await Self.list { store, _ in Array(store.pages.list(.all).filter(\.isMemo).prefix(Self.count)) }
    }
}

/// What the intents need of the app, which the system may have started only for them.
enum IntentHelp {
    nonisolated enum Failure: Error, CustomLocalizedStringResourceConvertible {
        case signedOut, offline

        var localizedStringResource: LocalizedStringResource {
            switch self {
            case .signedOut: "메모 앱을 열어 로그인하세요."
            case .offline: "인터넷에 연결되어 있지 않습니다."
            }
        }
    }

    static func open() async throws -> (MemoSession, Words) {
        guard let model = AppModel.current else { throw Failure.signedOut }
        await model.launch()
        guard case .signedIn(let session) = model.phase else { throw Failure.signedOut }
        // What this device has is there after a moment.
        for _ in 0..<50 where session.store.status == .loading { try await Task.sleep(for: .milliseconds(100)) }
        return (session, Words(model.language))
    }
}

/// Writes something into the folder for quick notes, without opening the app.
nonisolated struct WriteNoteIntent: AppIntent {
    static let title: LocalizedStringResource = "메모 쓰기"
    static let description = IntentDescription("빠른 메모 폴더에 적습니다.")
    static var parameterSummary: some ParameterSummary { Summary("\(\.$text) 메모하기") { \.$url } }

    @Parameter(title: "글", inputOptions: String.IntentInputOptions(multiline: true), requestValueDialog: "무엇을 적을까요?") var text: String
    @Parameter(title: "링크") var url: URL?

    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<MemoEntity> & ProvidesDialog {
        let (session, words) = try await IntentHelp.open()
        let page: MemoPage
        do { page = try await session.hub.write(QuickNote(text: text, url: url?.absoluteString)) } catch let error as HubError where error.isNetwork {
            throw IntentHelp.Failure.offline
        }
        await session.store.sync()
        return .result(value: MemoEntity(page, words), dialog: "\(words("quickNoteWritten"))")
    }
}

nonisolated struct OpenMemoIntent: OpenIntent {
    static let title: LocalizedStringResource = "메모 열기"

    @Parameter(title: "메모") var target: MemoEntity

    @MainActor func perform() async throws -> some IntentResult {
        AppLink.open(.page(PagePlace(pageId: target.id)))
        return .result()
    }
}

nonisolated struct FindMemosIntent: AppIntent {
    static let title: LocalizedStringResource = "메모 찾기"
    static let description = IntentDescription("제목과 글에서 찾습니다.")

    @Parameter(title: "찾을 말") var words: String

    func perform() async throws -> some IntentResult & ReturnsValue<[MemoEntity]> { .result(value: try await MemoQuery().entities(matching: words)) }
}

nonisolated struct TodayIntent: AppIntent {
    static let title: LocalizedStringResource = "오늘 할 일 보기"
    static let description = IntentDescription("오늘까지 할 일을 알려 줍니다.")

    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<[String]> & ProvidesDialog {
        let (session, words) = try await IntentHelp.open()
        let names = WidgetSnapshot(session.store, session.inbox.schedules ?? [], words).tasks(on: Day.today).map(\.title)
        let said = names.isEmpty ? words("home.tasksEmpty") : names.joined(separator: ", ")
        return .result(value: names, dialog: "\(said)")
    }
}

/// What is there in Shortcuts and for Siri without setting anything up.
nonisolated struct MemoShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: OpenQuickNoteIntent(), phrases: ["\(.applicationName) 빠른 메모", "\(.applicationName)에서 새로 쓰기"], shortTitle: "빠른 메모", systemImageName: "square.and.pencil")
        AppShortcut(intent: WriteNoteIntent(), phrases: ["\(.applicationName)에 적기", "\(.applicationName)에 메모하기"], shortTitle: "메모 쓰기", systemImageName: "text.append")
        AppShortcut(intent: TodayIntent(), phrases: ["\(.applicationName)에서 오늘 할 일"], shortTitle: "오늘 할 일", systemImageName: "checklist")
    }
}

/// Lets Spotlight find the memos on this device. It never has the text of a locked one.
enum SpotlightIndex {
    private static let count = 500

    /// Tells what has changed since the last time.
    static func update(_ store: MemoStore, _ words: Words, _ defaults: UserDefaults) async {
        guard CSSearchableIndex.isIndexingAvailable() else { return }
        let last = defaults.string(forKey: DeviceKey.indexedUntil) ?? ""
        let changed = store.pages.values.filter { $0.isMemo && $0.updatedAt > last }.sorted { $0.updatedAt < $1.updatedAt }.prefix(count)
        guard let newest = changed.last?.updatedAt else { return }
        do {
            try await CSSearchableIndex.default().indexAppEntities(changed.filter(\.isListed).map { MemoEntity($0, words) })
            try await CSSearchableIndex.default().deleteAppEntities(identifiedBy: changed.filter { !$0.isListed }.map(\.id), ofType: MemoEntity.self)
            defaults.set(newest, forKey: DeviceKey.indexedUntil)
        } catch { Log.error("Spotlight에 메모를 알리지 못했다", error) }
    }

    static func clear(_ defaults: UserDefaults) {
        defaults.removeObject(forKey: DeviceKey.indexedUntil)
        Task { try? await CSSearchableIndex.default().deleteAppEntities(ofType: MemoEntity.self) }
    }
}
