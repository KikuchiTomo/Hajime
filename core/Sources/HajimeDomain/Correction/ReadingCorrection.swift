import Foundation

/// 打ち間違いを直した読みの候補．keys は直したあとのキーの並び，reading はそのかな．
/// score は言語モデルの対数確率から直した手間(cost)を引いたもので，大きいほどよい
public struct ReadingCorrection: Sendable, Equatable {
    public var keys: String
    public var reading: String
    public var score: Double
    public var cost: Double
    /// 左の文脈(入力位置の前の文)を使わずに求めた score．無ければ nil．
    /// 前の行に直らないまま確定した同じ誤りがあると，それを手がかりに直さなくなる．文脈なしなら直すときは「もしかして」で示すのに使う
    public var contextFreeScore: Double?

    /// 手の置き場所のずれ(HandShift)を戻して見つけた候補なら，手がずれたまま keys を打とうとしたときに打たれる並び(HandShift.typed)
    public var shiftedKeys: String?

    /// この読みのところで文や節が終わる確率の対数(言語モデルが，次に句読点を予測する確率)．求めていなければ nil．
    /// 打鍵が止まったところは文や節の終わりのことが多いので，終われない読み(教えてくださいい)は打ち間違いらしい
    public var endScore: Double?

    public init(keys: String, reading: String, score: Double, cost: Double) {
        self.keys = keys
        self.reading = reading
        self.score = score
        self.cost = cost
    }

    /// 打ったまま(直していない)か
    public var isUnchanged: Bool { cost == 0 }

    /// 読みそのもののもっともらしさ(言語モデルの対数確率)．score は探すときの手間を引いてあるので，足し戻す
    public var languageModelScore: Double { score + cost }
}

/// 日本語の打ち間違い(「ようですね」→「よいですね」)を直すかどうかの判定．
///
/// 打ったとおりの読みと，直した読みのそれぞれが，本当に打とうとしたものである確率を比べる．
/// 直した読みの確率は，読みのもっともらしさ(言語モデル)に，その打ち間違いが起きる確率(TypingErrorModel)を掛けたもの．
/// - 1 つの直した読みの確率が十分に高いときだけ，自動で直す
/// - 直した読みの確率の合計が高ければ(直し先が割れていても)，いちばん高いものを示すだけにする
/// 打ったままの読みがこちらの読みと違うときは，比べる相手が違うので直さない．
/// 「nn」のあとの母音を「ん+な行」や「な行」に読み替える候補(kannei → かんねい，minna → みな)は，どれほどもっともらしくても直さず，示すだけにする．
/// 「nn」は必ず「ん」で，標準のローマ字のとおりに打った読み(かんえい)を勝手に差し替えないため
public struct ReadingCorrectionRule: Sendable {
    /// 直すか，示すだけか
    public enum Decision: Sendable, Equatable {
        case apply(ReadingCorrection)
        case suggest(ReadingCorrection)

        public var correction: ReadingCorrection {
            switch self {
            case .apply(let correction), .suggest(let correction): correction
            }
        }
    }

    public var level: TypoCorrectionLevel
    /// 直す基準
    public var sensitivity: CorrectionSensitivity
    /// 直すほど確かでないとき，示すか
    public var suggests: Bool
    private let errors = TypingErrorModel()

    public init(level: TypoCorrectionLevel, sensitivity: CorrectionSensitivity = .standard, suggests: Bool = true) {
        self.level = level
        self.sensitivity = sensitivity
        self.suggests = suggests
    }

    /// 直すならその候補を返す．reading はこちらで組み立てた読み(ひらがな)
    public func correction(among candidates: [ReadingCorrection], reading: String, typedKeys: String? = nil) -> ReadingCorrection? {
        guard case .apply(let correction) = decision(among: candidates, reading: reading, typedKeys: typedKeys) else { return nil }
        return correction
    }

