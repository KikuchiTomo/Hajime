import Foundation
import HajimeApplication
import HajimeDomain
import HajimeEngine
import HajimePersistence

/// 打鍵が止まったあとの読み直し(複数の変換器の結果を文節ごとに比べ，食い違う文節に別の候補を添える)を，評価用の文で測る．
///
/// 見えている文(読み全体の第 1 候補)が正解なのにチップが出る割合(過剰表示率)と，誤変換の文をチップの候補で直せる割合(救済率)を，
/// しきい値ごとに出す．正解の判定は表記の揺れを許す(NotationEquivalence.Rules.evaluation)
@MainActor
enum RereadingEvaluation {
    /// 文 1 つの結果．しきい値によらない部分
    private struct Sentence {
        var item: EvaluationCase
        var main: String
        var isCorrect: Bool
        /// 文節．比べなかった文(文節が 1 つ，読みが長い，字を割り当てられない)は nil
        var clauses: [ClauseDisagreement.Clause]?
        /// 採点まで済ませた割れ(絞る前)
        var marks: [ClauseDisagreement.Mark] = []
    }

    /// チップの出方の種類
    private enum Outcome: String {
        /// 見えている文が正解なのにチップが出た
        case excessive = "過剰"
        /// チップの候補を選ぶだけで正解になる
        case rescued = "救済"
        /// チップの候補を選ぶと誤りが減る
        case partial = "一部"
        /// 誤変換の文にチップが出たが，誤りは減らない
        case useless = "無益"
        /// チップが出ない
        case none = "なし"
    }

    private struct Tally {
        var excessive = 0
        var rescued = 0
        var partial = 0
        var useless = 0
        var tagged = 0
        var tags = 0
    }

    static func run(cases: [EvaluationCase], engine: AzooKeyConverterEngine, terms: (any TermDictionaryLookup)?, fusion: Bool, margins: [Double]) {
        let clock = ContinuousClock()
        var sentences: [Sentence] = []
        var dropped = ClauseDisagreement.Dropped()
        var unscored = 0
        var voteTimes: [Double] = []
        var clauseTimes: [Double] = []
        var compareTimes: [Double] = []
        var scoringTimes: [Double] = []
        for item in cases {
            // 文ごとに新しいセッションにして，前の文の変換や学習の影響を受けないようにする
            let base = engine.makeSession()
            let session = SupplementedConverter(base, settings: StaticSettings(DefaultSettings.settings), calendar: SystemCalendar(clock: { Date() }), terms: terms)
            session.setLeftContext(item.leftContext)
            if fusion { base.prepareFusion(for: item.reading) }
            let main = session.candidates(for: item.reading).first { $0.readingCount == item.reading.count }?.text ?? item.reading
            var sentence = Sentence(item: item, main: main, isCorrect: isCorrect(main, item.expected))
            let judge = RereadingJudge(converter: session, scorer: base)
            var vote: ClauseDisagreement.Vote?
            voteTimes.append(milliseconds(clock.measure { vote = judge.classicVote(for: item.reading) }))
            clauseTimes.append(milliseconds(clock.measure { sentence.clauses = judge.clauses(of: item.reading) }))
            if let clauses = sentence.clauses {
                var marks: [ClauseDisagreement.Mark] = []
                compareTimes.append(milliseconds(clock.measure {
                    let compared = ClauseDisagreement.marks(clauses: clauses, votes: vote.map { [$0] } ?? [], reading: item.reading)
                    marks = compared.marks
                    dropped.misaligned += compared.dropped.misaligned
                    dropped.alphanumeric += compared.dropped.alphanumeric
                    dropped.uncovered += compared.dropped.uncovered
                }))
                if !marks.isEmpty {
                    scoringTimes.append(milliseconds(clock.measure {
                        marks = judge.scored(marks, clauses: clauses, reading: item.reading, limit: DefaultSettings.rereadingScoringLimit)
                    }))
                }
                unscored += marks.reduce(0) { $0 + $1.alternatives.filter { $0.scoreGap == nil }.count }
                sentence.marks = marks
            }
            sentences.append(sentence)
        }

        // 文ごとの行は，既定のしきい値での結果を出す
        let shown = thresholds(scoreMargin: DefaultSettings.rereadingScoreMargin)
        for sentence in sentences {
            let tags = gated(sentence, shown)
            let notes = tags.map { tag in
                tag.clause.text + "→" + tag.alternatives.map { alternative in
                    "\(alternative.text)(\(alternative.readers.map(\.rawValue).joined(separator: "+")) \(alternative.scoreGap.map { String(format: "%.2f", $0) } ?? "-"))"
                }.joined(separator: "/")
            }.joined(separator: " ")
            let context = sentence.item.leftContext.map { "(文脈: \($0))" } ?? ""
            print("\(outcome(sentence, tags).rawValue)\t\(sentence.isCorrect ? "○" : "×")\t\(sentence.item.reading)\(context)\t\(sentence.main)\t\(notes)\t\(sentence.item.expected.joined(separator: "|"))")
        }

        let correct = sentences.filter(\.isCorrect).count
        let wrong = sentences.count - correct
        let compared = sentences.filter { $0.clauses != nil }.count
        print("== 読み直しの評価: 文 \(sentences.count)，見えている文が正解 \(correct)，見えている文が誤変換 \(wrong)，文節ごとに比べた文 \(compared)，比べなかった文 \(sentences.count - compared)")
        print("しきい値\t過剰表示率\t救済率(全部)\t救済率(一部)\tチップの精度\tチップが出た文\tチップの数(平均)")
        for margin in margins {
            var tally = Tally()
            for sentence in sentences {
                let tags = gated(sentence, thresholds(scoreMargin: margin))
                if !tags.isEmpty {
                    tally.tagged += 1
                    tally.tags += tags.count
                }
                switch outcome(sentence, tags) {
                case .excessive: tally.excessive += 1
                case .rescued: tally.rescued += 1
                case .partial: tally.partial += 1
                case .useless: tally.useless += 1
                case .none: break
                }
            }
            let helped = tally.rescued + tally.partial
            print([margin.isFinite ? String(format: "%g", margin) : "inf",
                   ratio(tally.excessive, correct), ratio(tally.rescued, wrong), ratio(helped, wrong), ratio(helped, tally.tagged),
                   "\(tally.tagged)", tally.tagged == 0 ? "-" : String(format: "%.2f", Double(tally.tags) / Double(tally.tagged))].joined(separator: "\t"))
        }
        let raw = sentences.reduce(0) { $0 + $1.marks.count }
        let overRatio = sentences.filter { sentence in
            !sentence.marks.isEmpty && Double(sentence.marks.count) > Double(sentence.clauses?.count ?? 0) * DefaultSettings.rereadingMarkRatioLimit
        }.count
        print("絞る前の割れ: \(raw)  落とした割れ: 境目が違う \(dropped.misaligned)，英数字を含む \(dropped.alphanumeric)，読みを覆わない票 \(dropped.uncovered)，"
              + "採点できなかった候補 \(unscored)，割れが文節の半分を超えた文 \(overRatio)")
        print("時間(1 文): 古典の票 \(summary(voteTimes))  文節の区切り \(summary(clauseTimes))  比較 \(summary(compareTimes))  採点(割れのある文) \(summary(scoringTimes))")
    }

