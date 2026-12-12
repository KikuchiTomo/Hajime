/// 直した変換の記録を，変換した文に当てるための表(文脈学習．R-33)．
///
/// 1 回の直しは，前か後ろの語が同じ場面でだけ使う．同じ読みの別の表記が正解の文を変えないため
/// (前後を見ずに使うと，直る文の 3〜4 倍の文が壊れる．前か後ろの語が同じなら 9 割ほどが正しい)．
/// 同じ場面なら，変換した表記が退けた表記と違っていても(別の同音の語でも)，選んだ表記にする．
/// 漢字とかなの書き方の直しだけは，違う場面でそろい，退けた表記のまま確定したことが無ければ，その語のすべての場面で使う
public struct CorrectionIndex: Sendable {
    /// 文の中の，直しを当てた所
    public struct Match: Sendable, Equatable {
        /// 読みの中の範囲
        public var range: Range<Int>
        /// 当てた直し．場面が同じ行があればその行，語のすべての場面で使うなら最後に使った行
        public var record: CorrectionRecord
    }

    /// 同じ語の同じ直しをまとめたもの
    private struct Word {
        var reading: [Character]
        var rejected: String
        var chosen: String
        /// 続くかなが同じ所だけに当てるなら，そのかな
        var ending: String?
        var records: [CorrectionRecord]
        /// その語のすべての場面で使うか
        var appliesEverywhere: Bool
    }

    /// 文の中の，直しの読みに当たる所
    private struct Occurrence {
        var range: Range<Int>
        /// 今の表記
        var text: String
        var words: [Word]
        /// 使う直しの候補(新しいものから)
        var records: [CorrectionRecord] = []
        /// 語のすべての場面で使う直し
        var everywhere: CorrectionRecord?
    }

    /// 読みの頭の字ごとの直し．長い読みが先
    private let words: [Character: [Word]]

    public init(_ ledger: CorrectionLedger) {
        struct Key: Hashable {
            var reading: String
            var rejected: String
            var chosen: String
            var ending: String?
        }
        var groups: [Key: [CorrectionRecord]] = [:]
        // 同じ読みの同じ表記を，2 つ以上の表記に直したことがあるか(使い分けている)
        var choices: [Key: Set<String>] = [:]
        for record in ledger.records {
            groups[Key(reading: record.reading, rejected: record.rejected, chosen: record.chosen, ending: Self.dependsOnEnding(record) ? record.ending : nil),
                   default: []].append(record)
            choices[Key(reading: record.reading, rejected: record.rejected, chosen: ""), default: []].insert(record.chosen)
        }
        var words: [Character: [Word]] = [:]
        for (key, records) in groups {
            guard let first = key.reading.first else { continue }
            let isUnique = choices[Key(reading: key.reading, rejected: key.rejected, chosen: "")]?.count == 1
            words[first, default: []].append(Word(reading: Array(key.reading), rejected: key.rejected, chosen: key.chosen, ending: key.ending, records: records,
                                                  appliesEverywhere: isUnique && Self.isSettled(records)))
        }
        self.words = words.mapValues { $0.sorted { ($1.reading.count, $0.rejected, $0.chosen) < ($0.reading.count, $1.rejected, $1.chosen) } }
    }

    public var isEmpty: Bool { words.isEmpty }

    /// 続くかなが同じ所だけに使う直しか．活用すると形が合わなくなるもの(「変え｜る → 帰｜る」は「変えた」に使えない)，
    /// 漢字 1 字分の短い読み(「空｜く」と「会｜う」)，退けた表記がかなのもの(「くだ｜さい」と「くだ｜もの」)
    private static func dependsOnEnding(_ record: CorrectionRecord) -> Bool {
        if record.reading.count == 1 || isKana(record.rejected) { return true }
        func endsInKana(_ text: String) -> Bool { text.last.map(CorrectionNeighbor.isHiragana) ?? false }
        return endsInKana(record.rejected) || (endsInKana(record.chosen) && !isKana(record.chosen))
    }

