import AppIntents
import SwiftUI
import WidgetKit

@main struct MemoWidgets: WidgetBundle {
    init() { _ = TextFace.areRegistered }

    var body: some Widget {
        ListWidget()
        QuickNoteWidget()
        #if os(iOS)
            QuickNoteControl()
        #endif
    }
}

/// What a widget lists. The user chooses it for each one.
nonisolated enum ListKind: String, AppEnum {
    case today, recent

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "보일 것"
    static let caseDisplayRepresentations: [ListKind: DisplayRepresentation] = [.today: "오늘 할 일", .recent: "최근 메모"]
}

nonisolated struct ListIntent: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "메모 위젯"
    static let description = IntentDescription("오늘 할 일이나 최근 메모를 보입니다.")

    @Parameter(title: "보일 것", default: .recent) var kind: ListKind

    init() {}
    init(kind: ListKind) { self.kind = kind }
}

nonisolated struct ListEntry: TimelineEntry {
    let date: Date
    let kind: ListKind
    let snapshot: WidgetSnapshot

    /// The day that it is then, as `2027-02-03`.
    var day: String { Self.day(date) }

    static func day(_ date: Date) -> String {
        let parts = Calendar(identifier: .gregorian).dateComponents(in: .current, from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }
}

/// Goes by what the app has written down. Without the app it only turns to the next day.
nonisolated struct ListProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> ListEntry { ListEntry(date: Date(), kind: .recent, snapshot: .example) }

    func snapshot(for configuration: ListIntent, in context: Context) async -> ListEntry {
        let known = WidgetSnapshot.read()
        return ListEntry(date: Date(), kind: configuration.kind, snapshot: context.isPreview && known?.isSignedIn != true ? .example : known ?? WidgetSnapshot())
    }

    func timeline(for configuration: ListIntent, in context: Context) async -> Timeline<ListEntry> {
        let snapshot = WidgetSnapshot.read() ?? WidgetSnapshot()
        let (now, calendar) = (Date(), Calendar.current)
        let days = (1..<WidgetSnapshot.dayCount).compactMap { calendar.date(byAdding: .day, value: $0, to: calendar.startOfDay(for: now)) }
        return Timeline(entries: ([now] + days).map { ListEntry(date: $0, kind: configuration.kind, snapshot: snapshot) }, policy: .atEnd)
    }
}

extension WidgetSnapshot {
    /// For the gallery, before anybody has signed in.
    nonisolated static var example: WidgetSnapshot {
        var example = WidgetSnapshot()
        let (now, day) = (Date(), ListEntry.day(Date()))
        example.isSignedIn = true
        example.memos = [("장보기", "우유, 달걀, 대파", 20.0), ("주간 회의", "지난주에 정한 것", 180), ("제주 여행", "비행기는 아홉 시", 1500), ("읽을 책", "도서관에서 빌릴 것", 4000)].enumerated().map { index, memo in
            Memo(id: "\(index)", title: memo.0, preview: memo.1, changedAt: now.addingTimeInterval(-memo.2 * 60), isLocked: false, isPinned: false)
        }
        example.tasks = [("전구 바꾸기", "집"), ("견적서 보내기", "회사"), ("도서관 책 반납", "집")].enumerated().map { index, task in
            Task(id: "\(index)", title: task.0, day: day, place: task.1)
        }
        return example
    }
}

/// Today's tasks or the memos that were changed last. Wherever it is pressed, the list of memos opens.
struct ListWidget: Widget {
    #if os(iOS)
        private static let families: [WidgetFamily] = [.systemSmall, .systemMedium, .systemLarge, .systemExtraLarge, .accessoryRectangular, .accessoryInline]
    #else
        private static let families: [WidgetFamily] = [.systemSmall, .systemMedium, .systemLarge, .systemExtraLarge]
    #endif

    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "list", intent: ListIntent.self, provider: ListProvider()) { entry in
            ListWidgetView(entry: entry).widgetURL(AppGroup.url("/app/all"))
        }
        .configurationDisplayName("메모")
        .description("오늘 할 일이나 최근 메모를 보입니다.")
        .supportedFamilies(Self.families)
        .contentMarginsDisabled()
    }
}

