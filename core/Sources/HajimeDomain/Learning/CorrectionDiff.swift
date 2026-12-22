/// 最初に見せた文と確定した文を比べて，直した語を取り出す(文脈学習．R-33)
public enum CorrectionDiff {
    /// 直した語ひとつと，前後にあるもの．文節の中の変わらない部分(助詞，前後の語)は除いてある．送りがなは語に含める
    public struct Change: Sendable, Equatable {
        /// 直した所の，読みの中の範囲
        public var range: Range<Int>
        /// 直した語の読み
        public var reading: String
        public var rejected: String
        public var chosen: String
        /// 直した語に続くかな 1 字(助詞など)．無ければ空
        public var ending: String
        public var previous: CorrectionNeighbor
        /// 後ろにあるもの．送りがなから数える(「変える」のあとなら「える」から)．語に続くかなが短いかは，送りがなを含めた長さで決めるため
        public var next: CorrectionNeighbor
        /// 選んだ表記が固有名詞なら，その種類
        public var nameKind: NameKind?
    }

    /// 2 つの文で区切りのそろう所ごとに比べ，表記の違う所を取り出す．文節の長さを変えた文も，そろう所までをまとめて比べる
    /// - Parameters:
    ///   - shown: 最初に見せた文
    ///   - committed: 確定した文
    ///   - typedBefore: 入力の前に，同じ利用者が打って確定した文字．文節ごとに確定していく打ち方でも，前の語が分かるようにする．
    ///     利用者が打っていない文字(アプリから受け取っただけの文字)は渡さない
    public static func changes(from shown: [AlignedConversion.Piece], to committed: [AlignedConversion.Piece], reading: String, typedBefore: String = "") -> [Change] {
        guard AlignedConversion(pieces: shown, reading: reading) != nil, AlignedConversion(pieces: committed, reading: reading) != nil else { return [] }
        let characters = Array(reading)
        var changes: [Change] = []
        // 区切りの分からない所(文節を入れ替えて作った一覧の候補，語の並びの無い文節)は，もう一方と前後の同じ部分で切ってから比べ直す
        let spans = commonSpans(shown, committed)
        let refined = spans.flatMap { splitting($0.right, like: $0.left) }
        guard let result = AlignedConversion(pieces: refined, reading: reading) else { return [] }
        for (before, after, start) in commonSpans(spans.flatMap({ splitting($0.left, like: $0.right) }), refined) {
            guard before.allSatisfy(\.isNotation), after.allSatisfy(\.isNotation) else { continue }
            let range = start..<(start + before.reduce(0) { $0 + $1.readingCount })
            guard let word = Self.word(reading: Array(characters[range]), rejected: before.map(\.text).joined(), chosen: after.map(\.text).joined())?.includingOkurigana(
                of: after.map(\.text).joined()) else { continue }
            let wordStart = range.lowerBound + word.offset, wordEnd = wordStart + word.reading.count
            let inside = after.map(\.text).joined()
            let head = String(inside.prefix(word.headLength)), tail = String(inside.suffix(word.tailLength))
            let following = tail + result.text(from: range.upperBound)
            changes.append(Change(range: wordStart..<wordEnd, reading: word.reading, rejected: word.rejected, chosen: word.chosen,
                                  ending: following.first.map { CorrectionNeighbor.isHiragana($0) && wordEnd < characters.count ? String($0) : "" } ?? "",
                                  previous: CorrectionNeighbor(before: typedBefore + result.text(before: range.lowerBound) + head), next: CorrectionNeighbor(after: word.okurigana + following),
                                  nameKind: result.nameKind(in: wordStart..<wordEnd)))
        }
        return changes
    }

    /// 区切りの無い文(1 つだけの並び)を，other の先頭と末尾の，同じ文字の部分で切る．区切りがあればそのまま
    private static func splitting(_ pieces: [AlignedConversion.Piece], like other: [AlignedConversion.Piece]) -> [AlignedConversion.Piece] {
        guard pieces.count == 1, var rest = pieces.first, other.count > 1 else { return pieces }
        var head: [AlignedConversion.Piece] = [], tail: [AlignedConversion.Piece] = []
        func canDrop(_ piece: AlignedConversion.Piece) -> Bool { rest.text.count > piece.text.count && rest.readingCount > piece.readingCount }
        for piece in other {
            guard canDrop(piece), rest.text.hasPrefix(piece.text) else { break }
            rest.text.removeFirst(piece.text.count)
            rest.readingCount -= piece.readingCount
            head.append(piece)
        }
        for piece in other.dropFirst(head.count).reversed() {
            guard canDrop(piece), rest.text.hasSuffix(piece.text) else { break }
            rest.text.removeLast(piece.text.count)
            rest.readingCount -= piece.readingCount
            tail.insert(piece, at: 0)
        }
        return head + [rest] + tail
    }

