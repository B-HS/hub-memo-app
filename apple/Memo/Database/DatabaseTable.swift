import MemoKit
import SwiftUI

/// The rows of a source as a table that is used like a spreadsheet: the arrow keys move, Enter and typing change, Shift chooses several cells, and what is
/// copied goes to other spreadsheets and comes from them. Only the rows near the screen are drawn.
struct DatabaseTable: View {
    static let checkWidth = 36.0
    static let headHeight = 32.0
    static let rowHeight = 36.0
    private static let pastedLimit = 500
    private static let widths: [PropertyType: Double] = [.title: 260, .checkbox: 88, .number: 120, .date: 150, .uniqueId: 100, .verification: 200]

    struct Column: Identifiable {
        let inView: PropertyInView
        let width: Double
        var property: MemoProperty { inView.property }
        var id: String { inView.id }
    }

    /// Where the rows are that can be seen, for what the pointer does across several of them.
    private final class RowPlaces { var ranges: [String: ClosedRange<Double>] = [:] }

    /// Tells several tables of one view apart.
    let label: String
    let view: ShownView
    let lines: [RowLine]
    /// All rows, those that are folded away included. They count in what stands below the columns.
    let rows: [MemoPage]
    let drag: RowDrag
    let colors: RowColors
    /// What new rows need to be in this table.
    var values: [String: JSON] = [:]

    @State private var range: GridRange?
    @State private var hasFocus = false
    @State private var writing: GridWriting?
    @State private var form: GridWriting?
    @State private var fillTo: Int?
    @State private var pressed: GridCell?
    @State private var resized: (id: String, width: Double)?
    @State private var activeFrame: CGRect?
    @State private var isRevealing = false
    @State private var isFootHovered = false
    @State private var places = RowPlaces()
    @State private var space = UUID()
    @Texts private var texts
    @Environment(MemoSession.self) private var session
    @AutomationTools private var automations
    @Environment(PlaneControl.self) private var plane
    @Environment(\.planeSize) private var planeSize
    @Environment(\.people) private var people
    @Environment(\.words) private var words

    private var tools: DatabaseCommands { view.tools }
    private var columns: [Column] {
        view.source.visibleProperties(in: view.view).map { column in
            Column(inView: column, width: resized?.id == column.id ? resized?.width ?? 0 : column.shown.width ?? column.property.type.flatMap { Self.widths[$0] } ?? 160)
        }
    }
    /// The checkboxes and the first column stay in sight where there is room for others beside them.
    private var isFrozen: Bool { planeSize.width >= 640 }