/// One line of a widget.
private struct Line: Identifiable {
    let id: String
    let title: String
    let detail: String
    let mark: String
    var isLate = false
    var icon: IconName?
}

private struct ListWidgetView: View {
    let entry: ListEntry
    @Environment(\.widgetFamily) private var family

    private var labels: WidgetSnapshot.Labels { entry.snapshot.labels }
    private var locale: Locale { Locale(identifier: entry.snapshot.language) }
    private var title: String { entry.kind == .today ? labels.today : labels.recent }
    private var empty: String { entry.snapshot.isSignedIn ? entry.kind == .today ? labels.noTasks : labels.noMemos : labels.signedOut }

    private var lines: [Line] {
        switch entry.kind {
        case .today:
            return entry.snapshot.tasks(on: entry.day).map { task in
                let isLate = task.day < entry.day
                let mark = task.at.map { $0.formatted(.dateTime.hour().minute().locale(locale)) } ?? (isLate ? labels.overdue : "")
                return Line(id: task.id, title: task.title, detail: task.place ?? "", mark: mark, isLate: isLate)
            }
        case .recent:
            return entry.snapshot.memos.map { memo in
                let isToday = Calendar.current.isDate(memo.changedAt, inSameDayAs: entry.date)
                let style: Date.FormatStyle = isToday ? .dateTime.hour().minute() : .dateTime.month(.defaultDigits).day()
                return Line(id: memo.id, title: memo.title, detail: memo.preview, mark: memo.changedAt.formatted(style.locale(locale)), icon: memo.isLocked ? .lock : nil)
            }
        }
    }

    var body: some View {
        #if os(iOS)
            if family == .accessoryInline {
                Text(verbatim: inline(lines)).containerBackground(Color.clear, for: .widget)
            } else if family == .accessoryRectangular {
                rectangle(lines).containerBackground(Color.clear, for: .widget)
            } else {
                large.containerBackground(Tone.card, for: .widget)
            }
        #else
            large.containerBackground(Tone.card, for: .widget)
        #endif
    }

    // MARK: - On the home screen and the desktop

    @ViewBuilder private var large: some View {
        let lines = lines
        switch family {
        case .systemSmall: block(lines, count: 4, isNarrow: true)
        case .systemMedium: block(lines, count: 3, isNarrow: false)
        case .systemExtraLarge:
            HStack(spacing: 0) {
                block(lines, count: 7, isNarrow: false)
                Rectangle().fill(Tone.border).frame(width: 1)
                block(Array(lines.dropFirst(7)), count: 7, isNarrow: false, isRest: true)
            }
        default: block(lines, count: 7, isNarrow: false)
        }
    }

