import MemoKit
import SwiftUI

/// What happens by itself in a database, and its buttons. Those that have stopped come first. For a memo these are the buttons in its text.
struct AutomationsDialog: View {
    let page: MemoPage
    @State private var hasFailed = false
    @AutomationTools private var tools
    @Texts private var texts
    @Environment(MemoStore.self) private var store
    @Environment(Navigator.self) private var navigator
    @Environment(\.words) private var words

    private func edit(_ automation: Automation?, _ sourceId: String?) { navigator.dialog = .automation(automation, page, sourceId: sourceId, isFromList: true) }

    private func read() async {
        hasFailed = false
        do { try await tools.room.read(page.id, isForced: true) } catch { if !Task.isCancelled { hasFailed = true } }
    }

    var body: some View {
        let sources = page.isDatabase ? store.sources.list(of: page.id) : []
        DialogFrame(words(page.isDatabase ? "automation.title" : "automation.buttons"), description: words(page.isDatabase ? "automation.description" : "automation.buttonsDescription")) {
            VStack(spacing: 0) {
                if let automations = tools.room[page.id] {
                    BoundedScroll(396) {
                        VStack(spacing: 0) {
                            ForEach(automations.filter(\.hasStopped) + automations.filter { !$0.hasStopped }) { automation in
                                AutomationRow(automation: automation, isEditable: page.isEditable) { edit(automation, automation.sourceId) } onRemove: {
                                    navigator.dialog = .removeAutomation(automation, page)
                                }
                            }
                            if automations.isEmpty {
                                Text(verbatim: words(page.isDatabase ? "automation.empty" : "automation.emptyButtons")).text(.xs, lineHeight: 18).foregroundStyle(.mutedInk)
                                    .padding(.horizontal, 16).padding(.vertical, 12).frame(maxWidth: .infinity, alignment: .leading)
                                Hairline()
                            }
                        }
                    }
                } else if hasFailed {
                    EmptyBox(words("automation.loadFailed"), description: words("automation.needsConnection"), icon: .cloudOff) {
                        BoxButton(words("retry"), icon: .rotateCw, look: .outline) { Task { await read() } }
                    }
                } else {
                    RowSkeleton(count: 3)
                }
                if page.isDatabase, page.isEditable {
                    if sources.count == 1 {
                        FormLine(words("automation.automationNew"), .plus) { edit(nil, sources[0].id) }
                    } else {
                        BoxMenu(alignsEnd: false) {
                            MenuRows(actions: sources.map { source in MenuAction(source.id, texts.name(of: source)) { edit(nil, source.id) } })
                        } label: { isOpen in
                            AddLabel(text: words("automation.automationNew"), icon: .plus, isOpen: isOpen).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 6).frame(height: 40)
                        }
                    }
                }
            }
        }
        .task { await read() }
    }
}

private struct AutomationRow: View {
    let automation: Automation
    let isEditable: Bool
    let onEdit: () -> Void
    let onRemove: () -> Void
    @State private var isBusy = false
    @AutomationTools private var tools
    @Environment(MemoStore.self) private var store
    @Environment(\.words) private var words

    private func setActive(_ isActive: Bool) {
        isBusy = true
        Task {
            _ = await tools.change(automation.id, ["isActive": .bool(isActive)])
            isBusy = false
        }
    }

