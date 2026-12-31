#if DEBUG
    import MemoCore
    import MemoKit
    import SwiftUI

    /// What others do in the memos of the sample: they talk about one, change it and have it open.
    enum SampleTalk {
        static let pageId = "release"
        private static let mina: JSON = ["id": "mina", "name": "이지우", "image": .null]
        private static let jun: JSON = ["id": "jun", "name": "박도윤", "image": .null]
        private static let me: JSON = ["id": "sample", "name": "김메모", "image": .null]

        static func answers(_ body: Body) -> [String: JSON] {
            let page = "/api/memo/pages/\(pageId)"
            return [
                "GET \(page)/access": access,
                "GET \(page)/threads": ["items": .array(threads(body)), "nextCursor": .null],
                "GET /api/memo/invites": [["id": "invite", "title": "봄 소풍 준비", "role": "editor", "from": mina]],
                "GET /api/memo/publications": [],
                "GET /api/memo/notifications": ["items": .array(notices), "nextCursor": .null, "unreadCount": 3],
                "GET /api/memo/schedules": [
                    ["id": "s1", "pageId": "trip", "kind": "reminder", "startsAt": moment(-600), "timeZone": "Asia/Seoul", "repeat": .null, "nextAt": moment(-600)],
                    ["id": "s2", "pageId": "run", "kind": "reminder", "startsAt": moment(-1500), "timeZone": "Asia/Seoul", "repeat": ["freq": "WEEKLY"], "nextAt": moment(-1500)],
                ],
            ]
        }

        /// Where somebody else is in the text.
        static func company(_ body: Body) -> [LiveEvent] {
            guard let line = body.lines().first(where: { $0.shown.hasPrefix("번역") }) else { return [] }
            let places = [0, 2].compactMap { body.place(point: BodyPoint(key: line.key, at: $0))?.base64EncodedString() }
            guard places.count == 2 else { return [] }
            let state: JSON = ["cursor": ["anchor": .string(places[0]), "head": .string(places[1])]]
            return [.presence(userId: "mina", clientId: "mina's", pageId: pageId, state: Data(state.text.utf8))]
        }

        private static var notices: [JSON] {
            func notice(_ id: Double, _ kind: String, _ pageId: String, _ title: String, _ actor: JSON, _ minutes: Double, _ data: JSON, isRead: Bool = false) -> JSON {
                [
                    "id": .number(id), "kind": .string(kind), "pageId": .string(pageId), "pageTitle": .string(title), "scheduleId": kind == "reminder" ? "s1" : .null,
                    "actor": actor, "data": data, "readAt": isRead ? moment(minutes) : .null, "createdAt": moment(minutes),
                ]
            }
            return [
                notice(6, "comment", "release", "가을 업데이트 준비", jun, 20, ["text": "시험 서버는 수요일에 비어요.", "threadId": "whole"]),
                notice(5, "suggestion", "release", "가을 업데이트 준비", jun, 40, ["text": "공지 글 쓰고 번역 맡기기", "threadId": "notice"]),
                notice(4, "reminder", "trip", "제주 여행", .null, 130, ["at": moment(130)]),
                notice(3, "reaction", "release", "가을 업데이트 준비", mina, 55, ["emoji": "👍", "text": "목록, 찾기, 기록이에요.", "threadId": "slow"], isRead: true),
                notice(2, "invite", "picnic", "봄 소풍 준비", mina, 1500, [:], isRead: true),
                notice(1, "automation", "row-books", "집안일", .null, 2900, ["name": "끝난 일 알리기", "text": "책장 정리를 마쳤습니다"], isRead: true),
            ]
        }

        private static var access: JSON {
            func member(_ person: JSON, _ email: String, _ role: String) -> JSON {
                person.merging(["email": .string(email), "role": .string(role), "pageTitle": .null, "isInherited": false])
            }
            return [
                "role": "owner", "owner": me, "inherits": true, "members": [member(mina, "jiwoo@example.com", "editor"), member(jun, "doyun@example.com", "commenter")],
                "invites": [["id": "i1", "email": "seoyeon@example.com", "role": "viewer", "expiresAt": "2027-01-14T00:00:00.000Z"]], "requests": [],
            ]
        }

        private static func moment(_ minutes: Double) -> JSON { .string(Date(timeIntervalSinceNow: -minutes * 60).ISO8601Format(.iso8601.time(includingFractionalSeconds: true))) }

        private static func threads(_ body: Body) -> [JSON] {
            func key(_ start: String) -> JSON { .optional(body.lines().first { $0.shown.hasPrefix(start) }?.key) }
            func comment(_ id: String, _ author: JSON, _ text: String, _ minutes: Double, reactions: JSON = []) -> JSON {
                ["id": .string(id), "author": author, "text": .string(text), "reactions": reactions, "editedAt": .null, "createdAt": moment(minutes)]
            }
            func thread(_ id: String, _ author: JSON, _ minutes: Double, _ more: JSON) -> JSON {
                let base: JSON = [
                    "id": .string(id), "pageId": .string(pageId), "blockId": .null, "propertyId": .null, "anchor": .null, "suggestion": .null, "outcome": .null,
                    "author": author, "resolvedAt": .null, "createdAt": moment(minutes), "comments": [],
                ]
                return base.merging(more.object ?? [:])
            }
            return [
                thread(
                    "slow", mina, 95,
                    [
                        "blockId": key("느린"), "anchor": ["quote": "세 곳", "start": .null, "end": .null],
                        "comments": [
                            comment("c1", mina, "어느 화면인지 적어 둘까요?", 95),
                            comment("c2", me, "[@이지우](/app/u/mina) 목록, 찾기, 기록이에요. **기록**이 제일 급해요.", 60, reactions: [["emoji": "👍", "people": [mina, jun]]]),
                        ],
                    ]),
                thread("notice", jun, 40, ["blockId": key("공지"), "suggestion": ["type": "edit", "text": "공지 글 쓰고 번역 맡기기", "before": "공지 글 쓰기"]]),
                thread("whole", jun, 20, ["comments": [comment("c3", jun, "시험 서버는 수요일에 비어요.", 20)]]),
            ]
        }
    }
#endif
