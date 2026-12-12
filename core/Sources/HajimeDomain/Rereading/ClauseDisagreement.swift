/// 同じ読みを変換する変換器の種類
public enum RereadingReader: String, Sendable, CaseIterable {
    /// 古典的な変換と文字 n-gram の並べ直し
    case classic
    /// 合議の相手のモデル
    case otherModel
    /// 合議が第 1 候補を入れ替える前の，Zenzai の第 1 候補
    case replacedMain
}

/// 見えている文と，ほかの変換器が出した文を文節ごとに比べ，食い違う文節(割れ)を求める．
///
/// 境目は見えている文の文節にそろえる．表記の違いだけの差(NotationEquivalence)は割れに数えない
public enum ClauseDisagreement {
    /// 見えている文の文節．start と count は読みの中の位置と長さ
    public struct Clause: Sendable, Equatable {
        public var start: Int
        public var count: Int
        public var text: String

        public init(start: Int, count: Int, text: String) {
            self.start = start
            self.count = count
            self.text = text
        }
    }

    /// 変換器 1 つの結果．words は読み全体を覆う語の並び
    public struct Vote: Sendable, Equatable {
        public var reader: RereadingReader
        public var words: [Candidate.Word]
        /// 合議の点数の差(相手のモデルの文 − 比べた第 1 候補．FusionOutcome の margin)．合議の結果だけが持つ
        public var fusionMargin: Double?

        public init(reader: RereadingReader, words: [Candidate.Word], fusionMargin: Double? = nil) {
            self.reader = reader
            self.words = words
            self.fusionMargin = fusionMargin
        }
    }

    /// 割れた文節の別の表記
    public struct Alternative: Sendable, Equatable {
        /// 文節全体の別の表記
        public var text: String
        /// この表記を出した変換器
        public var readers: [RereadingReader]
        /// 検証木の点数の差(見えている表記 − この表記)．小さいほど別の表記が有力．採点していなければ nil
        public var scoreGap: Double?
        /// 合議の点数の差(相手のモデルの文 − 比べた第 1 候補)．大きいほど相手のモデルの文が有力．合議の結果が出した表記だけが持つ
        public var fusionMargin: Double?
        /// 言語モデルの表の点の差(見えている文 − この表記に替えた文)．小さいほど別の表記が文として自然．求めていなければ nil
        public var sentenceGap: Double?
        /// 見えている表記のかなを漢字にしただけの違いか．同音の語の取り違えではないので，2 つの変換器がそろって出したときだけ入る
        public var isNotation: Bool

        /// 見せるかを検証木の点数の差で決める候補で，まだ採点していないか
        public var needsScore: Bool { scoreGap == nil && !isNotation && readers.contains(.classic) }

        public init(text: String, readers: [RereadingReader], scoreGap: Double? = nil, fusionMargin: Double? = nil, isNotation: Bool = false) {
            self.isNotation = isNotation
            self.text = text
            self.readers = readers
            self.scoreGap = scoreGap
            self.fusionMargin = fusionMargin
        }
    }

    /// 割れた文節
    public struct Mark: Sendable, Equatable {
        public var clauseIndex: Int
        public var clause: Clause
        public var alternatives: [Alternative]
        /// clause.text のうち，1 つ目の別の表記と違う部分(文字の範囲)
        public var differingRange: Range<Int>

        public init(clauseIndex: Int, clause: Clause, alternatives: [Alternative], differingRange: Range<Int>) {
            self.clauseIndex = clauseIndex
            self.clause = clause
            self.alternatives = alternatives
            self.differingRange = differingRange
        }
    }

    /// 比べられずに落とした数
    public struct Dropped: Sendable, Equatable {
        /// 変換器の語が文節の境目をまたいでいて比べられず，隣の文節とつなぐと表記が違っていた所
        public var misaligned: Int
        /// 英数字を含むので比べなかった文節のうち，表記が違っていたもの
        public var alphanumeric: Int
        /// 語の並びが読み全体を覆わないので使わなかった票
        public var uncovered: Int

        public init(misaligned: Int = 0, alphanumeric: Int = 0, uncovered: Int = 0) {
            self.misaligned = misaligned
            self.alphanumeric = alphanumeric
            self.uncovered = uncovered
        }
    }

    /// 割れを見せるかを決める値
    public struct Thresholds: Sendable, Equatable {
        /// 古典的な変換だけが出した候補は，検証木の点数の差がこれ以下のときだけ見せる
        public var scoreMargin: Double
        /// 相手のモデルだけが出した候補は，合議の点数の差がこの値の符号を変えたもの以上のときだけ見せる
        public var fusionMargin: Double
        /// 見せる割れの数の上限
        public var tagLimit: Int
        /// 割れ 1 つに添える候補の数の上限
        public var alternativeLimit: Int
        /// 割れた文節が文節の数のこの割合を超えたら，1 つも見せない
        public var ratioLimit: Double
        /// 同音の語の候補は，言語モデルの表の点の差(sentenceGap)がこれ以下のときだけ見せる．∞ なら見ない
        public var sentenceMargin: Double
        /// 合議が第 1 候補を入れ替えたとき，入れ替える前の表記を見せるか
        public var showsReplacedMain: Bool

