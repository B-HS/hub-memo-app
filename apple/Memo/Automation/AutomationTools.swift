import MemoKit
import SwiftUI

/// Where a button stands in the text of a memo.
struct ButtonPlace: Equatable {
    let automationId: String
    /// The block that has the button, and the one before it.
    let blockId: String?
    let formerId: String?
}

/// Asks before a button goes on. It is answered once, also when the dialog is closed without an answer.
final class PressQuestion {
    let text: String
    private var answer: CheckedContinuation<Bool, Never>?

    init(_ text: String, _ answer: CheckedContinuation<Bool, Never>) {
        self.text = text
        self.answer = answer
    }

    func close(_ isYes: Bool) {
        answer?.resume(returning: isYes)
        answer = nil
    }
}

extension AutomationAction.Kind {
    var icon: IconName {
        switch self {
        case .setValues: .penLine
        case .archive: .archive
        case .addRow: .listPlus
        case .editRows: .squarePen
        case .addPage: .filePlus
        case .notify: .bell
        case .webhook: .webhook
        case .confirm: .circleHelp
        case .open: .externalLink
        case .insert: .textCursorInput
        }
    }
}

extension Words {
    /// What an automation waits for.
    func trigger(of automation: Automation, in sources: SourceMap) -> String {
        switch automation.trigger {
        case .button: return self("automation.\(automation.sourceId == nil ? "whenPressed" : "whenRowPressed")")
        case .time(let time): return MemoReminder.findRepeat(time.repeat).map { self("repeat.\($0)") } ?? self("repeatOther")
        case .rows(let rows):
            let names = automation.sourceId.flatMap { sources[$0] }?.shownProperties.filter { rows.propertyIds.contains($0.id) }.map(\.name) ?? []
            let isAdded = rows.events.contains(.added)
            guard rows.events.contains(.edited) else { return self("automation.whenAdded") }
            if !names.isEmpty {
                return self("automation.\(isAdded ? "whenAddedOrPropertyEdited" : "whenPropertyEdited")", ["names": .text(names.joined(separator: ", "))])
            }
            return self("automation.\(isAdded ? "whenAddedOrEdited" : "whenEdited")")
        }
    }

    func actions(of automation: Automation) -> String {
        automation.actions.isEmpty ? self("automation.doesNothing") : automation.actions.map { self("automation.action.\($0.kind.rawValue)") }.joined(separator: ", ")
    }

    private static let failures = [
        "MEMO_PAGE_NOT_FOUND": "pageGone", "MEMO_SOURCE_NOT_FOUND": "sourceGone", "MEMO_WEBHOOK_NOT_FOUND": "webhookGone", "MEMO_NOT_ALLOWED": "noRights",
        "MEMO_VALUE_INVALID": "valueWrong",
    ]

    /// Why an automation has stopped.
    func failure(of automation: Automation) -> String { self("automation.\(automation.failure.flatMap { Self.failures[$0] } ?? "stopped")") }
}

/// What the user can do with buttons and automations.
struct AutomationCommands {
    let session: MemoSession
    let navigator: Navigator
    let toasts: Toasts
    let words: Words
    let openURL: OpenURLAction

    var room: AutomationRoom { session.automations }

    private static let refusals = [
        "NETWORK": "needsConnection", "MEMO_LIMIT_REACHED": "limit", "VALIDATION_ERROR": "refused", "MEMO_FILTER_INVALID": "refused",
        "MEMO_AUTOMATION_NOT_FOUND": "gone", "MEMO_SOURCE_NOT_FOUND": "sourceGone", "MEMO_WEBHOOK_NOT_FOUND": "webhookGone",
    ]
    private static let troubles = [
        "NETWORK": "needsConnection", "MEMO_AUTOMATION_NOT_FOUND": "gone", "MEMO_NOT_ALLOWED": "noRights", "MEMO_PAGE_NOT_FOUND": "pageGone",
        "MEMO_SOURCE_NOT_FOUND": "sourceGone", "MEMO_WEBHOOK_NOT_FOUND": "webhookGone", "MEMO_FORMULA_INVALID": "formulaWrong",
        "MEMO_FILTER_INVALID": "valueWrong", "MEMO_VALUE_INVALID": "valueWrong",
    ]

    private func tell(_ error: any Error, _ known: [String: String], _ other: String) {
        let code = (error as? HubError)?.code ?? (error is URLError ? "NETWORK" : "")
        toasts.fail(words("automation.\(known[code] ?? other)"))
    }

