import Foundation
import HajimeApplication
import HajimeDomain
import HajimeEngine
import HajimePersistence

/// 合議で点数を足して選ぶとき(CombinedSelection)の，候補ごとの点数と時間を出す．
/// 点数の付き方を重みを決めたときの点数と比べ，1 回の採点の時間を今の変換の時間と比べるために使う
@MainActor
enum SelectionEvaluation {
    private struct Scored: Encodable {
        var text: String
        /// メインのモデルと，もう一方のモデル(使わなかったときは無し)の点数
        var main: Double?
        var other: Double?
        var table: Double
        var search: Double?
        var learned: Double?
        var total: Double?
    }

    /// 1 文ぶんの結果(JSON Lines で出す)
    private struct Record: Encodable {
        var id: Int
        var reading: String
        /// 合議の前の候補(Zenzai の変換．よい順)
        var before: [String]
        /// 合議のあとの候補(よい順)
        var after: [String]
        /// 合議の前の変換の時間(ミリ秒)
        var conversionMilliseconds: Double
        /// 合議の 1 歩ごとの時間(ミリ秒)．点数を足して選んだときは，後ろの何歩かがそのぶん
        /// (候補を集める・メインのモデルの検証木・もう一方のモデルを使うときはその採点を候補ごと・並べる)
        var stepMilliseconds: [Double]
        /// 比べた候補と点数(比べた順)．点数を足して選ばなかったときは空
        var candidates: [Scored]
        /// 合議の前の候補の，エンジンの値と語の区切り(語ごとの「表記:読みの長さ」)
        var details: [Detail]
    }

    private struct Detail: Encodable {
        var text: String
        var value: Double
        var words: [String]
    }

    /// 合議の歩の数の上限(終わらないときに止めるため)
    private static let stepLimit = 2000
    /// 出す候補の数
    private static let listedCount = 10

    static func run(cases: [EvaluationCase], engine: AzooKeyConverterEngine, terms: (any TermDictionaryLookup)?) {
        let clock = ContinuousClock()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        var conversions: [Double] = []
        var fusions: [Double] = []
        var selections: [Double] = []
        var gathers: [Double] = []
        var trees: [Double] = []
        var others: [Double] = []
        var longest: [Double] = []
        var passedBefore = 0
        var passedAfter = 0
        var listedBefore = 0
        var listedAfter = 0
        for (index, item) in cases.enumerated() {
            // 文ごとに新しいセッションにして，前の文の変換や学習の影響を受けないようにする
            let base = engine.makeSession()
            let settings = StaticSettings(DefaultSettings.settings)
            let session = SupplementedConverter(base, settings: settings, calendar: SystemCalendar(clock: { Date() }),
                                                terms: terms, englishTerms: EnglishTermCheck.appTerms(settings: settings))
            session.setLeftContext(item.leftContext)
            session.warmUp(leftContext: item.leftContext)
            session.settleWarmUp()
            var before: [String] = []
            let conversion = milliseconds(clock.measure { before = whole(session, item.reading) })
            let details = session.candidates(for: item.reading).filter { $0.readingCount == item.reading.count && !$0.words.isEmpty }.prefix(20).map {
                Detail(text: $0.text, value: $0.score, words: $0.words.map { "\($0.text):\($0.readingCount)" })
            }
            var steps: [Double] = []
            while !base.hasFusion(for: item.reading), steps.count < stepLimit {
                steps.append(milliseconds(clock.measure { _ = base.advanceFusion(for: item.reading) }))
            }
            let after = whole(session, item.reading)
            let report = (base as? any CombinedSelectionReporting)?.combinedSelectionReport(for: item.reading) ?? []
            conversions.append(conversion)
            fusions.append(steps.reduce(0, +))
            longest.append(steps.max() ?? 0)
            // もう一方のモデルは，メインのモデルで採点できた候補を 1 歩に 1 つずつ採点する
            let usesOther = report.contains { $0.models.count >= 2 }
            let selectionSteps = report.isEmpty ? [] : Array(steps.suffix((usesOther ? report.count { $0.models.first != .some(nil) } : 0) + 3))
            if selectionSteps.count >= 3 {
                selections.append(selectionSteps.reduce(0, +))
                gathers.append(selectionSteps[0])
                trees.append(selectionSteps[1])
                others.append(contentsOf: selectionSteps.dropFirst(2).dropLast())
            }
            if before.first.map(item.expected.contains) ?? false { passedBefore += 1 }
            if after.first.map(item.expected.contains) ?? false { passedAfter += 1 }
            if before.prefix(DefaultSettings.listRankedLeadCount).contains(where: item.expected.contains) { listedBefore += 1 }
            if after.prefix(DefaultSettings.listRankedLeadCount).contains(where: item.expected.contains) { listedAfter += 1 }
            let record = Record(id: index, reading: item.reading, before: Array(before.prefix(listedCount)), after: Array(after.prefix(listedCount)),
                                conversionMilliseconds: conversion, stepMilliseconds: steps,
                                candidates: report.map { scores in
                                    Scored(text: scores.text, main: scores.models.first ?? nil, other: scores.models.dropFirst().first ?? nil,
                                           table: scores.table, search: scores.search, learned: scores.learned, total: scores.total)
                                }, details: Array(details))
            guard let line = try? encoder.encode(record) else { continue }
            print(String(decoding: line, as: UTF8.self))
        }
        func rate(_ count: Int) -> String { String(format: "%d / %d (%.1f%%)", count, cases.count, Double(count) / Double(max(cases.count, 1)) * 100) }
        print("# 第 1 候補の正解  合議の前: \(rate(passedBefore))  合議のあと: \(rate(passedAfter))")
        print("# 上位 \(DefaultSettings.listRankedLeadCount) 候補に正解  合議の前: \(rate(listedBefore))  合議のあと: \(rate(listedAfter))")
        summary("変換(合議の前)", conversions)
        summary("合議の全体", fusions)
        summary("合議のいちばん長い 1 歩", longest)
        summary("点数を足して選ぶぶん", selections)
        summary("  候補を集める", gathers)
        summary("  メインのモデルの検証木", trees)
        summary("  もう一方のモデルの採点 1 回", others)
    }

    private static func summary(_ title: String, _ values: [Double]) {
        guard !values.isEmpty else {
            print("# \(title): なし")
            return
        }
        let sorted = values.sorted()
        func percentile(_ value: Double) -> Double { sorted[min(sorted.count - 1, Int(Double(sorted.count) * value))] }
        print("# \(title): " + String(format: "%d 回  中央値 %.1f ms  95%% %.1f ms  最大 %.1f ms", sorted.count, percentile(0.5), percentile(0.95), sorted[sorted.count - 1]))
    }

    private static func milliseconds(_ duration: Duration) -> Double {
        (Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1e18) * 1000
    }

    /// 読み全体に対応する候補を，出る順に重なりなく並べたもの
    private static func whole(_ session: any KanaKanjiConverting, _ reading: String) -> [String] {
        var seen = Set<String>()
        return session.candidates(for: reading).filter { $0.readingCount == reading.count }.map(\.text).filter { seen.insert($0).inserted }
    }
}
