import MemoKit
import SwiftUI

@main struct MemoApp: App {
    #if os(macOS)
        @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    #else
        @UIApplicationDelegateAdaptor private var delegate: AppDelegate
    #endif
    @State private var model: AppModel

    init() {
        _ = TextFace.areRegistered
        _model = State(initialValue: Sample.isAsked ? Sample.makeModel() : AppModel())
    }

    var body: some Scene {
        WindowGroup(id: "memo", for: MemoRoute.self) { $route in
            RootView(route: route ?? Sample.route ?? .home).environment(model)
        }
        .commands { MemoMenus() }
        #if os(macOS)
            .defaultSize(width: 1280, height: 820)
            .windowStyle(.hiddenTitleBar)
            .windowToolbarStyle(.unifiedCompact)
        #endif
    }
}

final class AppDelegate: NSObject {}

#if os(macOS)
    extension AppDelegate: NSApplicationDelegate {
        func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    }
#else
    extension AppDelegate: UIApplicationDelegate {}
#endif

/// Everything in one window.
struct RootView: View {
    let route: MemoRoute
    @Environment(AppModel.self) private var model

    var body: some View {
        Group {
            switch model.phase {
            case .launching: Color.clear
            case .signedOut: FloatingHost { LoginScreen() }
            case .signedIn(let session): SessionView(route: route).environment(session).environment(session.store).id(ObjectIdentifier(session))
            }
        }
        .environment(\.words, Words(model.language))
        .environment(\.locale, model.language.locale)
        .background { Rectangle().fill(Tone.background).ignoresSafeArea() }
        .preferredColorScheme(model.theme.scheme)
        .task { await model.launch() }
        #if DEBUG && os(macOS)
            .task { await Sample.takePicture() }
        #endif
    }
}

private struct SessionView: View {
    @State private var navigator: Navigator
    /// Whether the window has gone to the screen that the user wants first.
    @State private var hasBegun = false
    @Environment(MemoSession.self) private var session
    @Environment(MemoStore.self) private var store
    @Environment(\.scenePhase) private var scenePhase

    init(route: MemoRoute) { _navigator = State(initialValue: Navigator(route: route)) }

    var body: some View {
        FloatingHost { MemoShell() }
            .modifier(LockWatch())
            .environment(navigator)
            .onAppear {
                if let dialog = Sample.dialog { navigator.dialog = dialog }
                if let peek = Sample.peek { navigator.peek = peek }
                if let page = Sample.presented { navigator.presented = page }
            }
            .focusedSceneValue(navigator)
            .task { await session.inbox.read(.inbox) }
            .onOpenURL { address in
                hasBegun = true
                guard let route = MemoRoute(address: address.absoluteString) else { return }
                if route == .quickNote { navigator.dialog = .quickNote(QuickNote()) } else { navigator.open(route) }
            }
            .onChange(of: store.isComplete || store.status == .failed, initial: true) { _, isKnown in if isKnown { begin() } }
            .onChange(of: scenePhase) { _, phase in
                switch phase {
                case .active:
                    store.wake()
                    Task { await session.inbox.read(.inbox) }
                case .background: Background.finish { await store.hide() }
                default: break
                }
            }
    }
}

extension SessionView {
    /// Opens the screen that the user wants first, when the app was opened without saying what. Before everything is here, the settings may not be
    /// either.
    private func begin() {
        guard !hasBegun else { return }
        hasBegun = true
        guard navigator.route == .home else { return }
        switch store.settings.startPage {
        case .home: navigator.replace(.start)
        case .library: navigator.replace(.library(Library()))
        case .last: if let page = session.recentPages.first.flatMap({ store.pages[$0] }) { navigator.replace(page.route()) }
        case .all, .calendar: break
        }
    }
}

/// Lets something end that has begun before the user has left the app.
enum Background {
    static func finish(_ work: @escaping () async -> Void) {
        #if os(iOS)
            let id = UIApplication.shared.beginBackgroundTask()
            Task {
                await work()
                UIApplication.shared.endBackgroundTask(id)
            }
        #else
            Task { await work() }
        #endif
    }
}
