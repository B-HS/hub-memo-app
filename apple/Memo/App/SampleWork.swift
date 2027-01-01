#if DEBUG
    import MemoKit
    import SwiftUI

    /// What the hub knows beside the memos of the sample: the calendar, what the memos are connected to, the questions, the automations and the webhooks.
    enum SampleWork {
        static let pageId = "release"
        private static let database = "moving"

        static var answers: [String: JSON] {
            [
                "GET /api/memo/calendar": ["state": "on", "timeZone": "Asia/Seoul"],
                "GET /api/calendar/groups": [
                    ["id": "work", "name": "일", "color": "bg-blue-500", "sortOrder": 0, "isVisible": true], ["id": "home", "name": "집", "color": "bg-green-500", "sortOrder": 1, "isVisible": true],
                ],
                "GET /api/calendar/events/range": .array(events),
                "POST /api/memo/connections/query": [
                    ["id": "k1", "kind": "event", "uid": "sync", "occurrenceDate": .null, "page": ["id": .string(pageId), "title": "가을 업데이트 준비"]],
                    ["id": "k5", "kind": "event", "uid": "sync", "occurrenceDate": day(-7), "page": ["id": "book", "title": "읽는 책"]],
                ],
                "GET /api/memo/pages/\(pageId)/connections": .array(connections),
                "GET /api/ai/providers": [["id": 1, "provider": "anthropic", "status": "active"], ["id": 2, "provider": "ollama", "status": "disabled"]],
                "GET /api/ai/anthropic/models": [["modelId": "sample", "displayName": "Claude"]],
                "GET /api/memo/rag/settings": ["indexer": "server", "pageCount": 42, "indexedPageCount": 42, "serverSeenAt": moment(3)],
                "GET /api/memo/asks": [
                    "items": [
                        ["id": "a1", "title": "느린 화면 세 곳이 어디였지?", "scope": .null, "updatedAt": moment(12)], ["id": "a2", "title": "이사 전에 끝낼 일", "scope": .null, "updatedAt": moment(1500)],
                        ["id": "a3", "title": "제주에서 갈 만한 곳", "scope": .null, "updatedAt": moment(4400)],
                    ], "nextCursor": .null,
                ],
                "GET /api/memo/asks/a1/messages": .array(messages),
                "GET /api/memo/pages/\(database)/automations": .array(automations),
                "GET /api/memo/webhooks": [webhook("w1", "배포 알림", "https://hooks.example.com/memo", isActive: true), webhook("w2", "백업", "https://backup.example.com/in", isActive: false)],
                "GET /api/memo/webhooks/w1/deliveries": [
                    "items": [
                        delivery("d1", "page.updated", "delivered", 200, 4, 182), delivery("d2", "page.created", "delivered", 200, 60, 95),
                        delivery("d3", "page.trashed", "failed", 502, 300, 1204), delivery("d4", "ping", "delivered", 204, 1500, 88),
                    ], "nextCursor": .null,
                ],
            ]
        }

        /// What a dialog of the pictures is about.
        static func dialog(_ name: String, _ pages: [MemoPage]) -> DialogRequest? {
            switch name {
            case "lock": return pages.first { $0.id == "trip" }.map(DialogRequest.lock)
            case "purge": return pages.first { $0.id == "trip" }.map(DialogRequest.removeForGood)
            case "convert": return pages.first { $0.id == "read" }.map(DialogRequest.convertFolder)
            case "event-remove": return events.first.flatMap(CalendarEvent.init(hub:)).map { .removeEvent($0) }
            case "event": return events.first.flatMap(CalendarEvent.init(hub:)).map { .event($0) }
            case "connect": return pages.first { $0.id == pageId }.map { .connect($0) }
            case "blog": return pages.first { $0.id == pageId }.map { .blogDraft($0) }
            case "automations": return pages.first { $0.id == database }.map { .automations($0) }
            case "automation":
                return pages.first { $0.id == database }.flatMap { page in
                    automations.last.flatMap(Automation.init).map { .automation($0, page, sourceId: SampleDatabase.rowSourceId, isFromList: false) }
                }
            default: return nil
            }
        }

        private nonisolated static func day(_ days: Int) -> JSON { .string(Day.adding(days, to: Day.today)) }
        private static func moment(_ minutes: Double) -> JSON { .string(Moment.write(Date(timeIntervalSinceNow: -minutes * 60))) }

        private static let events: [JSON] = {
            func event(_ uid: String, _ title: String, _ from: Int, _ to: Int? = nil, _ times: (String, String)? = nil, group: String? = nil, more: JSON = [:]) -> JSON {
                let base: JSON = [
                    "uid": .string(uid), "title": .string(title), "startDate": day(from), "endDate": day(times == nil ? (to ?? from) + 1 : to ?? from), "isAllDay": .bool(times == nil),
                    "startTime": .optional(times?.0), "endTime": .optional(times?.1), "groupId": .optional(group), "status": "confirmed", "occurrenceId": .string("\(uid):\(from)"),
                    "occurrenceDate": day(from),
                ]
                return base.merging(more.object ?? [:])
            }
            let weekly: JSON = ["location": "3층 회의실", "description": "이번 주에 끝낸 일과 막힌 일만 짧게.", "rrule": ["freq": "WEEKLY"]]
            return [event("sync", "주간 회의", 0, nil, ("10:00", "10:30"), group: "work", more: weekly), event("lunch", "점심 약속", 0, nil, ("12:30", "13:30"), more: ["location": "연남동"])]
                + [-14, -7, 7, 14].map { event("sync", "주간 회의", $0, nil, ("10:00", "10:30"), group: "work", more: weekly) }
                + [
                    event("trip", "제주 여행", 2, 5, group: "home"), event("dentist", "치과", 1, nil, ("16:00", "17:00"), group: "home"),
                    event("launch", "가을 업데이트 공개", 6, group: "work", more: ["color": "bg-orange-500"]), event("bill", "관리비 내는 날", -3, more: ["status": "cancelled"]),
                ]
        }()

        private static var connections: [JSON] {
            func connection(_ id: String, _ kind: String, _ title: String, _ target: JSON, _ detail: JSON) -> JSON {
                let base: JSON = ["id": .string(id), "pageId": .string(pageId), "kind": .string(kind), "title": .string(title), "detail": detail, "createdAt": moment(90)]
                return base.merging(target.object ?? [:])
            }
            return [
                connection(
                    "k1", "event", "주간 회의", ["uid": "sync", "occurrenceDate": .null],
                    ["startDate": day(0), "endDate": day(0), "startTime": "10:00", "endTime": "10:30", "isAllDay": false, "isRecurring": true, "groupId": "work"]),
                connection("k2", "mail", "번역 견적 보냅니다", ["messageId": 12], ["accountId": 1, "from": ["name": "이지우", "address": "jiwoo@example.com"], "receivedAt": moment(2600)]),
                connection("k3", "file", "공개 일정표.pdf", ["assetId": 7], ["mimeType": "application/pdf", "type": "pdf", "sizeBytes": 184_320, "folderId": .null]),
                connection("k4", "post", "가을 업데이트 준비", ["postId": 31], ["status": "draft", "publishedAt": .null]),
            ]
        }

        private static var messages: [JSON] {
            [
                ["id": "m1", "role": "user", "content": "느린 화면 세 곳이 어디였지?", "sources": []],
                [
                    "id": "m2", "role": "assistant", "usedVectors": true, "coverage": "excerpts",
                    "content": "느리다고 적어 둔 화면은 **목록, 찾기, 기록** 세 곳이에요 [1].\n\n- 기록이 가장 급하다고 적혀 있어요 [1].\n- 고친 뒤에는 시험 서버에서 다시 재기로 했어요 [2].",
                    "sources": [
                        ["number": 1, "pageId": .string(pageId), "pageTitle": "가을 업데이트 준비", "blockId": .null, "quote": "느린 화면 세 곳 고치기"],
                        ["number": 2, "pageId": "book", "pageTitle": "읽는 책", "blockId": .null, "quote": "잰 값을 먼저 적는다"],
                    ],
                ],
            ]
        }

        private static var automations: [JSON] {
            func automation(_ id: String, _ name: String, _ trigger: JSON, _ actions: JSON) -> JSON {
                ["id": .string(id), "pageId": .string(database), "sourceId": .string(SampleDatabase.rowSourceId), "name": .string(name), "trigger": trigger, "actions": actions, "isActive": true, "failure": .null]
            }
            return [
                automation("b1", "끝냄", ["type": "button"], [["type": "set_values", "title": .null, "values": ["status": ["status": "done"]]]]),
                automation(
                    "t1", "끝난 일 알리기",
                    [
                        "type": "rows", "on": ["edited"], "propertyIds": ["status"],
                        "filter": ["match": "all", "conditions": [["propertyId": "status", "operator": "any_of", "value": ["done"]]]],
                    ],
                    [["type": "notify", "to": ["owner"], "text": "이삿일 하나를 끝냈습니다."], ["type": "set_values", "title": .null, "values": ["day": ["take": "today"]]]]),
            ]
        }

        private static func webhook(_ id: String, _ name: String, _ url: String, isActive: Bool) -> JSON {
            [
                "id": .string(id), "name": .string(name), "url": .string(url), "events": ["page.created", "page.updated", "page.trashed"], "pageId": .null, "isActive": .bool(isActive),
                "failingSince": .null, "createdAt": moment(9000),
            ]
        }

        private static func delivery(_ id: String, _ event: String, _ status: String, _ answer: Double, _ minutes: Double, _ duration: Double) -> JSON {
            [
                "id": .string(id), "event": .string(event), "payload": ["event": .string(event), "page": ["id": .string(pageId), "title": "가을 업데이트 준비"]], "status": .string(status),
                "attempts": 1, "nextAt": .null, "responseStatus": .number(answer), "failure": .null, "durationMs": .number(duration), "createdAt": moment(minutes),
            ]
        }
    }
#endif
