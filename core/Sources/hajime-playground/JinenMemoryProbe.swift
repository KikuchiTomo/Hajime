import Foundation
import HajimeApplication
import HajimeDomain
import HajimeEngine
import HajimePersistence

/// 合議の相手のモデル(jinen)が使うメモリーと，手放して読み直す時間を測る(PR 11)．
/// 文を順に合議にかけ，読み込む前・読み込んだあと・手放したあと(空きを OS に返したあと)の常駐メモリーと，手放したあとの最初の合議の時間を出す．
/// 合議で求めた第 1 候補が，手放す前と手放したあとで同じかも数える(同じでなければならない)
@MainActor
enum JinenMemoryProbe {
    static func run(cases: [EvaluationCase], engine: AzooKeyConverterEngine, rounds: Int) {
        func resident() -> Int { Self.residentKilobytes() }
        func fuse(_ reading: String) -> (text: String, seconds: Double) {
            let clock = ContinuousClock()
            let start = clock.now
            let session = engine.makeEvaluationSession()
            session.prepareFusion(for: reading)
            let text = session.candidates(for: reading).first { $0.readingCount == reading.count }?.text ?? ""
            session.endComposition()
            return (text, (clock.now - start) / .seconds(1))
        }
        let readings = cases.map(\.reading)
        print("常駐メモリー(最初)  \(resident() / 1024) MB")
        var before: [String] = []
        var warmTimes: [Double] = []
        for (index, reading) in readings.enumerated() {
            let result = fuse(reading)
            before.append(result.text)
            if index > 0 { warmTimes.append(result.seconds) }
            if index == 0 { print("最初の合議(モデルの読み込みを含む)  \(String(format: "%.3f", result.seconds)) 秒  常駐 \(resident() / 1024) MB") }
        }
        let loaded = resident()
        print("読み込んだあと(\(readings.count) 文)  常駐 \(loaded / 1024) MB  合議 1 回の中央値 \(String(format: "%.3f", median(warmTimes))) 秒")
        // 手放す前の，同じ文の合議の時間(読み直しの時間を引いて比べるため)
        let warmFirst = (0..<3).map { _ in fuse(readings[0]).seconds }
        print("手放さないときの最初の文の合議の中央値 \(String(format: "%.3f", median(warmFirst))) 秒")
        var reloadTimes: [Double] = []
        var differing = 0
        for _ in 0..<rounds {
            let released = engine.releaseIdleOtherModel(after: .zero)
            FreedMemory.returnToSystem()
            let after = resident()
            let first = fuse(readings[0])
            reloadTimes.append(first.seconds)
            if first.text != before[0] { differing += 1 }
            // 続く合議の結果が，手放さなかったときと同じか
            for (index, reading) in readings.enumerated().dropFirst() where fuse(reading).text != before[index] { differing += 1 }
            print("手放した(\(released))あと  常駐 \(after / 1024) MB  最初の合議 \(String(format: "%.3f", first.seconds)) 秒")
        }
        print("手放して読み直した最初の合議の中央値 \(String(format: "%.3f", median(reloadTimes))) 秒  結果が違った文 \(differing)")
    }

    private static func median(_ values: [Double]) -> Double {
        let sorted = values.sorted()
        return sorted.isEmpty ? 0 : sorted[sorted.count / 2]
    }

    /// 常駐メモリー(KB)．Linux は /proc/self/status の VmRSS．ほかの OS では 0
    static func residentKilobytes() -> Int {
        #if os(Linux)
        guard let status = try? String(contentsOfFile: "/proc/self/status", encoding: .utf8) else { return 0 }
        for line in status.split(separator: "\n") where line.hasPrefix("VmRSS:") {
            return Int(line.split(separator: " ").dropFirst().first ?? "") ?? 0
        }
        #endif
        return 0
    }
}
