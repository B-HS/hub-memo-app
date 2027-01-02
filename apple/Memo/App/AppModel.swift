import MemoKit
import SwiftUI

/// Who uses the app, and what the app has open for them.
@Observable final class AppModel {
    enum Phase {
        case launching, signedOut
        case signedIn(MemoSession)
    }

    /// For what the system starts by itself, such as a button of a notification.
    private(set) static weak var current: AppModel?

    private(set) var phase = Phase.launching
    /// Why the user was signed out, or could not sign in.
    var notice: String?
    /// What a window is to open that was asked for outside of it. The first one takes it.
    var askedDialog: DialogRequest?

    var language: Language { didSet { defaults.set(language.rawValue, forKey: DeviceKey.language) } }
    var theme: Theme { didSet { defaults.set(theme.rawValue, forKey: DeviceKey.theme) } }

    let hub: HubClient
    private let defaults: UserDefaults

    init(hub: HubClient = HubClient(session: HubClient.makeSession(cookies: AppGroup.cookies)), defaults: UserDefaults = .standard) {
        self.hub = hub
        self.defaults = defaults
        language = defaults.string(forKey: DeviceKey.language).flatMap(Language.init) ?? .preferred
        theme = defaults.string(forKey: DeviceKey.theme).flatMap(Theme.init) ?? .system
        Self.current = self
    }

    /// Begins with memos that are open already.
    init(session: MemoSession, defaults: UserDefaults) {
        hub = session.hub
        self.defaults = defaults
        language = defaults.string(forKey: DeviceKey.language).flatMap(Language.init) ?? .preferred
        theme = defaults.string(forKey: DeviceKey.theme).flatMap(Theme.init) ?? .system
        phase = .signedIn(session)
        Self.current = self
    }

    /// Does what the user has pressed in a notification or an alarm. The app may have been started only for that.
    func perform(_ act: AlertRoom.Act, on scheduleId: String) async {
        await launch()
        if case .signedIn(let session) = phase { await session.alerts.perform(act, on: scheduleId) }
    }

    /// The hub has woken the app, because something rings at another time than before.
    func hearSilentNews() async {
        await launch()
        guard case .signedIn(let session) = phase else { return }
        await session.store.sync()
        await session.alerts.arm()
    }

    /// Where the memos of a user lie, for the app and its widgets.
    static func folder(of userId: String) -> URL {
        AppGroup.folder.appending(path: "Memos/\(HubClient.escape(userId))")
    }

    /// Opens the memos of the last user at once, and asks the hub whether the session still holds.
    func launch() async {
        guard case .launching = phase else { return }
        if let data = defaults.data(forKey: DeviceKey.account), let account = try? JSONDecoder().decode(Account.self, from: data) { open(account) }
        await checkAccount()
    }

    func checkAccount() async {
        do {
            guard let account = try await hub.readAccount() else { return await leave() }
            if case .signedIn(let session) = phase, session.account.id == account.id { session.account = account } else { open(account) }
            remember(account)
        } catch {
            if case .launching = phase { phase = .signedOut }
        }
    }

    private func remember(_ account: Account) { defaults.set(try? JSONEncoder().encode(account), forKey: DeviceKey.account) }

    private func open(_ account: Account) {
        if case .signedIn(let session) = phase { session.store.stop() }
        let session = MemoSession(
            account: account, hub: hub, store: MemoStore(userId: account.id, hub: hub, folder: Self.folder(of: account.id)), defaults: defaults)
        session.store.onSignedOut = { [weak self] in
            guard let self else { return }
            Task { await self.checkAccount() }
        }
        phase = .signedIn(session)
        Task { await session.store.start() }
    }

    /// Goes back to the first screen. What was not sent stays on this device for the next time.
    private func leave() async {
        if case .signedIn(let session) = phase { session.store.stop() }
        defaults.removeObject(forKey: DeviceKey.account)
        WidgetFeed.clear()
        SpotlightIndex.clear(defaults)
        phase = .signedOut
    }

    /// Signs out and deletes the memos of the user from this device.
    func signOut() async throws {
        guard case .signedIn(let session) = phase else { return }
        await session.alerts.forget()
        try await hub.signOut()
        session.keyGuard.forget()
        hub.forgetSession()
        session.imports.discard()
        session.recorder.discard()
        session.recorder.unsent.removeAll()
        try? await session.store.forget()
        LocalModelBox.write(nil)
        for key in [DeviceKey.openFolders, DeviceKey.recentPages, DeviceKey.keptPages, DeviceKey.foldedRows, DeviceKey.lastAddress, DeviceKey.readFiles] { defaults.removeObject(forKey: key) }
        await leave()
    }
}

/// The memos of the user who is signed in, and what this device remembers of them.
@Observable final class MemoSession {
    private static let maxRecent = 30
    private static let maxFoldedRows = 500

    var account: Account
    let store: MemoStore
    let hub: HubClient