    /// `nil` when it did not work. The user is told why.
    private func ask<Answer>(_ request: () async throws -> Answer) async -> Answer? {
        do { return try await request() } catch {
            tell(error, Self.refusals, "failed")
            return nil
        }
    }

    /// `pageId` is for a button in the text of a memo, and `sourceId` for everything else.
    func add(pageId: String?, sourceId: String?, name: String, trigger: AutomationTrigger, actions: [AutomationAction]) async -> Automation? {
        await ask { try await room.add(pageId: pageId, sourceId: sourceId, name: name, trigger: trigger, actions: actions) }
    }

    func change(_ id: String, _ changes: [String: JSON]) async -> Automation? { await ask { try await room.change(id, changes) } }

    func remove(_ automation: Automation) async { _ = await ask { try await room.remove(automation) } }

    // MARK: - Pressing

    /// Does what a button says. The hub does its part, and what needs a screen happens here: asking, opening and writing into the text.
    func press(_ automationId: String, of pageId: String, rowId: String? = nil, at place: ButtonPlace? = nil) {
        let key = AutomationRoom.key(automationId, rowId: rowId)
        guard room.begin(key) else { return }
        Task {
            defer { room.end(key) }
            do {
                guard let automation = try await room.read(pageId).first(where: { $0.id == automationId }) else { return toasts.fail(words("automation.gone")) }
                if automation.actions.isEmpty { return toasts.show(words("automation.nothingYet")) }
                for question in automation.questions { guard await confirm(question) else { return } }
                try await carryOut(automation, of: pageId, rowId: rowId, at: place)
            } catch {
                room.forget(pageId)
                tell(error, Self.troubles, "runFailed")
            }
        }
    }

    private func confirm(_ text: String) async -> Bool {
        await withCheckedContinuation { navigator.dialog = .question(PressQuestion(text, $0)) }
    }

    private func carryOut(_ automation: Automation, of pageId: String, rowId: String?, at place: ButtonPlace?) async throws {
        // The hub works on what it knows, so what was just written goes there first.
        try await session.store.sendEverything()
        try await session.hub.runAutomation(automation.id, rowId: rowId)
        for address in automation.addresses { open(address) }
        for action in rowId == nil ? automation.insertions : [] {
            try await session.hub.insert(markdown: action.markdown, into: pageId, at: position(action.place, place))
        }
        await session.store.sync()
    }

    private func position(_ wanted: AutomationAction.Place, _ place: ButtonPlace?) -> JSON {
        switch wanted {
        case .start, .end: .string(wanted.rawValue)
        case .above: place?.formerId.map { ["after": .string($0)] } ?? "start"
        case .below: place?.blockId.map { ["after": .string($0)] } ?? "end"
        }
    }

    private func open(_ written: String) {
        guard let address = BodyLink.read(written.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            return toasts.fail(words("automation.openWrong", ["address": .text(written)]))
        }
        if let route = MemoRoute(address: address) { navigator.open(route) } else if let url = URL(string: address), url.scheme != nil { openURL(url) } else {
            toasts.fail(words("automation.openWrong", ["address": .text(written)]))
        }
    }
}

@propertyWrapper struct AutomationTools: DynamicProperty {
    @Environment(MemoSession.self) private var session
    @Environment(Navigator.self) private var navigator
    @Environment(Toasts.self) private var toasts
    @Environment(\.openURL) private var openURL
    @Environment(\.words) private var words

    var wrappedValue: AutomationCommands { AutomationCommands(session: session, navigator: navigator, toasts: toasts, words: words, openURL: openURL) }
}

/// The button that a row has in a property. A press works on this row.
struct RowButton: View {
    let page: MemoPage
    let property: MemoProperty
    var isDisabled = false
    @AutomationTools private var tools
    @Environment(MemoStore.self) private var store

    var body: some View {
        if let id = property.automationId, let databaseId = page.sourceId.flatMap({ store.sources[$0] })?.databaseId {
            BoxButton(
                tools.room[databaseId]?.first { $0.id == id }?.name ?? property.name, look: .outline, size: .xs,
                isBusy: tools.room.running.contains(AutomationRoom.key(id, rowId: page.id))
            ) { tools.press(id, of: databaseId, rowId: page.id) }
            .disabled(isDisabled || page.isTemplate)
            .task(id: databaseId) { _ = try? await tools.room.read(databaseId) }
        }
    }
}

extension MemoProperty {
    /// What a press on the button of this property does.
    var automationId: String? { type == .button ? config["automationId"].string : nil }
}
