/// 「nn」のあとの母音・y を，「ん」+な行(にゃ行)のつもりで打った入力の読み替え(konnichiha → こんにちは，minna → みんな)．
///
/// 「nn」は必ず「ん」で，あとの母音は母音のまま読む(Composition)．な行のつもりなら n を 3 つ打つのが標準の綴りだが，
/// 2 つしか打たない人は多い．打ったとおりの読みは変えず，読み替えた読みを補正の提案として示す(ReadingCorrector)．
/// 反対に，「ん」のつもりで n を 1 つだけ打った入力(konya → こんや，genin → げんいん)も，同じように読み替えを示す．
/// 打ったとおりの読み(こにゃ，げにん)が標準で，読み替えは提案だけにする．
/// 読み替えるかどうかは，読みを変換したときのもっともらしさ(Zenzai を使わない軽い変換の点数)の差で決める．
/// 言語モデル(Zenzai)が無くても求められるので，どの構成でも同じ提案が出る
public enum NasalRereading {
    public struct Result: Sendable, Equatable {
        /// 読み替えたキーの並び(「nn」を「nnn」にしたもの)
        public var keys: String
        /// 読み替えた読み(ひらがな)
        public var reading: String
        /// 打ったとおりの読みより，変換のもっともらしさがいくつ上がるか
        public var gain: Double
        /// 1 つだけの n を「ん」に読み替えたところを含むか
        public var addsSingleNasal: Bool

        public init(keys: String, reading: String, gain: Double, addsSingleNasal: Bool = false) {
            self.keys = keys
            self.reading = reading
            self.gain = gain
            self.addsSingleNasal = addsSingleNasal
        }

        /// 「もしかして」と示せるだけ，打ったとおりの読みよりもっともらしいか
        public var isWorthSuggesting: Bool {
            gain >= (addsSingleNasal ? DefaultSettings.singleNasalSuggestionGain : DefaultSettings.nasalRereadingSuggestionGain)
        }
    }

    /// n がちょうど 2 つ続いたあとに母音か y が来るところと，母音のあとに n が 1 つだけあって母音か y が続くところ．
    /// 返すのは母音・y の位置(n を 1 つ足す位置)．1 つだけの n のあとの母音(な行)はどの文にもあるので，短い入力
    /// (DefaultSettings.maximumSingleNasalKeys 以下)だけにする．長い入力では y(にゃ行)だけを試す
    public static func positions(in keys: String) -> [Int] {
        let characters = Array(keys)
        var found: [Int] = []
        var run = 0
        for (index, character) in characters.enumerated() {
            if character == "n" {
                run += 1
                continue
            }
            let followsVowel = index >= 2 && KeyEditSearch.vowels.contains(characters[index - 2])
            let allowsSingle = followsVowel && (character == "y" || characters.count <= DefaultSettings.maximumSingleNasalKeys)
            if run == 2 || (run == 1 && allowsSingle), KeyEditSearch.vowels.contains(character) || character == "y" { found.append(index) }
            run = 0
        }
        return found
    }

    /// 位置(positions の値)が，1 つだけの n のあとの y(nya・nyu・nyo・nye)か．
    /// n のあとの母音(na・ni・nu・ne・no)はいつも な行で，ん+母音 とは読めない．2 通りに読めるのは「ny」だけ(こにゃ・こんや)
    public static func isSingleNasalBeforeY(position: Int, in keys: String) -> Bool {
        let characters = Array(keys)
        guard position >= 2, position < characters.count else { return false }
        return characters[position] == "y" && characters[position - 2] != "n"
    }

    /// 読み替えられるところがあるか
    public static func isPossible(in keys: String) -> Bool {
        !positions(in: keys).isEmpty
    }

    /// いちばんもっともらしい読み替え．読み替えるところごとに，もっともらしさが minimumGain 以上上がるものだけを残す．無ければ nil．
    /// 読み替えられるところが複数あれば組み合わせをすべて試す(zenninni → ぜんいんに は後ろだけを読み替える)．
    /// 試すのは末尾から maximumPositions か所まで(変換の回数を抑える)．isAllowed で試すところ(母音・y の位置)を絞れる
    public static func reread(
        keys: String,
        minimumGain: Double,
        maximumPositions: Int = DefaultSettings.maximumNasalRereadingPositions,
        isAllowed: (Int) -> Bool = { _ in true },
        plausibility: (String) -> Double
    ) -> Result? {
        let positions = Array(positions(in: keys).filter(isAllowed).suffix(maximumPositions))
        guard !positions.isEmpty else { return nil }
        let characters = Array(keys)
        /// 1 つだけの n を読み替えるところか(positions の番号)．な行の語はどの文にもあるので，もっともらしさの差を大きく求める
        func isSingle(_ bit: Int) -> Bool { positions[bit] < 2 || characters[positions[bit] - 2] != "n" }
        func requiredGain(_ bit: Int) -> Double { isSingle(bit) ? max(minimumGain, DefaultSettings.singleNasalCandidateGain) : minimumGain }
        var scores: [Int: (keys: String, reading: String, score: Double)?] = [:]
        /// 読み替えるところの組(positions の番号のビット)の読みと点数．かなにならない並びは nil
        func variant(_ mask: Int) -> (keys: String, reading: String, score: Double)? {
            if let known = scores[mask] { return known }
            var edited = characters
            for (bit, position) in positions.enumerated().reversed() where mask & (1 << bit) != 0 {
                edited.insert("n", at: position)
            }
            let editedKeys = String(edited)
            // かなにならない英字が残る並び(pythonno → pyてょんお)は読み替えない(英単語のあとの「の」を提案にしない)
            let result = KeyEditSearch.reading(of: editedKeys).map { (editedKeys, $0, KeyEditSearch.finite(plausibility($0))) }
            scores[mask] = result
            return result
        }
        guard let typed = variant(0) else { return nil }
        // いちばん点数の高い組．同じ点数なら読み替えるところの少ない方
        var best = 0
        for mask in 1..<(1 << positions.count) {
            guard let candidate = variant(mask), let current = variant(best) else { continue }
            if candidate.score > current.score || (candidate.score == current.score && mask.nonzeroBitCount < best.nonzeroBitCount) { best = mask }
        }
        // 読み替えても minimumGain 以上は上がらないところを，上がり方の小さい順に戻す
        while best != 0, let current = variant(best) {
            let weakest = positions.indices.filter { best & (1 << $0) != 0 }
                .compactMap { bit in variant(best & ~(1 << bit)).map { (bit: bit, gain: current.score - $0.score) } }
                .min { $0.gain - requiredGain($0.bit) < $1.gain - requiredGain($1.bit) }
            guard let weakest, weakest.gain < requiredGain(weakest.bit) else { break }
            best &= ~(1 << weakest.bit)
        }
        guard best != 0, let chosen = variant(best), chosen.score - typed.score >= minimumGain else { return nil }
        return Result(keys: chosen.keys, reading: chosen.reading, gain: chosen.score - typed.score,
                      addsSingleNasal: positions.indices.contains { best & (1 << $0) != 0 && isSingle($0) })
    }
}

extension NasalRereading.Result: CustomStringConvertible, CustomDebugStringConvertible {
    // 打ったキーと読みは入力内容なので，ログには長さと点数だけを出す
    public var description: String { "NasalRereading.Result(keysLength: \(keys.count), readingLength: \(reading.count), gain: \(gain))" }
    public var debugDescription: String { description }
}