        public init(scoreMargin: Double, fusionMargin: Double, tagLimit: Int, alternativeLimit: Int, ratioLimit: Double,
                    sentenceMargin: Double = .infinity, showsReplacedMain: Bool = true) {
            self.sentenceMargin = sentenceMargin
            self.showsReplacedMain = showsReplacedMain
            self.scoreMargin = scoreMargin
            self.fusionMargin = fusionMargin
            self.tagLimit = tagLimit
            self.alternativeLimit = alternativeLimit
            self.ratioLimit = ratioLimit
        }

        /// 製品で使う値(DefaultSettings)
        public static let standard = Thresholds(scoreMargin: DefaultSettings.rereadingScoreMargin, fusionMargin: DefaultSettings.rereadingFusionMargin,
                                                tagLimit: DefaultSettings.rereadingTagLimit, alternativeLimit: DefaultSettings.rereadingAlternativeLimit,
                                                ratioLimit: DefaultSettings.rereadingMarkRatioLimit, sentenceMargin: DefaultSettings.rereadingSentenceMargin,
                                                showsReplacedMain: false)

        /// 言語モデルの表の点の差の条件を満たすか
        public func accepts(sentenceGap: Double?) -> Bool { sentenceMargin == .infinity || (sentenceGap ?? .infinity) <= sentenceMargin }
    }

    /// 票を文節ごとに比べる(絞る前)．excluded は比べない文節の番号
    public static func marks(clauses: [Clause], votes: [Vote], reading: String, excluded: Set<Int> = []) -> (marks: [Mark], dropped: Dropped) {
        var dropped = Dropped()
        let readingCount = reading.count
        var alternatives: [Int: [Alternative]] = [:]
        for vote in votes {
            guard vote.words.reduce(0, { $0 + $1.readingCount }) == readingCount else {
                dropped.uncovered += 1
                continue
            }
            let sentence = Candidate(text: vote.words.map(\.text).joined(), readingCount: readingCount, origin: .sentencePart, words: vote.words)
            var unaligned: [Int] = []
            for (index, clause) in clauses.enumerated() where !excluded.contains(index) {
                guard let text = CandidateSpan.text(of: sentence, in: clause.start..<(clause.start + clause.count), reading: reading) else {
                    unaligned.append(index)
                    continue
                }
                let isNotation = NotationEquivalence.isSame(clause.text, text)
                if isNotation, !NotationEquivalence.replacesKanaWithKanji(clause.text, text) { continue }
                if clause.text.contains(where: Composition.isAlphanumeric) || text.contains(where: Composition.isAlphanumeric) {
                    dropped.alphanumeric += 1
                } else if let known = alternatives[index]?.firstIndex(where: { $0.text == text }) {
                    alternatives[index]?[known].readers.append(vote.reader)
                    if let margin = vote.fusionMargin { alternatives[index]?[known].fusionMargin = margin }
                } else {
                    alternatives[index, default: []].append(Alternative(text: text, readers: [vote.reader], fusionMargin: vote.fusionMargin, isNotation: isNotation))
                }
            }
            dropped.misaligned += differingRuns(unaligned, clauses: clauses, sentence: sentence, reading: reading)
        }
        let marks = alternatives.keys.sorted().compactMap { index -> Mark? in
            // かなと漢字だけの違いは，1 つの変換器が出しただけでは書き方の揺れと区別が付かない
            let found = (alternatives[index] ?? []).filter { !$0.isNotation || $0.readers.count >= 2 }
            guard let first = found.first else { return nil }
            let range = NotationEquivalence.differingRanges(clauses[index].text, first.text).first
            return Mark(clauseIndex: index, clause: clauses[index], alternatives: found, differingRange: range)
        }
        return (marks, dropped)
    }

