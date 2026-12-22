import Foundation

/// 使い方で正しい書き方が変わる語(下さい / ください，時 / とき，頂く / いただく など)を，前後の語から選び直す(依頼 53)．
///
/// 同じ語に漢字とかなの 2 つの書き方があり，使い方で正しいほうが変わる．変換の文のデータは文字の並びだけを数えるので，
/// 「見てください」が「見て下さい」，「困ったときは」が「困った時は」のように，使い方に合わない書き方が 1 番目に出ることがある．
/// 前の語の終わりの形(て / で，を，動詞の連体形)と後ろの語の始まりから，どちらの書き方かが決まる所だけを直す．
/// 決まらないとき(手がかりが無いとき)は何も変えない．一覧にある語(research の使い方の一覧)以外は扱わない
public enum UsageWriting {
    /// 選んだ書き方
    enum Choice { case kanji, kana }

    /// 語の前後の文字
    struct Context {
        /// この語より前の文字をつないだもの
        let before: String
        /// 語の読みの終わりの部分(語幹のあとのかな)と，この語より後ろの文字をつないだもの
        let following: String
        /// 直前の語と，この語の中で語幹より前の部分をつないだもの(「ご覧頂け」の ご覧)
        var near = ""
        /// この語が文の頭にある(入力の最初の語で，入力位置の前の文も終わっている)
        var startsSentence = false

        var beforeLast: Character? { before.last }
        /// 動詞の て 形(見て，読んで，泳いで)で終わる．助詞の で(電車で)は含めない
        var afterTe: Bool {
            if UsageWriting.functionWords.contains(where: { before.hasSuffix($0) }) { return false }
            if before.hasSuffix("て") { return true }
            return before.hasSuffix("で") && before.dropLast().last.map { "んい".contains($0) } == true
        }
        /// 動詞・形容詞の連体形や過去形で終わる(する，した，高い，ない)
        var afterAttributive: Bool { beforeLast.map { "るうくぐすつぬぶむいたんだ".contains($0) } ?? false }
        /// 助詞で終わる
        var afterParticle: Bool { UsageWriting.particles.contains { before.hasSuffix($0) } }
        /// 動詞の連用形の終わり(降り，泣き)か漢字で終わる．「そして」のような接続詞の て は含めない
        var afterRenyou: Bool {
            guard let last = beforeLast else { return false }
            return "ぎきしちにびみりいえけげせねべめれ".contains(last) || UsageWriting.isKanji(last)
        }
        /// 文が「この語の活用した形 + 終助詞」だけか(いくぞ，みたよ)．文の頭の動詞は補助動詞(〜ていく)ではないので，移る・見る意味の漢字で書ける
        func isWholeSentence(forms: [String]) -> Bool {
            startsSentence && forms.contains { following.hasPrefix($0) && DefaultSettings.sentenceFinalEndings.contains(String(following.dropFirst($0.count))) }
        }
        func followingStarts(_ prefixes: String...) -> Bool { prefixes.contains { following.hasPrefix($0) } }
    }

    struct Rule {
        /// 漢字の書き方の語幹
        let kanji: String
        /// かなの書き方の語幹(読み)．語によって読みが何通りもあるので複数
        let kana: [String]
        /// 語幹のあとのかなの 1 字目として認めるもの．空なら語幹だけの語は認めない
        let suffixFirst: String
        /// 語幹だけ(あとにかなが続かない)の語も認めるか
        var allowsBare = false
        /// 語幹より前に，読みの合う字がついていてもよいか(「の言う通り」)．名詞は複合語を壊すので既定では不可
        var anyPrefix = false
        let decide: @Sendable (Context) -> Choice?
    }

    /// 語尾が て の助詞のような言い方(として，について)．動詞の て 形ではない
    static let functionWords = ["として", "にとって", "によって", "について", "に対して", "に関して", "において", "にあたって", "にわたって", "をもって", "に従って", "に比べて", "に応じて"]
    static let particles = ["を", "が", "に", "は", "も", "で", "へ", "と", "の", "や", "から", "まで", "より", "って"]
    /// 「歩いて行く」のように，移る手段を言う動詞(て / で の前)．これは「行く / 来る」のまま．ほかはかなにする
    private static let manner = ["歩い", "走っ", "飛ん", "泳い", "駆け", "あるい", "はしっ", "とん", "およい"]

    /// 前が て / で なら，歩いて来る(移る手段)は漢字，ほかの 〜てくる はかな
    private static let motionAuxiliary: @Sendable (Context) -> Choice? = { context in
        guard context.afterTe else { return context.isWholeSentence(forms: ["る", "た", "て", "ない", "ます", "ました"]) ? .kanji : nil }
        return afterManner(context) ? .kanji : .kana
    }

