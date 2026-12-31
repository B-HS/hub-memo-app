import MemoKit
import SwiftUI

/// What a press on the paper does.
struct DrawingTool: Equatable {
    enum Mode: String, CaseIterable { case select, pen, eraser, shape, text, space }
    enum Eraser: String, CaseIterable { case whole, part }

    var mode = Mode.pen
    var pen = DrawingPen.pen
    var eraser = Eraser.whole
    var shape = DrawingShape.rectangle
    var color = DrawingColor.black
    var size = Drawing.sizes[0]
}

/// A drawing that is being made, with the steps that led to it.
@Observable final class DrawingPad {
    /// A text that is being written. `index` is missing for a new one.
    struct Writing: Equatable {
        var index: Int?
        var text: String
        var before: String
        var color: DrawingColor
        var size: Double
        var place: Place
    }

    private enum Press { case draw, move, scale, lasso }

    private static let eraserRadius = 12.0
    private static let touchRadius = 10.0
    private static let handleRadius = 22.0
    private static let newHeight = 700.0
    private static let margin = 80.0

    /// The picture that is drawn on. Without one there is white paper that grows.
    let photo: CGImage?
    var tool: DrawingTool { didSet { if tool.mode != .select { selection = [] } } }
    var selection: Set<Int> = []
    var pictures: DrawingInk.Pictures
    var writing: Writing?
    private var steps: [[DrawingItem]]
    private var index = 0
    private var paperHeight: Double
    /// What shows while something is being drawn or moved.
    private(set) var draft: [DrawingItem]?
    private(set) var lasso: [Place]?
    @ObservationIgnored private var press = Press.draw
    @ObservationIgnored private var start = Place(0, 0)
    @ObservationIgnored private var holding: Task<Void, Never>?

    init(_ drawing: Drawing? = nil, photo: CGImage? = nil, tool: DrawingTool = DrawingTool(), height: Double? = nil) {
        self.photo = photo
        self.tool = tool
        steps = [drawing?.items ?? []]
        pictures = DrawingInk.open(drawing?.items ?? [])
        paperHeight = height ?? max(Self.newHeight, drawing.map { $0.height * Drawing.paperWidth / $0.width } ?? 0)
    }

    var items: [DrawingItem] { steps[index] }
    /// What stands on the paper now. The text that is being written stands in its field.
    var shown: [DrawingItem] { draft ?? items.enumerated().filter { $0.offset != writing?.index }.map(\.element) }
    var isInk: Bool { photo == nil && !items.contains(where: \.isPicture) }
    var isChanged: Bool { index > 0 }
    var canRedo: Bool { index < steps.count - 1 }
    var chosen: [DrawingItem] { selection.sorted().compactMap { items.indices.contains($0) ? items[$0] : nil } }
    var isGroup: Bool { chosen.first?.group != nil && chosen.allSatisfy { $0.group == chosen.first?.group } }
    var chosenBox: DrawingBox? { selection.sorted().compactMap { shown.indices.contains($0) ? shown[$0] : nil }.box }

    var height: Double {
        if let photo { return (Double(photo.height) * Drawing.paperWidth / Double(photo.width)).rounded() }
        return max(paperHeight, ((items.box?.bottom ?? 0) + Self.margin).rounded(.up))
    }

    var drawing: Drawing { Drawing(height: height, items: items) }

    // MARK: - Changing

    func undo() { go(to: index - 1) }
    func redo() { go(to: index + 1) }

    private func go(to next: Int) {
        guard steps.indices.contains(next) else { return }
        index = next
        selection = []
    }

    func change(_ next: [DrawingItem]) {
        steps = Array(steps[...index]) + [next]
        index += 1
    }

    func changeChosen(_ map: (DrawingItem) -> DrawingItem) { change(items.enumerated().map { selection.contains($0.offset) ? map($0.element) : $0.element }) }

    func extend() { paperHeight = height + 400 }
    func clear() { (steps, index, selection) = ([[]], 0, []) }

    /// Puts things onto the paper and chooses them, so that they can be moved at once.
    func place(_ added: [DrawingItem]) {
        let first = items.count
        change(items + added)
        tool.mode = .select
        selection = Set(first..<first + added.count)
    }

    func removeChosen() {
        change(items.enumerated().filter { !selection.contains($0.offset) }.map(\.element))
        selection = []
    }

    func groupChosen() {
        let group = isGroup ? nil : UUID().uuidString.lowercased()
        changeChosen {
            var item = $0
            item.group = group
            return item
        }
        if group == nil { selection = [] }
    }

    func duplicateChosen() {
        let group = chosen.count > 1 ? UUID().uuidString.lowercased() : nil
        place(chosen.map { DrawingItem($0.moved(24, 24).content, group: group) })
    }

