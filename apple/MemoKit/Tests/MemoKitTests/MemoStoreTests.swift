import Foundation
import MemoCore
import Testing

@testable import MemoKit

@MainActor @Suite struct MemoStoreTests {
    let hub = MemoryHub()

    private func open(_ folder: URL = makeFolder()) -> MemoStore { MemoStore(userId: "me", api: hub, folder: folder, delays: .fast) }

    @discardableResult
    private func write(_ text: String, into body: MemoBody) -> BodyChange {
        body.edit { core in
            let key = core.lines().first?.key ?? ""
            return core.insertText(point: BodyPoint(key: key, at: 0), text: text, marks: [])
        }
    }

    @Test func readsEverythingInParts() async throws {
        for index in 0..<8 { await hub.put(makePage("p\(index)", "Memo \(index)")) }
        let store = open()
        await store.start()
        #expect(store.pages.count == 8)
        #expect(store.isComplete && store.status == .ready)
    }

    @Test func showsAChangeAtOnceAndSendsIt() async throws {
        let store = open()
        await store.start()
        store.change(.createPage(NewPage(id: "a", title: "First")), .updatePage(id: "a", changes: ["title": "Second"]))
        #expect(store.pages["a"]?.title == "Second")
        #expect(store.waitingCount == 2)
        try await wait { store.waitingCount == 0 }
        #expect(await hub.pages["a"]?.title == "Second")
        #expect(store.pages["a"]?.title == "Second")
    }

    @Test func keepsChangesWithoutAConnectionOverARestart() async throws {
        let folder = makeFolder()
        await hub.setAway(true)
        let store = open(folder)
        await store.start()
        #expect(store.status == .failed && store.connection == .offline)
        store.change(.createPage(NewPage(id: "a", title: "Offline")))
        let body = store.openBody("a")
        try await wait { body.status == .ready }
        write("Hello #tag", into: body)
        try await wait { store.pages["a"]?.snippet == "Hello #tag" }
        try await wait { (try? await store.database.readProgress().queue.count) == 1 }
        store.stop()

        let next = open(folder)
        await next.start()
        #expect(next.pages["a"]?.title == "Offline")
        #expect(next.pages["a"]?.snippet == "Hello #tag")
        #expect(next.waitingCount == 2)
        await hub.setAway(false)
        try await wait { next.waitingCount == 0 && next.connection == .online }
        #expect(await hub.text(of: "a") == "Hello #tag")
    }

    @Test func takesBackWhatTheHubRefuses() async throws {
        await hub.refuse("Bad")
        let store = open()
        var codes: [String] = []
        store.onRefused = { codes += $0 }
        await store.start()
        store.change(.createPage(NewPage(id: "a", title: "Bad")), .createPage(NewPage(id: "b", title: "Good")))
        try await wait { store.waitingCount == 0 }
        #expect(codes == ["MEMO_LIMIT_REACHED"])
        #expect(store.pages.keys.sorted() == ["b"])
    }

    @Test func twoDevicesWriteTheSameText() async throws {
        await hub.put(makePage("a", "Shared"))
        let (one, other) = (open(), open())
        await one.start()
        await other.start()
        let (first, second) = (one.openBody("a"), other.openBody("a"))
        try await wait { first.status == .ready && second.status == .ready }
        write("one ", into: first)
        try await wait { second.core.snippet() == "one" }
        write("two ", into: second)
        try await wait { first.core.snippet() == second.core.snippet() && first.core.snippet().contains("two") }
        try await wait { await hub.text(of: "a") == first.core.snippet() }
    }

    @Test func whatComesFromElsewhereWaitsWhileACharacterIsComposed() async throws {
        await hub.put(makePage("a"))
        try await hub.write("start", into: "a")
        let store = open()
        await store.start()
        let body = store.openBody("a")
        try await wait { body.status == .ready && body.core.snippet() == "start" }
        try await Task.sleep(for: .milliseconds(100))
        body.setHeld(true)
        try await hub.write("new ", into: "a")
        try await Task.sleep(for: .milliseconds(150))
        #expect(body.core.snippet() == "start")
        body.setHeld(false)
        #expect(body.core.snippet() == "new start")
    }

    @Test func forgetsWhatIsGoneAfterAnExpiredCursor() async throws {
        await hub.put(makePage("a"))
        await hub.put(makePage("b"))
        let store = open()
        await store.start()
        await hub.remove("a")
        await hub.expireCursor()
        await store.sync()
        #expect(store.pages.keys.sorted() == ["b"])
    }

    @Test func bodiesOpenWithoutAConnection() async throws {
        let folder = makeFolder()
        await hub.put(makePage("a"))
        try await hub.write("kept", into: "a")
        let store = open(folder)
        await store.start()
        try await wait { (try? await store.database.measureBodies()["a"]) != nil }
        store.stop()
        await hub.setAway(true)
        let next = open(folder)
        await next.start()
        let body = next.openBody("a")
        try await wait { body.status == .ready }
        #expect(body.core.snippet() == "kept")
    }
}
