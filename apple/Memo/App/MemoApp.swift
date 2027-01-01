import MemoKit
import SwiftUI
@preconcurrency import UserNotifications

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
        #if os(macOS)
            MemoMenuBar(model: model)
        #endif
    }
}

/// Hears of notifications, which only a delegate does.
final class AppDelegate: NSObject {
    #if os(macOS)
        private lazy var services = ServiceProvider()
    #endif

    private func listen() { UNUserNotificationCenter.current().delegate = self }
    private func take(_ token: Data) { if case .signedIn(let session)? = AppModel.current?.phase { session.alerts.take(token) } }
}

#if os(macOS)
    extension AppDelegate: NSApplicationDelegate {
        func applicationDidFinishLaunching(_ notification: Notification) {
            listen()
            NSApp.servicesProvider = services
            guard !Sample.isAsked else { return }
            HotKeys.shared.begin { act in if let model = AppModel.current { QuickPanel.toggle(act, model) } }
        }

        func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

        /// A recording goes into its memo first.
        func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
            guard case .signedIn(let session)? = AppModel.current?.phase, session.recorder.recording != nil else { return .terminateNow }
            Task {
                await session.recorder.finish()
                sender.reply(toApplicationShouldTerminate: true)
            }
            return .terminateLater
        }

        func application(_ application: NSApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) { take(deviceToken) }
        func application(_ application: NSApplication, didReceiveRemoteNotification userInfo: [String: Any]) { Task { await AppModel.current?.hearSilentNews() } }
    }
#else
    extension AppDelegate: UIApplicationDelegate {
        func application(_ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
            listen()
            // The system would draw what goes on in blue.
            UIView.appearance(whenContainedInInstancesOf: [UIAlertController.self]).tintColor = Tone.strong.platform
            return true
        }

        func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) { take(deviceToken) }

        func application(
            _ application: UIApplication, didReceiveRemoteNotification userInfo: [AnyHashable: Any],
            fetchCompletionHandler finish: @escaping (UIBackgroundFetchResult) -> Void
        ) {
            Task {
                await AppModel.current?.hearSilentNews()
                finish(.newData)
            }
        }
    }
#endif

extension AppDelegate: @preconcurrency UNUserNotificationCenterDelegate {
    /// The user may be in another memo, so it shows in the app as well.
    func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification, withCompletionHandler show: @escaping (UNNotificationPresentationOptions) -> Void
    ) { show([.banner, .list, .sound]) }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse, withCompletionHandler finish: @escaping () -> Void) {
        let about = response.notification.request.content.userInfo
        if let act = AlertRoom.Act(rawValue: response.actionIdentifier), let scheduleId = about["scheduleId"] as? String {
            Task {
                await AppModel.current?.perform(act, on: scheduleId)
                finish()
            }
            return
        }
        let route = (about["pageId"] as? String).map { MemoRoute.page(PagePlace(pageId: $0)) } ?? .inbox
        if response.actionIdentifier == UNNotificationDefaultActionIdentifier { AppLink.open(route) }
        finish()
    }
}

/// Everything in one window.
struct RootView: View {
    let route: MemoRoute
    @Environment(AppModel.self) private var model

    var body: some View {
        Group {
            switch model.phase {
            case .launching: Color.clear
            case .signedOut: FloatingHost { LoginScreen() }
            case .signedIn where Sample.isSignedOut: FloatingHost { LoginScreen() }
            case .signedIn(let session): SessionView(route: route).environment(session).environment(session.store).id(ObjectIdentifier(session))
            }
        }
        .opensOnlySafeLinks()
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
    @Environment(AppModel.self) private var model
    @Environment(MemoSession.self) private var session
    @Environment(MemoStore.self) private var store
    @Environment(\.scenePhase) private var scenePhase

    init(route: MemoRoute) { _navigator = State(initialValue: Navigator(route: route)) }

    var body: some View {
        FloatingHost { MemoShell().modifier(HandoffBox()) }
            .modifier(LockWatch())
            .modifier(AlertUpkeep())
            .modifier(WidgetFeed())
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
            .onChange(of: model.askedDialog != nil, initial: true) {
                guard let dialog = model.askedDialog else { return }
                model.askedDialog = nil
                navigator.dialog = dialog
            }
            .onReturn {
                store.wake()
                Task { await session.inbox.read(.inbox) }
            }
            .onChange(of: scenePhase) { if scenePhase == .background { Background.finish { await store.hide() } } }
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