    /// 直すか，示すだけか，何もしないか
    /// - Parameters:
    ///   - typedKeys: 打ったままのキー．無ければ候補の中の打ったままの並びを使う
    ///   - dictionary: 読みを辞書で変換したときのもっともらしさ(対数)．表示の変換と同じ辞書で求める．
    ///     言語モデルは，あまり見たことの無い語(マージ)の読みを低く見すぎることがある．辞書での見立ても合わせて確かめる
    public func decision(among candidates: [ReadingCorrection], reading: String, typedKeys: String? = nil,
                         dictionary: ((String) -> Double)? = nil) -> Decision? {
        // 候補には，重なりを 1 回にした並びなどを打ったままとみて求めたものも混じるので，キーでも確かめる
        let typed = candidates.first { $0.isUnchanged && (typedKeys == nil || $0.keys == typedKeys) }
        guard level == .standard, let keys = typedKeys ?? typed?.keys else { return nil }
        let typedReading = KanaWidth.katakana(from: reading)
        if let typed, typed.reading != typedReading { return nil }
        // 打ったままの読みを言語モデルが読めない(かなにならない英字が残る)ときは，候補の最後と同じとみなす
        guard let base = typed?.languageModelScore ?? candidates.map(\.languageModelScore).min() else { return nil }
        // 同じ読みになる打ち方(kitte・kixtute)は，どれを打とうとしたのでもよいので，打ち間違いの確率を足し合わせる
        var evidence: [String: Evidence] = [:]
        var seen: Set<[String]> = []
        for candidate in candidates where candidate.reading != typedReading && seen.insert([candidate.keys, candidate.shiftedKeys ?? ""]).inserted {
            let slip = exp(logErrorRatio(of: candidate, typedKeys: keys, reading: reading))
            if var known = evidence[candidate.reading] {
                known.slip += slip
                if slip > known.largestSlip { (known.largestSlip, known.correction) = (slip, candidate) }
                evidence[candidate.reading] = known
            } else {
                let habit = candidate.shiftedKeys == nil
                    ? errors.habit(typedReading: reading, intendedReading: KanaWidth.hiragana(from: candidate.reading)) : .init(rate: 0)
                evidence[candidate.reading] = Evidence(correction: candidate, slip: slip, largestSlip: slip, habit: habit, gain: candidate.languageModelScore - base,
                                                       endGain: Self.endGain(of: candidate, over: typed))
            }
        }
        // 打ったとおりの読みを 1 としたときの比
        let ways = evidence.values.map { (evidence: $0, odds: $0.odds(gain: $0.gain)) }.filter { $0.odds > 0 }
        let corrected = ways.reduce(0) { $0 + $1.odds }
        guard let chosen = ways.max(by: { ($0.odds, $1.evidence.correction.keys) < ($1.odds, $0.evidence.correction.keys) }) else { return nil }
        let thresholds = sensitivity.thresholds
        if corrected / (1 + corrected) >= thresholds.suggest {
            let support = dictionarySupport(for: ways, reading: reading, by: dictionary)
            // 覚え違いは，書く人が間違えたと思っていないので，勝手に直さずに示す
            // n 1 つで打った「ん」は，同じキーの 2 とおりの読み方の選び直しで，キーを勝手に変えるわけではないので，低めの境目で直す
            let apply = TypingErrorModel.isSingleNasal(typed: keys, intended: chosen.evidence.correction.keys) ? thresholds.applyNasal : thresholds.apply
            if chosen.odds / (1 + corrected) >= apply, support >= thresholds.applySupport, !chosen.evidence.isMostlyHabit,
               !KeyEditSearch.rereadsNasal(typed: keys, corrected: chosen.evidence.correction.keys) {
                return .apply(chosen.evidence.correction)
            }
            if suggests, support >= thresholds.suggestSupport { return .suggest(chosen.evidence.correction) }
        }
        // 左の文脈を使うと直さないが，使わなければ直すか示すもの．前の行に直らないまま確定した同じ誤りに引きずられていることがあるので，
        // 自動では直さず「もしかして」で示す(わざとそう書いているなら，そのまま打ち続けられる)
        if suggests, let contextFree = contextFreeDecision(among: candidates, reading: reading, typedKeys: typedKeys, dictionary: dictionary),
            let original = candidates.first(where: { $0.keys == contextFree.correction.keys }) {
            return .suggest(original)
        }
        return nil
    }

    /// 1 つの直した読みについての手がかり
    private struct Evidence {
        /// その読みになる打ち方のうち，いちばん起きやすい打ち間違いのもの
        var correction: ReadingCorrection
        /// キーの打ち間違いの確率の比(打ち方ごとの和)
        var slip: Double
        var largestSlip: Double
        var habit: SpellingHabits.Habit
        /// 言語モデルの点の，打ったとおりの読みとの差
        var gain: Double
        /// 文や節の終わりらしさの差．打ち間違いのときだけ使う(覚え違いは同じ語の書き分けなので，終わりらしさは変わらない)
        var endGain: Double

        /// 読みのもっともらしさの差が gain のときの，打ったとおりの読みを 1 とした比
        func odds(gain: Double) -> Double { (slip > 0 ? slip * exp(min(gain + endGain, 100)) : 0) + habit.odds(gain: gain) }
        /// 打ち間違いより，覚え違いで起きたとみるほうが自然か．読みのもっともらしさはどちらでも同じなので，起きやすさだけで比べる
        var isMostlyHabit: Bool { habit.rate > slip }
    }

