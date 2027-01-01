import MemoKit
import SwiftUI

/// What the user can do with webhooks. Each says whether it worked.
struct WebhookCommands {
    let room: WebhookRoom
    let toasts: Toasts
    let words: Words

    private static let refusals = ["MEMO_LIMIT_REACHED": "webhookLimit", "VALIDATION_ERROR": "webhookRefused", "MEMO_WEBHOOK_NOT_FOUND": "webhookGone"]

    func run<Answer>(_ request: () async throws -> Answer) async -> Answer? {
        do { return try await request() } catch {
            toasts.fail(words(Self.refusals[(error as? HubError)?.code ?? ""] ?? "webhookFailed"))
            return nil
        }
    }

    /// Says what came back.
    func send(_ request: () async throws -> WebhookDelivery) async -> Bool {
        guard let delivery = await run(request) else { return false }
        if delivery.status == .delivered {
            toasts.show(
                Toast(text: words("webhookArrived", ["status": .count(delivery.responseStatus ?? 0), "duration": .count(delivery.durationMs ?? 0)]), kind: .success))
        } else {
            toasts.fail(delivery.responseStatus.map { words("webhookNotArrived", ["status": .count($0)]) } ?? words("webhookNoAnswer"))
        }
        return true
    }
}

@propertyWrapper struct WebhookTools: DynamicProperty {
    @Environment(MemoSession.self) private var session
    @Environment(Toasts.self) private var toasts
    @Environment(\.words) private var words

    var wrappedValue: WebhookCommands { WebhookCommands(room: session.webhooks, toasts: toasts, words: words) }
}

/// The addresses that hear of what happens to the memos, as a part of the settings.
struct WebhooksPane: View {
    @State private var hasFailed = false
    @WebhookTools private var tools
    @Environment(Navigator.self) private var navigator
    @Environment(\.shellWidth) private var width
    @Environment(\.words) private var words

    private func read() async {
        hasFailed = false
        do { try await tools.room.read() } catch { if !Task.isCancelled { hasFailed = true } }
    }

    var body: some View {
        let webhooks = tools.room.all
        MemoPane(title: words("webhooks")) {
            if !width.hasList { BarIconButton(words("settingsPage.back"), .chevronLeft, line: .trailing) { navigator.goUp(to: .settings(nil, webhookId: nil)) } }
        } trail: {
        } end: {
        } status: {
            PaneStatus(text: webhooks.map { words("countItem", ["count": .count($0.count)]) })
        } actions: {
            BarButton(words("webhookCreate"), icon: .plus, look: .strong, line: .none) { navigator.dialog = .webhook(nil) }
        } content: {
            if let webhooks, !webhooks.isEmpty {
                ThinScroll { VStack(spacing: 0) { ForEach(webhooks, content: line) } }
            } else {
                VStack(spacing: 0) {
                    if webhooks != nil {
                        EmptyBox(words("webhooksEmptyTitle"), description: words("webhooksEmptyDescription"), icon: .webhook)
                    } else if hasFailed {
                        EmptyBox(words("webhooksFailed"), icon: .cloudOff) { BoxButton(words("retry"), icon: .rotateCw, look: .outline) { Task { await read() } } }
                    } else {
                        RowSkeleton(count: 4)
                    }
                    Spacer(minLength: 0)
                }
            }
        }
        .task { await read() }
    }

    private func line(_ webhook: Webhook) -> some View {
        let isFailing = webhook.isActive && webhook.failingSince != nil
        return ListLine(webhook.name, description: URL(string: webhook.url)?.host ?? webhook.url) {
            navigator.open(.settings(.webhooks, webhookId: webhook.id))
        } leading: {
        } trailing: {
            Text(verbatim: words(!webhook.isActive ? "webhookOff" : isFailing ? "webhookFailing" : "webhookOn")).text(.xxs).foregroundStyle(isFailing ? Tone.destructive : .mutedInk)
        }
    }
}

/// One webhook with what was sent to it.
struct WebhookPane: View {
    let webhookId: String
    @State private var isTesting = false
    @State private var hasFailed = false
    @State private var sentCount = 0
    @WebhookTools private var tools
    @Environment(MemoStore.self) private var store
    @Environment(Navigator.self) private var navigator
    @Environment(\.words) private var words

