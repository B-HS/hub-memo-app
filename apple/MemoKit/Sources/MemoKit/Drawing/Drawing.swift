import Foundation

public struct Place: Hashable, Sendable {
    public var x: Double
    public var y: Double

    public init(_ x: Double, _ y: Double) { (self.x, self.y) = (x, y) }

    public func distance(to other: Place) -> Double { hypot(x - other.x, y - other.y) }

    /// How far this is from the line between two places.
    func distance(from start: Place, to end: Place) -> Double {
        let length = pow(end.x - start.x, 2) + pow(end.y - start.y, 2)
        let share = length == 0 ? 0 : min(max(((x - start.x) * (end.x - start.x) + (y - start.y) * (end.y - start.y)) / length, 0), 1)
        return distance(to: Place(start.x + share * (end.x - start.x), start.y + share * (end.y - start.y)))
    }
}

/// A place on a stroke. The pressure is between 0 and 1.
public struct InkPoint: Hashable, Sendable {
    public var place: Place
    public var pressure: Double

    public init(_ x: Double, _ y: Double, _ pressure: Double) { (place, self.pressure) = (Place(x, y), pressure) }
}

public enum DrawingPen: String, Codable, CaseIterable, Sendable {
    case pen, fountain, monoline, pencil, crayon, marker

    /// How wide a stroke is, beside the size that the user has chosen.
    public var scale: Double { self == .marker ? 4 : self == .crayon ? 2.5 : 1 }
}

public enum DrawingShape: String, Codable, CaseIterable, Sendable { case line, arrow, rectangle, ellipse }

/// Inks on white paper. The dark theme turns the finished picture around, so black shows as white there.
public enum DrawingColor: String, Codable, CaseIterable, Sendable {
    case black, gray, red, orange, green, blue

    public init(from decoder: any Decoder) throws {
        self = Self(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .black
    }

    public var hex: UInt32 {
        switch self {
        case .black: 0x171717
        case .gray: 0x737373
        case .red: 0xdc2626
        case .orange: 0xea580c
        case .green: 0x15803d
        case .blue: 0x1d4ed8
        }
    }
}

public struct DrawingStroke: Hashable, Sendable {
    public var tool: DrawingPen
    public var color: DrawingColor
    public var size: Double
    public var points: [InkPoint]

    public init(tool: DrawingPen, color: DrawingColor, size: Double, points: [InkPoint] = []) {
        (self.tool, self.color, self.size, self.points) = (tool, color, size, points)
    }

    public var width: Double { size * tool.scale }
}

/// Something on the paper of a drawing.
public struct DrawingItem: Hashable, Sendable {
    public enum Content: Hashable, Sendable {
        case stroke(DrawingStroke)
        /// `width` and `height` go from the first corner to the last. Both can be negative.
        case shape(DrawingShape, color: DrawingColor, size: Double, at: Place, width: Double, height: Double)
        /// `size` is how tall a line is.
        case text(String, color: DrawingColor, size: Double, at: Place)
        /// `data` is a `data:` address, so that the drawing stays whole when the file of the picture is gone.
        case picture(data: String, at: Place, width: Double, height: Double)
    }

    public var content: Content
    /// Things with the same group are chosen and moved as one.
    public var group: String?

    public init(_ content: Content, group: String? = nil) { (self.content, self.group) = (content, group) }

    public var isPicture: Bool { if case .picture = content { true } else { false } }
    public var stroke: DrawingStroke? { if case .stroke(let stroke) = content { stroke } else { nil } }
}

/// A drawing on paper that is always 1000 units wide, whatever screen it was drawn on.
public struct Drawing: Hashable, Sendable {
    public static let paperWidth = 1000.0
    public static let sizes = [3.0, 6, 12]
    private static let version = 2
    private static let strokesVersion = 1
    private static let maxLength = 20_000.0

    public var width: Double
    public var height: Double
    public var items: [DrawingItem]

