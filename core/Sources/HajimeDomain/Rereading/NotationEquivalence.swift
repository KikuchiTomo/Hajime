import Foundation

/// 同じ読みを変換した 2 つの表記が，表記の違いだけか(誤変換ではないか)を決める．
///
/// 複数の変換器の結果を文節ごとに比べるとき(ClauseDisagreement)，「事」と「こと」のような書き方の違いを食い違いに数えないために使う．
/// 評価の道具が正解を判定するときも同じ決まりを使う(Rules.evaluation)
public enum NotationEquivalence {
    /// 表記の違いとみなす決まり
    public struct Rules: OptionSet, Sendable {
        public let rawValue: Int

        public init(rawValue: Int) {
            self.rawValue = rawValue
        }

        /// 片方の違う部分がかなだけ(事 と こと，子供達 と 子供たち)
        public static let kana = Rules(rawValue: 1 << 0)
        /// ひらがなとカタカナ(りんご と リンゴ)
        public static let kanaType = Rules(rawValue: 1 << 1)
        /// 数字と，漢字を含む字(3 と 三)
        public static let digits = Rules(rawValue: 1 << 2)
        /// 定着した書き分け(町 と 街)
        public static let synonyms = Rules(rawValue: 1 << 3)
        /// 送り仮名．かなを除いた字の並びが同じ(行う と 行なう，受付 と 受け付け)
        public static let okurigana = Rules(rawValue: 1 << 4)
        /// 全角と半角(3 と ３)
        public static let width = Rules(rawValue: 1 << 5)
        /// kana の例外．助詞になる 1 字のかなと漢字の違い(は と 歯)は，語の切り方が変わるので表記の違いにしない
        public static let particles = Rules(rawValue: 1 << 6)

        /// 評価の正解の判定に使う決まり．表記の揺れだけを許し，送り仮名と全角半角は区別する
        public static let evaluation: Rules = [.kana, .kanaType, .digits, .synonyms]
        public static let all: Rules = [.kana, .kanaType, .digits, .synonyms, .okurigana, .width, .particles]
    }

    /// 表記の違いだけでない差
    public struct Difference: Sendable, Equatable {
        /// 1 つ目の表記の中の文字の範囲
        public var first: Range<Int>
        /// 2 つ目の表記の中の文字の範囲
        public var second: Range<Int>

        public init(first: Range<Int>, second: Range<Int>) {
            self.first = first
            self.second = second
        }
    }

    /// 表記の違いだけでない差．表記の違いだけなら空
    public static func differences(_ a: String, _ b: String, rules: Rules = .all) -> [Difference] {
        guard a != b else { return [] }
        if rules.contains(.width), a.precomposedStringWithCompatibilityMapping == b.precomposedStringWithCompatibilityMapping { return [] }
        if rules.contains(.okurigana) {
            let stemA = a.filter { !isKana($0) }
            if !stemA.isEmpty, stemA == b.filter({ !isKana($0) }) { return [] }
        }
        let first = Array(a)
        let second = Array(b)
        return changes(first, second).filter { !isVariant(String(first[$0.first]), String(second[$0.second]), rules: rules) }
    }

    public static func isSame(_ a: String, _ b: String, rules: Rules = .all) -> Bool {
        differences(a, b, rules: rules).isEmpty
    }

    /// b が a のひらがなの所を漢字にしただけの表記か(なんの → 何の，子ども → 子供)
    public static func replacesKanaWithKanji(_ a: String, _ b: String) -> Bool {
        let first = Array(a), second = Array(b)
        let pairs = changes(first, second)
        return !pairs.isEmpty && pairs.allSatisfy { pair in
            !pair.first.isEmpty && first[pair.first].allSatisfy(isHiragana) && second[pair.second].contains(where: isKanji)
        }
    }

    /// 2 つの表記の違う部分．共通の先頭と末尾を除いた範囲
    public static func differingRanges(_ a: String, _ b: String) -> Difference {
        let first = Array(a)
        let second = Array(b)
        let (prefix, suffix) = commonEnds(first, second)
        return Difference(first: prefix..<(first.count - suffix), second: prefix..<(second.count - suffix))
    }

    // MARK: - 差の求め方

    private static func commonEnds(_ a: [Character], _ b: [Character]) -> (prefix: Int, suffix: Int) {
        let limit = min(a.count, b.count)
        var prefix = 0
        while prefix < limit, a[prefix] == b[prefix] { prefix += 1 }
        var suffix = 0
        while suffix < limit - prefix, a[a.count - 1 - suffix] == b[b.count - 1 - suffix] { suffix += 1 }
        return (prefix, suffix)
    }