    var body: some View {
        let name: [String: WordValue] = ["name": .text(automation.name)]
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Icon(automation.isButton ? .circlePlay : .zap, size: 14).foregroundStyle(.mutedInk)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: automation.name).text(.xs, .medium).foregroundStyle(.ink).lineLimit(1)
                    Text(verbatim: "\(words.trigger(of: automation, in: store.sources)) · \(words.actions(of: automation))").text(.xxs).foregroundStyle(.mutedInk).lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if !automation.isButton {
                    BoxSwitch(label: words("automation.active", name), isOn: automation.isActive, onChange: setActive).disabled(!isEditable || isBusy)
                }
                if isEditable {
                    BoxMenu(alignsEnd: true) {
                        MenuRows(actions: [
                            MenuAction("edit", words("automation.edit"), .pencil, action: onEdit),
                            MenuAction("remove", words("automation.remove"), .trash2, isDestructive: true, action: onRemove),
                        ])
                    } label: { _ in
                        Icon(.ellipsis, size: 14).foregroundStyle(.ink).frame(width: 28, height: 28).contentShape(.rect)
                    }
                    .accessibilityLabel(words("automation.menu", name))
                }
            }
            .padding(.leading, 16)
            .padding(.trailing, 8)
            .padding(.vertical, 8)
            .frame(minHeight: 48)
            Hairline()
            if automation.hasStopped {
                HStack(spacing: 8) {
                    Text(verbatim: words.failure(of: automation)).text(.xxs, lineHeight: 16).foregroundStyle(.destructive).frame(maxWidth: .infinity, alignment: .leading)
                    if isEditable { BoxButton(words("automation.restart"), look: .outline, size: .xs, isBusy: isBusy) { setActive(true) } }
                }
                .padding(.leading, 16)
                .padding(.trailing, 8)
                .padding(.vertical, 6)
                .background(.muted.faded(0.3))
                Hairline()
            }
        }
    }
}

/// Makes a button or an automation, or changes one: what it waits for, and below that one action after the other.
struct AutomationDialog: View {
    private static let maxName = 100
    private static let maxActions = 20

    private struct Draft: Identifiable {
        let id = UUID()
        var action: AutomationAction
    }

    /// `nil` for a new one.
    let automation: Automation?
    /// The memo that a button stands in, or the database.
    let pageId: String
    /// Whose rows it is about. Without one it is a button in the text of a memo.
    let source: MemoSource?
    var onSaved: (Automation) -> Void = { _ in }
    @State private var name: String
    @State private var trigger: AutomationTrigger
    @State private var drafts: [Draft]
    @AutomationTools private var tools
    @Environment(MemoStore.self) private var store
    @Environment(\.words) private var words

    init(automation: Automation?, pageId: String, source: MemoSource?, sources: SourceMap, onSaved: @escaping (Automation) -> Void = { _ in }) {
        self.automation = automation
        self.pageId = pageId
        self.source = source
        self.onSaved = onSaved
        _name = State(initialValue: automation?.name ?? "")
        _trigger = State(initialValue: automation?.trigger ?? (source == nil ? .button : .rows(RowsTrigger())))
        // People write formulas with the names of the properties.
        _drafts = State(initialValue: (automation?.actions ?? []).map { Draft(action: $0.rewritingFormulas { FormulaText.named($0, sources) }) })
    }

