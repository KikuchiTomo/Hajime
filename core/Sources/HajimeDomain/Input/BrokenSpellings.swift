/// 字の並びが崩れた候補(「はッ制」「シュッ派つ」「じゅっ分」「出発スる」「自ャ」「8精子」)を見分け，2 番目から後ろで除く規則．
///
/// エンジンは辞書の語を自由につなぐので，活用の切れ端(這っ の「はっ」，「ざっ」「シュッ」)や 1 文字のカタカナの語(ス・ノ・コ・ヲ)，
/// 小さいかな(ャ・ァ)，促音で終わる読みの数(はっ → 8)が，漢字やひらがなの語とつながった候補を作る．
/// Zenzai を使わない変換の候補を 2 番目から後ろに混ぜると(ADR 0016)，これが上位に出る．正しい書き方に無い形なので除く．
/// - 促音の切れ端: かなと促音で終わる語のすぐ後に漢字で始まる語が続く(じゅっ分・はっ再・シュッ派つ・ハッ中)，漢字のあとのカタカナの「ッ」
///   (良ッ書・良ッた)
/// - 拍の途中の字種の切り替え: ひらがなのすぐ後の小さいカタカナ(はッ制・とゥ)，カタカナのすぐ後の小さいひらがな(シゃ)，
///   カタカナの「ッ」のすぐ後の「と」以外のひらがな(ザッしを・アッさり．サッと・ハッとする は残す)．
///   語末で前のかなの母音を伸ばす小さいカタカナ(だよォ・かなァ・ねェ)は，伸ばす書き方なので残す
/// - 小さいかなの位置: 漢字・数字・英字のすぐ後の小さいかな(自ャ・打ァ・非ゃっぽ)
/// - 1 文字のカタカナ: 前後にカタカナの無い 1 文字のカタカナが，ひらがなか漢字と並ぶ(出発スる・コの・雑誌ヲ・コども)．
///   ひらがなか漢字のすぐ後のカタカナの「ン」(えンピつ)も同じ．
///   ヵ・ヶ，数のあとの カ・ケ(3カ月)，漢字に挟まれた ノ・ケ・ツ(湯ノ沢・霞ケ関・一ツ橋)，音の名前(ハ長調)は残す
/// - 数のあとの助数詞でない語: 読みが促音で終わる数(いっ・はっ・ろっ・じゅっ)のすぐ後の，助数詞でない漢字の語(8精子)．
///   助数詞(8本・1分・6匹・10回・1体)は残す．読みが促音で終わらない数(中2・第2子)は当たらない
/// - 促音で終わる活用の形のあとの漢字の語: 漢字と促音で終わる語(良っ・行っ)のすぐ後の，漢字で始まる語(良っ分・行っ分)．
///   強めの接頭の語(引っ・突っ・取っ・真っ)の後ろは当たらない
/// - 当たらない: 1 つの語(辞書の「うっ血」「フッ素」「三ッ星」「トッ捕まる」「引っ越し」「取っ手」)，強めの接頭の語(ぶっ飛ぶ・ブッ飛ばす・カッ飛ぶ・真ッ赤)，
///   数のあとの「ッ」(三ッ＋星)，動詞の活用の促音(引っ＋越し)，送りがなの促音(開けっ＋放し)，ユーザー辞書の語や記号
/// - 第 1 候補は変えない．ライブ変換で見えている文字と同じにするため
public enum BrokenSpellings {
    /// 強めの接頭の語(ぶっ飛ぶ・ひっ越し・おっ立てる・かっ飛ばす・つっ込む・とっ捕まえる・すっ飛ぶ・ふっ飛ぶ)．
    /// 後ろに漢字の語が続いても崩れていない．カタカナで書くもの(ブッ殺す・カッ飛ぶ・トッ捕まる・フッ化)も同じ
    static let emphaticPrefixes: Set<String> = ["ぶっ", "ひっ", "おっ", "かっ", "つっ", "とっ", "すっ", "ふっ"]
    /// 「ッ」の前の漢字のうち，後ろに漢字の語が続いても崩れていないもの(真ッ赤・三ッ星・七ッ森・一ッ橋)
    static let kanjiBeforeSokuon: Set<Character> = Set("真一二三四五六七八九十")
    /// 漢字と「っ」で強めの接頭の語になる字(引っ越す・突っ込む・取っ組む・打っ倒す・吹っ飛ぶ・追っ払う・掻っ込む・素っ裸)．
    /// 後ろに漢字の語が続いても崩れていない
    static let emphaticKanji: Set<Character> = Set("引突取打吹追掻搔素")

