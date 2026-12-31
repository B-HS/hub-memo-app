import Foundation
import MemoCore
import Testing

@testable import MemoKit

@MainActor @Suite struct HistoryTests {
    let hub = MemoryHub()

    private func makeText(_ markdown: String) throws -> Body {
        let body = try Body.open(updates: [])
        let key = body.lines()[0].key
        _ = try body.exchangeBlocks(from: key, to: key, depth: 0, blocks: readMarkdown(text: markdown) ?? "[]")
        return body
    }

    private func open() async throws -> MemoStore {
        await hub.put(makePage("a", "여행"), try makeText("하나\n\n둘\n\n셋"))
        for (index, text) in ["하나", "하나\n\n둘", "하나\n\n둘\n\n넷"].enumerated() {
            let time = "2026-12-2\(index + 5)T03:00:00.000Z"
            await hub.put(MemoActivity(kind: .edited, source: "app", at: time), of: "a")
            await hub.put(MemoActivity(kind: .edited, source: "api", tokenName: "CLI", at: time), of: "a")
            await hub.put(
                MemoVersion(id: "v\(index)", title: index == 0 ? "여" : "여행", userName: index == 1 ? "지우" : "하준", createdAt: time), try makeText(text),
                of: "a")
        }
        let store = MemoStore(userId: "me", api: hub, folder: makeFolder(), delays: .fast)
        await store.start()
        return store
    }

    @Test func listsWhatWasDoneByDay() async throws {
        let history = try await open().history(of: "a")
        await history.refresh()
        #expect(history.isRead && history.hasMore)
        await history.readMore()
        await history.readMore()
        #expect(!history.hasMore)
        let days = history.entries.days(editedAt: "2026-12-31T03:00:00.000Z")
        #expect(days.map(\.day) == ["2026-12-31", "2026-12-27", "2026-12-26", "2026-12-25"])
        #expect(days[0].rows.map(\.kind) == [.now])
        #expect(days[1].rows.count == 2)
        #expect(history.entries.days(editedAt: "2020-01-01T00:00:00.000Z")[0].rows.count == 3)
    }

    @Test func comparesAVersionWithTheOneBefore() async throws {
        let history = try await open().history(of: "a")
        await history.compare("v0")
        guard case .ready(let first)? = history.comparisons["v0"] else { return #expect(Bool(false)) }
        #expect(first.lineCount == 0 && first.formerTitle == nil)
        await history.compare("v1")
        guard case .ready(let second)? = history.comparisons["v1"] else { return #expect(Bool(false)) }
        #expect(second.addedLines == 1 && second.removedLines == 0 && second.formerTitle == "여")
        #expect(second.changed.lines().map { $0.runs.map(\.text).joined() } == ["둘"])

        await history.findAuthors(of: "v2")
        guard case .ready(let authored)? = history.authors["v2"] else { return #expect(Bool(false)) }
        #expect(authored.authors == ["하준", "지우"])
    }

    @Test func aRestoredVersionCanBeTakenBack() async throws {
        let store = try await open()
        let history = store.history(of: "a")
        try await history.restore("v0")
        #expect(await hub.text(of: "a") == "하나")
        #expect(history.entries.versions.first?.reason == .restore)
        try await history.undoRestore()
        #expect(await hub.lineCount(of: "a") == 3)
    }

    @Test func versionsAreNamedAndRemoved() async throws {
        let history = try await open().history(of: "a")
        try await history.keep(as: "초안")
        #expect(history.entries.versions.first?.name == "초안")
        try await history.rename("v2", to: "")
        try await history.remove("v2")
        #expect(history.version("v2") == nil)
        await hub.setAway(true)
        await #expect(throws: HubError.self) { try await history.remove("v1") }
    }
}
