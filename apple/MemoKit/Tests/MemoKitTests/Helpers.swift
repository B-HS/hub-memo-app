import Foundation

@testable import MemoKit

func makePage(_ id: String, _ title: String = "", kind: PageKind = .page, in parentId: String? = nil) -> MemoPage {
    MemoPage(id: id, kind: kind, parentId: parentId, position: "V", title: title, createdAt: "2026-12-30T00:00:00.000Z")
}

func makeFolder() -> URL { FileManager.default.temporaryDirectory.appending(path: "memo-\(UUID().uuidString)") }

extension MemoStoreDelays {
    /// The same order as in the app, a hundred times as fast.
    static var fast: MemoStoreDelays {
        var delays = MemoStoreDelays()
        delays.retry = [0.05]
        delays.body = BodyDelays(send: 0.02, sendAtMost: 0.1, settle: 0.08, version: 5, keep: 0)
        delays.live = LiveDelays(change: 0.01, pause: 0.1, retry: [0.05])
        delays.news = 0.02
        delays.newsWhileWriting = 0.2
        return delays
    }
}

struct Timeout: Error {}

/// Waits until something is so, and fails when it does not come.
@MainActor func wait(_ isSo: () async -> Bool) async throws {
    for _ in 0..<500 {
        if await isSo() { return }
        try await Task.sleep(for: .milliseconds(10))
    }
    throw Timeout()
}
