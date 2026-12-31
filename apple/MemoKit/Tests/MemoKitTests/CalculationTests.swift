import MemoCore
import Testing

@testable import MemoKit

struct CalculationTests {
    @Test func aSumIsWorkedOut() {
        let sums = [
            "3 + 4": "7", "Total 3 + 4 * 2": "11", "1,200 x 3": "3,600", "2000 + 26": "2026", "200 + 10%": "220", "(1 + 2) ^ 2": "9", "0.1 + 0.2": "0.3",
            "sqrt(16) - 1": "3", "10 / 4": "2.5", "점심 12000 + 3500": "15500", "-2 ^ 2 + 5": "1",
        ]
        for (sum, answer) in sums { #expect(Calculation.compute(sum) == answer, "\(sum)") }
        #expect(Calculation.compute("room 12") == nil)
        #expect(Calculation.compute("1 +") == nil)
        #expect(Calculation.compute("1 / 0") == nil)
        #expect(Calculation.compute("price * 2", ["price": 18000]) == "36,000")
    }

    @Test func unitsAndMoneyAreTurned() {
        #expect(Calculation.compute("3 + 4 km in m") == "7,000 m")
        #expect(Calculation.compute("30평을 제곱미터로") == "99.1736제곱미터")
        #expect(Calculation.compute("100 °C to °F") == "212 °F")
        #expect(Calculation.compute("20달러를 원으로") == nil)
        #expect(Calculation.needsRates("20달러를 원으로"))
        let rates = ["USD": 1.1, "KRW": 1650.0, "EUR": 1]
        #expect(Calculation.compute("20달러를 원으로", [:], rates) == "30,000원")
        #expect(Calculation.compute("$20 in krw", [:], rates) == "30,000 KRW")
    }

    @Test func answersFollowTheirSums() {
        func line(_ key: String, _ text: String) -> BodyLine {
            BodyLine(
                key: key, kind: "paragraph", attributes: "{}", runs: [BodyRun(text: text, marks: [], atom: nil)], path: [], isObject: false, content: nil)
        }
        let lines = [line("a", "price = 1,000"), line("b", "price * 3 = 2,000"), line("c", "a == b")]
        let answers = Calculation.answers(in: lines, nil)
        #expect(answers.map(\.key) == ["b"])
        #expect(answers.first?.result == "3,000")
        #expect(answers.first?.range == 12..<17)
    }

    @Test func aNumberMovesByItsOwnSteps() {
        #expect(Calculation.Step("18,000").moved("18,000", by: 2) == "20,000")
        #expect(Calculation.Step("0.25").moved("0.25", by: -1) == "0.24")
        #expect(Calculation.Step("3").moved("3", by: -9) == "0")
        #expect(Calculation.number(in: "12 * 3 = 36", at: 6)?.text == "3")
        #expect(Calculation.number(in: "12 * 3 = 36", at: 10) == nil)
        #expect(Calculation.number(in: "a = 5", at: 5)?.text == "5")
    }
}