    /// 漢字とかなの書き方の直しが，違う場面でそろっているか(CorrectionRecord.agree)．
    /// 漢字どうしの直し(同音の語)は，場面がそろっても，ほかの場面で別の語を打つことがあるので広げない
    private static func isSettled(_ records: [CorrectionRecord]) -> Bool {
        guard let first = records.first, first.reading.count > 1, isKana(first.rejected) != isKana(first.chosen) else { return false }
        return CorrectionRecord.agree(records)
    }

    private static func isKana(_ text: String) -> Bool { text.allSatisfy(CorrectionNeighbor.isHiragana) }

    /// 文の中で，直しを当てる所を前から順に求める．重なる所は前の直しを優先する．
    ///
    /// 場面は，直しを当てたあとの文で見る(記録したときの前後の語は，確定した文の語なので)．隣り合う 2 つの語をどちらも直した文では，
    /// 当てる前の文の前後の語は記録と違う．そこで，読みの合う直しをすべて当てた文から始め，場面の合わない直しを外して求め直すことを，
    /// 変わらなくなるまで繰り返す
    /// - Parameter hasLeftContext: 入力の前に，アプリの文字があるか．1 語だけの入力の直しは，前の文が分かっているときは 2 回そろうまで使わない
    public func matches(in sentence: AlignedConversion, hasLeftContext: Bool) -> [Match] {
        guard !isEmpty else { return [] }
        let occurrences = occurrences(in: sentence)
        guard !occurrences.isEmpty else { return [] }
        func matches(_ choose: (Occurrence) -> CorrectionRecord?) -> [Match] {
            var result: [Match] = []
            for occurrence in occurrences where (result.last?.range.upperBound ?? 0) <= occurrence.range.lowerBound {
                if let record = choose(occurrence) { result.append(Match(range: occurrence.range, record: record)) }
            }
            return result
        }
        func valid(in assumed: AlignedConversion) -> [Match] {
            matches { Self.record(for: $0, in: assumed, hasLeftContext: hasLeftContext) }
        }
        var found = matches(\.records.first)
        for _ in 0..<DefaultSettings.correctionSceneRounds {
            let next = valid(in: sentence.replacing(found))
            if next == found { return found }
            found = next
        }
        // 落ち着かなければ，当てる前の文で場面の合うものだけにする
        return valid(in: sentence)
    }

    /// 文を assumed とみたとき，occurrence に使う直し．場面が同じ直しを，語のすべての場面で使う直しより優先し，どちらも最後に使ったものにする
    private static func record(for occurrence: Occurrence, in assumed: AlignedConversion, hasLeftContext: Bool) -> CorrectionRecord? {
        let previous = CorrectionNeighbor(before: assumed.text(before: occurrence.range.lowerBound))
        let next = CorrectionNeighbor(after: assumed.text(from: occurrence.range.upperBound))
        return occurrence.records.first { $0.applies(previous: previous, next: next, hasLeftContext: hasLeftContext) } ?? occurrence.everywhere
    }

    private static func isOlder(_ left: CorrectionRecord, _ right: CorrectionRecord) -> Bool {
        (left.lastDay, left.chosenCount) < (right.lastDay, right.chosenCount)
    }

    /// 退けた表記のまま確定した所の，場面が違う直しの行(使い分けている印を付けるもの)
    public func kept(in sentence: AlignedConversion) -> [CorrectionRecord] {
        guard !isEmpty else { return [] }
        var result: [CorrectionRecord] = []
        for occurrence in occurrences(in: sentence) {
            for word in occurrence.words where word.rejected == occurrence.text {
                result += word.records.filter { $0.keptCount == 0 && !result.contains($0) }
            }
        }
        return result
    }

