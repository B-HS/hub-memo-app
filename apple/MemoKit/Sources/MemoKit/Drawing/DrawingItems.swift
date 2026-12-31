import Foundation

public struct DrawingBox: Hashable, Sendable {
    public var left: Double
    public var top: Double
    public var right: Double
    public var bottom: Double

    public init(left: Double, top: Double, right: Double, bottom: Double) {
        (self.left, self.top, self.right, self.bottom) = (left, top, right, bottom)
    }

    init(_ places: [Place], margin: Double = 0) {
        left = (places.map(\.x).min() ?? 0) - margin
        top = (places.map(\.y).min() ?? 0) - margin
        right = (places.map(\.x).max() ?? 0) + margin
        bottom = (places.map(\.y).max() ?? 0) + margin
    }

    public var width: Double { right - left }
    public var height: Double { bottom - top }

    public func contains(_ place: Place, margin: Double = 0) -> Bool {
        (left - margin...right + margin).contains(place.x) && (top - margin...bottom + margin).contains(place.y)
    }
}

extension DrawingItem {
    public static let textLine = 1.3

    /// How wide a text is, about: Korean and Japanese letters are nearly square.
    private static func width(of text: String, size: Double) -> Double {
        text.split(separator: "\n", omittingEmptySubsequences: false).map { line in
            line.unicodeScalars.reduce(0.0) { width, letter in
                let isWide = [0x1100...0x11ff, 0x2e80...0x9fff, 0xac00...0xd7af, 0xff00...0xff60].contains { $0.contains(Int(letter.value)) }
                return width + size * (isWide ? 0.92 : 0.56)
            }
        }.max().map { max(size, $0) } ?? size
    }

    public var box: DrawingBox {
        switch content {
        case .stroke(let stroke): DrawingBox(stroke.points.map(\.place), margin: stroke.width / 2)
        case .shape(_, _, let size, let place, let width, let height):
            DrawingBox([place, Place(place.x + width, place.y + height)], margin: size / 2)
        case .picture(_, let place, let width, let height): DrawingBox([place, Place(place.x + width, place.y + height)])
        case .text(let text, _, let size, let place):
            DrawingBox(
                left: place.x, top: place.y, right: place.x + Self.width(of: text, size: size),
                bottom: place.y + Double(text.split(separator: "\n", omittingEmptySubsequences: false).count) * size * Self.textLine)
        }
    }

    /// The corners of a shape, and for an ellipse many places on it.
    private static func outline(_ shape: DrawingShape, _ place: Place, _ width: Double, _ height: Double) -> [Place] {
        let end = Place(place.x + width, place.y + height)
        switch shape {
        case .line, .arrow: return [place, end]
        case .rectangle: return [place, Place(end.x, place.y), end, Place(place.x, end.y), place]
        case .ellipse:
            return (0...48).map { step in
                let angle = Double(step) / 48 * 2 * .pi
                return Place(place.x + width / 2 * (1 + cos(angle)), place.y + height / 2 * (1 + sin(angle)))
            }
        }
    }

    private static func distance(of place: Place, from path: [Place]) -> Double {
        path.indices.map { place.distance(from: path[max(0, $0 - 1)], to: path[$0]) }.min() ?? .infinity
    }

    func isTouched(at place: Place, radius: Double) -> Bool {
        switch content {
        case .stroke(let stroke): Self.distance(of: place, from: stroke.points.map(\.place)) <= radius + stroke.width / 2
        case .shape(let shape, _, let size, let corner, let width, let height):
            Self.distance(of: place, from: Self.outline(shape, corner, width, height)) <= radius + size / 2
        case .text, .picture: box.contains(place, margin: radius)
        }
    }

    private func mapped(_ map: (Place) -> Place) -> DrawingItem {
        var item = self
        switch content {
        case .stroke(var stroke):
            for index in stroke.points.indices { stroke.points[index].place = map(stroke.points[index].place) }
            item.content = .stroke(stroke)
        case .shape(let shape, let color, let size, let place, let width, let height):
            item.content = .shape(shape, color: color, size: size, at: map(place), width: width, height: height)
        case .text(let text, let color, let size, let place): item.content = .text(text, color: color, size: size, at: map(place))
        case .picture(let data, let place, let width, let height): item.content = .picture(data: data, at: map(place), width: width, height: height)
        }
        return item
    }

    public func moved(_ x: Double, _ y: Double) -> DrawingItem { mapped { Place($0.x + x, $0.y + y) } }

