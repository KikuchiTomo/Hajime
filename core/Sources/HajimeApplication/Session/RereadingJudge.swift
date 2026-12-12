import HajimeDomain

/// 打鍵が止まったあとの読み直しで，見えている文の文節・ほかの変換器の票・割れた文節の点数を求める．
///
/// 評価の道具(hajime-playground --evaluate-rereading)と入力の手順が同じ求め方を使うための型．状態は持たない
@MainActor
public struct RereadingJudge {
    private let converter: any KanaKanjiConverting
    private let scorer: (any CandidateScoring)?
    private let fuser: (any CandidateFusing)?

    public init(converter: any KanaKanjiConverting, scorer: (any CandidateScoring)?, fuser: (any CandidateFusing)? = nil) {
        self.converter = converter
        self.scorer = scorer
        self.fuser = fuser
    }

    /// 見えている文(読み全体の第 1 候補)の文節．文節が 1 つ，字をつないでも見えている文にならない，読みが上限を超えるときは nil
    public func clauses(of reading: String) -> [ClauseDisagreement.Clause]? {
        guard reading.count <= DefaultSettings.rereadingMaximumReadingLength,
              let sentence = converter.candidates(for: reading).first(where: { $0.readingCount == reading.count }),
              let clauses = LatticeBuilder(converter: converter).clauses(of: reading),
              clauses.map(\.text).joined() == sentence.text else { return nil }
        return clauses
    }

    /// 見えている文が分かっているときの，Space の直後の文節．文節が 1 つにしかならなければ nil．
    /// 書き出した文から区切りだけを求め直す評価(hajime-playground --replay-segments)が，製品と同じ区切り方を使うための入り口
    public func clauses(of reading: String, sentence: Candidate) -> [ClauseDisagreement.Clause]? {
        LatticeBuilder(converter: converter).clauses(of: reading, sentence: sentence)
    }

    /// 古典的な変換と文字 n-gram の票(Zenzai を使わない変換の語の並び)．語が無ければ nil
    public func classicVote(for reading: String) -> ClauseDisagreement.Vote? {
        let words = converter.segmentationWords(for: reading)
        return words.isEmpty ? nil : ClauseDisagreement.Vote(reader: .classic, words: words)
    }

    /// 合議がすでに求めた結果から作る，比べる相手の結果．推論はしない．
    /// 相手のモデルの文が違い，第 1 候補にしなかったときは，相手のモデルの結果．第 1 候補にしたときは，見えている文が相手のモデルの文になっているので，
    /// 入れ替える前の第 1 候補の結果．一致した，読みにそろえられなかった，変換できなかった，まだ求めていないときは nil
    public func fusionVote(for reading: String) -> ClauseDisagreement.Vote? {
        guard case .differs(let challenger, let current, let adopted, let margin)? = fuser?.fusionOutcome(for: reading) else { return nil }
        return adopted
            ? ClauseDisagreement.Vote(reader: .replacedMain, words: current.words, fusionMargin: margin)
            : ClauseDisagreement.Vote(reader: .otherModel, words: challenger.words, fusionMargin: margin)
    }

    /// 別の表記に替えた文と見えている文の，言語モデルの表の点の差を入れる．表が無ければ nil のまま
    public func withSentenceGaps(_ marks: [ClauseDisagreement.Mark], clauses: [ClauseDisagreement.Clause]) -> [ClauseDisagreement.Mark] {
        let texts = clauses.map(\.text)
        return marks.map { mark in
            let sentences = [texts] + mark.alternatives.map { alternative in
                var changed = texts
                changed[mark.clauseIndex] = alternative.text
                return changed
            }
            guard let scores = converter.sentenceScores(of: sentences.map { $0.joined() }), let shown = scores.first else { return mark }
            var result = mark
            for (index, score) in scores.dropFirst().enumerated() where result.alternatives.indices.contains(index) {
                result.alternatives[index].sentenceGap = shown - score
            }
            return result
        }
    }

    /// 割れた文節を検証木で採点し，点数の差(見えている表記 − 別の表記)を入れる．文の頭から limit 文節まで．
    /// 文節の読みを，前後の文節の字を文脈にして採点する(分岐図が文節の候補を並べ替えるときと同じ問い)．
    /// 採点するのは，古典的な変換が出した表記を持つ文節だけ(合議の結果だけの文節は，合議の点数の差で決める)．
    /// 採点するものが無いか，点数が返らなければ差は nil のまま
    public func scored(_ marks: [ClauseDisagreement.Mark], clauses: [ClauseDisagreement.Clause], reading: String, limit: Int)
        -> [ClauseDisagreement.Mark] {
        guard let scorer else { return marks }
        var result = marks
        var remaining = limit
        for position in result.indices where remaining > 0 {
            let mark = result[position]
            guard clauses.indices.contains(mark.clauseIndex), mark.alternatives.contains(where: { $0.needsScore }) else { continue }
            remaining -= 1
            let slice = String(reading.dropFirst(mark.clause.start).prefix(mark.clause.count))
            let before = clauses.prefix(mark.clauseIndex).map(\.text).joined()
            let after = clauses.dropFirst(mark.clauseIndex + 1).map(\.text).joined()
            let values = scorer.scores(of: [mark.clause.text] + mark.alternatives.map(\.text), reading: slice, before: before, after: after)
            guard let shown = values.first ?? nil else { continue }
            for (index, value) in values.dropFirst().enumerated() where result[position].alternatives.indices.contains(index) {
                if let value, result[position].alternatives[index].scoreGap == nil { result[position].alternatives[index].scoreGap = shown - value }
            }
        }
        return result
    }
}
