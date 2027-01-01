import MemoKit
import SwiftUI
import UniformTypeIdentifiers

private struct PasswordDraft: Equatable {
    static let minLength = 10
    static let maxHint = 200

    var password = ""
    var again = ""
    var hint = ""

    var isShort: Bool { !again.isEmpty && password.count < Self.minLength }
    var isOther: Bool { !again.isEmpty && !password.hasPrefix(again) }
    var isGivenAway: Bool { !password.isEmpty && hint.contains(password) }
    var isReady: Bool { password.count >= Self.minLength && password == again && !hint.contains(password) }
    var trimmedHint: String { String(hint.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Self.maxHint)) }
}

/// A password that was typed twice, and a hint that must not give it away.
private struct NewPasswordFields: View {
    @Binding var draft: PasswordDraft
    @Environment(\.words) private var words

    var body: some View {
        let least = ["count": WordValue.count(PasswordDraft.minLength)]
        FormField(words("lock.newPassword"), hint: words("lock.passwordRule", least), error: draft.isShort ? words("lock.passwordShort", least) : nil) {
            PasswordBox(label: words("lock.newPassword"), text: $draft.password, hasError: draft.isShort)
        }
        FormField(words("lock.passwordAgain"), error: draft.isOther ? words("lock.passwordOther") : nil) {
            PasswordBox(label: words("lock.passwordAgain"), text: $draft.again, hasError: draft.isOther)
        }
        FormField(words("lock.hint"), hint: words("lock.hintRule"), error: draft.isGivenAway ? words("lock.hintIsPassword") : nil) {
            TextBox(label: words("lock.hint"), text: $draft.hint, hasError: draft.isGivenAway)
        }
    }
}

/// What is lost when a memo is locked, said before it happens.
private struct LockNotices: View {
    @Environment(\.words) private var words

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(["history", "search", "backup"], id: \.self) { loss in
                HStack(alignment: .top, spacing: 8) {
                    Rectangle().fill(.mutedInk).frame(width: 3, height: 3).padding(.top, 8)
                    Text(verbatim: words("lock.loses.\(loss)")).text(.xs, lineHeight: 19.5).foregroundStyle(.ink)
                }
            }
        }
    }
}

/// Asks for a new password and then shows the recovery key. Nothing is locked before the user says that the key is in a safe place.
private struct NewVaultDialog<Notices: View>: View {
    let title: String
    let description: String
    let isReset: Bool
    /// How far the files of a memo are, in percent.
    var percent: Int?
    /// Does what comes after the password was kept. Returns whether the dialog goes.
    let onReady: () async -> Bool
    @ViewBuilder let notices: () -> Notices
    @State private var draft = PasswordDraft()
    @State private var prepared: Vault.Prepared?
    @State private var isKept = false
    @LockTools private var tools
    @Environment(MemoStore.self) private var store
    @Environment(Toasts.self) private var toasts
    @Environment(\.words) private var words

    var body: some View {
        if let prepared { recovery(prepared) } else {
            SubmitDialog(title: title, description: description, submitLabel: words("lock.next"), canSubmit: draft.isReady) {
                do { self.prepared = try await store.vault.prepare(password: draft.password, hint: draft.trimmedHint, isReset: isReset) } catch {
                    tools.showTrouble(withPassword: error)
                }
                return false
            } content: {
                VStack(alignment: .leading, spacing: 20) {
                    notices()
                    NewPasswordFields(draft: $draft)
                }
                .padding(16)
            }
        }
    }

    private func recovery(_ prepared: Vault.Prepared) -> some View {
        SubmitDialog(title: title, description: description, submitLabel: words("lock.finish"), canSubmit: isKept) {
            do { try await store.vault.commit(prepared) } catch {
                tools.showTrouble(withPassword: error)
                return false
            }
            return await onReady()
        } content: {
            VStack(alignment: .leading, spacing: 16) {
                Text(verbatim: words("lock.recoveryDescription")).text(.xs, lineHeight: 19.5).foregroundStyle(.ink)
                Text(verbatim: prepared.recoveryCode).text(.xs, .regular, .mono, lineHeight: 20).foregroundStyle(.ink).textSelection(.enabled).padding(.horizontal, 10)
                    .padding(.vertical, 8).frame(maxWidth: .infinity, alignment: .leading).background(.muted.faded(0.4))
                    .overlay { Rectangle().strokeBorder(.border).allowsHitTesting(false) }.accessibilityLabel(words("lock.recoveryCode"))
                HStack(spacing: 8) {
                    BoxButton(words("lock.codeCopy"), look: .outline, size: .sm) {
                        Clipboard.copy(prepared.recoveryCode)
                        toasts.show(Toast(text: words("lock.codeCopied"), kind: .success))
                    }
                    BoxButton(words("lock.codeDownload"), look: .outline, size: .sm) { save(prepared.recoveryCode) }
                }
                HStack(alignment: .top, spacing: 10) {
                    Checkbox(label: words("lock.codeKept"), isOn: isKept) { isKept = $0 }
                    Text(verbatim: words("lock.codeKept")).text(.xs, lineHeight: 16).foregroundStyle(.ink)
                }
                if let percent { FileProgress(label: words("lock.encryptingFiles"), percent: percent) }
            }
            .padding(16)
        }
    }

