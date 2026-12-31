#if DEBUG
    import Foundation
    import MemoKit

    /// A database for the pictures: what has to be done before a move, with one view of every kind.
    enum SampleDatabase {
        static let id = "moving"
        private static let sourceId = "moving-tasks"
        private static let blockId = "moving-block"

        private static func option(_ id: String, _ name: String, _ color: OptionColor, at position: String, _ group: StatusGroup? = nil) -> JSON {
            ["id": .string(id), "name": .string(name), "color": .string(color.rawValue), "group": .optional(group?.rawValue), "position": .string(position)]
        }

        private static func property(_ id: String, _ name: String, _ type: PropertyType, at position: String, _ config: JSON = [:], _ options: [JSON] = []) -> JSON {
            [
                "id": .string(id), "name": .string(name), "type": .string(type.rawValue), "position": .string(position), "config": config, "options": .array(options),
            ]
        }

        private static let source = MemoSource(raw: [
            "id": .string(sourceId), "databaseId": .string(id), "title": "할 일", "position": "V",
            "settings": ["tasks": ["statusId": "status", "dateId": "day"], "page": ["pinned": ["status", "day", "cost"], "place": "side"]],
            "properties": [
                property("title", "이름", .title, at: "a"),
                property("status", "상태", .status, at: "b", [:], [
                    option("todo", "할 일", .gray, at: "a", .todo), option("doing", "하는 중", .blue, at: "b", .inProgress), option("done", "끝", .green, at: "c", .complete),
                ]),
                property("room", "방", .select, at: "c", [:], [
                    option("living", "거실", .orange, at: "a"), option("kitchen", "부엌", .yellow, at: "b"), option("bed", "침실", .purple, at: "c"),
                ]),
                property("day", "날짜", .date, at: "d"),
                property("cost", "비용", .number, at: "e", ["number": ["unit": "won"]]),
                property("kinds", "종류", .multiSelect, at: "f", [:], [option("buy", "사기", .pink, at: "a"), option("call", "전화", .blue, at: "b"), option("pack", "싸기", .brown, at: "c")]),
                property("paid", "냈음", .checkbox, at: "g"),
                property("site", "주소", .url, at: "h"),
            ],
        ])

        private static func view(_ type: ViewType, _ name: String, at position: String, block: String? = nil, page: String = id, _ config: JSON = [:]) -> MemoView {
            MemoView(raw: [
                "id": .string(block == nil ? "view-\(type.rawValue)" : "\(block ?? "")-\(type.rawValue)"), "pageId": .string(page), "blockId": .optional(block),
                "sourceId": type == .dashboard ? .null : .string(sourceId), "name": .string(name), "type": .string(type.rawValue), "position": .string(position), "config": config,
            ])
        }

        private static func shown(_ ids: String...) -> JSON { .array(ids.map { ["propertyId": .string($0), "isVisible": true] }) }

        private static let views = [
            view(.table, "표", at: "a", ["calculations": [["propertyId": "cost", "function": "sum"], ["propertyId": "status", "function": "count_per_group"]]]),
            view(.board, "보드", at: "b", ["group": ["propertyId": "status", "by": "value"], "properties": shown("room", "day", "cost"), "card": ["hasColoredColumns": true]]),
            view(.calendar, "달력", at: "c", ["datePropertyId": "day", "properties": shown("status")]),
            view(.timeline, "타임라인", at: "d", ["datePropertyId": "day", "scale": "two_weeks", "properties": shown("room")]),
            view(.gallery, "갤러리", at: "e", ["properties": shown("status", "cost")]),
            view(.list, "목록", at: "f", ["properties": shown("room", "status", "day"), "group": ["propertyId": "room", "by": "value"]]),
            view(.chart, "차트", at: "g", [
                "group": ["propertyId": "room", "by": "value"], "subgroup": ["propertyId": "status", "by": "value"],
                "chart": ["type": "column", "value": ["propertyId": "cost", "function": "sum"], "hasLabels": true],
            ]),
            view(.feed, "피드", at: "h", ["properties": shown("status", "day")]),
            view(.form, "양식", at: "i"),
            view(.dashboard, "대시보드", at: "j", ["dashboard": ["rows": [["height": "medium", "widgets": [["viewId": "view-dashboard-chart", "width": 5], ["viewId": "view-dashboard-table", "width": 7]]]], "filters": []]]),
            view(.chart, "상태마다", at: "a", block: "view-dashboard", ["group": ["propertyId": "status", "by": "value"], "chart": ["type": "donut"]]),
            view(.table, "아직 남은 일", at: "b", block: "view-dashboard", ["filter": ["match": "all", "conditions": [["propertyId": "status", "operator": "none_of", "value": ["done"]]]], "properties": shown("status", "day")]),
            view(.table, "남은 일", at: "a", block: blockId, page: "move-memo", ["properties": shown("status", "day", "cost")]),
            view(.board, "방마다", at: "b", block: blockId, page: "move-memo", ["group": ["propertyId": "room", "by": "value"], "properties": shown("status")]),
        ]

        /// The text of a memo with the database in it.
        static let blocks: [JSON] = [
            ["type": "paragraph", "content": [["type": "text", "text": "이사는 셋째 주 토요일. 남은 일은 아래 표에 적고, 끝나면 바로 표시한다."]]],
            ["type": "pageLink", "attrs": ["id": .string(blockId), "pageId": .string(id)]],
            ["type": "paragraph"],
        ]

        /// Its text: what has to be done and in which days from today, for how much.
        static func rows(_ make: (_ id: String, _ title: String, _ position: String, _ values: [String: JSON]) -> MemoPage) -> [MemoPage] {
            func values(_ status: String, _ room: String, _ from: Int, _ to: Int? = nil, _ cost: Double? = nil, _ kinds: [String] = [], isPaid: Bool = false) -> [String: JSON] {
                let day = { (count: Int) in JSON.string(Day.adding(count, to: Day.today)) }
                var values: [String: JSON] = [
                    "status": ["status": .string(status)], "room": ["select": .string(room)], "day": ["date": ["from": day(from), "to": to.map(day) ?? .null, "timeZone": .null]],
                ]
                if let cost { values["cost"] = ["number": .number(cost)] }
                if !kinds.isEmpty { values["kinds"] = ["multi_select": .array(kinds.map(JSON.string))] }
                if isPaid { values["paid"] = ["checkbox": true] }
                return values
            }
            return [
                make("row-truck", "이삿짐 차 예약", "a", values("done", "living", -6, nil, 480_000, ["call"], isPaid: true)),
                make("row-sofa", "소파 치수 다시 재기", "b", values("doing", "living", 0)),
                make("row-books", "책 상자에 담기", "c", values("doing", "living", -1, 3, 18_000, ["pack", "buy"], isPaid: true)),
                make("row-gas", "가스 끊기 전화", "d", values("todo", "kitchen", 1, nil, nil, ["call"])),
                make("row-dishes", "그릇 싸기", "e", values("todo", "kitchen", 4, 6, 9_000, ["pack"])),
                make("row-fridge", "냉장고 비우기", "f", values("todo", "kitchen", 7)),
                make("row-curtain", "커튼 주문", "g", values("done", "bed", -3, nil, 126_000, ["buy"], isPaid: true)),
                make("row-bed", "침대 나누어 옮기기", "h", values("todo", "bed", 8, 9, 70_000, ["call"])),
                make("row-lamp", "스탠드 고르기", "i", values("todo", "bed", -2, nil, 54_000, ["buy"])),
            ]
        }

        static let structure = MemoStructure(sources: [source], views: views)
        static let rowSourceId = sourceId
    }
#endif
