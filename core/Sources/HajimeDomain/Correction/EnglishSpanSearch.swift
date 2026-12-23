/// 打ったキーの並びから，英字のまま入れる部分を探す(R-02)．記号で分けた 1 つの部分(Composition.finishedRegions)ごとに使う．
///
/// ローマ字として読めずに英字が残るところ(「chezもい」の c・h・e・z)は，英語の辞書に無い名前を打ったか，日本語を打ち間違えたかのどちらかである．
/// 英字のまま入れる範囲のとり方ごとに，前後を日本語として読んだもっともらしさと，英字のまま入れる手間を足して比べ，いちばんよいものを選ぶ．
/// 1 か所の打ち間違いとみなすほうがもっともらしいとき(「tabemsu」→ 食べます)は，何も選ばない
public struct EnglishSpanSearch {
    /// 英字のまま入れる部分
    public struct Span: Sendable, Equatable {
        /// 打ったキーの範囲
        public var keys: Range<Int>
        public var kind: Kind

        public init(keys: Range<Int>, kind: Kind) {
            self.keys = keys
            self.kind = kind
        }
    }

    public enum Kind: Sendable, Equatable {
        /// 英語の語の辞書の語(「usb」)
        case term
        /// 英語の辞書の語(「screen」)
        case word
        /// 英語の辞書の語をつないだもの(「deepseek」の deep + seek)
        case compound
        /// 辞書に無い並び(「chezmoi」)
        case unlisted
        /// 綴りの誤りとして英単語に直した並び(「pthon」)
        case corrected
    }

    /// 比べるときの手間(対数尤度)．値は DefaultSettings.englishSpanCosts
    public struct Costs: Sendable, Equatable {
        /// 読めずに残した英字 1 つ
        public var strayLetter: Double
        public var term: Double
        public var word: Double
        /// 3 文字の語．日本語の打ち間違いの一部と重なりやすい
        public var shortWord: Double
        /// つないだ語の数ごとの手間と，そのうち 3 文字の語に足す手間
        public var compoundPart: Double
        public var compoundShortPart: Double
        /// 辞書に無い並び．並びごとの手間と，英字 1 つごとの手間
        public var unlisted: Double
        public var unlistedLetter: Double
        /// ふつうの名前の長さ(DefaultSettings.ordinaryNameLength)を超えた英字 1 つごとに足す手間
        public var longUnlistedLetter: Double
        /// 辞書に無い 2 文字の並び(「eq」+「が」)に足す手間
        public var unlistedPair: Double
        /// 数字のあとの単位の 1 文字(「25g」)
        public var unit: Double
        /// 大文字のほかがかなとして読めてしまう並び(「AsantoB」)に足す手間
        public var readableAroundUppercase: Double
        /// 大文字の並び(「IME」)．そのままでも英字なので，読めずに残した英字とは別に数える
        public var uppercaseRun: Double
        /// 英字の前か後ろに 1 文字だけ残る，助詞でないかな(「ぬ」+ shell，speedru + 「ん」)
        public var loneKana: Double
        /// 英字のあとの助詞など(「を」「で」)．英字の続きより起こりやすいので，手間から引く
        public var followingParticle: Double
        /// 末尾の打ちかけの子音(「工程表をk」)を含む範囲を英字にするときに，打ち間違いの手間に加えて求める差
        public var pendingMargin: Double
        /// 打ち間違い 1 か所
        public var typo: Double

        public init(strayLetter: Double, term: Double, word: Double, shortWord: Double, compoundPart: Double, compoundShortPart: Double,
                    unlisted: Double, unlistedLetter: Double, longUnlistedLetter: Double, unlistedPair: Double, unit: Double, readableAroundUppercase: Double, uppercaseRun: Double, loneKana: Double, followingParticle: Double, pendingMargin: Double, typo: Double) {
            self.strayLetter = strayLetter
            self.term = term
            self.word = word
            self.shortWord = shortWord
            self.compoundPart = compoundPart
            self.compoundShortPart = compoundShortPart
            self.unlistedPair = unlistedPair
            self.unit = unit
            self.readableAroundUppercase = readableAroundUppercase
            self.unlisted = unlisted
            self.unlistedLetter = unlistedLetter
            self.longUnlistedLetter = longUnlistedLetter
            self.uppercaseRun = uppercaseRun
            self.loneKana = loneKana
            self.followingParticle = followingParticle
            self.pendingMargin = pendingMargin
            self.typo = typo
        }
    }