    /// 打鍵が止まったところとしての起きやすさの，打ったとおりの読みとの差(対数)．
    /// 文や節の途中でも止まるので，止まる確率は「途中でも止まる割合 + 終わりの確率」とみる．どちらかを求めていなければ 0
    private static func endGain(of candidate: ReadingCorrection, over typed: ReadingCorrection?) -> Double {
        guard let end = candidate.endScore, let typedEnd = typed?.endScore else { return 0 }
        func stop(_ score: Double) -> Double { log(DefaultSettings.pauseInsideClause + (1 - DefaultSettings.pauseInsideClause) * exp(score)) }
        return stop(end) - stop(typedEnd)
    }

    /// 辞書での見立ても合わせた，直した読みの確率の合計．直した読みごとの比を，言語モデルと辞書の差のうち小さいほうで求め直す
    private func dictionarySupport(for ways: [(evidence: Evidence, odds: Double)], reading: String, by dictionary: ((String) -> Double)?) -> Double {
        guard let dictionary else { return 1 }
        let typed = dictionary(reading)
        let corrected = ways.reduce(0) { sum, way in
            // 見込みの無い読みは，辞書で求め直しても増えないので調べない．
            // 覚え違いは，その綴りの語が辞書にも載っている(見ずらい)ので，辞書の点は打ったとおりで合っている手がかりにならない
            guard way.odds > DefaultSettings.negligibleCorrectionOdds, way.evidence.habit.rate == 0 else { return sum + way.odds }
            let value = dictionary(KanaWidth.hiragana(from: way.evidence.correction.reading))
            // どちらの読みも辞書で変換できなければ，辞書は手がかりにならない
            guard typed.isFinite || value.isFinite else { return sum + way.odds }
            return sum + way.evidence.odds(gain: min(way.evidence.gain, KeyEditSearch.finite(value) - KeyEditSearch.finite(typed)))
        }
        return corrected / (1 + corrected)
    }

    /// キーの打ち間違い(手のずれを含む)で，直した並びが打った並びになる確率の比の対数
    private func logErrorRatio(of candidate: ReadingCorrection, typedKeys: String, reading: String) -> Double {
        guard let shifted = candidate.shiftedKeys else { return errors.logRatio(typed: typedKeys, intended: candidate.keys) }
        // 手のずれは，並びのどこかで 1 回起きる誤りとみなす．ずれたまま打つと打った並びになるなら，ほかに誤りは無い
        let shift = log(DefaultSettings.typingErrorRates.perKey)
        return shifted == typedKeys ? shift : shift + errors.logRatio(typed: typedKeys, intended: shifted)
    }

    /// 左の文脈を使わない点数(contextFreeScore)で決め直したもの．その点数が無い候補は除く
    private func contextFreeDecision(among candidates: [ReadingCorrection], reading: String, typedKeys: String?,
                                     dictionary: ((String) -> Double)?) -> Decision? {
        let free = candidates.compactMap { candidate -> ReadingCorrection? in
            guard let score = candidate.contextFreeScore else { return nil }
            var copy = candidate
            copy.score = score
            copy.contextFreeScore = nil
            return copy
        }
        guard free.contains(where: \.isUnchanged), free.contains(where: { !$0.isUnchanged }) else { return nil }
        return decision(among: free, reading: reading, typedKeys: typedKeys, dictionary: dictionary)
    }

    /// 同じキーを続けて打った箇所を 1 回にしたキーの並び．母音の重なり(「oo」)と，3 回以上の重なりだけを試す．
    /// 子音の 2 回(「tt」→「っ」)と「nn」(→「ん」)は正しい打ち方なので試さない
    public static func repeatedKeyVariants(of keys: String) -> [String] {
        let characters = Array(keys)
        var variants: [String] = []
        for index in characters.indices.dropFirst() where characters[index] == characters[index - 1] {
            let character = characters[index]
            let tripled = index >= 2 && characters[index - 2] == character
            guard "aiueo".contains(character) || (tripled && character != "n") else { continue }
            // 3 回以上の重なりは，最後の 1 回だけを除く(同じ並びを何度も試さない)
            if index + 1 < characters.count, characters[index + 1] == character { continue }
            var edited = characters
            edited.remove(at: index)
            variants.append(String(edited))
            if variants.count == DefaultSettings.maximumRepeatedKeyVariants { break }
        }
        return variants
    }
}

extension ReadingCorrection: CustomStringConvertible, CustomDebugStringConvertible {
    // 打ったキーと読みは入力内容なので，ログには長さと点数だけを出す
    public var description: String { "ReadingCorrection(keysLength: \(keys.count), readingLength: \(reading.count), score: \(score))" }
    public var debugDescription: String { description }
}
