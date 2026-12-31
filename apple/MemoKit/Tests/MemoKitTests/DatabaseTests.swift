import Foundation
import Testing

@testable import MemoKit

private func makeProperty(_ type: String, _ id: String, _ more: [String: JSON] = [:]) -> JSON {
    .object(["id": .string(id), "type": .string(type), "name": .string(id), "config": [:], "position": "a0"].merging(more) { $1 })
}

private func makeOption(_ id: String, _ group: String? = nil, name: String? = nil, at position: String = "a0") -> JSON {
    ["id": .string(id), "name": .string(name ?? id), "group": .optional(group), "position": .string(position)]
}

private func makeSource(_ id: String, in databaseId: String = "db", settings: JSON = ["layout": [:]], _ properties: [JSON]) -> MemoSource {
    MemoSource(raw: ["id": .string(id), "databaseId": .string(databaseId), "title": "", "position": "a0", "settings": settings, "properties": .array(properties)])
}

private func makeView(_ type: String, of sourceId: String = "tasks", _ config: JSON = [:]) -> MemoView {
    MemoView(raw: [
        "id": "view", "pageId": "db", "sourceId": .string(sourceId), "blockId": nil, "name": "", "type": .string(type), "position": "a0",
        "config": config,
    ])
}

private func makeRow(_ id: String, _ values: [String: JSON] = [:]) -> MemoPage {
    var page = makePage(id, id)
    page.position = id
    page.values = values
    return page
}

private func makeDate(_ from: String, _ to: String? = nil) -> JSON { ["date": ["from": .string(from), "to": .optional(to), "timeZone": nil]] }

private let states = [makeOption("todo", "todo", at: "a0"), makeOption("doing", "in_progress", at: "a1"), makeOption("done", "complete", at: "a2")]
private let tasks = makeSource("tasks", [
    makeProperty("title", "title"), makeProperty("status", "status", ["options": .array(states)]),
    makeProperty("multi_select", "tags", ["options": [makeOption("food"), makeOption("move", at: "a1")]]),
    makeProperty("number", "cost"), makeProperty("date", "day"), makeProperty("checkbox", "checked"), makeProperty("person", "owner"),
])
/// A Tuesday.
private let calendar = MemoCalendar(today: "2026-12-29", weekStartsOn: .monday)
private let context = RowContext(properties: tasks.properties, calendar: calendar, me: "user-1")
private let rows = [
    makeRow("a", ["status": ["status": "done"], "cost": ["number": 30], "day": makeDate("2026-12-29"), "tags": ["multi_select": ["food", "move"]]]),
    makeRow("b", ["status": ["status": "todo"], "cost": ["number": 10], "day": makeDate("2026-12-31", "2027-01-04"), "checked": ["checkbox": true]]),
    makeRow("c", ["cost": ["number": 20], "day": makeDate("2026-11-30"), "owner": ["person": ["user-1"]], "tags": ["multi_select": ["move"]]]),
    makeRow("d"),
]

extension [MemoPage] {
    fileprivate var ids: String { map(\.id).joined() }
}

/// The same rows and answers as in the tests of the web app.
struct ViewTests {
    private func filter(_ conditions: JSON...) -> String {
        let fits = MemoFilter(conditions: conditions).rowTest(in: context)
        return rows.filter { fits?($0) ?? true }.ids
    }

    private func sort(_ sorts: RowSort...) -> String { sortRows(rows.reversed(), by: sorts, tasks.properties).ids }