    private static func afterManner(_ context: Context) -> Bool {
        guard context.afterTe else { return false }
        let verb = context.before.dropLast()
        return manner.contains { verb.hasSuffix($0) }
    }

    /// 前が て / で の補助動詞(〜してください，〜ていく)はかな，そうでなければ変えない
    private static let auxiliaryAfterTe: @Sendable (Context) -> Choice? = { $0.afterTe ? .kana : nil }

    static let rules: [Rule] = [
        // 下さい / ください: 物をくれる(水を下さい，三つ下さい)は漢字，頼む(見てください，お待ちください)はかな
        Rule(kanji: "下さ", kana: ["くださ"], suffixFirst: "いっ") { context in
            if context.beforeLast == "を" { return .kanji }
            // 〜てください，お待ちください，ご覧ください．数量のあと(一杯ください)は両方使われるので変えない
            return context.afterTe || context.near.hasPrefix("お") || context.near.hasPrefix("ご") ? .kana : nil
        },
        // 頂く / いただく: 物をもらう・食べる(お茶を頂く)は漢字，してもらう(していただく，ご覧いただく)はかな
        Rule(kanji: "頂", kana: ["いただ"], suffixFirst: "きくけこい", anyPrefix: true) { context in
            if context.afterTe || (context.near.hasPrefix("ご") || context.near.hasPrefix("お")) && !context.near.contains("を") { return .kana }
            if context.beforeLast == "を" { return .kanji }
            return nil
        },
        // 行く / いく: 場所へ移る(歩いて行く)は漢字，移る意味が無い(増えていく)はかな
        Rule(kanji: "行", kana: ["い"], suffixFirst: "くきっかこ") { context in
            guard context.afterTe else { return context.isWholeSentence(forms: ["く", "った", "って", "かない", "こう", "きます", "きました"]) ? .kanji : nil }
            return afterManner(context) ? .kanji : .kana
        },
        // 来る / くる
        Rule(kanji: "来", kana: ["き"], suffixFirst: "たてま", decide: motionAuxiliary),
        Rule(kanji: "来", kana: ["く"], suffixFirst: "る", decide: motionAuxiliary),
        Rule(kanji: "来", kana: ["こ"], suffixFirst: "な", decide: motionAuxiliary),
        // 〜てみる / 〜ておく / 〜てあげる: 前が て / で ならかな
        Rule(kanji: "見", kana: ["み"], suffixFirst: "るたてまなれよ") { context in
            if context.afterTe { return .kana }
            return context.isWholeSentence(forms: ["る", "た", "て", "ない", "ます", "ました", "よう"]) ? .kanji : nil
        },
        Rule(kanji: "置", kana: ["お"], suffixFirst: "くきいけこ", decide: auxiliaryAfterTe),
        Rule(kanji: "上げ", kana: ["あげ"], suffixFirst: "るたてまなれよ", allowsBare: true, decide: auxiliaryAfterTe),
        // 欲しい / ほしい: 〜してほしいはかな，「車が欲しい」は漢字
        Rule(kanji: "欲し", kana: ["ほし"], suffixFirst: "いくかけ") { context in
            if context.afterTe { return .kana }
            return context.beforeLast == "が" ? .kanji : nil
        },
        // 良い / よい: 〜てもよい，〜ばよかったはかな
        Rule(kanji: "良", kana: ["よ"], suffixFirst: "いくか", anyPrefix: true) { context in
            // よい(〜てもよい，〜してよい，〜ばよかった)は補助．「良くなる」「良い天気」は本来の形容詞なので変えない
            if context.before.hasSuffix("ば") { return context.followingStarts("かっ") ? .kana : nil }
            if context.afterTe || context.before.hasSuffix("ても") && !context.before.hasSuffix("とても") { return context.followingStarts("い", "かっ") ? .kana : nil }
            return nil
        },
        // いたす / 致す: お願いいたします，ご案内いたしますはかな
        Rule(kanji: "致", kana: ["いた"], suffixFirst: "しす", anyPrefix: true) { context in
            (context.near.hasPrefix("お") || context.near.hasPrefix("ご")) && !context.near.contains("を") ? .kana : nil
        },
        // まいる / 参る: 〜てまいりますはかな，係の者が参りますは漢字
        Rule(kanji: "参", kana: ["まい"], suffixFirst: "りっるれ", anyPrefix: true) { context in
            if context.afterTe { return .kana }
            return context.beforeLast.map { "がはへに".contains($0) } == true ? .kanji : nil
        },
        // 分かる: 理解する意味はいつも漢字(わかれる = 別れる とは見分ける)
        Rule(kanji: "分か", kana: ["わか"], suffixFirst: "らりるっ") { _ in .kanji },
        // 〜にすぎない(辞書に 1 語で載っているとき)
        Rule(kanji: "に過ぎ", kana: ["にすぎ"], suffixFirst: "な") { _ in .kana },
        // 過ぎる / すぎる: 食べすぎる・〜にすぎないはかな，働き過ぎ(名詞)・時を過ぎるは漢字
        Rule(kanji: "過ぎ", kana: ["すぎ"], suffixFirst: "るたてなまぎだでのにはがをも", allowsBare: true) { context in
            if context.beforeLast == "に" && context.followingStarts("ない", "なかっ") { return .kana }
            guard !context.before.isEmpty, !context.afterParticle, !context.before.hasSuffix("通り"), !context.before.hasSuffix("通") else { return nil }
            if context.followingStarts("る", "た", "て", "ま", "ぎ", "ない") { return .kana }
            if context.followingStarts("だ", "で", "の", "に", "は", "が", "を", "も") { return .kanji }
            return nil
        },
        // かもしれない
        Rule(kanji: "知れ", kana: ["しれ"], suffixFirst: "なま") { context in
            context.before.hasSuffix("かも") ? .kana : nil
        },
        // 〜はじめる / 〜だす / 〜つづける(複合動詞)は漢字
        Rule(kanji: "始め", kana: ["はじめ"], suffixFirst: "るたてまなよ") { context in
            context.afterRenyou && !context.afterParticle ? .kanji : nil
        },
        Rule(kanji: "出", kana: ["だ"], suffixFirst: "すしさせ") { context in
            // 「大変だし」の だし は出すではない．す / した / して / します / さない の形だけ
            context.afterRenyou && !context.afterParticle && context.followingStarts("す", "した", "して", "しま", "しな", "さな", "さ", "せ") ? .kanji : nil
        },
        Rule(kanji: "続け", kana: ["つづけ"], suffixFirst: "るたてまなよ") { context in
            context.afterRenyou && !context.afterParticle ? .kanji : nil
        },
        // 〜になる はかな
        Rule(kanji: "成", kana: ["な"], suffixFirst: "るっりられ") { context in
            context.beforeLast.map { "にくと".contains($0) } == true ? .kana : nil
        },
        // 出来る: 動詞はかな(できる)，名詞(出来が良い，出来事)は漢字のまま
        Rule(kanji: "出来", kana: ["でき"], suffixFirst: "るたてまなれず") { _ in .kana },
        // こと / 事: 〜すること，〜したことがあるはかな
        Rule(kanji: "事", kana: ["こと"], suffixFirst: "はもがをにでのとへやだ", allowsBare: true, anyPrefix: true) { context in
            context.afterAttributive ? .kana : nil
        },
        // とき / 時: 頼みごと・手順の中の条件(困ったときは連絡してください)はかな．
        // 過去の話の時点(亡くなった時)と条件(出かけるとき)は，どちらの書き方も使われ，前後からは決まらないので変えない
        Rule(kanji: "時", kana: ["とき"], suffixFirst: "はもがをにでのとへやだ", allowsBare: true, anyPrefix: true) { context in
            guard context.afterAttributive, context.followingStarts("は", "には") else { return nil }
            let sentence = context.following.prefix { $0 != "。" && $0 != "？" && $0 != "！" }
            let request = ["ください", "下さい", "なさい", "とよい", "がよい", "がいい", "こと"].contains { sentence.hasSuffix($0) }
            return request ? .kana : nil
        },
        // もの / 物: 〜ものだ(一般の性質)はかな
        Rule(kanji: "物", kana: ["もの"], suffixFirst: "はもがをにでのとへやだ", allowsBare: true) { context in
            context.afterAttributive && context.followingStarts("だ", "で", "な", "に", "の") ? .kana : nil
        },
        // ところ / 所: 〜しているところ，今のところ
        Rule(kanji: "所", kana: ["ところ"], suffixFirst: "はもがをにでのとへやだ", allowsBare: true) { context in
            context.afterAttributive || context.beforeLast == "の" && context.before.hasSuffix("今の") ? .kana : nil
        },
        // わけ / 訳: 〜わけではない，〜わけにはいかないはかな．訳が分からない，訳を話すは漢字
        Rule(kanji: "訳", kana: ["わけ"], suffixFirst: "はもがをにでのとへやだ", allowsBare: true) { context in
            if context.followingStarts("が分か", "がわか", "を話", "をはな") { return .kanji }
            if context.followingStarts("では", "にはいか", "にはゆか", "だ", "で", "じゃ", "がない", "もない") { return .kana }
            return nil
        },
        // とおり / 通り: 言うとおり(同じように)はかな
        Rule(kanji: "通り", kana: ["とおり"], suffixFirst: "はもがをにでのとへやだ", allowsBare: true, anyPrefix: true) { context in
            if context.afterAttributive && context.beforeLast != "の" { return .kana }
            if context.before.hasSuffix("次の") || context.before.hasSuffix("以下の") || context.before.hasSuffix("上記の") || context.before.hasSuffix("下記の") { return .kana }
            return nil
        },
        // ほか / 他: 〜のほか，〜するほかないはかな
        Rule(kanji: "他", kana: ["ほか"], suffixFirst: "はもがをにでのとへやだ", allowsBare: true) { context in
            // 〜したほか，〜するほかない．「他の人」「男性らの他に」は別の意味の 他 なので変えない
            guard !context.before.isEmpty, !context.followingStarts("の") else { return nil }
            return context.afterAttributive ? .kana : nil
        },
        // 達 / たち: 人の複数(私たち)はかな，友達は漢字
        Rule(kanji: "達", kana: ["たち"], suffixFirst: "はもがをにでのとへやだ", allowsBare: true) { context in
            guard let last = context.beforeLast, !context.before.hasSuffix("友") else { return nil }
            return isKanji(last) ? .kana : nil
        },
        // という / と言う: 〜という人，〜という話(名前や内容を示す．あとに名詞が続く)はかな
        Rule(kanji: "言", kana: ["い"], suffixFirst: "う") { context in
            guard context.beforeLast == "と", let next = context.following.dropFirst().first else { return nil }
            return isKanji(next) || ("ァ" ... "ヶ").contains(next) ? .kana : nil
        },
    ]