    /// Makes a thing larger or smaller. `origin` is the place that stays.
    public func scaled(_ scale: Double, from origin: Place) -> DrawingItem {
        var item = mapped { Place(origin.x + ($0.x - origin.x) * scale, origin.y + ($0.y - origin.y) * scale) }
        switch item.content {
        case .stroke(var stroke):
            stroke.size *= scale
            item.content = .stroke(stroke)
        case .shape(let shape, let color, let size, let place, let width, let height):
            item.content = .shape(shape, color: color, size: size, at: place, width: width * scale, height: height * scale)
        case .text(let text, let color, let size, let place): item.content = .text(text, color: color, size: size * scale, at: place)
        case .picture(let data, let place, let width, let height):
            item.content = .picture(data: data, at: place, width: width * scale, height: height * scale)
        }
        return item
    }

    public func colored(_ color: DrawingColor) -> DrawingItem {
        var item = self
        switch content {
        case .stroke(var stroke):
            stroke.color = color
            item.content = .stroke(stroke)
        case .shape(let shape, _, let size, let place, let width, let height):
            item.content = .shape(shape, color: color, size: size, at: place, width: width, height: height)
        case .text(let text, _, let size, let place): item.content = .text(text, color: color, size: size, at: place)
        case .picture: break
        }
        return item
    }
}

extension [DrawingItem] {
    /// The box around all of them. Missing around nothing.
    public var box: DrawingBox? {
        let boxes = map(\.box)
        return boxes.isEmpty ? nil : DrawingBox(boxes.flatMap { [Place($0.left, $0.top), Place($0.right, $0.bottom)] })
    }

    /// Takes away the things that a point touches, each as a whole. Pictures stay.
    public func erased(at place: Place, radius: Double) -> [DrawingItem] { filter { $0.isPicture || !$0.isTouched(at: place, radius: radius) } }

    /// Takes away only what is below the eraser. A stroke can fall into two. Anything but a stroke goes as a whole.
    public func partErased(at place: Place, radius: Double) -> [DrawingItem] {
        flatMap { item -> [DrawingItem] in
            guard !item.isPicture, item.isTouched(at: place, radius: radius) else { return [item] }
            return item.stroke?.split(at: place, radius: radius).map { DrawingItem(.stroke($0), group: item.group) } ?? []
        }
    }

    private func withGroups(_ indexes: Set<Int>) -> Set<Int> {
        let groups = Set(indexes.compactMap { self[$0].group })
        return Set(indices.filter { index in indexes.contains(index) || self[index].group.map(groups.contains) == true })
    }

    /// The topmost thing at a place with the rest of its group.
    public func found(at place: Place, radius: Double) -> Set<Int> {
        lastIndex { $0.isTouched(at: place, radius: radius) }.map { withGroups([$0]) } ?? []
    }

    /// What a line drawn around things has caught: those with their middle in it.
    public func found(inside outline: [Place]) -> Set<Int> {
        withGroups(
            Set(
                indices.filter { index in
                    let box = self[index].box
                    return Self.isInside(outline, Place((box.left + box.right) / 2, (box.top + box.bottom) / 2))
                }))
    }

    private static func isInside(_ outline: [Place], _ place: Place) -> Bool {
        var isIn = false
        for (index, to) in outline.enumerated() {
            let from = outline[index == 0 ? outline.count - 1 : index - 1]
            if (to.y > place.y) != (from.y > place.y), place.x < (from.x - to.x) * (place.y - to.y) / (from.y - to.y) + to.x { isIn.toggle() }
        }
        return isIn
    }

    /// Moves what lies below a line further down, or up again.
    public func spaced(from line: Double, by distance: Double) -> [DrawingItem] {
        map { ($0.box.top + $0.box.bottom) / 2 >= line ? $0.moved(0, distance) : $0 }
    }
}

extension DrawingStroke {
    func split(at place: Place, radius: Double) -> [DrawingStroke] {
        let reach = radius + width / 2
        var parts: [[InkPoint]] = [[]]
        var last: InkPoint?
        // Long steps get places between them, so that a gap is only as wide as the eraser.
        for point in points {
            let start = last ?? point
            let steps = last == nil ? 1 : max(1, Int((point.place.distance(to: start.place) / (radius / 2)).rounded(.up)))
            for step in 1...steps {
                let share = Double(step) / Double(steps)
                let next = InkPoint(
                    start.place.x + (point.place.x - start.place.x) * share, start.place.y + (point.place.y - start.place.y) * share,
                    start.pressure + (point.pressure - start.pressure) * share)
                if next.place.distance(to: place) > reach { parts[parts.count - 1].append(next) } else if parts.last?.isEmpty == false { parts.append([]) }
            }
            last = point
        }
        return parts.filter { !$0.isEmpty }.map {
            var part = self
            part.points = $0
            return part
        }
    }