    var body: some View {
        let columns = columns
        let shape = GridShape(rowIds: lines.map(\.id), propertyIds: columns.map(\.id))
        let bounds = range.flatMap(shape.bounds)
        let width = columns.reduce(Self.checkWidth) { $0 + $1.width }
        VStack(alignment: .leading, spacing: 0) {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(Array(lines.enumerated()), id: \.element.id) { index, line in
                    row(line, index, columns, shape, bounds, width)
                }
            }
            .padding(.top, Self.headHeight)
            .overlay(alignment: .topLeading) {
                head(columns, width).frame(maxHeight: .infinity, alignment: .top).sticksToTop(height: Self.headHeight + Self.rowHeight)
            }
            .overlay(alignment: .topLeading) { field(columns, shape) }
            .environment(\.gridSpace, space)
            .coordinateSpace(.named(space))
            .zIndex(1)
            if !view.view.look.calculations.isEmpty { foot(columns, width) }
            if !view.isReadOnly { addButton(columns, width) }
        }
        .frame(minWidth: width, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label)
        .onChange(of: view.view.id) { (range, writing, form, hasFocus) = (nil, nil, nil, false) }
    }

    // MARK: - Rows

    private func row(_ line: RowLine, _ index: Int, _ columns: [Column], _ shape: GridShape, _ bounds: GridBounds?, _ width: Double) -> some View {
        HStack(spacing: 0) {
            HStack(spacing: 0) {
                checkCell(line.page)
                if let first = columns.first { cell(line, index, first, 0, shape, bounds) }
            }
            .sticksToSide(isFrozen)
            .zIndex(1)
            ForEach(Array(columns.enumerated().dropFirst()), id: \.element.id) { position, column in cell(line, index, column, position, shape, bounds) }
        }
        .frame(width: width, alignment: .leading)
        .frame(minHeight: Self.rowHeight)
        .fixedSize(horizontal: false, vertical: true)
        .onGeometryChange(for: ClosedRange<Double>.self) { [space] in
            let frame = $0.frame(in: .named(space))
            return Double(frame.minY)...Double(max(frame.minY, frame.maxY))
        } action: { places.ranges[line.id] = $0 }
        .actionMenu { view.actions(for: line.page, among: view.isSorted ? [] : view.neighbors(of: line.page, in: rows)) }
        .rowMoves(view, drag, line.page, among: rows, isDragged: false)
    }

    private func checkCell(_ page: MemoPage) -> some View {
        Hovering { isHovered in
            Checkbox(label: words("database.chooseRow", ["name": .text(words.name(of: page))]), isOn: view.state.chosenIds.contains(page.id)) { isOn in
                if isOn { view.state.chosenIds.insert(page.id) } else { view.state.chosenIds.remove(page.id) }
            }
            .disabled(view.isReadOnly)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .leading) {
                if isHovered, !view.isReadOnly, !view.isSorted, !Platform.isTouched {
                    Icon(.gripVertical, size: 12).foregroundStyle(.mutedInk).frame(width: 10).frame(maxHeight: .infinity).contentShape(.rect)
                        .rowDrag(drag, page.id, isFixed: false)
                }
            }
        }
        .frame(width: Self.checkWidth)
        .frame(maxHeight: .infinity)
        .background(page.id == view.openedRowId ? Tone.ink.mixed(0.08, with: .background) : .background)
        .modifier(CellLines())
    }

    @ViewBuilder private func cell(_ line: RowLine, _ row: Int, _ column: Column, _ position: Int, _ shape: GridShape, _ bounds: GridBounds?) -> some View {
        let (page, property) = (line.page, column.property)
        let place = GridCell(page.id, property.id)
        let isActive = range?.to == place && bounds != nil
        let filled = fillTo.flatMap { end in bounds.map { GridBounds(rows: $0.rows.lowerBound...max($0.rows.upperBound, end), columns: $0.columns) } } ?? bounds
        let isChosen = filled?.contains(row, position) ?? false
        let color = colors.color(of: page, property.id) ?? colors.color(of: page)
        CellContent(line: line, property: property, isWrapped: column.inView.shown.isWrapped, isTree: view.source.parentProperty != nil, isReadOnly: view.isReadOnly) { view.onRowOpen(page.id) }
            .padding(.horizontal, 10)
            .padding(.vertical, column.inView.shown.isWrapped ? 8 : 0)
            .frame(width: column.width, alignment: property.type == .number ? .trailing : .leading)
            .frame(maxHeight: .infinity)
            .clipped()
            .background(
                isChosen ? Tone.ink.mixed(0.06, with: .background) : page.id == view.openedRowId ? .ink.mixed(0.08, with: .background) : color?.rowFill ?? .background
            )
            .modifier(CellLines())
            .overlay {
                if isActive {
                    Rectangle().strokeBorder(.ink).allowsHitTesting(false)
                        .onGeometryChange(for: ActivePlace.self) { [space] in ActivePlace(frame: $0.frame(in: .named(space)), visible: $0.bounds(of: .scrollView) ?? .zero) } action: {
                            show($0, isFirst: position == 0, columns)
                        }
                }
            }
            .overlay(alignment: .bottomTrailing) { if hasFillHandle(row, position, bounds) { fillHandle(columns, shape) } }
            .contentShape(.rect)
            .modifier(CellPress(isMouse: !Platform.isTouched) { press(place, column, shape, isAgain: isActive) } onReach: { reach($0, columns) } onEnd: { pressed = nil })
            .box(isPresented: Binding(get: { form?.cell == place }, set: { if !$0, form?.cell == place { closeForm() } })) {
                ValueForm(rowId: page.id, property: property, initialText: form?.text ?? "", isLocked: view.isLocked)
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel(property.name)
            .accessibilityValue(texts.cell(page, property))
            .accessibilityAddTraits(isChosen ? [.isButton, .isSelected] : .isButton)
    }

    private nonisolated struct ActivePlace: Equatable { var frame, visible: CGRect }

    /// Follows the chosen cell with the field, and brings it into sight when a key went there.
    private func show(_ place: ActivePlace, isFirst: Bool, _ columns: [Column]) {
        activeFrame = place.frame
        guard isRevealing, place.visible != .zero else { return }
        isRevealing = false
        let frozen = isFrozen && !isFirst ? Self.checkWidth + (columns.first?.width ?? 0) : 0
        let (size, seen) = (place.frame.size, place.visible)
        let x = isFirst && isFrozen ? 0 : seen.minX + frozen > 0 ? -(seen.minX + frozen) : max(0, size.width - seen.maxX)
        let y = seen.minY + Self.headHeight > 0 ? -(seen.minY + Self.headHeight) : max(0, size.height - seen.maxY)
        plane.move(x: x, y: y)
    }

    // MARK: - Choosing

    private func page(_ cell: GridCell) -> MemoPage? { lines.first { $0.id == cell.rowId }?.page }
    private func property(_ cell: GridCell) -> MemoProperty? { view.source.property(cell.propertyId) }

    private func choose(_ next: GridRange, byKey shape: GridShape? = nil) {
        if let shape {
            // A row that is far away is not drawn yet, so the table goes near it first.
            if places.ranges[next.to.rowId] == nil || !isDrawn(next.to.rowId), let from = range.flatMap({ shape.rowIds.firstIndex(of: $0.to.rowId) }), let to = shape.rowIds.firstIndex(of: next.to.rowId) {
                plane.move(y: Double(to - from) * Self.rowHeight)
            }
            isRevealing = true
        }
        (range, hasFocus) = (next, true)
    }

    private func isDrawn(_ rowId: String) -> Bool {
        guard let active = activeFrame, let place = places.ranges[rowId] else { return false }
        return abs(place.lowerBound - active.minY) < planeSize.height
    }

    private func press(_ cell: GridCell, _ column: Column, _ shape: GridShape, isAgain: Bool) {
        let (isWider, isDouble) = PressedKeys.current
        pressed = cell
        if isWider, let range { return choose(GridRange(from: range.from, to: cell)) }
        choose(GridRange(cell))
        if column.property.type == .checkbox { _ = toggle(cell) } else if isDouble || isAgain && (Platform.isTouched || !column.property.isTextEdited) {
            if column.property.isTextEdited || !toggle(cell) { edit(cell) }
        }
    }

    private func reach(_ point: CGPoint, _ columns: [Column]) {
        guard pressed != nil, let range, let cell = cell(at: point, columns), cell != range.to else { return }
        self.range = GridRange(from: range.from, to: cell)
    }

    /// The cell at a place in the table.
    private func cell(at point: CGPoint, _ columns: [Column]) -> GridCell? {
        guard let rowId = rowId(at: point.y) else { return nil }
        var edge = Self.checkWidth
        for column in columns {
            edge += column.width
            if point.x < edge { return GridCell(rowId, column.id) }
        }
        return columns.last.map { GridCell(rowId, $0.id) }
    }

    private func rowId(at height: Double) -> String? { lines.first { places.ranges[$0.id]?.contains(height) == true }?.id }

    // MARK: - Changing

    /// What a press or a key does with a cell that has nothing to open. Returns whether there was something to do.
    private func toggle(_ cell: GridCell) -> Bool {
        guard !view.isReadOnly, let page = page(cell), let property = property(cell), property.isWritten else { return false }
        let value = page.value(of: property)
        switch property.type {
        case .checkbox: tools.changeCell(page, property, value == nil ? .checkbox(true) : nil)
        case .person where people.isEmpty: tools.changeCell(page, property, value == nil ? .person([tools.store.userId]) : nil)
        default: return false
        }
        return true
    }

    private func edit(_ cell: GridCell, _ text: String? = nil) {
        guard !view.isReadOnly, let page = page(cell), let property = property(cell), property.hasEditor(among: people) else { return }
        range = GridRange(cell)
        if property.isTextEdited {
            writing = GridWriting(cell: cell, text: text ?? page.value(of: property)?.written ?? "")
            hasFocus = true
        } else {
            form = GridWriting(cell: cell, text: text ?? "")
            hasFocus = false
        }
    }

    private func closeForm() {
        form = nil
        hasFocus = true
    }

    private func save(_ cell: GridCell, _ text: String) {
        guard let page = page(cell), let property = property(cell), text != page.value(of: property)?.written ?? "" else { return }
        if property.type == .title { return tools.changeCell(page, property, .text(text)) }
        if case .value(let value) = WrittenValue.read(text, as: property) { tools.changeCell(page, property, value) }
    }

    private func finish(_ text: String, _ step: GridStep, _ shape: GridShape) {
        guard let cell = writing?.cell ?? range?.to else { return }
        writing = nil
        save(cell, text)
        let next: GridCell? = switch step {
        case .down: shape.cell(.down, from: cell)
        case .next: shape.neighbor(of: cell, isBack: false)
        case .former: shape.neighbor(of: cell, isBack: true)
        case .stay: nil
        }
        if let next { choose(GridRange(next), byKey: shape) }
    }

    private func chosenCells(_ columns: [Column], _ bounds: GridBounds) -> [(page: MemoPage, property: MemoProperty)] {
        lines[bounds.rows].flatMap { line in columns[bounds.columns].map { (line.page, $0.property) } }
    }

    private func clear(_ columns: [Column], _ bounds: GridBounds) {
        tools.changeCells(chosenCells(columns, bounds).filter(\.property.isWritten).map { CellChange(page: $0.page, property: $0.property, value: nil) })
    }

    // MARK: - The clipboard

    private func copy(_ columns: [Column], _ bounds: GridBounds) {
        Clipboard.copy(GridText.write(lines[bounds.rows].map { line in columns[bounds.columns].map { texts.cell(line.page, $0.property) } }))
    }

    /// `nil` when the text is nothing that the property can have.
    private static func read(_ text: String, _ property: MemoProperty) -> RowValue?? {
        if property.type == .title { return .some(.text(text)) }
        guard property.isWritten, case .value(let value) = WrittenValue.read(text, as: property) else { return nil }
        return .some(value)
    }

    /// One pasted cell fills everything that is chosen. More lines than there are rows make new ones.
    private func paste(_ text: String, _ columns: [Column], _ bounds: GridBounds) {
        let pasted = Array(GridText.read(text).prefix(Self.pastedLimit))
        guard !pasted.isEmpty else { return }
        let isRepeated = pasted.count == 1 && pasted[0].count == 1
        let count = pasted.count == 1 ? bounds.rows.count : pasted.count
        let targets = lines[bounds.rows.lowerBound...].prefix(count)
        tools.changeCells(
            targets.enumerated().flatMap { index, line in
                let cells = pasted[index % pasted.count]
                let width = isRepeated ? bounds.columns.count : cells.count
                return columns[bounds.columns.lowerBound...].prefix(width).enumerated().compactMap { index, column in
                    Self.read(cells[isRepeated ? 0 : index], column.property).map { CellChange(page: line.page, property: column.property, value: $0) }
                }
            })
        for cells in pasted.dropFirst(targets.count).prefix(count - targets.count) {
            var (title, own) = ("", values)
            for (text, column) in zip(cells, columns[bounds.columns.lowerBound...]) {
                guard let value = Self.read(text, column.property) else { continue }
                if column.property.type == .title { title = text } else { own[column.id] = value?.json }
            }
            view.addRow(own, title: title)
        }
    }

    // MARK: - Drawing on

    private func hasFillHandle(_ row: Int, _ position: Int, _ bounds: GridBounds?) -> Bool {
        !view.isReadOnly && !Platform.isTouched && writing == nil && bounds?.rows.upperBound == row && bounds?.columns.upperBound == position
    }

    /// Draws the chosen cells on over the rows below, as spreadsheets do.
    private func fillHandle(_ columns: [Column], _ shape: GridShape) -> some View {
        Rectangle().fill(.ink).overlay { Rectangle().strokeBorder(.background) }.frame(width: 8, height: 8).offset(x: 2, y: 2).contentShape(.rect.inset(by: -3))
            .highPriorityGesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .named(space))
                    .onChanged { drag in
                        guard let bounds = range.flatMap(shape.bounds), let id = rowId(at: drag.location.y), let index = shape.rowIds.firstIndex(of: id) else { return }
                        fillTo = max(index, bounds.rows.upperBound)
                    }
                    .onEnded { _ in
                        defer { fillTo = nil }
                        guard let bounds = range.flatMap(shape.bounds), let end = fillTo, end > bounds.rows.upperBound else { return }
                        tools.changeCells(
                            (bounds.rows.upperBound + 1...end).flatMap { index in
                                let from = lines[bounds.rows.lowerBound + (index - bounds.rows.upperBound - 1) % bounds.rows.count].page
                                return columns[bounds.columns].map(\.property).filter(\.isWritten).map {
                                    CellChange(page: lines[index].page, property: $0, value: from.value(of: $0))
                                }
                            })
                    })
            .accessibilityHidden(true)
    }

    // MARK: - The keyboard

    @ViewBuilder private func field(_ columns: [Column], _ shape: GridShape) -> some View {
        if let cell = range?.to, let frame = activeFrame, let property = property(cell), hasFocus {
            let isFirst = columns.first?.id == cell.propertyId
            #if os(macOS)
                GridField(
                    isWriting: writing != nil, text: writing?.text ?? "", isTyped: property.isTextEdited, isReadOnly: view.isReadOnly,
                    hasLines: property.type == .text, isMono: property.type == .number, label: property.name
                ) { run($0, columns, shape) } onLetter: { _ in
                    type(cell, property)
                } onStart: {
                    writing = GridWriting(cell: cell, text: "")
                } onEnd: { text, step in
                    finish(text, step, shape)
                } onCancel: {
                    writing = nil
                } onBlur: {
                    hasFocus = false
                }
                .placed(frame, minWidth: writing == nil ? 0 : 160)
                .sticksToSide(isFrozen && isFirst)
            #else
                if let writing {
                    GridField(text: writing.text, hasLines: property.type == .text, isMono: property.type == .number, keyboard: property.keyboard, label: property.name) {
                        finish($0, $1, shape)
                    }
                    .id(writing.cell)
                    .placed(frame, minWidth: 160)
                }
            #endif
        }
    }

    #if os(macOS)
        /// Opens the box of a cell, which gets the letter that was typed as soon as it has the keyboard.
        private func type(_ cell: GridCell, _ property: MemoProperty) {
            guard property.hasOptions || property.type == .relation else { return }
            let event = NSApp.currentEvent
            edit(cell)
            Task {
                try? await Task.sleep(for: .milliseconds(80))
                if let event { NSApp.postEvent(event, atStart: false) }
            }
        }

        private func run(_ command: GridCommand, _ columns: [Column], _ shape: GridShape) -> Bool {
            guard let range, let bounds = shape.bounds(of: range) else { return false }
            let cell = range.to
            switch command {
            case .move(let key, let isToEdge, let isWider):
                let to = shape.cell(key, from: cell, isToEdge: isToEdge)
                choose(isWider ? GridRange(from: range.from, to: to) : GridRange(to), byKey: shape)
            case .next(let isBack): if let next = shape.neighbor(of: cell, isBack: isBack) { choose(GridRange(next), byKey: shape) }
            case .press:
                if let page = page(cell), let id = property(cell)?.automationId {
                    if !view.isReadOnly { automations.press(id, of: view.stored.databaseId, rowId: page.id) }
                } else if !toggle(cell) {
                    edit(cell)
                }
            case .open: view.onRowOpen(cell.rowId)
            case .clear: clear(columns, bounds)
            case .chooseAll: if let first = shape.first, let last = shape.last { self.range = GridRange(from: last, to: first) }
            case .narrow: self.range = GridRange(cell)
            case .fold(let isOpen):
                if let line = lines.first(where: { $0.id == cell.rowId }), line.isOpen == !isOpen { session.setRow(cell.rowId, isOpen: isOpen) }
            case .copy(let isCut):
                copy(columns, bounds)
                if isCut { clear(columns, bounds) }
            case .paste(let text): paste(text, columns, bounds)
            }
            return true
        }
    #endif

    // MARK: - Head and foot

    private func head(_ columns: [Column], _ width: Double) -> some View {
        HStack(spacing: 0) {
            HStack(spacing: 0) {
                chooseAll.frame(width: Self.checkWidth, height: Self.headHeight).background(.muted.mixed(0.45, with: .background)).modifier(CellLines())
                if let first = columns.first { columnHead(first, columns) }
            }
            .sticksToSide(isFrozen)
            .zIndex(1)
            ForEach(columns.dropFirst()) { columnHead($0, columns) }
        }
        .frame(width: width, height: Self.headHeight, alignment: .leading)
    }

    private var chooseAll: some View {
        let ids = Set(lines.map(\.id))
        let chosen = ids.intersection(view.state.chosenIds).count
        return Checkbox(label: words("database.chooseAll"), isOn: chosen == 0 ? false : chosen == ids.count ? true : nil) { _ in
            if chosen == ids.count { view.state.chosenIds.subtract(ids) } else { view.state.chosenIds.formUnion(ids) }
        }
        .disabled(view.isReadOnly || ids.isEmpty)
    }

    private func columnHead(_ column: Column, _ columns: [Column]) -> some View {
        ColumnHead(view: view, column: column, columns: columns) { width in
            resized = (column.id, width)
        } onWidthSave: { width in
            resized = nil
            change(column) { $0.width = width }
        }
    }

    private func change(_ column: Column, _ change: (inout ShownProperty) -> Void) {
        tools.changeLook(of: view.view) { look in
            look.properties = view.source.arranged(in: view.view).map { other in
                var shown = other.shown
                if other.id == column.id { change(&shown) }
                return shown
            }
        }
    }

    private func foot(_ columns: [Column], _ width: Double) -> some View {
        func cell(_ column: Column) -> some View {
            CalculationMenu(view: view, property: column.property, rows: rows, isShown: isFootHovered || Platform.isTouched).frame(width: column.width, height: Self.headHeight - 1)
                .background(.background)
        }
        return VStack(spacing: 0) {
            HStack(spacing: 0) {
                HStack(spacing: 0) {
                    Rectangle().fill(.background).frame(width: Self.checkWidth)
                    if let first = columns.first { cell(first) }
                }
                .sticksToSide(isFrozen)
                .zIndex(1)
                ForEach(columns.dropFirst(), content: cell)
            }
            Hairline()
        }
        .frame(width: width, height: Self.headHeight, alignment: .leading)
        .onHover { isFootHovered = $0 }
    }

    private func addButton(_ columns: [Column], _ width: Double) -> some View {
        Button { add(columns) } label: {
            Hovering { isHovered in
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 8) {
                        Icon(.plus, size: 14)
                        Text(verbatim: words("database.addRow")).text(.xs)
                    }
                    .padding(.horizontal, 12)
                    .frame(maxHeight: .infinity)
                    .sticksToSide(isFrozen)
                    Hairline()
                }
                .foregroundStyle(isHovered ? Tone.ink : .mutedInk)
                .frame(width: width, height: Self.rowHeight, alignment: .leading)
                .background(isHovered ? Tone.muted.faded(0.4) : .clear)
                .contentShape(.rect)
            }
        }
        .buttonStyle(.plain)
    }

    /// Without a template the title of the new row is written in the table.
    private func add(_ columns: [Column]) {
        if view.defaultTemplate != nil { return view.startRow(values) }
        let id = view.addRow(values)
        guard let first = columns.first else { return }
        let cell = GridCell(id, first.id)
        range = GridRange(cell)
        guard first.property.type == .title else { return }
        // The row is among the lines the next time that the table is drawn.
        Task { edit(cell) }
    }
}