    public init(width: Double = Self.paperWidth, height: Double, items: [DrawingItem]) {
        (self.width, self.height, self.items) = (width, height, items)
    }

    /// Reads a drawing. `nil` for what a newer version has written.
    public init?(_ text: String) {
        let json = JSON(stored: text)
        guard let width = json["width"].number, let height = json["height"].number, (0...Self.maxLength).contains(width), (0...Self.maxLength).contains(height),
            width > 0, height > 0
        else { return nil }
        let version = json["version"].number.map { Int($0) }
        guard let list = version == Self.version ? json["items"].array : version == Self.strokesVersion ? json["strokes"].array : nil else { return nil }
        let items = list.compactMap { version == Self.version ? DrawingItem($0) : DrawingStroke($0).map { DrawingItem(.stroke($0)) } }
        guard items.count == list.count else { return nil }
        self.init(width: width, height: height, items: items)
    }

    public var text: String {
        JSON.object([
            "version": .number(Double(Self.version)), "width": .number(width), "height": .number(height), "items": .array(items.map(\.json)),
        ]).text
    }
}

extension DrawingStroke {
    init?(_ json: JSON) {
        guard let tool = json["tool"].string.flatMap(DrawingPen.init), let size = json["size"].number, size > 0, let points = json["points"].array else { return nil }
        let numbers = points.compactMap(\.number)
        self.init(
            tool: tool, color: json["color"].string.flatMap(DrawingColor.init) ?? .black, size: size,
            points: stride(from: 0, to: numbers.count - 2, by: 3).map { InkPoint(numbers[$0], numbers[$0 + 1], numbers[$0 + 2]) })
    }
}

extension DrawingItem {
    fileprivate init?(_ json: JSON) {
        let color = json["color"].string.flatMap(DrawingColor.init) ?? .black
        let group = json["group"].string
        if json["type"].string == "stroke" {
            guard let stroke = DrawingStroke(json) else { return nil }
            self.init(.stroke(stroke), group: group)
            return
        }
        guard let x = json["x"].number, let y = json["y"].number else { return nil }
        let (place, size, width, height) = (Place(x, y), json["size"].number, json["width"].number, json["height"].number)
        switch json["type"].string {
        case "shape":
            guard let shape = json["shape"].string.flatMap(DrawingShape.init), let size, let width, let height else { return nil }
            self.init(.shape(shape, color: color, size: size, at: place, width: width, height: height), group: group)
        case "text":
            guard let text = json["text"].string, let size else { return nil }
            self.init(.text(text, color: color, size: size, at: place), group: group)
        case "picture":
            guard let data = json["data"].string, data.hasPrefix("data:image/"), let width, let height else { return nil }
            self.init(.picture(data: data, at: place, width: width, height: height), group: group)
        default: return nil
        }
    }

    fileprivate var json: JSON {
        var json: [String: JSON]
        switch content {
        case .stroke(let stroke):
            json = [
                "type": "stroke", "tool": .string(stroke.tool.rawValue), "color": .string(stroke.color.rawValue), "size": .number(stroke.size),
                "points": .array(stroke.points.flatMap { [.number($0.place.x), .number($0.place.y), .number($0.pressure)] }),
            ]
        case .shape(let shape, let color, let size, let place, let width, let height):
            json = [
                "type": "shape", "shape": .string(shape.rawValue), "color": .string(color.rawValue), "size": .number(size), "x": .number(place.x),
                "y": .number(place.y), "width": .number(width), "height": .number(height),
            ]
        case .text(let text, let color, let size, let place):
            json = [
                "type": "text", "text": .string(text), "color": .string(color.rawValue), "size": .number(size), "x": .number(place.x), "y": .number(place.y),
            ]
        case .picture(let data, let place, let width, let height):
            json = [
                "type": "picture", "data": .string(data), "x": .number(place.x), "y": .number(place.y), "width": .number(width), "height": .number(height),
            ]
        }
        if let group { json["group"] = .string(group) }
        return .object(json)
    }
}
