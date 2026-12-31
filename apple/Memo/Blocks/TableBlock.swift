import MemoKit
import SwiftUI

/// The cells of a table that are chosen together.
struct TableChoice: Equatable {
    var rows: ClosedRange<Int>
    var columns: ClosedRange<Int>
}

/// What can be done with the table that the caret is in.
struct TableCommands {
    static let steps: [(id: String, line: TableLine, step: Int)] = [
        ("rowUp", .row, -1), ("rowDown", .row, 1), ("columnLeft", .column, -1), ("columnRight", .column, 1),
    ]

    let model: BlockModel
    let shape: TableShape
    let row: Int
    let column: Int

    /// `nil` when the caret is in no table.
    init?(_ model: BlockModel) {
        guard model.kind == "table" else { return nil }
        let shape = model.table
        guard let part = model.parts.first(where: { model.isActive($0) }), let cell = shape.cell(path: part.path.map(Int.init)) else { return nil }
        self.init(model: model, shape: shape, row: cell.row, column: cell.column)
    }

    init(model: BlockModel, shape: TableShape, row: Int, column: Int) {
        (self.model, self.shape, self.row, self.column) = (model, shape, row, column)
    }

    private var rows: ClosedRange<Int> { model.tableChoice?.rows ?? row...row }
    private var columns: ClosedRange<Int> { model.tableChoice?.columns ?? column...column }
    private var whole: TableShape { TableShape(model.content) }

    private func change(row: Int? = nil, column: Int? = nil, _ block: JSON?) {
        guard let block else { return }
        model.tableChoice = nil
        model.exchange(block)
        model.focusCell(row: row ?? self.row, column: column ?? self.column)
    }

    func move(_ line: TableLine, from: Int, to: Int) {
        guard shape.canMove(line, from: from, to: to) else { return }
        change(row: line == .row ? to : nil, column: line == .column ? to : nil, whole.moving(line, from: from, to: to))
    }

    func stepActions(_ words: Words, _ line: TableLine? = nil) -> [MenuAction] {
        Self.steps.filter { line == nil || $0.line == line }.map { id, line, step in
            let index = line == .row ? row : column
            return MenuAction(id, words("tableAction.\(id)"), isDisabled: !shape.canMove(line, from: index, to: index + step)) {
                move(line, from: index, to: index + step)
            }
        }
    }

    func addActions(_ words: Words, _ line: TableLine) -> [MenuAction] {
        let (before, after) = line == .row ? ("rowBefore", "rowAfter") : ("columnBefore", "columnAfter")
        let range = line == .row ? rows : columns
        func add(at index: Int) {
            change(row: line == .row ? index : nil, column: line == .column ? index : nil, whole.inserting(line, at: index))
        }
        return [
            MenuAction(before, words("tableAction.\(before)")) { add(at: range.lowerBound) },
            MenuAction(after, words("tableAction.\(after)")) { add(at: range.upperBound + 1) },
        ]
    }

    func removeAction(_ words: Words, _ line: TableLine) -> MenuAction {
        let id = line == .row ? "deleteRow" : "deleteColumn"
        return MenuAction(id, words("tableAction.\(id)"), isDestructive: true) {
            let range = line == .row ? rows : columns
            guard let next = whole.removing(line, range) else { return model.remove() }
            let place = min(range.lowerBound, shape.count(of: line) - range.count - 1)
            change(row: line == .row ? place : nil, column: line == .column ? place : nil, next)
        }
    }

    /// All of them, for the menu of the bar.
    func actions(_ words: Words) -> [MenuAction] {
        let merged = shape.merging(rows: rows, columns: columns) != nil
        let cell = shape.cell(row: row, column: column)
        let isSplit = cell.map { $0.rows > 1 || $0.columns > 1 } ?? false
        var steps = stepActions(words)
        steps[0].isApart = true
        return addActions(words, .row) + addActions(words, .column) + steps + [
            MenuAction("headerRow", words("tableAction.headerRow"), isApart: true, isOn: shape.isHeader(.row)) { change(whole.togglingHeader(.row)) },
            MenuAction("headerColumn", words("tableAction.headerColumn"), isOn: shape.isHeader(.column)) { change(whole.togglingHeader(.column)) },
            MenuAction("mergeOrSplit", words("tableAction.mergeOrSplit"), isDisabled: !merged && !isSplit) {
                if merged {
                    change(row: rows.lowerBound, column: columns.lowerBound, whole.merging(rows: rows, columns: columns))
                } else if let cell = whole.cell(row: row, column: column) {
                    change(whole.splitting(cell))
                }
            },
            MenuAction("toText", words("tableAction.toText"), isApart: true) { model.exchange(whole.paragraphs) },
            removeAction(words, .row), removeAction(words, .column),
            MenuAction("deleteTable", words("tableAction.deleteTable"), isDestructive: true) { model.remove() },
        ]
    }
}

