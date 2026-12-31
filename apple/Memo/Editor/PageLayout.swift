import MemoKit
import SwiftUI

/// How wide a memo is, and how much space is around it.
struct PageLayout: Equatable {
    static let maxWidth = 768.0

    var isWide = false
    /// Below 768 points the edges are nearer.
    var isNarrow = false

    var top: Double { isNarrow ? 24 : 32 }
    func inner(of width: Double) -> Double { max(0, (isWide ? width : min(width, Self.maxWidth)) - (isNarrow ? 32 : 64)) }
}

/// Lets the thumb scroll a page. `scroll` takes how far from the top the page goes.
final class PageScroller {
    var scroll: (Double) -> Void = { _ in }
}

/// Gives the text its fragments, and finds the line under a point.
final class LineProvider: NSObject, NSTextLayoutManagerDelegate {
    func textLayoutManager(
        _ manager: NSTextLayoutManager, textLayoutFragmentFor location: any NSTextLocation, in element: NSTextElement
    ) -> NSTextLayoutFragment { LineFragment(textElement: element, range: element.elementRange) }

    #if os(macOS)
        typealias TextView = NSTextView
    #else
        typealias TextView = UITextView
    #endif

    /// Where the line at a point of the text begins, and how far from the left edge the point is.
    func line(at point: CGPoint, in view: TextView) -> (place: Int, x: Double)? {
        guard let manager = view.textLayoutManager, let content = manager.textContentManager else { return nil }
        // The edges beside the letters belong to the line too, so the point is moved to where letters are.
        guard let fragment = manager.textLayoutFragment(for: CGPoint(x: max(point.x, 0), y: point.y)), point.y <= fragment.layoutFragmentFrame.maxY else {
            return nil
        }
        let place = content.offset(from: content.documentRange.location, to: fragment.rangeInElement.location)
        return (place, Double(point.x))
    }
}
