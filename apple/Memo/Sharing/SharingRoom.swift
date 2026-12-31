import MemoKit
import SwiftUI

/// What the hub knows about others: who sees a page, what is published, and what waits for an answer of the user. It stays here until it is asked for again.
@Observable final class SharingRoom {
    private static let lifetime = 300.0

    private(set) var access: [String: PageAccess] = [:]
    private(set) var publications: [Publication]?
    private(set) var received: [ReceivedInvite] = []
    @ObservationIgnored private var askedAt: [String: Date] = [:]
    @ObservationIgnored private let hub: HubClient

    init(hub: HubClient) { self.hub = hub }

    func set(_ access: PageAccess?, of pageId: String) {
        self.access[pageId] = access
        askedAt[pageId] = access == nil ? nil : Date()
    }

    /// Asks when nothing is known or when it is old. Returns whether something is known now.
    @discardableResult func readAccess(to pageId: String, isFresh: Bool = false) async -> Bool {
        if !isFresh, let asked = askedAt[pageId], asked.timeIntervalSinceNow > -Self.lifetime { return access[pageId] != nil }
        askedAt[pageId] = Date()
        guard let found = try? await hub.readAccess(to: pageId) else { return access[pageId] != nil }
        access[pageId] = found
        return true
    }

    @discardableResult func readPublications(isFresh: Bool = true) async -> Bool {
        if !isFresh, publications != nil { return true }
        if let found = try? await hub.readPublications() { publications = found }
        return publications != nil
    }

    func set(_ publication: Publication?, of pageId: String) {
        publications = (publication.map { [$0] } ?? []) + (publications ?? []).filter { $0.pageId != pageId }
    }

    func readReceived() async { if let found = try? await hub.readReceivedInvites() { received = found } }
}

/// The people who see a page, with the user. Nobody where only the user does.
extension EnvironmentValues {
    @Entry var people: [MemoPerson] = []
}

extension View {
    /// Tells what is inside who sees the page. Nobody is asked for while only its owner does.
    func withPeople(of page: MemoPage?) -> some View { modifier(PeopleOf(page: page)) }
}

private struct PeopleOf: ViewModifier {
    let page: MemoPage?
    @Environment(MemoSession.self) private var session
    @Environment(MemoStore.self) private var store

    func body(content: Content) -> some View {
        // Whoever sees a database sees its rows, so they are not asked for one by one.
        let whole = page.flatMap { page in page.sourceId.flatMap { store.sources[$0] }.flatMap { store.pages[$0.databaseId] } ?? page }
        let sharedId = whole.flatMap { store.pages.isShared($0) ? $0.id : nil }
        content.environment(\.people, sharedId.flatMap { session.sharing.access[$0]?.people } ?? [])
            .task(id: sharedId) { if let sharedId { await session.sharing.readAccess(to: sharedId) } }
    }
}

/// Lets others see and change memos, takes what others let the user see, and publishes. The hub decides all of it, so it needs a connection.
struct SharingCommands {
    let session: MemoSession
    let toasts: Toasts
    let words: Words

    private var hub: HubClient { session.hub }
    private var store: MemoStore { session.store }
    private var room: SharingRoom { session.sharing }

    private static let refusals = [
        "NETWORK": "needsConnection", "MEMO_CANNOT_SHARE": "cannotShare", "MEMO_ACCESS_INHERITED": "isInherited", "MEMO_LIMIT_REACHED": "isFull",
        "MEMO_INVITE_NOT_FOUND": "inviteGone", "MEMO_INVITE_FOR_OTHER": "inviteForOther", "MEMO_NOT_ALLOWED": "notAllowed", "MEMO_PAGE_NOT_FOUND": "notAllowed",
    ]
    private static let publishRefusals = [
        "MEMO_SLUG_TAKEN": "publishSlugTaken", "MEMO_CANNOT_PUBLISH": "publishRefused", "MEMO_LIMIT_REACHED": "publishLimit", "VALIDATION_ERROR": "publishSlugInvalid",
    ]

    private static func code(_ error: any Error) -> String { (error as? HubError)?.code ?? (error is URLError ? "NETWORK" : "") }

