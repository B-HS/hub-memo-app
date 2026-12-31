import MemoKit
import SwiftUI

extension PropertyType {
    nonisolated var icon: IconName {
        switch self {
        case .title: .type
        case .text: .text
        case .number: .hash
        case .select: .tag
        case .multiSelect: .listChecks
        case .status: .circleDot
        case .date: .calendar
        case .person, .createdBy, .editedBy: .user
        case .files: .paperclip
        case .checkbox: .checkSquare
        case .url: .link2
        case .email: .atSign
        case .phone: .phone
        case .place: .mapPin
        case .relation: .waypoints
        case .rollup: .search
        case .formula: .sigma
        case .uniqueId: .calculator
        case .createdTime, .editedTime: .clock
        case .button: .circlePlay
        case .verification: .badgeCheck
        }
    }
}

extension MemoProperty {
    /// What a rollup or a formula comes to looks like the property that it is.
    nonisolated var icon: IconName { (madeBy ?? type)?.icon ?? .text }
}

extension ViewType {
    nonisolated var icon: IconName {
        switch self {
        case .table: .table2
        case .board: .columns3
        case .list: .list
        case .gallery: .layoutGrid
        case .calendar: .calendar
        case .timeline: .chartNoAxesGantt
        case .chart: .chartColumn
        case .map: .map
        case .feed: .rows3
        case .form: .clipboardList
        case .dashboard: .layoutDashboard
        }
    }
}

extension OptionColor {
    /// Quiet enough for text on it, and opaque, because the frozen cells of a table lie over the others.
    var rowFill: Tone { paint.mixed(0.16, with: .background) }
}

/// A small name in a frame. It gets shorter where there is less room.
private struct Chip<Mark: View>: View {
    let name: String
    var maxWidth: CGFloat? = nil
    @ViewBuilder let mark: () -> Mark

    var body: some View {
        HStack(spacing: 6) {
            mark()
            Text(verbatim: name).lineLimit(1)
        }
        .text(.xxs, .medium)
        .foregroundStyle(.ink)
        .padding(.horizontal, 6)
        .frame(height: 20)
        .overlay { RoundedRectangle(cornerRadius: 2).strokeBorder(.border) }
        .frame(maxWidth: maxWidth, alignment: .leading)
    }
}

/// An option of a property. The square has its color, and the name says the same without it.
struct OptionChip: View {
    let name: String
    let color: OptionColor?
    init(_ option: PropertyOption) { (name, color) = (option.name, option.color) }
    init(name: String, color: OptionColor?) { (self.name, self.color) = (name, color) }

    var body: some View { Chip(name: name) { RoundedRectangle(cornerRadius: 1).fill((color ?? .gray).paint).frame(width: 8, height: 8) } }
}

/// A row that a relation leads to.
struct RowChip: View {
    let name: String
    var body: some View { Chip(name: name) { Icon(.fileText, size: 12).foregroundStyle(.mutedInk) } }
}

struct PersonChip: View {
    let name: String
    var body: some View { Chip(name: name) { Icon(.user, size: 12).foregroundStyle(.mutedInk) } }
}

/// A number as a part of a whole, as a bar or a ring.
private struct NumberShape: View {
    let number: Double
    let format: JSON

    var body: some View {
        let whole = format["full"].number ?? (format["unit"].string == "percent" ? 1 : 100)
        let share = whole > 0 ? min(max(number / whole, 0), 1) : 0
        if format["shape"].string == "ring" {
            ZStack {
                Circle().stroke(.ink.faded(0.2), lineWidth: 2)
                Circle().trim(from: 0, to: share).stroke(.ink, lineWidth: 2).rotationEffect(.degrees(-90))
            }
            .padding(1)
            .frame(width: 14, height: 14)
            .accessibilityHidden(true)
        } else {
            GeometryReader { room in
                Rectangle().fill(.muted)
                Rectangle().fill((format["color"].string.flatMap(OptionColor.init) ?? .blue).paint).frame(width: room.size.width * share)
            }
            .frame(minWidth: 32, maxWidth: .infinity)
            .frame(height: 4)
            .accessibilityHidden(true)
        }
    }
}

/// What a row has in a property, as it is read.
struct ValueView: View {
    let property: MemoProperty
    let value: RowValue?
    /// Shows everything on several lines instead of the beginning on one.
    var isWrapped = false
    @Texts private var texts
    @Environment(\.words) private var words

    var body: some View {
        if property.type == .checkbox {
            CheckMark(isOn: value?.isChecked ?? false).accessibilityLabel(texts.checked(value?.isChecked ?? false))
        } else if let value {
            if property.hasOptions {
                chips { ForEach(property.options(of: value)) { OptionChip($0) } }
            } else {
                shown(value)
            }
        }
    }

    @ViewBuilder private func shown(_ value: RowValue) -> some View {
        let format = property.config["number"]
        switch value {
        case .relation(let ids): chips { ForEach(ids, id: \.self) { RowChip(name: texts.page($0)) } }
        case .person(let ids): chips { ForEach(ids, id: \.self) { PersonChip(name: texts.person($0)) } }
        case .verification(let verification):
            let isOver = verification.isOver(on: Day.today)
            Badge(text: texts.value(value, of: property), icon: isOver ? .badgeAlert : .badgeCheck, look: isOver ? .warning : .success)
        case .date(let date) where date.reminder != nil:
            HStack(spacing: 6) {
                line(value)
                Icon(.bell, size: 12).foregroundStyle(.mutedInk).accessibilityLabel(words("reminder"))
            }
        case .number(let number) where format["shape"].string == "bar" || format["shape"].string == "ring":
            HStack(spacing: 8) {
                NumberShape(number: number, format: format)
                line(value).fixedSize()
            }
        default: line(value)
        }
    }

    private func line(_ value: RowValue) -> some View {
        let isCounted = switch value { case .number, .date: true default: false }
        return Text(verbatim: texts.value(value, of: property)).font(.memo(12, .regular, isCounted ? .mono : .sans)).monospacedDigit().lineLimit(isWrapped ? nil : 1)
            .fixedSize(horizontal: false, vertical: isWrapped)
    }

    @ViewBuilder private func chips(@ViewBuilder _ chips: () -> some View) -> some View {
        if isWrapped { FlowLayout(spacing: 4, lineSpacing: 4) { chips() } } else { HStack(spacing: 4) { chips() } }
    }
}

/// The square of a checkbox that something around it changes.
struct CheckMark: View {
    let isOn: Bool

    var body: some View {
        RoundedRectangle(cornerRadius: 2).fill(isOn ? Tone.strong : .clear).overlay { RoundedRectangle(cornerRadius: 2).strokeBorder(isOn ? Tone.strong : .field) }
            .overlay { if isOn { Icon(.check, size: 12).foregroundStyle(.onStrong) } }
            .frame(width: 16, height: 16)
    }
}

/// The name of a group, as a chip when it is an option.
struct GroupLabel: View {
    let key: GroupKey
    let view: ViewGrouping
    @Texts private var texts

    var body: some View {
        if let option = view.property.options.first(where: { .text($0.id) == key }) {
            OptionChip(option)
        } else {
            Text(verbatim: texts.name(of: key, in: view)).text(.xs, .medium).foregroundStyle(.ink).lineLimit(1)
        }
    }
}
