import Foundation
import Testing

@testable import MemoKit

@MainActor struct FileTests {
    private let hub = MemoryHub()
    private let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)

    private func wait(_ isDone: () async throws -> Bool) async throws {
        for _ in 0..<200 where !(try await isDone()) { try await Task.sleep(for: .milliseconds(10)) }
        #expect(try await isDone())
    }

    @Test func aFileShowsAtOnceAndGoesToTheHubLater() async throws {
        await hub.setAway(true)
        var delays = MemoStoreDelays()
        delays.files.retry = [0.01]
        let store = MemoStore(userId: "me", api: hub, folder: folder, delays: delays)
        let info = FileInfo(kind: .file, name: "Report.TXT", mimeType: "text/plain", sizeBytes: 5)
        let added = try await store.files.add([NewFile(.data(Data("hello".utf8)), info)])
        let id = try #require(added.first?.id)
        let file = store.files.open(id)
        try await wait { file.url != nil }
        #expect(file.url?.pathExtension == "txt")
        #expect(file.status != .ready)
        #expect(added.first?.info.block(id) == ["type": "file", "attrs": ["fileId": .string(id), "name": "Report.TXT"]])
        await hub.setAway(false)
        try await wait { file.status == .ready }
        #expect(try await hub.content(of: id) == Data("hello".utf8))
        try await wait { store.files.waitingCount == 0 }
        store.stop()
    }

    @Test func whatWasSeenIsThereWithoutAConnection() async throws {
        let content = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try Data("picture".utf8).write(to: content)
        await hub.put("one", FileInfo(kind: .image, name: "a.png", mimeType: "image/png", sizeBytes: 7, width: 1, height: 1), content: content)
        let first = MemoStore(userId: "me", api: hub, folder: folder)
        let file = first.files.open("one")
        try await wait { file.status == .ready }
        await hub.setAway(true)
        let second = MemoStore(userId: "me", api: hub, folder: folder)
        let again = second.files.open("one")
        let missing = second.files.open("two")
        try await wait { again.status == .ready && missing.status == .failed }
        #expect(try again.url.map { try Data(contentsOf: $0) } == Data("picture".utf8))
    }
}