/// Which keys are held with a press, and whether it is the second one.
private enum PressedKeys {
    static var current: (isShift: Bool, isDouble: Bool) {
        #if os(macOS)
            guard let event = NSApp.currentEvent else { return (false, false) }
            return (event.modifierFlags.contains(.shift), event.type == .leftMouseDown && event.clickCount == 2)
        #else
            (false, false)
        #endif
    }
}

/// A mouse chooses with the press and goes on over other cells. A finger only taps, because it scrolls otherwise.
private struct CellPress: ViewModifier {
    let isMouse: Bool
    let onPress: () -> Void
    let onReach: (CGPoint) -> Void
    let onEnd: () -> Void
    @State private var isPressed = false
    @Environment(\.gridSpace) private var space

    init(isMouse: Bool, onPress: @escaping () -> Void, onReach: @escaping (CGPoint) -> Void, onEnd: @escaping () -> Void) {
        (self.isMouse, self.onPress, self.onReach, self.onEnd) = (isMouse, onPress, onReach, onEnd)
    }

    func body(content: Content) -> some View {
        if isMouse {
            content.gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: space.map { .named($0) } ?? .local)
                    .onChanged { drag in
                        if isPressed { return onReach(drag.location) }
                        isPressed = true
                        onPress()
                    }
                    .onEnded { _ in
                        isPressed = false
                        onEnd()
                    })
        } else {
            content.onTapGesture {
                onPress()
                onEnd()
            }
        }
    }
}