    /// 求めた結果．範囲の組み合わせごとに同じ語と読みを何度も調べるので，1 回の探索のあいだ覚えておく
    private final class Memo {
        var words: [Range<Int>: Bool] = [:]
        var plausibilities: [String: Double] = [:]
        /// もっともらしさの分からない読みがあったか
        var lacksPlausibility = false
    }

    private let memo = Memo()
    private let keys: [Character]
    private let known: [Range<Int>]
    private let corrected: [Range<Int>]
    private let isFinal: Bool
    private let searchesSentences: Bool
    private let costs: Costs
    private let isTerm: (String) -> Bool
    private let isWord: (String) -> Bool
    private let plausibility: (String) -> Double

    /// - Parameters:
    ///   - keys: 打ったキー(記号を含まない．英字・数字・「-」)
    ///   - known: もう英単語として確定させた範囲
    ///   - corrected: 綴りの誤りとして英単語に直した範囲．英字のまま入れるほうがよければ，直すのをやめる
    ///   - isFinal: 打ち終えたか(変換・確定の前)．打鍵が止まっただけなら，末尾の打ちかけの子音は続きがあるものとみなし，
    ///     打ち間違いとまぎらわしい並び(読めない英字が 1 つだけの，辞書に無い並び)は決めない
    ///   - searchesSentences: 日本語の文の中でも選ぶか．false なら，部分の全体と先頭の略語だけを選ぶ
    ///   - isTerm: 英語の語の辞書の語か．打ったとおりの大文字と小文字で渡すので，辞書の書き方とも小文字だけの書き方とも違うもの(「Cto」)は違うと答える
    ///   - isWord: 英語の辞書の語か
    ///   - plausibility: 読みを日本語として変換したときのもっともらしさ(対数尤度)
    public init(keys: String, known: [Range<Int>], corrected: [Range<Int>] = [], isFinal: Bool, searchesSentences: Bool = DefaultSettings.searchesEnglishSpansInSentences,
                costs: Costs = DefaultSettings.englishSpanCosts,
                isTerm: @escaping (String) -> Bool, isWord: @escaping (String) -> Bool, plausibility: @escaping (String) -> Double) {
        self.keys = Array(keys)
        self.known = known.sorted { $0.lowerBound < $1.lowerBound }
        self.corrected = corrected
        self.isFinal = isFinal
        self.searchesSentences = searchesSentences
        self.costs = costs
        self.isTerm = isTerm
        self.isWord = isWord
        self.plausibility = plausibility
    }

    /// 英字のまま入れる部分を，前から順に返す．known の範囲は，そのまま返すか，それを含む長い部分にして返す．
    /// 調べるものが無ければ(読めない英字も known も無ければ)空
    public func spans() -> [Span] {
        guard keys.count <= DefaultSettings.maximumEnglishSpanSearchKeys else { return unchanged }
        let base = Self.read(keys[...])
        var evidence = known.map { (range: $0, isKnown: true) }
        // 末尾の打ちかけの子音は，打ち終えたときだけ読めない英字とみなす．「ky」のような 2 文字も，打ちかけとしては 1 つ
        let strays = base.strays + (isFinal ? base.pending.prefix(1) : [])
        evidence += strays.filter { stray in !known.contains { $0.contains(stray) } }.map { ($0..<$0 + 1, false) }
        evidence += Self.uppercaseRuns(in: keys).filter { run in !known.contains { $0.overlaps(run) } }.map { ($0, false) }
        evidence.sort { $0.range.lowerBound < $1.range.lowerBound }
        var found: [Span] = []
        var start = 0
        for item in evidence where item.range.lowerBound >= start {
            guard let span = best(covering: item.range, isKnown: item.isKnown, from: start, base: base, evidence: evidence.map(\.range)) else { continue }
            if span.kind == .corrected, isLikelierJapaneseTypo(span.keys, from: start, base: base, strays: evidence.map(\.range)) { continue }
            found.append(span)
            start = span.keys.upperBound
        }
        // もっともらしさがまだ分からない読みがあるときは，比べられないので選び直さない
        guard !memo.lacksPlausibility else { return unchanged }
        // 読めない英字などの手がかりが無い語(「wifi」を Wi-Fi にしたもの)は，選び直す理由が無いので残す
        found += corrected.filter { range in !(evidence.map(\.range) + found.map(\.keys)).contains { $0.overlaps(range) } }.map { Span(keys: $0, kind: .corrected) }
        return found.sorted { $0.keys.lowerBound < $1.keys.lowerBound }
    }

    /// 今の英単語のまま
    private var unchanged: [Span] {
        (known.map { Span(keys: $0, kind: .word) } + corrected.map { Span(keys: $0, kind: .corrected) }).sorted { $0.keys.lowerBound < $1.keys.lowerBound }
    }

