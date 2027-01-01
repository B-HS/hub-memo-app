import Testing

@testable import MemoKit

@Suite struct OriginTests {
    @Test func aPlaceIsKeptAsItsPositionOrItsNumber() throws {
        let here = PageOrigin(at: "2026-12-31T00:55:00.000Z", spot: .position(try #require(MapPosition(latitude: 37.57061, longitude: 126.97689))), name: " 회사 ")
        #expect(here.json == ["at": "2026-12-31T00:55:00.000Z", "latitude": 37.571, "longitude": 126.977, "name": "회사"])
        let known = PageOrigin(at: "2026-12-31T00:55:00.000Z", spot: .known("I52"))
        #expect(known.json == ["at": "2026-12-31T00:55:00.000Z", "placeId": "I52"])
        #expect(PageOrigin(known.json) == known)
        #expect(PageOrigin(["placeId": "I52"]) == nil && PageOrigin(.null) == nil)
    }

    @Test func writingAPlaceDoesNotCountAsAnEdit() {
        var pages: PageMap = ["m": makePage("m", "산책")]
        let origin = PageOrigin(at: "2026-12-31T00:55:00.000Z", spot: .known("I52"), name: "서울역")
        pages.apply(QueuedOperation(order: 1, changedAt: "2026-12-31T01:00:00.000Z", operation: .updatePage(id: "m", changes: ["origin": origin.json])))
        #expect(pages["m"]?.origin == origin && pages["m"]?.updatedAt == "2026-12-30T00:00:00.000Z")
        pages.apply(QueuedOperation(order: 2, changedAt: "2026-12-31T01:00:00.000Z", operation: .updatePage(id: "m", changes: ["origin": .null])))
        #expect(pages["m"]?.origin == nil)
    }

    @Test func theWeatherHasOneNameFromTheHubAndFromTheDevice() {
        #expect(Sky(condition: "MostlyClear") == .clear && Sky(condition: "mostlyClear") == .clear)
        #expect(Sky(condition: "heavySnow") == .snow && Sky(condition: "Frigid") == .cold)
        #expect(Sky(condition: "somethingNew") == nil)
    }
}
