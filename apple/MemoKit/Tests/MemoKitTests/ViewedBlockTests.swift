import Testing

@testable import MemoKit

@Suite struct ViewedBlockTests {
    @Test func addressesOfOtherSitesBecomeFrames() {
        #expect(EmbedSource.read("https://www.youtube.com/watch?v=abc_123&t=1m5s")?.address == "https://www.youtube-nocookie.com/embed/abc_123?start=65")
        #expect(EmbedSource.read("https://youtu.be/abc-1")?.height == nil)
        #expect(EmbedSource.read("https://www.youtube.com/playlist?list=PL1")?.address == "https://www.youtube-nocookie.com/embed/videoseries?list=PL1")
        #expect(EmbedSource.read("https://vimeo.com/123/abc")?.address == "https://player.vimeo.com/video/123?h=abc&dnt=1")
        #expect(EmbedSource.read("https://open.spotify.com/intl-ko/track/a1")?.address == "https://open.spotify.com/embed/track/a1")
        #expect(EmbedSource.read("https://codepen.io/me/pen/xyz")?.service == "CodePen")
        #expect(EmbedSource.read("https://www.google.com/maps/@37.5,127.1,15z")?.address == "https://www.google.com/maps?q=37.5,127.1&ll=37.5,127.1&z=15&output=embed")
        #expect(EmbedSource.read("https://example.com/watch?v=1") == nil)
        #expect(EmbedSource.read("javascript:alert(1)") == nil)
    }

    @Test func positionsAreReadFromNumbersAndMaps() {
        #expect(MapPosition.read("37.5665, 126.9780")?.text == "37.5665, 126.978")
        #expect(MapPosition.read("https://maps.google.com/maps?q=37.1,127.2")?.latitude == 37.1)
        #expect(MapPosition.read("https://www.openstreetmap.org/#map=12/37.5/127")?.longitude == 127)
        #expect(MapPosition.read("99, 12") == nil)
        #expect(MapPosition.read("서울") == nil)
    }

    @Test func mapsKeepAPositionOrAName() {
        let known = MapPlace(["placeId": "I52", "name": "수족관"])
        #expect(known?.spot == .known("I52"))
        #expect(known?.attributes["latitude"] == .null)
        #expect(MapPlace(["latitude": 37.5, "longitude": 127])?.label == "37.5, 127")
        #expect(MapPlace(["name": "빈 곳"]) == nil)
    }

    @Test func formulasBecomeCurvesAndNumbers() {
        let graph = Graph("a = 2\n# 포물선\ny = a * x^2\nz = x * y\nf(x) = 1 / x\n그림")
        #expect(graph.constants == [Graph.Constant(name: "a", value: 2)])
        #expect(graph.curves.map(\.text) == ["y = a * x^2", "f(x) = 1 / x"])
        #expect(graph.surfaces.map(\.expression) == ["x * y"])
        #expect(graph.mistakes == ["그림"])
    }

    @Test func curvesHaveGapsWhereTheyLeap() {
        let view = PlaneView()
        #expect(view.curve("1 / x", [:], width: 400, height: 280).count == 2)
        #expect(view.curve("x", [:], width: 400, height: 280).count == 1)
        #expect(view.ticks(isAcross: true, length: 400) == [-4, -2, 0, 2, 4])
        #expect(view.zoomed(2).zoomed(0.5) == view)
        #expect(Surface("x + y", [:]).patches(Surface.Turn()).count == 576)
    }
}