    // MARK: - 範囲を選ぶ

    /// 範囲(target)を含む部分のうち，いちばんよいもの．英字のまま入れないほうがよければ nil．known の範囲はそのまま返す
    private func best(covering target: Range<Int>, isKnown: Bool, from start: Int, base: Reading, evidence: [Range<Int>]) -> Span? {
        // 比べるのは前後の決まった長さだけ．離れたところは，範囲のとり方で変わらない
        let left = base.boundaries.last { $0.key <= target.lowerBound - DefaultSettings.englishSpanContextKeys && $0.key >= start }?.key ?? start
        let right = base.boundaries.first { $0.key >= target.upperBound + DefaultSettings.englishSpanContextKeys }?.key ?? keys.count
        let starts = base.boundaries.filter { $0.key >= left && $0.key <= target.lowerBound }
        var after: [Int: Double] = [:]
        func following(from end: Int) -> Double {
            if let known = after[end] { return known }
            let value = cost(ofJapanese: end..<right, followsEnglish: true)
            after[end] = value
            return value
        }
        // 英単語と大文字のあとの助詞は，英字のまま入れるときと同じに数える
        var untouchedFollowing = cost(ofJapanese: target.upperBound..<right)
        if isKnown || keys[target.lowerBound].isUppercase { untouchedFollowing = min(untouchedFollowing, following(from: target.upperBound)) }
        // そのままにしておくとき(target だけを英字とみなす)と比べる．known より前が 1 文字だけのかなのときも，ここで手間を足す
        let targetCost: Double
        if isKnown {
            let word = String(keys[target])
            targetCost = isTerm(word) ? costs.term : wordCost(target)
        } else {
            targetCost = keys[target.lowerBound].isUppercase ? costs.uppercaseRun : strayCost(at: target.lowerBound)
        }
        let untouched = cost(ofJapanese: left..<target.lowerBound, precedesEnglish: true, isRegionStart: left == 0) + targetCost
            + untouchedFollowing
        var best: (cost: Double, span: Span)?
        // 綴りの誤りとして直した並びなら，直したままにするのとも比べる
        if let range = corrected.first(where: { $0.contains(target.lowerBound) && $0.lowerBound >= left && $0.upperBound <= right }) {
            let total = cost(ofJapanese: left..<range.lowerBound, precedesEnglish: true, isRegionStart: left == 0) + costs.word + costs.typo
                + following(from: range.upperBound)
            if total < untouched { best = (total, Span(keys: range, kind: .corrected)) }
        }
        // 後ろの日本語の手間の下限．後ろの読みは範囲の長さを変えるたびに変換することになるので，先にこれで比べる
        var estimates: [Int: Double] = [:]
        func shortest(_ end: Int) -> Double {
            if let value = after[end] ?? estimates[end] { return value }
            let value = cost(ofJapanese: end..<right, followsEnglish: true, isEstimate: true)
            estimates[end] = value
            return value
        }
        /// 範囲ごとの手間を，前から順に渡す．limit を超えると分かっている範囲は，前後の日本語を変換しないで飛ばす．found が false を返したら終える
        func examine(where isIncluded: (Span) -> Bool, limit: () -> Double, _ found: (Double, Span) -> Bool) {
            for first in starts {
                // 英単語のすぐ後ろから始めない(つながった語は，前の語から始まる長い範囲として調べる)
                if first.key == start, start > 0 { continue }
                let longest = min(keys.count, first.key + DefaultSettings.maximumCorrectionLength)
                for end in target.upperBound...max(target.upperBound, longest) where end <= right {
                    // known の範囲を途中で切らない
                    if known.contains(where: { $0.contains(end) && $0.lowerBound < end }) { continue }
                    let range = first.key..<end
                    if range == target || isLetterWithJapanese(range) { continue }
                    guard let kind = kind(of: range), isIncluded(Span(keys: range, kind: kind)), let spanCost = cost(of: range, kind: kind),
                          spanCost + shortest(end) <= limit() else { continue }
                    // 辞書に無い 2 文字の並びは，助詞などが続くときだけ(「eqが」)．短い並びは日本語の打ち間違いと見分けにくい
                    if kind == .unlisted, range.count == 2, !(first.key > 0 && keys[first.key - 1].isNumber), !startsWithParticle(at: end) { continue }
                    // 打鍵が止まっただけのときは，読めない英字が 1 つだけの辞書に無い並びを決めない
                    if !isFinal, kind == .unlisted, evidence.filter({ range.contains($0.lowerBound) }).count + nasalHeadCount(in: range) < 2 { continue }
                    let before = cost(ofJapanese: left..<first.key, precedesEnglish: true, isRegionStart: left == 0)
                    guard before.isFinite, before + spanCost + shortest(end) <= limit() else { continue }
                    guard found(before + spanCost + following(from: end), Span(keys: range, kind: kind)) else { return }
                }
            }
        }
        /// いちばんよい範囲を選ばないときの答え
        var unselected: Span? {
            if isKnown { return Span(keys: target, kind: .word) }
            return corrected.first { $0.overlaps(target) && $0.lowerBound >= start }.map { Span(keys: $0, kind: .corrected) }
        }
        examine(where: { searchesSentences || isApartFromSentence($0) }, limit: { best?.cost ?? untouched }) { total, span in
            if total < (best?.cost ?? untouched) { best = (total, span) }
            return true
        }
        if !searchesSentences {
            // 文の中の範囲のほうがよいときは，選ばずに今のままにする．長い範囲に替えると，後ろの日本語まで英字にしてしまう(「speedrunwomiru」)．
            // 答えに要るのは，よりよいものがあるかどうかだけなので，1 つ見つけたら終える．選べる範囲が無く，あってもなくても答えが同じなら調べない
            let isSelectable = best.map { !($0.span.keys == 0..<keys.count && isJoinedByParticles) } ?? false
            var isInSentence = false
            if isSelectable && best?.span.kind != .corrected || best == nil && unselected?.kind == .corrected {
                let limit = best?.cost ?? untouched
                examine(where: { !isApartFromSentence($0) }, limit: { limit }) { total, _ in
                    isInSentence = total < limit
                    return !isInSentence
                }
            }
            if isInSentence || (best != nil && !isSelectable) { return unselected }
        }
        guard let best else { return isKnown ? Span(keys: target, kind: .word) : nil }
        // 読めない英字が 1 か所に固まっているなら，日本語の打ち間違いとも比べる．隣のキーとの入れ替わりでは 2 つ残る(「しまtrた」)
        let nearby = evidence.filter { $0.lowerBound >= left && $0.upperBound <= right }
        if !isKnown, best.span.kind == .unlisted || best.span.kind == .word, nasalHeadCount(in: best.span.keys) == 0,
           let first = nearby.first, let last = nearby.last, last.upperBound - first.lowerBound <= DefaultSettings.maximumTypoStrays,
           nearby.contains(target), nearby.allSatisfy({ $0.count == 1 && keys[$0.lowerBound].isLowercase }) {
            // 文の中では選ばないときは，1 か所だけの手がかりでは，辞書に無い並びを名前とみなさない．
            // 打ち終えたとき(変換・確定の前)の部分の全体(「uvicorn」)は，下で日本語の打ち間違いと比べて決める
            if !searchesSentences, best.span.kind == .unlisted, !(isFinal && best.span.keys == 0..<keys.count) { return nil }
            guard let typo = typoCost(at: nearby.map(\.lowerBound), in: left..<right) else { return best.span }
            let isPending = base.pending.contains(target.lowerBound) && best.span.keys.lowerBound > 0
            if typo <= best.cost + (isPending ? costs.pendingMargin : 0) { return nil }
        }
        return best.span
    }

