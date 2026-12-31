import MemoKit
import SwiftUI

/// What the user was told of and what is still to ring. It fills a column of a height that is given.
struct InboxBox: View {
    /// What is still to ring is no shelf of the hub.
    private enum Tab: String, CaseIterable { case inbox, unread, coming, archived }

    /// Called when something in the box opens another screen.
    let onClose: () -> Void
    @State private var tab = Tab.inbox
    @Environment(MemoSession.self) private var session
    @Environment(MemoStore.self) private var store
    @Environment(Navigator.self) private var navigator
    @Environment(Toasts.self) private var toasts
    @Environment(\.words) private var words

    private var inbox: Inbox { session.inbox }
    private var shelf: NoticeShelf? { NoticeShelf(rawValue: tab.rawValue) }
    private var selectedId: String? { if case .page(let place) = navigator.route { place.pageId } else { nil } }

    var body: some View {
        VStack(spacing: 0) {
            Segments(
                label: words("inboxTabs"), options: Tab.allCases.map { ($0, .text(words("inboxTab.\($0.rawValue)"))) }, value: tab, isFlush: true, fillsWidth: true
            ) { tab = $0 }
            .frame(height: 35)
            Hairline()
            content.id(tab).frame(maxWidth: .infinity, maxHeight: .infinity)
            Hairline()
            HStack(spacing: 0) {
                PaneStatus(text: words("inboxUnreadCount", ["count": .count(inbox.unreadCount)])).padding(.leading, 14)
                Spacer(minLength: 0)
                BarButton(words("notificationReadAll"), icon: .checkCheck) { run { try await inbox.setRead() } }.disabled(inbox.unreadCount == 0)
                BarIconButton(words("notificationSettings"), .settings2, width: 48) { open(.settings(.notifications, webhookId: nil)) }
            }
            .frame(height: BarHeight.bar - 1)
        }
        .background(.card)
        .task(id: tab) { await readAgain() }
    }

    private func readAgain() async { if let shelf { await inbox.read(shelf) } else { await inbox.readSchedules() } }

    private func open(_ route: MemoRoute) {
        onClose()
        navigator.open(route)
    }

    private func run(_ task: @escaping () async throws -> Void) {
        Task { do { try await task() } catch { toasts.fail(words("notificationFailed")) } }
    }

    // MARK: - The list

    @ViewBuilder private var content: some View {
        if let shelf {
            let found = inbox[shelf]
            if let notices = found.notices {
                if notices.isEmpty { empty } else {
                    ThinScroll {
                        LazyVStack(spacing: 0) {
                            ForEach(notices, content: line)
                            if found.cursor != nil { ListEnd(hasFailed: found.hasFailed) { await inbox.read(shelf, isMore: true) }.id(found.cursor) }
                        }
                    }
                }
            } else {
                missing(found.hasFailed)
            }
        } else if let schedules = inbox.schedules {
            if schedules.isEmpty { empty } else { ThinScroll { LazyVStack(spacing: 0) { ForEach(schedules, content: line) } } }
        } else {
            missing(inbox.hasMissedSchedules)
        }
    }

    private var empty: some View {
        VStack(spacing: 0) {
            EmptyBox(words("inboxEmpty.\(tab.rawValue)"), description: words("inboxEmptyDescription"), icon: .inbox)
            Spacer(minLength: 0)
        }
    }

    @ViewBuilder private func missing(_ hasFailed: Bool) -> some View {
        if hasFailed {
            VStack(spacing: 0) {
                EmptyBox(words("inboxFailed"), icon: .cloudOff) {
                    BoxButton(words("retry"), icon: .rotateCw, look: .outline) { Task { await readAgain() } }
                }
                Spacer(minLength: 0)
            }
        } else {
            RowSkeleton(count: 6)
        }
    }

    // MARK: - What was told

    private func line(_ notice: Notice) -> some View {
        let isUnread = notice.readAt == nil
        let title = words.title(of: notice)
        return InboxLine(
            icon: icon(of: notice.kind), title: title, detail: words.detail(of: notice), isStrong: isUnread, isUnread: isUnread,
            isCurrent: notice.pageId != nil && notice.pageId == selectedId, moment: notice.createdAt, menuLabel: words("notificationMenu", ["name": .text(title)]),
            actions: actions(of: notice),
            action: route(of: notice).map { route in
                {
                    if isUnread { run { try await inbox.setRead([notice.id]) } }
                    open(route)
                }
            })
    }

    private func icon(of kind: Notice.Kind) -> IconName {
        switch kind {
        case .reminder: .alarmClock
        case .mention: .atSign
        case .comment, .reply: .messageSquare
        case .reaction: .smilePlus
        case .suggestion: .pencilLine
        case .invite, .accessRequest: .userPlus
        case .assigned: .userRoundCheck
        case .automation: .zap
        case .other: .bell
        }
    }

    /// An invite waits in the list of what is shared.
    private func route(of notice: Notice) -> MemoRoute? {
        if notice.kind == .invite { return .list(.pages(.shared)) }
        guard let id = notice.pageId, store.pages[id] != nil else { return nil }
        return .page(PagePlace(pageId: id, threadId: notice.threadId))
    }

