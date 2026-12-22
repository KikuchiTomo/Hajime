/// 読みまで見て決まる書き方の表(R-25)．
///
/// 同じ漢字でも，読みによって漢字で書くか かなで書くかが変わる語がある(「味が良い」の よい は漢字，「いい天気」の いい は かな)．
/// 変換に使う文のデータは文字の並びだけを数えたもので，読みを知らない．漢字の側が別の読みで多く使われていると，かなで書く読みでも漢字が 1 番目に出る
/// (いい → 良い，ゆうべ → 昨夜，ちなみに → 因みに)．読みが決まれば書き方が 1 つに決まる語だけを載せ，使い方で変わる語(時 と とき など)は載せない
public enum ReadingNotation {
    struct Rule: Sendable {
        /// 変える字
        let written: String
        /// その読み(ひらがな)
        let reading: String
        /// 変えたあとの字
        let replacement: String
        /// すぐ後ろの字がこのどれかのときだけ変える．空なら，漢字でなければよい
        var following = ""
        /// すぐ前が漢字でも変えるか(胃癌 → 胃がん)．ふつうは変えない(「仕様」の 様，「中等」の 等)
        var followsKanji = false
    }

    static let rules: [Rule] = [
        Rule(written: "良", reading: "い", replacement: "い", following: "い"),
        Rule(written: "等", reading: "など", replacement: "など"),
        Rule(written: "様", reading: "よう", replacement: "よう"),
        Rule(written: "毎", reading: "ごと", replacement: "ごと"),
        Rule(written: "難", reading: "にく", replacement: "にく", following: "いかくけ"),
        Rule(written: "昨夜", reading: "ゆうべ", replacement: "ゆうべ"),
        Rule(written: "夕べ", reading: "ゆうべ", replacement: "ゆうべ"),
        Rule(written: "留", reading: "とど", replacement: "とど", following: "まめ"),
        Rule(written: "止", reading: "とど", replacement: "とど", following: "まめ"),
        Rule(written: "因", reading: "ちな", replacement: "ちな", following: "まみむめもん"),
        Rule(written: "掠", reading: "かす", replacement: "かす", following: "め"),
        Rule(written: "麻疹", reading: "はしか", replacement: "はしか"),
        Rule(written: "故郷", reading: "ふるさと", replacement: "ふるさと"),
        Rule(written: "解", reading: "ほど", replacement: "ほど", following: "かきくけこい"),
        Rule(written: "側", reading: "そば", replacement: "そば"),
        Rule(written: "溢", reading: "こぼ", replacement: "こぼ", following: "れ"),
        Rule(written: "零", reading: "こぼ", replacement: "こぼ", following: "れ"),
        Rule(written: "御礼", reading: "おれい", replacement: "お礼"),
        Rule(written: "皆", reading: "みんな", replacement: "みんな"),
        Rule(written: "何時", reading: "いつ", replacement: "いつ"),
        Rule(written: "何れ", reading: "どれ", replacement: "どれ"),
        Rule(written: "何れ", reading: "いずれ", replacement: "いずれ"),
        Rule(written: "如何", reading: "いかが", replacement: "いかが"),
        Rule(written: "如何", reading: "どう", replacement: "どう"),
        Rule(written: "一寸", reading: "ちょっと", replacement: "ちょっと"),
        Rule(written: "従兄弟", reading: "いとこ", replacement: "いとこ"),
        Rule(written: "従姉妹", reading: "いとこ", replacement: "いとこ"),
        Rule(written: "従兄", reading: "いとこ", replacement: "いとこ"),
        Rule(written: "従姉", reading: "いとこ", replacement: "いとこ"),
        Rule(written: "従弟", reading: "いとこ", replacement: "いとこ"),
        Rule(written: "従妹", reading: "いとこ", replacement: "いとこ"),
        Rule(written: "癌", reading: "がん", replacement: "がん", followsKanji: true),
        Rule(written: "さらなる", reading: "さらなる", replacement: "更なる"),
        Rule(written: "米国", reading: "あめりか", replacement: "アメリカ"),
        Rule(written: "英国", reading: "いぎりす", replacement: "イギリス"),
    ]

    /// 規則の「変える字」を文字の並びにしたもの．1 つでも普通でない文字を含むときは nil(先読みをしない)
    private static let plainWritten: [PlainText]? = {
        let texts = rules.map { PlainText($0.written) }
        return texts.allSatisfy(\.isPlain) ? texts : nil
    }()

    /// 語の書き方を，読み(ひらがな)に合う書き方にしたもの．変えるところが無ければ nil
    public static func rewritten(word: String, reading: String) -> String? {
        // どの規則の字も含まない語が大半なので，先に文字の並びで見て，何もしない語はすぐ返す(普通でない文字を含む語は，下の今までの比べ方に任せる)
        if let plainWritten = plainWritten {
            let plain = PlainText(word)
            if plain.isPlain, !plainWritten.contains(where: { plain.contains($0) }) { return nil }
        }
        var result = word
        for rule in rules where result.contains(rule.written) {
            if let text = applying(rule, to: result, reading: reading) { result = text }
        }
        return result == word ? nil : result
    }

    /// 語の中の場所ごとの読みは分からないので，変える字の前か後ろがすべて かな のときだけ，読みの頭か終わりと照らし合わせて確かめる
    private static func applying(_ rule: Rule, to word: String, reading: String) -> String? {
        guard let range = firstRange(of: rule.written, in: word) else { return nil }
        let before = word[..<range.lowerBound]
        let after = word[range.upperBound...]
        if !rule.followsKanji, let last = before.last, isKanji(last) { return nil }
        if rule.following.isEmpty {
            if let next = after.first, isKanji(next) { return nil }
        } else {
            guard let next = after.first, rule.following.contains(next) else { return nil }
        }
        let matches: Bool
        if before.allSatisfy(isHiragana) {
            let head = before + rule.reading + after.prefix(while: isHiragana)
            matches = after.allSatisfy(isHiragana) ? reading == head : reading.hasPrefix(head)
        } else {
            matches = after.allSatisfy(isHiragana) && reading.hasSuffix(rule.reading + after)
        }
        return matches ? before + rule.replacement + after : nil
    }

    private static func firstRange(of part: String, in text: String) -> Range<String.Index>? {
        var start = text.startIndex
        while start < text.endIndex {
            if text[start...].hasPrefix(part) { return start..<text.index(start, offsetBy: part.count) }
            start = text.index(after: start)
        }
        return nil
    }

    private static func isHiragana(_ character: Character) -> Bool {
        character.unicodeScalars.allSatisfy { (0x3041...0x3096).contains($0.value) || $0.value == 0x30FC }
    }

    private static func isKanji(_ character: Character) -> Bool {
        character.unicodeScalars.allSatisfy { (0x4E00...0x9FFF).contains($0.value) || $0.value == 0x3005 }
    }
}