    var body: some View {
        let webhook = tools.room[webhookId]
        MemoPane(title: webhook?.name) {
            BarIconButton(words("backToList"), .chevronLeft, line: .trailing) { navigator.goUp(to: .settings(.webhooks, webhookId: nil)) }
        } trail: {
        } end: {
            if let webhook {
                BarMenu(words("more"), .ellipsis) { MenuRows(actions: actions(webhook)) }
                BarButton(words("webhookTest"), icon: .send, isBusy: isTesting) {
                    isTesting = true
                    Task {
                        if await tools.send({ try await tools.room.test(webhook.id) }) { sentCount += 1 }
                        isTesting = false
                    }
                }
            }
        } status: {
            PaneStatus(text: nil)
        } actions: {
        } content: {
            if let webhook {
                ThinScroll {
                    VStack(spacing: 0) {
                        SettingSwitch(
                            words("webhookActive"),
                            hint: webhook.isActive ? webhook.failingSince.map { words("webhookFailingSince", ["time": .text(Moment.whole($0))]) } ?? words("webhookActiveHint") : words("webhookActiveHint"),
                            isOn: webhook.isActive
                        ) { isActive in Task { _ = await tools.run { try await tools.room.change(webhook.id, ["isActive": .bool(isActive)]) } } }
                        facts(webhook)
                        Deliveries(webhookId: webhook.id, sentCount: sentCount)
                    }
                }
            } else {
                VStack(spacing: 0) {
                    if tools.room.all != nil {
                        EmptyBox(words("webhookGone"), description: words("webhookGoneDescription"), icon: .webhook)
                    } else if hasFailed {
                        EmptyBox(words("webhooksFailed"), icon: .cloudOff)
                    } else {
                        RowSkeleton()
                    }
                    Spacer(minLength: 0)
                }
            }
        }
        .task {
            guard tools.room.all == nil else { return }
            do { try await tools.room.read() } catch { hasFailed = true }
        }
    }

    private func actions(_ webhook: Webhook) -> [MenuAction] {
        [
            MenuAction("edit", words("webhookEdit"), .pencilLine) { navigator.dialog = .webhook(webhook) },
            MenuAction("renew-secret", words("webhookSecretRenew"), .keyRound) { navigator.dialog = .renewWebhookSecret(webhook) },
            MenuAction("remove", words("remove"), .trash2, isDestructive: true) { navigator.dialog = .removeWebhook(webhook) },
        ]
    }

    private func facts(_ webhook: Webhook) -> some View {
        let scope = webhook.pageId.map { store.pages[$0].map(words.name(of:)) ?? words("webhookScopeGone") } ?? words("allMemos")
        let facts: [(name: String, value: String, isMono: Bool)] = [
            (words("webhookUrl"), webhook.url, true), (words("webhookEvents"), webhook.events.map(words.webhookEvent).joined(separator: ", "), false),
            (words("webhookScope"), scope, false), (words("webhookCreatedAt"), Moment.whole(webhook.createdAt), true),
        ]
        return VStack(spacing: 0) {
            ForEach(facts, id: \.name) { fact in
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(verbatim: fact.name).text(.xxs, lineHeight: 18).foregroundStyle(.mutedInk).frame(width: 80, alignment: .leading)
                    Text(verbatim: fact.value).text(.xs, .regular, fact.isMono ? .mono : .sans, lineHeight: 18).foregroundStyle(.ink).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.horizontal, Hand.side)
                .padding(.vertical, 8)
                Hairline()
            }
        }
    }
}

private struct Deliveries: View {
    let webhookId: String
    /// Changes when something was sent just now.
    let sentCount: Int
    @State private var filter = DeliveryFilter.all
    @State private var deliveries: [WebhookDelivery]?
    @State private var cursor: String?
    @State private var hasFailed = false
    @State private var isReading = false
    @WebhookTools private var tools
    @Environment(\.words) private var words

    private struct Asked: Hashable {
        var filter: DeliveryFilter
        var sentCount: Int
    }

    private func read(isMore: Bool = false) async {
        isReading = true
        defer { isReading = false }
        hasFailed = false
        do {
            let list = try await tools.room.readDeliveries(of: webhookId, filter, after: isMore ? cursor : nil)
            deliveries = (isMore ? deliveries ?? [] : []) + list.items
            cursor = list.nextCursor
        } catch { if !Task.isCancelled { hasFailed = true } }
    }

