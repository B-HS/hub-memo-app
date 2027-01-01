import MemoKit
import SwiftUI

#if os(iOS)
    import UIKit.UIGestureRecognizerSubclass
#endif

/// Locks memos and takes their locks away. Both encrypt or decrypt on this device and need a connection.
struct LockCommands {
    let store: MemoStore
    let toasts: Toasts
    let words: Words

    /// Why a memo cannot be locked, as far as this device knows.
    func obstacle(of page: MemoPage) -> String? {
        if store.pages.isShared(page) { return words("lock.isShared") }
        if !page.tags.isEmpty { return words("lock.hasTags") }
        if page.isPublished { return words("lock.isPublished") }
        if page.isTemplate { return words("lock.isTemplate") }
        return page.isReadOnly ? words("lock.isReadOnly") : nil
    }

    private func trouble(with error: any Error, _ fallback: String) -> String {
        if store.connection != .online { return words("lock.needsConnection") }
        return switch (error as? HubError)?.code {
        case "NETWORK", MemoStore.lockUnsentCode: words("lock.needsConnection")
        case "MEMO_CANNOT_LOCK": words("lock.isShown")
        case "MEMO_PAGE_READ_ONLY": words("lock.isReadOnly")
        case "MEMO_DOCUMENT_TOO_LARGE": words("bodyRefusedLarge")
        case MemoStore.lockTooLargeCode: words("lock.fileTooLarge")
        default: words(fallback)
        }
    }

    private func run(_ fallback: String, _ done: String, _ work: () async throws -> Void) async -> Bool {
        do {
            try await store.sendEverything()
            try await work()
            toasts.show(Toast(text: words(done), kind: .success))
            return true
        } catch {
            toasts.fail(trouble(with: error, fallback))
            return false
        }
    }

    func lock(_ page: MemoPage, _ onProgress: (Int) -> Void) async -> Bool {
        await run("lock.failed", "lock.done") { try await store.lock(page.id, onProgress: onProgress) }
    }

    func removeLock(_ page: MemoPage, _ onProgress: (Int) -> Void) async -> Bool {
        await run("lock.removeFailed", "lock.removed") { try await store.unlock(page.id, onProgress: onProgress) }
    }

    /// Says why the password was not kept.
    func showTrouble(withPassword error: any Error) {
        let text =
            switch (error as? HubError)?.code {
            case "NETWORK": words("lock.needsConnection")
            case "MEMO_SIGN_IN_AGAIN": words("lock.signInAgain")
            case "MEMO_VAULT_EXISTS", "MEMO_VAULT_NOT_FOUND", "MEMO_CONFLICT": words("lock.changedElsewhere")
            default: words("lock.passwordFailed")
            }
        toasts.fail(text)
    }
}

@propertyWrapper struct LockTools: DynamicProperty {
    @Environment(MemoStore.self) private var store
    @Environment(Toasts.self) private var toasts
    @Environment(\.words) private var words

    var wrappedValue: LockCommands { LockCommands(store: store, toasts: toasts, words: words) }
}

extension MemoCommands {
    /// The memo is open when its lock can go.
    func lockActions(_ page: MemoPage) -> [MenuAction] {
        guard page.isOwn, page.isMemo, page.trashedAt == nil else { return [] }
        if page.isLocked {
            guard store.vault.isOpen(page.encryption) else { return [] }
            return [MenuAction("lock", words("lock.remove"), .lockOpen) { navigator.dialog = .removeLock(page) }]
        }
        return [
            MenuAction("lock", words("lock.put"), .lock) {
                if let obstacle = LockCommands(store: store, toasts: toasts, words: words).obstacle(of: page) { toasts.fail(obstacle) } else { navigator.dialog = .lock(page) }
            }
        ]
    }

    /// Whoever cannot open a locked memo cannot delete it either.
    func removeAsking(_ chosen: [MemoPage]) {
        if store.vault.listClosed(chosen, in: store.pages).isEmpty { remove(chosen) } else { navigator.dialog = .removeLocked(chosen) }
    }
}