    // MARK: - Texts

    private func write(at place: Place) {
        finishWriting()
        if let index = items.lastIndex(where: { if case .text = $0.content { $0.box.contains(place) } else { false } }),
            case .text(let text, let color, let size, let corner) = items[index].content
        {
            writing = Writing(index: index, text: text, before: text, color: color, size: size, place: corner)
        } else {
            let size = 10 + tool.size * 6
            writing = Writing(text: "", before: "", color: tool.color, size: size, place: Place(place.x, max(0, place.y - size / 2)))
        }
    }

    func finishWriting() {
        guard let writing else { return }
        self.writing = nil
        guard writing.text != writing.before else { return }
        let isEmpty = writing.text.allSatisfy(\.isWhitespace)
        let content = DrawingItem.Content.text(writing.text, color: writing.color, size: writing.size, at: writing.place)
        var next = items
        if let index = writing.index {
            if isEmpty { next.remove(at: index) } else { next[index].content = content }
        } else if !isEmpty {
            next.append(DrawingItem(content))
        }
        if next != items { change(next) }
    }

    // MARK: - Pressing

    func begin(_ points: [InkPoint]) {
        guard draft == nil, let place = points.first?.place else { return }
        if writing != nil, tool.mode != .text { finishWriting() }
        (start, press) = (place, .draw)
        switch tool.mode {
        case .text: write(at: place)
        case .select: select(at: place)
        case .eraser: draft = erase(items, points)
        case .space: draft = items
        case .shape: draft = items + [DrawingItem(.shape(tool.shape, color: tool.color, size: tool.size, at: place, width: 0, height: 0))]
        case .pen: draft = items + [DrawingItem(.stroke(DrawingStroke(tool: tool.pen, color: tool.color, size: tool.size, points: points)))]
        }
    }

    private func select(at place: Place) {
        if let box = chosenBox, place.distance(to: Place(box.right, box.bottom)) <= Self.handleRadius {
            press = .scale
        } else if let box = chosenBox, box.contains(place) {
            press = .move
        } else {
            selection = items.found(at: place, radius: Self.touchRadius)
            press = selection.isEmpty ? .lasso : .move
            if selection.isEmpty { lasso = [place] }
        }
        draft = items
    }

    private func erase(_ items: [DrawingItem], _ points: [InkPoint]) -> [DrawingItem] {
        points.reduce(items) {
            tool.eraser == .part ? $0.partErased(at: $1.place, radius: Self.eraserRadius) : $0.erased(at: $1.place, radius: Self.eraserRadius)
        }
    }

    func move(_ points: [InkPoint]) {
        guard let current = draft, let place = points.last?.place else { return }
        switch tool.mode {
        case .text: break
        case .select: drag(to: place)
        case .eraser: draft = erase(current, points)
        case .space: draft = items.spaced(from: start.y, by: place.y - start.y)
        case .shape:
            draft?[current.count - 1].content = .shape(
                tool.shape, color: tool.color, size: tool.size, at: start, width: place.x - start.x, height: place.y - start.y)
        case .pen:
            guard var stroke = current.last?.stroke else { return }
            stroke.points += points
            draft?[current.count - 1].content = .stroke(stroke)
            waitForHold(stroke)
        }
    }

    /// A pen that rests at the end of a stroke makes a neat shape of it.
    private func waitForHold(_ stroke: DrawingStroke) {
        holding?.cancel()
        guard stroke.tool != .marker, stroke.points.count > 8 else { return }
        holding = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled, let self, let count = self.draft?.count, let shape = stroke.shape else { return }
            self.draft?[count - 1] = shape
        }
    }

    private func drag(to place: Place) {
        switch press {
        case .lasso: lasso?.append(place)
        case .move:
            draft = items.enumerated().map { selection.contains($0.offset) ? $0.element.moved(place.x - start.x, place.y - start.y) : $0.element }
        case .scale:
            guard let box = chosen.box else { return }
            let scale = max(0.1, (place.x - box.left) / max(box.width, 1), (place.y - box.top) / max(box.height, 1))
            draft = items.enumerated().map { selection.contains($0.offset) ? $0.element.scaled(scale, from: Place(box.left, box.top)) : $0.element }
        case .draw: break
        }
    }

    func end(_ point: InkPoint?) {
        holding?.cancel()
        guard let next = draft else { return }
        draft = nil
        if press == .lasso {
            selection = items.found(inside: lasso ?? [])
            lasso = nil
            return
        }
        let isPressOnly = (point?.place ?? start).distance(to: start) < 3
        if isPressOnly, tool.mode != .pen, tool.mode != .eraser { return }
        if next != items { change(next) }
    }
}