extension EnvironmentValues {
    /// The coordinates of the table around a cell.
    @Entry var gridSpace: UUID?
}

/// The lines at the lower and the right edge of a cell.
struct CellLines: ViewModifier {
    func body(content: Content) -> some View {
        content.overlay(alignment: .trailing) { Hairline(isVertical: true).allowsHitTesting(false) }
            .overlay(alignment: .bottom) { Hairline().allowsHitTesting(false) }
    }
}

extension View {
    fileprivate func placed(_ frame: CGRect, minWidth: Double) -> some View {
        self.frame(width: max(frame.width, minWidth), height: frame.height).overlay { Rectangle().strokeBorder(minWidth > 0 ? Tone.ring : .clear).allowsHitTesting(false) }
            .offset(x: frame.minX, y: frame.minY)
    }
}

extension MemoProperty {
    #if os(iOS)
        fileprivate var keyboard: UIKeyboardType {
            switch type {
            case .number: .decimalPad
            case .phone: .phonePad
            case .url: .URL
            case .email: .emailAddress
            default: .default
            }
        }
    #endif
}

extension RowValue {
    /// Where a press on the value goes outside of the app.
    var address: URL? {
        switch self {
        case .url(let text) where !text.isEmpty: URL(string: text.range(of: "^https?://", options: [.regularExpression, .caseInsensitive]) == nil ? "https://\(text)" : text)
        case .email(let text) where !text.isEmpty: URL(string: "mailto:\(text)")
        case .phone(let text) where !text.isEmpty: URL(string: "tel:\(text.filter { !$0.isWhitespace })")
        case .place(let place): URL(string: place.place.address)
        default: nil
        }
    }
}

