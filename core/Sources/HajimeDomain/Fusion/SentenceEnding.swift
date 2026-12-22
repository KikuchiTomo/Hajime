/// 文がそこで終わるとき，続きが要る形の漢字で終わる候補(すぐに寝)に対して，終助詞のかなで終わる文(すぐにね)の候補を作る規則．
/// 変換器の候補には，終わりだけをかなにした文が無いことがある．どちらを 1 番目にするかは，文末の点を混ぜて決める(SentenceEndMixture)
///
/// 終助詞のかなとして読めるかは，終わりの語の品詞と活用の形，その前の語とのつながりで見る．
/// - 終わりの語が動詞か形容詞で，漢字で終わる: 終止形と命令形は必ずかなで終わるので(寝る・寝ろ・良い)，漢字で終わるのは続きの要る形(連用形・未然形・語幹)．
///   読みの終わりが終助詞として読めて，その前が助詞か，名詞にかからない形なら，かなの文も候補にする．名詞に付いた動詞(二度寝)は 1 つの名詞なので作らない
/// - 終わりの語が名詞で，その前の語が名詞にかからない形(副詞，形容詞の連用形，です・ます・だ，て・で): 名詞では文にならない(早く世)ので，かなの文も候補にする．
///   連体の形・名詞・「の」「は」のあとの名詞(いい根・今日の夜・漢字の差・これは値)では作らない
/// - 終助詞 1 字がカタカナになった文(君もゾ)でも作る
public enum SentenceEnding {
    /// 替えた文と，その終わりのかな
    public struct Proposal: Sendable, Equatable {
        public var text: String
        public var ending: String
        /// 辞書の 1 語の中に前の語も入っていて(早く寝)，前の語が分からないときの，終わりより前の表記と読みの長さ．
        /// この表記を読みにそろえた語の並びを acceptsHead で確かめる
        public var uncheckedHead: Head?
    }

    public struct Head: Sendable, Equatable {
        public var text: String
        public var readingCount: Int

        public init(text: String, readingCount: Int) {
            self.text = text
            self.readingCount = readingCount
        }
    }

    /// 終わりをかなに替える案．替えなくてよければ nil
    public static func proposal(for candidate: Candidate, reading: String, endings: [String] = DefaultSettings.sentenceFinalEndings) -> Proposal? {
        // 語の並びが文と合わなければ，終わりの語の範囲が分からない
        guard candidate.readingCount == reading.count, let last = candidate.words.last,
              candidate.words.reduce(0, { $0 + $1.readingCount }) == reading.count, candidate.words.map(\.text).joined() == candidate.text else { return nil }
        let whole = String(reading.suffix(last.readingCount))
        // 終助詞 1 字だけがカタカナになった文(君もゾ)．カタカナの語の続きかもしれないとき(前もカタカナ)は替えない
        if last.text.count == 1, last.text == KanaWidth.katakana(from: whole), endings.contains(whole),
           let before = candidate.text.dropLast().last, !isKatakana(before) {
            return Proposal(text: String(candidate.text.dropLast()) + whole, ending: whole)
        }
        guard isKanji(candidate.text.last) else { return nil }
        if endings.contains(whole) {
            // 助詞とつないだ名詞(少し + の差)は，前の語でなく助詞を受けるので替えない
            guard let previous = candidate.words.dropLast().last,
                  last.endsWithInflectedWord ? acceptsHead([previous]) : last.startsWithNoun && previous.cannotModifyNoun else { return nil }
            return Proposal(text: String(candidate.text.dropLast(last.text.count)) + whole, ending: whole)
        }
        // 前の語とつないだ辞書の語(早く寝，に寝)．終わりの漢字 1 字が，読みの終わりの 1 字にあたるとみて替える
        guard last.endsWithInflectedWord, last.text.count > 1, let ending = reading.last.map(String.init), endings.contains(ending) else { return nil }
        let head = String(candidate.text.dropLast())
        // 助詞とつないだ語(に寝)は，助詞のあとの動詞なので確かめなくてよい
        let isParticleHead = last.startsWithParticle && last.text.count == last.readingCount && last.text.dropLast() == whole.dropLast()
        return Proposal(text: head + ending, ending: ending, uncheckedHead: isParticleHead ? nil : Head(text: head, readingCount: reading.count - 1))
    }

    /// 終わりより前の語の並びから，続く漢字の動詞を終助詞として読めるか．
    /// 名詞や動詞の連用形に付いた動詞(二度寝，添い寝，一人寝)は全体で 1 つの名詞なので，かなにしない
    public static func acceptsHead(_ words: [Candidate.Word]) -> Bool {
        words.last.map { $0.cannotModifyNoun || $0.endsWithParticle } ?? false
    }

