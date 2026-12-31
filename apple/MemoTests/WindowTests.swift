#if os(macOS)
    import AppKit
    import Testing

    @testable import Memo

    /// The bar of the window works like the title bar of any other.
    @MainActor @Suite(.serialized) struct WindowTests {
        @Test(arguments: [CGPoint(x: 0.4, y: 12), CGPoint(x: 0.4, y: 36), CGPoint(x: 0.02, y: 36)])
        func twoClicksZoom(place: CGPoint) async throws {
            let defaults = UserDefaults.standard
            let before = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
            defaults.setVolatileDomain(before.merging(["AppleActionOnDoubleClick": "Maximize"]) { $1 }, forName: UserDefaults.argumentDomain)
            defer { defaults.setVolatileDomain(before, forName: UserDefaults.argumentDomain) }

            let window = try #require(NSApp.windows.first { $0.isVisible && $0.styleMask.contains(.fullSizeContentView) && $0.standardWindowButton(.zoomButton) != nil })
            let wasZoomed = window.isZoomed
            try await clickTwice(window, at: place)
            #expect(window.isZoomed != wasZoomed)
            try await clickTwice(window, at: place)
            #expect(window.isZoomed == wasZoomed)
        }

        private func clickTwice(_ window: NSWindow, at place: CGPoint) async throws {
            let point = CGPoint(x: window.frame.width * place.x, y: window.frame.height - place.y)
            for count in 1...2 {
                for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                    let event = NSEvent.mouseEvent(
                        with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                        eventNumber: count, clickCount: count, pressure: 1)
                    NSApp.postEvent(try #require(event), atStart: false)
                }
            }
            try await Task.sleep(for: .milliseconds(900))
        }
    }
#endif