/// What a cell shows. The title of the row opens it.
private struct CellContent: View {
    private static let depthStep = 20.0

    let line: RowLine
    let property: MemoProperty
    let isWrapped: Bool
    let isTree: Bool
    let isReadOnly: Bool
    let onOpen: () -> Void
    @Environment(\.openURL) private var openURL
    @Environment(\.words) private var words

    var body: some View {
        Hovering { isHovered in
            HStack(spacing: 6) {
                if property.type == .title {
                    if isTree { BranchToggle(row: line.page, isOpen: line.isOpen).padding(.leading, Double(line.depth) * Self.depthStep) }
                    Button(action: onOpen) { Hovering { RowTitle(page: line.page, isWrapped: isWrapped).underline($0) } }.buttonStyle(.plain)
                    if isHovered {
                        Spacer(minLength: 0)
                        Icon(.panelRight, size: 14).foregroundStyle(.mutedInk)
                    }
                } else if property.automationId != nil {
                    RowButton(page: line.page, property: property, isDisabled: isReadOnly)
                } else {
                    let value = line.page.value(of: property)
                    ValueView(property: property, value: value, isWrapped: isWrapped).allowsHitTesting(false)
                    if let address = value?.address, isHovered || Platform.isTouched {
                        Spacer(minLength: 0)
                        Button { openURL(address) } label: { Icon(.externalLink, size: 12).foregroundStyle(.mutedInk).contentShape(.rect.inset(by: -6)) }.buttonStyle(.plain)
                            .accessibilityLabel(words("database.openLink"))
                    }
                }
            }
            .text(.xs)
            .foregroundStyle(.ink)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: property.type == .number ? .trailing : .leading)
            .contentShape(.rect)
        }
    }
}