    /// 共通の先頭と末尾を除き，残りを最長共通部分列でそろえて，連続する違いを 1 つの組にまとめる
    private static func changes(_ a: [Character], _ b: [Character]) -> [Difference] {
        let (prefix, suffix) = commonEnds(a, b)
        let x = Array(a[prefix..<(a.count - suffix)])
        let y = Array(b[prefix..<(b.count - suffix)])
        // lengths[i][j] は x[i...] と y[j...] の最長共通部分列の長さ
        var lengths = Array(repeating: Array(repeating: 0, count: y.count + 1), count: x.count + 1)
        for i in stride(from: x.count - 1, through: 0, by: -1) {
            for j in stride(from: y.count - 1, through: 0, by: -1) {
                lengths[i][j] = x[i] == y[j] ? lengths[i + 1][j + 1] + 1 : max(lengths[i + 1][j], lengths[i][j + 1])
            }
        }
        var result: [Difference] = []
        var i = 0
        var j = 0
        var startI = 0
        var startJ = 0
        func close() {
            if i > startI || j > startJ {
                result.append(Difference(first: (prefix + startI)..<(prefix + i), second: (prefix + startJ)..<(prefix + j)))
            }
        }
        while i < x.count || j < y.count {
            if i < x.count, j < y.count, x[i] == y[j] {
                close()
                i += 1
                j += 1
                startI = i
                startJ = j
            } else if j >= y.count || (i < x.count && lengths[i + 1][j] >= lengths[i][j + 1]) {
                i += 1
            } else {
                j += 1
            }
        }
        close()
        return result
    }

    // MARK: - 組ごとの決まり

    /// 定着した書き分けの組．どちらで出ても誤変換とは数えない
    private static let synonymPairs: Set<Set<String>> = [
        ["町", "街"], ["聞", "聴"], ["誉", "褒"], ["溜", "貯"], ["名", "苗"], ["捜", "探"], ["歳", "年"],
        ["臭", "匂"], ["明か", "灯"], ["焼", "妬"], ["替", "代"], ["締", "閉"], ["科", "化"],
    ]

    /// 助詞になる 1 字のかな
    private static let particleKana: Set<Character> = ["は", "が", "を", "に", "で", "と", "も", "へ", "の", "や", "か", "て"]

    /// 違う部分の 1 組が，表記の違いだけか．片方が空の組は違いとして数える
    private static func isVariant(_ a: String, _ b: String, rules: Rules) -> Bool {
        guard !a.isEmpty, !b.isEmpty else { return false }
        let kanjiInA = a.contains(where: isKanji)
        let kanjiInB = b.contains(where: isKanji)
        if kanjiInA != kanjiInB {
            let other = kanjiInA ? b : a
            if other.allSatisfy(isHiragana) || other.allSatisfy(isKatakana) {
                if rules.contains(.particles), other.count == 1, other.allSatisfy(particleKana.contains) { return false }
                return rules.contains(.kana)
            }
            return rules.contains(.digits) && other.allSatisfy(isDigit)
        }
        if kanjiInA { return rules.contains(.synonyms) && synonymPairs.contains([a, b]) }
        return rules.contains(.kanaType)
            && ((a.allSatisfy(isHiragana) && b.allSatisfy(isKatakana)) || (a.allSatisfy(isKatakana) && b.allSatisfy(isHiragana)))
    }

    private static func scalar(_ character: Character) -> UInt32? {
        character.unicodeScalars.count == 1 ? character.unicodeScalars.first?.value : nil
    }

    private static func isKanji(_ character: Character) -> Bool {
        guard let value = scalar(character) else { return false }
        return (0x4E00...0x9FAF).contains(value) || character == "々" || character == "〆" || character == "ヶ"
    }

    private static func isHiragana(_ character: Character) -> Bool {
        guard let value = scalar(character) else { return false }
        return (0x3041...0x3096).contains(value) || character == "ー"
    }

    private static func isKatakana(_ character: Character) -> Bool {
        guard let value = scalar(character) else { return false }
        return (0x30A1...0x30FA).contains(value) || character == "ー"
    }

    /// ひらがな・カタカナ・長音の文字か
    public static func isKana(_ character: Character) -> Bool {
        isHiragana(character) || isKatakana(character)
    }

    private static func isDigit(_ character: Character) -> Bool {
        guard let value = scalar(character) else { return false }
        return (0x30...0x39).contains(value) || (0xFF10...0xFF19).contains(value)
    }
}
