/// 文全体の候補を，AI モデルの点数・言語モデルの点数・探索の値を足した点数で並べる規則(合議を広げたもの．ADR 0016 の案 2)．
///
/// - 比べる候補は，今の第 1 候補(メインのモデルの結果)，読みにそろえた別のモデルの候補，言語モデルを使わない変換(探索)の文全体の候補の上位
/// - 点数は，モデルごとの対数確率 log P(表記, 出力の終わり | 読み, 文脈)，言語モデルの文の点数，探索の値に重みをかけて足したもの．
///   1 つのモデルの点数だけで選び直しても第 1 候補は良くならないので，出どころの違う点数を足す
/// - モデルの数は重みの数で決まる(今は 2 つ．モデルを 1 つにするときは，重みを 1 つにする)
/// - 探索の候補に無い表記(モデルだけが出した文)は探索の値が無いので，探索の候補の値のいちばん低い値で埋め，決めた値(missing)を足す
/// - 文全体の候補を学習した重みで選び直したとき(SentenceRanking)は，探索の値の代わりに，選び直しに使った点数(learned)を足せる．
///   探索の値は選び直した順に割り当て直したもので，選び直しの点数の差は残っていないため
/// - どれかのモデルで採点できなかった候補は並べない(採点の上限に入らなかった候補を，点数の無いまま選ばない)
public enum CombinedSelection {
    /// 候補 1 つの点数
    public struct Entry: Sendable, Equatable {
        /// モデルごとの対数確率(重みと同じ順)．採点できなければ nil
        public var models: [Double?]
        /// 言語モデルの文の点数
        public var table: Double
        /// 探索の値．探索の候補に無ければ nil
        public var search: Double?
        /// 文全体の候補を選び直すときに，学習した重みで求めた点数．選び直していないか，探索の候補に無ければ nil
        public var learned: Double?
        /// 利用者が前に直した語を含む候補に足す点数(直した変換の記録．R-33)．重みはかけず，そのまま足す．無ければ 0
        public var preference: Double
        /// 候補の語をその読みで読む割合の点(ReadingShares)．0 以下
        public var readingShare: Double

        public init(models: [Double?], table: Double, search: Double?, learned: Double? = nil, preference: Double = 0, readingShare: Double = 0) {
            self.models = models
            self.table = table
            self.search = search
            self.learned = learned
            self.preference = preference
            self.readingShare = readingShare
        }
    }

    /// 点数にかける重み
    public struct Weights: Sendable, Equatable {
        /// モデルごとの重み．この数だけのモデルで採点する
        public var models: [Double]
        public var table: Double
        public var search: Double
        /// 学習した重みで求めた点数の重み
        public var learned: Double
        /// 探索の候補に無い表記に足す値
        public var missing: Double

        public init(models: [Double], table: Double, search: Double, learned: Double = 0, missing: Double) {
            self.models = models
            self.table = table
            self.search = search
            self.learned = learned
            self.missing = missing
        }
    }

    /// 候補ごとの足した点数(大きいほどよい)．どれかのモデルの点数が無い候補と，点数が数でない候補は nil
    public static func totals(_ entries: [Entry], weights: Weights) -> [Double?] {
        // 探索の値の無い候補を埋める値．探索の候補が 1 つも無ければ 0(どの候補にも同じ値が入るので，並びには効かない)
        let floor = entries.compactMap(\.search).min() ?? 0
        let learnedFloor = entries.compactMap(\.learned).min() ?? 0
        return entries.map { entry in
            var total = weights.table * entry.table + weights.search * (entry.search ?? floor) + (entry.search == nil ? weights.missing : 0)
            total += weights.learned * (entry.learned ?? learnedFloor) + entry.preference
            // log P(表記) に当たる点に log P(読み | 表記) を足すので，重みはかけない
            total += entry.readingShare
            for (index, weight) in weights.models.enumerated() {
                guard index < entry.models.count, let score = entry.models[index] else { return nil }
                total += weight * score
            }
            return total.isFinite ? total : nil
        }
    }

    /// 足した点数の高い順の，候補の番号．点数の無い候補は入れない．点数が同じなら元の順を保つ(求め直すたびに順が揺れないように)
    public static func order(_ entries: [Entry], weights: Weights) -> [Int] {
        totals(entries, weights: weights).enumerated()
            .compactMap { index, total in total.map { (index, $0) } }
            .sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0 < $1.0 }
            .map(\.0)
    }

    /// 学習した点を足した重み(learned)で並べた 1 番目が，今の重み(base)で並べた 1 番目より漢字の多い表記のときだけ，learned の並びを使う．
    /// そうでなければ base の並び．学習した点は，漢字にする向きの直しには効くが，かなと漢字の書き分けを逆に壊すことがあったため
    /// (開発用の文で，漢字が増える直しは 直った 14 / 壊れた 1 など，増えない直しは 壊れる方が多かった)
    public static func order(_ entries: [Entry], texts: [String], base: Weights, learned: Weights) -> [Int] {
        let byBase = order(entries, weights: base)
        let byLearned = order(entries, weights: learned)
        guard let first = byBase.first, let challenger = byLearned.first, kanjiCount(texts[challenger]) > kanjiCount(texts[first]) else { return byBase }
        return byLearned
    }

    /// 表記の中の漢字(U+4E00〜U+9FFF)の数
    public static func kanjiCount(_ text: String) -> Int {
        text.unicodeScalars.filter { (0x4E00...0x9FFF).contains($0.value) }.count
    }
}