/// What the values of a column come to. A press chooses another calculation.
struct CalculationMenu: View {
    let view: ShownView
    let property: MemoProperty
    let rows: [MemoPage]
    let isShown: Bool
    @Texts private var texts
    @Environment(\.words) private var words

    private var chosen: CalculationFunction? { view.view.look.calculations.first { $0.propertyId == property.id }?.function }

    var body: some View {
        if view.isLocked {
            text
        } else {
            BoxMenu {
                MenuRows(
                    actions: [MenuAction("none", words("database.calculationNone"), isOn: chosen == nil) { choose(nil) }]
                        + CalculationFunction.list(for: property.madeBy ?? property.type).map { function in
                            MenuAction(function.rawValue, texts.name(of: function), isOn: function == chosen) { choose(function) }
                        })
            } label: { isOpen in
                Hovering { isHovered in
                    text.opacity(chosen != nil || isShown || isOpen ? 1 : 0).background(isHovered || isOpen ? Tone.muted.faded(0.6) : .clear).contentShape(.rect)
                }
            }
            .accessibilityLabel(words("database.calculateOf", ["name": .text(property.name)]))
        }
    }

    private var text: some View {
        HStack(spacing: 6) {
            Spacer(minLength: 0)
            if let chosen {
                Text(verbatim: texts.name(of: chosen)).text(.xxs).foregroundStyle(.mutedInk).fixedSize()
                Text(verbatim: texts.calculated(chosen.calculate(rows, property), of: property)).text(.xxs, .regular, .mono).foregroundStyle(.ink).lineLimit(1)
            } else if !view.isLocked {
                Text(verbatim: words("database.calculate")).text(.xxs).foregroundStyle(.mutedInk)
            }
        }
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func choose(_ function: CalculationFunction?) {
        view.tools.changeLook(of: view.view) { look in
            look.calculations = look.calculations.filter { $0.propertyId != property.id } + (function.map { [PropertyCalculation(propertyId: property.id, function: $0)] } ?? [])
        }
    }
}

/// The head of a column, with a menu for the property and an edge that changes the width.
private struct ColumnHead: View {
    private static let widths = 64.0...800.0

