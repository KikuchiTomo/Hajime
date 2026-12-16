/// 直した変換の記録(R-33)に渡す前に，見せた文と確定した文の違う所を，辞書の語に切り直す．
///
/// Zenzai や別のモデルが出した文節は，語の区切りと固有名詞の種類を持たず，文節ぜんたいが 1 つの語になる．
/// また，辞書には「福島産」のように語をつないだ語もあり，相手の文は「福嶋｜さん」と切れていても，こちらは 1 つの語になる．
/// そのまま比べると，文節の中の別の語も一緒に直したとき(「福島産に」→「福嶋さんに」)に，名前の直しだけを取り出せず，
/// 種類も付かないので，別の文に広がらない．確定のときに，違う所だけを辞書で引いて語に切る．変換の結果は変えない．
///
/// 1. 相手に同じ位置・同じ表記の語が無い語を，辞書で語の並びに切る(語の区切りが無い文節)
/// 2. 相手の語の区切りが語の途中に来るとき，その位置で表記を切れる所を探す(「福島産」を「福島｜産」に切る．
///    切った両方が，その読みの辞書の語になるときだけ)
public enum CorrectionRefinement {
    /// - Parameter words: 表記と読みから，その表記になる辞書の語の並びを引くもの．引けなければ nil
    public static func refined(shown: [AlignedConversion.Piece], committed: [AlignedConversion.Piece], reading: String,
                               words: (_ text: String, _ reading: String) -> [Candidate.Word]?)
        -> (shown: [AlignedConversion.Piece], committed: [AlignedConversion.Piece]) {
        guard shown != committed else { return (shown, committed) }
        let characters = Array(reading)
        func pieces(_ found: [Candidate.Word]) -> [AlignedConversion.Piece] {
            found.map { AlignedConversion.Piece(text: $0.text, readingCount: $0.readingCount, isNotation: true, nameKind: $0.nameKind) }
        }
        func starts(_ pieces: [AlignedConversion.Piece]) -> [Int] {
            var position = 0
            return pieces.map { piece in
                defer { position += piece.readingCount }
                return position
            }
        }
        /// 相手に同じ位置・同じ表記の語が無いか
        func differs(_ index: Int, _ list: [AlignedConversion.Piece], _ listStarts: [Int], _ other: [AlignedConversion.Piece], _ otherStarts: [Int]) -> Bool {
            !zip(other, otherStarts).contains { $0.1 == listStarts[index] && $0.0.text == list[index].text && $0.0.readingCount == list[index].readingCount }
        }
        func text(_ start: Int, _ end: Int) -> String? { start >= 0 && end <= characters.count && start < end ? String(characters[start..<end]) : nil }

        // 1. 違う語を，辞書の語の並びに切る
        func splitWhole(_ list: [AlignedConversion.Piece], other: [AlignedConversion.Piece]) -> [AlignedConversion.Piece] {
            let listStarts = starts(list), otherStarts = starts(other)
            var result: [AlignedConversion.Piece] = []
            for (index, piece) in list.enumerated() {
                if differs(index, list, listStarts, other, otherStarts), piece.isNotation, piece.readingCount >= 2,
                   let part = text(listStarts[index], listStarts[index] + piece.readingCount), let found = words(piece.text, part), found.count > 1 {
                    result += pieces(found)
                } else {
                    result.append(piece)
                }
            }
            return result
        }
        // 2. 相手の語の区切りで，語を切る
        func splitAtBoundaries(_ list: [AlignedConversion.Piece], other: [AlignedConversion.Piece]) -> [AlignedConversion.Piece] {
            let listStarts = starts(list), otherStarts = starts(other)
            var result: [AlignedConversion.Piece] = []
            for (index, piece) in list.enumerated() {
                let start = listStarts[index], end = start + piece.readingCount
                let inside = otherStarts.filter { start < $0 && $0 < end }
                guard inside.count == 1, let boundary = inside.first, differs(index, list, listStarts, other, otherStarts), piece.isNotation, piece.text.count >= 2,
                      let headReading = text(start, boundary), let tailReading = text(boundary, end) else {
                    result.append(piece)
                    continue
                }
                let letters = Array(piece.text)
                var split: [AlignedConversion.Piece]?
                for cut in 1..<letters.count {
                    if let head = words(String(letters[..<cut]), headReading), let tail = words(String(letters[cut...]), tailReading) {
                        split = pieces(head) + pieces(tail)
                        break
                    }
                }
                result += split ?? [piece]
            }
            return result
        }
        let wholeShown = splitWhole(shown, other: committed), wholeCommitted = splitWhole(committed, other: shown)
        return (splitAtBoundaries(wholeShown, other: wholeCommitted), splitAtBoundaries(wholeCommitted, other: wholeShown))
    }
}
