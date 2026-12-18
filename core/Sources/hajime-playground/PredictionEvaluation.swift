import Foundation
import HajimeApplication
import HajimeDomain
import HajimeEngine

/// 入力中の予測を，文の中の語を前から打っていったときの打鍵で測る(開発用の文だけで使う)．
///
/// 入力の TSV は 文の番号・語の前の読み(ひらがな)・語の読み・語の表記．語の読みの先頭から 1 文字ずつ打ち足し，
/// 語の前の読みに続けた読みごとの予測を，求め方つき(PredictionTraceEntry)で JSON Lines に書く(条件を変えて数え直すのは tools の外の道具が行う)
@MainActor
enum PredictionEvaluation {
    private struct Entry: Encodable {
        var text: String
        var value: Double
        var source: String
        var learned: Bool
        var prefix: Int
        var wordScore: Double?
    }

    private struct Record: Encodable {
        var unit: Int
        /// 語の読みを何文字打ったか
        var typed: Int
        /// 変換の候補(上位)．予測がこれと同じ字なら出さない
        var conversions: [String]
        var predictions: [Entry]
        /// 予測を求めた時間(ミリ秒)
        var milliseconds: Double
    }

    static func run(file: String, engine: AzooKeyConverterEngine, limit: Int?, step: Int, offset: Int = 0, tuning: PredictionTuning, waitForIndex: Bool) throws {
        let lines = try String(contentsOfFile: file, encoding: .utf8).split(separator: "\n").map { $0.split(separator: "\t", omittingEmptySubsequences: false).map(String.init) }
        if waitForIndex {
            let clock = ContinuousClock()
            let time = clock.measure { engine.waitForReadingIndex() }
            if let summary = engine.readingIndexSummary {
                FileHandle.standardError.write(Data("索引: \(summary.words) 語，\(summary.bytes) バイト，待った時間 \(time)\n".utf8))
            }
        }
        let session = engine.makeSession()
        guard let tracing = session as? any PredictionTracing else { return }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        let clock = ContinuousClock()
        var count = 0
        for (unit, line) in lines.enumerated() where line.count >= 4 {
            if let limit, count >= limit { break }
            guard let sentence = Int(line[0]), sentence % step == offset else { continue }
            count += 1
            let (left, reading) = (line[1], Array(line[2]))
            guard reading.count >= 2 else { continue }
            for typed in 1..<reading.count {
                let whole = left + String(reading[..<typed])
                var entries: [PredictionTraceEntry] = []
                let time = clock.measure { entries = tracing.predictionTrace(for: whole, tuning: tuning) }
                let conversions = session.candidates(for: whole).prefix(DefaultSettings.suggestionCount).map(\.text)
                let record = Record(unit: unit, typed: typed, conversions: conversions, predictions: entries.map {
                    Entry(text: $0.text, value: $0.value, source: $0.source.rawValue, learned: $0.isLearned, prefix: $0.prefixCount, wordScore: $0.wordScore)
                }, milliseconds: Double(time.components.attoseconds) / 1e15 + Double(time.components.seconds) * 1000)
                if let data = try? encoder.encode(record), let text = String(data: data, encoding: .utf8) { print(text) }
            }
        }
    }
}