    private var kind: AutomationKind { AutomationKind(trigger, isOfRows: source != nil) }
    private var isButton: Bool { trigger == .button }
    private var saidName: String { String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Self.maxName)) }
    private var title: String { words("automation.\(isButton ? "button" : "automation")\(automation == nil ? "New" : "Edit")") }

    private var isReady: Bool {
        let known = kind.actions
        return !saidName.isEmpty && trigger.isReady && !drafts.isEmpty && drafts.allSatisfy { known.contains($0.action.kind) && $0.action.isReady }
    }

    var body: some View {
        SubmitDialog(title: title, submitLabel: words(automation == nil ? "automation.add" : "automation.save"), canSubmit: isReady, onSubmit: save) {
            VStack(alignment: .leading, spacing: 0) {
                FormField(words(isButton ? "automation.buttonName" : "automation.name")) { TextBox(label: words("automation.name"), text: $name) }.padding(16)
                Hairline()
                VStack(alignment: .leading, spacing: 16) {
                    caption("automation.when")
                    when
                }
                .padding(16)
                Hairline()
                caption("automation.what").padding(.horizontal, 16).padding(.top, 16).padding(.bottom, 8)
                ForEach(Array(drafts.enumerated()), id: \.element.id) { index, draft in step(index, draft) }
                if drafts.count < Self.maxActions {
                    Hairline()
                    BoxMenu(alignsEnd: false) {
                        MenuRows(
                            actions: kind.actions.map { type in
                                MenuAction(type.rawValue, words("automation.action.\(type.rawValue)"), type.icon) {
                                    drafts.append(Draft(action: AutomationAction(type, sourceId: source?.id)))
                                }
                            })
                    } label: { isOpen in
                        AddLabel(text: words("automation.actionAdd"), icon: .plus, isOpen: isOpen)
                    }
                    .padding(.horizontal, 8)
                    .frame(height: 40)
                }
            }
        }
    }

    private func caption(_ key: String) -> some View { Text(verbatim: words(key)).text(.xxs, lineHeight: 16).foregroundStyle(.mutedInk).accessibilityAddTraits(.isHeader) }

    @ViewBuilder private var when: some View {
        if isButton {
            Text(verbatim: words(source == nil ? "automation.whenPressed" : "automation.whenRowPressed")).text(.xs, lineHeight: 16).foregroundStyle(.ink)
        } else {
            let isTimed = if case .time = trigger { true } else { false }
            Segments(label: words("automation.when"), options: [(false, .text(words("automation.triggerRows"))), (true, .text(words("automation.triggerTime")))], value: isTimed) { next in
                if next != isTimed { trigger = next ? .time(.tomorrow) : .rows(RowsTrigger()) }
            }
        }
        switch trigger {
        case .rows(let rows): if let source { RowsTriggerFields(trigger: rows, source: source) { trigger = .rows($0) } }
        case .time(let time): TimeTriggerFields(trigger: time) { trigger = .time($0) }
        case .button: EmptyView()
        }
    }

    private func step(_ index: Int, _ draft: Draft) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Hairline()
            HStack(spacing: 8) {
                Icon(draft.action.kind.icon, size: 14).foregroundStyle(.mutedInk)
                Text(verbatim: words("automation.action.\(draft.action.kind.rawValue)")).text(.xs, .medium).foregroundStyle(.ink).lineLimit(1)
                Spacer(minLength: 0)
                BoxMenu(alignsEnd: true) { MenuRows(actions: menu(index, draft)) } label: { _ in
                    Icon(.ellipsis, size: 14).foregroundStyle(.ink).frame(width: 28, height: 28).contentShape(.rect)
                }
                .accessibilityLabel(words("automation.actionMenu", ["position": .count(index + 1)]))
            }
            .padding(.leading, 16)
            .padding(.trailing, 8)
            .frame(height: 40)
            .background(.muted.faded(0.3))
            VStack(alignment: .leading, spacing: 16) {
                if kind.actions.contains(draft.action.kind) {
                    ActionFields(action: draft.action, kind: kind, rowSource: source) { next in
                        if let index = drafts.firstIndex(where: { $0.id == draft.id }) { drafts[index].action = next }
                    }
                } else {
                    Text(verbatim: words("automation.actionImpossible")).text(.xxs, lineHeight: 16).foregroundStyle(.destructive)
                }
            }
            .padding(16)
        }
    }

    private func menu(_ index: Int, _ draft: Draft) -> [MenuAction] {
        var actions: [MenuAction] = []
        if index > 0 { actions.append(MenuAction("up", words("automation.moveUp"), .arrowUp) { drafts.swapAt(index, index - 1) }) }
        if index < drafts.count - 1 { actions.append(MenuAction("down", words("automation.moveDown"), .arrowDown) { drafts.swapAt(index, index + 1) }) }
        return actions + [MenuAction("remove", words("automation.actionRemove"), .trash2, isDestructive: true) { drafts.removeAll { $0.id == draft.id } }]
    }

    // MARK: - Saving

    private func finish(_ filter: MemoFilter, of source: MemoSource) -> MemoFilter {
        filter.complete(in: RowContext(properties: source.shownProperties, calendar: MemoCalendar(weekStartsOn: store.settings.weekStartsOn), me: store.userId))
    }

    private var finishedTrigger: AutomationTrigger {
        guard case .rows(var rows) = trigger, let source else { return trigger }
        if !rows.events.contains(.edited) { rows.propertyIds = [] }
        rows.filter = finish(rows.filter, of: source)
        return .rows(rows)
    }

    private func finish(_ action: AutomationAction) -> AutomationAction {
        var next = (source.map { source in action.rewritingFormulas { FormulaText.identified($0, source) } } ?? action).cleaned
        if next.kind == .editRows, let target = store.sources[next.sourceId] { next.filter = finish(next.filter, of: target) }
        return next
    }

    private func save() async -> Bool {
        let actions = drafts.map { finish($0.action) }
        let saved: Automation? =
            if let automation {
                await tools.change(automation.id, ["name": .string(saidName), "trigger": finishedTrigger.json, "actions": .array(actions.map(\.raw))])
            } else {
                await tools.add(pageId: source == nil ? pageId : nil, sourceId: source?.id, name: saidName, trigger: finishedTrigger, actions: actions)
            }
        guard let saved else { return false }
        onSaved(saved)
        return true
    }
}

