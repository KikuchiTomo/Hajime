import Foundation
import HajimeConverter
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
    /// 一覧の候補のあとに足して比べた，広げた探索の文(登録する前)
    private var added: [ConvertedCandidate] = []

    init(reading: String, listed: [HajimeDomain.Candidate], generation: Int) {
        self.reading = reading
        self.listed = listed
        self.generation = generation
    }

    func finish(_ values: [Double?], added extra: [ConvertedCandidate]) {
        lock.withLock {
            scores = values
            added = extra
        }
        done.signal()
    }

    /// 終わっていれば点数．まだなら nil．点数は一覧の候補(listed)のあとに足した文(extra)を続けた並び
    var result: [Double?]? { lock.withLock { scores } }
    var extra: [ConvertedCandidate] { lock.withLock { added } }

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
    /// 選んだ候補が一覧に無い(広げた探索の文)ときの，その候補
    var added: HajimeDomain.Candidate?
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
            if engine.recordsArbiterReports {
                arbiterReports[reading] = ArbiterReport(called: false, listed: Self.scored(listed.map(\.text), scores: listed.map(\.score), model: []))
            }
            return
        }
        let run = ArbiterInference(reading: reading, listed: listed, generation: generation)
        arbiterRun = run
        arbiterKeepsFirst = keepingFirst
        let listedTexts = listed.map(\.text)
        let context = (leftContext ?? "") + committedText
        let model = arbiter.model
        // 一覧の文の候補が比べる数の合計より少なければ，探索を広げた文を足す(推論の列で求める．打鍵を待たせない)
        let extraCount = max(0, engine.arbiterWideCount - listed.count)
        let inputs = inputs(usesScorer: true)
        let searchCount = engine.arbiterSearchCount
        let listedScores = listed.map(\.score)
        let alwaysCompared = arbiter.rule.candidateCount
        let wideScoreGap = engine.arbiterWideScoreGap
        engine.inferenceQueue.async {
            var extra: [ConvertedCandidate] = []
            if extraCount > 0, var scorer = inputs.scorer {
                let found = inputs.whole.sentences(reading, context: inputs.context, scorer: &scorer, extra: inputs.extra, count: searchCount)
                let written = inputs.writing.writing(found, startsSentence: inputs.startsSentence, contextWriting: true)
                var seen = Set(listedTexts)
                let length = reading.unicodeScalars.count
                extra = Array(written.filter { $0.readingCount == length && seen.insert($0.text).inserted }.prefix(extraCount))
                extra = Self.withinWideScoreGap(extra, after: listedScores, alwaysCompared: alwaysCompared, gap: wideScoreGap)
            }
            run.finish(model.logProbabilities(of: listedTexts + extra.map(\.text), reading: reading, leftContext: context), added: extra)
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
        let extra = run.extra
        // 足した文の点は，一覧の候補のあとに続ける(仲裁役が上から順に下がるようにそろえるので，一覧の候補より上には来ない)
        let index = arbiter.rule.choice(readingLength: run.reading.count, scores: run.listed.map(\.score) + extra.map { Double($0.value) },
                                        logProbabilities: scores)
        if engine.recordsArbiterReports {
            arbiterReports[run.reading] = ArbiterReport(called: true, listed: Self.scored(run.listed.map(\.text) + extra.map(\.text),
                                                                                          scores: run.listed.map(\.score) + extra.map { Double($0.value) },
                                                                                          model: scores),
                                                        choice: index)
        }
        guard index > 0 else {
            arbiterChoices[run.reading] = ArbiterChoice(chosen: nil, outcome: .agreed, keepsFirst: arbiterKeepsFirst)
            return
        }
        let added = index >= run.listed.count ? register(extra[index - run.listed.count], readingLength: run.reading.count) : nil
        let challenger = added ?? run.listed[index]
        arbiterChoices[run.reading] = ArbiterChoice(
            chosen: challenger.text, added: added,
            outcome: .differs(challenger: challenger, current: run.listed[0], adopted: !arbiterKeepsFirst, margin: nil), keepsFirst: arbiterKeepsFirst)
    }

    /// 記録に書く候補．点は仲裁役と同じく上から下がるようにそろえる
    private nonisolated static func scored(_ texts: [String], scores: [Double], model: [Double?]) -> [ArbiterReport.Scored] {
        zip(texts, CandidateArbiter.monotone(scores)).enumerated().map { index, item in
            ArbiterReport.Scored(text: item.0, score: item.1, model: index < model.count ? model[index] : nil)
        }
    }

    /// 深い候補の歯止め．一覧の候補の点のあとに足した文の点を続けて，上から順にそれまでの一番低い点に置き換え(そろえた点)，
    /// alwaysCompared 番目より下で 1 位との差が gap を超えた所から後ろの足した文を捨てる(そろえた点は下がる一方なので，そこから後ろはすべて超える)
    nonisolated static func withinWideScoreGap(_ extra: [ConvertedCandidate], after listedScores: [Double], alwaysCompared: Int, gap: Double) -> [ConvertedCandidate] {
        guard let first = listedScores.first else { return extra }
        var lowest = listedScores.min() ?? first
        for (offset, candidate) in extra.enumerated() {
            lowest = min(lowest, Double(candidate.value))
            if listedScores.count + offset >= alwaysCompared, first - lowest > gap { return Array(extra.prefix(offset)) }
        }
        return extra
    }

    /// 仲裁役で比べる，読み全体の候補(一覧と同じ順．同じ表記は 1 つ)．上から count 個
    private func arbiterCandidates(for reading: String, count: Int) -> [HajimeDomain.Candidate] {
        var seen = Set<String>()
        return Array(converted(reading).all.filter { $0.readingCount == reading.count && seen.insert($0.text).inserted }.prefix(count))
    }

    /// 仲裁役の選んだ候補を前に出した一覧(選んでいなければそのまま)
    func applyingArbiter(_ candidates: [HajimeDomain.Candidate], reading: String) -> [HajimeDomain.Candidate] {
        guard let choice = arbiterChoices[reading], let chosen = choice.chosen else { return candidates }
        var result = candidates
        let candidate: HajimeDomain.Candidate
        if let index = result.firstIndex(where: { $0.text == chosen && $0.readingCount == reading.count }) {
            guard index > 0 else { return candidates }
            candidate = result.remove(at: index)
        } else if let added = choice.added {
            // 一覧に無い文(広げた探索の文)を選んだ
            candidate = added
        } else {
            return candidates
        }
        result.insert(candidate, at: min(choice.keepsFirst ? 1 : 0, result.count))
        return result
    }
}

extension HajimeConverterSession: ArbiterReporting {
    func arbiterReport(for reading: String) -> ArbiterReport? { arbiterReports[reading] }
}
