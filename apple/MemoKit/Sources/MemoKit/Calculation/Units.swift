import Foundation

/// A measure, or a kind of money.
struct Unit: Equatable {
    var kind: String
    /// How much of the first unit of its kind one of it is.
    var factor: Double
    /// A temperature also begins elsewhere.
    var offset: Double?
    var label: String

    /// Each kind with its units: the names that people write, the first of them as the answer shows it, and the size.
    private static let kinds: KeyValuePairs<String, [(names: String, factor: Double, offset: Double?)]> = [
        "length": [
            ("m meter meters metre metres 미터 メートル", 1, nil),
            ("km kilometer kilometers kilometre kilometres 킬로미터 キロ", 1000, nil),
            ("cm centimeter centimeters 센티미터 센티 センチ", 0.01, nil),
            ("mm millimeter millimeters 밀리미터 ミリ", 0.001, nil),
            ("in inch inches 인치 インチ", 0.0254, nil),
            ("ft foot feet 피트 フィート", 0.3048, nil),
            ("yd yard yards 야드 ヤード", 0.9144, nil),
            ("mi mile miles 마일 マイル", 1609.344, nil),
        ],
        "mass": [
            ("g gram grams 그램 グラム", 1, nil),
            ("kg kilogram kilograms 킬로그램 킬로 キログラム", 1000, nil),
            ("mg milligram milligrams 밀리그램 ミリグラム", 0.001, nil),
            ("t ton tons tonne tonnes 톤 トン", 1_000_000, nil),
            ("oz ounce ounces 온스 オンス", 28.349523125, nil),
            ("lb lbs pound pounds 파운드 ポンド", 453.59237, nil),
            ("근", 600, nil),
        ],
        "volume": [
            ("L l liter liters litre litres 리터 リットル", 1, nil),
            ("mL ml milliliter milliliters 밀리리터 ミリリットル", 0.001, nil),
            ("cup cups 컵 カップ", 0.2365882365, nil),
            ("tbsp tablespoon tablespoons 큰술 大さじ", 0.01478676478125, nil),
            ("tsp teaspoon teaspoons 작은술 小さじ", 0.00492892159375, nil),
            ("gal gallon gallons 갤런 ガロン", 3.785411784, nil),
        ],
        "area": [
            ("m² m2 sqm 제곱미터 平方メートル", 1, nil),
            ("km² km2 제곱킬로미터", 1_000_000, nil),
            ("ha hectare hectares 헥타르 ヘクタール", 10_000, nil),
            ("평 坪", 400.0 / 121, nil),
            ("ft² ft2 sqft", 0.09290304, nil),
            ("acre acres 에이커 エーカー", 4046.8564224, nil),
        ],
        "temperature": [
            ("°C celsius 섭씨 摂氏", 1, 0),
            ("°F fahrenheit 화씨 華氏", 5.0 / 9, 32),
            ("K kelvin 켈빈 ケルビン", 1, 273.15),
        ],
        "time": [
            ("s sec second seconds 초 秒", 1, nil),
            ("min minute minutes 분 分", 60, nil),
            ("h hr hour hours 시간 時間", 3600, nil),
            ("day days 일 日", 86_400, nil),
            ("week weeks 주 週", 604_800, nil),
        ],
        "speed": [
            ("km/h kph 시속", 1, nil),
            ("m/s 초속", 3.6, nil),
            ("mph", 1.609344, nil),
            ("knot knots kn 노트 ノット", 1.852, nil),
        ],
        "data": [
            ("MB megabyte megabytes 메가바이트 메가", 1_000_000, nil),
            ("B byte bytes 바이트", 1, nil),
            ("KB kB kilobyte kilobytes 킬로바이트", 1000, nil),
            ("GB gigabyte gigabytes 기가바이트 기가", 1_000_000_000, nil),
            ("TB terabyte terabytes 테라바이트 테라", 1_000_000_000_000, nil),
            ("KiB", 1024, nil),
            ("MiB", 1_048_576, nil),
            ("GiB", 1_073_741_824, nil),
            ("TiB", 1_099_511_627_776, nil),
        ],
    ]

    private static let named: (exact: [String: Unit], anyCase: [String: Unit]) = {
        var (exact, anyCase): ([String: Unit], [String: Unit]) = ([:], [:])
        for (kind, units) in kinds {
            for (names, factor, offset) in units {
                let names = names.split(separator: " ").map(String.init)
                for name in names {
                    let unit = Unit(kind: kind, factor: factor, offset: offset, label: names[0])
                    exact[name] = unit
                    if anyCase[name.lowercased()] == nil { anyCase[name.lowercased()] = unit }
                }
            }
        }
        return (exact, anyCase)
    }()

    /// `MB` and `mb` differ, so the name is first looked for as it is written.
    static func find(_ name: String) -> Unit? { named.exact[name] ?? named.anyCase[name.lowercased()] }

    /// Nothing where one is a length and the other a weight.
    static func convert(_ value: Double, from: Unit, to: Unit) -> Double? {
        guard from.kind == to.kind else { return nil }
        guard let start = from.offset, let end = to.offset else { return value * from.factor / to.factor }
        return (value - start) * from.factor / to.factor + end
    }
}

enum Currency {
    /// The names that people have for money beside its code.
    private static let names = [
        "$": "USD", "달러": "USD", "불": "USD", "dollar": "USD", "dollars": "USD", "ドル": "USD",
        "₩": "KRW", "원": "KRW", "won": "KRW", "ウォン": "KRW", "¥": "JPY", "엔": "JPY",
        "yen": "JPY", "円": "JPY", "€": "EUR", "유로": "EUR", "euro": "EUR", "euros": "EUR",
        "ユーロ": "EUR", "£": "GBP", "위안": "CNY", "yuan": "CNY", "元": "CNY",
    ]
    /// Those that people write in memos. Another word of three letters is more likely a name than money.
    private static let codes = Set("USD KRW JPY EUR GBP CNY AUD BRL CAD CHF CZK DKK HKD HUF IDR ILS INR ISK MXN MYR NOK NZD PHP PLN RON SEK SGD THB TRY TWD VND ZAR".split(separator: " ").map(String.init))

    static func find(_ name: String) -> String? {
        if let named = names[name.lowercased()] { return named }
        let code = name.uppercased()
        return codes.contains(code) ? code : nil
    }
}