/// Lays the cells of a table out. A cell can cover several rows and columns.
private struct TableLayout: Layout {
    struct Place: LayoutValueKey, Equatable {
        static let defaultValue = Place()
        var row = 0, column = 0, rows = 1, columns = 1
    }

    let widths: [Double]
    let rowCount: Int

    private func measure(_ subviews: Subviews) -> [Double] {
        var heights = Array(repeating: 0.0, count: rowCount)
        for subview in subviews {
            let place = subview[Place.self]
            let height = subview.sizeThatFits(ProposedViewSize(width: width(of: place), height: nil)).height
            let rows = place.row..<min(rowCount, place.row + place.rows)
            let missing = height - heights[rows].reduce(0, +)
            if missing > 0, let last = rows.last { heights[last] += missing }
        }
        return heights
    }

    private func width(of place: Place) -> Double { widths[place.column..<min(widths.count, place.column + place.columns)].reduce(0, +) }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout [Double]) -> CGSize {
        cache = measure(subviews)
        return CGSize(width: widths.reduce(0, +), height: cache.reduce(0, +))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout [Double]) {
        for subview in subviews {
            let place = subview[Place.self]
            let origin = CGPoint(x: bounds.minX + widths[..<place.column].reduce(0, +), y: bounds.minY + cache[..<place.row].reduce(0, +))
            let height = cache[place.row..<min(rowCount, place.row + place.rows)].reduce(0, +)
            subview.place(at: origin, proposal: ProposedViewSize(width: width(of: place), height: height))
        }
    }

    func makeCache(subviews: Subviews) -> [Double] { measure(subviews) }

    /// How wide columns are that the user has given no width: as wide as their text, or less when there is no room for all of it.
    static func solve(natural: [Double], set: [Double?], available: Double) -> [Double] {
        let least = 96.0
        let wanted = zip(natural, set).map { natural, set in max(least, set ?? natural) }
        let fixed = zip(wanted, set).reduce(0) { $0 + ($1.1 == nil ? 0 : $1.0) }
        let open = zip(wanted, set).filter { $1 == nil }.map(\.0)
        let (most, minimum) = (open.reduce(0, +), least * Double(open.count))
        let room = max(available - fixed, minimum)
        guard most > room else { return wanted }
        let share = most > minimum ? (room - minimum) / (most - minimum) : 0
        return zip(wanted, set).map { wanted, set in set == nil ? (least + (wanted - least) * share).rounded(.down) : wanted }
    }
}

struct TableBlock: View {
    let model: BlockModel
    @State private var available = 0.0
    @State private var resizing: (column: Int, width: Double)?
    @State private var cellFrames: [Int: CGRect] = [:]

    private nonisolated static let space = "table"

    var body: some View {
        let shape = model.table
        let widths = widths(shape)
        ThinScroll(.horizontal) {
            TableLayout(widths: widths, rowCount: shape.rows) {
                ForEach(Array(zip(model.parts, shape.cells)), id: \.0.id) { part, cell in
                    if let editor = model.editor(of: part) {
                        cellView(editor, cell, model.tableChoice)
                            .layoutValue(key: TableLayout.Place.self, value: .init(row: cell.row, column: cell.column, rows: cell.rows, columns: cell.columns))
                    }
                }
            }
            .background(.card)
            .overlay(alignment: .topLeading) {
                Rectangle().fill(.border).frame(height: 1).frame(maxHeight: .infinity, alignment: .top)
                Rectangle().fill(.border).frame(width: 1).frame(maxWidth: .infinity, alignment: .leading)
            }
            #if os(macOS)
                .overlay(alignment: .topLeading) { if model.isEditable { ColumnEdges(widths: widths, resizing: $resizing) { setWidth($0, $1) } } }
                .overlay(alignment: .topLeading) { if let commands { TableGrips(commands: commands, widths: widths, frames: rowFrames(shape)) } }
                .padding(.leading, 6)
                .padding(.top, 6)
                .padding(.trailing, 2)
                .padding(.bottom, 4)
            #else
                .padding(.vertical, 4)
            #endif
            .coordinateSpace(.named(Self.space))
        }
        #if os(macOS)
            .padding(.leading, -6)
            .padding(.top, -2)
        #endif
        .onGeometryChange(for: Double.self) { $0.size.width } action: { available = $0 }
    }