    /// 綴りの誤りとして英単語に直した並び(range)より，日本語の 1 か所の打ち間違いとみなすほうがもっともらしいか(「やらsteeあげて」→ やらせてあげて)．
    /// 読めない英字が 1 か所に固まっているときだけ比べる
    private func isLikelierJapaneseTypo(_ range: Range<Int>, from start: Int, base: Reading, strays: [Range<Int>]) -> Bool {
        let left = base.boundaries.last { $0.key <= range.lowerBound - DefaultSettings.englishSpanContextKeys && $0.key >= start }?.key ?? start
        let right = base.boundaries.first { $0.key >= range.upperBound + DefaultSettings.englishSpanContextKeys }?.key ?? keys.count
        let nearby = strays.filter { $0.lowerBound >= left && $0.upperBound <= right }
        guard let first = nearby.first, let last = nearby.last, last.upperBound - first.lowerBound <= DefaultSettings.maximumTypoStrays,
              nearby.allSatisfy({ $0.count == 1 && keys[$0.lowerBound].isLowercase }),
              let typo = typoCost(at: nearby.map(\.lowerBound), in: left..<right) else { return false }
        let english = cost(ofJapanese: left..<range.lowerBound, precedesEnglish: true, isRegionStart: left == 0) + costs.word + costs.typo
            + cost(ofJapanese: range.upperBound..<right, followsEnglish: true)
        return typo <= english
    }