    /// 1 文字のカタカナのうち，数のすぐ後なら助数詞の一部のもの(3カ月・三ケ所)
    static let counterKatakana: Set<Character> = ["カ", "ケ"]
    /// 1 文字のカタカナのうち，漢字に挟まれていれば地名の一部のもの(湯ノ沢・霞ケ関・一ツ橋)
    static let placeKatakana: Set<Character> = ["ノ", "ケ", "ツ"]
    /// 音の名前(ハ長調・イ短調)の頭の字
    static let noteNames: Set<Character> = ["イ", "ロ", "ハ", "ニ", "ホ", "ヘ", "ト"]
    static let smallKana: Set<Character> = Set("ぁぃぅぇぉゃゅょゎァィゥェォャュョヮ")
    /// ひらがなと，その母音を伸ばす小さいカタカナ(か → ァ・よ → ォ・ね → ェ)
    static let elongationMarks: [Character: Character] = {
        let rows: [(Character, String)] = [
            ("ァ", "あかさたなはまやらわがざだばぱぁゃゎ"), ("ィ", "いきしちにひみりぎじぢびぴぃ"), ("ゥ", "うくすつぬふむゆるぐずづぶぷぅゅゔ"),
            ("ェ", "えけせてねへめれげぜでべぺぇ"), ("ォ", "おこそとのほもよろをごぞどぼぽぉょ"),
        ]
        return Dictionary(uniqueKeysWithValues: rows.flatMap { mark, row in row.map { ($0, mark) } })
    }()
    /// 読みが促音で終わる数(いっ・はっ・ろっ・じゅっ・ひゃっ)のすぐ後に来てよい漢字．助数詞と位の漢字(8本・1分・10回・8千)．
    /// 促音のあとは か・さ・た・ぱ 行の音なので，その音で読む助数詞を並べる．読みがぱ行で始まる語をまとめて残すと，
    /// 「6日機」(日 を ぴ と読む)のような崩れも残るので，ぱ行で読む助数詞(本・分・杯・匹)も字で並べる
    static let counters: Set<Character> = Set(
        "回階個箇課科家戸件軒県巻貫缶館画角格期基機騎球級曲局斤区句系景稿校項港刻国羽"
            + "冊刷歳才札作策佐式室社車尺首種周週宿升勝章食色職審針進寸世隻席石節説戦銭線選双層曹艘足束族試失指"
            + "体対隊卓択反丁町兆張着通滴点店転頭等棟刀統斗灯党艇干傑"
            + "本分杯匹泊発歩編遍片票品服幅方報包鉢派敗班版筆拍俵篇波頁"
            + "千百十万億"
    )

    /// 候補のウィンドウに出さない候補か．エンジンの候補だけを見る
    public static func isBroken(_ candidate: Candidate) -> Bool {
        guard isEngineText(candidate) else { return false }
        return hasScriptBreak(Array(candidate.text)) || hasFragment(candidate) || hasNumberBeforeNonCounter(candidate)
            || hasKanjiAfterSokuonStem(candidate)
    }

    /// 拍の途中の字種の切り替え・小さいかなの位置・1 文字のカタカナ
    static func hasScriptBreak(_ characters: [Character]) -> Bool {
        for (index, character) in characters.enumerated() {
            let before = index > 0 ? characters[index - 1] : nil
            let after = index + 1 < characters.count ? characters[index + 1] : nil
            if smallKana.contains(character) || character == "ッ" {
                // 頭の小さいかなは，読みが小さいかなで始まる(かな入力で「ぁ」を打った)ときもあるので見ない
                guard let before else { continue }
                // ひらがなのすぐ後の小さいカタカナ(はッ・とゥ)，カタカナのすぐ後の小さいひらがな(シゃ)．
                // 語末で前のかなの母音を伸ばすもの(だよォ・かなァ・ねェ)は残す
                if isHiragana(before) && isKatakana(character) && !isElongation(character, before: before, after: after) { return true }
                if isKatakana(before) && isHiragana(character) { return true }
                // 漢字・数字・英字のすぐ後の小さいかな(自ャ・打ァ)．漢字のあとの「ッ」は，漢字が続くとき(三ッ星・良ッ書)を促音の切れ端で見る
                if isKanji(before) || before.isASCII || before.isNumber {
                    if character != "ッ" { return true }
                    if !kanjiBeforeSokuon.contains(before), let after, !isKanji(after) { return true }
                }
                // カタカナの「ッ」のすぐ後の「と」以外のひらがな(ザッしを・アッさり)
                if character == "ッ", isKatakana(before), let after, isHiragana(after), after != "と" { return true }
                continue
            }
            guard isKatakana(character), character != "ー", !"ヵヶ".contains(character) else { continue }
            // カタカナの「ン」から始まる並び(えンピつ)．語は「ン」から始まらない
            if character == "ン", let before, isHiragana(before) || isKanji(before) { return true }
            if let before, isKatakana(before) || before == "ー" { continue }
            if let after, isKatakana(after) || after == "ー" || smallKana.contains(after) { continue }
            let neighbors = [before, after].compactMap { $0 }
            guard neighbors.contains(where: { isHiragana($0) || isKanji($0) }) else { continue }
            if counterKatakana.contains(character), let before, before.isNumber || "〇一二三四五六七八九十百千万何数".contains(before) { continue }
            if placeKatakana.contains(character), let before, let after, isKanji(before), isKanji(after) { continue }
            if noteNames.contains(character), let after, "長短".contains(after) { continue }
            return true
        }
        return false
    }