    private var commands: TableCommands? { model.isEditable && model.isWriting ? TableCommands(model) : nil }

    private func widths(_ shape: TableShape) -> [Double] {
        var set = shape.widths
        if let resizing, set.indices.contains(resizing.column) { set[resizing.column] = resizing.width }
        var natural = Array(repeating: 96.0, count: shape.columns)
        for (part, cell) in zip(model.parts, shape.cells) where cell.columns == 1 {
            natural[cell.column] = max(natural[cell.column], (model.editor(of: part)?.naturalWidth ?? 0) + 26)
        }
        #if os(macOS)
            return TableLayout.solve(natural: natural, set: set, available: available - 8)
        #else
            return TableLayout.solve(natural: natural, set: set, available: available)
        #endif
    }

    /// Where each row begins and ends, by the cells that are in one row only.
    private func rowFrames(_ shape: TableShape) -> [ClosedRange<Double>] {
        (0..<shape.rows).map { row in
            let index = shape.cells.firstIndex { $0.row == row && $0.rows == 1 } ?? shape.cells.firstIndex { $0.row == row } ?? 0
            let frame = cellFrames[index] ?? .zero
            return Double(frame.minY)...Double(max(frame.minY, frame.maxY))
        }
    }

    private func setWidth(_ column: Int, _ width: Double) { model.exchange(TableShape(model.content).settingWidth(width, of: column)) }

    private func cellView(_ editor: BodyEditor, _ cell: TableShape.Cell, _ choice: TableChoice?) -> some View {
        let isChosen = choice.map { $0.rows.contains(cell.row) && $0.columns.contains(cell.column) } ?? false
        let paint = OptionColor(cell.node["attrs"]["background"])?.paint
        let index = model.table.cells.firstIndex(of: cell) ?? 0
        let mark = model.parts.first { $0.path.map(Int.init) == cell.path }.flatMap(model.change)
        return PartText(editor: editor)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .padding([.trailing, .bottom], 1)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background { if let paint { Rectangle().fill(paint.faded(0.18)) } else if cell.isHeader { Rectangle().fill(.muted.mixed(0.45, with: .card)) } }
            .background(alignment: .leading) {
                if let mark, let tone = mark.tone {
                    Rectangle().fill(tone.faded(mark.share))
                    if cell.column == 0 { Rectangle().fill(tone).frame(width: mark.width) }
                }
            }
            .overlay { if isChosen { Rectangle().fill(Tone.selection).allowsHitTesting(false) } }
            .overlay(alignment: .trailing) { Hairline(isVertical: true) }
            .overlay(alignment: .bottom) { Hairline() }
            .contentShape(.rect)
            .onTapGesture { editor.view?.takeFocus() }
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.space)) } action: { frame in
                #if os(macOS)
                    cellFrames[index] = frame
                #endif
            }
    }
}

