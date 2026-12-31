import MemoKit
import SwiftUI
import WidgetKit

extension WidgetSnapshot {
    /// What the widgets show of the memos as they are now.
    init(_ store: MemoStore, _ schedules: [Schedule], _ words: Words) {
        self.init()
        language = words.language.rawValue
        isSignedIn = true
        hidesTitles = store.settings.hidesTitles
        labels = Labels(
            today: words("app.widget.today"), recent: words("app.widget.recent"), noTasks: words("home.tasksEmpty"), noMemos: words("app.widget.noMemos"),
            overdue: words("taskPeriod.overdue"), quickNote: words("quickNote"), signedOut: words("app.widget.signedOut"))
        memos = store.pages.values.filter { $0.isMemo && $0.isListed }.sorted { ($0.updatedAt, $0.id) > ($1.updatedAt, $1.id) }.prefix(Self.memoCount).map { page in
            Memo(
                id: page.id, title: words.name(of: page),
                preview: page.isLocked ? words("lock.preview") : page.snippet.flatMap { $0.isEmpty ? nil : String($0.prefix(200)) } ?? words("bodyEmpty"),
                changedAt: Moment.read(page.updatedAt) ?? .distantPast, isLocked: page.isLocked, isPinned: page.isPinned)
        }

        let last = Day.adding(Self.dayCount, to: Day.today)
        let rows = store.pages.tasks(in: store.sources, userId: store.userId).compactMap { task -> Task? in
            guard let day = task.day, day <= last else { return nil }
            return Task(id: task.id, title: words.name(of: task.page), day: day, place: store.pages[task.source.databaseId].map(words.name(of:)))
        }
        let known = Set(rows.map(\.id))
        let rings = schedules.compactMap { schedule -> Task? in
            guard schedule.kind == .reminder, let nextAt = schedule.nextAt, let page = store.pages[schedule.pageId], !known.contains(page.id) else { return nil }
            let day = Moment.day(nextAt)
            return day <= last ? Task(id: "\(page.id) \(schedule.id)", title: words.name(of: page), day: day, at: Moment.read(nextAt)) : nil
        }
        tasks = rows + rings
    }
}

/// Lets the widgets know what is new, some moments after the last change.
struct WidgetFeed: ViewModifier {
    /// What the widgets depend on.
    private struct News: Equatable {
        var pages: Int
        var seq: Int
        var schedules: [MemoKit.Schedule]?
        var hidesTitles: Bool
        var language: Language
        var day: String
    }

    @Environment(MemoSession.self) private var session
    @Environment(MemoStore.self) private var store
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.words) private var words

    private var news: News {
        News(
            pages: store.pages.count, seq: store.lastSeq, schedules: session.inbox.schedules, hidesTitles: store.settings.hidesTitles, language: words.language,
            day: Day.today)
    }

    func body(content: Content) -> some View {
        content
            .task(id: news) {
                try? await Task.sleep(for: .seconds(3))
                guard !Task.isCancelled else { return }
                tell()
                if !Sample.isAsked { await SpotlightIndex.update(store, words, session.defaults) }
            }
            // Something may have been written that the hub does not have yet.
            .onChange(of: scenePhase) { if scenePhase != .active { tell() } }
    }

    private func tell() {
        guard !Sample.isAsked, store.status == .ready else { return }
        let next = WidgetSnapshot(store, session.inbox.schedules ?? [], words)
        guard next != WidgetSnapshot.read() else { return }
        do {
            try next.write()
            WidgetCenter.shared.reloadAllTimelines()
        } catch { Log.error("위젯에 보일 것을 적지 못했다", error) }
    }

    /// Nothing of a user who has left shows any longer.
    static func clear() {
        try? WidgetSnapshot().write()
        WidgetCenter.shared.reloadAllTimelines()
    }
}