    /// 言い切りの文(待つ)に終助詞(ね)を付けた候補．変換器が「待 + つね」のように切って，終助詞で終わる文として返さないときに使う．学習には使わない
    public static func appending(_ ending: String, to predicate: Candidate) -> Candidate {
        let particle = Candidate.Word(text: ending, readingCount: ending.count, startsWithParticle: true, endsWithParticle: true,
                                      endsWithSentenceFinalParticle: true, isFunctionWord: true)
        return Candidate(text: predicate.text + ending, readingCount: predicate.readingCount + ending.count, origin: .combined, score: predicate.score,
                         trailingWord: .init(readingCount: ending.count, textCount: ending.count), words: predicate.words + [particle])
    }

    /// 終わりだけを替えた候補．エンジンに，終助詞で終わる同じ表記の候補が無いときに使う．エンジンの候補ではないので学習には使わない
    public static func replacing(_ candidate: Candidate, with proposal: Proposal) -> Candidate? {
        guard var last = candidate.words.last else { return nil }
        let head = candidate.words.dropLast()
        last.text = String(proposal.text.dropFirst(head.reduce(0) { $0 + $1.text.count }))
        last.endsWithParticle = true
        last.endsWithSentenceFinalParticle = true
        last.endsWithInflectedWord = false
        last.cannotModifyNoun = false
        if last.text == proposal.ending {
            last = Candidate.Word(text: last.text, readingCount: last.readingCount, startsWithParticle: true, endsWithParticle: true,
                                  endsWithSentenceFinalParticle: true, isFunctionWord: true)
        }
        return Candidate(text: proposal.text, readingCount: candidate.readingCount, origin: .combined, score: candidate.score,
                         trailingWord: .init(readingCount: last.readingCount, textCount: last.text.count), words: head + [last])
    }

    /// 読みの終わりの終助詞(いちばん長いもの)．無ければ nil
    public static func ending(of reading: String, endings: [String] = DefaultSettings.sentenceFinalEndings) -> String? {
        endings.filter { reading.count > $0.count && reading.hasSuffix($0) }.max { $0.count < $1.count }
    }

    /// 入力の全体が 1 語の固有名詞か(松野，高岩)．前の文が続いていないとき，名前だけを打ったのか，終助詞で終わる文(待つの，高いわ)を打ったのかは
    /// 読みからは決まらないので，1 番目を変えず，終助詞で終わる文を 2 番目に出す
    /// - Parameter preceding: 入力位置の前の文字
    public static func isWholeName(_ candidate: Candidate, preceding: String) -> Bool {
        guard candidate.words.count == 1, candidate.words[0].isProperNoun else { return false }
        return preceding.last.map { $0.isNewline || DefaultSettings.languageModelSentenceEnds.contains($0) } ?? true
    }

    /// 1 番目を変えずに，found を 2 番目に置いた並び
    public static func placingSecond(_ found: Candidate, in candidates: [Candidate]) -> [Candidate] {
        guard let first = candidates.first, first.text != found.text else { return candidates }
        return [first, found] + candidates.dropFirst().filter { $0.text != found.text || $0.readingCount != found.readingCount }
    }

    /// 言い切りの形の終わりの字．動詞の終止形(ウ段)，形容詞の終止形(い)，過去(た・だ)
    private static let predicateEndings: Set<Character> = ["う", "く", "ぐ", "す", "つ", "ぬ", "ぶ", "む", "る", "い", "た", "だ"]

    /// 文を終われる形の 1 番目(first)に対して，文末の点で比べてよい候補か．終助詞で終わり，その前の部分が 1 番目と違う文(高岩 に対する 高いわ，機能さ に対する 昨日さ)．
    /// 終わりの名詞をかなにしただけの文(あの世 に対する あのよ)と，読みのままの文は，どちらも文を終われて「。」の点では決められないので，比べない
    public static func isRival(_ candidate: Candidate, of first: Candidate, reading: String) -> Bool {
        // 終わりの語の品詞は見ない．変換は「昨日さ」の さ を する の活用，「高いわ」の いわ を 言わ のように切ることがあり，同じ字でも品詞が決まらない
        guard candidate.readingCount == reading.count, candidate.text != reading,
              let ending = ending(of: reading), candidate.text.hasSuffix(ending) else { return false }
        let head = candidate.text.dropLast(ending.count)
        guard !first.text.hasPrefix(head) else { return false }
        // 1 番目も終助詞で終わるなら(機能さ)，前の語の違いを比べる．1 番目が名詞で終わるなら，言い切り + 終助詞の文とだけ比べる．
        // 名詞 + 終助詞(朝か)まで比べると，名前(朝霞)がかなの混じった文に替わる
        // 1 番目が読みのままのとき(いちよ)も，終助詞で終わるとは決まらないので，言い切り + 終助詞の文とだけ比べる
        return (first.text != reading && first.text.hasSuffix(ending)) || head.last.map(predicateEndings.contains) == true
    }

    private static func isKatakana(_ character: Character) -> Bool {
        character.unicodeScalars.contains { (0x30A1...0x30FC).contains($0.value) }
    }

    private static func isKanji(_ character: Character?) -> Bool {
        character?.unicodeScalars.contains { $0.properties.isIdeographic } ?? false
    }
}
