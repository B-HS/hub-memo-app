#if os(macOS)
    import AppKit
    import SwiftUI
    import Testing

    @testable import Memo

    /// A window stays active while another app is in front, so the app has to tell when the user is back.
    @MainActor @Suite(.serialized) struct PresenceTests {
        private final class Count {
            var returns = 0
            var leaves = 0
        }

        @Test func tellsWhenTheUserGoesAndComesBack() async throws {
            let count = Count()
            let view = Text(verbatim: "presence").onReturn { count.returns += 1 }.onLeave { count.leaves += 1 }
            let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 120, height: 40), styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: view)
            window.orderFront(nil)
            defer { window.close() }
            try await Task.sleep(for: .milliseconds(300))

            let (returns, leaves) = (count.returns, count.leaves)
            NotificationCenter.default.post(name: NSApplication.didResignActiveNotification, object: NSApp)
            try await Task.sleep(for: .milliseconds(100))
            #expect(count.returns == returns && count.leaves == leaves + 1)
            NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: NSApp)
            try await Task.sleep(for: .milliseconds(100))
            #expect(count.returns == returns + 1 && count.leaves == leaves + 1)
        }
    }
#endif
