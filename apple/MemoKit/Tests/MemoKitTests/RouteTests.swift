import Testing

@testable import MemoKit

@Suite struct RouteTests {
    @Test(arguments: [
        "/app", "/app/home", "/app/inbox", "/app/quick", "/app/library", "/app/library?kind=folder&sort=title&reversed=1&q=a%20b", "/app/settings",
        "/app/settings/ai", "/app/settings/webhooks/w1", "/app/ask", "/app/ask/t1", "/app/all", "/app/trash", "/app/f/abc",
        "/app/tags?tag=a&tag=b&not=c&any=1", "/app/tasks", "/app/files?kind=image", "/app/calendar?day=2026-12-31",
        "/app/p/m1", "/app/p/m1?in=all", "/app/p/m1?in=tags&tag=a&history=now", "/app/p/m1?in=f1&view=v&row=r#block",
    ])
    func addressesComeBackAsTheyWere(address: String) throws {
        #expect(try #require(MemoRoute(address: address)).address == address)
    }

    @Test(arguments: ["/other", "/app/nothing", "/app/f/a%2Fb", "/app/settings/none", "https://example.com/app/all"])
    func otherAddressesAreNone(address: String) {
        #expect(MemoRoute(address: address) == nil)
    }
}
