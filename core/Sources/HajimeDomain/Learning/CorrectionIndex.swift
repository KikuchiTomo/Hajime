/// 直した変換の記録を，変換した文に当てるための表(文脈学習．R-33)．
///
/// 1 回の直しは，前か後ろの語が同じ場面でだけ使う．同じ読みの別の表記が正解の文を変えないため
/// (前後を見ずに使うと，直る文の 3〜4 倍の文が壊れる．前か後ろの語が同じなら 9 割ほどが正しい)．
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
        var rejected: [Character]
        var chosen: String
        var readingCount: Int
        /// 続くかなが同じ所だけに当てるか．当てるならそのかな
        var endings: Set<String>?
        var records: [CorrectionRecord]
        /// その語のすべての場面で使うか
        var appliesEverywhere: Bool
        /// 退けた表記がかなだけか．かなの並びは語の途中にも現れるので，語の頭だけに当てる
        var startsAtPiece: Bool
    }

    /// 退けた表記の頭の字ごとの直し．長い語が先
    private let words: [Character: [Word]]

    public init(_ ledger: CorrectionLedger) {
        struct Key: Hashable {
            var reading: String
            var rejected: String
            var chosen: String
            var ending: String
        }
        var groups: [Key: [CorrectionRecord]] = [:]
        // 同じ読みの同じ表記を，2 つ以上の表記に直したことがあるか(使い分けている)
        var choices: [Key: Set<String>] = [:]
        for record in ledger.records {
            let ending = Self.dependsOnEnding(record) ? record.ending : ""
            groups[Key(reading: record.reading, rejected: record.rejected, chosen: record.chosen, ending: ending), default: []].append(record)
            choices[Key(reading: record.reading, rejected: record.rejected, chosen: "", ending: ""), default: []].insert(record.chosen)
        }
        var words: [Character: [Word]] = [:]
        for (key, records) in groups {
            guard let first = key.rejected.first else { continue }
            let isUnique = choices[Key(reading: key.reading, rejected: key.rejected, chosen: "", ending: "")]?.count == 1
            words[first, default: []].append(Word(rejected: Array(key.rejected), chosen: key.chosen, readingCount: key.reading.count,
                                                  endings: Self.dependsOnEnding(records[0]) ? [key.ending] : nil, records: records,
                                                  appliesEverywhere: isUnique && Self.isSettled(records), startsAtPiece: Self.isKana(key.rejected)))
        }
        self.words = words.mapValues { list in
            list.sorted { left, right in
                (right.readingCount, right.rejected.count, left.chosen) < (left.readingCount, left.rejected.count, right.chosen)
            }
        }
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

    /// 文の中で，直しを当てる所を前から順に求める．重なる所は前の直しを優先する
    /// - Parameter hasLeftContext: 入力の前に，アプリの文字があるか．1 語だけの入力の直しは，前の文が分かっているときは 2 回そろうまで使わない
    public func matches(in sentence: AlignedConversion, hasLeftContext: Bool) -> [Match] {
        guard !isEmpty else { return [] }
        var result: [Match] = []
        var index = 0
        while index < sentence.atoms.count {
            if let (match, next) = self.match(in: sentence, at: index, hasLeftContext: hasLeftContext) {
                result.append(match)
                index = next
            } else {
                index += 1
            }
        }
        return result
    }

    private func match(in sentence: AlignedConversion, at index: Int, hasLeftContext: Bool) -> (Match, Int)? {
        var best: (match: Match, next: Int, isScene: Bool)?
        occurrences(in: sentence, at: index) { word, range, end in
            // 長い語を先に見るので，見つかったものより短い語は見ない
            if let best, best.match.range.count > range.count { return }
            let previous = CorrectionNeighbor(before: sentence.text(before: range.lowerBound)), next = CorrectionNeighbor(after: sentence.text(from: range.upperBound))
            let same = word.records.filter { $0.applies(previous: previous, next: next, hasLeftContext: hasLeftContext) }
            guard let record = (same.isEmpty && word.appliesEverywhere ? word.records : same).max(by: Self.isOlder) else { return }
            // 場面が同じ直しを，語のすべての場面で使う直しより優先し，どちらも同じなら最後に使ったものにする
            if let best {
                guard best.isScene == same.isEmpty ? !same.isEmpty : Self.isOlder(best.match.record, record) else { return }
            }
            best = (Match(range: range, record: record), end, !same.isEmpty)
        }
        return best.map { ($0.match, $0.next) }
    }

    private static func isOlder(_ left: CorrectionRecord, _ right: CorrectionRecord) -> Bool {
        (left.lastDay, left.chosenCount) < (right.lastDay, right.chosenCount)
    }

    /// 退けた表記のまま確定した所の，場面が違う直しの行(使い分けている印を付けるもの)
    public func kept(in sentence: AlignedConversion) -> [CorrectionRecord] {
        guard !isEmpty else { return [] }
        var result: [CorrectionRecord] = []
        for index in sentence.atoms.indices {
            occurrences(in: sentence, at: index) { word, _, _ in
                result += word.records.filter { $0.keptCount == 0 && !result.contains($0) }
            }
        }
        return result
    }

    /// sentence の index から始まる所にある，退けた表記
    private func occurrences(in sentence: AlignedConversion, at index: Int, _ body: (Word, Range<Int>, Int) -> Void) {
        let start = sentence.atoms[index]
        guard start.isNotation, let first = start.text.first, let candidates = words[first] else { return }
        for word in candidates where !word.startsAtPiece || start.startsPiece {
            var next = index, matched = 0
            while matched < word.rejected.count, next < sentence.atoms.count, sentence.atoms[next].isNotation {
                let text = Array(sentence.atoms[next].text)
                guard word.rejected[matched...].starts(with: text) else { break }
                matched += text.count
                next += 1
            }
            guard matched == word.rejected.count else { continue }
            let range = start.readingStart..<sentence.atoms[next - 1].readingEnd
            let reading = String(sentence.reading[range])
            guard reading.count == word.readingCount, word.records[0].reading == reading else { continue }
            if let endings = word.endings, !endings.contains(sentence.kana(at: range.upperBound)) { continue }
            body(word, range, next)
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

    /// この直しをした場面と同じ場面か．前か後ろの語が同じか，どちらも 1 語だけの入力
    func applies(previous: CorrectionNeighbor, next: CorrectionNeighbor, hasLeftContext: Bool) -> Bool {
        if case .word = previous, previous == self.previous { return true }
        if case .word = next, next == self.next { return true }
        guard isAlone, previous == .edge, next == .edge else { return false }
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