    /// 2 番目から後ろの崩れた候補を除く．ほかの候補の順は変えない
    public static func cleaned(_ candidates: [Candidate]) -> [Candidate] {
        guard let first = candidates.first else { return [] }
        return [first] + candidates.dropFirst().filter { !isBroken($0) }
    }

    /// 候補の中の切れ端．語の区切りが分かるときは語の切れ目だけを，先頭の語を選び直した候補はその語の中の切れ目と後ろを，
    /// 分からないとき(文全体の候補から切り出した文節)はすべての字の間を見る．1 つの語(うっ血)は見ない
    private static func hasFragment(_ candidate: Candidate) -> Bool {
        let characters = Array(candidate.text)
        let words: [Int]?
        if candidate.origin == .combined, let head = candidate.learnedParts.first, candidate.text.hasPrefix(head.text) {
            words = wordBoundaries(of: head).map { $0 + [head.text.count] }
        } else {
            words = wordBoundaries(of: candidate)
        }
        let boundaries = words ?? Array(characters.indices.dropFirst())
        if boundaries.contains(where: { isFragment(characters, at: $0) }) { return true }
        // 「っ子」のように促音で始まる語に，1 文字のかなの語をつないだもの(い＋っ子・や＋っ子)．ちび＋っ子・売れ＋っ子 は残す．
        // 語の区切りが分かるときだけ見る(フッ素 のような 1 つの語を切らないため)
        guard let words else { return false }
        return zip([0] + words, words).contains { start, boundary in
            boundary + 1 < characters.count && boundary - start == 1 && isSmallTsu(characters[boundary]) && isKanji(characters[boundary + 1])
                && isKana(characters[start]) && (start == 0 || !isKanji(characters[start - 1]))
        }
    }


    /// 語末で，前のかなの母音を伸ばす小さいカタカナか(だよォ・かなァ)．とゥ・しェ は母音が違うので，拍の途中の切り替え
    private static func isElongation(_ character: Character, before: Character, after: Character?) -> Bool {
        guard elongationMarks[before] == character else { return false }
        return after.map { !isHiragana($0) } ?? true
    }

    /// 読みが促音で終わる数の語(はっ → 8)のすぐ後に，助数詞でない漢字の語が続くか(8精子)
    private static func hasNumberBeforeNonCounter(_ candidate: Candidate) -> Bool {
        guard let words = knownWords(of: candidate) else { return false }
        return zip(words, words.dropFirst()).contains { number, next in
            guard number.endsWithSokuon, !number.text.isEmpty, number.text.allSatisfy(isDigit), let head = next.text.first else { return false }
            return isKanji(head) && !counters.contains(head)
        }
    }

    /// 漢字と促音で終わる語(良っ・行っ)のすぐ後に，漢字で始まる語が続くか(良っ分・行っ分)．
    /// 促音で終わる活用の形(行っ)のあとには「た」「て」のようなかなが続き，漢字の語は続かない．
    /// 1 つの語(引っ越し・突っ込む・取っ手)と，強めの接頭の語(引っ＋越し・真っ＋白)・数(三っ)の後ろは当たらない
    private static func hasKanjiAfterSokuonStem(_ candidate: Candidate) -> Bool {
        guard let words = knownWords(of: candidate) else { return false }
        return zip(words, words.dropFirst()).contains { word, next in
            let characters = Array(word.text)
            guard characters.count >= 2, characters.last == "っ", let head = next.text.first else { return false }
            let stem = characters[characters.count - 2]
            return isKanji(stem) && !kanjiBeforeSokuon.contains(stem) && !emphaticKanji.contains(stem) && isKanji(head)
        }
    }

