/// 句がそのまま 1 語になっている語(「私は自分」「今日の午後」「この本」)を，語の中の文節の切れ目で分ける．
///
/// 変換器の辞書には，助詞をはさんだ句が 1 語として入っている．そのまま文節にすると「私は自分の」が 1 つの文節になり，
/// 「自分」だけを選び直せない．次の切れ目のうち，語の字と読みから読みの位置が 1 通りに決まるものだけで分ける
/// - 漢字・カタカナなどにはさまれた助詞(「は」「が」「を」「に」「から」「には」など)のあと
/// - 「の」は，前後のどちらかが 2 字以上のときだけ(「男の子」「目の前」は 1 語のまま)
/// - 漢字・カタカナなどにはさまれた，名詞に続く形の終わり(「大きな｜結果」「楽しい｜イベント」「賢い｜子」「同じ｜質問」)と「少し」のあと．
///   「い」は形容詞の漢字のあとだけ(「思い出」「使い方」の「い」は動詞の連用形)
/// - 語の頭の「この」「その」「あの」「どの」のあと(「この世」「その他」は 1 語のまま)
///
/// 助詞と同じ字でも語の一部のもの(「我が家」「自由が丘」「死に神」「茹で卵」「冷や汗」「お気に入り」)では分けない
enum PhraseWordSplitter {
    /// reading は words の読み(words が読みの頭の部分だけのときは，その先が続いていてよい)．読みが足りなければ words のまま
    static func split(_ words: [Candidate.Word], reading: String) -> [Candidate.Word] {
        // 語の中のカタカナは，ひらがなに直して読みと比べる
        let characters = Array(KanaWidth.hiragana(from: reading))
        guard words.reduce(0, { $0 + $1.readingCount }) <= characters.count else { return words }
        var result: [Candidate.Word] = []
        var start = 0
        for word in words {
            result += parts(of: word, reading: Array(characters[start..<start + word.readingCount]))
            start += word.readingCount
        }
        return result
    }

    /// 同じ種類の字の並び．かな(ひらがな・カタカナ)は読みと同じ字になる
    private struct Run {
        var characters: [Character]
        var isHiragana: Bool
        /// 読みの中での字(ひらがな)．漢字・英数字などは読みが決まらないので nil
        var kana: [Character]?
    }

    private static func parts(of word: Candidate.Word, reading: [Character]) -> [Candidate.Word] {
        let runs = characterRuns(of: Array(word.text))
        guard runs.count >= 2 else { return [word] }
        // afterParticle: 助詞のあとの切れ目か(前の部分が助詞で終わる)．startsNoun: 前の部分が文節を始める語(「この」)か
        var cuts: [(text: Int, reading: Int, afterParticle: Bool, startsNoun: Bool)] = []
        var textOffset = 0
        for index in runs.indices.dropLast() {
            textOffset += runs[index].characters.count
            // 「この世」「その他」は 1 語
            let afterDemonstrative = index == 0 && !word.startsWithParticle && demonstratives.contains(String(runs[index].characters))
                && !(runs.count == 2 && runs[1].characters.count == 1 && wordsAfterDemonstrative.contains(runs[1].characters[0]))
            let particle = !afterDemonstrative && isParticle(at: index, in: runs)
            guard afterDemonstrative || particle || isAdnominalEnding(at: index, in: runs) else { continue }
            let positions = readingPositions(after: index, runs: runs, reading: reading)
            guard positions.count == 1, let position = positions.first, position > (cuts.last?.reading ?? 0) else { continue }
            cuts.append((textOffset, position, particle, afterDemonstrative))
        }
        guard !cuts.isEmpty else { return [word] }
        let text = Array(word.text)
        var parts: [Candidate.Word] = []
        var textStart = 0, readingStart = 0
        for (index, cut) in (cuts + [(text: text.count, reading: reading.count, afterParticle: false, startsNoun: false)]).enumerated() {
            let isFirst = index == 0, isLast = index == cuts.count
            // 後ろの部分は漢字などで始まるので，品詞の印が無くても新しい文節を始める．「この」は名詞と同じく文節を始める
            parts.append(Candidate.Word(
                text: String(text[textStart..<cut.text]), readingCount: cut.reading - readingStart,
                startsWithParticle: isFirst && word.startsWithParticle, endsWithParticle: isLast ? word.endsWithParticle : cut.afterParticle,
                startsWithNoun: isFirst && (word.startsWithNoun || cut.startsNoun), startsWithPredicate: isFirst && word.startsWithPredicate,
                startsWithConjunctiveParticle: isFirst && word.startsWithConjunctiveParticle,
                endsWithSentenceFinalParticle: isLast && word.endsWithSentenceFinalParticle,
                isCommonNoun: isFirst && word.isCommonNoun, endsWithSokuon: isLast && word.endsWithSokuon, nameKind: isFirst ? word.nameKind : nil))
            textStart = cut.text
            readingStart = cut.reading
        }
        return parts
    }

