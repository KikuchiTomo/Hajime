import Foundation

/// 打とうとしたキーの並び(intended)から，打ったキーの並び(typed)が出る確率(R-02)．
///
/// 打ち間違いを直すかは，打ったとおりの読みと直した読みのどちらがもっともらしいかで決める．読みのもっともらしさだけを比べると，
/// 珍しい語を正しく打った文(このタイポは)が，よくある語(タイプ)に負ける．打ち間違いはまれにしか起きないので，その確率も掛けて比べる(ReadingCorrectionRule)．
///
/// 確率は 2 つの誤りの和:
/// - キーの打ち間違い: 抜け・余分・取り違え・入れ替えの種類ごとの重さ(Weights)で決める
/// - 綴りの覚え違い: 音の同じかなの書き分け(見ずらい)や，言い方のとおりの綴り(ゆう)．書く人は間違えたと思っていないので，打ち間違いよりずっと多い
public struct TypingErrorModel: Sendable {
    /// 打ち間違いの割合．値と出どころは DefaultSettings.typingErrorRates
    public struct Rates: Sendable, Equatable {
        /// 1 打あたりの，直されずに残った打ち間違いの割合(打ったとおりに打つ確率 1 - perKey の分)
        public var perKey: Double
        /// 母音・y・な行の前の「ん」(nn)を，n 1 つで打つ割合(金融を kinyuu)．子音の前の「ん」は n 1 つでよいので，同じつもりで打つ
        public var singleNasal: Double

        public init(perKey: Double, singleNasal: Double) {
            self.perKey = perKey
            self.singleNasal = singleNasal
        }
    }

    /// 打ち間違いの種類ごとの重さ(1 か所の打ち間違いが起きる確率の，打ったとおりに打つ確率に対する比の対数の符号を変えたもの．自然対数)．
    /// 直すのは，読みの言語モデルの点の差がこの重さを越えるとき(ReadingCorrectionRule)．値と決めた根拠は DefaultSettings.typingErrorWeights
    public struct Weights: Sendable, Equatable {
        /// 取り違え: 隣のキー / 離れたキー
        public var neighborSubstitution: Double
        public var substitution: Double
        /// 抜け(同じキーの続きを短く打ったものも 1 つの抜け)
        public var omission: Double
        /// 余分: 前後のキーかその隣のキー(同じキーを 2 度も) / 離れたキー
        public var neighborInsertion: Double
        public var insertion: Double
        /// 隣どうしの入れ替え
        public var transposition: Double

        public init(neighborSubstitution: Double, substitution: Double, omission: Double, neighborInsertion: Double, insertion: Double, transposition: Double) {
            self.neighborSubstitution = neighborSubstitution
            self.substitution = substitution
            self.omission = omission
            self.neighborInsertion = neighborInsertion
            self.insertion = insertion
            self.transposition = transposition
        }
    }

    private let rates: Rates
    private let weights: Weights
    private let spelling: SpellingHabits

    public init(rates: Rates = DefaultSettings.typingErrorRates, weights: Weights = DefaultSettings.typingErrorWeights,
                spelling: SpellingHabits = SpellingHabits()) {
        self.rates = rates
        self.weights = weights
        self.spelling = spelling
    }

    /// キーの打ち間違いで，intended を打とうとして typed になる確率の，typed をそのとおりに打つ確率に対する比の対数．2 か所より多く違うものは −∞
    public func logRatio(typed: String, intended: String) -> Double {
        let typedKeys = Array(typed), intendedKeys = Array(intended)
        return log(probability(of: typedKeys, from: intendedKeys)) - Double(typedKeys.count) * log(1 - rates.perKey)
    }

    /// typed が，intended の母音・y・な行の前の「ん」1 つを n 1 つで打ったものか(金融を kinyuu)．
    /// キーを間違えたというより，同じキーの並びを 2 とおりに読める形
    public static func isSingleNasal(typed: String, intended: String) -> Bool { dropsNasal(from: Array(intended), to: Array(typed)) }

