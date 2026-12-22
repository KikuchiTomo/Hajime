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
        /// 比べた変換器ごとの文
        var votes: [ClauseDisagreement.Vote] = []
    }

    /// --dump の 1 行(JSON)．しきい値や決まりを，変換をやり直さずに調べるための，絞る前の割れと点数
    private struct DumpRow: Encodable {
        struct Alternative: Encodable {
            var text: String
            var readers: [String]
            var scoreGap: Double?
            var fusionMargin: Double?
            var sentenceGap: Double?
            var isNotation: Bool
        }
        struct Mark: Encodable {
            var clause: Int
            var alternatives: [Alternative]
        }
        var reading: String
        var expected: [String]
        var context: String?
        var main: String
        var clauses: [String]?
        var votes: [String: String]
        var marks: [Mark]

        init(_ sentence: Sentence) {
            reading = sentence.item.reading
            expected = sentence.item.expected
            context = sentence.item.leftContext
            main = sentence.main
            clauses = sentence.clauses?.map(\.text)
            votes = Dictionary(sentence.votes.map { ($0.reader.rawValue, $0.words.map(\.text).joined()) }, uniquingKeysWith: { first, _ in first })
            marks = sentence.marks.map { mark in
                Mark(clause: mark.clauseIndex, alternatives: mark.alternatives.map {
                    Alternative(text: $0.text, readers: $0.readers.map(\.rawValue), scoreGap: $0.scoreGap, fusionMargin: $0.fusionMargin, sentenceGap: $0.sentenceGap,
                                isNotation: $0.isNotation)
                })
            }
        }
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

    /// 合議の結果の種類ごとの文の数
    private struct FusionTally {
        var agreed = 0
        var differs = 0
        var adopted = 0
        /// 相手のモデルの文が，比べた第 1 候補と表記の違いだけでなく違う
        var substantial = 0
        var unaligned = 0
        var failed = 0
    }

    /// - Parameters:
    ///   - readers: 比べる変換器(replacedMain は otherModel と一緒に扱う)
    ///   - scoreMargins: 検証木の点数の差のしきい値(古典的な変換の結果)．-∞ は「見せない」
    ///   - fusionMargins: 合議の点数の差のしきい値(相手のモデルの結果)．-∞ は「見せない」
    ///   - dumps: 文ごとに，絞る前の割れと点数を JSON の 1 行(DumpRow)で出す．文ごとの結果と集計は出さない
    ///   - cutsMiddle: 文の途中で手が止まったときを測る(middleCase)
    static func run(cases: [EvaluationCase], engine: AzooKeyConverterEngine, terms: (any TermDictionaryLookup)?, fusion: Bool,
                    readers: Set<RereadingReader>, scoreMargins: [Double], fusionMargins: [Double], dumps: Bool = false, cutsMiddle: Bool = false) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes, .sortedKeys]
        let clock = ContinuousClock()
        var fusionTally = FusionTally()
        var sentences: [Sentence] = []
        var dropped = ClauseDisagreement.Dropped()
        var unscored = 0
        var voteTimes: [Double] = []
        var clauseTimes: [Double] = []
        var compareTimes: [Double] = []
        var scoringTimes: [Double] = []
        for whole in cases {
            guard let item = cutsMiddle ? middleCase(of: whole, engine: engine, terms: terms) : whole else { continue }
            // 文ごとに新しいセッションにして，前の文の変換や学習の影響を受けないようにする
            let base = engine.makeEvaluationSession()
            let settings = StaticSettings(DefaultSettings.settings)
            let session = SupplementedConverter(base, settings: settings, calendar: SystemCalendar(clock: { Date() }),
                                                terms: terms, englishTerms: EnglishTermCheck.appTerms(settings: settings))
            session.setLeftContext(item.leftContext)
            // アプリと同じく，専門用語の辞書の語を渡してから合議を求める
            if fusion { session.prepareWords(for: item.reading); base.prepareFusion(for: item.reading) }
            let main = session.candidates(for: item.reading).first { $0.readingCount == item.reading.count }?.text ?? item.reading
            var sentence = Sentence(item: item, main: main, isCorrect: isCorrect(main, item.expected))
            let judge = RereadingJudge(converter: session, scorer: base, fuser: fusion ? base : nil)
            if fusion {
                switch base.fusionOutcome(for: item.reading) {
                case .agreed?: fusionTally.agreed += 1
                case .differs(let challenger, let current, let adopted, _)?:
                    fusionTally.differs += 1
                    if adopted { fusionTally.adopted += 1 }
                    if !NotationEquivalence.isSame(challenger.text, current.text) { fusionTally.substantial += 1 }
                case .unaligned?: fusionTally.unaligned += 1
                case .failed?, nil: fusionTally.failed += 1
                }
            }
            var votes: [ClauseDisagreement.Vote] = []
            if readers.contains(.otherModel), let vote = judge.fusionVote(for: item.reading) { votes.append(vote) }
            voteTimes.append(milliseconds(clock.measure {
                if readers.contains(.classic), let vote = judge.classicVote(for: item.reading) { votes.append(vote) }
            }))
            clauseTimes.append(milliseconds(clock.measure { sentence.clauses = judge.clauses(of: item.reading) }))
            if let clauses = sentence.clauses {
                var marks: [ClauseDisagreement.Mark] = []
                compareTimes.append(milliseconds(clock.measure {
                    let compared = ClauseDisagreement.marks(clauses: clauses, votes: votes, reading: item.reading)
                    marks = compared.marks
                    dropped.misaligned += compared.dropped.misaligned
                    dropped.alphanumeric += compared.dropped.alphanumeric
                    dropped.uncovered += compared.dropped.uncovered
                }))
                marks = judge.withSentenceGaps(marks, clauses: clauses)
                if !marks.isEmpty {
                    scoringTimes.append(milliseconds(clock.measure {
                        marks = judge.scored(marks, clauses: clauses, reading: item.reading, limit: DefaultSettings.rereadingScoringLimit)
                    }))
                }
                unscored += marks.reduce(0) { $0 + $1.alternatives.filter(\.needsScore).count }
                sentence.marks = marks
            }
            sentence.votes = votes
            if dumps {
                if let line = try? encoder.encode(DumpRow(sentence)) { print(String(decoding: line, as: UTF8.self)) }
                fflush(nil)
                continue
            }
            sentences.append(sentence)
        }
        if dumps { return }

        // 文ごとの行は，既定のしきい値での結果を出す
        let shown = thresholds(scoreMargin: DefaultSettings.rereadingScoreMargin, fusionMargin: DefaultSettings.rereadingFusionMargin)
        for sentence in sentences {
            let tags = gated(sentence, shown)
            let notes = tags.map { tag in
                tag.clause.text + "→" + tag.alternatives.map { alternative in
                    let gap = alternative.scoreGap.map { String(format: " g%.2f", $0) } ?? ""
                    let margin = alternative.fusionMargin.map { String(format: " m%.2f", $0) } ?? ""
                    return "\(alternative.text)(\(alternative.readers.map(\.rawValue).joined(separator: "+"))\(gap)\(margin))"
                }.joined(separator: "/")
            }.joined(separator: " ")
            let context = sentence.item.leftContext.map { "(文脈: \($0))" } ?? ""
            print("\(outcome(sentence, tags).rawValue)\t\(sentence.isCorrect ? "○" : "×")\t\(sentence.item.reading)\(context)\t\(sentence.main)\t\(notes)\t\(sentence.item.expected.joined(separator: "|"))")
        }

        let correct = sentences.filter(\.isCorrect).count
        let wrong = sentences.count - correct
        let compared = sentences.filter { $0.clauses != nil }.count
        print("== 読み直しの評価: 文 \(sentences.count)，見えている文が正解 \(correct)，見えている文が誤変換 \(wrong)，文節ごとに比べた文 \(compared)，比べなかった文 \(sentences.count - compared)")
        if fusion {
            print("合議の結果: 一致 \(fusionTally.agreed)，違った \(fusionTally.differs)(うち第 1 候補にした \(fusionTally.adopted)，表記の違いだけでない \(fusionTally.substantial))，"
                  + "読みにそろえられない \(fusionTally.unaligned)，変換できない \(fusionTally.failed)")
        }
        /// しきい値の組ごとの行を出す．only で変換器を絞る(nil なら絞らない)
        func table(_ title: String, only: Set<RereadingReader>?, scoreMargins: [Double], fusionMargins: [Double]) {
            print("-- \(title)")
            print("F\tS\t過剰表示率\t救済率(全部)\t救済率(一部)\tチップの精度\tチップが出た文\tチップの数(平均)")
            let restricted = only.map { only in sentences.map { restricting($0, to: only) } } ?? sentences
            for fusionMargin in fusionMargins {
                for scoreMargin in scoreMargins {
                    var tally = Tally()
                    for sentence in restricted {
                        let tags = gated(sentence, thresholds(scoreMargin: scoreMargin, fusionMargin: fusionMargin))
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
                    print([label(fusionMargin), label(scoreMargin),
                           ratio(tally.excessive, correct), ratio(tally.rescued, wrong), ratio(helped, wrong), ratio(helped, tally.tagged),
                           "\(tally.tagged)", tally.tagged == 0 ? "-" : String(format: "%.2f", Double(tally.tags) / Double(tally.tagged))].joined(separator: "\t"))
                }
            }
        }
        let usesOther = fusion && readers.contains(.otherModel)
        if usesOther, readers.contains(.classic) {
            table("すべての変換器(F: 合議の点数の差のしきい値，S: 検証木の点数の差のしきい値)", only: nil, scoreMargins: scoreMargins, fusionMargins: fusionMargins)
        }
        if readers.contains(.classic) {
            table("古典的な変換の結果だけ", only: usesOther ? [.classic] : nil, scoreMargins: scoreMargins, fusionMargins: [-.infinity])
        }
        if usesOther {
            table("合議の結果だけ(相手のモデルと，入れ替える前の第 1 候補)", only: readers.contains(.classic) ? [.otherModel, .replacedMain] : nil,
                  scoreMargins: [-.infinity], fusionMargins: fusionMargins)
        }
        let raw = sentences.reduce(0) { $0 + $1.marks.count }
        let overRatio = sentences.filter { sentence in
            !sentence.marks.isEmpty && Double(sentence.marks.count) > Double(sentence.clauses?.count ?? 0) * DefaultSettings.rereadingMarkRatioLimit
        }.count
        print("絞る前の割れ: \(raw)  落とした割れ: 境目が違う \(dropped.misaligned)，英数字を含む \(dropped.alphanumeric)，読みを覆わない票 \(dropped.uncovered)，"
              + "採点できなかった候補 \(unscored)，割れが文節の半分を超えた文 \(overRatio)")
        print("時間(1 文): 古典の票 \(summary(voteTimes))  文節の区切り \(summary(clauseTimes))  比較 \(summary(compareTimes))  採点(割れのある文) \(summary(scoringTimes))")
    }

    /// 文を真ん中の文節の前で切り，そこまで打って止まった場面にする．そこまでの正しい表記は文全体の正解から取るので，
    /// Zenzai の変換が正解と同じで，文節が 4 つ以上の文だけを使う(ほかは nil)
    private static func middleCase(of item: EvaluationCase, engine: AzooKeyConverterEngine, terms: (any TermDictionaryLookup)?) -> EvaluationCase? {
        let base = engine.makeSession()
        let session = SupplementedConverter(base, settings: StaticSettings(DefaultSettings.settings), calendar: SystemCalendar(clock: { Date() }), terms: terms)
        session.setLeftContext(item.leftContext)
        guard let main = session.candidates(for: item.reading).first(where: { $0.readingCount == item.reading.count })?.text, item.expected.contains(main),
              let clauses = RereadingJudge(converter: session, scorer: nil).clauses(of: item.reading), clauses.count >= 4 else { return nil }
        let cut = clauses.count / 2
        return EvaluationCase(reading: String(item.reading.prefix(clauses[cut].start)), expected: [clauses.prefix(cut).map(\.text).joined()], leftContext: item.leftContext)
    }

    private static func label(_ margin: Double) -> String {
        margin.isFinite ? String(format: "%g", margin) : margin < 0 ? "off" : "inf"
    }

    /// only の変換器の結果だけにした文．ほかの変換器だけが出した候補と，候補が無くなった食い違いを除く
    private static func restricting(_ sentence: Sentence, to only: Set<RereadingReader>) -> Sentence {
        var result = sentence
        result.marks = sentence.marks.compactMap { mark in
            var mark = mark
            mark.alternatives = mark.alternatives.compactMap { alternative in
                var alternative = alternative
                alternative.readers = alternative.readers.filter(only.contains)
                if !only.contains(.otherModel) { alternative.fusionMargin = nil }
                return alternative.readers.isEmpty ? nil : alternative
            }
            return mark.alternatives.isEmpty ? nil : mark
        }
        return result
    }

    private static func thresholds(scoreMargin: Double, fusionMargin: Double) -> ClauseDisagreement.Thresholds {
        ClauseDisagreement.Thresholds(scoreMargin: scoreMargin, fusionMargin: fusionMargin, tagLimit: DefaultSettings.rereadingTagLimit,
                                      alternativeLimit: DefaultSettings.rereadingAlternativeLimit, ratioLimit: DefaultSettings.rereadingMarkRatioLimit,
                                      sentenceMargin: DefaultSettings.rereadingSentenceMargin, showsReplacedMain: false)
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