/// Closes the locked memos when nobody has touched the app for some minutes. A device that has slept in the meantime closes them when it wakes.
final class IdleWatch {
    #if os(macOS)
        private static let patience = 480.0
    #else
        private static var patience: Double { UIDevice.current.userInterfaceIdiom == .phone ? 180 : 480 }
    #endif

    private var since = Date()
    private var timer: Task<Void, Never>?
    private let signs = SignsOfLife()
    private let onIdle: () -> Void

    init(onIdle: @escaping () -> Void) { self.onIdle = onIdle }

    private var left: Double { Self.patience + since.timeIntervalSinceNow }

    func start() {
        since = Date()
        signs.start { [weak self] in
            guard let self else { return }
            if left <= 0 { check() } else { since = Date() }
        }
        check()
    }

    func stop() {
        timer?.cancel()
        timer = nil
        signs.stop()
    }

    func check() {
        timer?.cancel()
        guard left > 0 else {
            stop()
            return onIdle()
        }
        timer = Task { [weak self, left] in
            try? await Task.sleep(for: .seconds(left))
            if !Task.isCancelled { self?.check() }
        }
    }
}

/// Tells when somebody uses the app.
private final class SignsOfLife: NSObject {
    private var onSign: () -> Void = {}

    #if os(macOS)
        private var monitor: Any?

        func start(_ onSign: @escaping () -> Void) {
            stop()
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .keyDown, .scrollWheel]) { event in
                onSign()
                return event
            }
        }

        func stop() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }
    #else
        private var recognizers: [UIGestureRecognizer] = []

        func start(_ onSign: @escaping () -> Void) {
            stop()
            self.onSign = onSign
            for window in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).flatMap(\.windows) {
                let recognizer = TouchWatcher(target: nil, action: nil)
                recognizer.onTouch = onSign
                recognizer.cancelsTouchesInView = false
                recognizer.delaysTouchesEnded = false
                window.addGestureRecognizer(recognizer)
                recognizers.append(recognizer)
            }
            NotificationCenter.default.addObserver(self, selector: #selector(handleTyping), name: UITextView.textDidChangeNotification, object: nil)
        }

        func stop() {
            for recognizer in recognizers { recognizer.view?.removeGestureRecognizer(recognizer) }
            recognizers = []
            NotificationCenter.default.removeObserver(self)
        }

        @objc private func handleTyping() { onSign() }

        /// Sees every touch and never takes one.
        private final class TouchWatcher: UIGestureRecognizer {
            var onTouch: () -> Void = {}

            override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
                onTouch()
                state = .failed
            }

            override func canPrevent(_ other: UIGestureRecognizer) -> Bool { false }
            override func canBePrevented(by other: UIGestureRecognizer) -> Bool { false }
        }
    #endif
}

/// Guards the locked memos that are open in a window.
struct LockWatch: ViewModifier {
    @State private var idle: IdleWatch?
    @Environment(MemoSession.self) private var session
    @Environment(MemoStore.self) private var store
    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        let isOpen = !store.vault.openIds.isEmpty
        content
            #if os(iOS)
                // The system takes a picture of the app when the user leaves it.
                .overlay { if isOpen, scenePhase != .active { Rectangle().fill(Tone.background).ignoresSafeArea().overlay { Icon(.lock, size: 24).foregroundStyle(.mutedInk) } } }
            #endif
            .onChange(of: store.vault.openIds, initial: true) { _, openIds in
                idle?.stop()
                idle = nil
                guard !openIds.isEmpty else { return }
                session.keyGuard.handleOpen()
                if session.keyGuard.isOn { session.keyGuard.keep(store.vault.exportKeys()) }
                let watch = IdleWatch { [store] in Task { await store.closeVault() } }
                watch.start()
                idle = watch
            }
            .onChange(of: scenePhase) { if scenePhase == .active { idle?.check() } }
            .onDisappear { idle?.stop() }
    }
}