// MARK: - When

/// Which changes of which rows count.
private struct RowsTriggerFields: View {
    private static let unchanging: Set<PropertyType> = [.rollup, .formula, .uniqueId, .createdTime, .createdBy, .editedTime, .editedBy, .button]

    let trigger: RowsTrigger
    let source: MemoSource
    let onChange: (RowsTrigger) -> Void
    @Environment(\.words) private var words

    private func change(_ change: (inout RowsTrigger) -> Void) {
        var next = trigger
        change(&next)
        onChange(next)
    }

    var body: some View {
        FormField(words("automation.event")) {
            BadgeChoices(
                choices: RowsTrigger.Event.allCases.map { ($0, words("automation.rowEvent.\($0.rawValue)")) }, chosen: RowsTrigger.Event.allCases.filter(trigger.events.contains)
            ) { chosen in change { $0.events = Set(chosen) } }
        }
        if trigger.events.contains(.edited) {
            FormField(words("automation.properties"), hint: words("automation.propertiesHint")) {
                BadgeChoices(
                    choices: source.shownProperties.filter { !Self.unchanging.contains($0.type ?? .formula) }.map { ($0.id, $0.name) }, chosen: trigger.propertyIds
                ) { chosen in change { $0.propertyIds = chosen } }
            }
        }
        FormField(words("automation.onlyRows"), hint: words("automation.onlyRowsHint")) {
            RowFilterEditor(filter: trigger.filter, properties: source.shownProperties) { filter in change { $0.filter = filter } }
                .overlay { Rectangle().strokeBorder(.border).allowsHitTesting(false) }
        }
    }
}

/// When it happens for the first time, and how often after that.
private struct TimeTriggerFields: View {
    let trigger: TimeTrigger
    let onChange: (TimeTrigger) -> Void

    var body: some View {
        RepeatField(rule: trigger.repeat, hasNone: false) { rule in onChange(TimeTrigger(startsAt: trigger.startsAt, timeZone: trigger.timeZone, repeat: rule)) }
        StartField(startsAt: trigger.startsAt) { onChange(TimeTrigger(startsAt: $0, timeZone: TimeZone.current.identifier, repeat: trigger.repeat)) }
    }
}

/// The day and the time at which something happens for the first time.
struct StartField: View {
    let startsAt: String
    var hint: String?
    let onChange: (String) -> Void
    @Environment(\.words) private var words

    var body: some View {
        let (day, time) = (MemoDate.day(of: startsAt), MemoDate.time(of: startsAt))
        FormField(words("templateRepeatStart"), hint: hint) {
            HStack(spacing: 8) {
                DayBox(label: words("templateRepeatDay"), day: day) { onChange(MemoDate.make($0, time)) }
                TimeBoxes(time: time) { onChange(MemoDate.make(day, $0)) }.fixedSize()
            }
        }
    }
}

/// Badges of which several can be chosen.
struct BadgeChoices<Value: Hashable>: View {
    let choices: [(value: Value, name: String)]
    let chosen: [Value]
    let onChange: ([Value]) -> Void

    var body: some View {
        FlowLayout(spacing: 6, lineSpacing: 6) {
            ForEach(choices, id: \.value) { choice in
                ChoiceBadge(text: choice.name, isChosen: chosen.contains(choice.value)) {
                    onChange(chosen.contains(choice.value) ? chosen.filter { $0 != choice.value } : chosen + [choice.value])
                }
            }
        }
    }
}
