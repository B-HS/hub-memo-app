import MemoKit
import SwiftUI

/// Adds a webhook or changes one. A new one shows its secret at the end.
struct WebhookDialog: View {
    private static let (maxName, maxAddress) = (100, 2048)

    let webhook: Webhook?
    @State private var name: String
    @State private var address: String
    @State private var events: [String]
    /// The folder that it is about. Empty for all memos.
    @State private var scope = ""
    @State private var secret: String?
    @WebhookTools private var tools
    @Environment(MemoStore.self) private var store
    @Environment(Navigator.self) private var navigator
    @Environment(\.words) private var words

    init(webhook: Webhook?) {
        self.webhook = webhook
        _name = State(initialValue: webhook?.name ?? "")
        _address = State(initialValue: webhook?.url ?? "")
        _events = State(initialValue: webhook?.events ?? Webhook.firstEvents)
    }

    private var saidName: String { String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Self.maxName)) }
    private var saidAddress: String { address.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        if let secret { SecretDialog(secret: secret) } else { form }
    }

    private var form: some View {
        let isWrong = !saidAddress.isEmpty && !Webhook.isAddress(saidAddress)
        return SubmitDialog(
            title: words(webhook == nil ? "webhookCreate" : "webhookEdit"), description: words("webhookDescription"), submitLabel: words(webhook == nil ? "webhookSubmit" : "webhookSave"),
            canSubmit: !saidName.isEmpty && !saidAddress.isEmpty && !isWrong && !events.isEmpty, onSubmit: save
        ) {
            VStack(alignment: .leading, spacing: 20) {
                FormField(words("webhookName")) { TextBox(label: words("webhookName"), text: $name) }
                FormField(words("webhookUrl"), hint: words("webhookUrlHint"), error: isWrong ? words("webhookRefused") : nil) {
                    TextBox(
                        label: words("webhookUrl"), text: Binding(get: { address }, set: { address = String($0.prefix(Self.maxAddress)) }), placeholder: "https://", hasError: isWrong)
                }
                FormField(words("webhookEvents")) {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 12, alignment: .leading), GridItem(.flexible(), alignment: .leading)], alignment: .leading, spacing: 10) {
                        ForEach(Webhook.events, id: \.event) { event in
                            let isOn = events.contains(event.event)
                            Button { events = isOn ? events.filter { $0 != event.event } : events + [event.event] } label: {
                                HStack(spacing: 8) {
                                    CheckMark(isOn: isOn)
                                    Text(verbatim: words.webhookEvent(event.event)).text(.xs).foregroundStyle(.ink)
                                }
                                .contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(isOn ? .isSelected : [])
                        }
                    }
                }
                if webhook == nil {
                    FormField(words("webhookScope"), hint: words("webhookScopeHint")) {
                        OptionBox(label: words("webhookScope"), options: [("", words("allMemos"))] + store.pages.folderChoices(words), value: scope) { scope = $0 }
                    }
                }
            }
            .padding(16)
        }
    }

    private func save() async -> Bool {
        if let webhook {
            return await tools.run {
                try await tools.room.change(webhook.id, ["name": .string(saidName), "url": .string(saidAddress), "events": .array(events.map(JSON.string))])
            } != nil
        }
        guard let added = await tools.run({ try await tools.room.add(name: saidName, url: saidAddress, events: events, pageId: scope.isEmpty ? nil : scope) }) else { return false }
        navigator.open(.settings(.webhooks, webhookId: added.webhook.id))
        secret = added.secret
        return false
    }
}

struct RenewSecretDialog: View {
    let webhook: Webhook
    @State private var secret: String?
    @WebhookTools private var tools
    @Environment(\.words) private var words

    var body: some View {
        if let secret { SecretDialog(secret: secret) } else {
            SubmitDialog(title: words("webhookSecretRenew"), description: words("webhookSecretRenewDescription"), submitLabel: words("webhookSecretRenewSubmit")) {
                secret = await tools.run { try await tools.room.renewSecret(of: webhook.id) }
                return false
            } content: {
                EmptyView()
            }
        }
    }
}

/// Shows a secret that nobody can read again. It asks before it closes when the user has not copied it.
private struct SecretDialog: View {
    let secret: String
    @State private var isCopied = false
    @State private var isAsking = false
    @Environment(Toasts.self) private var toasts
    @Environment(\.dismissFloating) private var dismiss
    @Environment(\.words) private var words

    var body: some View {
        let isLeaving = isAsking && !isCopied
        DialogFrame(words("webhookSecret"), description: words("webhookSecretDescription")) {
            VStack(alignment: .leading, spacing: 8) {
                Text(verbatim: secret).text(.xs, .regular, .mono, lineHeight: 20).foregroundStyle(.ink).textSelection(.enabled).padding(.horizontal, 10).padding(.vertical, 8)
                    .frame(maxWidth: .infinity, alignment: .leading).background(.muted.faded(0.4)).overlay { Rectangle().strokeBorder(.border).allowsHitTesting(false) }
                if isLeaving { Text(verbatim: words("webhookSecretNotCopied")).text(.xxs, lineHeight: 16).foregroundStyle(.destructive) }
            }
            .padding(16)
        } footer: {
            BoxButton(words(isLeaving ? "webhookSecretCloseAnyway" : "webhookSecretClose"), look: .ghost) { if isCopied || isAsking { dismiss() } else { isAsking = true } }
            BoxButton(words("webhookSecretCopy")) {
                Clipboard.copy(secret)
                isCopied = true
                toasts.show(Toast(text: words("webhookSecretCopied"), kind: .success))
            }
        }
    }
}
