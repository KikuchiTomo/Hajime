/// 打ったままの読みが，辞書にある長い名前の丸ごとの一致で説明できるかの判定．
///
/// 打ち間違いの訂正は，かなの並びのもっともらしさで決める．人名や作品名の読みはかなの並びとして珍しいので，正しく打っても
/// 打ち間違いに見え，辞書にある名前なのに「もしかして」で別の語を勧めたり，別の語に直したりする．
/// 直そうとする所が，辞書の名前 1 語の読みの中に収まっているなら，打ったとおりで合っているとみなす．
/// 名前(固有名詞)に限るのは，ふつうの語は打ち間違えた読みにも当たるため(「よやくすうる」の「予約数」，「いいずらい」の「言いづらい」)
public enum KnownWordReading {
    /// 直した読み(corrected)が変える所が，words の中の長い名前 1 語の読みに収まっているか
    /// - Parameters:
    ///   - words: 打ったままの読みを辞書の語に分けたもの(読みの全体を覆うもの)
    ///   - typed: 打ったままの読み(ひらがな)
    ///   - corrected: 直した読み(ひらがな)
    ///   - minimumReading: 長い名前とみなす読みの長さ(小さい字を除いて数える)
    public static func explains(_ words: [Candidate.Word], typed: String, corrected: String,
                                minimumReading: Int = DefaultSettings.longNameMinimumReading) -> Bool {
        let before = Array(typed), after = Array(corrected)
        guard before != after, words.reduce(0, { $0 + $1.readingCount }) == before.count else { return false }
        let prefix = zip(before, after).prefix { $0 == $1 }.count
        let suffix = min(zip(before.reversed(), after.reversed()).prefix { $0 == $1 }.count, min(before.count, after.count) - prefix)
        // 字を足すだけの直しは，変える所の幅が 0 になる．足す位置が名前の中(境目は含まない)にあるかで見る
        let changed = prefix..<(before.count - suffix)
        var start = 0
        for word in words {
            let range = start..<(start + word.readingCount)
            start = range.upperBound
            let covers = changed.isEmpty ? range.lowerBound < changed.lowerBound && changed.upperBound < range.upperBound
                : range.lowerBound <= changed.lowerBound && changed.upperBound <= range.upperBound
            if covers { return word.isListedName && beats(before[range]) >= minimumReading }
        }
        return false
    }

    /// 前の字とひとまとまりに読む小さい字を除いた読みの長さ．「しんしょう」は 4．
    /// 短い名前は，打ち間違えた読みに偶然当たりやすいので，字の数でなくこれで比べる
    private static func beats(_ reading: ArraySlice<Character>) -> Int { reading.count { !"ぁぃぅぇぉゃゅょゎ".contains($0) } }

    /// 読みの全体が，辞書の長い名前 1 語と丸ごと一致するか．candidates はその読みの候補(辞書の値の低い語も並ぶ)
    public static func isName(_ reading: String, in candidates: [Candidate], minimumReading: Int = DefaultSettings.longNameMinimumReading) -> Bool {
        let count = reading.count
        guard beats(Array(reading)[...]) >= minimumReading else { return false }
        return candidates.contains { $0.isFromEngine && $0.words.count == 1 && $0.words[0].readingCount == count && $0.words[0].isListedName }
    }
}