    /// 候補の語の列(語，読み)から，語ごとの書き直し．変えない語は nil．
    /// 語の列は，学習やユーザー辞書の語を含んでよい(skip に入れた位置は変えない)．
    /// startsSentence は，words の最初の語が文の頭か(入力位置の前の文が続いていないか)
    public static func rewritten(words: [(word: String, reading: String)], skip: Set<Int> = [], startsSentence: Bool = false,
                                 memo: UsageWritingMemo = UsageWritingMemo()) -> [String?] {
        var result = [String?](repeating: nil, count: words.count)
        var before = ""
        var previous = ""
        for (index, item) in words.enumerated() {
            defer { before += item.word; previous = item.word }
            guard !skip.contains(index), !item.word.isEmpty else { continue }
            // 語の書き方を決める規則は，語と読みだけで決まる．どの規則にも当たらない語がほとんどなので，規則の探し方は覚えておく
            guard let (ruleIndex, match) = firstMatch(word: item.word, reading: item.reading, memo: memo) else { continue }
            let rule = rules[ruleIndex]
            let after = words[(index + 1)...].map(\.word).joined()
            var context = Context(before: before + match.prefix, following: match.suffix + after)
            context.near = previous + match.prefix
            context.startsSentence = startsSentence && context.before.isEmpty
            if let choice = rule.decide(context), choice != match.current {
                result[index] = match.prefix + (choice == .kanji ? rule.kanji : match.kana) + match.suffix
            }
        }
        return result
    }