    /// 2 つの並びの，両方に区切りがある所ごとに切った組と，その読みの位置
    private static func commonSpans(_ left: [AlignedConversion.Piece], _ right: [AlignedConversion.Piece])
        -> [(left: [AlignedConversion.Piece], right: [AlignedConversion.Piece], start: Int)] {
        var spans: [(left: [AlignedConversion.Piece], right: [AlignedConversion.Piece], start: Int)] = []
        var i = 0, j = 0, start = 0
        while i < left.count, j < right.count {
            var a = [left[i]], b = [right[j]]
            var endA = start + left[i].readingCount, endB = start + right[j].readingCount
            i += 1
            j += 1
            while endA != endB {
                if endA < endB {
                    guard i < left.count else { return spans }
                    endA += left[i].readingCount
                    a.append(left[i])
                    i += 1
                } else {
                    guard j < right.count else { return spans }
                    endB += right[j].readingCount
                    b.append(right[j])
                    j += 1
                }
            }
            spans.append((a, b, start))
            start = endA
        }
        return spans
    }

    struct Word: Equatable {
        /// 渡した読みの中での位置
        var offset: Int
        var reading: String
        var rejected: String
        var chosen: String
        /// chosen の前後の，除いた文字の長さ
        var headLength: Int
        var tailLength: Int

        /// 語に戻した送りがな(includingOkurigana)
        var okurigana = ""

        /// 除いた後ろのかなのうち，送りがなを語に戻したもの(「変｜える」→「変える」)．語の途中で切った記録を作らないため．
        /// 助詞・助動詞・敬称(「端｜を」「福島｜さん」)と，漢語や外来語に付く「する」(「移動｜します」)は，語の後ろに付いているものなので，戻さない
        /// - Parameter text: 選んだ表記の全体
        func includingOkurigana(of text: String) -> Word {
            var okurigana = String(text.suffix(tailLength))
            if CorrectionRecord.takesSuru(rejected), CorrectionRecord.takesSuru(chosen), Self.suruForms.contains(where: okurigana.hasPrefix) || okurigana == "し" { return self }
            // 「読んで」「泳いだ」の「で」「だ」は，切ると語の途中で終わるので，切らない
            while let suffix = Self.followers.first(where: { suffix in
                okurigana.hasSuffix(suffix)
                    && !(["で", "だ"].contains(suffix) && ["ん", "い"].contains(okurigana.dropLast().suffix(1)))
            }) {
                okurigana.removeLast(suffix.count)
            }
            var result = self
            result.reading += okurigana
            result.rejected += okurigana
            result.chosen += okurigana
            result.tailLength -= okurigana.count
            result.okurigana = okurigana
            return result
        }

        /// 語の後ろに付くもの．長いものから探す
        private static let followers = ["ちゃん", "さん", "さま", "くん", "から", "まで", "より", "など", "だけ", "です", "を", "が", "に", "は", "も", "へ", "と", "の", "で", "や", "だ"]
        /// 漢語や外来語に付く「する」「できる」の形の頭
        private static let suruForms = ["する", "すれ", "すべ", "しま", "しな", "した", "して", "しよ", "しつ", "しそ", "しろ", "せず", "せよ", "させ", "され", "でき", "いたし", "いたす"]
    }

    /// 前後の，2 つの表記と読みで同じかなを除いて，違う部分だけにする．違いが無いか，片方が空になるなら nil
    static func word(reading: [Character], rejected: String, chosen: String) -> Word? {
        var reading = reading[...], rejected = Array(rejected)[...], chosen = Array(chosen)[...]
        guard rejected != chosen, !reading.isEmpty, !rejected.isEmpty, !chosen.isEmpty else { return nil }
        func canDrop() -> Bool { reading.count > 1 && rejected.count > 1 && chosen.count > 1 }
        var tail = 0
        while canDrop(), let last = reading.last, rejected.last == last, chosen.last == last, CorrectionNeighbor.isHiragana(last) {
            reading.removeLast()
            rejected.removeLast()
            chosen.removeLast()
            tail += 1
        }
        var head = 0
        while canDrop(), let first = reading.first, rejected.first == first, chosen.first == first, CorrectionNeighbor.isHiragana(first) {
            reading.removeFirst()
            rejected.removeFirst()
            chosen.removeFirst()
            head += 1
        }
        guard rejected != chosen else { return nil }
        return Word(offset: head, reading: String(reading), rejected: String(rejected), chosen: String(chosen), headLength: head, tailLength: tail)
    }
}

extension CorrectionDiff.Change: CustomStringConvertible, CustomDebugStringConvertible {
    // 読みと表記は入力内容なので，ログには長さだけを出す
    public var description: String { "Change(readingLength: \(reading.count))" }
    public var debugDescription: String { description }
}
