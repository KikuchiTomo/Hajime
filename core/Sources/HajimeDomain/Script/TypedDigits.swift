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

    /// 続けて打った数字の並びの中で，書き方が混ざっていないか(「100-000一」「1０年」は混ざっている)．
    /// エンジンは数字を 1 字ずつ別の語としても読むので，1 字だけを漢数字や丸数字にした候補ができる．1 つの数の途中で書き方を変えることは無い．
    /// 小数点・「-」・「/」などでつないだ数(「100-0001」)も 1 つの並びとみる．
    /// 英字か「#」とつながった数字(「0xff」「#3366cc」「utf8」)は，数ではなく符号の一部なので，数字のほかの書き方(「〇xff」)にしない
    /// - Parameter words: 語の書き方と読みの並び
    public static func writesConsistently(_ words: [(text: String, reading: String)]) -> Bool {
        guard words.contains(where: { $0.reading.contains(where: isDigit) }) else { return true }
        var run = Run()
        for word in words {
            // 読みにかなを含む語(「1にち」→「一日」)は，語として決まった書き方なので，並びに数えない
            guard word.reading.allSatisfy({ isDigit($0) || isLetter($0) || joiners.contains($0) || codeSigns.contains($0) }) else {
                guard run.isConsistent else { return false }
                run = Run()
                continue
            }
            run.add(word.text, reading: word.reading)
        }
        return run.isConsistent
    }

    /// 数字・英字・つなぐ記号が続いた並び
    private struct Run {
        /// 並びの中に，数字のままの部分，ほかの字(漢数字・丸数字・全角)にした部分，数字でない字にした部分があるか．英字か「#」があるか
        private var keepsDigits = false, changesDigits = false, losesDigits = false, hasCode = false

        var isConsistent: Bool { !(keepsDigits && changesDigits) && !(hasCode && losesDigits) }

        mutating func add(_ text: String, reading: String) {
            if reading.contains(where: { isLetter($0) || codeSigns.contains($0) }) { hasCode = true }
            let typed = reading.filter(isDigit).count
            guard typed > 0 else { return }
            let kept = text.filter(isDigit).count
            if kept > 0 { keepsDigits = true }
            if kept < typed { changesDigits = true }
            // 全角の数字は，数字のままとみる
            if text.filter({ isDigit($0) || ("０" ... "９").contains($0) }).count < typed { losesDigits = true }
        }
    }

    /// 読み head のすぐあとに rest が続くとき，1 つの数か符号の途中か
    public static func continues(_ head: String, into rest: Substring) -> Bool {
        guard let last = head.last, isDigit(last), let next = rest.first else { return false }
        return isDigit(next) || isLetter(next) || (joiners.contains(next) && rest.dropFirst().first.map(isDigit) == true)
    }

    private static func isLetter(_ character: Character) -> Bool { character.isASCII && character.isLetter }

    /// 数字の前に付いて，符号(色の値・番号のタグ)にする記号
    private static let codeSigns: Set<Character> = ["#", "＃", "_"]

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