    /// 日本語の文の打ち間違いと重なりにくい範囲か．部分の全体か，部分の先頭の略語(「usbmemori」の usb)．綴りの誤りを直したままにするものも含む
    private func isApartFromSentence(_ span: Span) -> Bool {
        span.kind == .corrected || span.keys == 0..<keys.count
            || (span.kind == .term && span.keys.lowerBound == 0 && span.keys.count >= DefaultSettings.minimumLeadingTermLength)
    }

    /// 部分の全体が，英字の語どうしを助詞でつないだ日本語(「jstohtml」→ js と html)として読めるか
    private var isJoinedByParticles: Bool {
        // 英字の並びと，そのあいだのかな
        var letters: [Int] = [], joints: [String] = []
        var lastIsLetter = false
        func add(_ character: Character, isLetter: Bool) {
            if isLetter {
                if lastIsLetter { letters[letters.count - 1] += 1 } else { letters.append(1) }
            } else if lastIsLetter || joints.isEmpty {
                joints.append(String(character))
            } else {
                joints[joints.count - 1].append(character)
            }
            lastIsLetter = isLetter
        }
        var start = 0
        for word in known + [keys.count..<keys.count] {
            let gap = Self.read(keys[start..<max(start, word.lowerBound)])
            for character in gap.kana + gap.pendingKeys { add(character, isLetter: character.isASCII) }
            for key in keys[word] { add(key, isLetter: true) }
            start = word.upperBound
        }
        // 英字で始まって英字で終わるときだけ，英字の並びはかなより 1 つ多い
        return !joints.isEmpty && letters.count == joints.count + 1 && letters.allSatisfy { $0 >= 2 } && joints.allSatisfy(TypoCorrectionRule.isWordAfterEnglish)
    }

    /// 大文字 1 つのあとが，子音で始まる日本語として読めるか(「Aha」の A + は，「Asan」の A + さん)．
    /// 英語の辞書の語や名前でも，日本語の文の「A は」「A さん」とみなす
    private func isLetterWithJapanese(_ range: Range<Int>) -> Bool {
        guard range.count > 1, keys[range.lowerBound].isUppercase, let next = keys[range].dropFirst().first, next.isLowercase,
              !KeyEditSearch.vowels.contains(next), !isTerm(String(keys[range])) else { return false }
        let rest = Self.read(keys[(range.lowerBound + 1)..<range.upperBound])
        return rest.strays.isEmpty && rest.pending.isEmpty && !rest.kana.contains { $0.isASCII }
    }

    /// 範囲を英字のまま入れるときの種類．英字のまま入れられない並びなら nil
    private func kind(of range: Range<Int>) -> Kind? {
        let word = String(keys[range])
        let letters = keys[range].filter(\.isLetter).count, count = keys[range].filter { $0 != "-" }.count
        // 数字から始まる並び(「125cc」)は，数字を除いて調べる
        guard letters >= 2, keys[range.lowerBound].isLetter, keys[range.upperBound - 1] != "-" else { return nil }
        if word.allSatisfy(\.isLetter) {
            if isTerm(word) { return .term }
            if letters >= DefaultSettings.minimumWordReadAsRomajiLength, isWord(word) { return .word }
        }
        // 先頭だけが大文字の 2 文字の語(「Go」)．子音が続くもの(「Ts」)は，「T シャツ」のような大文字 1 つのことが多い
        if word.count == 2, keys[range.lowerBound].isUppercase, KeyEditSearch.vowels.contains(keys[range.lowerBound + 1]), isWord(word) { return .word }
        if compoundParts(of: range) != nil { return .compound }
        // 数字のあとに日本語として読める字が続くもの(「A-1nioku」)は，1 つの名前とみなさない
        if let digit = keys[range].lastIndex(where: \.isNumber), digit + 1 < range.upperBound {
            let rest = Self.read(keys[(digit + 1)..<range.upperBound])
            if rest.strays.isEmpty, rest.pending.isEmpty { return nil }
        }
        return count >= 2 ? .unlisted : nil
    }

    private func isListed(_ range: Range<Int>) -> Bool {
        if let known = memo.words[range] { return known }
        let word = String(keys[range])
        let value = isTerm(word) || isWord(word)
        memo.words[range] = value
        return value
    }

    private func japanesePlausibility(of reading: String) -> Double {
        if let known = memo.plausibilities[reading] { return known }
        let value = plausibility(reading)
        if !value.isFinite { memo.lacksPlausibility = true }
        memo.plausibilities[reading] = value
        return value
    }

