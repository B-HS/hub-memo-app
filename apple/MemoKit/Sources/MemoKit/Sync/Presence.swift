import Foundation

/// Where the cursor of somebody stands. Both are places of the shared text, so they stay right while the text changes.
public struct TextCursor: Codable, Hashable, Sendable {
    public var anchor: String
    public var head: String

    public init(anchor: Data, head: Data) {
        self.anchor = anchor.base64EncodedString()
        self.head = head.base64EncodedString()
    }
}

/// Another device on the same page, of somebody else or of the user.
public struct Peer: Hashable, Sendable, Identifiable {
    public var clientId: String
    public var userId: String
    public var cursor: TextCursor?

    public var id: String { clientId }
    /// A number below `count` that is the same on every device, for the color of somebody.
    public func tone(of count: Int) -> Int { userId.unicodeScalars.reduce(7) { ($0 * 31 + Int($1.value)) % 9973 } % count }
}

struct PresenceDelays: Sendable {
    /// Between two messages about a cursor that moves.
    var move = 1.0
    /// Between two messages while nothing happens. The hub keeps nothing, so somebody who came later would not know.
    var beat = 15.0
    /// How long somebody counts as there without a message.
    var expire = 35.0
}

/// What others on a page are shown. The hub passes the bytes on without a look into them.
private struct PresenceState: Codable {
    var cursor: TextCursor?

    init(_ cursor: TextCursor?) { self.cursor = cursor }

    /// Anybody on the page can send anything, so what cannot be read counts as somebody without a cursor.
    init(reading data: Data) { self = (try? JSONDecoder().decode(PresenceState.self, from: data)) ?? PresenceState(nil) }

    var data: Data? { try? JSONEncoder().encode(self) }
}

/// Knows who else is on the open pages, and shows them where the user is. It is silent while the user is alone.
@MainActor public final class Presence {
    @MainActor private final class Room {
        var listeners: [UUID: ([Peer]) -> Void] = [:]
        var peers: [String: (peer: Peer, heardAt: Date)] = [:]
        var readCursor: () -> TextCursor? = { nil }
        /// Others have heard the last message. While nobody has, nothing is sent.
        var isHeard = false
        var sent: TextCursor?
        let move = Delay()
        let beat = Delay()

        var hasCompany: Bool { isHeard || !peers.isEmpty }

        func tellListeners() {
            let shown = peers.values.map(\.peer).sorted { $0.clientId < $1.clientId }
            for listener in listeners.values { listener(shown) }
        }

        func stopWaiting() {
            move.cancel()
            beat.cancel()
        }
    }

    private let clientId: String
    private let delays: PresenceDelays
    /// Returns how many have heard it.
    private let send: @Sendable (_ pageId: String, _ state: Data?) async -> Int
    /// Whether the hub tells this device what happens on the page. Before that, nobody could answer.
    private let isHearing: (String) -> Bool
    private var rooms: [String: Room] = [:]
    private var isAway = false

    init(clientId: String, delays: PresenceDelays, isHearing: @escaping (String) -> Bool, send: @escaping @Sendable (String, Data?) async -> Int) {
        self.clientId = clientId
        self.delays = delays
        self.isHearing = isHearing
        self.send = send
    }

    /// Comes onto a page. `onPeers` gets the others there. The id is for `leave`.
    public func join(_ pageId: String, onPeers: @escaping ([Peer]) -> Void) -> UUID {
        let id = UUID()
        if let room = rooms[pageId] {
            room.listeners[id] = onPeers
            room.tellListeners()
            return id
        }
        let room = Room()
        room.listeners[id] = onPeers
        rooms[pageId] = room
        if isHearing(pageId), !isAway { tell(pageId, room) }
        return id
    }

    public func leave(_ pageId: String, _ id: UUID) {
        guard let room = rooms[pageId] else { return }
        room.listeners[id] = nil
        guard room.listeners.isEmpty else { return }
        rooms[pageId] = nil
        sayGoodbye(pageId, room)
    }

    /// Says where the cursor of the user is read from. It is only read when others are there.
    public func setCursor(on pageId: String, _ read: @escaping () -> TextCursor?) { rooms[pageId]?.readCursor = read }

    /// The cursor may have moved.
    public func move(on pageId: String) {
        guard let room = rooms[pageId], room.hasCompany else { return }
        tellSoon(pageId, room) { room.readCursor() != room.sent }
    }

    private func tell(_ pageId: String, _ room: Room) {
        room.stopWaiting()
        let cursor = room.readCursor()
        room.sent = cursor
        Task { [send] in
            let count = await send(pageId, PresenceState(cursor).data)
            guard rooms[pageId] === room, !isAway else { return }
            room.isHeard = count > 0
            guard room.hasCompany, !room.beat.isRunning else { return }
            room.beat.start(delays.beat) { [weak self, weak room] in
                guard let self, let room else { return }
                dropSilent(room)
                if room.hasCompany { tell(pageId, room) }
            }
        }
    }

    private func tellSoon(_ pageId: String, _ room: Room, _ isNeeded: @escaping () -> Bool) {
        guard !room.move.isRunning, !isAway else { return }
        room.move.start(delays.move) { [weak self, weak room] in if let room, isNeeded() { self?.tell(pageId, room) } }
    }

    private func dropSilent(_ room: Room) {
        let oldest = Date().addingTimeInterval(-delays.expire)
        let present = room.peers.filter { $0.value.heardAt >= oldest }
        guard present.count < room.peers.count else { return }
        room.peers = present
        room.tellListeners()
    }

    private func sayGoodbye(_ pageId: String, _ room: Room) {
        room.stopWaiting()
        if room.hasCompany { Task { [send] in _ = await send(pageId, nil) } }
        room.isHeard = false
    }

    func hear(_ peer: Peer, on pageId: String, hasLeft: Bool) {
        guard let room = rooms[pageId], peer.clientId != clientId else { return }
        let known = room.peers[peer.clientId]?.peer
        if hasLeft {
            guard room.peers.removeValue(forKey: peer.clientId) != nil else { return }
            return room.tellListeners()
        }
        room.peers[peer.clientId] = (peer, Date())
        if known != peer { room.tellListeners() }
        if known == nil { tellSoon(pageId, room) { true } }
    }

    static func readCursor(_ state: Data) -> TextCursor? { PresenceState(reading: state).cursor }

    /// The hub has begun to tell what happens on these pages.
    func handleConnect(_ pageIds: [String]) {
        guard !isAway else { return }
        for id in pageIds { if let room = rooms[id] { tell(id, room) } }
    }

    func wake() {
        guard isAway else { return }
        isAway = false
        for (id, room) in rooms where isHearing(id) { tell(id, room) }
    }

    /// The app was hidden, but may come back.
    func pause() {
        isAway = true
        for (id, room) in rooms { sayGoodbye(id, room) }
    }

    func stop() {
        for (id, room) in rooms { sayGoodbye(id, room) }
        rooms = [:]
    }
}

extension HubClient {
    /// Tells the others on a page that this device is there, or without a state that it has left. Returns how many have heard it.
    func sendPresence(_ clientId: String, on pageId: String, _ state: Data?) async throws -> Int {
        struct Answer: Decodable, Sendable { var heardBy: Int }
        let answer: Answer = try await send(
            .post, "/api/memo/presence", body: ["clientId": .string(clientId), "pageId": .string(pageId), "state": .optional(state?.base64EncodedString())])
        return answer.heardBy
    }
}
