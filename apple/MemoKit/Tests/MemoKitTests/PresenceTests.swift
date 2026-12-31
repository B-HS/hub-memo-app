import Foundation
import Testing

@testable import MemoKit

@MainActor struct PresenceTests {
    /// Two devices that hear each other at once.
    @MainActor private final class Air {
        var devices: [String: (userId: String, presence: Presence)] = [:]
        var messageCount = 0

        func add(_ clientId: String, _ userId: String) -> Presence {
            let delays = PresenceDelays(move: 0.02, beat: 10, expire: 20)
            let presence = Presence(clientId: clientId, delays: delays, isHearing: { _ in true }) { [weak self] pageId, state in
                await self?.pass(clientId, pageId, state) ?? 0
            }
            devices[clientId] = (userId, presence)
            return presence
        }

        private func pass(_ clientId: String, _ pageId: String, _ state: Data?) -> Int {
            messageCount += 1
            let peer = Peer(clientId: clientId, userId: devices[clientId]?.userId ?? "", cursor: state.flatMap(Presence.readCursor))
            let others = devices.filter { $0.key != clientId }
            for (_, device) in others { device.presence.hear(peer, on: pageId, hasLeft: state == nil) }
            return others.count
        }
    }

    private func wait(until isTrue: () -> Bool) async throws {
        for _ in 0..<200 where !isTrue() { try await Task.sleep(for: .milliseconds(5)) }
        #expect(isTrue())
    }

    @Test func peopleSeeEachOtherAndWhereTheyAre() async throws {
        let air = Air()
        let (one, two) = (air.add("a", "mina"), air.add("b", "jun"))
        var (seenByOne, seenByTwo): ([Peer], [Peer]) = ([], [])
        let first = one.join("page") { seenByOne = $0 }
        _ = two.join("page") { seenByTwo = $0 }
        try await wait { seenByOne.map(\.userId) == ["jun"] && seenByTwo.map(\.userId) == ["mina"] }

        let cursor = TextCursor(anchor: Data([1]), head: Data([2]))
        two.setCursor(on: "page") { cursor }
        two.move(on: "page")
        try await wait { seenByOne.first?.cursor == cursor }
        #expect(seenByOne[0].tone(of: 6) == Peer(clientId: "x", userId: "jun").tone(of: 6))

        one.leave("page", first)
        try await wait { seenByTwo.isEmpty }
    }

    @Test func nobodySpeaksAlone() async throws {
        let air = Air()
        let one = air.add("a", "mina")
        _ = one.join("page") { _ in }
        try await wait { air.messageCount == 1 }
        one.move(on: "page")
        try await Task.sleep(for: .milliseconds(60))
        #expect(air.messageCount == 1)
    }

    @Test func whatCannotBeReadIsSomebodyWithoutACursor() {
        #expect(Presence.readCursor(Data("nonsense".utf8)) == nil)
        #expect(Presence.readCursor(Data(#"{"cursor":{"anchor":"AQ==","head":"Ag=="}}"#.utf8)) == TextCursor(anchor: Data([1]), head: Data([2])))
    }
}
