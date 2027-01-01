import MemoKit
import SwiftUI

/// Reads the wrapped keys of the locked memos when they are first needed. `keyId` is one that has to be among them.
struct VaultGate<Content: View>: View {
    var keyId: String?
    @ViewBuilder let content: ([VaultKey]) -> Content
    @State private var isFailed = false
    @State private var round = 0
    @Environment(MemoStore.self) private var store
    @Environment(\.words) private var words

    private var keys: [VaultKey]? { store.vault.keys.flatMap { keys in keyId == nil || keys.contains { $0.id == keyId } ? keys : nil } }

    var body: some View {
        Group {
            if let keys { content(keys) } else if isFailed {
                EmptyBox(words("lock.keysMissingTitle"), description: words("lock.keysMissingDescription")) {
                    BoxButton(words("retry"), icon: .rotateCw, look: .outline) { round += 1 }
                }
            } else {
                RowSkeleton(count: 2)
            }
        }
        .task(id: round) {
            isFailed = false
            guard keys == nil else { return }
            try? await store.vault.load()
            isFailed = keys == nil
        }
    }
}

/// A password that can be made readable.
struct PasswordBox: View {
    let label: String
    @Binding var text: String
    var hasError = false
    var onSubmit: () -> Void = {}
    @State private var isShown = false
    @Environment(\.words) private var words

    var body: some View {
        HStack(spacing: 6) {
            TextBox(label: label, text: $text, isSecret: !isShown, hasError: hasError, onSubmit: onSubmit)
            IconButton(words(isShown ? "lock.hidePassword" : "lock.showPassword"), isShown ? .eyeOff : .eye) { isShown.toggle() }
        }
    }
}

/// Stands in the place of a locked text. The password, or the recovery key, opens all locked memos of the app.
struct UnlockForm: View {
    let encryption: PageEncryption
    /// Runs once the memo is open.
    var onOpen: () -> Void = {}
    @State private var secret = ""
    @State private var error: String?
    @State private var isRecovery = false
    @State private var isPending = false
    @Environment(MemoSession.self) private var session
    @Environment(MemoStore.self) private var store
    @Environment(Toasts.self) private var toasts
    @Environment(\.words) private var words

    var body: some View {
        VaultGate(keyId: encryption.keyId) { keys in form(keys.first { $0.id == encryption.keyId }) }.frame(maxWidth: 448, alignment: .leading)
    }

    private func form(_ key: VaultKey?) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top, spacing: 10) {
                Icon(.lock, size: 16).foregroundStyle(.mutedInk).padding(.top, 2)
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: words("lock.title")).text(.sm, .semibold, lineHeight: 20).foregroundStyle(.ink)
                    Text(verbatim: words(key?.isCurrent == false ? "lock.formerDescription" : "app.lock.description")).text(.xs, lineHeight: 19.5).foregroundStyle(.mutedInk)
                }
            }
            FormField(words(isRecovery ? "lock.recoveryCode" : "lock.password"), hint: isRecovery ? words("lock.recoveryHint") : nil, error: error) {
                if isRecovery { TextBox(label: words("lock.recoveryCode"), text: $secret, hasError: error != nil, onSubmit: open) } else {
                    PasswordBox(label: words("lock.password"), text: $secret, hasError: error != nil, onSubmit: open)
                }
            }
            if !isRecovery, error != nil, let hint = key?.hint {
                Text(verbatim: words("lock.hintIs", ["hint": .text(hint)])).text(.xs, lineHeight: 19.5).foregroundStyle(.mutedInk)
            }
            HStack(spacing: 8) {
                BoxButton(words(isRecovery ? "lock.withPassword" : "lock.withCode"), look: .ghost, size: .sm) { (isRecovery, secret, error) = (!isRecovery, "", nil) }.disabled(isPending)
                Spacer(minLength: 0)
                if session.keyGuard.isOn, let kind = KeyGuard.kind {
                    BoxButton(words("app.lock.with", ["name": .text(kind.name)]), icon: kind.icon, look: .outline, size: .sm) { Task { await openWithBody() } }.disabled(isPending)
                }
                BoxButton(words("lock.open"), size: .sm, isBusy: isPending, action: open).disabled(secret.isEmpty)
            }
        }
        .padding(16)
        .background(.card)
        .overlay { Rectangle().strokeBorder(.border).allowsHitTesting(false) }
        .onChange(of: secret) { error = nil }
        .task { if session.keyGuard.asksByItself { await openWithBody() } }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(words("lock.title"))
    }

    /// The finger or the face of the user.
    private func openWithBody() async {
        isPending = true
        defer { isPending = false }
        guard let keys = await session.keyGuard.read(reason: words("app.lock.reason")) else { return }
        store.vault.open(keys: keys)
        if store.vault.isOpen(encryption) { onOpen() } else { error = words("lock.otherPassword") }
    }

    private func open() {
        guard !secret.isEmpty, !isPending else { return }
        isPending = true
        Task {
            let hasOpened = await isRecovery ? store.vault.recover(secret) : store.vault.open(password: secret)
            isPending = false
            guard store.vault.isOpen(encryption) else {
                return error = words(hasOpened ? "lock.otherPassword" : isRecovery ? "lock.wrongCode" : "lock.wrongPassword")
            }
            if isRecovery { toasts.show(Toast(text: words("lock.recovered"), kind: .success)) }
            secret = ""
            onOpen()
        }
    }
}