#if os(macOS)
    /// The edges between columns, which can be dragged.
    private struct ColumnEdges: View {
        let widths: [Double]
        @Binding var resizing: (column: Int, width: Double)?
        let onChange: (Int, Double) -> Void

        var body: some View {
            ZStack(alignment: .topLeading) {
                ForEach(widths.indices, id: \.self) { column in
                    Hovering { isHovered in
                        Rectangle().fill(isHovered || resizing?.column == column ? Tone.signal : .clear).frame(width: 1).frame(maxHeight: .infinity)
                            .frame(width: 7).contentShape(.rect)
                    }
                    .pointerStyle(.columnResize)
                    .gesture(
                        DragGesture(minimumDistance: 1, coordinateSpace: .global)
                            .onChanged { drag in resizing = (column, max(96, start(column) + drag.translation.width)) }
                            .onEnded { _ in
                                if let resizing { onChange(resizing.column, resizing.width) }
                                (resizing, startWidth) = (nil, nil)
                            }
                    )
                    .offset(x: widths[...column].reduce(0, +) - 4)
                }
            }
        }

        @State private var startWidth: Double?

        private func start(_ column: Int) -> Double {
            if let startWidth { return startWidth }
            startWidth = widths[column]
            return widths[column]
        }
    }

    /// The grips of the row and the column that the caret is in. They can be dragged, and a press opens a menu.
    private struct TableGrips: View {
        let commands: TableCommands
        let widths: [Double]
        let frames: [ClosedRange<Double>]
        @State private var openLine: TableLine?
        @State private var drop: (line: TableLine, index: Int)?
        @Environment(\.words) private var words

        private var top: Double { frames.first?.lowerBound ?? 0 }

        var body: some View {
            if frames.indices.contains(commands.row), widths.indices.contains(commands.column) {
                let row = frames[commands.row]
                let left = widths[..<commands.column].reduce(0, +)
                ZStack(alignment: .topLeading) {
                    grip(.row).offset(x: -6, y: (row.lowerBound + row.upperBound) / 2 - top - 10)
                    grip(.column).offset(x: left + widths[commands.column] / 2 - 10, y: -6)
                    if let drop { dropLine(drop.line, drop.index) }
                }
            }
        }

        private func grip(_ line: TableLine) -> some View {
            let isOpen = Binding { openLine == line } set: { openLine = $0 ? line : nil }
            return Hovering { isHovered in
                Icon(line == .row ? .gripVertical : .gripHorizontal, size: 12)
                    .foregroundStyle(isHovered ? Tone.ink : .mutedInk)
                    .frame(width: line == .row ? 12 : 20, height: line == .row ? 20 : 12)
                    .background(Tone.background)
                    .overlay { Rectangle().strokeBorder(.border) }
                    .contentShape(.rect)
            }
            .gesture(
                DragGesture(minimumDistance: 4, coordinateSpace: .named("table"))
                    .onChanged { drag in drop = findDrop(line, line == .row ? drag.location.y : drag.location.x).map { (line, $0) } }
                    .onEnded { _ in
                        if let drop { commands.move(line, from: line == .row ? commands.row : commands.column, to: drop.index) }
                        drop = nil
                    }
            )
            .onTapGesture {
                let (rows, columns) = (0...(commands.shape.rows - 1), 0...(commands.shape.columns - 1))
                commands.model.tableChoice =
                    line == .row
                    ? TableChoice(rows: commands.row...commands.row, columns: columns) : TableChoice(rows: rows, columns: commands.column...commands.column)
                openLine = line
            }
            .accessibilityLabel(words("tableGrip.\(line.rawValue)"))
            .accessibilityAddTraits(.isButton)
            .box(isPresented: isOpen) {
                MenuFrame { MenuRows(actions: commands.stepActions(words, line) + commands.addActions(words, line) + [commands.removeAction(words, line)]) }
            }
        }

        private func findDrop(_ line: TableLine, _ place: Double) -> Int? {
            let from = line == .row ? commands.row : commands.column
            var index = 0
            if line == .row {
                index = frames.firstIndex { place < $0.upperBound } ?? frames.count - 1
            } else {
                var end = 0.0
                index = widths.firstIndex { width in
                    end += width
                    return place < end
                } ?? widths.count - 1
            }
            return commands.shape.canMove(line, from: from, to: index) ? index : nil
        }

        @ViewBuilder private func dropLine(_ line: TableLine, _ index: Int) -> some View {
            let from = line == .row ? commands.row : commands.column
            if line == .row, frames.indices.contains(index) {
                Rectangle().fill(.signal).frame(width: widths.reduce(0, +), height: 1)
                    .offset(y: (index > from ? frames[index].upperBound : frames[index].lowerBound) - top)
            } else if widths.indices.contains(index) {
                Rectangle().fill(.signal).frame(width: 1, height: (frames.last?.upperBound ?? 0) - top)
                    .offset(x: widths[..<(index > from ? index + 1 : index)].reduce(0, +))
            }
        }
    }
#endif
