import MemoKit
import SwiftUI

extension MemoSession {
    /// Those who have to do with a page and whose names this device knows: the user and whoever shares it.
    func people(of page: MemoPage) -> [MemoPerson] {
        let others = sharing.access[page.id]?.people ?? page.share.map { [$0.owner] } ?? []
        return [MemoPerson(id: account.id, name: account.name, image: nil)] + others.filter { $0.id != account.id }
    }

    /// Says what somebody who has to do with a page is called.
    func name(of id: String, on page: MemoPage, _ words: Words) -> String {
        id == account.id ? words("database.me") : people(of: page).first { $0.id == id }?.name ?? words("database.somebody")
    }
}

/// Who takes care of a memo, and whether somebody has checked it.
struct PageCheckLine: View {
    let page: MemoPage
    var onOpen: (() -> Void)?
    @Environment(MemoSession.self) private var session
    @Environment(\.words) private var words

    var body: some View {
        if page.ownerId != nil || page.verification != nil {
            if let onOpen {
                Button(action: onOpen) { Hovering { line($0 ? Tone.ink : .mutedInk) } }.buttonStyle(.plain)
            } else {
                line(.mutedInk)
            }
        }
    }

    private func line(_ tone: Tone) -> some View {
        let isOver = page.isCheckOver(on: Day.today)
        return FlowLayout(spacing: 12, lineSpacing: 4) {
            if page.verification != nil { part(isOver ? .badgeAlert : .badgeCheck, describeCheck(isOver)).foregroundStyle(isOver ? .destructive : tone) }
            if let ownerId = page.ownerId {
                part(
                    .userRound,
                    ownerId == session.account.id ? words("check.isMine") : words("check.isOwner", ["name": .text(session.name(of: ownerId, on: page, words))])
                )
                .foregroundStyle(tone)
            }
        }
        .contentShape(.rect)
    }

    private func part(_ icon: IconName, _ text: String) -> some View {
        HStack(spacing: 6) {
            Icon(icon, size: 14)
            Text(verbatim: text).text(.xxs)
        }
    }

    private func describeCheck(_ isOver: Bool) -> String {
        let day = page.verification?.until.map { Day.noon(String($0.prefix(10))).formatted(.dateTime.year().month(.wide).day().locale(words.language.locale)) }
        if isOver, let day { return words("check.isOver", ["day": .text(day)]) }
        let checkerId = page.verification?.by
        let checked =
            checkerId == nil ? words("check.isChecked")
            : checkerId == session.account.id ? words("check.isCheckedByMe")
            : words("check.isCheckedBy", ["name": .text(session.name(of: checkerId ?? "", on: page, words))])
        return day.map { "\(checked) · \(words("check.isCheckedUntil", ["day": .text($0)]))" } ?? checked
    }
}

/// Writes down who takes care of a memo and until when it can be relied on.
struct PageCheckDialog: View {
    private enum Period: String, CaseIterable {
        case none = "None"
        case week = "Week"
        case month = "Month"
        case quarter = "Quarter"
        case day = "Day"

        var days: Int? {
            switch self {
            case .none, .day: nil
            case .week: 7
            case .month: 30
            case .quarter: 90
            }
        }
    }

    let page: MemoPage
    @State private var ownerId: String?
    @State private var isChecked: Bool
    @State private var period: Period
    @State private var day: String?
    @State private var isChoosingDay = false
    @Commands private var commands
    @Environment(MemoSession.self) private var session
    @Environment(\.dismissFloating) private var dismiss
    @Environment(\.words) private var words

    private var before: String? { page.verification?.until.map { String($0.prefix(10)) } }

    init(page: MemoPage) {
        self.page = page
        let before = page.verification?.until.map { String($0.prefix(10)) }
        _ownerId = State(initialValue: page.ownerId)
        _isChecked = State(initialValue: page.verification != nil)
        _period = State(initialValue: before == nil ? .none : .day)
        _day = State(initialValue: before)
    }

    private var ownerIds: [String] {
        var ids = session.people(of: page).map(\.id)
        if let ownerId = page.ownerId, !ids.contains(ownerId) { ids.append(ownerId) }
        return ids
    }

    var body: some View {
        DialogFrame(words("check.title"), description: words("check.description")) {
            VStack(alignment: .leading, spacing: 16) {
                FormField(words("check.owner")) {
                    OptionBox(
                        label: words("check.owner"),
                        options: [(String?.none, words("check.ownerNone"))] + ownerIds.map { ($0, session.name(of: $0, on: page, words)) }, value: ownerId
                    ) { ownerId = $0 }
                }
                FormField(words("check.state")) {
                    Segments(
                        label: words("check.state"), options: [(false, .text(words("check.notChecked"))), (true, .text(words("check.checked")))], value: isChecked
                    ) { isChecked = $0 }
                }
                if isChecked { until }
            }
            .padding(16)
        } footer: {
            BoxButton(words("cancel"), look: .outline, action: dismiss)
            BoxButton(words("check.submit"), action: submit)
        }
    }

    private var until: some View {
        FormField(words("check.until")) {
            VStack(alignment: .leading, spacing: 8) {
                Segments(label: words("check.until"), options: Period.allCases.map { ($0, .text(words("check.until\($0.rawValue)"))) }, value: period) { next in
                    period = next
                    if next == .day { day = day ?? Day.today }
                }
                if period == .day { DayBox(label: words("check.untilDate"), day: day) { day = $0 } }
            }
        }
    }

    private func submit() {
        let until = period == .day ? day : period.days.map { Day.adding($0, to: Day.today) }
        // The hub writes down anew who has checked a memo, so what does not change is left out.
        let isSame = page.verification != nil && isChecked && until == before
        commands.setCheck(page, ownerId: ownerId, verification: isSame ? nil : .some(isChecked ? ["until": .optional(until)] : .null))
        dismiss()
    }
}

/// A field for a day, with the month below it.
struct DayBox: View {
    let label: String
    let day: String?
    let onChange: (String) -> Void
    @State private var isOpen = false

    var body: some View {
        Button { isOpen.toggle() } label: {
            HStack(spacing: 8) {
                Icon(.calendar, size: 14).foregroundStyle(.mutedInk)
                Text(verbatim: day.map(Moment.brief(day:)) ?? "").text(.xs, .regular, .mono).monospacedDigit().foregroundStyle(.ink)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .frame(height: Hand.field)
            .overlay { RoundedRectangle(cornerRadius: 2).strokeBorder(.field) }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityValue(day ?? "")
        .box(isPresented: $isOpen) {
            MonthCalendar(selected: day) { next in
                onChange(next)
                isOpen = false
            }
            .frame(width: 256)
        }
    }
}