    /// 綴りの覚え違い．typedReading と intendedReading は，それぞれのひらがなの読み
    public func habit(typedReading: String, intendedReading: String) -> SpellingHabits.Habit {
        spelling.habit(of: Array(typedReading), for: Array(intendedReading))
    }

    private func probability(of typed: [Character], from intended: [Character]) -> Double {
        let single = singleSlip(from: intended, to: typed)
        if single > 0 { return single }
        // 2 か所の打ち間違い．前のほうの誤りは，2 つの並びが違い始めるところにある．それを起こした形から，残りの 1 か所で typed になるものを足す
        return intermediates(from: intended, to: typed).reduce(0) { sum, middle in
            let second = singleSlip(from: middle, to: typed)
            return second > 0 ? sum + second * singleSlip(from: intended, to: middle) : sum
        }
    }

    /// 1 か所の打ち間違いで intended が typed になる確率(打ったとおりに打つ確率に対する比)
    private func singleSlip(from intended: [Character], to typed: [Character]) -> Double {
        guard intended != typed else { return 0 }
        if Self.dropsNasal(from: intended, to: typed) { return rates.singleNasal }
        if let run = shortenedRun(from: intended, to: typed) { return exp(-weights.omission) * Double(run) }
        guard abs(intended.count - typed.count) <= 1 else { return 0 }
        let prefix = zip(intended, typed).prefix { $0 == $1 }.count
        let suffix = zip(intended.reversed(), typed.reversed()).prefix { $0 == $1 }.count
        switch typed.count - intended.count {
        case 0:
            if prefix + suffix == typed.count - 1 {
                return exp(-(KeyAdjacency.areNeighbors(typed[prefix], intended[prefix]) ? weights.neighborSubstitution : weights.substitution))
            }
            guard prefix + suffix == typed.count - 2, typed[prefix] == intended[prefix + 1], typed[prefix + 1] == intended[prefix] else { return 0 }
            return exp(-weights.transposition)
        case -1:
            // 同じキーが続くところは，どれを抜かしても同じ並びになる
            guard prefix + suffix >= typed.count else { return 0 }
            return exp(-weights.omission) * Double(prefix + suffix - typed.count + 1)
        default:
            guard prefix + suffix >= intended.count else { return 0 }
            return (intended.count - suffix...prefix).reduce(0) { sum, index in
                let around = [index > 0 ? typed[index - 1] : nil, index + 1 < typed.count ? typed[index + 1] : nil].compactMap { $0 }
                let near = around.contains(typed[index]) || around.contains { KeyAdjacency.areNeighbors($0, typed[index]) }
                return sum + exp(-(near ? weights.neighborInsertion : weights.insertion))
            }
        }
    }

    /// typed が，intended の母音・y・な行の前の「ん」1 つ(nn，な行の前は nnn)を，n 1 つで打ったものか
    private static func dropsNasal(from intended: [Character], to typed: [Character]) -> Bool {
        let missing = intended.count - typed.count
        guard missing == 1 || missing == 2 else { return false }
        let prefix = zip(intended, typed).prefix { $0 == $1 }.count
        // 違い始めるところの前まで n が 1 つあり，そこから missing 個の n が抜けて，母音か y が続く
        guard prefix > 0, intended[prefix - 1] == "n", prefix < 2 || intended[prefix - 2] != "n", prefix + missing < intended.count,
              intended[prefix..<(prefix + missing)].allSatisfy({ $0 == "n" }), "aiueoy".contains(intended[prefix + missing]) else { return false }
        return intended[(prefix + missing)...] == typed[prefix...]
    }

