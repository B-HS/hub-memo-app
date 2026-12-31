import MemoKit
import SwiftUI

/// How wide a memo is, and how much space is around it.
struct PageLayout: Equatable {
    static let maxWidth = 768.0

    var isWide = false
    /// Below 768 points the edges are nearer.
    var isNarrow = false
    /// What is behind the text, and how large the text is.
    var paper = PagePaper.none
    var scale = 1.0

    var top: Double { isNarrow ? 24 : 32 }

    /// How far the lines of the paper are from each other. Without lines there is nothing.
    var paperStep: Double? {
        switch paper {
        case .none: nil
        case .lines, .grid: 24 * scale
        case .wideLines, .wideGrid: 48 * scale
        }
    }

    var hasColumns: Bool { paper == .grid || paper == .wideGrid }
    func inner(of width: Double) -> Double { max(0, (isWide ? width : min(width, Self.maxWidth)) - (isNarrow ? 32 : 64)) }
}

/// What scrolls along with a text: the picture over it, its name and what stands below it.
struct PageParts {
    var cover: AnyView?
    var head = AnyView(EmptyView())
    var foot: AnyView?

    /// The picture goes from edge to edge, and the rest is as wide as the text.
    func top(_ layout: PageLayout, inner: Double, onHeight: @escaping (Double) -> Void) -> AnyView {
        AnyView(
            VStack(spacing: 0) {
                cover
                head.frame(width: inner).padding(.top, layout.top)
            }
            .frame(maxWidth: .infinity)
            .fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: Double.self) { $0.size.height } action: { onHeight($0) })
    }

    func bottom(inner: Double, onHeight: @escaping (Double) -> Void) -> AnyView {
        AnyView(
            Group { foot }.frame(width: inner).fixedSize(horizontal: false, vertical: true)
                .onGeometryChange(for: Double.self) { $0.size.height } action: { onHeight($0) })
    }

    func with(_ values: EnvironmentValues) -> PageParts {
        func dress(_ view: AnyView) -> AnyView { AnyView(view.environment(\.self, values)) }
        return PageParts(cover: cover.map(dress), head: dress(head), foot: foot.map(dress))
    }
}

/// Lets the thumb scroll a page. `scroll` takes how far from the top the page goes.
final class PageScroller {
    var scroll: (Double) -> Void = { _ in }
}

/// Gives the text its fragments, and finds the line under a point.
final class LineProvider: NSObject, NSTextLayoutManagerDelegate, NSTextContentStorageDelegate {
    /// Lines that are folded take no room at all.
    nonisolated func textContentManager(
        _ manager: NSTextContentManager, shouldEnumerate element: NSTextElement, options: NSTextContentManager.EnumerationOptions
    ) -> Bool {
        guard let text = (element as? NSTextParagraph)?.attributedString, text.length > 0 else { return true }
        return (text.attribute(.lineLook, at: 0, effectiveRange: nil) as? LineLook)?.isHidden != true
    }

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

    /// How high the text is, without the empty row behind its last line.
    func height(of manager: NSTextLayoutManager) -> Double {
        var height = 0.0
        manager.enumerateTextLayoutFragments(from: manager.documentRange.endLocation, options: .reverse) { fragment in
            guard let fragment = fragment as? LineFragment, let look = fragment.look, !look.isHidden else { return true }
            height = Double(fragment.layoutFragmentFrame.minY) + fragment.letters.bottom + look.after
            return false
        }
        return height > 0 ? height : Double(manager.usageBoundsForTextContainer.height)
    }

    /// Where the line that begins at a place is in the text, and how high its first row is. `nil` for one that is not laid out or folded.
    func frame(at place: Int, in view: TextView) -> (frame: CGRect, row: Double)? {
        guard let manager = view.textLayoutManager, let content = manager.textContentManager,
            let location = content.location(content.documentRange.location, offsetBy: place),
            let fragment = manager.textLayoutFragment(for: location), fragment.rangeInElement.location.compare(location) == .orderedSame,
            fragment.layoutFragmentFrame.height > 0
        else { return nil }
        let row = fragment.textLineFragments.first?.typographicBounds
        return (fragment.layoutFragmentFrame, Double(row.map { $0.minY + $0.height } ?? fragment.layoutFragmentFrame.height))
    }
}
