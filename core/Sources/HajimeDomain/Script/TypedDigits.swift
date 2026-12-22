/// 数字で打った部分の書き方．
///
/// 変換エンジンは，打った数字(97)から「97」と「九十七」の両方の語を作り，あとは言語モデルの点で選ぶ．言語モデルは，
/// 文の中でどちらの書き方が多いかだけを見て，利用者が数字のキーで打ったことを知らない．そのため「97歳」だけが漢数字になるようなことが起きる．
/// 数字で打ったなら数字で書きたいことがほとんどなので，書き方は言語モデルでなく打ったキーから決める(漢数字は次の候補に残す)
public enum TypedDigits {
    /// 漢数字と，負の数の「マイナス」
    private static let numerals: Set<Character> = Set("〇零一二三四五六七八九十百千万億兆マイナス")

    /// 読み(reading)が打った数字だけの語が，漢数字になっていれば，打ったとおりの数字．そうでなければ nil
    public static func restored(word: String, reading: String) -> String? {
        let digits = reading.first == "-" ? reading.dropFirst() : Substring(reading)
        guard !digits.isEmpty, digits.allSatisfy({ isDigit($0) }), !word.isEmpty, word.allSatisfy(numerals.contains) else { return nil }
        return reading
    }

    /// 続けて打った数字の並びの中で，書き方が混ざっていないか(「100-000一」「#ff八800」「1０年」は混ざっている)．
    /// エンジンは数字を 1 字ずつ別の語としても読むので，1 字だけを漢数字や丸数字にした候補ができる．1 つの数の途中で書き方を変えることは無い．
    /// 小数点・「-」・「/」などでつないだ数(「100-0001」)も 1 つの並びとみる
    /// - Parameter words: 語の書き方と読みの並び
    public static func writesConsistently(_ words: [(text: String, reading: String)]) -> Bool {
        guard words.contains(where: { $0.reading.contains(where: isDigit) }) else { return true }
        // 並びの中の数字の書き方．数字のままの部分と，ほかの字にした部分の両方があれば混ざっている
        var keepsDigits = false, changesDigits = false
        for word in words {
            if word.reading.contains(where: isDigit) {
                // 読みにかなを含む語(「1にち」→「一日」)は，語として決まった書き方なので，混ざりに数えない
                guard word.reading.allSatisfy({ isDigit($0) || joiners.contains($0) }) else {
                    (keepsDigits, changesDigits) = (false, false)
                    continue
                }
                let kept = word.text.filter(isDigit).count
                if kept > 0 { keepsDigits = true }
                if kept < word.reading.filter(isDigit).count { changesDigits = true }
                if keepsDigits && changesDigits { return false }
            } else if !word.reading.allSatisfy(joiners.contains) {
                (keepsDigits, changesDigits) = (false, false)
            }
        }
        return true
    }

    /// 読み head のすぐあとに rest が続くとき，1 つの数の途中か
    public static func continues(_ head: String, into rest: Substring) -> Bool {
        guard let last = head.last, isDigit(last), let next = rest.first else { return false }
        return isDigit(next) || (joiners.contains(next) && rest.dropFirst().first.map(isDigit) == true)
    }

    private static func isDigit(_ character: Character) -> Bool { character.isASCII && character.isNumber }

    /// 数をつなぐ記号(小数点・桁区切り・番号・日付・時刻)
    private static let joiners: Set<Character> = Set(".,/:-")

    /// 語の並びのうち，打った数字だけの語を打ったとおりの数字にしたもの(「090-1234」の「九十」→「090」)．並びの読みが reading を覆わなければ，そのまま返す
    static func restored(_ words: [Candidate.Word], reading: String) -> [Candidate.Word] {
        let characters = Array(reading)
        guard characters.contains(where: isDigit), words.reduce(0, { $0 + $1.readingCount }) == characters.count else { return words }
        var position = 0
        return words.map { word in
            defer { position += word.readingCount }
            guard let text = restored(word: word.text, reading: String(characters[position ..< position + word.readingCount])) else { return word }
            var copy = word
            copy.text = text
            return copy
        }
    }
}