    /// `nil` when it did not work. The user is told why.
    private func ask<Answer>(_ request: () async throws -> Answer) async -> Answer? {
        do { return try await request() } catch {
            toasts.fail(words("share.\(Self.refusals[Self.code(error)] ?? "failed")"))
            return nil
        }
    }

    private func readAgain(_ pageId: String) async {
        Task { await store.sync() }
        await room.readAccess(to: pageId, isFresh: true)
    }

    // MARK: - People

    private func show(_ pageId: String, _ request: () async throws -> PageAccess) async {
        guard let access = await ask(request) else { return }
        room.set(access, of: pageId)
        Task { await store.sync() }
    }

    func changeRole(of userId: String, in pageId: String, to role: MemoRole) async { await show(pageId) { try await hub.changeRole(of: userId, in: pageId, to: role) } }
    func setInheritance(of pageId: String, _ inherits: Bool) async { await show(pageId) { try await hub.setInheritance(of: pageId, inherits) } }

    func removeMember(_ userId: String, from pageId: String) async {
        if await ask({ try await hub.removeMember(userId, from: pageId) }) != nil { await readAgain(pageId) }
    }

    func invite(to pageId: String, email: String?, as role: MemoRole) async -> NewInvite? {
        guard let invite = await ask({ try await hub.invite(to: pageId, email: email, as: role) }) else { return nil }
        await readAgain(pageId)
        return invite
    }

    func takeBack(_ inviteId: String, of pageId: String) async { if await ask({ try await hub.removeInvite(inviteId) }) != nil { await readAgain(pageId) } }
    func answer(_ requestId: String, of pageId: String, as role: MemoRole?) async { if await ask({ try await hub.answerRequest(requestId, as: role) }) != nil { await readAgain(pageId) } }

    /// Takes a page of somebody else away from the user.
    func leave(_ pageId: String) async -> Bool {
        guard await ask({ try await hub.removeMember(session.account.id, from: pageId) }) != nil else { return false }
        await store.sync()
        return true
    }

    /// Returns the id of the page once it is on this device.
    func accept(_ request: () async throws -> String) async -> String? {
        guard let pageId = await ask(request) else { return nil }
        async let invites: Void = room.readReceived()
        await store.sync()
        await invites
        return pageId
    }

    func refuse(_ inviteId: String) async { if await ask({ try await hub.removeInvite(inviteId) }) != nil { await room.readReceived() } }

    func requestAccess(to pageId: String, as role: MemoRole, _ message: String) async -> Bool {
        await ask { try await hub.requestAccess(to: pageId, as: role, message: message) } != nil
    }

    // MARK: - Publishing

    private func askToPublish<Answer>(_ request: () async throws -> Answer) async -> Answer? {
        do { return try await request() } catch {
            toasts.fail(words(Self.publishRefusals[Self.code(error)] ?? "publishFailed"))
            return nil
        }
    }

    /// Returns the publication as the hub has it.
    func publish(_ pageId: String, _ publication: Publication) async -> Publication? {
        let saved = await askToPublish {
            try await store.sendEverything()
            return try await hub.publish(pageId, publication)
        }
        guard let saved else { return nil }
        room.set(saved, of: pageId)
        Task { await store.sync() }
        return saved
    }

    func stopPublishing(_ pageId: String) async -> Bool {
        guard await askToPublish({ try await hub.stopPublishing(pageId) }) != nil else { return false }
        room.set(nil as Publication?, of: pageId)
        Task { await store.sync() }
        toasts.show(Toast(text: words("publishStopped"), kind: .success))
        return true
    }
}

@propertyWrapper struct SharingTools: DynamicProperty {
    @Environment(MemoSession.self) private var session
    @Environment(Toasts.self) private var toasts
    @Environment(\.words) private var words
    var wrappedValue: SharingCommands { SharingCommands(session: session, toasts: toasts, words: words) }
}

extension Words {
    func role(_ role: MemoRole) -> String { self("share.role.\(role.rawValue)") }
    /// What the user may do with a page, as a sentence.
    func rights(_ role: MemoRole) -> String { self("share.may.\(role.rawValue)") }

    /// What others can be given. Changing only rows has no meaning for a memo.
    func roles(for kind: PageKind) -> [(value: MemoRole, name: String)] {
        MemoRole.granted.filter { kind != .page || $0 != .contentEditor }.map { ($0, role($0)) }
    }
}
