import Foundation
import Testing

@testable import MemoKit

private func makeProperty(_ type: String, options: [String] = []) -> JSON {
    ["id": .string(type), "type": .string(type), "name": .string(type), "position": "a0", "options": .array(options.map { ["id": .string($0), "name": .string($0), "position": "a0"] })]
}

private let source = MemoSource(raw: [
    "id": "rsvp", "databaseId": "db",
    "properties": [makeProperty("title"), makeProperty("select", options: ["yes", "no"]), makeProperty("text"), makeProperty("checkbox"), makeProperty("formula")],
])

private func makeView(_ config: JSON = [:]) -> MemoView { MemoView(raw: ["id": "view", "sourceId": "rsvp", "type": "form", "config": config]) }

private func makeQuestion(_ propertyId: String, after deciding: String? = nil, _ anyOf: [String] = []) -> FormQuestion {
    var question = FormQuestion(propertyId: propertyId)
    question.shownIf = deciding.map { .init(propertyId: $0, anyOf: anyOf) }
    return question
}

struct FormTests {
    @Test func anUntouchedFormAsksForEverythingItCan() {
        let form = source.form(of: makeView())
        #expect(form.questions.map(\.propertyId) == ["title", "select", "text", "checkbox"])
        #expect(form.questions.map(\.isRequired) == [true, false, false, false])
    }

    @Test func questionsStayInTheOrderThatDecides() {
        let settled = FormLook.settle([makeQuestion("text", after: "select", ["yes"]), makeQuestion("select"), makeQuestion("select"), makeQuestion("title", after: "select", ["yes"])])
        #expect(settled.map(\.propertyId) == ["text", "select", "title"])
        #expect(settled.map { $0.shownIf != nil } == [false, false, true])
    }

    @Test func anAnswerToAQuestionThatIsGoneCountsForNothing() {
        var form = FormLook(raw: [:])
        form.questions = [makeQuestion("select"), makeQuestion("checkbox", after: "select", ["yes"]), makeQuestion("text", after: "checkbox", ["true"])]
        let questions = source.questions(of: form)
        var answers = FormAnswers()
        answers.values = ["select": .select("yes"), "checkbox": .checkbox(true)]
        #expect(questions.shown(with: answers).map(\.id) == ["select", "checkbox", "text"])
        answers.values["select"] = .select("no")
        #expect(questions.shown(with: answers).map(\.id) == ["select"])
    }

    @Test func aFormClosesAtItsEnd() {
        var form = FormLook(raw: ["isOpen": true])
        #expect(form.isReceiving())
        form.closesAt = "2026-01-10T14:55:00.000Z"
        #expect(form.isReceiving(at: Moment.read("2026-01-10T14:54:00Z")!))
        #expect(!form.isReceiving(at: Moment.read("2026-01-10T14:56:00Z")!))
    }
}

struct OptionDraftTests {
    private let options = ["a", "b"].enumerated().map { PropertyOption(raw: ["id": .string($1), "name": .string($1), "color": "gray", "group": nil, "position": .string("a\($0)")]) }

    @Test func onlyWhatChangedGoesToTheHub() {
        var drafts = options.map(OptionDraft.init)
        #expect(drafts.steps(from: options).isEmpty)
        drafts[1].name = " c "
        #expect(drafts.steps(from: options) == [.change("b", ["name": "c"])])
        drafts.remove(at: 0)
        #expect(drafts.steps(from: options) == [.remove("a"), .change("b", ["name": "c"])])
    }

    @Test func aNewOptionNeedsANameOfItsOwn() {
        var drafts = options.map(OptionDraft.init).adding(nil)
        #expect(drafts[2].color == .brown)
        #expect(drafts[2].position > "a1")
        #expect(drafts.new.isEmpty)
        drafts[2].name = "A"
        #expect(drafts.hasEarlierNamesake(2))
        #expect(drafts.new.isEmpty)
        drafts[2].name = "d"
        #expect(drafts.new.map { $0["name"] } == ["d"])
    }

    @Test func aMovedOptionStandsBetweenItsNeighbors() {
        let drafts = options.map(OptionDraft.init).adding(nil).placing(2, at: 0)
        #expect(drafts.map(\.position) == drafts.map(\.position).sorted())
        #expect(drafts[1].id == "a")
    }

    @Test func aDefaultThatSaysNothingIsLeftOut() {
        let type = PropertyType.multiSelect
        #expect(type.cleanDefault(["default": ["multi_select": ["a", "x"]]], optionIds: ["a"]) == ["default": ["multi_select": ["a"]]])
        #expect(type.cleanDefault(["default": ["multi_select": ["x"]]], optionIds: ["a"]) == [:])
        #expect(PropertyType.text.cleanDefault(["default": ["text": " "]], optionIds: []) == [:])
    }
}

struct RowLayoutTests {
    @Test func fillingsOfOtherTemplatesStay() {
        let source = MemoSource(raw: ["id": "s", "settings": ["templates": ["one": ["day": "today"], "two": ["day": "now"]]]])
        #expect(source.filling(of: "day", in: "two") == .now)
        #expect(source.fillings(setting: "day", of: "one", to: nil) == ["one": [:], "two": ["day": "now"]])
        #expect(source.fillings(setting: "owner", of: "one", to: .me) == ["one": ["day": "today", "owner": "me"], "two": ["day": "now"]])
    }
}