    /// 漢字・カタカナなどにはさまれたひらがなが助詞か(「私は自分」の「は」)
    private static func isParticle(at index: Int, in runs: [Run]) -> Bool {
        guard index >= 1, index + 1 < runs.count, runs[index].isHiragana else { return false }
        let before = runs[index - 1].characters, after = runs[index + 1].characters
        let text = String(runs[index].characters)
        // 「男の子」「目の前」「世の中」は 1 語．前に字が続いていても同じ(「水彩画像の具」「初日の出」)
        if text == "の" {
            if after.count == 1, let last = before.last, wordsWithNo.contains(String([last, after[0]])) { return false }
            return before.count >= 2 || after.count >= 2
        }
        guard particles.contains(text) else { return false }
        if text == "が" {
            // 「我が家」「我が国」と，地名(「自由が丘」「霞が関」)
            if before == ["我"] { return false }
            if index + 2 == runs.count, after.count == 1, placeNameEndings.contains(after[0]) { return false }
        }
        // 「冷や汗」「冷や奴」
        if text == "や", before.last == "冷" { return false }
        // 動詞の連用形の終わり(「死に神」「茹で卵」「撫で肩」)と，「お気に入り」
        if text == "に", before.last == "死" || before == ["気"] { return false }
        if text == "で", let last = before.last, stemsEndingWithDe.contains(last) { return false }
        return true
    }

    /// 漢字・カタカナなどにはさまれたひらがなが，名詞に続く形の終わりか(「大きな結果」の「きな」，「楽しいイベント」の「しい」，
    /// 「賢い子」の「い」，「同じ質問」の「じ」)．副詞の「少し」も同じに扱う
    private static func isAdnominalEnding(at index: Int, in runs: [Run]) -> Bool {
        guard index >= 1, index + 1 < runs.count, runs[index].isHiragana, let last = runs[index - 1].characters.last else { return false }
        let text = String(runs[index].characters)
        switch text {
        case "な": return !stemsEndingWithNa.contains(last)
        case "い": return adjectiveStems.contains(last)
        case "じ": return last == "同"
        case "し": return last == "少"
        default: return adnominalEndings.contains(text)
        }
    }

    /// runs[0...index] を読みの先頭から当てたときの終わりの位置のうち，残りも読みの終わりまで当てはまるもの
    private static func readingPositions(after index: Int, runs: [Run], reading: [Character]) -> [Int] {
        guard reading.count >= 2 else { return [] }
        let forward = reachable(Array(runs[...index]), in: reading)
        let backward = reachable(runs[(index + 1)...].reversed().map { Run(characters: $0.characters.reversed(), isHiragana: $0.isHiragana, kana: $0.kana?.reversed()) },
                                 in: reading.reversed())
        return (1..<reading.count).filter { forward[$0] && backward[reading.count - $0] }
    }

    /// runs を読みの先頭から順に当てたときに，終わりうる位置．かなは読みと同じ字，漢字などは 1 字につき 1 字以上の読み
    private static func reachable(_ runs: [Run], in reading: [Character]) -> [Bool] {
        var current = [Bool](repeating: false, count: reading.count + 1)
        current[0] = true
        for run in runs {
            var next = [Bool](repeating: false, count: reading.count + 1)
            if let kana = run.kana {
                for start in current.indices where current[start] && start + kana.count <= reading.count
                    && reading[start..<start + kana.count].elementsEqual(kana) {
                    next[start + kana.count] = true
                }
            } else if let first = current.firstIndex(of: true), first + run.characters.count <= reading.count {
                for end in (first + run.characters.count)...reading.count { next[end] = true }
            }
            current = next
        }
        return current
    }