    private func cost(of range: Range<Int>, kind: Kind) -> Double? {
        switch kind {
        case .term: costs.term
        case .word: wordCost(range)
        case .compound: compoundParts(of: range).map {
            costs.word + costs.compoundPart * Double($0.parts - 1) + costs.compoundShortPart * Double($0.shortParts)
        }
        case .unlisted: costs.unlisted + costs.unlistedLetter * Double(unlistedLetters(in: range)) + hyphenCost(in: range)
            + costs.longUnlistedLetter * Double(max(0, unlistedLetters(in: range) - DefaultSettings.ordinaryNameLength))
            + (range.count == 2 && !(range.lowerBound > 0 && keys[range.lowerBound - 1].isNumber) ? costs.unlistedPair : 0)
            + (isReadableAroundUppercase(range) ? costs.readableAroundUppercase : 0)
        case .corrected: costs.word + costs.typo
        }
    }

    /// 大文字のほかが，すべてかなとして読めるか(「santoB」)．読めない英字の手がかりが無いので，日本語の文の大文字とみなしやすくする
    private func isReadableAroundUppercase(_ range: Range<Int>) -> Bool {
        guard keys[range].contains(where: \.isUppercase) else { return false }
        let reading = Self.read(keys[range])
        return reading.strays.isEmpty && reading.pending.isEmpty
    }

    /// 「-」で分けた部分のうち，辞書に無いものの英字の数．「-」でつないだ片方が辞書の語なら(「pre-commit」の commit)，その語は手間に数えない
    private func unlistedLetters(in range: Range<Int>) -> Int {
        var count = 0, start = range.lowerBound
        for index in range.lowerBound...range.upperBound where index == range.upperBound || keys[index] == "-" {
            if index > start, start == range.lowerBound && index == range.upperBound || !isListed(start..<index) {
                count += keys[start..<index].filter(\.isLetter).count
            }
            start = index + 1
        }
        return count
    }

    private func hyphenCost(in range: Range<Int>) -> Double {
        costs.compoundPart * Double(keys[range].filter { $0 == "-" }.count)
    }

    private func wordCost(_ range: Range<Int>) -> Double {
        range.count <= DefaultSettings.minimumWordReadAsRomajiLength ? costs.shortWord : costs.word
    }

    /// 並びの頭が「n」+子音(「nmcli」→ んmcli)なら 1．読めてしまうが，日本語の語は「ん」で始まらないので，読めない英字と同じに数える
    private func nasalHeadCount(in range: Range<Int>) -> Int {
        guard range.lowerBound == 0, range.count > 1, keys[0] == "n", keys[1].isLetter, keys[1] != "n", keys[1] != "y",
              !KeyEditSearch.vowels.contains(keys[1]) else { return 0 }
        return 1
    }

    /// 読めない英字 1 つの手間．数字のあとの 1 文字(「25g」)は単位とみなす
    private func strayCost(at position: Int) -> Double {
        position > 0 && keys[position - 1].isNumber ? costs.unit : costs.strayLetter
    }

    /// end から後ろが助詞などで始まるか，何も無いか
    private func startsWithParticle(at end: Int) -> Bool {
        end == keys.count || TypoCorrectionRule.startsLikeFollowingEnglish(Self.read(keys[end...]).kana)
    }

    /// 英語の辞書の語をいくつかつないだものなら，その語の数と，そのうち 3 文字の語の数(「open」+「street」+「map」は 3 と 1)．
    /// 短い語は日本語の一部と重なりやすいので，3 文字の語は 1 つまでで，ほかは 4 文字以上にする．
    /// 「-」でつないだ語(「check-in」)は 2 文字から，先頭だけは 1 文字(「e-mail」)でよい
    private func compoundParts(of range: Range<Int>) -> (parts: Int, shortParts: Int)? {
        func covers(_ start: Int, _ parts: Int, _ shortParts: Int) -> (parts: Int, shortParts: Int)? {
            if start == range.upperBound { return parts >= 2 ? (parts, shortParts) : nil }
            guard parts < DefaultSettings.maximumCompoundParts else { return nil }
            let afterHyphen = start > range.lowerBound && keys[start - 1] == "-"
            for end in stride(from: range.upperBound, to: start, by: -1) {
                let beforeHyphen = end < range.upperBound && keys[end] == "-"
                let length = end - start, isHyphenated = afterHyphen || beforeHyphen
                let isShort = length < DefaultSettings.minimumCorrectionLength && !isHyphenated
                let isInitial = length == 1 && beforeHyphen && start == range.lowerBound
                guard length >= DefaultSettings.minimumWordReadAsRomajiLength || (length >= 2 && isHyphenated) || isInitial, !isShort || shortParts == 0,
                      keys[start..<end].allSatisfy(\.isLetter), isInitial || isListed(start..<end) else { continue }
                if let count = covers(beforeHyphen ? end + 1 : end, parts + 1, shortParts + (isShort ? 1 : 0)) { return count }
            }
            return nil
        }
        return covers(range.lowerBound, 0, 0)
    }