    private(set) var openFolders: Set<String>
    private(set) var recentPages: [String]
    private(set) var keptPages: Set<String>
    /// Counts the changes of files, for the lists that the hub gives of them.
    var fileNews = 0
    /// Opens the locked memos with a finger or a face.
    let keyGuard: KeyGuard
    let alerts: AlertRoom
    let looks: DeviceLooks
    let smartLists: SmartLists
    let seen: SeenSources
    let sharing: SharingRoom
    let inbox: Inbox
    let asks: AskRoom
    let automations: AutomationRoom
    let webhooks: WebhookRoom
    let calendar: CalendarRoom
    let connections: ConnectionRoom
    let imports: ImportRoom
    let recorder: Recorder
    let letters: TextReader
    @ObservationIgnored private(set) var origins: OriginRoom!
    /// What people say about the pages that were open.
    @ObservationIgnored private var talks: [String: PageThreads] = [:]
    /// Rows whose parts do not show.
    private(set) var foldedRows: [String]
    let defaults: UserDefaults

    init(account: Account, hub: HubClient, store: MemoStore, defaults: UserDefaults) {
        self.account = account
        self.hub = hub
        self.defaults = defaults
        self.store = store
        keyGuard = KeyGuard(userId: account.id, defaults: defaults)
        looks = DeviceLooks(defaults)
        smartLists = SmartLists(hub: hub)
        seen = SeenSources(store: store, hub: hub)
        sharing = SharingRoom(hub: hub)
        inbox = Inbox(hub: hub)
        alerts = AlertRoom(hub: hub, store: store, inbox: inbox, defaults: defaults)
        asks = AskRoom(hub: hub)
        automations = AutomationRoom(hub: hub)
        webhooks = WebhookRoom(hub: hub)
        calendar = CalendarRoom(hub: hub, store: store)
        connections = ConnectionRoom(hub: hub, store: store)
        imports = ImportRoom(hub: hub, knowledge: .system, store: store)
        recorder = Recorder(hub: hub, store: store, defaults: defaults)
        letters = TextReader(hub: hub, store: store, defaults: defaults)
        asks.localModel = LocalModelBox.read()
        asks.chosenId = defaults.string(forKey: DeviceKey.askModel)
        foldedRows = defaults.stringArray(forKey: DeviceKey.foldedRows) ?? []
        openFolders = Set(defaults.stringArray(forKey: DeviceKey.openFolders) ?? [])
        recentPages = defaults.stringArray(forKey: DeviceKey.recentPages) ?? []
        keptPages = Set(defaults.stringArray(forKey: DeviceKey.keptPages) ?? [])
        origins = OriginRoom(store: store, hub: hub, defaults: defaults) { [weak self] in self?.account.isAdmin ?? false }
        #if os(macOS)
            Task.detached { NotesLibrary.forgetCopies() }
        #endif
        store.readChosenIds = { [weak self] in self?.keptPages ?? [] }
        store.onLiveEvent = { [weak self] in self?.hear($0) }
    }

    func threads(of pageId: String) -> PageThreads {
        if let threads = talks[pageId] { return threads }
        let threads = PageThreads(pageId: pageId, hub: hub)
        talks[pageId] = threads
        return threads
    }

    /// What somebody else has done, or the user on another device.
    private func hear(_ event: LiveEvent) {
        switch event {
        case .thread(let pageId, let threadId):
            guard let threads = talks[pageId] else { return }
            Task { await threads.readAgain(threadId) }
        case .notification: Task { await inbox.read(.inbox) }
        case .calendar:
            connections.hearNews()
            Task { await calendar.hearNews() }
        case .connected: connections.hearNews()
        default: break
        }
    }

    /// Which AI answers, on this device.
    func chooseAI(_ id: String) {
        asks.chosenId = id
        defaults.set(id, forKey: DeviceKey.askModel)
    }

    func setLocalModel(_ model: LocalModel?) {
        LocalModelBox.write(model)
        asks.localModel = model
    }

    func toggleFolder(_ id: String) { setFolder(id, isOpen: !openFolders.contains(id)) }

    func setFolder(_ id: String, isOpen: Bool) {
        if isOpen { openFolders.insert(id) } else { openFolders.remove(id) }
        defaults.set(openFolders.sorted(), forKey: DeviceKey.openFolders)
    }

    func setRow(_ id: String, isOpen: Bool) {
        foldedRows.removeAll { $0 == id }
        if !isOpen { foldedRows = foldedRows.suffix(Self.maxFoldedRows - 1) + [id] }
        defaults.set(foldedRows, forKey: DeviceKey.foldedRows)
    }

    func noteOpening(of id: String) {
        guard recentPages.first != id else { return }
        recentPages = Array(([id] + recentPages.filter { $0 != id }).prefix(Self.maxRecent))
        defaults.set(recentPages, forKey: DeviceKey.recentPages)
    }

    /// What the user wants on this device even without a connection. What is missing comes with the next sync.
    func setKept(_ id: String, _ isKept: Bool) {
        if isKept { keptPages.insert(id) } else { keptPages.remove(id) }
        defaults.set(keptPages.sorted(), forKey: DeviceKey.keptPages)
        if isKept { Task { await store.sync() } }
    }
}

extension EnvironmentValues {
    /// The texts of the app in the language of the user.
    @Entry var words = Words(.preferred)
}
