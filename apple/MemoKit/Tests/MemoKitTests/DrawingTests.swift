import Foundation
import Testing

@testable import MemoKit

struct DrawingTests {
    private func stroke(_ places: [(Double, Double)]) -> DrawingStroke {
        DrawingStroke(tool: .pen, color: .blue, size: 3, points: places.map { InkPoint($0.0, $0.1, 0.5) })
    }

    @Test func aDrawingIsReadAsItWasWritten() throws {
        let drawing = Drawing(
            height: 400,
            items: [
                DrawingItem(.stroke(stroke([(1, 2), (3.5, 4)])), group: "a"), DrawingItem(.text("메모\nmemo", color: .red, size: 28, at: Place(5, 6))),
                DrawingItem(.shape(.arrow, color: .black, size: 6, at: Place(0, 0), width: -20, height: 30)),
                DrawingItem(.picture(data: "data:image/png;base64,AA==", at: Place(1, 1), width: 10, height: 20)),
            ])
        #expect(Drawing(drawing.text) == drawing)
        #expect(Drawing(#"{"version":1,"width":1000,"height":5,"strokes":[{"tool":"pen","color":"black","size":3,"points":[1,2,0.5]}]}"#)?.items.count == 1)
        #expect(Drawing(#"{"version":3,"width":1000,"height":5,"items":[]}"#) == nil)
    }

    @Test func theEraserLeavesTheRestOfAStroke() {
        let items = [DrawingItem(.stroke(stroke([(0, 0), (100, 0)])))]
        #expect(items.erased(at: Place(50, 5), radius: 12).isEmpty)
        let parts = items.partErased(at: Place(50, 0), radius: 12)
        #expect(parts.count == 2)
        #expect((parts.first?.box.right ?? 0) < 40)
        #expect(items.partErased(at: Place(50, 60), radius: 12) == items)
    }

    @Test func aStrokeBecomesANeatShape() {
        let round = (0...40).map { step -> (Double, Double) in
            let angle = Double(step) / 40 * 6.28
            return (100 + 80 * cos(angle), 100 + 80 * sin(angle))
        }
        guard case .shape(let shape, _, _, _, _, _) = stroke(round).shape?.content else { return #expect(Bool(false)) }
        #expect(shape == .ellipse)
        #expect(stroke([(0, 0), (50, 1), (100, 0)]).shape != nil)
        #expect(stroke([(0, 0), (50, 40), (100, 0)]).shape == nil)
    }

    @Test func aPartOfAPictureKeepsItsShape() {
        let crop = Crop(fitting: 1, in: 2)
        #expect(crop == Crop(left: 0.25, top: 0, right: 0.75, bottom: 1))
        let smaller = crop.resized(.se, -0.25, 0, ratio: 1, in: 2)
        #expect(smaller.right - smaller.left == 0.25)
        #expect(smaller.bottom - smaller.top == 0.5)
        #expect(crop.moved(9, 0).right == 1)
        #expect(crop.turned.turned.turned.turned == crop)
    }
}