    /// 同じキーを続けて打つところ(こんにちは の nnn)を，回数だけ少なく打った並びなら，打とうとした回数．
    /// 続けて打つ回数の間違いは 1 つの誤りで，1 回足りないのも 2 回足りないのも同じくらい起きる(1 打ずつ別々に抜けるのではない)．
    /// Web の文 4,236 万行では，「ん」+ な行の打ち損じのうち，n が 2 回足りない形(こにちは・そなこと)が 35，1 回足りない形(こんいちは)が 12 だった
    private func shortenedRun(from intended: [Character], to typed: [Character]) -> Int? {
        let missing = intended.count - typed.count
        guard missing >= 1 else { return nil }
        let prefix = zip(intended, typed).prefix { $0 == $1 }.count
        let suffix = zip(intended.reversed(), typed.reversed()).prefix { $0 == $1 }.count
        guard prefix > 0, prefix + suffix >= typed.count else { return nil }
        // 違い始めるところの前のキーが，抜けたキーと同じ
        let key = intended[prefix - 1]
        guard intended[prefix..<(prefix + missing)].allSatisfy({ $0 == key }) else { return nil }
        let start = intended[..<prefix].lastIndex { $0 != key }.map { $0 + 1 } ?? 0
        let end = intended[prefix...].firstIndex { $0 != key } ?? intended.count
        return end - start
    }

    /// intended の，typed と違い始めるところの近くを 1 か所だけ打ち間違えた形
    private func intermediates(from intended: [Character], to typed: [Character]) -> Set<[Character]> {
        guard abs(intended.count - typed.count) <= 2 else { return [] }
        let prefix = zip(intended, typed).prefix { $0 == $1 }.count
        let letters = Set(typed[max(0, prefix - 1)..<min(typed.count, prefix + 3)])
        var result: Set<[Character]> = []
        for index in max(0, prefix - 1)...min(intended.count, prefix + 1) {
            let head = Array(intended[..<index]), tail = Array(intended[index...])
            for letter in letters { result.insert(head + [letter] + tail) }
            guard let current = tail.first else { continue }
            result.insert(head + tail.dropFirst())
            for letter in letters where letter != current { result.insert(head + [letter] + tail.dropFirst()) }
            if tail.count > 1 { result.insert(head + [tail[1], current] + tail.dropFirst(2)) }
        }
        result.remove(intended)
        return result
    }
}

/// 綴りの覚え違い(見ずらい・とうり・そうゆう)が起きる割合．かな 1 字の違いだけを見る
public struct SpellingHabits: Sendable {
    /// 覚え違いの種類ごとの割合．値と数え方は DefaultSettings.spellingHabitRates
    public struct Rates: Sendable, Equatable {
        /// づ・ぢ を ず・じ と書く(気ずく)
        public var duAsZu: Double
        /// 「づらい」の づ を ず と書く(見ずらい)．ほかの語の づ よりずっと多い
        public var duraiAsZurai: Double
        /// ず・じ を づ・ぢ と書く(うなづく)
        public var zuAsDu: Double
        /// 助詞の は を わ と書く(こんにちわ)
        public var haAsWa: Double
        /// お段の長音の お を う と書く(とうり)
        public var longOAsU: Double
        /// 「という」「そういう」の い を ゆ と書く(そうゆう)
        public var iuAsYuu: Double
        /// 言った・言って・言わない などの い を ゆ と書く(ゆった)
        public var itteAsYutte: Double
        /// よくある読み違い(Misreadings の一覧．ふいんき・しゅみれーしょん)
        public var misreading: Double

        public init(duAsZu: Double, duraiAsZurai: Double, zuAsDu: Double, haAsWa: Double, longOAsU: Double, iuAsYuu: Double, itteAsYutte: Double, misreading: Double) {
            self.duAsZu = duAsZu
            self.duraiAsZurai = duraiAsZurai
            self.itteAsYutte = itteAsYutte
            self.misreading = misreading
            self.zuAsDu = zuAsDu
            self.haAsWa = haAsWa
            self.longOAsU = longOAsU
            self.iuAsYuu = iuAsYuu
        }
    }

    private let rates: Rates

