#if DEBUG
    import Foundation
    import MemoKit

    /// Answers the requests of the sample in the place of the hub, so that no picture and no test needs a server. What it does not know is gone.
    nonisolated final class SampleHub: URLProtocol {
        static func makeClient() -> HubClient {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.protocolClasses = [SampleHub.self]
            return HubClient(session: URLSession(configuration: configuration))
        }

        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func stopLoading() {}

        override func startLoading() {
            guard let url = request.url else { return }
            let answer = Self.answers["\(request.httpMethod ?? "GET") \(url.path())"]
            let body: JSON = answer.map { ["success": true, "data": $0] } ?? ["success": false, "error": ["code": "NOT_FOUND", "message": ""]]
            let response = HTTPURLResponse(url: url, statusCode: answer == nil ? 404 : 200, httpVersion: nil, headerFields: ["Content-Type": "application/json"])
            if let response { client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed) }
            client?.urlProtocol(self, didLoad: Data(body.text.utf8))
            client?.urlProtocolDidFinishLoading(self)
        }

        private static let answers: [String: JSON] = ["GET /api/trender/bookmarks": ["articles": .array(articles), "nextCursor": .null]]

        private static func article(_ id: Int, _ title: String, _ source: String, _ day: String) -> JSON {
            [
                "id": .number(Double(id)), "title": .string(title), "url": .string("https://example.com/\(id)"), "sourceValue": .string(source),
                "publishedAt": .string("\(day)T03:00:00.000Z"),
            ]
        }

        private static let articles = [
            article(1, "작은 팀이 배포를 매일 하게 된 과정", "https://yozm.wishket.com", "2026-12-29"),
            article(2, "SwiftUI 목록을 더 빠르게 그리는 방법", "https://news.hada.io", "2026-12-27"),
            article(3, "오프라인에서도 되는 앱을 설계할 때 정할 것", "https://d2.naver.com", "2026-12-24"),
            article(4, "CRDT로 함께 쓰는 글 다루기", "https://news.hada.io", "2026-12-21"),
            article(5, "작은 서버 한 대로 오래 버티기", "https://yozm.wishket.com", "2026-12-18"),
        ]
    }
#endif