    // MARK: - 日本語の部分

    /// 日本語として読む部分の手間．続きにしか来ないかなで始まる・読めない英字が残るなど，日本語として読めないところは手間を足す
    /// - Parameter isEstimate: 変換をしないで，手間の下限を求めるか
    private func cost(ofJapanese range: Range<Int>, followsEnglish: Bool = false, precedesEnglish: Bool = false, isRegionStart: Bool = false,
                      isEstimate: Bool = false) -> Double {
        guard !range.isEmpty else { return 0 }
        // もう英単語にした部分が入っていれば，その前後に分けて数える
        if let word = known.first(where: { $0.lowerBound >= range.lowerBound && $0.upperBound <= range.upperBound }) {
            let before = cost(ofJapanese: range.lowerBound..<word.lowerBound, followsEnglish: followsEnglish, precedesEnglish: true, isRegionStart: isRegionStart,
                              isEstimate: isEstimate)
            let after = cost(ofJapanese: word.upperBound..<range.upperBound, followsEnglish: true, precedesEnglish: precedesEnglish, isEstimate: isEstimate)
            let spelled = isTerm(String(keys[word])) ? costs.term : wordCost(word)
            // 英単語と英単語のあいだに残った 1 文字のかな(「PR」+「えー」+ commit)
            let between = Self.read(keys[range.lowerBound..<word.lowerBound])
            let lone = followsEnglish && between.strays.isEmpty && isLoneKana(between.kana) ? costs.loneKana : 0
            return lone + before + spelled + (after.isFinite ? after : cost(ofJapanese: word.upperBound..<range.upperBound, isEstimate: isEstimate))
        }
        let reading = Self.read(keys[range])
        var kana = reading.kana
        var total = 0.0
        // 打ちかけの「n」は「ん」，ほかの子音は読めない英字(並びの末尾では，打ち終えていなければ数えない)
        if reading.pendingKeys == "n" {
            kana += "ん"
        } else if !reading.pending.isEmpty, range.upperBound < keys.count || isFinal {
            total += costs.strayLetter
        }
        if followsEnglish, let first = kana.first, Self.midWordKana.contains(first) { return .infinity }
        if precedesEnglish, isRegionStart, kana.count == 1, !TypoCorrectionRule.isWordAfterEnglish(kana) { total += costs.loneKana }
        if followsEnglish, !kana.isEmpty {
            if TypoCorrectionRule.startsLikeFollowingEnglish(kana) {
                // 読めない英字の残る続き(「fwupd」+「とおl」)は，助詞でなく名前の続きのことが多い
                if reading.strays.isEmpty, reading.pending.isEmpty || !isFinal { total -= costs.followingParticle }
            } else if kana.count == 1, range.upperBound == keys.count {
                total += costs.loneKana
            }
        }
        // 読めない英字と大文字の並びで切って，日本語のところだけを変換して足す
        var chunk = "", lastWasLetter = false, lastWasDigit = false, followsLetter = false
        func flush() {
            if !chunk.isEmpty {
                total += isEstimate ? DefaultSettings.minimumJapaneseCost : -japanesePlausibility(of: chunk)
            }
            chunk = ""
        }
        for character in kana {
            // 英字と英字のあいだに 1 文字だけ残る，助詞でないかな(「DあVinci」の あ)
            if character.isASCII, character.isLetter, isLoneKana(chunk), followsLetter || (followsEnglish && chunk.count == kana.prefix { !$0.isASCII }.count) {
                total += costs.loneKana
            }
            if character.isASCII { followsLetter = character.isLetter }
            if character.isASCII, !character.isLetter {
                // 数字とハイフンは打ったとおりに入るので，手間に数えず，前後の日本語を分けて調べる
                flush()
                lastWasLetter = false
                lastWasDigit = character.isNumber
            } else if character.isASCII {
                flush()
                if character.isLowercase { total += lastWasDigit ? costs.unit : costs.strayLetter } else if !lastWasLetter { total += costs.uppercaseRun }
                lastWasLetter = character.isUppercase
                lastWasDigit = false
            } else {
                chunk.append(character)
                lastWasLetter = false
                lastWasDigit = false
            }
        }
        flush()
        return total
    }