    private func actions(of notice: Notice) -> [MenuAction] {
        let isArchived = tab == .archived
        var actions: [MenuAction] = []
        if notice.waitsForAnswer, let page = notice.pageId.flatMap({ store.pages[$0] }) {
            actions.append(
                MenuAction("request", words("share.requestShow")) {
                    onClose()
                    navigator.dialog = .share(page, .people)
                })
        }
        if notice.kind == .reminder, let id = notice.scheduleId, !isArchived { actions += self.actions(ofSchedule: id) }
        if !isArchived {
            let isRead = notice.readAt != nil
            actions.append(MenuAction("read", words(isRead ? "notificationUnread" : "notificationRead")) { run { try await inbox.setRead([notice.id], !isRead) } })
        }
        actions.append(
            MenuAction("archive", words(isArchived ? "notificationBack" : "notificationArchive")) { run { try await inbox.setArchived([notice.id], !isArchived) } })
        return actions
    }

    private func actions(ofSchedule id: String) -> [MenuAction] {
        [MenuAction("complete", words("reminderComplete")) { run { try await inbox.complete(id) } }]
            + Snooze.allCases.map { choice in
                MenuAction(choice.rawValue, words("snooze.\(choice.rawValue)")) { run { try await inbox.snooze(id, until: choice.end(from: Date())) } }
            }
    }

    // MARK: - What is still to ring

    private func line(_ schedule: Schedule) -> some View {
        let name = store.pages[schedule.pageId].map(words.name(of:)) ?? words("memoUnknownTitle")
        let isTemplate = schedule.kind == .template
        let kind = words(isTemplate ? "scheduleTemplate" : "reminder")
        let rule = schedule.repeat.flatMap { $0.isNull ? nil : $0 }.map { MemoReminder.findRepeat($0).map { words("repeat.\($0)") } ?? words("repeatOther") }
        return InboxLine(
            icon: isTemplate ? .copyPlus : .alarmClock, title: name, detail: rule.map { "\(kind), \($0)" } ?? kind, isStrong: true,
            isCurrent: schedule.pageId == selectedId, moment: schedule.nextAt, isWholeMoment: true, menuLabel: words("notificationMenu", ["name": .text(name)]),
            actions: isTemplate ? [] : actions(ofSchedule: schedule.id),
            action: { open(.page(PagePlace(pageId: schedule.pageId))) })
    }
}

private struct InboxLine: View {
    let icon: IconName
    let title: String
    let detail: String
    let isStrong: Bool
    var isUnread = false
    let isCurrent: Bool
    let moment: String?
    var isWholeMoment = false
    let menuLabel: String
    let actions: [MenuAction]
    let action: (() -> Void)?
    @Environment(\.words) private var words

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                if let action {
                    Button(action: action) { Hovering { isHovered in line.background(isHovered ? .muted.faded(0.4) : Tone.clear).contentShape(.rect) } }.buttonStyle(.plain)
                        .accessibilityAddTraits(isCurrent ? .isSelected : [])
                } else {
                    line
                }
                if actions.isEmpty {
                    Color.clear.frame(width: 14)
                } else {
                    BoxMenu { MenuRows(actions: actions) } label: { isOpen in BarIconFace(.ellipsis, line: .none, isOpen: isOpen) }.accessibilityLabel(menuLabel)
                }
            }
            .frame(minHeight: BarHeight.row - 1)
            Hairline()
        }
        .fixedSize(horizontal: false, vertical: true)
        .background(isCurrent ? .ink.faded(0.08) : Tone.clear)
    }

    private var line: some View {
        HStack(spacing: 12) {
            Icon(icon, size: 16).foregroundStyle(.mutedInk)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(verbatim: title).text(.xs, isStrong ? .medium : .regular).foregroundStyle(isStrong ? Tone.ink : .mutedInk).lineLimit(1)
                    if isUnread { Rectangle().fill(.ink).frame(width: 6, height: 6).accessibilityLabel(words("notificationIsUnread")) }
                }
                Text(verbatim: detail).text(.xxs).foregroundStyle(.mutedInk).lineLimit(1)
            }
            Spacer(minLength: 0)
            if let moment { MemoTime(moment: moment, isWhole: isWholeMoment) }
        }
        .padding(.leading, 14)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// The bell and what the user was told of. A mark on the bell says that something was not seen yet.
struct InboxButton: View {
    @Environment(MemoSession.self) private var session
    @Environment(Navigator.self) private var navigator
    @Environment(\.shellWidth) private var width
    @Environment(\.words) private var words

    private var name: String {
        let count = session.inbox.unreadCount
        return count == 0 ? words("header.inbox") : words("header.inboxUnread", ["count": .count(count)])
    }

    var body: some View {
        @Bindable var navigator = navigator
        let hasNews = session.inbox.unreadCount > 0
        if width == .phone {
            BarIconButton(name, .bell, hasMark: hasNews, width: 48) { navigator.isInboxOpen = true }
                .dialog(isPresented: $navigator.isInboxOpen, isDrawer: true) {
                    VStack(spacing: 0) {
                        PageBar(words("inbox")) { BarIconButton(words("close"), .x) { navigator.isInboxOpen = false } }
                        InboxBox { navigator.isInboxOpen = false }
                    }
                    .frame(maxHeight: 720)
                }
        } else {
            BarButton(words("header.inbox"), icon: .bell, hasSelection: navigator.isInboxOpen, hasMark: hasNews) { navigator.isInboxOpen.toggle() }
                .accessibilityLabel(name)
                .box(isPresented: $navigator.isInboxOpen, alignsEnd: true) {
                    VStack(spacing: 0) {
                        Text(verbatim: words("inbox")).text(.xs, .semibold).padding(.horizontal, 14).frame(maxWidth: .infinity, minHeight: 35, alignment: .leading)
                        Hairline()
                        InboxBox { navigator.isInboxOpen = false }
                    }
                    .frame(width: 384, height: 576)
                }
        }
    }
}