    private func block(_ lines: [Line], count: Int, isNarrow: Bool, isRest: Bool = false) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                if !isRest {
                    Text(verbatim: title).text(.xs, .semibold).foregroundStyle(.ink).lineLimit(1)
                    Spacer(minLength: 0)
                    if entry.kind == .today, !lines.isEmpty { Text(verbatim: String(lines.count)).text(.xxs, .regular, .mono).foregroundStyle(.mutedInk) }
                }
            }
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity, minHeight: 35, maxHeight: 35)
            line(.border)
            if lines.isEmpty, !isRest {
                Text(verbatim: empty).text(.xxs, lineHeight: 16).foregroundStyle(.mutedInk).padding(14).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            } else {
                ForEach(lines.prefix(count)) { item in
                    row(item, isNarrow: isNarrow).frame(maxHeight: isNarrow ? 29 : 43)
                    line(.border)
                }
                Spacer(minLength: 0)
            }
        }
    }

    private func line(_ tone: Tone) -> some View { Rectangle().fill(tone).frame(height: 1) }

    private func row(_ item: Line, isNarrow: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                if let icon = item.icon { Icon(icon, size: 12).foregroundStyle(.mutedInk) }
                Text(verbatim: item.title).text(.xs, .medium).foregroundStyle(.ink).lineLimit(1)
                Spacer(minLength: 0)
                if !isNarrow || entry.kind == .today {
                    Text(verbatim: item.mark).text(.xxs, .regular, .mono).foregroundStyle(item.isLate ? Tone.destructive : .mutedInk).lineLimit(1).fixedSize()
                }
            }
            if !isNarrow, !item.detail.isEmpty { Text(verbatim: item.detail).text(.xxs).foregroundStyle(.mutedInk).lineLimit(1) }
        }
        .padding(.horizontal, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    // MARK: - On the lock screen

    private func inline(_ lines: [Line]) -> String {
        guard let first = lines.first else { return empty }
        return entry.snapshot.hidesTitles ? "\(title) \(lines.count)" : first.title
    }

    private func rectangle(_ lines: [Line]) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(verbatim: title).font(.headline).widgetAccentable()
            if lines.isEmpty { Text(verbatim: empty).font(.caption).lineLimit(2) } else if entry.snapshot.hidesTitles {
                Text(verbatim: String(lines.count)).font(.caption)
            } else {
                ForEach(lines.prefix(2)) { item in Text(verbatim: item.title).font(.caption).lineLimit(1).privacySensitive() }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

// MARK: - The quick note

nonisolated struct QuickNoteEntry: TimelineEntry {
    let date: Date
    let label: String
}

nonisolated struct QuickNoteProvider: TimelineProvider {
    private var entry: QuickNoteEntry { QuickNoteEntry(date: Date(), label: (WidgetSnapshot.read() ?? WidgetSnapshot()).labels.quickNote) }

    func placeholder(in context: Context) -> QuickNoteEntry { entry }
    func getSnapshot(in context: Context, completion: @escaping (QuickNoteEntry) -> Void) { completion(entry) }
    func getTimeline(in context: Context, completion: @escaping (Timeline<QuickNoteEntry>) -> Void) { completion(Timeline(entries: [entry], policy: .never)) }
}

/// A button that lets the user write something down at once.
struct QuickNoteWidget: Widget {
    #if os(iOS)
        private static let families: [WidgetFamily] = [.systemSmall, .accessoryCircular]
    #else
        private static let families: [WidgetFamily] = [.systemSmall]
    #endif

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "quick", provider: QuickNoteProvider()) { entry in
            QuickNoteWidgetView(label: entry.label).widgetURL(AppGroup.url("/app/quick"))
        }
        .configurationDisplayName("빠른 메모")
        .description("누르면 바로 적습니다.")
        .supportedFamilies(Self.families)
        .contentMarginsDisabled()
    }
}

private struct QuickNoteWidgetView: View {
    let label: String
    @Environment(\.widgetFamily) private var family

    var body: some View {
        if family == .systemSmall {
            VStack(alignment: .leading, spacing: 0) {
                Icon(.squarePen, size: 24)
                Spacer(minLength: 0)
                Text(verbatim: label).text(.sm, .semibold)
            }
            .foregroundStyle(.onStrong)
            .padding(16)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .containerBackground(Tone.strong, for: .widget)
        } else {
            ZStack {
                AccessoryWidgetBackground()
                Icon(.squarePen, size: 24)
            }
            .accessibilityLabel(label)
            .containerBackground(Color.clear, for: .widget)
        }
    }
}

#if os(iOS)
    /// The same in the Control Center, on the lock screen and on the action button.
    struct QuickNoteControl: ControlWidget {
        var body: some ControlWidgetConfiguration {
            StaticControlConfiguration(kind: "net.gumyo.memo.quick") {
                ControlWidgetButton(action: OpenQuickNoteIntent()) { Label("빠른 메모", systemImage: "square.and.pencil") }
            }
            .displayName("빠른 메모")
        }
    }
#endif
