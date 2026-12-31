import MemoKit

extension Words {
    /// Words a condition, such as "edited in the last 7 days".
    func label(of condition: MemoCondition) -> String {
        switch condition {
        case .tag(let operation, let names):
            self("condition.tag.\(operation.rawValue)", ["names": .text(names.map { "#\($0)" }.joined(separator: ", "))])
        case .on(let field, let day): self("condition.\(verb(field))On", ["date": .text(day.replacing("-", with: "."))])
        case .within(let field, .this(let unit)): self("condition.\(verb(field))This", ["unit": .text(unit.rawValue)])
        case .within(let field, .last(let count, let unit)), .within(let field, .next(let count, let unit)):
            self("condition.\(verb(field))Last", ["count": .count(count), "unit": .text(unit.rawValue)])
        case .hasAttachment: self("condition.hasFile")
        case .attachment(let kinds):
            self("condition.hasKind", ["kinds": .text(kinds.map { self("condition.attachmentKind.\($0.rawValue)") }.joined(separator: ", "))])
        case .checklist(let state): self("condition.checklist.\(state.rawValue)")
        case .pinned(let isOn): self(isOn ? "condition.pinned" : "condition.notPinned")
        case .favorite(let isOn): self(isOn ? "condition.favorite" : "condition.notFavorite")
        case .text(let words): self("condition.text", ["text": .text(words)])
        }
    }

    private func verb(_ field: MemoCondition.DateField) -> String { field == .editedAt ? "edited" : "created" }
}
