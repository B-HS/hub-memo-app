import Foundation

/// A question as somebody sees it who is about to answer.
public struct OpenQuestion: Hashable, Sendable, Identifiable {
    public let property: MemoProperty
    public let question: FormQuestion

    public var id: String { property.id }
    public var type: PropertyType { property.type ?? .text }
    /// Without a text of its own a question has the name of its property.
    public var text: String { question.text.flatMap { $0.isEmpty ? nil : $0 } ?? property.name }
}

/// What somebody has written so far. The answer to the question about the title is not a value.
public struct FormAnswers: Hashable, Sendable {
    public var title = ""
    public var values: [String: RowValue] = [:]
    public init() {}
}

extension FormLook {
    /// What somebody can answer who knows nothing of the database.
    public static let askedTypes: Set<PropertyType> = [.title, .text, .number, .select, .multiSelect, .status, .date, .checkbox, .url, .email, .phone, .place]
    /// The answers that can decide whether a later question is there.
    public static let decidingTypes: Set<PropertyType> = [.select, .status, .multiSelect, .checkbox]

    /// Whether somebody can answer it at `now`.
    public func isReceiving(at now: Date = .now) -> Bool {
        isOpen && (closesAt.flatMap(Moment.read).map { $0 > now } ?? true)
    }

    /// Only what was asked before can decide whether a question is there, and no property is asked for twice.
    public static func settle(_ questions: [FormQuestion]) -> [FormQuestion] {
        questions.reduce(into: []) { kept, question in
            guard !kept.contains(where: { $0.propertyId == question.propertyId }) else { return }
            var question = question
            if let condition = question.shownIf, condition.anyOf.isEmpty || !kept.contains(where: { $0.propertyId == condition.propertyId }) { question.shownIf = nil }
            kept.append(question)
        }
    }
}

extension MemoSource {
    /// The properties that a form can ask for.
    public var askedProperties: [MemoProperty] { shownProperties.filter { $0.madeBy == nil && $0.type.map(FormLook.askedTypes.contains) == true } }

    /// A form that nobody has touched yet asks for everything that it can.
    public func form(of view: MemoView) -> FormLook {
        guard view.config["form"].object == nil else { return view.look.form }
        var form = FormLook(raw: [:])
        form.questions = askedProperties.map(FormQuestion.init(asking:))
        return form
    }

    /// The questions of a form whose properties are still there.
    public func questions(of form: FormLook) -> [OpenQuestion] {
        let properties = askedProperties
        return form.questions.compactMap { question in properties.first { $0.id == question.propertyId }.map { OpenQuestion(property: $0, question: question) } }
    }
}

extension FormQuestion {
    public init(asking property: MemoProperty) {
        self.init(propertyId: property.id)
        (isRequired, isLong, isDropdown) = (property.type == .title, false, false)
    }

    fileprivate func isMet(by values: [String: RowValue]) -> Bool {
        guard let shownIf else { return true }
        return switch values[shownIf.propertyId] {
        case .select(let id)?, .status(let id)?: shownIf.anyOf.contains(id)
        case .multiSelect(let ids)?: ids.contains(where: shownIf.anyOf.contains)
        case .checkbox(let isOn)?: shownIf.anyOf.contains(isOn ? "true" : "false")
        case nil: shownIf.anyOf.contains("false")
        default: false
        }
    }
}

extension [OpenQuestion] {
    /// The questions that are there with these answers. An answer to a question that is gone counts for nothing.
    public func shown(with answers: FormAnswers) -> [OpenQuestion] {
        var counted: [String: RowValue] = [:]
        return filter { open in
            guard open.question.isMet(by: counted) else { return false }
            counted[open.id] = answers.values[open.id]
            return true
        }
    }
}