    /// Turns a stroke that looks like a line, a rectangle or an ellipse into one.
    public var shape: DrawingItem? {
        let places = points.map(\.place)
        guard places.count >= 3, let first = places.first, let last = places.last else { return nil }
        let box = DrawingBox(places)
        let length = first.distance(to: last)
        if length > max(box.width, box.height) * 0.82 {
            guard (places.map { $0.distance(from: first, to: last) }.max() ?? 0) <= length * 0.06 else { return nil }
            return DrawingItem(.shape(.line, color: color, size: size, at: first, width: last.x - first.x, height: last.y - first.y))
        }
        guard length <= (box.width + box.height) * 0.18, min(box.width, box.height) >= 60 else { return nil }
        var area = 0.0
        for (index, to) in places.enumerated() {
            let from = places[index == 0 ? places.count - 1 : index - 1]
            area += (from.x * to.y - to.x * from.y) / 2
        }
        // An ellipse fills 0.785 of the box around it, and a rectangle all of it.
        let share = abs(area) / (box.width * box.height)
        guard share >= 0.62 else { return nil }
        return DrawingItem(
            .shape(share > 0.89 ? .rectangle : .ellipse, color: color, size: size, at: Place(box.left, box.top), width: box.width, height: box.height))
    }
}

/// A part of a picture in shares of its width and height.
public struct Crop: Hashable, Sendable {
    public enum Handle: String, CaseIterable, Sendable { case nw, n, ne, e, se, s, sw, w }

    public enum Shape: String, CaseIterable, Sendable {
        case free, square, photo, tall, wide

        /// The width divided by the height.
        public var ratio: Double? {
            switch self {
            case .free: nil
            case .square: 1
            case .photo: 4 / 3
            case .tall: 3 / 4
            case .wide: 16 / 9
            }
        }
    }

    private static let minShare = 0.04
    public static let whole = Crop(left: 0, top: 0, right: 1, bottom: 1)

    public var left: Double
    public var top: Double
    public var right: Double
    public var bottom: Double

    public init(left: Double, top: Double, right: Double, bottom: Double) {
        (self.left, self.top, self.right, self.bottom) = (left, top, right, bottom)
    }

    /// The largest part of a shape in the middle of a picture. Both are given as width divided by height.
    public init(fitting ratio: Double?, in picture: Double) {
        let width = ratio.map { min(1, $0 / picture) } ?? 1
        let height = ratio.map { min(1, picture / $0) } ?? 1
        self.init(left: (1 - width) / 2, top: (1 - height) / 2, right: (1 + width) / 2, bottom: (1 + height) / 2)
    }

    public func moved(_ x: Double, _ y: Double) -> Crop {
        let (x, y) = (min(max(x, -left), 1 - right), min(max(y, -top), 1 - bottom))
        return Crop(left: left + x, top: top + y, right: right + x, bottom: bottom + y)
    }

    /// Drags an edge or a corner. With a shape the opposite corner stays, and the height follows the width.
    public func resized(_ handle: Handle, _ x: Double, _ y: Double, ratio: Double?, in picture: Double) -> Crop {
        let sides = handle.rawValue
        var next = self
        if sides.contains("w") { next.left = min(max(left + x, 0), right - Self.minShare) }
        if sides.contains("e") { next.right = min(max(right + x, left + Self.minShare), 1) }
        if sides.contains("n") { next.top = min(max(top + y, 0), bottom - Self.minShare) }
        if sides.contains("s") { next.bottom = min(max(bottom + y, top + Self.minShare), 1) }
        guard let ratio else { return next }
        let heightPerWidth = picture / ratio
        let width = min(next.right - next.left, (sides.contains("n") ? bottom : 1 - top) / heightPerWidth)
        let height = width * heightPerWidth
        if sides.contains("w") { (next.left, next.right) = (right - width, right) } else { (next.left, next.right) = (left, left + width) }
        if sides.contains("n") { (next.top, next.bottom) = (bottom - height, bottom) } else { (next.top, next.bottom) = (top, top + height) }
        return next
    }

    /// Where a part lies after the picture was turned by a quarter to the right.
    public var turned: Crop { Crop(left: 1 - bottom, top: left, right: 1 - top, bottom: right) }
}