    private static func characterRuns(of characters: [Character]) -> [Run] {
        var runs: [Run] = []
        for character in characters {
            let hiragana = isHiragana(character), katakana = isKatakana(character)
            let kana: Character? = hiragana ? character : katakana ? KanaWidth.hiragana(from: String(character)).first : nil
            if let last = runs.last, last.isHiragana == hiragana, (last.kana != nil) == (kana != nil) {
                runs[runs.count - 1].characters.append(character)
                if let kana { runs[runs.count - 1].kana?.append(kana) }
            } else {
                runs.append(Run(characters: [character], isHiragana: hiragana, kana: kana.map { [$0] }))
            }
        }
        return runs
    }

    private static func isHiragana(_ character: Character) -> Bool {
        character.unicodeScalars.allSatisfy { (0x3041...0x3096).contains($0.value) }
    }

    private static func isKatakana(_ character: Character) -> Bool {
        character.unicodeScalars.allSatisfy { (0x30A1...0x30FA).contains($0.value) || $0 == "ー" }
    }

    /// 語の中で，漢字・カタカナなどにはさまれていれば助詞とみる字(「の」は別に決める)
    private static let particles: Set<String> = [
        "は", "が", "を", "に", "で", "と", "へ", "も", "や", "から", "まで", "より", "には", "では", "とは", "にも", "でも", "へは", "への", "との", "での",
        "からの", "までの", "とも",
    ]
    /// 「の」をはさんで 1 語になる字の組(「画像の具」「日の出」「男の子」)
    private static let wordsWithNo: Set<String> = ["絵具", "日出", "日丸", "男子", "女子", "天川", "竹子", "茶間", "床間", "木実", "世中", "目前", "菜花", "虎巻", "火車", "手平", "山手"]
    /// 語の頭にあれば，そのあとで文節を分ける連体詞
    private static let demonstratives: Set<String> = ["この", "その", "あの", "どの"]
    /// 連体詞と合わせて 1 語になる字(「この世」「あの世」「その他」)
    private static let wordsAfterDemonstrative: Set<Character> = ["世", "他"]
    /// 名詞に続く形の終わりのかな(「大きな」「小さな」「色んな」「静かな」「穏やかな」「明らかな」「楽しい」)
    private static let adnominalEndings: Set<String> = ["きな", "さな", "んな", "かな", "やかな", "らかな", "しい"]
    /// 「な」が語の一部になる漢字(「少な目」「危な気」「幼な子」「夜な夜な」)
    private static let stemsEndingWithNa: Set<Character> = ["少", "危", "幼", "夜"]
    /// 「い」で終わる形容詞の漢字(「賢い」「青い」「高い」)．動詞の連用形(「思い」「使い」「買い」)の漢字は入れない
    private static let adjectiveStems: Set<Character> = Set("賢青赤白黒高低長短広狭深浅強弱早速遅近遠古若良悪安多無熱暑寒暗軽重太細厚薄濃硬固堅甘辛苦渋痛痒怖恐凄偉旨丸円鋭鈍荒粗緩脆醜憎尊幼酷淡清眠")
    /// 「が」のあとに続く地名の終わりの字(「自由が丘」「霞が関」「関が原」)
    private static let placeNameEndings: Set<Character> = ["丘", "関", "原", "島", "浜", "崎", "谷", "池", "峰", "岳", "淵", "浦", "森", "岡", "台", "瀬", "根", "窪", "辻", "代"]
    /// 連用形が「で」で終わる動詞の漢字(「茹で」「撫で」「出で」「愛で」「秀で」「詣で」「奏で」)
    private static let stemsEndingWithDe: Set<Character> = ["茹", "撫", "出", "愛", "秀", "詣", "奏"]
}