    /// 点数と上限で絞る．返す順は文の頭から．見せる条件は，別の表記を出した変換器の種類で決める．
    /// - 合議が第 1 候補を入れ替える前の表記: showsReplacedMain なら必ず見せる．そうでなければ見せない
    /// - 相手のモデルと古典的な変換が同じ表記: 下の 2 つの条件のどちらかを 2 倍にゆるめて満たす
    /// - 相手のモデルだけ: 合議の点数の差 ≥ −fusionMargin
    /// - 古典的な変換だけ: 検証木の点数の差 ≤ scoreMargin
    /// - 2 つの変換器がそろって，見えているかなを漢字にした表記: 必ず見せる
    /// 同音の語の候補は，このほかに言語モデルの表の点の差 ≤ sentenceMargin も満たすものだけ
    /// 点数が無い条件は満たさないものとする．上限を超えたら上の行の順に選び，同じ行なら点数の差が小さいほうを選ぶ
    public static func gated(_ marks: [Mark], clauseCount: Int, thresholds: Thresholds) -> [Mark] {
        // かなと漢字だけの違いは，変換器が崩れている印ではないので数えない
        let broken = marks.filter { !$0.alternatives.allSatisfy(\.isNotation) }.count
        guard Double(broken) <= Double(clauseCount) * thresholds.ratioLimit else { return [] }
        let passed = marks.compactMap { mark -> (mark: Mark, rank: Int, gap: Double)? in
            // 並びは保ったまま，合議の結果が出した表記を先にする
            let ranked = mark.alternatives.compactMap { alternative in rank(alternative, thresholds).map { (alternative, $0.rank, $0.gap) } }
            let ordered = ranked.filter { $0.1 < classicRank } + ranked.filter { $0.1 >= classicRank }.sorted { $0.1 < $1.1 }
            guard let first = ordered.first, let best = ranked.min(by: { ($0.1, $0.2) < ($1.1, $1.2) }) else { return nil }
            var result = mark
            result.alternatives = Array(ordered.map(\.0).prefix(thresholds.alternativeLimit))
            result.differingRange = NotationEquivalence.differingRanges(mark.clause.text, first.0.text).first
            return (result, best.1, best.2)
        }
        return passed.enumerated().sorted { ($0.element.rank, $0.element.gap, $0.offset) < ($1.element.rank, $1.element.gap, $1.offset) }
            .prefix(thresholds.tagLimit).map(\.element.mark).sorted { $0.clauseIndex < $1.clauseIndex }
    }

    /// 古典的な変換だけが出した候補の順位(rank の戻り値)．合議の結果が出した候補はこれより小さい
    private static let classicRank = 3
    /// かなを漢字にしただけの候補の順位．同音の語の取り違えを先に見せる
    private static let notationRank = 4

    /// 候補を見せるなら，選ぶ順位(小さいほど先)と点数の差(小さいほど別の表記が有力)．見せないなら nil
    private static func rank(_ alternative: Alternative, _ thresholds: Thresholds) -> (rank: Int, gap: Double)? {
        if alternative.isNotation { return (notationRank, 0) }
        guard thresholds.accepts(sentenceGap: alternative.sentenceGap) else { return nil }
        if alternative.readers.contains(.replacedMain) { return thresholds.showsReplacedMain ? (0, 0) : nil }
        let fusionGap = alternative.fusionMargin.map { -$0 }
        let scoreGap = alternative.scoreGap
        switch (alternative.readers.contains(.otherModel), alternative.readers.contains(.classic)) {
        case (true, true):
            let passes = (fusionGap ?? .infinity) <= 2 * thresholds.fusionMargin || (scoreGap ?? .infinity) <= 2 * thresholds.scoreMargin
            return passes ? (1, min(fusionGap ?? .infinity, scoreGap ?? .infinity)) : nil
        case (true, false):
            return fusionGap.flatMap { $0 <= thresholds.fusionMargin ? (2, $0) : nil }
        case (false, true):
            return scoreGap.flatMap { $0 <= thresholds.scoreMargin ? (classicRank, $0) : nil }
        case (false, false):
            return nil
        }
    }

    /// 切り出せなかった文節の続きごとに，隣の文節とつないで切り出し，見えている文と表記が違う続きの数を返す(落とした割れの数)
    private static func differingRuns(_ indices: [Int], clauses: [Clause], sentence: Candidate, reading: String) -> Int {
        var count = 0
        var position = 0
        while position < indices.count {
            var end = position
            while end + 1 < indices.count, indices[end + 1] == indices[end] + 1 { end += 1 }
            var lower = indices[position]
            var upper = indices[end]
            // 切り出せるまで前後の文節を 1 つずつ足す．文全体まで広げれば必ず切り出せる
            while true {
                let range = clauses[lower].start..<(clauses[upper].start + clauses[upper].count)
                if let text = CandidateSpan.text(of: sentence, in: range, reading: reading) {
                    if !NotationEquivalence.isSame(clauses[lower...upper].map(\.text).joined(), text) { count += 1 }
                    break
                }
                guard lower > 0 || upper < clauses.count - 1 else { break }
                lower = max(0, lower - 1)
                upper = min(clauses.count - 1, upper + 1)
            }
            position = end + 1
        }
        return count
    }
}

// 文節と候補の字は入力内容そのものなので，ログには長さと数だけを出す
extension ClauseDisagreement.Clause: CustomStringConvertible, CustomDebugStringConvertible {
    public var description: String { "Clause(start: \(start), count: \(count), length: \(text.count))" }
    public var debugDescription: String { description }
}

extension ClauseDisagreement.Vote: CustomStringConvertible, CustomDebugStringConvertible {
    public var description: String { "Vote(reader: \(reader.rawValue), words: \(words.count))" }
    public var debugDescription: String { description }
}

extension ClauseDisagreement.Alternative: CustomStringConvertible, CustomDebugStringConvertible {
    public var description: String { "Alternative(length: \(text.count), readers: \(readers.map(\.rawValue)))" }
    public var debugDescription: String { description }
}

extension ClauseDisagreement.Mark: CustomStringConvertible, CustomDebugStringConvertible {
    public var description: String { "Mark(clauseIndex: \(clauseIndex), alternatives: \(alternatives.count))" }
    public var debugDescription: String { description }
}
