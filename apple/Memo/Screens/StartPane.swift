import MemoKit
import SwiftUI

/// Where a day begins: what was open last, what is on today and what is still to do.
struct StartPane: View {
    private static let shownRows = 8
    private nonisolated static let wideWidth = 900.0

    @State private var isRecentWhole = false
    @State private var isWide = false
    @Commands private var commands
    @Texts private var texts
    @CalendarTools private var calendar
    @Environment(MemoSession.self) private var session
    @Environment(MemoStore.self) private var store
    @Environment(Navigator.self) private var navigator
    @Environment(\.shellWidth) private var width
    @Environment(\.words) private var words

    var body: some View {
        MemoPane(title: words("home.title")) {
            if width == .phone { BarIconButton(words("backToFolders"), .chevronLeft, line: .trailing) { navigator.goUp(to: .home) } }
        } trail: {
        } end: {
        } status: {
            PaneStatus(text: nil)
        } actions: {
            BarButton(words("createMemo"), icon: .squarePen, look: .strong, line: .none, minWidth: width == .phone ? 112 : 80) { commands.openNewMemo() }
        } content: {
            ThinScroll {
                let layout = isWide ? AnyLayout(HStackLayout(alignment: .top, spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
                layout {
                    VStack(spacing: 0) {
                        recent
                        favorites
                    }
                    .overlay(alignment: .trailing) { if isWide { Hairline(isVertical: true) } }
                    VStack(spacing: 0) {
                        today
                        tasks
                        toCheck
                        templates
                    }
                }
            }
            .onGeometryChange(for: Bool.self) { $0.size.width >= Self.wideWidth } action: { isWide = $0 }
        }
    }

    @ViewBuilder private var recent: some View {
        let pages = session.recentPages.compactMap { store.pages[$0] }.filter(\.isListed)
        let shown = isRecentWhole ? pages : Array(pages.prefix(Self.shownRows))
        SectionBar(words("home.recent"), count: shown.isEmpty ? nil : shown.count) {
            if pages.count > Self.shownRows {
                BarButton(isRecentWhole ? words("home.recentLess") : words("home.recentMore", ["count": .count(pages.count - Self.shownRows)])) {
                    isRecentWhole.toggle()
                }
            }
        }
        if shown.isEmpty { empty("home.recentEmpty") }
        ForEach(shown) { page in row(page) { MemoTime(moment: page.updatedAt) } }
    }

    @ViewBuilder private var favorites: some View {
        let pages = store.pages.favorites
        SectionBar(words("favorites"), count: pages.isEmpty ? nil : pages.count)
        if pages.isEmpty { empty("home.favoritesEmpty") }
        ForEach(pages) { page in row(page) { Icon(.starFilled, size: 14).foregroundStyle(.mutedInk) } }
    }

    /// What is on the calendar today, by the clocks of this device.
    @ViewBuilder private var today: some View {
        let day = Day.today
        let range = DayRange(from: day, to: day)
        let items = calendar.room.items(in: range, schedules: session.inbox.schedules ?? []).byTime
        SectionBar(words("home.today"), count: items.isEmpty ? nil : items.count).readsCalendar(range)
        if items.isEmpty { empty("home.todayEmpty") }
        ForEach(items) { item in AgendaRow(item: item, day: day) { navigator.open(calendar.route(to: item, day: day)) } }
    }

    @ViewBuilder private var tasks: some View {
        let today = Day.today
        let tasks = store.pages.tasks(in: store.sources, userId: store.userId).grouped(today: today).flatMap(\.tasks)
        SectionBar(words("home.tasks"), count: tasks.isEmpty ? nil : tasks.count)
        if tasks.isEmpty { empty("home.tasksEmpty") }
        ForEach(tasks.prefix(Self.shownRows)) { task in
            ListLine(
                words.name(of: task.page), description: texts.name(of: task.source), background: .card,
                action: { navigator.open(.page(PagePlace(pageId: task.id, view: .tasks))) }
            ) {
                PageIconView(icon: task.page.icon, fallback: .fileText, size: 16).foregroundStyle(.mutedInk)
            } trailing: {
                if let day = task.day {
                    Text(verbatim: words.shortDay(day)).text(.xxs).monospacedDigit().foregroundStyle(day < today ? Tone.destructive : .mutedInk).fixedSize()
                }
            }
        }
    }

    @ViewBuilder private var toCheck: some View {
        let pages = store.pages.overdueChecks(of: session.account.id, on: Day.today)
        if !pages.isEmpty {
            SectionBar(words("home.toCheck"), count: pages.count)
            ForEach(pages) { page in row(page) { MemoTime(moment: page.updatedAt) } }
        }
    }

    @ViewBuilder private var templates: some View {
        let pages = store.pages.list(.templates)
        if !pages.isEmpty {
            SectionBar(words("template.choose"), count: pages.count)
            ForEach(pages) { template in
                ListLine(words.name(of: template), background: .card, action: { Task { await commands.createMemo(from: template) } }) {
                    PageIconView(icon: template.icon, fallback: .layoutTemplate, size: 16).foregroundStyle(.mutedInk)
                }
            }
        }
    }

    private func empty(_ key: String) -> some View { NothingLine(words(key)) }

    private func row(_ page: MemoPage, @ViewBuilder trailing: @escaping () -> some View) -> some View {
        ListLine(
            words.name(of: page), description: store.pages.place(of: page).map(words.name(of:)), background: .card, action: { navigator.open(page.route()) }
        ) {
            PageIconView(icon: page.icon, fallback: page.fallbackIcon, size: 16).foregroundStyle(.mutedInk)
        } trailing: {
            trailing()
        }
    }
}
