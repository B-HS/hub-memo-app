#if os(iOS)
    import Testing
    import UIKit

    @MainActor struct Probe {
        @Test func measure() {
            for isScrolling in [false, true] {
                let text = UITextView(usingTextLayoutManager: true)
                text.isScrollEnabled = isScrolling
                text.text = "1\n2\n3\n4"
                text.frame = CGRect(x: 0, y: 0, width: 200, height: 24)
                text.layoutIfNeeded()
                let manager = text.textLayoutManager!
                manager.ensureLayout(for: manager.documentRange)
                print("PROBE scroll", isScrolling, "container", text.textContainer.size, "tracks", text.textContainer.heightTracksTextView, "used", manager.usageBoundsForTextContainer)
            }
        }
    }
#endif
