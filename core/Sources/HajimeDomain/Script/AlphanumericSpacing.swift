/// 日本語と半角の英数字のあいだに，確定するときに半角の空白を入れる設定
public enum AlphanumericSpacing: String, Sendable, Equatable, Codable, CaseIterable {
    /// 入れない
    case off
    /// 英字を含む語とのあいだだけ(「Google で検索」．「3人」はそのまま)
    case letters
    /// 数字だけの並びとのあいだにも入れる(「3 人」)
    case lettersAndDigits

    /// 確定する文字の区切り．isWord なら 1 つの語なので，英字と日本語が混ざっていても分けない(「Tシャツ」「LINE名」と登録した語)
    public struct Piece: Sendable, Equatable {
        public var text: String
        public var isWord: Bool

        public init(_ text: String, isWord: Bool = false) {
            self.text = text
            self.isWord = isWord
        }
    }

    /// 空白を入れた文字列．preceding は入力位置の前にある文字列で，それとのあいだにも入れる(preceding そのものは返さない)．
    /// もう空白や句読点・括弧があるところには入れない
    public func spacing(_ pieces: [Piece], after preceding: String = "") -> String {
        let text = pieces.map(\.text).joined()
        guard self != .off, !text.isEmpty else { return text }
        let before = Array(preceding)
        let characters = before + Array(text)
        // 語の中の位置(語の頭は含まない)
        var insideWord = Set<Int>()
        var position = before.count
        for piece in pieces {
            let end = position + piece.text.count
            if piece.isWord, end > position + 1 { insideWord.formUnion((position + 1)..<end) }
            position = end
        }
        var result = ""
        for index in before.count..<characters.count {
            if index > 0, separates(characters, at: index, isInsideWord: insideWord.contains(index)) { result.append(" ") }
            result.append(characters[index])
        }
        return result
    }

    /// index の前で，日本語と英数字が隣り合っていて，空白を入れるか
    private func separates(_ characters: [Character], at index: Int, isInsideWord: Bool) -> Bool {
        let left = characters[index - 1], right = characters[index]
        let latin: Range<Int>
        if Self.isJapanese(right), Self.endsLatin(left) {
            let start = characters[..<index].lastIndex { !Self.isLatinPart($0) }.map { $0 + 1 } ?? 0
            latin = start..<index
        } else if Self.isJapanese(left), Self.isAlphanumeric(right) {
            let end = characters[index...].firstIndex { !Self.isLatinPart($0) } ?? characters.count
            latin = index..<end
        } else {
            return false
        }
        let run = characters[latin]
        guard run.contains(where: \.isLetter) else {
            // 数字と助数詞は，辞書が 1 つの語にしていてもいなくても同じに扱う
            return self == .lettersAndDigits && run.contains(where: Self.isAlphanumeric)
        }
        if isInsideWord { return false }
        // 語の区切りが分からなくても，1 字の英字のすぐ後ろが漢字かカタカナなら，1 つの語とみなす(「Tシャツ」「X線」)
        return !(run.count == 1 && latin.upperBound == index && !Self.isHiragana(right))
    }

    /// かな・漢字か．「・」は区切りの記号なので含めない
    private static func isJapanese(_ character: Character) -> Bool {
        character != "・" && (WordLanguageJudge.isJapanese(character) || "々〆".contains(character))
    }

    private static func isHiragana(_ character: Character) -> Bool { ("ぁ"..."ゖ").contains(character) }

    /// 英数字の並びに含める文字(空白と括弧・引用符のほかの半角の文字)
    private static func isLatinPart(_ character: Character) -> Bool {
        character.isASCII && !character.isWhitespace && !"()[]{}<>\"'`,;:!?".contains(character)
    }

    /// 英数字の並びの終わりになる文字．「C++」「C#」「100%」も含める
    private static func endsLatin(_ character: Character) -> Bool { isAlphanumeric(character) || "+#%".contains(character) }

    private static func isAlphanumeric(_ character: Character) -> Bool { character.isASCII && (character.isLetter || character.isNumber) }
}
