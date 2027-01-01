import Foundation
import MemoCore
import Testing

@testable import MemoKit

@Suite @MainActor struct SoundTests {
    private func makeBody(_ blocks: JSON) throws -> MemoBody {
        let core = try Body.open(updates: [])
        let place = BodyPoint(key: core.lines()[0].key, at: 0)
        _ = try core.paste(from: place, to: place, blocks: blocks.text)
        return MemoBody(viewing: core, of: "p1")
    }

    private func kinds(_ body: MemoBody) -> [String] { body.core.lines().map(\.kind) }

    @Test func aRecordingGetsItsFileWhereverItStands() throws {
        let body = try makeBody([
            ["type": "paragraph", "content": [["type": "text", "text": "앞"]]],
            ["type": "columnList", "content": [
                ["type": "column", "content": [["type": "paragraph"]]],
                ["type": "column", "content": [["type": "audio", "attrs": ["fileId": "new", "caption": "녹음"]], ["type": "paragraph"]]],
            ]],
        ])
        #expect(body.changeSound("new", to: "f1"))
        #expect(!body.changeSound("new", to: "f2"))
        body.removeSound("f1")
        #expect(!body.changeSound("f1", to: "f2"))
        #expect(kinds(body).contains("columnList"))
    }

    @Test func aSoundThatCouldNotGoOnStandsAtTheEnd() throws {
        let body = try makeBody([["type": "bulletList", "content": [["type": "listItem", "content": [["type": "paragraph", "content": [["type": "text", "text": "끝"]]]]]]]])
        body.addSound("f1", name: "녹음")
        #expect(kinds(body).suffix(2) == ["audio", "paragraph"])
        #expect(body.core.lines().suffix(2).map(\.path.count) == [0, 0])
        #expect(body.changeSound("f1", to: "f2"))
    }

    @Test func whatWasHeardWaitsOnTheDevice() throws {
        let defaults = try #require(UserDefaults(suiteName: "sounds-\(UUID().uuidString)"))
        UnsentTranscripts(defaults).add([SpokenPart(startMs: 0, endMs: 900, text: "안녕하세요")], of: "f1")
        let kept = UnsentTranscripts(defaults)
        #expect(kept.all["f1"]?.first?.shifted(by: 1000) == SpokenPart(startMs: 1000, endMs: 1900, text: "안녕하세요"))
        kept.removeAll()
        #expect(UnsentTranscripts(defaults).all.isEmpty)
    }

    @Test func questionsHaveTheTimesOfWhatWasSaid() {
        let said = [SpokenPart(startMs: 65_000, endMs: 66_000, text: "정합시다")]
        #expect(SoundQuestion.summary.messages(about: said, name: "회의").last?.content == "# 회의\n\n[1:05] 정합시다")
        let minutes = SoundQuestion.minutes(notes: "- 예산").messages(about: said, name: "회의")
        #expect(minutes.last?.content.hasPrefix("<notes>\n- 예산\n</notes>\n\n# 회의") == true)
        #expect(minutes.first?.content.hasPrefix("You write the minutes") == true)
        #expect(SoundTime.format(3725) == "1:02:05")
    }
}