    /// 語と読みに最初に当たる規則(の番号)と，その当たり方．当たらなければ nil
    private static func firstMatch(word: String, reading: String, memo: UsageWritingMemo) -> (Int, Match)? {
        if let found = memo.found(word: word, reading: reading) { return found.value }
        var found: (Int, Match)?
        let probe = WordProbe(word: word, reading: reading)
        for (index, rule) in rules.enumerated() {
            // 当たりようのない規則は，文字の並びで先に見分けて飛ばす(当たりうる規則だけ，下の match で確かめる)
            guard probe.mayMatch(ruleAt: index) else { continue }
            if let match = match(rule, word: word, reading: reading) {
                found = (index, match)
                break
            }
        }
        memo.remember(found, word: word, reading: reading)
        return found
    }

    /// 規則の「漢字の書き方の語幹」と「かなの書き方の語幹」を文字の並びにしたもの．普通でない文字があれば nil(先読みをしない)
    private static let plainStems: [(kanji: PlainText, kana: [PlainText])]? = {
        let stems = rules.map { (kanji: PlainText($0.kanji), kana: $0.kana.map(PlainText.init)) }
        return stems.allSatisfy { $0.kanji.isPlain && $0.kana.allSatisfy(\.isPlain) } ? stems : nil
    }()

    private static let plainPrefixParticles = prefixParticles.unicodeScalars.map { $0 }