    /// 直しの読みに当たる所を，前から，同じ位置なら長いものから順に
    private func occurrences(in sentence: AlignedConversion) -> [Occurrence] {
        var result: [Occurrence] = []
        for (index, start) in sentence.atoms.enumerated() where start.isNotation {
            guard start.readingStart < sentence.reading.count, let candidates = words[sentence.reading[start.readingStart]] else { continue }
            for word in candidates {
                let range = start.readingStart..<(start.readingStart + word.reading.count)
                guard range.upperBound <= sentence.reading.count, sentence.reading[range].elementsEqual(word.reading),
                      word.ending.map({ $0 == sentence.kana(at: range.upperBound) }) ?? true else { continue }
                if let last = result.last, last.range == range {
                    result[result.count - 1].words.append(word)
                } else if let text = sentence.text(from: index, coveringReading: range) {
                    result.append(Occurrence(range: range, text: text, words: [word]))
                }
            }
        }
        // 選んだ表記になっている所は，もう当てなくてよい
        return result.compactMap { occurrence in
            var kept = occurrence
            kept.words.removeAll { word in
                // 1 字のかなは助詞のこともあるので，そのかなを退けた直しだけを当てる
                word.chosen == occurrence.text || (occurrence.range.count == 1 && Self.isKana(occurrence.text) && word.rejected != occurrence.text)
            }
            guard !kept.words.isEmpty else { return nil }
            kept.records = kept.words.flatMap(\.records).sorted { Self.isOlder($1, $0) }
            kept.everywhere = kept.words.filter { $0.appliesEverywhere && $0.rejected == occurrence.text }.flatMap(\.records).max(by: Self.isOlder)
            return kept
        }
    }
}

extension CorrectionRecord {
    /// 同じ直しの行が，違う場面でそろい，別の場面で退けた表記のまま確定したことも，戻したことも無いか
    public static func agree(_ records: [CorrectionRecord]) -> Bool {
        guard records.allSatisfy({ $0.revertedCount == 0 && $0.keptCount == 0 }) else { return false }
        // 前後の語のどちらかが違えば違う場面とみる．手がかりの無い行はまとめて 1 つと数える
        return Set(records.map { [$0.previous, $0.next] }).count >= DefaultSettings.correctionScenesToSpread
    }

    /// この直しをした場面と同じ場面か．前か後ろの語が同じか，弱い手がかりなら両側とも同じか，どちらも 1 語だけの入力
    func applies(previous: CorrectionNeighbor, next: CorrectionNeighbor, hasLeftContext: Bool) -> Bool {
        if case .word = previous, previous == self.previous { return true }
        if case .word = next, next == self.next { return true }
        guard previous == self.previous, next == self.next else { return false }
        // 両側に手がかりがある(片方が入力の端でもよい)
        if !isAlone { return previous != .unclear && next != .unclear }
        return !hasLeftContext || chosenCount >= DefaultSettings.correctionCountWithLeftContext
    }

    /// other をした場面で，この直しを使うか
    public func applies(with other: CorrectionRecord, hasLeftContext: Bool) -> Bool {
        applies(previous: other.previous, next: other.next, hasLeftContext: hasLeftContext)
    }

    /// 文の中に，同じ場面で選んだ表記があるか(この直しを使って出した表記とみる)
    /// - Parameter limit: 見る範囲．nil なら文の全体
    public func isUsed(in sentence: AlignedConversion, hasLeftContext: Bool, within limit: Range<Int>? = nil) -> Bool {
        sentence.ranges(text: chosen, reading: reading).contains { range in
            guard limit?.overlaps(range) ?? true else { return false }
            return applies(previous: CorrectionNeighbor(before: sentence.text(before: range.lowerBound)),
                           next: CorrectionNeighbor(after: sentence.text(from: range.upperBound)), hasLeftContext: hasLeftContext)
        }
    }
}

extension CorrectionIndex: CustomStringConvertible, CustomDebugStringConvertible {
    public var description: String { "CorrectionIndex(words: \(words.values.reduce(0) { $0 + $1.count }))" }
    public var debugDescription: String { description }
}
