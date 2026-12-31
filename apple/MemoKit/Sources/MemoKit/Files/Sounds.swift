import Foundation
import MemoCore

extension SpokenPart {
    /// The same words in a sound that begins earlier.
    public func shifted(by ms: Double) -> SpokenPart { SpokenPart(startMs: startMs + ms, endMs: endMs + ms, text: text) }
}

/// Sounds in a text, wherever they stand in it.
extension MemoBody {
    private static let soundKind = "audio"

    /// Finds the line of a sound, also within columns and other parts. The part is `nil` for the text itself.
    private func findSound(_ fileId: String) -> (part: Body?, key: String)? {
        func find(in part: Body?) -> (part: Body?, key: String)? {
            let body = part ?? core
            for line in body.lines() where line.isObject {
                if line.kind == Self.soundKind {
                    if JSON(stored: line.attributes)["fileId"].string == fileId { return (part, line.key) }
                    continue
                }
                for inner in body.parts(key: line.key) {
                    if let inner = body.openPart(key: line.key, id: inner.id), let found = find(in: inner) { return found }
                }
            }
            return nil
        }
        return find(in: nil)
    }

    /// Gives a sound its new file. Returns whether the sound is still there.
    @discardableResult
    public func changeSound(_ fileId: String, to nextId: String) -> Bool {
        guard let found = findSound(fileId) else { return false }
        edit(found.part) { $0.setAttributes(key: found.key, attributes: JSON.object(["fileId": .string(nextId)]).text) }
        return true
    }

    /// Puts a sound at the end of the text.
    public func addSound(_ fileId: String, name: String) {
        guard let last = core.lines().last else { return }
        let sound: JSON = ["type": .string(Self.soundKind), "attrs": ["fileId": .string(fileId), "caption": .string(name)]]
        _ = try? edit { try $0.insertBlocks(key: last.key, depth: 0, blocks: JSON.array([sound, ["type": "paragraph"]]).text) }
    }

    public func removeSound(_ fileId: String) {
        guard let found = findSound(fileId) else { return }
        edit(found.part) { $0.removeBlock(key: found.key) }
    }
}

/// What was heard in sounds, until the hub has it. The hub takes it only once it has the sound.
@MainActor public final class UnsentTranscripts {
    private static let key = "memo-transcripts"

    private let defaults: UserDefaults
    private var sending: Set<String> = []

    public init(_ defaults: UserDefaults) { self.defaults = defaults }

    public private(set) var all: [String: [SpokenPart]] {
        get { defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode([String: [SpokenPart]].self, from: $0) } ?? [:] }
        set { defaults.set(newValue.isEmpty ? nil : try? JSONEncoder().encode(newValue), forKey: Self.key) }
    }

    public func add(_ parts: [SpokenPart], of fileId: String) { all[fileId] = parts }
    public func removeAll() { all = [:] }

    /// Sends everything whose sound has arrived. `onSent` gets the id of each.
    public func send(to hub: HubClient, files: FileStore, onSent: @escaping (String) -> Void) {
        for (fileId, parts) in all where sending.insert(fileId).inserted {
            Task {
                defer { sending.remove(fileId) }
                guard await files.waitForArrival(fileId) else { return }
                do {
                    try await hub.writeTranscript(fileId, parts)
                    all[fileId] = nil
                    onSent(fileId)
                } catch {
                    Log.error("받아쓴 글을 보내지 못했다", error)
                }
            }
        }
    }
}