    /// 語と読みについて，規則が当たりうるかを先に見分けるもの．当たらないと言い切れるときだけ false を返す
    private struct WordProbe {
        let text: PlainText
        /// match のかなの書き方の前提(語の全体がかなで読みと同じ)
        let isKana: Bool

        init(word: String, reading: String) {
            text = PlainText(word)
            isKana = word == reading && word.allSatisfy(UsageWriting.isHiragana)
        }

        func mayMatch(ruleAt index: Int) -> Bool {
            guard let stems = UsageWriting.plainStems, text.isPlain else { return true }
            let stem = stems[index]
            if text.contains(stem.kanji) { return true }
            guard isKana else { return false }
            for kana in stem.kana {
                if text.hasPrefix(kana) { return true }
                if let first = text.scalars.first, UsageWriting.plainPrefixParticles.contains(first), text.hasPrefix(kana, from: 1) { return true }
            }
            return false
        }
    }

    struct Match {
        let current: Choice
        /// 語幹より前の部分
        let prefix: String
        /// 語幹より後ろのかな
        let suffix: String
        let kana: String
    }

    /// 1 字の助詞(語幹の前についてよい)
    private static let prefixParticles = "のをがにはもでへと"

    static func match(_ rule: Rule, word: String, reading: String) -> Match? {
        // 漢字の書き方: 語幹のあとがかなだけで，読みの終わりが かなの語幹 + そのかなに合う
        var searchEnd = word.endIndex
        while let range = word.range(of: rule.kanji, options: .backwards, range: word.startIndex..<searchEnd) {
            let suffix = String(word[range.upperBound...])
            let prefix = String(word[..<range.lowerBound])
            searchEnd = range.lowerBound
            guard suffix.allSatisfy(isHiragana), allowed(suffix, rule) else { continue }
            guard prefix.isEmpty || rule.anyPrefix || (prefix.count == 1 && prefixParticles.contains(prefix)) else { continue }
            for kana in rule.kana where reading.hasSuffix(kana + suffix) { return Match(current: .kanji, prefix: prefix, suffix: suffix, kana: kana) }
        }
        // かなの書き方: 語の全体がかなで，語幹が語の頭か 1 字の助詞のあとにある
        guard word == reading, word.allSatisfy(isHiragana) else { return nil }
        for kana in rule.kana {
            for prefixLength in [0, 1] {
                guard word.count >= prefixLength + kana.count else { continue }
                let prefix = String(word.prefix(prefixLength))
                guard prefixLength == 0 || prefixParticles.contains(prefix) else { continue }
                let rest = word.dropFirst(prefixLength)
                guard rest.hasPrefix(kana) else { continue }
                let suffix = String(rest.dropFirst(kana.count))
                if allowed(suffix, rule) { return Match(current: .kana, prefix: prefix, suffix: suffix, kana: kana) }
            }
        }
        return nil
    }

    private static func allowed(_ suffix: String, _ rule: Rule) -> Bool {
        guard let first = suffix.first else { return rule.allowsBare }
        return rule.suffixFirst.contains(first)
    }

    static func isHiragana(_ character: Character) -> Bool {
        character.unicodeScalars.allSatisfy { (0x3041...0x3096).contains($0.value) || $0.value == 0x30FC }
    }

    static func isKanji(_ character: Character) -> Bool {
        character.unicodeScalars.allSatisfy { (0x4E00...0x9FFF).contains($0.value) || $0.value == 0x3005 }
    }
}

/// `UsageWriting` が語ごとに当たる規則を探した結果の覚え．規則は語と読みだけで決まる．
/// 変換のたびに数百の候補の語ごとに探すと遅いので，変換器のセッションが 1 つ持って使い回す
public final class UsageWritingMemo: @unchecked Sendable {
    private struct Key: Hashable {
        let word: String
        let reading: String
    }

    struct Found {
        let value: (Int, UsageWriting.Match)?
    }

    private let lock = NSLock()
    private let limit: Int
    private var table: [Key: Found] = [:]

    /// - Parameter limit: 覚える数の上限．越えたら捨てて覚え直す(使うメモリを抑える)
    public init(limit: Int = DefaultSettings.maximumRewriteMemoEntries) { self.limit = limit }

    func found(word: String, reading: String) -> Found? {
        lock.withLock { table[Key(word: word, reading: reading)] }
    }

    func remember(_ value: (Int, UsageWriting.Match)?, word: String, reading: String) {
        lock.withLock {
            if table.count >= limit { table.removeAll(keepingCapacity: true) }
            table[Key(word: word, reading: reading)] = Found(value: value)
        }
    }
}
