/// 同じ読みを変換する変換器(読み手)の種類
public enum RereadingReader: String, Sendable, CaseIterable {
    /// 古典的な変換と文字 n-gram の並べ直し
    case classic
}

/// 見えている文(主の文)と，ほかの読み手が出した文を文節ごとに比べ，食い違う文節(割れ)を求める．
///
/// 境目は主の文の文節にそろえる．表記の違いだけの差(NotationEquivalence)は割れに数えない
public enum ClauseDisagreement {
    /// 主の文の文節．start と count は読みの中の位置と長さ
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

    /// 読み手 1 つの結果．words は読み全体を覆う語の並び
    public struct Vote: Sendable, Equatable {
        public var reader: RereadingReader
        public var words: [Candidate.Word]

        public init(reader: RereadingReader, words: [Candidate.Word]) {
            self.reader = reader
            self.words = words
        }
    }

    /// 割れた文節の別の表記
    public struct Alternative: Sendable, Equatable {
        /// 文節全体の別の表記
        public var text: String
        /// この表記を出した読み手
        public var readers: [RereadingReader]
        /// 検証木の点数の差(見えている表記 − この表記)．小さいほど別の表記が有力．採点していなければ nil
        public var scoreGap: Double?

        public init(text: String, readers: [RereadingReader], scoreGap: Double? = nil) {
            self.text = text
            self.readers = readers
            self.scoreGap = scoreGap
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
        /// 読み手の語が文節の境目をまたいでいて比べられず，隣の文節とつなぐと表記が違っていた所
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
        /// 検証木の点数の差がこれ以下の候補だけを見せる
        public var scoreMargin: Double
        /// 見せる割れの数の上限
        public var tagLimit: Int
        /// 割れ 1 つに添える候補の数の上限
        public var alternativeLimit: Int
        /// 割れた文節が文節の数のこの割合を超えたら，1 つも見せない
        public var ratioLimit: Double

        public init(scoreMargin: Double, tagLimit: Int, alternativeLimit: Int, ratioLimit: Double) {
            self.scoreMargin = scoreMargin
            self.tagLimit = tagLimit
            self.alternativeLimit = alternativeLimit
            self.ratioLimit = ratioLimit
        }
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
                guard !NotationEquivalence.isSame(clause.text, text) else { continue }
                if clause.text.contains(where: Composition.isAlphanumeric) || text.contains(where: Composition.isAlphanumeric) {
                    dropped.alphanumeric += 1
                } else if let known = alternatives[index]?.firstIndex(where: { $0.text == text }) {
                    alternatives[index]?[known].readers.append(vote.reader)
                } else {
                    alternatives[index, default: []].append(Alternative(text: text, readers: [vote.reader]))
                }
            }
            dropped.misaligned += differingRuns(unaligned, clauses: clauses, sentence: sentence, reading: reading)
        }
        let marks = alternatives.keys.sorted().compactMap { index -> Mark? in
            guard let found = alternatives[index], let first = found.first else { return nil }
            let range = NotationEquivalence.differingRanges(clauses[index].text, first.text).first
            return Mark(clauseIndex: index, clause: clauses[index], alternatives: found, differingRange: range)
        }
        return (marks, dropped)
    }

    /// 点数と上限で絞る．返す順は文の頭から
    public static func gated(_ marks: [Mark], clauseCount: Int, thresholds: Thresholds) -> [Mark] {
        guard Double(marks.count) <= Double(clauseCount) * thresholds.ratioLimit else { return [] }
        let passed = marks.compactMap { mark -> (mark: Mark, gap: Double)? in
            var result = mark
            result.alternatives = Array(mark.alternatives.filter { ($0.scoreGap ?? .infinity) <= thresholds.scoreMargin }
                .prefix(thresholds.alternativeLimit))
            guard let first = result.alternatives.first, let gap = result.alternatives.compactMap(\.scoreGap).min() else { return nil }
            result.differingRange = NotationEquivalence.differingRanges(mark.clause.text, first.text).first
            return (result, gap)
        }
        return passed.enumerated().sorted { ($0.element.gap, $0.offset) < ($1.element.gap, $1.offset) }
            .prefix(thresholds.tagLimit).map(\.element.mark).sorted { $0.clauseIndex < $1.clauseIndex }
    }

    /// 切り出せなかった文節の続きごとに，隣の文節とつないで切り出し，主の文と表記が違う続きの数を返す(落とした割れの数)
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
