/// 直した変換の記録を，変換した文に当てるための索引(文脈学習．R-33)．
///
/// 1 回の直しは，前か後ろの語が同じ場面でだけ使う．同じ読みの別の表記が正解の文を変えないため
/// (前後を見ずに使うと，直る文の 3〜4 倍の文が壊れる．前か後ろの語が同じなら 9 割ほどが正しい)．
/// 同じ場面なら，変換した表記が退けた表記と違っていても(別の同音の語でも)，選んだ表記にする．
/// 違う場面でも使うのは，次のとき
/// - 固有名詞: 1 回の直しで，同じ読みの同じ種類の名前に使う．名前の書き方は人ごとに決まっていて，前後の語では決まらないため
/// - ほかの語: 同じ直しが違う場面でそろい，退けた表記のまま確定したことも，戻したことも無いとき
/// - 1 語だけの入力(前の文も無い): 前に選んだ表記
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
        /// かなだけの所が，語か文節の途中から始まるか．かなの並びは別の語の途中にも現れるので，前の語が同じときだけ当てる
        var startsInsideKana: Bool
        var words: [Word]
        /// 使う直しの候補(新しいものから)
        var records: [CorrectionRecord] = []
        /// 固有名詞なら，その種類
        var nameKind: NameKind?
        /// 敬称か役職が続くか
        var precedesSuffix = false
        /// 語のすべての場面で使う直し
        var everywhere: CorrectionRecord?
        /// 1 語だけの入力で使う直し
        var alone: CorrectionRecord?
    }

    /// 読みの頭の字が同じ直し．長い読みが先
    private struct Bucket {
        var words: [Word]
        /// 読みが 2 字以上の語の，words の中の位置．2 字目ごと．位置は小さい順
        var bySecond: [Character: [Int]] = [:]
        /// 読みが 1 字の語の，words の中の位置．小さい順
        var single: [Int] = []

        init(_ words: [Word]) {
            self.words = words
            for (position, word) in words.enumerated() {
                if word.reading.count > 1 { bySecond[word.reading[1], default: []].append(position) } else { single.append(position) }
            }
        }

        /// 読みの start 字目から始まる直しの読みの候補．長い読みが先(words と同じ並び)．
        /// 2 字目が違う語は読みが合わないので，初めから外す(外しても，合う語の並びは変わらない)
        func candidates(in reading: [Character], at start: Int) -> [Word] {
            let next = start + 1
            guard next < reading.count else { return single.map { words[$0] } }
            let following = bySecond[reading[next]] ?? []
            if single.isEmpty { return following.map { words[$0] } }
            if following.isEmpty { return single.map { words[$0] } }
            return (single + following).sorted().map { words[$0] }
        }
    }

    /// 読みの頭の字ごとの直し
    private let words: [Character: Bucket]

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
            // 逆の直し(選んだ表記を退けた直し)があっても，使い分けているとみる
            let isUnique = choices[Key(reading: key.reading, rejected: key.rejected, chosen: "")]?.count == 1
                && choices[Key(reading: key.reading, rejected: key.chosen, chosen: "")]?.contains(key.rejected) != true
            words[first, default: []].append(Word(reading: Array(key.reading), rejected: key.rejected, chosen: key.chosen, ending: key.ending, records: records,
                                                  appliesEverywhere: isUnique && Self.isSettled(records)))
        }
        self.words = words.mapValues { Bucket($0.sorted { ($1.reading.count, $0.rejected, $0.chosen) < ($0.reading.count, $1.rejected, $1.chosen) }) }
    }

    public var isEmpty: Bool { words.isEmpty }

    /// 続くかなが同じ所だけに使う直しか．活用すると形が合わなくなるもの(「変え｜る → 帰｜る」は「変えた」に使えない)，
    /// 漢字 1 字分の短い読み(「空｜く」と「会｜う」)，退けた表記がかなのもの(「くだ｜さい」と「くだ｜もの」)
    private static func dependsOnEnding(_ record: CorrectionRecord) -> Bool {
        if record.reading.count == 1 || isKana(record.rejected) { return true }
        func endsInKana(_ text: String) -> Bool { text.last.map(CorrectionNeighbor.isHiragana) ?? false }
        return endsInKana(record.rejected) || (endsInKana(record.chosen) && !isKana(record.chosen))
    }

    /// 同じ直しが違う場面でそろっているか(CorrectionRecord.agree)．1 字の読みの語は，活用や助詞と紛れるので広げない
    private static func isSettled(_ records: [CorrectionRecord]) -> Bool {
        records.first.map { $0.reading.count > 1 } == true && CorrectionRecord.agree(records)
    }

    private static func isKana(_ text: String) -> Bool { text.allSatisfy(CorrectionNeighbor.isHiragana) }

    /// 文の中で，直しを当てる所を前から順に求める．重なる所は前の直しを優先する．
    ///
    /// 場面は，直しを当てたあとの文で見る(記録したときの前後の語は，確定した文の語なので)．隣り合う 2 つの語をどちらも直した文では，
    /// 当てる前の文の前後の語は記録と違う．そこで，読みの合う直しをすべて当てた文から始め，場面の合わない直しを外して求め直すことを，
    /// 変わらなくなるまで繰り返す
    /// - Parameter leading: 入力の前にある文字．1 語だけの入力の直しは，前に文字があるときは，退けた表記が出た所にだけ使う
    public func matches(in sentence: AlignedConversion, leading: String) -> [Match] {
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
            matches { Self.record(for: $0, in: assumed, leading: leading) }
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
    private static func record(for occurrence: Occurrence, in assumed: AlignedConversion, leading: String) -> CorrectionRecord? {
        let scene = CorrectionScene(in: assumed, range: occurrence.range, leading: leading)
        if occurrence.startsInsideKana { return occurrence.records.first { $0.follows(sameWordIn: scene) } }
        let sameScene = occurrence.records.first { record in
            guard record.applies(in: scene) else { return false }
            // 前の文がある 1 語だけの入力では，変換は前の文を見て選んでいるので，退けた表記と違うものが出ていれば替えない
            return !record.isAlone || !scene.hasLeadingText || record.rejected == occurrence.text
        }
        return sameScene ?? occurrence.records.first {
            $0.spreads(toName: occurrence.nameKind) || (occurrence.precedesSuffix && $0.spreadsBeforeSuffix(rejecting: occurrence.text))
        } ?? occurrence.everywhere ?? (scene.isAlone ? occurrence.alone : nil)
    }

    private static func isOlder(_ left: CorrectionRecord, _ right: CorrectionRecord) -> Bool {
        (left.lastDay, left.chosenCount) < (right.lastDay, right.chosenCount)
    }

    /// 文が，前に直した表記(選んだ表記)をそのまま含んでいるか．場面は見ない弱い証拠として，合議の点数に足すのに使う．
    /// 戻されたことも，退けた表記のまま確定されたこともある直しは数えない(使い分けているので，どちらが正しいか決められない)
    public func supports(_ sentence: AlignedConversion) -> Bool {
        guard !isEmpty else { return false }
        for (index, start) in sentence.atoms.enumerated() where start.isNotation {
            guard start.readingStart < sentence.reading.count, let bucket = words[sentence.reading[start.readingStart]] else { continue }
            for word in bucket.candidates(in: sentence.reading, at: start.readingStart) where word.reading.count > 1 && word.records.allSatisfy({ $0.revertedCount == 0 && $0.keptCount == 0 }) {
                let range = start.readingStart..<(start.readingStart + word.reading.count)
                guard range.upperBound <= sentence.reading.count, sentence.reading[range].elementsEqual(word.reading),
                      word.ending.map({ $0 == sentence.kana(at: range.upperBound) }) ?? true,
                      sentence.text(from: index, coveringReading: range) == word.chosen else { continue }
                return true
            }
        }
        return false
    }

    /// 退けた表記のまま確定した所の，場面が違う直しの行(使い分けている印を付けるもの)
    public func kept(in sentence: AlignedConversion) -> [CorrectionRecord] {
        guard !isEmpty else { return [] }
        var result: [CorrectionRecord] = []
        for occurrence in occurrences(in: sentence) {
            for word in occurrence.words where word.rejected == occurrence.text {
                // 名前の直しは，名前でない語のまま確定しても使い分けではない
                result += word.records.filter { $0.keptCount == 0 && !result.contains($0) && ($0.nameKind == nil || occurrence.nameKind != nil) }
            }
        }
        return result
    }

    /// 直しの読みに当たる所を，前から，同じ位置なら長いものから順に
    private func occurrences(in sentence: AlignedConversion) -> [Occurrence] {
        var result: [Occurrence] = []
        for (index, start) in sentence.atoms.enumerated() where start.isNotation {
            guard start.readingStart < sentence.reading.count, let bucket = words[sentence.reading[start.readingStart]] else { continue }
            for word in bucket.candidates(in: sentence.reading, at: start.readingStart) {
                let range = start.readingStart..<(start.readingStart + word.reading.count)
                guard range.upperBound <= sentence.reading.count, sentence.reading[range].elementsEqual(word.reading),
                      word.ending.map({ $0 == sentence.kana(at: range.upperBound) }) ?? true else { continue }
                if let last = result.last, last.range == range {
                    result[result.count - 1].words.append(word)
                } else if let text = sentence.text(from: index, coveringReading: range) {
                    result.append(Occurrence(range: range, text: text, startsInsideKana: !start.startsPiece && Self.isKana(text), words: [word]))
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
            // 固有名詞の種類と敬称の有無は，当てる直しが残った所だけで求める
            kept.precedesSuffix = sentence.precedesPersonSuffix(occurrence.range.upperBound)
            kept.nameKind = sentence.nameKind(in: occurrence.range, precedesSuffix: kept.precedesSuffix)
            kept.records = kept.words.flatMap(\.records).sorted { Self.isOlder($1, $0) }
            kept.everywhere = kept.words.filter { $0.appliesEverywhere && $0.rejected == occurrence.text }.flatMap(\.records).max(by: Self.isOlder)
            kept.alone = kept.records.first { $0.rejected == occurrence.text && $0.keptCount == 0 && $0.revertedCount == 0 }
            return kept
        }
    }
}

extension CorrectionIndex: CustomStringConvertible, CustomDebugStringConvertible {
    public var description: String { "CorrectionIndex(words: \(words.values.reduce(0) { $0 + $1.words.count }))" }
    public var debugDescription: String { description }
}
