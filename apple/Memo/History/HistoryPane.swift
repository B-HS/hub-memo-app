import MemoKit
import SwiftUI

/// What was done with a memo and when, in the place of the list.
struct HistoryPane: View {
    let page: MemoPage
    let view: ListView
    let selected: HistoryPlace
    @Commands private var commands
    @Environment(MemoStore.self) private var store
    @Environment(Navigator.self) private var navigator
    @Environment(\.shellWidth) private var width
    @Environment(\.words) private var words

    private var memo: MemoRoute { page.route(in: view) }

    var body: some View {
        let history = store.history(of: page.id)
        MemoPane(title: words("history")) {
            if !width.hasList { BarIconButton(words("backToMemo"), .chevronLeft, line: .trailing) { navigator.goUp(to: memo) } }
        } trail: {
        } end: {
            if width.hasList { BarIconButton(words("historyClose"), .x) { navigator.open(memo) } }
        } status: {
            if history.isRead {
                HStack(spacing: 0) {
                    Text(verbatim: "\(words("historyCount")) ").text(.xxs).foregroundStyle(.mutedInk)
                    Text(history.entries.versions.count, format: .number).text(.xxs, .regular, .mono).monospacedDigit().foregroundStyle(.ink)
                    Text(verbatim: history.hasMore ? "+" : words("historyCountUnit")).text(.xxs).foregroundStyle(.mutedInk)
                }
            }
        } actions: {
            BarButton(words("versionKeep"), icon: .bookmark) { navigator.dialog = .keepVersion(pageId: page.id) }
        } content: {
            if history.isRead {
                ThinScroll {
                    LazyVStack(spacing: 0) {
                        ForEach(history.entries.days(editedAt: page.updatedAt)) { day in
                            SectionBar(title(of: day.day), count: day.rows.count)
                            ForEach(day.rows) { row in rowView(row, history) }
                        }
                        end(history)
                    }
                }
            } else if history.hasFailed {
                failure(history)
            } else {
                RowSkeleton(count: 6)
            }
        }
        .task(id: page.id) { await history.refresh() }
    }

    private func failure(_ history: PageHistory) -> some View {
        EmptyBox(words("historyFailed"), description: words("historyFailedDescription"), icon: .cloudOff) {
            BoxButton(words("retry"), icon: .rotateCw, look: .outline) { Task { await history.refresh() } }
        }
    }

    @ViewBuilder private func end(_ history: PageHistory) -> some View {
        if history.hasMore {
            if history.hasFailed {
                BoxButton(words("retry"), icon: .rotateCw, look: .ghost, size: .sm) { Task { await history.readMore() } }.padding(12)
            } else {
                Spinner().foregroundStyle(.mutedInk).padding(16).task(id: history.entries.count) { await history.readMore() }
            }
        }
    }

    private func title(of day: String) -> String {
        let age = Day.between(day, Day.today)
        if age <= 0 { return words("sectionToday") }
        if age == 1 { return words("sectionYesterday") }
        let isThisYear = day.prefix(4) == Day.today.prefix(4)
        let style = Date.FormatStyle.dateTime.month(.wide).day()
        return Day.noon(day).formatted((isThisYear ? style : style.year()).locale(words.language.locale))
    }

    // MARK: - Rows

    @ViewBuilder private func rowView(_ row: HistoryRow, _ history: PageHistory) -> some View {
        switch row.kind {
        case .now:
            HistoryRowView(
                title: words("historyNow"), detail: words("historyNowDescription"), time: row.time,
                isSelected: width.hasList && (selected == .list || selected == .now)
            ) { open(.now) }
        case .activity(let activity, let kind):
            HistoryRowView(
                title: words("activity.\(kind.rawValue)"),
                detail: activity.tokenName.map { words("activityByToken", ["name": .text($0)]) } ?? activity.userName ?? "", time: row.time)
        case .version(let version):
            HistoryRowView(
                title: words.name(of: version), detail: version.userName ?? "", time: row.time, counts: counts(of: version.id, history),
                isSelected: selected == .version(version.id)
            ) { open(.version(version.id)) }
            .actionMenu { commands.versionActions(version, of: page.id, next: selected == .version(version.id) ? route(.list) : navigator.route) }
        }
    }

    private func route(_ place: HistoryPlace) -> MemoRoute { .page(PagePlace(pageId: page.id, view: view, history: place)) }
    private func open(_ place: HistoryPlace) { navigator.open(route(place)) }

    /// How many lines a version has added and removed, once somebody has looked at it. The hub does not count them.
    private func counts(of id: String, _ history: PageHistory) -> String? {
        guard case .ready(let found)? = history.comparisons[id], found.lineCount > 0 else { return nil }
        return [found.addedLines > 0 ? "+\(found.addedLines)" : "", found.removedLines > 0 ? "-\(found.removedLines)" : ""].filter { !$0.isEmpty }
            .joined(separator: " ")
    }
}

/// One line of the history of a memo. Without an action it only tells what was done.
private struct HistoryRowView: View {
    let title: String
    let detail: String
    let time: String
    var counts: String?
    var isSelected = false
    var onPress: (() -> Void)?

    var body: some View {
        VStack(spacing: 0) {
            if let onPress {
                Button(action: onPress) {
                    Hovering { isHovered in
                        line.background(isSelected ? .ink.faded(0.08) : isHovered ? .muted.faded(0.6) : Tone.clear).contentShape(.rect)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            } else {
                line
            }
            Hairline()
        }
        .background(.card)
    }

    private var line: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 8) {
                Text(verbatim: title).text(.xs, .medium).foregroundStyle(onPress == nil ? .mutedInk : .ink).lineLimit(1)
                Spacer(minLength: 0)
                Text(verbatim: Moment.read(time).map(Moment.time) ?? "").text(.xxs, .regular, .mono).monospacedDigit().foregroundStyle(.mutedInk)
                    .help(Moment.whole(time))
            }
            HStack(spacing: 8) {
                Text(verbatim: detail).text(.xxs).lineLimit(1)
                Spacer(minLength: 0)
                if let counts { Text(verbatim: counts).text(.xxs, .regular, .mono).monospacedDigit() }
            }
            .foregroundStyle(.mutedInk)
        }
        .padding(.horizontal, Hand.side)
        .frame(maxWidth: .infinity, minHeight: BarHeight.row - 1, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

extension Words {
    /// Names a version. One that nobody has named says why it is there.
    func name(of version: MemoVersion) -> String { version.name ?? self("versionReason.\(version.reason.rawValue)") }
}