    private static func thresholds(scoreMargin: Double) -> ClauseDisagreement.Thresholds {
        ClauseDisagreement.Thresholds(scoreMargin: scoreMargin, tagLimit: DefaultSettings.rereadingTagLimit,
                                      alternativeLimit: DefaultSettings.rereadingAlternativeLimit, ratioLimit: DefaultSettings.rereadingMarkRatioLimit)
    }

    private static func gated(_ sentence: Sentence, _ thresholds: ClauseDisagreement.Thresholds) -> [ClauseDisagreement.Mark] {
        guard let clauses = sentence.clauses else { return [] }
        return ClauseDisagreement.gated(sentence.marks, clauseCount: clauses.count, thresholds: thresholds)
    }

    private static func isCorrect(_ text: String, _ expected: [String]) -> Bool {
        expected.contains { NotationEquivalence.isSame(text, $0, rules: .evaluation) }
    }

    /// 期待する文のうちいちばん近いものとの，表記の違いだけでない差の数
    private static func errors(_ text: String, _ expected: [String]) -> Int {
        expected.map { NotationEquivalence.differences(text, $0, rules: .evaluation).count }.min() ?? 0
    }

    /// チップの候補の組み合わせ(チップごとに，入れ替えないか，候補のどれか)で見えている文の文節を入れ替えた文．何も入れ替えない組は除く
    private static func substitutions(_ sentence: Sentence, _ tags: [ClauseDisagreement.Mark]) -> [String] {
        guard let clauses = sentence.clauses else { return [] }
        var texts: [[String]] = [clauses.map(\.text)]
        for tag in tags {
            texts += texts.flatMap { current in
                tag.alternatives.map { alternative in
                    var changed = current
                    changed[tag.clauseIndex] = alternative.text
                    return changed
                }
            }
        }
        return texts.dropFirst().map { $0.joined() }
    }

    private static func outcome(_ sentence: Sentence, _ tags: [ClauseDisagreement.Mark]) -> Outcome {
        guard !tags.isEmpty else { return .none }
        if sentence.isCorrect { return .excessive }
        let options = substitutions(sentence, tags)
        if options.contains(where: { isCorrect($0, sentence.item.expected) }) { return .rescued }
        let current = errors(sentence.main, sentence.item.expected)
        return options.contains { errors($0, sentence.item.expected) < current } ? .partial : .useless
    }

    private static func ratio(_ count: Int, _ total: Int) -> String {
        total == 0 ? "-" : String(format: "%.1f%% (%d/%d)", Double(count) / Double(total) * 100, count, total)
    }

    private static func summary(_ times: [Double]) -> String {
        guard !times.isEmpty else { return "-" }
        let sorted = times.sorted()
        return String(format: "中央値 %.1fms 90%% %.1fms 最大 %.1fms", sorted[sorted.count / 2], sorted[min(sorted.count - 1, sorted.count * 9 / 10)], sorted[sorted.count - 1])
    }

    private static func milliseconds(_ duration: Duration) -> Double {
        Double(duration.components.attoseconds) / 1e15 + Double(duration.components.seconds) * 1000
    }
}