    var body: some View {
        VStack(spacing: 0) {
            SectionBar(words("deliveries")) {
                Text(verbatim: words("deliveriesDescription")).text(.xxs).foregroundStyle(.mutedInk).padding(.horizontal, Hand.side)
                BarIconButton(words("deliveriesRefresh"), .refreshCw) { Task { await read() } }.disabled(isReading)
            }
            FilterChips(
                label: words("deliveryFilter"), options: DeliveryFilter.allCases.map { ($0, words($0 == .all ? "fileKindAll" : "deliveryStatus.\($0.rawValue)")) }, value: filter
            ) { filter = $0 }
            if let deliveries {
                if deliveries.isEmpty, cursor == nil {
                    EmptyBox(words("deliveriesEmptyTitle"), description: words("deliveriesEmptyDescription"), icon: .send)
                } else {
                    LazyVStack(spacing: 0) {
                        ForEach(deliveries) { delivery in
                            DeliveryRow(delivery: delivery) { if await tools.send({ try await tools.room.sendAgain(delivery.id) }) { await read() } }
                        }
                        if cursor != nil { ListEnd(hasFailed: hasFailed) { await read(isMore: true) }.id(cursor) }
                    }
                }
            } else if hasFailed {
                EmptyBox(words("deliveriesFailed"), icon: .cloudOff) { BoxButton(words("retry"), icon: .rotateCw, look: .outline) { Task { await read() } } }
            } else {
                RowSkeleton(count: 6)
            }
        }
        .task(id: Asked(filter: filter, sentCount: sentCount)) { await read() }
        .onChange(of: filter) { deliveries = nil }
    }
}

/// What was sent to a webhook and what came back. It opens to show all of it.
private struct DeliveryRow: View {
    let delivery: WebhookDelivery
    let onSendAgain: () async -> Void
    @State private var isOpen = false
    @State private var isSending = false
    @Environment(\.shellWidth) private var width
    @Environment(\.words) private var words

    private var look: Badge.Look {
        switch delivery.status {
        case .waiting, .sending: .outline
        case .delivered: .plain
        case .failed: .destructive
        }
    }

    private var facts: String {
        ([words("deliveryAttempts", ["count": .count(delivery.attempts)])] + (delivery.durationMs.map { ["\($0)ms"] } ?? [])
            + (delivery.nextAt.map { [words("deliveryNext", ["time": .text(Moment.whole($0))])] } ?? [])).joined(separator: " · ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { isOpen.toggle() } label: {
                Hovering { isHovered in
                    HStack(spacing: 10) {
                        Icon(.chevronRight, size: 14).foregroundStyle(.mutedInk).rotationEffect(.degrees(isOpen ? 90 : 0))
                        Text(verbatim: words.webhookEvent(delivery.event)).text(.xs, .medium).foregroundStyle(.ink).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                        if let status = delivery.responseStatus { Text(verbatim: String(status)).text(.xxs, .regular, .mono).foregroundStyle(.mutedInk) }
                        Badge(text: words("deliveryStatus.\(delivery.status.rawValue)"), look: look)
                        if width != .phone { Text(verbatim: Moment.whole(delivery.createdAt)).text(.xxs, .regular, .mono).monospacedDigit().foregroundStyle(.mutedInk) }
                    }
                    .padding(.horizontal, Hand.side)
                    .frame(minHeight: 40)
                    .background(isHovered ? .muted.faded(0.6) : Tone.card)
                    .contentShape(.rect)
                }
            }
            .buttonStyle(.plain)
            .accessibilityValue(isOpen ? "1" : "0")
            if isOpen {
                Hairline()
                VStack(alignment: .leading, spacing: 10) {
                    Text(verbatim: facts).text(.xxs, lineHeight: 16).monospacedDigit().foregroundStyle(.mutedInk)
                    if let failure = delivery.failure { Text(verbatim: failure).text(.xxs, .regular, .mono, lineHeight: 16).foregroundStyle(.destructive) }
                    BoundedScroll(288) {
                        Text(verbatim: delivery.writtenPayload).text(.xxs, .regular, .mono, lineHeight: 16).foregroundStyle(.ink).textSelection(.enabled).padding(.horizontal, 12)
                            .padding(.vertical, 8).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .background(.card)
                    .overlay { Rectangle().strokeBorder(.border).allowsHitTesting(false) }
                    .accessibilityLabel(words("deliveryPayload"))
                    BoxButton(words("deliveryAgain"), icon: .rotateCw, look: .outline, size: .sm, isBusy: isSending) {
                        isSending = true
                        Task {
                            await onSendAgain()
                            isSending = false
                        }
                    }
                }
                .padding(.horizontal, Hand.side)
                .padding(.vertical, 12)
                .background(.muted.faded(0.2))
            }
            Hairline()
        }
    }
}
