import Foundation

/// 「10いんち」「5まいる」「10つぼ」のような数と単位の読みを，ほかの単位にした値の候補にする(「25.4cm」と「10インチ(25.4cm)」)
public enum UnitConversion {
    private enum Dimension { case length, mass, volume, area, speed }

    private struct Unit {
        var readings: [String]
        var name: String
        var dimension: Dimension
        /// 基準の単位(m・g・mL・㎡・km/h)にした大きさ
        var size: Double
        /// 変える先の単位の名前．並びは候補の順
        var targets: [String]
    }

    private static let units: [Unit] = [
        .init(readings: ["みり", "みりめーとる"], name: "mm", dimension: .length, size: 0.001, targets: ["インチ"]),
        .init(readings: ["せんち", "せんちめーとる"], name: "cm", dimension: .length, size: 0.01, targets: ["インチ", "フィート", "尺"]),
        .init(readings: ["めーとる"], name: "m", dimension: .length, size: 1, targets: ["フィート", "ヤード"]),
        .init(readings: ["きろめーとる"], name: "km", dimension: .length, size: 1000, targets: ["マイル", "海里"]),
        .init(readings: ["いんち"], name: "インチ", dimension: .length, size: 0.0254, targets: ["cm"]),
        .init(readings: ["ふぃーと", "ふぃと"], name: "フィート", dimension: .length, size: 0.3048, targets: ["m", "cm"]),
        .init(readings: ["やーど"], name: "ヤード", dimension: .length, size: 0.9144, targets: ["m"]),
        .init(readings: ["まいる"], name: "マイル", dimension: .length, size: 1609.344, targets: ["km"]),
        .init(readings: ["かいり"], name: "海里", dimension: .length, size: 1852, targets: ["km"]),
        .init(readings: ["しゃく"], name: "尺", dimension: .length, size: 10.0 / 33, targets: ["cm"]),
        .init(readings: ["すん"], name: "寸", dimension: .length, size: 1.0 / 33, targets: ["cm"]),
        .init(readings: ["ぐらむ"], name: "g", dimension: .mass, size: 1, targets: ["オンス"]),
        .init(readings: ["きろぐらむ"], name: "kg", dimension: .mass, size: 1000, targets: ["ポンド", "貫"]),
        .init(readings: ["ぽんど"], name: "ポンド", dimension: .mass, size: 453.59237, targets: ["kg"]),
        .init(readings: ["おんす"], name: "オンス", dimension: .mass, size: 28.349523125, targets: ["g"]),
        .init(readings: ["かん"], name: "貫", dimension: .mass, size: 3750, targets: ["kg"]),
        .init(readings: ["もんめ"], name: "匁", dimension: .mass, size: 3.75, targets: ["g"]),
        .init(readings: ["りっとる"], name: "L", dimension: .volume, size: 1000, targets: ["ガロン"]),
        .init(readings: ["がろん"], name: "ガロン", dimension: .volume, size: 3785.411784, targets: ["L"]),
        .init(readings: ["ごう"], name: "合", dimension: .volume, size: 2_401_000.0 / 13_310, targets: ["mL"]),
        .init(readings: ["しょう"], name: "升", dimension: .volume, size: 2_401_000.0 / 1331, targets: ["L"]),
        .init(readings: ["へいべい", "へいほうめーとる"], name: "㎡", dimension: .area, size: 1, targets: ["坪", "畳"]),
        .init(readings: ["つぼ"], name: "坪", dimension: .area, size: 400.0 / 121, targets: ["㎡"]),
        // 不動産の表示の決まりの 1 畳(1.62㎡)
        .init(readings: ["じょう"], name: "畳", dimension: .area, size: 1.62, targets: ["㎡"]),
        .init(readings: ["へくたーる"], name: "ha", dimension: .area, size: 10_000, targets: ["エーカー", "坪"]),
        .init(readings: ["えーかー"], name: "エーカー", dimension: .area, size: 4046.8564224, targets: ["ha", "㎡"]),
        .init(readings: ["のっと"], name: "ノット", dimension: .speed, size: 1.852, targets: ["km/h"]),
        .init(readings: ["まいるまいじ"], name: "mph", dimension: .speed, size: 1.609344, targets: ["km/h"]),
        .init(readings: [], name: "mL", dimension: .volume, size: 1, targets: []),
        .init(readings: [], name: "km/h", dimension: .speed, size: 1, targets: []),
    ]
    private static let unitsByReading = Dictionary(units.flatMap { unit in unit.readings.map { ($0, unit) } }, uniquingKeysWith: { first, _ in first })

    public static func candidates(for reading: String) -> [String] {
        if let temperature = temperature(reading) { return temperature }
        guard let (value, rest) = leadingNumber(reading), let unit = unitsByReading[rest] else { return [] }
        let shown = format(value) + unit.name
        let converted = unit.targets.compactMap { name -> String? in
            guard let target = units.first(where: { $0.name == name && $0.dimension == unit.dimension }) else { return nil }
            return format(value * unit.size / target.size) + name
        }
        return converted + converted.prefix(1).map { "\(shown)(\($0))" }
    }

    /// 「かし100ど」→ 37.78℃，「せっし25ど」→ 77℉
    private static func temperature(_ reading: String) -> [String]? {
        let scales: [(prefix: String, from: String, to: String, convert: (Double) -> Double)] = [
            ("かし", "℉", "℃", { ($0 - 32) * 5 / 9 }), ("せっし", "℃", "℉", { $0 * 9 / 5 + 32 }),
        ]
        for scale in scales where reading.hasPrefix(scale.prefix) {
            guard let (value, rest) = leadingNumber(String(reading.dropFirst(scale.prefix.count))), rest == "ど" else { continue }
            let converted = format(scale.convert(value)) + scale.to
            return [converted, "\(format(value))\(scale.from)(\(converted))"]
        }
        return nil
    }

    /// 頭の数(半角か全角の数字と小数点 1 つ．3 桁区切りの「,」も読む)と，その後ろ．数が無い・長すぎるときは nil
    static func leadingNumber(_ text: String) -> (value: Double, rest: String)? {
        let digits = KanaWidth.halfwidthASCII(from: text).prefix { $0.isASCII && ($0.isNumber || $0 == "." || $0 == ",") }
        let number = digits.filter { $0 != "," }
        guard !digits.isEmpty, digits.count <= DefaultSettings.maximumNumberFormDigits, let value = Double(String(number)), value.isFinite else { return nil }
        return (value, String(text.dropFirst(digits.count)))
    }

    /// 小数は 2 桁まで(1 より小さい数は，0 でない数字が 2 つ出るまで)にし，後ろの 0 を除く
    static func format(_ value: Double) -> String {
        guard value != 0 else { return "0" }
        let magnitude = abs(value)
        let places = magnitude >= 1 ? 2 : min(1 - Int(floor(log10(magnitude))), 8)
        var text = String(format: "%.\(places)f", value)
        if text.contains(".") {
            while text.hasSuffix("0") { text.removeLast() }
            if text.hasSuffix(".") { text.removeLast() }
        }
        return text
    }
}
