import Foundation
import HajimeApplication
import HajimeDomain

/// 仲裁役(CandidateArbiter)が候補の文を採点するモデル．自作のエンジンでは，自作の推論エンジンで nihongoKit を動かす．
/// 呼ぶのはエンジンの推論の列(1 本)だけなので，中で状態を持ってよい
public protocol CandidateLanguageModel: AnyObject, Sendable {
    /// 表記ごとの log P(表記, 出力の終わり | 読み, 左の文脈)．採点できなかった表記は nil
    func logProbabilities(of texts: [String], reading: String, leftContext: String) -> [Double?]
}

/// 自作のエンジンの仲裁役の決まりとモデル
struct ConverterArbiter: Sendable {
    let model: any CandidateLanguageModel
    let rule: CandidateArbiter
}

/// 仲裁役の推論 1 回．推論の列で求め，終わったらメインのスレッドが結果を受け取る
final class ArbiterInference: @unchecked Sendable {
    // @unchecked Sendable: 結果は NSLock で守る(書くのは推論の列，読むのはメインのスレッド)．終わりの合図は DispatchSemaphore
    let reading: String
    let listed: [HajimeDomain.Candidate]
    let generation: Int
    private let lock = NSLock()
    private let done = DispatchSemaphore(value: 0)
    private var scores: [Double?]?

    init(reading: String, listed: [HajimeDomain.Candidate], generation: Int) {
        self.reading = reading
        self.listed = listed
        self.generation = generation
    }

    func finish(_ values: [Double?]) {
        lock.withLock { scores = values }
        done.signal()
    }

    /// 終わっていれば点数．まだなら nil
    var result: [Double?]? { lock.withLock { scores } }

    /// 終わるまで待つ(評価の道具だけ)
    func wait() -> [Double?] {
        done.wait()
        done.signal()
        return result ?? []
    }
}

/// 仲裁役で選んだ結果(読みごと)
struct ArbiterChoice {
    /// 第 1 候補にする候補の表記．古典の 1 番のままなら nil
    var chosen: String?
    var outcome: FusionOutcome
    /// 見えている文を変えない(選んだ候補は 2 番目に置く)
    var keepsFirst: Bool
}

extension HajimeConverterSession {
    // MARK: 仲裁役(CandidateFusing)

    var canFuse: Bool { engine.arbiter != nil }

    var selectsWithoutOtherModel: Bool { engine.arbiter != nil }

    /// CPU で推論するので，Space では待たず，打鍵の合間に求め終えた結果だけを使う(評価の道具は待つ)
    var prefersPrecomputedFusion: Bool { !engine.waitsForInference }

    func prepareFusion(for reading: String, keepingFirst: Bool) {
        guard let arbiter = engine.arbiter, !reading.isEmpty, arbiterChoices[reading] == nil else { return }
        if let running = arbiterRun, running.reading == reading, running.generation == generation { return }
        // 前の読みの推論が終わっていなければ，終わるのを待ってから次を始める(推論の列は 1 本)
        if let running = arbiterRun, running.result == nil { return }
        settleArbiterRun()
        let listed = arbiterCandidates(for: reading, count: arbiter.rule.candidateCount)
        guard listed.count >= 2, arbiter.rule.calls(readingLength: reading.count, scores: listed.map(\.score)) else {
            arbiterChoices[reading] = ArbiterChoice(chosen: nil, outcome: listed.isEmpty ? .failed : .agreed, keepsFirst: keepingFirst)
            return
        }
        let run = ArbiterInference(reading: reading, listed: listed, generation: generation)
        arbiterRun = run
        arbiterKeepsFirst = keepingFirst
        let texts = listed.map(\.text)
        let context = (leftContext ?? "") + committedText
        let model = arbiter.model
        engine.inferenceQueue.async {
            run.finish(model.logProbabilities(of: texts, reading: reading, leftContext: context))
        }
        // 評価の道具は，結果を待ってから候補を取る
        if engine.waitsForInference {
            _ = run.wait()
            settleArbiterRun()
        }
    }

    func continueFusion(for reading: String) -> FusionProgress {
        guard engine.arbiter != nil, !reading.isEmpty else { return .finished }
        if arbiterChoices[reading] != nil { return .finished }
        if engine.waitsForInference, let running = arbiterRun, running.reading == reading { _ = running.wait() }
        settleArbiterRun()
        if arbiterChoices[reading] != nil { return .finished }
        prepareFusion(for: reading, keepingFirst: false)
        if engine.waitsForInference, let running = arbiterRun, running.reading == reading {
            _ = running.wait()
            settleArbiterRun()
        }
        return arbiterChoices[reading] != nil ? .finished : .waiting
    }

    func advanceFusion(for reading: String) -> Bool {
        continueFusion(for: reading) == .finished
    }

    func hasFusion(for reading: String) -> Bool {
        engine.arbiter == nil || arbiterChoices[reading] != nil
    }

    func hasDecidedFirst(for reading: String) -> Bool {
        hasFusion(for: reading)
    }

    func fusionOutcome(for reading: String) -> FusionOutcome? {
        arbiterChoices[reading]?.outcome
    }

    /// 終わった推論の結果を，選んだ候補にする．捨てた変換(世代が違う)のための推論なら捨てる
    func settleArbiterRun() {
        guard let run = arbiterRun, let scores = run.result else { return }
        arbiterRun = nil
        guard run.generation == generation, let arbiter = engine.arbiter else { return }
        let index = arbiter.rule.choice(readingLength: run.reading.count, scores: run.listed.map(\.score), logProbabilities: scores)
        let outcome: FusionOutcome = index > 0
            ? .differs(challenger: run.listed[index], current: run.listed[0], adopted: !arbiterKeepsFirst, margin: nil) : .agreed
        arbiterChoices[run.reading] = ArbiterChoice(chosen: index > 0 ? run.listed[index].text : nil, outcome: outcome, keepsFirst: arbiterKeepsFirst)
    }

    /// 仲裁役で比べる，読み全体の候補(一覧と同じ順．同じ表記は 1 つ)．上から count 個
    private func arbiterCandidates(for reading: String, count: Int) -> [HajimeDomain.Candidate] {
        var seen = Set<String>()
        return Array(converted(reading).all.filter { $0.readingCount == reading.count && seen.insert($0.text).inserted }.prefix(count))
    }

    /// 仲裁役の選んだ候補を前に出した一覧(選んでいなければそのまま)
    func applyingArbiter(_ candidates: [HajimeDomain.Candidate], reading: String) -> [HajimeDomain.Candidate] {
        guard let choice = arbiterChoices[reading], let chosen = choice.chosen,
              let index = candidates.firstIndex(where: { $0.text == chosen && $0.readingCount == reading.count }), index > 0 else { return candidates }
        var result = candidates
        let candidate = result.remove(at: index)
        result.insert(candidate, at: choice.keepsFirst ? 1 : 0)
        return result
    }
}