    /// 助詞でないかな 1 文字だけか(長音は数えない)
    private func isLoneKana(_ reading: String) -> Bool {
        reading.filter { $0 != "ー" }.count == 1 && !TypoCorrectionRule.isWordAfterEnglish(reading)
    }

    /// 語の途中にしか来ないかな．英字のすぐ後ろの日本語がこれで始まるのは，英字の切り方を誤ったとき
    private static let midWordKana: Set<Character> = ["ん", "っ", "ー", "ゃ", "ゅ", "ょ", "ぁ", "ぃ", "ぅ", "ぇ", "ぉ"]

    /// 読めない英字(positions)が打ち間違い 1 か所のせいだとみなしたときの手間．読めない英字かその隣のキーを消した・母音を打ち忘れた・
    /// 母音と取り違えた・隣のキーと入れ替わった並びのうち，読み切れていちばんもっともらしいもの．どれも読み切れなければ nil
    private func typoCost(at positions: [Int], in range: Range<Int>) -> Double? {
        let vowels: [Character] = ["a", "i", "u", "e", "o"]
        var variants: Set<String> = []
        for position in positions {
            let before = Array(keys[range.lowerBound..<position]), letter = keys[position], after = Array(keys[(position + 1)..<range.upperBound])
            variants.insert(String(before + after))
            for vowel in vowels {
                variants.insert(String(before + [letter, vowel] + after))
                variants.insert(String(before + [vowel] + after))
                if !after.isEmpty { variants.insert(String(before + [letter, vowel] + after.dropFirst())) }
            }
            if let next = after.first {
                variants.insert(String(before + [letter] + after.dropFirst()))
                variants.insert(String(before + [next, letter] + after.dropFirst()))
            }
            if let previous = before.last {
                variants.insert(String(before.dropLast() + [letter] + after))
                variants.insert(String(before.dropLast() + [letter, previous] + after))
            }
        }
        var best: Double?
        for variant in variants {
            let reading = Self.read(Array(variant)[...])
            guard reading.strays.isEmpty, reading.pending.isEmpty || reading.pendingKeys == "n" else { continue }
            let value = japanesePlausibility(of: reading.kana + (reading.pendingKeys == "n" ? "ん" : ""))
            guard value.isFinite else { continue }
            best = min(best ?? .infinity, costs.typo - value)
        }
        return best
    }

    // MARK: - 読み

    /// キーの並びをローマ字として読んだもの
    private struct Reading {
        var kana = ""
        /// ローマ字として読めずに残った英小文字の，キーの位置
        var strays: [Int] = []
        /// 末尾の打ちかけの子音の位置．「n」は「ん」になるので含めない
        var pending: [Int] = []
        var pendingKeys = ""
        /// かなの区切り(キーの位置)．読みの先頭を含む
        var boundaries: [(key: Int, kana: Int)] = [(0, 0)]
    }

    private static func read(_ keys: ArraySlice<Character>) -> Reading {
        var composition = Composition()
        var reading = Reading()
        for (index, key) in keys.enumerated() {
            // 英数字のあとの「-」はハイフン，ほかは長音(SymbolTable.hyphen)
            let isHyphen = key == "-" && composition.pending.isEmpty && composition.kana.last.map(Composition.isAlphanumeric) ?? false
            let isRomaji = (key.isLowercase && key.isASCII) || (key == "-" && !isHyphen)
            let pendingCount = composition.pending.count, kanaCount = composition.kana.count
            if isRomaji { composition.insertRomaji(key) } else { composition.insertLiteral(String(key), rawKey: key) }
            // 増えた文字のうち英小文字は，打ちかけの頭から 1 つずつ読めずに残ったもの．「っ」「ん」もキー 1 つに当たる
            var position = index - pendingCount
            for character in composition.kana.dropFirst(kanaCount) {
                if character.isASCII, character.isLowercase { reading.strays.append(position) }
                position += 1
            }
        }
        // 「ん」のあと(続く子音を打ちかけているところ)も区切りになるので，読みの記録から取る
        reading.boundaries = composition.boundaries.map { ($0.rawCount, $0.kanaCount) }
        reading.kana = composition.kana
        reading.pendingKeys = composition.pending
        if composition.pending != "n" { reading.pending = Array((keys.count - composition.pending.count)..<keys.count) }
        return reading
    }

    private static func uppercaseRuns(in keys: [Character]) -> [Range<Int>] {
        var runs: [Range<Int>] = []
        for (index, key) in keys.enumerated() where key.isUppercase {
            if let last = runs.last, last.upperBound == index { runs[runs.count - 1] = last.lowerBound..<index + 1 } else { runs.append(index..<index + 1) }
        }
        return runs
    }
}
