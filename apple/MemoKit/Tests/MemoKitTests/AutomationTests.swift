import Foundation
import Testing

@testable import MemoKit

@Suite struct AutomationTests {
    private func read(_ actions: String, trigger: String = #"{"type":"button"}"#, more: String = "") throws -> Automation? {
        let json: JSON = try JSONDecoder().decode(JSON.self, from: Data(#"{"id":"a","pageId":"p","sourceId":null,"name":"정리","trigger":\#(trigger),"actions":\#(actions)\#(more)}"#.utf8))
        return Automation(json)
    }

    private func property(_ type: PropertyType) throws -> MemoProperty {
        try JSONDecoder().decode(MemoProperty.self, from: Data(#"{"id":"\#(type.rawValue)","sourceId":"s","name":"이름","type":"\#(type.rawValue)","config":{},"position":"a0","options":[]}"#.utf8))
    }

    @Test func leavesOutWhatItCannotRead() throws {
        #expect(try read(#"[{"type":"archive"}]"#) != nil)
        #expect(try read(#"[{"type":"archive"},{"type":"brand_new"}]"#) == nil)
        #expect(try read(#"[{"type":"set_values","values":{"x":{"unheard":1}}}]"#) == nil)
        #expect(try read("[]", trigger: #"{"type":"moon"}"#) == nil)
    }

    @Test func keepsWhatItReads() throws {
        let trigger = #"{"type":"rows","on":["added","edited"],"propertyIds":["x"],"filter":null}"#
        let automation = try #require(try read(#"[{"type":"set_values","title":null,"values":{"x":null,"y":{"take":"now"},"z":{"formula":"1+1"}}}]"#, trigger: trigger))
        #expect(automation.actions[0].values == ["x": .empty, "y": .taken(.now), "z": .formula("1+1")])
        #expect(automation.actions[0].cleaned.raw["values"] == .object(["x": .null, "y": ["take": "now"], "z": ["formula": "1+1"]]))
        guard case .rows(let rows) = automation.trigger else { return #expect(Bool(false)) }
        #expect(rows == RowsTrigger(events: [.added, .edited], propertyIds: ["x"]))
        #expect(automation.trigger.json["filter"].isNull && automation.trigger.json["on"].strings == ["added", "edited"])
    }

    @Test func saysWhyItHasStopped() throws {
        #expect(try read("[]", more: #","isActive":false,"failure":{"error":{"code":"MEMO_NOT_ALLOWED"}}"#)?.failure == "MEMO_NOT_ALLOWED")
        #expect(try read("[]", more: #","isActive":false,"failure":{}"#)?.hasStopped == true)
        #expect(try read("[]")?.hasStopped == false)
    }

    @Test func putsTheLastInsertionInFirst() throws {
        let insert = { (text: String, place: String) in #"{"type":"insert","markdown":"\#(text)","place":"\#(place)"}"# }
        let automation = try read("[\(insert("1", "below")),\(insert("2", "end")),\(insert("3", "below")),\(insert("4", "end"))]")
        #expect(automation?.insertions.map(\.markdown) == ["3", "1", "2", "4"])
    }

    @Test func offersWhatFits() throws {
        let ofRow = AutomationKind(.rows(RowsTrigger()), isOfRows: true)
        let ofText = AutomationKind(.button, isOfRows: false)
        let ofTime = AutomationKind(.time(.tomorrow), isOfRows: true)
        #expect(ofRow.actions.first == .setValues && !ofRow.actions.contains(.open))
        #expect(ofText.actions.last == .insert && !ofText.actions.contains(.archive))
        #expect(!ofTime.actions.contains(.setValues))
        #expect(try property(.date).ways(in: ofRow) == [.fixed, .today, .now, .formula, .empty])
        #expect(try property(.person).ways(in: ofTime) == [.fixed, .empty])
        #expect(try property(.relation).ways(in: ofText) == [.fixed, .empty])
    }

    @Test func isReadyOnceAllIsSaid() {
        for kind in AutomationAction.Kind.allCases {
            #expect(AutomationAction(kind, sourceId: "s").isReady == [.addRow, .archive, .addPage].contains(kind), "\(kind)")
        }
        var open = AutomationAction(.open)
        open.address = "example.com"
        #expect(open.isReady)
        open.address = "javascript:alert(1)"
        #expect(!open.isReady)
    }

    @Test func givesNothingForAnEmptyText() {
        var action = AutomationAction(.addRow, sourceId: "s")
        action.values = ["a": .fixed(.text("")), "b": .fixed(.multiSelect([])), "c": .fixed(.number(0))]
        #expect(action.cleaned.values == ["a": .empty, "b": .empty, "c": .fixed(.number(0))])
    }
}