    private func groups(_ propertyId: String, _ way: GroupWay = .value, _ change: (inout Grouping) -> Void = { _ in }) throws -> [String] {
        var grouping = Grouping(propertyId: propertyId, by: way)
        change(&grouping)
        return ViewGrouping(grouping: grouping, property: try #require(tasks.property(propertyId))).groups(of: rows, in: calendar).map { "\($0.key.written):\($0.rows.ids)" }
    }

    @Test func aConditionThatDoesNotGoWithItsPropertyAsksForNothing() {
        let unknown: JSON = ["propertyId": "cost", "operator": "contains", "value": "2"]
        #expect(MemoFilter(conditions: [unknown, ["match": "any", "conditions": [unknown]]]).rowTest(in: context) == nil)
        #expect(filter(["propertyId": "gone", "operator": "empty"], ["propertyId": "cost", "operator": "<", "value": 20]) == "b")
    }

    @Test func rowsWithoutAnythingComeLast() {
        #expect(sort(RowSort(.property("cost"))) == "bcad")
        #expect(sort(RowSort(.property("cost"), .desc)) == "acbd")
        #expect(sort(RowSort(.property("day"), .desc)) == "bacd")
        #expect(sort(RowSort(.property("status"))) == "bacd")
        #expect(sort() == "abcd")
        #expect(sort(RowSort(.property("gone"), .desc)) == "abcd")
        #expect(sort(RowSort(.field(.title), .desc)) == "dcba")
    }

    @Test func groupsAreOptionsStepsAndMonths() throws {
        #expect(try groups("status") == ["todo:b", "doing:", "done:a", ":cd"])
        #expect(try groups("status") { ($0.hidesEmpty, $0.direction) = (true, .desc) } == ["done:a", "todo:b", ":cd"])
        #expect(try groups("status", .statusGroup).map { $0.split(separator: ":").first ?? "" } == ["todo", "in_progress", "complete", "cd"])
        #expect(try groups("tags") == ["food:a", "move:ac", ":bd"])
        #expect(try groups("cost") { $0.size = 20 } == ["0:b", "20:ac", ":d"])
        #expect(try groups("day", .month) == ["2026-11-01:c", "2026-12-01:ab", ":d"])
        #expect(try groups("checked") == ["false:acd", "true:b"])
    }

    @Test func aRowThatIsPutIntoAGroupGetsWhatItStandsFor() throws {
        func view(_ id: String, _ way: GroupWay = .value) throws -> ViewGrouping {
            ViewGrouping(grouping: Grouping(propertyId: id, by: way), property: try #require(tasks.property(id)))
        }
        #expect(try view("status").target(.text("done")) == .value(.status("done")))
        #expect(try view("status", .statusGroup).target(.text("complete")) == .value(.status("done")))
        #expect(try view("status").target(.nothing) == .value(nil))
        #expect(try view("tags").target(.text("food"), from: (.multiSelect(["move"]), .text("move"))) == .value(.multiSelect(["food"])))
        #expect(try view("tags").target(.nothing, from: (.multiSelect(["move", "food"]), .text("move"))) == .value(.multiSelect(["food"])))
        #expect(try view("checked").target(.flag(false)) == .value(nil))
        #expect(try view("title", .letter).target(.text("A")) == .closed)
    }

    @Test func calculationsAreTheSame() throws {
        func calculate(_ function: CalculationFunction, _ id: String, _ rows: [MemoPage] = rows) throws -> Calculated? {
            function.calculate(rows, try #require(tasks.property(id)))
        }
        #expect(try calculate(.count, "cost") == .count(4))
        #expect(try calculate(.countEmpty, "cost") == .count(1))
        #expect(try calculate(.percentNotEmpty, "cost") == .share(0.75))
        #expect(try calculate(.sum, "cost") == .number(60))
        #expect(try calculate(.average, "cost") == .number(20))
        #expect(try calculate(.median, "cost") == .number(20))
        #expect(try calculate(.range, "cost") == .number(20))
        #expect(try calculate(.countValues, "tags") == .count(3))
        #expect(try calculate(.countUnique, "tags") == .count(2))
        #expect(try calculate(.latest, "day") == .date("2027-01-04"))
        #expect(try calculate(.dateRange, "day") == .days(35))
        #expect(try calculate(.percentChecked, "checked") == .share(0.25))
        #expect(try calculate(.sum, "cost", []) == nil)
        #expect(try calculate(.percentEmpty, "cost", []) == nil)
    }

    @Test func aViewFiltersSortsAndGroups() {
        let config: JSON = [
            "filter": ["match": "all", "conditions": [["propertyId": "cost", "operator": "not_empty"]]],
            "sorts": [["propertyId": "cost", "direction": "asc"]],
            "group": ["propertyId": "status", "by": "value", "direction": "asc", "hidden": ["doing"]],
        ]
        var view = makeView("table", config)
        let shown = listViewRows(rows, tasks, view, calendar: calendar, me: nil)
        #expect(shown.rows.ids == "bca")
        #expect(shown.groups?.map(\.key) == [.text("todo"), .text("done"), .nothing])

        view.raw["preference"] = view.preferring(filter: MemoFilter(), sorts: [])
        #expect(listViewRows(rows, tasks, view, calendar: calendar, me: nil).rows.ids == "abcd")
    }

    @Test func aNewRowGetsWhatTheConditionsName() {
        let conditions: [JSON] = [
            ["propertyId": "status", "operator": "any_of", "value": ["doing"]], ["propertyId": "tags", "operator": "any_of", "value": ["food", "move"]],
            ["propertyId": "checked", "operator": "is", "value": true], ["propertyId": "cost", "operator": ">", "value": 3],
        ]
        let fitting = tasks.fittingValues(for: makeView("table", ["filter": ["match": "all", "conditions": .array(conditions)]]))
        #expect(fitting == ["status": ["status": "doing"], "checked": ["checkbox": true]])
    }

    @Test func aCardGoesToAnotherColumnAndBetweenTwoCards() throws {
        let view = ViewGrouping(grouping: Grouping(propertyId: "status"), property: try #require(tasks.property("status")))
        let steps = tasks.cardSteps(view, CardMove(page: rows[0], from: .text("done"), to: .nothing, rows: [rows[2], rows[3]], before: rows[3]), isSorted: false)
        #expect(steps.count == 2 && steps.first == .setValues(id: "a", values: ["status": nil]))
        guard case .movePage("a", "db", let position)? = steps.last else { return #expect(Bool(false)) }
        #expect(position > "c" && position < "d")
        #expect(tasks.cardSteps(view, CardMove(page: rows[0], from: .text("done"), to: .text("done"), rows: [rows[0]], before: nil), isSorted: false).isEmpty)

        func move(_ rowId: String, _ overId: String) -> String {
            guard case .movePage(_, _, let position)? = tasks.rowSteps(rows, rowId, over: overId).first else { return "" }
            return rows.map { row in
                var row = row
                if row.id == rowId { row.position = position }
                return row
            }.sorted { $0.position < $1.position }.ids
        }
        #expect([move("a", "c"), move("d", "b"), move("a", "d"), move("a", "a"), move("a", "gone")] == ["bcad", "adbc", "bcda", "", ""])
    }

    @Test func partsStandBelowTheirRow() throws {
        let source = makeSource("rows", settings: ["parentId": "parent"], [makeProperty("relation", "parent", ["config": ["relation": ["sourceId": "rows"], "isSingle": true]])])
        let parent = try #require(source.parentProperty)
        func row(_ id: String, _ parentId: String? = nil) -> MemoPage { makeRow(id, parentId.map { ["parent": ["relation": [.string($0)]]] } ?? [:]) }
        func show(_ rows: [MemoPage], _ folded: Set<String> = []) -> [String] {
            rowLines(rows, relation: parent, foldedIds: folded).map { "\($0.page.id)\($0.depth)\($0.isOpen.map { $0 ? "+" : "-" } ?? "")" }
        }
        let rows = [row("a"), row("b"), row("x", "a"), row("y", "x")]
        #expect(show(rows) == ["a0+", "x1+", "y2", "b0"])
        #expect(show(rows, ["a"]) == ["a0-", "b0"])
        #expect(show([row("x", "gone"), row("y", "z"), row("z", "y")]) == ["x0", "y0", "z0"])
    }
}

struct MadeValueTests {
    private static func rollup(_ id: String, _ propertyId: String, _ function: String) -> JSON {
        makeProperty("rollup", id, ["config": ["rollup": ["relationId": "tasks", "propertyId": .string(propertyId), "function": .string(function)]]])
    }

    private let projects = makeSource("projects", in: "a", [
        makeProperty("title", "project-title"), makeProperty("relation", "tasks", ["config": ["relation": ["sourceId": "todo"]]]),
        rollup("sum", "cost", "sum"), rollup("done", "shipped", "percent_checked"), rollup("last", "due", "latest"), rollup("kinds", "kind", "show_unique"),
        rollup("names", "task-title", "show_original"), rollup("people", "owner", "show_unique"), rollup("back", "project", "show_original"),
        rollup("taxed", "tax", "sum"), makeProperty("formula", "score", ["config": ["formula": ["expression": "prop(\"sum\") * 2"]]]),
    ])
    private let todo = makeSource("todo", in: "b", [
        makeProperty("title", "task-title"), makeProperty("number", "cost", ["config": ["number": ["unit": "won", "shape": "number"]]]),
        makeProperty("checkbox", "shipped"), makeProperty("date", "due"), makeProperty("person", "owner"),
        makeProperty("select", "kind", ["options": [makeOption("k1", name: "화면"), makeOption("k2", name: "서버")]]),
        makeProperty("relation", "project", ["mirrorOf": "tasks", "config": ["relation": ["sourceId": "projects"]]]),
        makeProperty("formula", "tax", ["config": ["formula": ["expression": "prop(\"cost\") * 0.1"]]]),
    ])

    @Test func rollupsAndFormulasAreSeenAsWhatTheyComeTo() throws {
        func task(_ id: String, _ cost: Double, _ values: [String: JSON] = [:]) -> MemoPage {
            var page = makeRow(id, ["cost": ["number": .number(cost)], "project": ["relation": ["web"]]].merging(values) { $1 })
            page.sourceId = "todo"
            return page
        }
        var web = makeRow("web", ["tasks": ["relation": ["one", "two", "gone"]]])
        web.sourceId = "projects"
        var gone = task("gone", 9000)
        gone.trashedAt = "2026-12-29T00:00:00.000Z"
        let pages = [
            web, gone, task("one", 1000, ["shipped": ["checkbox": true], "kind": ["select": "k1"], "owner": ["person": ["me"]]]),
            task("two", 500, ["due": makeDate("2027-01-03"), "kind": ["select": "k1"], "owner": ["person": ["me"]]]),
        ]
        let sources = ["projects": projects, "todo": todo]
        let map = PageMap(uniqueKeysWithValues: pages.map { ($0.id, $0) })
        let reader = MadeReader(pages: map, sources: sources, hubValues: ["web": ["score": ["formula": ["number": 3000]], "taxed": ["rollup": ["number": 150]]]])
        let seen = reader.see(projects)
        let row = try #require(reader.fill([web], of: projects).first)
        func value(_ id: String) -> RowValue? { seen.property(id).flatMap { row.value(of: $0) } }

        #expect(value("tasks") == .relation(["one", "two"]))
        #expect(value("sum") == .number(1500) && value("done") == .number(0.5) && value("score") == .number(3000) && value("taxed") == .number(150))
        #expect(value("last")?.date?.from == "2027-01-03")
        #expect(value("names")?.text == "one, two" && value("kinds")?.text == "화면")
        #expect(value("people") == .person(["me"]) && value("back") == .relation(["web", "web"]))
        #expect(["sum", "done", "last", "kinds", "people", "back", "score"].map { seen.property($0)?.type } == [.number, .number, .date, .text, .person, .relation, .number])
        #expect(seen.property("sum")?.madeBy == .rollup && seen.property("sum")?.isWritten == false)
        #expect(seen.property("done")?.config["number"]["unit"] == "percent")
        #expect(MadeReader.hubProperties(of: projects, in: sources).map(\.id) == ["taxed", "score"])

        let isLarge = MemoFilter(conditions: [["propertyId": "sum", "operator": ">", "value": 1000]])
            .rowTest(in: RowContext(properties: seen.properties, calendar: calendar, me: "me"))
        #expect(isLarge?(row) == true)
    }

    @Test func aFormulaIsReadByNames() {
        let named = makeSource("todo", [makeProperty("number", "cost", ["name": "비용 \"원\""])])
        #expect(FormulaText.named("prop(\"cost\") * 2 + prop(\"nobody\")", ["todo": named]) == "prop(\"비용 \\\"원\\\"\") * 2 + prop(\"nobody\")")
        let begun = FormulaText.insert("round()", into: "1 + rou", at: 7, replacesWord: true)
        #expect(begun.expression == "1 + round()" && begun.caret == 10)
        let inside = FormulaText.insert("prop(\"비용\")", into: "round()", at: 6, replacesWord: false)
        #expect(inside.expression == "round(prop(\"비용\"))" && inside.caret == 16)
    }
}

struct RowBarTests {
    private let source = makeSource("tasks", [makeProperty("created_time", "made"), makeProperty("date", "day"), makeProperty("date", "due")])

    @Test func aBarIsReadMovedAndWritten() throws {
        let one = try #require(source.dateSource(of: makeView("calendar")))
        #expect(one.start.id == "day" && one.end == nil)
        let two = try #require(source.dateSource(of: makeView("calendar", ["datePropertyId": "day", "endPropertyId": "due"])))
        let page = makeRow("row", ["day": makeDate("2027-01-04", "2027-01-06"), "due": makeDate("2027-01-02")])
        #expect(one.bar(of: page).map { [$0.from, $0.to] } == ["2027-01-04", "2027-01-06"])
        #expect(two.bar(of: page).map { [$0.from, $0.to] } == ["2027-01-04", "2027-01-04"])
        #expect(one.bar(of: makeRow("empty")) == nil)

        let bar = RowBar(page: page, from: "2027-01-04", to: "2027-01-06")
        func change(_ kind: BarChange.Kind, _ days: Int) -> [String] {
            let next = bar.changing(BarChange(kind, days: days))
            return [next.from, next.to]
        }
        #expect(change(.move, 3) == ["2027-01-07", "2027-01-09"])
        #expect(change(.start, 9) == ["2027-01-06", "2027-01-06"])
        #expect(change(.end, -9) == ["2027-01-04", "2027-01-04"])

        func days(_ value: JSON?) -> [String?] { [value?["date"]["from"].string, value?["date"]["to"].string] }
        let day = makeRow("row", ["day": makeDate("2027-01-04")])
        #expect(days(one.values(of: day, after: BarChange(.move, days: 1))["day"]) == ["2027-01-05", nil])
        #expect(days(one.values(of: day, after: BarChange(.end, days: 2))["day"]) == ["2027-01-04", "2027-01-06"])
        let period = makeRow("row", ["day": makeDate("2027-01-04"), "due": makeDate("2027-01-06")])
        #expect(days(two.values(of: period, after: BarChange(.end, days: 1))["due"]) == ["2027-01-07", nil])
        #expect(two.values(of: period, after: BarChange(.move, days: 1)).keys.sorted() == ["day", "due"])
    }

    @Test func barsOfTheSameDayStandInDifferentLanes() {
        func bar(_ id: String, _ from: String, _ to: String? = nil) -> RowBar { RowBar(page: makePage(id), from: from, to: to ?? from) }
        let placed = placeBars(
            [bar("short", "2027-01-04"), bar("long", "2027-01-01", "2027-01-05"), bar("later", "2027-01-06"), bar("gone", "2027-02-01")], from: "2027-01-03", length: 7)
        #expect(placed.map { "\($0.bar.id) \($0.start) \($0.span) \($0.lane) \($0.isStart) \($0.isEnd)" } == [
            "long 0 3 0 false true", "short 1 1 1 true true", "later 3 1 0 true true",
        ])
        #expect(calendar.weeks(ofMonth: "2027-02-14") == ["2027-02-01", "2027-02-08", "2027-02-15", "2027-02-22"])
        #expect(calendar.periodStarts(from: "2026-12-15", length: 60, .month) == ["2026-12-01", "2027-01-01", "2027-02-01"])
        #expect(calendar.periodStarts(from: "2027-01-01", length: 14, .week) == ["2026-12-28", "2027-01-04", "2027-01-11"])
        #expect(calendar.periodStarts(from: "2026-07-01", length: 365, .year) == ["2026-01-01", "2027-01-01"])
    }
}

struct ChartTests {
    private let source = makeSource("rows", [
        makeProperty("title", "name"),
        makeProperty("select", "kind", ["options": .array(["food", "home", "ride", "book", "cat", "tax", "gift"].enumerated().map { makeOption($1, at: "a\($0)") })]),
        makeProperty("checkbox", "paid"), makeProperty("date", "day"), makeProperty("number", "cost"),
    ])
    private let rows = [
        makeSpending("a", "food", "2026-09-03", 30, isPaid: true), makeSpending("b", "food", "2026-09-20", 10), makeSpending("c", "home", "2026-12-01", 50, isPaid: true),
        makeSpending("d", "ride", "2026-12-08", nil), makeSpending("e", nil, nil, 5),
    ]
    private let sum: JSON = ["propertyId": "cost", "function": "sum"]
    private let months: JSON = ["propertyId": "day", "by": "month", "direction": "asc"]
    private let byKind: JSON = ["propertyId": "kind", "by": "value", "direction": "asc", "hidesEmpty": true]

    private static func makeSpending(_ id: String, _ kind: String?, _ day: String?, _ cost: Double?, isPaid: Bool = false) -> MemoPage {
        var values: [String: JSON] = [:]
        if let kind { values["kind"] = ["select": .string(kind)] }
        if let day { values["day"] = makeDate(day) }
        if let cost { values["cost"] = ["number": .number(cost)] }
        if isPaid { values["paid"] = ["checkbox": true] }
        return makeRow(id, values)
    }

    private func draw(_ chart: JSON, _ config: [String: JSON] = [:], _ given: [MemoPage]? = nil) throws -> ChartData {
        let view = makeView("chart", of: "rows", .object(config.merging(["chart": chart]) { $1 }))
        return try #require(ChartData(source, view, listViewRows(given ?? rows, source, view, calendar: calendar, me: nil), in: calendar))
    }
    private func read(_ data: ChartData) -> [String] { data.groups.map { "\($0.isRest ? "rest" : $0.key.written) \($0.value?.plain ?? "-")" } }

    @Test func aChartCountsAndAddsUp() throws {
        #expect(try read(draw([:], ["group": byKind])) == ["food 2", "home 1", "ride 1", " 1"])
        #expect(try read(draw(["value": sum], ["group": byKind])) == ["food 40", "home 50", "ride 0", " 5"])
        #expect(try draw(["type": "number", "value": sum]).total == 95)
        #expect(try read(draw(["value": ["propertyId": "cost", "function": "average"]], ["group": months])).map { $0.split(separator: " ").last } == ["20", "-", "-", "50", "5"])
        #expect(try read(draw(["value": sum, "sort": "descending", "hidesZero": true], ["group": byKind])) == ["home 50", "food 40", " 5"])
        let grown = try draw(["value": sum, "isCumulative": true], ["group": months, "subgroup": byKind])
        #expect(grown.groups.map(\.value) == [40, 40, 40, 90, 95])
        #expect(grown.groups.last?.parts.map(\.value) == [40, 50, 0, 5])
    }

    @Test func whatIsTooMuchForTheColorsComesTogether() throws {
        let many = ["food", "home", "ride", "book", "cat", "tax", "gift"].enumerated().flatMap { index, kind in
            (0...index).map { Self.makeSpending("\(kind)-\($0)", kind, "2026-09-01", 1) }
        }
        let data = try draw([:], ["group": months, "subgroup": byKind], many)
        #expect(data.series.map { $0.isRest ? "rest" : $0.key.written } == ["ride", "book", "cat", "tax", "gift", "rest"])
        #expect(data.groups.first?.parts.map(\.value) == [3, 4, 5, 6, 7, 3])
    }

    @Test func anAxisHasRoundNumbersWithZeroOnIt() {
        #expect(ChartScale([616_200, 455_100]).ticks == [0, 200_000, 400_000, 600_000, 800_000])
        #expect(ChartScale([-3, 12]).ticks == [-5, 0, 5, 10, 15])
        #expect(ChartScale([0.1, 0.3]).ticks == [0, 0.1, 0.2, 0.3])
        #expect(ChartScale([1, 2], smallestStep: 1).ticks == [0, 1, 2])
        #expect(ChartScale([]).max == 1)
        let said = ChartScale([50], min: 20, max: 70)
        #expect(said.ticks == [20, 40, 60] && [10, 20, 45, 70, 99].map(said.place) == [0, 0, 0.5, 1, 1])
    }
}

struct DashboardTests {
    private func write(_ rows: [Dashboard.Row]?) -> String? {
        rows?.map { $0.widgets.map { "\($0.viewId)\($0.width)" }.joined(separator: " ") }.joined(separator: " / ")
    }
    private func read(_ text: String) -> [Dashboard.Row] {
        text.components(separatedBy: " / ").map { row in Dashboard.Row(widgets: row.split(separator: " ").map { Dashboard.Widget(viewId: String($0.prefix(1)), width: Int($0.dropFirst()) ?? 0) }) }
    }
    private func place(_ text: String, _ viewIds: String) -> String? {
        var dashboard = Dashboard(nil)
        dashboard.rows = text.isEmpty ? [] : read(text)
        return write(dashboard.rows(for: viewIds.map(String.init)))
    }

    @Test func widgetsFindTheirPlaces() {
        #expect(place("a6 b6 / c6", "abc") == "a6 b6 / c6")
        #expect(place("a6 b6 / c6", "acde") == "a6 / c6 d6 / e6")
        #expect(place("", "abc") == "a6 b6 / c6")
        #expect(place("a9 b9", "ab") == "a9 / b9")
        #expect(write(Dashboard.resize("a", to: 8, in: read("a6 b6 / c12"))) == "a8 / b6 / c12")
        let rows = read("a4 b4 c4 / d12")
        #expect(write(Dashboard.move("a", to: "c", in: rows)) == "b4 c4 a4 / d12")
        #expect(write(Dashboard.move("d", to: "b", in: rows)) == "a4 / d12 / b4 c4")
        #expect(write(Dashboard.move("a", to: "d", in: rows)) == "b4 c4 / a4 / d12")
        let two = read("a6 b6 / c12")
        #expect(write(Dashboard.step("a", .on, in: two)) == "b6 a6 / c12")
        #expect(write(Dashboard.step("c", .up, in: two)) == "c12 / a6 b6")
        #expect(Dashboard.step("a", .back, in: two) == nil && Dashboard.step("c", .on, in: two) == nil)
    }
}

struct CsvTests {
    private func read(_ text: String) -> [[String]]? { CsvTable(text).map { table in ([table.head] + table.lines).map(table.cells) } }

    @Test func tablesOfOtherAppsAreRead() {
        #expect(read("\u{feff}이름,값\r\n우유,2\r\n") == [["이름", "값"], ["우유", "2"]])
        #expect(read("이름;값\n우유;1,5") == [["이름", "값"], ["우유", "1,5"]])
        #expect(read("이름\t값\n우유\t") == [["이름", "값"], ["우유", ""]])
        #expect(read("a,b\n\"가, 나\",\"첫 줄\n둘째 줄\"") == [["a", "b"], ["가, 나", "첫 줄\n둘째 줄"]])
        #expect(read("a,b\n\"그는 \"\"네\"\" 라고\",\"\"\"\"") == [["a", "b"], ["그는 \"네\" 라고", "\""]])
        #expect(CsvTable("이름,값\n\n") == nil && CsvTable("") == nil)
        #expect(CsvTable.decode(Data([0xc0, 0xcc, 0xb8, 0xa7])) == "이름")
        #expect(CsvTable("이름\n" + (0..<1201).map { "행 \($0)" }.joined(separator: "\n"))?.pieces.map(\.count) == [500, 500, 201])
    }
}

struct SprintTests {
    private let sprints = makeSource("sprints", in: "work", [
        makeProperty("title", "name"), makeProperty("date", "period"), makeProperty("status", "state", ["options": .array(states)]),
    ])
    private let work = makeSource("tasks", in: "work", settings: ["layout": [:], "sprints": ["relationId": "sprint", "dateId": "period", "statusId": "state"]], [
        makeProperty("title", "title"), makeProperty("status", "progress", ["options": .array(states)]),
        makeProperty("relation", "sprint", ["config": ["isSingle": true, "relation": ["sourceId": "sprints"]]]),
        makeProperty("relation", "several", ["config": ["relation": ["sourceId": "sprints"]]]),
    ])

    @Test func sprintsFollowEachOther() throws {
        let sources = ["sprints": sprints, "tasks": work]
        #expect(work.sprintRelations(in: sources).map(\.id) == ["sprint"])
        let parts = try #require(work.sprintParts(in: sources))
        func sprint(_ id: String, _ title: String, _ from: String, _ to: String, _ state: String?) -> (String, MemoPage) {
            var page = makeRow(id, ["period": makeDate(from, to)].merging(state.map { ["state": ["status": .string($0)]] } ?? [:]) { $1 })
            (page.title, page.sourceId, page.parentId) = (title, "sprints", "work")
            return (id, page)
        }
        let run = SprintRun(
            PageMap(uniqueKeysWithValues: [
                sprint("third", "스프린트 3", "2027-01-04", "2027-01-17", nil), sprint("first", "스프린트 1", "2026-12-07", "2026-12-20", "done"),
                sprint("second", "스프린트 2", "2026-12-21", "2027-01-03", "doing"),
            ]), parts)
        #expect(run.all.map(\.id) == ["first", "second", "third"])
        #expect([run.current?.id, run.next?.id, run.last?.id] == ["second", "third", "first"])
        let next = run.plan(today: "2026-12-30", name: "스프린트")
        #expect(next.title == "스프린트 4" && next.from == "2027-01-18" && next.weeks == 2)
        #expect(run.filter(.all, parts.relation) == nil)
        #expect(run.filter(.current, parts.relation)?.conditions == [["propertyId": "sprint", "operator": "any_of", "value": ["second"]]])
    }
}

struct TaskListTests {
    @Test func whatIsLeftToDoComesByItsDay() {
        let source = makeSource("rows", settings: ["tasks": ["statusId": "status", "dateId": "due", "personId": "who"]], [
            makeProperty("status", "status", ["options": .array(states)]), makeProperty("date", "due"), makeProperty("person", "who"),
        ])
        func row(_ id: String, _ day: String?, by person: String? = "me", _ state: String? = nil) -> (String, MemoPage) {
            var values: [String: JSON] = [:]
            if let day { values["due"] = makeDate(day) }
            if let person { values["who"] = ["person": [.string(person)]] }
            if let state { values["status"] = ["status": .string(state)] }
            var page = makeRow(id, values)
            page.sourceId = "rows"
            return (id, page)
        }
        let pages = PageMap(uniqueKeysWithValues: [
            row("late", "2026-12-20"), row("none", nil), row("today", "2026-12-29", by: "user-1"), row("soon", "2027-01-05"), row("later", "2027-01-06"),
            row("done", nil, "done"), row("theirs", "2026-12-29", by: nil),
        ])
        let found = pages.tasks(in: ["rows": source], userId: "user-1").grouped(today: "2026-12-29").map { "\($0.period.rawValue) \($0.tasks.map(\.id).joined())" }
        #expect(found == ["overdue late", "today today", "soon soon", "later later", "undated none"])
    }
}

@Suite struct GridTests {
    private let shape = GridShape(rowIds: ["1", "2", "3"], propertyIds: ["a", "b"])

    @Test func keysStopAtTheEdge() {
        #expect(shape.cell(.up, from: GridCell("1", "b")) == GridCell("1", "b"))
        #expect(shape.cell(.down, from: GridCell("1", "b"), isToEdge: true) == GridCell("3", "b"))
        #expect(shape.cell(.end, from: GridCell("1", "a"), isToEdge: true) == GridCell("3", "b"))
        #expect(shape.neighbor(of: GridCell("1", "b"), isBack: false) == GridCell("2", "a"))
        #expect(shape.neighbor(of: GridCell("3", "b"), isBack: false) == nil)
        #expect(shape.neighbor(of: GridCell("1", "a"), isBack: true) == nil)
        #expect(shape.bounds(of: GridRange(from: GridCell("3", "b"), to: GridCell("2", "a"))) == GridBounds(rows: 1...2, columns: 0...1))
        #expect(shape.bounds(of: GridRange(GridCell("9", "a"))) == nil)
    }

    @Test func cellsGoToSpreadsheetsAndBack() {
        let rows = [["가", "두\n줄", "따옴표 \""], ["", "탭\t", "끝"]]
        #expect(GridText.read(GridText.write(rows)) == rows)
        #expect(GridText.read("a\tb\r\nc\t\r\n") == [["a", "b"], ["c", ""]])
        #expect(GridText.read("\"열린 채") == [["\"열린 채"]])
        #expect(GridText.read("").isEmpty)
    }
}