    let view: ShownView
    let column: DatabaseTable.Column
    let columns: [DatabaseTable.Column]
    /// While the pointer drags, the width is only shown.
    let onWidthChange: (Double) -> Void
    let onWidthSave: (Double) -> Void
    @State private var firstWidth: Double?
    @State private var isOnEdge = false
    @Environment(Navigator.self) private var navigator
    @Environment(\.words) private var words

    private var property: MemoProperty { column.property }
    private var sort: SortDirection? { view.view.sorts.first { $0.by == .property(property.id) }?.direction }

    var body: some View {
        Group {
            if view.isLocked {
                name(isActive: false)
            } else {
                BoxMenu(alignsEnd: false) { MenuRows(actions: actions) } label: { isOpen in Hovering { name(isActive: $0 || isOpen) } }
            }
        }
        .frame(width: column.width, height: DatabaseTable.headHeight)
        .background(.muted.mixed(0.45, with: .background))
        .modifier(CellLines())
        .overlay(alignment: .trailing) { if !view.isLocked { edge } }
        .zIndex(firstWidth == nil ? 0 : 1)
        .accessibilityAddTraits(.isHeader)
    }

    private func name(isActive: Bool) -> some View {
        HStack(spacing: 6) {
            Icon(property.icon, size: 12)
            Text(verbatim: property.name).text(.xxs, .medium).lineLimit(1)
            if let sort { Icon(sort == .desc ? .arrowDown : .arrowUp, size: 12).foregroundStyle(.ink) }
            if view.isLocked, property.type == .title { Icon(.lock, size: 12) }
            Spacer(minLength: 0)
        }
        .foregroundStyle(isActive ? Tone.ink : .mutedInk)
        .padding(.horizontal, 10)
        .frame(maxHeight: .infinity)
        .background(isActive ? Tone.muted.faded(0.6) : .clear)
        .contentShape(.rect)
    }

