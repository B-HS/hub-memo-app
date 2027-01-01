import MemoKit
import SwiftUI

/// The fields of an event.
private struct EventForm: View {
    @Binding var draft: EventDraft
    /// Shows only what was already said once.
    let problems: [EventDraft.Field: EventDraft.Problem]
    @CalendarTools private var tools
    @Environment(\.words) private var words

    private func problem(_ field: EventDraft.Field) -> String? { problems[field].map { words("event.invalid.\($0.rawValue)") } }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            text("event.field.title", $draft.title, .title)
            FormField(words("event.field.description"), error: problem(.description)) { TextArea(label: words("event.field.description"), text: $draft.description, placeholder: "") }
            text("event.field.location", $draft.location, .location)
            Button { draft.setAllDay(!draft.isAllDay) } label: {
                HStack(spacing: 8) {
                    CheckMark(isOn: draft.isAllDay)
                    Text(verbatim: words("event.field.allDay")).text(.xs, .medium).foregroundStyle(.ink)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(draft.isAllDay ? .isSelected : [])
            moment("event.field.startDate", day: $draft.startDate, time: $draft.startTime, error: problem(.startDate) ?? problem(.startTime))
            moment("event.field.endDate", day: $draft.endDate, time: $draft.endTime, error: problem(.endDate) ?? problem(.endTime))
            FormField(words("event.field.group")) {
                SwatchBox(
                    label: words("event.field.group"),
                    options: [(nil, words("event.field.noGroup"), .clear)] + tools.room.groups.map { ($0.id, $0.name, EventColor.tone(EventColor(name: $0.color))) }, value: draft.groupId
                ) { draft.groupId = $0 }
            }
            FormField(words("event.field.color")) {
                FlowLayout(spacing: 6, lineSpacing: 6) {
                    ForEach(EventColor.allCases, id: \.self) { color in
                        let isOn = draft.color == color.name
                        Button { draft.color = color.name } label: {
                            RoundedRectangle(cornerRadius: 2).fill(color.tone).frame(width: 24, height: 24)
                                .overlay { if isOn { RoundedRectangle(cornerRadius: 3).strokeBorder(.ink, lineWidth: 1).padding(-3) } }
                                .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(words("event.color.\(color.rawValue)"))
                        .accessibilityAddTraits(isOn ? .isSelected : [])
                    }
                }
                .padding(3)
            }
        }
    }

    private func text(_ key: String, _ value: Binding<String>, _ field: EventDraft.Field) -> some View {
        FormField(words(key), error: problem(field)) { TextBox(label: words(key), text: value, hasError: problems[field] != nil) }
    }

    private func moment(_ key: String, day: Binding<String>, time: Binding<String>, error: String?) -> some View {
        FormField(words(key), error: error) {
            HStack(spacing: 8) {
                DayBox(label: words(key), day: day.wrappedValue) { day.wrappedValue = $0 }
                if !draft.isAllDay { TimeBoxes(time: time.wrappedValue) { time.wrappedValue = $0 }.fixedSize() }
            }
        }
    }
}

extension EventDraft {
    /// One that did not have times gets some.
    fileprivate mutating func setAllDay(_ isOn: Bool) {
        isAllDay = isOn
        if !isOn, startTime.isEmpty || endTime.isEmpty { (startTime, endTime) = Self.times }
    }
}

/// How much of an event that repeats a change is for.
private struct ScopeField: View {
    @Binding var scope: EventScope
    @Environment(\.words) private var words

    var body: some View {
        FormField(words("event.scopeTitle")) {
            RadioChoices(label: words("event.scopeTitle"), options: EventScope.allCases.map { ($0, words("event.scope.\($0.rawValue)")) }, value: scope) { scope = $0 }
        }
    }
}

/// Makes an event, and connects it to the memo that it was made for.
struct NewEventDialog: View {
    let page: MemoPage?
    @State private var draft: EventDraft
    @State private var isAsked = false
    @CalendarTools private var tools
    @Environment(Navigator.self) private var navigator
    @Environment(\.words) private var words

    init(day: String, page: MemoPage?) {
        self.page = page
        _draft = State(initialValue: EventDraft(title: page?.title ?? "", day: day))
    }

    var body: some View {
        SubmitDialog(title: words("event.create"), submitLabel: words("event.save"), onSubmit: save) {
            EventForm(draft: $draft, problems: isAsked ? draft.problems() : [:]).padding(16)
        }
    }