    private func save(_ code: String) {
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).txt")
        do {
            try Data("\(code)\n".utf8).write(to: url)
            defer { try? FileManager.default.removeItem(at: url) }
            try FileSaver.save(url, "\(words("lock.recoveryCode")).txt")
        } catch {
            toasts.fail(words("fileDownloadFailed"))
        }
    }
}

private struct FileProgress: View {
    let label: String
    let percent: Int
    var body: some View { LabeledProgress(label: label, value: Double(percent), total: 100, text: "\(percent)%") }
}

/// Locks a memo. The first time it asks for a password, and later only when the locked memos are closed.
struct LockDialog: View {
    let page: MemoPage
    @State private var password = ""
    @State private var isWrong = false
    @State private var percent: Int?
    /// Stays when the new password is there, because the memo is locked in the same step.
    @State private var isFirst: Bool?
    @LockTools private var tools
    @Environment(MemoStore.self) private var store
    @Environment(\.words) private var words

    var body: some View {
        VaultGate { keys in
            Group {
                if isFirst ?? (store.vault.current == nil) {
                    NewVaultDialog(title: words("lock.put"), description: words.name(of: page), isReset: false, percent: percent) {
                        _ = await tools.lock(page) { percent = $0 }
                        return true
                    } notices: {
                        LockNotices()
                    }
                } else {
                    form(keys.first(where: \.isCurrent))
                }
            }
            .onAppear { isFirst = store.vault.current == nil }
        }
    }

    private func form(_ current: VaultKey?) -> some View {
        let isOpen = store.vault.canLock
        return SubmitDialog(title: words("lock.put"), description: words.name(of: page), submitLabel: words("lock.submit"), canSubmit: isOpen || !password.isEmpty) {
            if !isOpen { _ = await store.vault.open(password: password) }
            guard store.vault.canLock else {
                isWrong = true
                return false
            }
            return await tools.lock(page) { percent = $0 }
        } content: {
            VStack(alignment: .leading, spacing: 20) {
                LockNotices()
                if !isOpen {
                    FormField(words("lock.password"), error: isWrong ? words("lock.wrongPassword") : nil) {
                        PasswordBox(label: words("lock.password"), text: $password, hasError: isWrong)
                    }
                    if isWrong, let hint = current?.hint {
                        Text(verbatim: words("lock.hintIs", ["hint": .text(hint)])).text(.xs, lineHeight: 19.5).foregroundStyle(.mutedInk)
                    }
                }
                if let percent { FileProgress(label: words("lock.encryptingFiles"), percent: percent) }
            }
            .padding(16)
        }
        .onChange(of: password) { isWrong = false }
    }
}

/// Makes a locked memo one that the hub can read again. The memo is open when this is asked.
struct RemoveLockDialog: View {
    let page: MemoPage
    @State private var percent: Int?
    @LockTools private var tools
    @Environment(\.words) private var words

    var body: some View {
        SubmitDialog(title: words("lock.removeTitle", ["name": .text(words.name(of: page))]), description: words("lock.removeDescription"), submitLabel: words("lock.remove")) {
            await tools.removeLock(page) { percent = $0 }
        } content: {
            if let percent { FileProgress(label: words("lock.decryptingFiles"), percent: percent).padding(16) }
        }
    }
}

/// Changes the password of all locked memos at once, for whoever has the old one or the recovery key.
struct ChangeLockPasswordDialog: View {
    @State private var isCode = false
    @State private var secret = ""
    @State private var isWrong = false
    @State private var draft = PasswordDraft()
    @LockTools private var tools
    @Environment(MemoStore.self) private var store
    @Environment(Toasts.self) private var toasts
    @Environment(\.words) private var words

