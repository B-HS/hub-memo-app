import MemoKit
import SwiftUI
import Testing

@testable import Memo

/// Presses links that would start another program.
@MainActor final class LinkTests {
    private final class Opener { var open: OpenURLAction? }

    private struct Reader: View {
        let opener: Opener
        @Environment(\.openURL) private var openURL

        var body: some View {
            let _ = opener.open = openURL
            Color.clear
        }
    }

    @Test func nothingElseStartsFromALink() async throws {
        let opener = Opener()
        let screen = Reader(opener: opener).opensOnlySafeLinks()
        #if os(macOS)
            let host = NSHostingView(rootView: screen)
            host.frame = CGRect(x: 0, y: 0, width: 10, height: 10)
            host.layoutSubtreeIfNeeded()
        #else
            let window = UIWindow(windowScene: try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first))
            window.rootViewController = UIHostingController(rootView: screen)
            window.isHidden = false
            window.layoutIfNeeded()
            defer { window.isHidden = true }
        #endif
        for _ in 0..<100 where opener.open == nil { try await Task.sleep(for: .milliseconds(10)) }
        let open = try #require(opener.open)
        for address in ["file:///Applications/Calculator.app", "shortcuts://run-shortcut?name=a"] {
            let isOpened = await withCheckedContinuation { done in open(try! #require(URL(string: address))) { done.resume(returning: $0) } }
            #expect(!isOpened, "\(address)")
        }
    }

    @Test func aPropertyNeverLeavesTheWeb() {
        for text in ["file:///Applications/Calculator.app", "shortcuts://run", "javascript:alert(1)"] {
            #expect(RowValue.url(text).address.map { $0.scheme == "https" } ?? true, "\(text)")
        }
        #expect(RowValue.url("gumyo.net").address?.absoluteString == "https://gumyo.net")
        #expect(RowValue.url("http://gumyo.net/a").address?.absoluteString == "http://gumyo.net/a")
    }
}