    public init(rates: Rates = DefaultSettings.spellingHabitRates) {
        self.rates = rates
    }

    /// 覚え違いの割合
    public struct Habit: Sendable, Equatable {
        public var rate: Double

        public init(rate: Double) { self.rate = rate }

        /// 直した読みが本当に打とうとしたものである比(確率 / (1 - 確率))．gain は，直した読みと打った読みの，言語モデルの点の差．
        /// 言語モデルは，覚え違いの綴りも混じった文で学習しているので，打った綴りの点には，覚え違いで書かれた分がすでに入っている．
        /// そこで「正しい綴りの確率 × 覚え違いの割合 / 打った綴りの確率」は，打った綴りのうち覚え違いで書かれたものの割合そのものになる
        public func odds(gain: Double) -> Double {
            guard rate > 0 else { return 0 }
            let share = min(rate * exp(min(gain, 50)), 1 - DefaultSettings.minimumHonestShare)
            return share / (1 - share)
        }
    }

    /// intended(正しい読み)を typed(打った読み)と覚えている割合．当てはまる種類が無ければ 0
    func habit(of typed: [Character], for intended: [Character]) -> Habit {
        let rate = rate(of: typed, for: intended)
        return Habit(rate: rate > 0 ? rate : isMisreading(typed, of: intended) ? rates.misreading : 0)
    }

    /// typed が，intended の中の語 1 つをよくある読み違いに替えたものか
    private func isMisreading(_ typed: [Character], of intended: [Character]) -> Bool {
        for entry in Misreadings.entries {
            let wrong: [Character] = Array(entry.reading), right: [Character] = Array(entry.correctReading)
            guard wrong != right, typed.count >= wrong.count, typed.count - wrong.count == intended.count - right.count else { continue }
            for start in 0...(typed.count - wrong.count) where Self.replaces(wrong, with: right, at: start, typed: typed, intended: intended) { return true }
        }
        return false
    }

    /// typed の start からの wrong を right に替えると，intended になるか(macOS のコンパイラーが 1 つの式では型を決めきれないので，分けて比べる)
    private static func replaces(_ wrong: [Character], with right: [Character], at start: Int, typed: [Character], intended: [Character]) -> Bool {
        guard typed[start...].starts(with: wrong), intended[start...].starts(with: right) else { return false }
        guard typed[..<start] == intended[..<start] else { return false }
        return typed[(start + wrong.count)...] == intended[(start + right.count)...]
    }

    private func rate(of typed: [Character], for intended: [Character]) -> Double {
        guard typed.count == intended.count, let index = zip(intended, typed).enumerated().first(where: { $0.element.0 != $0.element.1 })?.offset,
              intended[(index + 1)...] == typed[(index + 1)...] else { return 0 }
        let previous = index > 0 ? intended[index - 1] : nil, next = index + 1 < intended.count ? intended[index + 1] : nil
        switch (intended[index], typed[index]) {
        case ("づ", "ず") where previous != nil && next == "ら": return rates.duraiAsZurai
        case ("づ", "ず"), ("ぢ", "じ"): return rates.duAsZu
        case ("ず", "づ"), ("じ", "ぢ"): return rates.zuAsDu
        case ("は", "わ"): return rates.haAsWa
        // 伸ばす音のあとに「ー」は来ないので，「ー」が続く「う」は次の語の頭(この｜ウーバー)
        case ("お", "う"): return previous.map(Self.oRow.contains) == true && next != "ー" ? rates.longOAsU : 0
        case ("い", "ゆ"): return next.map(Self.afterIu.contains) == true ? (next == "う" ? rates.iuAsYuu : rates.itteAsYutte) : 0
        default: return 0
        }
    }

    private static let oRow = Set("おこそとのほもよろごぞどぼぽょ")
    /// 言う の活用で「い」のあとに来るかな(言う・言った・言わない・言える・言おう)
    private static let afterIu = Set("うっわえお")
}