    private func save() async -> Bool {
        isAsked = true
        guard draft.problems().isEmpty, let event = await tools.carryOut({ try await tools.room.add(draft) }) else { return false }
        if let page { _ = await tools.connect(page.id, to: .event(uid: event.uid, occurrenceDate: nil)) } else {
            navigator.open(.list(.calendar(day: event.startDate, event: EventPlace(uid: event.uid, date: event.startDate))))
        }
        return true
    }
}

/// Changes an event. For one that repeats it also asks how much of it.
struct EventDialog: View {
    let event: CalendarEvent
    private let opened: EventDraft
    @State private var draft: EventDraft
    @State private var scope = EventScope.one
    @State private var isAsked = false
    @CalendarTools private var tools
    @Environment(Navigator.self) private var navigator
    @Environment(\.words) private var words

    init(event: CalendarEvent) {
        self.event = event
        opened = EventDraft(event)
        _draft = State(initialValue: opened)
    }

    var body: some View {
        SubmitDialog(title: words("event.edit"), submitLabel: words("event.save"), onSubmit: save) {
            VStack(alignment: .leading, spacing: 16) {
                EventForm(draft: $draft, problems: isAsked ? draft.problems(since: opened) : [:])
                if event.repeats { ScopeField(scope: $scope) }
            }
            .padding(16)
        }
    }

    private func save() async -> Bool {
        isAsked = true
        guard draft.problems(since: opened).isEmpty else { return false }
        let changes = draft.changes(since: opened)
        if changes.isEmpty { return true }
        let isShown = tools.isShown(event)
        guard let saved = await tools.carryOut({ try await tools.room.change(event, changes, scope) }) else { return false }
        // The answer to a change of the whole event has the day of its first time.
        let day = event.repeats && scope == .all ? Day.adding(Day.between(event.startDate, draft.startDate), to: event.occurrenceDate) : saved.startDate
        if isShown { navigator.replace(.list(.calendar(day: day, event: EventPlace(uid: saved.uid, date: day)))) }
        return true
    }
}

/// Asks how much of an event that repeats goes to another day.
struct MoveEventDialog: View {
    let event: CalendarEvent
    let changes: [String: JSON]
    @State private var scope = EventScope.one
    @CalendarTools private var tools
    @Environment(\.words) private var words

    var body: some View {
        if Platform.isPhone {
            SystemQuestion(
                title: words("event.move"), description: event.title,
                answers: EventScope.allCases.map { scope in Answer(label: words("event.scope.\(scope.rawValue)")) { Task { _ = await move(scope) } } })
        } else {
            SubmitDialog(title: words("event.move"), description: event.title, submitLabel: words("event.move")) {
                await move(scope)
            } content: {
                ScopeField(scope: $scope).padding(16)
            }
        }
    }

    private func move(_ scope: EventScope) async -> Bool { await tools.carryOut { try await tools.room.change(event, changes, scope) } != nil }
}

struct RemoveEventDialog: View {
    let event: CalendarEvent
    @State private var scope = EventScope.one
    @State private var isBusy = false
    @CalendarTools private var tools
    @Environment(Navigator.self) private var navigator
    @Environment(\.dismissFloating) private var dismiss
    @Environment(\.words) private var words

    var body: some View {
        let description = words("event.removeText", ["title": .text(event.title)])
        if Platform.isPhone {
            SystemQuestion(
                title: words("event.remove"), description: description,
                answers: event.repeats
                    ? EventScope.allCases.map { scope in Answer(label: words("event.scope.\(scope.rawValue)"), isDestructive: true) { Task { _ = await remove(scope) } } }
                    : [Answer(label: words("remove"), isDestructive: true) { Task { _ = await remove(.one) } }])
        } else {
            DialogFrame(words("event.remove"), description: description) {
                if event.repeats { ScopeField(scope: $scope).padding(16) }
            } footer: {
                BoxButton(words("cancel"), look: .outline, action: dismiss)
                BoxButton(words("remove"), look: .destructive, isBusy: isBusy) {
                    isBusy = true
                    Task {
                        if await remove(scope) { dismiss() }
                        isBusy = false
                    }
                }
            }
        }
    }

    private func remove(_ scope: EventScope) async -> Bool {
        let isShown = tools.isShown(event)
        guard await tools.carryOut({ try await tools.room.remove(event, scope) }) != nil else { return false }
        if isShown { navigator.replace(.list(.calendar(day: event.startDate, event: nil))) }
        return true
    }
}