    private var edge: some View {
        Rectangle().fill(isOnEdge || firstWidth != nil ? Tone.ink : .clear).frame(width: 1).frame(width: 8).frame(maxHeight: .infinity).contentShape(.rect).offset(x: 4)
            .onHover { isOnEdge = $0 }
            .resizePointer()
            .gesture(
                DragGesture(minimumDistance: Platform.isTouched ? 4 : 1, coordinateSpace: .global)
                    .onChanged { drag in
                        let first = firstWidth ?? column.width
                        firstWidth = first
                        onWidthChange(Self.fit(first + drag.translation.width))
                    }
                    .onEnded { drag in
                        onWidthSave(Self.fit((firstWidth ?? column.width) + drag.translation.width))
                        firstWidth = nil
                    })
            .accessibilityLabel(words("database.columnWidth", ["name": .text(property.name)]))
            .accessibilityValue(String(Int(column.width)))
            .accessibilityAdjustableAction { onWidthSave(Self.fit(column.width + ($0 == .increment ? 16 : -16))) }
    }

    private static func fit(_ width: Double) -> Double { min(max(width.rounded(), widths.lowerBound), widths.upperBound) }

    private var actions: [MenuAction] {
        let tools = view.tools
        let index = columns.firstIndex { $0.id == column.id } ?? 0
        var actions = [
            MenuAction("edit", words("database.propertyEdit"), .slidersHorizontal) { navigator.dialog = .property(sourceId: view.stored.id, property.id, viewId: view.view.id) },
            MenuAction("asc", words("database.sortByAsc"), .arrowUp) { view.sort(by: property.id, .asc) },
            MenuAction("desc", words("database.sortByDesc"), .arrowDown) { view.sort(by: property.id, .desc) },
            MenuAction("filter", words("database.filterBy"), .listFilter) { view.state.filterOpening = .init(propertyId: property.id) },
        ]
        if property.type?.canGroup == true {
            actions.append(MenuAction("group", words("database.groupBy"), .group) { tools.changeLook(of: view.view) { $0.group = Grouping(propertyId: property.id) } })
        }
        if !view.isReadOnly, FillTask.canFill(property) {
            actions.append(
                MenuAction("fill", words("aiFill.menu"), .sparkles) {
                    navigator.dialog = .fill(sourceId: view.stored.id, propertyId: property.id, rowIds: view.shown.rows.map(\.id))
                })
        }
        if view.view.look.calculations.isEmpty {
            actions.append(
                MenuAction("calculate", words("database.calculateAdd"), .sigma) {
                    let function: CalculationFunction = property.type == .number ? .sum : property.type == .checkbox ? .percentChecked : .countNotEmpty
                    tools.changeLook(of: view.view) { $0.calculations = [PropertyCalculation(propertyId: property.id, function: function)] }
                })
        }
        let isWrapped = column.inView.shown.isWrapped
        actions.append(
            MenuAction("wrap", words(isWrapped ? "database.columnUnwrap" : "database.columnWrap"), isWrapped ? .minus : .wrapText) { change { $0.isWrapped = !isWrapped } })
        if index > 0 { actions.append(MenuAction("back", words("database.columnBack"), .arrowLeft) { exchange(with: columns[index - 1]) }) }
        if index < columns.count - 1 { actions.append(MenuAction("on", words("database.columnOn"), .arrowRight) { exchange(with: columns[index + 1]) }) }
        if property.type != .title {
            actions += [
                MenuAction("hide", words("database.columnHide"), .eyeOff) { change { $0.isVisible = false } },
                MenuAction("duplicate", words("database.propertyDuplicate"), .copy) { Task { await tools.changeSource { try await tools.hub.duplicateProperty(property.id) } } },
                MenuAction("remove", words("database.propertyRemove"), .trash2, isDestructive: true) { Task { await tools.removeProperty(property) } },
            ]
        }
        return actions
    }

    private func change(_ change: (inout ShownProperty) -> Void) {
        save(
            view.source.arranged(in: view.view).map { other in
                var shown = other.shown
                if other.id == column.id { change(&shown) }
                return shown
            })
    }

    private func exchange(with neighbor: DatabaseTable.Column) {
        save(
            view.source.arranged(in: view.view).map { other in
                other.id == column.id ? neighbor.inView.shown : other.id == neighbor.id ? column.inView.shown : other.shown
            })
    }

    private func save(_ properties: [ShownProperty]) { view.tools.changeLook(of: view.view) { $0.properties = properties } }
}