    /// 候補を作る語の並び．語をつないだ候補は元の語の並び(learnedParts)から作る．先頭の語を選び直した候補は，
    /// 残り(語の区切りが分からない)を 1 つの語として後ろに足す．分からなければ nil
    private static func knownWords(of candidate: Candidate) -> [Candidate.Word]? {
        if wordBoundaries(of: candidate) != nil { return candidate.words }
        guard candidate.origin == .combined, let head = candidate.learnedParts.first, wordBoundaries(of: head) != nil,
              candidate.text.hasPrefix(head.text) else { return nil }
        let parts = candidate.learnedParts
        if parts.allSatisfy({ wordBoundaries(of: $0) != nil }), parts.map(\.text).joined() == candidate.text {
            return parts.flatMap(\.words)
        }
        let rest = String(candidate.text.dropFirst(head.text.count))
        return head.words + (rest.isEmpty ? [] : [Candidate.Word(text: rest, readingCount: candidate.readingCount - head.readingCount)])
    }

    /// 語の切れ目の位置(字の数)．1 つの語なら空，語の区切りが分からなければ nil
    private static func wordBoundaries(of candidate: Candidate) -> [Int]? {
        guard !candidate.words.isEmpty, candidate.words.map(\.text).joined() == candidate.text else { return nil }
        return candidate.words.dropLast().reduce(into: [Int]()) { $0.append(($0.last ?? 0) + $1.text.count) }
    }

    /// characters[boundary] の前で，促音の切れ端が漢字とつながっているか
    private static func isFragment(_ characters: [Character], at boundary: Int) -> Bool {
        guard boundary >= 2, boundary < characters.count, isKanji(characters[boundary]) else { return false }
        let tsu = characters[boundary - 1]
        guard isSmallTsu(tsu) else { return false }
        let before = characters[boundary - 2]
        if isKanji(before) {
            // 漢字のあとのひらがなの「っ」は動詞の活用(引っ＋越し)．カタカナの「ッ」は真ッ赤・三ッ星のほかは崩れている(良ッ書)
            return tsu == "ッ" && !kanjiBeforeSokuon.contains(before)
        }
        guard isKana(before) else { return false }
        // 促音の前のかなの並び．漢字のすぐ後なら送りがな(開けっ＋放し)なので当たらない
        var start = boundary - 2
        while start > 0, isKana(characters[start - 1]) { start -= 1 }
        guard start == 0 || !isKanji(characters[start - 1]) else { return false }
        let prefix = String(characters[start..<boundary])
        return !emphaticPrefixes.contains(prefix) && !emphaticPrefixes.contains(hiragana(prefix))
    }

    /// エンジンが語をつないで作った候補か(記号・ユーザー辞書の語・字種の変換などは見ない)
    private static func isEngineText(_ candidate: Candidate) -> Bool {
        switch candidate.origin {
        case .engine, .combined, .sentencePart: true
        default: false
        }
    }

    private static func isSmallTsu(_ character: Character) -> Bool { character == "っ" || character == "ッ" }

    private static func isDigit(_ character: Character) -> Bool { ("0"..."9").contains(character) || ("０"..."９").contains(character) }

    /// カタカナをひらがなにした文字列(強めの接頭の語をカタカナで書いたもの「ブッ」を「ぶっ」として引くため)
    private static func hiragana(_ text: String) -> String {
        String(String.UnicodeScalarView(text.unicodeScalars.map { (0x30A1...0x30F6).contains($0.value) ? Unicode.Scalar($0.value - 0x60) ?? $0 : $0 }))
    }

    private static func isKatakana(_ character: Character) -> Bool {
        character.unicodeScalars.allSatisfy { (0x30A1...0x30FA).contains($0.value) || $0.value == 0x30FC }
    }

    private static func isHiragana(_ character: Character) -> Bool {
        character.unicodeScalars.allSatisfy { (0x3041...0x3096).contains($0.value) }
    }

    private static func isKana(_ character: Character) -> Bool {
        character == "ー" || character.unicodeScalars.allSatisfy { (0x3041...0x3096).contains($0.value) || (0x30A1...0x30FA).contains($0.value) }
    }

    private static func isKanji(_ character: Character) -> Bool {
        character == "々" || character.unicodeScalars.allSatisfy {
            (0x4E00...0x9FFF).contains($0.value) || (0x3400...0x4DBF).contains($0.value) || (0xF900...0xFAFF).contains($0.value)
                || (0x20000...0x2FA1F).contains($0.value)
        }
    }
}