    var body: some View {
        let label = words(isCode ? "lock.recoveryCode" : "lock.nowPassword")
        SubmitDialog(
            title: words("lock.change"), description: words("lock.changeDescription"), submitLabel: words("lock.changeSubmit"), canSubmit: !secret.isEmpty && draft.isReady
        ) {
            do {
                let isDone = try await store.vault.changePassword(secret, isRecoveryCode: isCode, to: draft.password, hint: draft.trimmedHint)
                isWrong = !isDone
                if isDone { toasts.show(Toast(text: words("lock.passwordChanged"), kind: .success)) }
                return isDone
            } catch {
                tools.showTrouble(withPassword: error)
                return false
            }
        } content: {
            VStack(alignment: .leading, spacing: 20) {
                Segments(
                    label: words("lock.proof"), options: [(false, .text(words("lock.nowPassword"))), (true, .text(words("lock.recoveryCode")))], value: isCode, fillsWidth: true
                ) { (isCode, secret) = ($0, "") }
                FormField(label, error: isWrong ? words(isCode ? "lock.wrongCode" : "lock.wrongPassword") : nil) {
                    if isCode { TextBox(label: label, text: $secret, hasError: isWrong) } else { PasswordBox(label: label, text: $secret, hasError: isWrong) }
                }
                NewPasswordFields(draft: $draft)
            }
            .padding(16)
        }
        .onChange(of: secret) { isWrong = false }
    }
}

/// Begins with another password when the old one and the recovery key are gone. What is locked already stays with the old one.
struct ResetLockDialog: View {
    @Environment(Toasts.self) private var toasts
    @Environment(\.words) private var words

    var body: some View {
        NewVaultDialog(title: words("lock.reset"), description: words("lock.resetDescription"), isReset: true) {
            toasts.show(Toast(text: words("lock.passwordChanged"), kind: .success))
            return true
        } notices: {
            NoticeBox(words("lock.resetNotice"))
        }
    }
}

/// Deletes locked memos for whoever can open them.
struct RemoveLockedDialog: View {
    let chosen: [MemoPage]
    @Commands private var commands
    @Environment(MemoStore.self) private var store
    @Environment(\.dismissFloating) private var dismiss
    @Environment(\.words) private var words

    var body: some View {
        let closed = store.vault.listClosed(chosen, in: store.pages).first
        DialogFrame(words("lock.deleteTitle"), description: (closed.map { "\(words.name(of: $0)) · " } ?? "") + words("lock.deleteDescription")) {
            Group {
                if let closed, let encryption = closed.encryption {
                    // Some may have been locked with an earlier password, which is asked for next.
                    UnlockForm(encryption: encryption) {
                        guard store.vault.listClosed(chosen, in: store.pages).isEmpty else { return }
                        dismiss()
                        commands.remove(chosen)
                    }
                    .id(encryption.keyId)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
        } footer: {
            BoxButton(words("cancel"), look: .outline, action: dismiss)
        }
    }
}

/// What the user can do with the password of the locked memos.
struct LockSettings: View {
    @Environment(MemoSession.self) private var session
    @Environment(MemoStore.self) private var store
    @Environment(Navigator.self) private var navigator
    @Environment(Toasts.self) private var toasts
    @Environment(\.words) private var words

    var body: some View {
        VaultGate { keys in
            if keys.contains(where: \.isCurrent) { settings } else { EmptyBox(words("settingsPage.noLock"), description: words("lock.none"), icon: .lock) }
        }
    }

    private var settings: some View {
        VStack(spacing: 0) {
            Text(verbatim: "\(words("lock.settingsDescription")) \(words("lock.count", ["count": .count(store.pages.values.count(where: \.isLocked))]))")
                .text(.xs, lineHeight: 19.5).foregroundStyle(.mutedInk).padding(.horizontal, Hand.side).padding(.vertical, 12).frame(maxWidth: .infinity, alignment: .leading)
            Hairline()
            SettingsLine(words("lock.change"), hint: words("lock.changeHint")) { start { navigator.dialog = .changeLockPassword } }
            SettingsLine(words("lock.reset"), hint: words("lock.resetHint")) { start { navigator.dialog = .resetLock } }
            if let kind = KeyGuard.kind {
                SettingSwitch(words("app.lock.with", ["name": .text(kind.name)]), hint: words("app.lock.withHint", ["name": .text(kind.name)]), isOn: session.keyGuard.isOn, onChange: setGuard)
            }
        }
    }

    private func start(_ action: @escaping () -> Void) -> some View { BoxButton(words("settingsPage.start"), look: .outline, size: .sm, action: action) }

    /// The keys can only be kept while they are open.
    private func setGuard(_ isOn: Bool) {
        guard isOn else { return session.keyGuard.forget() }
        guard store.vault.canLock else { return toasts.show(words("app.lock.openFirst")) }
        if !session.keyGuard.keep(store.vault.exportKeys()) { toasts.fail(words("app.lock.withFailed")) }
    }
}
