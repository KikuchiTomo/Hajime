/// 変換候補の出どころ．確定したときに何をするか(学習するか，など)が変わる．
public enum CandidateOrigin: Sendable, Equatable {
    /// 変換エンジンの候補．id はエンジンのアダプタが自分の候補を引くための番号
    case engine(id: Int)
    /// タイプミスの補正(R-02)
    case correction
    /// 打ったままの文字列(補正を取り消すときの候補)
    case asTyped
    /// 英単語にした語(「demo」)を，打ったキーをローマ字として読んだかな(でも)で変換したもの．学習には使わない
    case romajiReading
    /// 再変換で，選んだ文字の別の読み(「君」の くん に対する きみ)を変換したもの．学習には使わない
    case otherReading
    /// 文字の種類の変換(R-03)
    case variant(ScriptVariant)
    /// 文全体の候補から切り出した文節．学習には使わない
    case sentencePart
    /// 複数の候補をつないだもの(文節格子の全体など)
    case combined
    /// 読みから引いた記号(SymbolDictionary)と日付(DateExpressions)
    case symbol
    /// 読みと同じ読みの絵文字(設定の「絵文字に変換」)．置き場所は EmojiPlacement が決め，第 1 候補にはしない．
    /// 確定すると，その読みで選んだことを覚える(EmojiLooking.didCommit)
    case emoji
    /// 利用者が登録した語
    case userDictionary
    /// 連想変換の一覧から選んだ語(R-18)．学習には使わない
    case association
    /// 読みで呼び出すコマンド(LauncherCommand の id と種類)．選んで確定すると文字を入れずにコマンドを動かす．第 1 候補にはしない．
    /// 種類は候補のウィンドウでアイコンを描き分けるのに使う
    case command(id: String, kind: LauncherCommand.Kind)
}

/// 候補ひとつ．readingCount は，この候補が読みの先頭から何文字ぶんを置き換えるか．
/// score はエンジンが付けた対数尤度で，大きいほどよい．エンジン以外の候補は 0
public struct Candidate: Sendable, Equatable {
    /// 候補の末尾の語．読みの何文字ぶんが，候補の何文字になったか
    public struct TrailingWord: Sendable, Equatable {
        public var readingCount: Int
        public var textCount: Int

        public init(readingCount: Int, textCount: Int) {
            self.readingCount = readingCount
            self.textCount = textCount
        }
    }

    /// エンジンの辞書の語ひとつ．辞書には「な人だ」「を立てる」のように，助詞や助動詞と次の語をつないだ語もある
    public struct Word: Sendable, Equatable {
        public var text: String
        public var readingCount: Int
        /// 助詞で始まる語か(「はいい」「を立てる」)
        public var startsWithParticle: Bool
        /// 助詞で終わる語か(「があれば」)
        public var endsWithParticle: Bool
        /// 名詞などの自立語で始まる語か(ひらがなで書く「ところ」「こと」も含む)
        public var startsWithNoun: Bool
        /// 名詞のほかの自立語(動詞・形容詞・副詞・連体詞・接続詞)で始まる語か(「ある」「いい」「また」)
        public var startsWithPredicate: Bool
        /// 前の語の活用した形に付く助詞(接続助詞「て」「で」「ば」)で始まる語か(「読ん｜で」と切らないため)
        public var startsWithConjunctiveParticle: Bool
        /// 文の終わりに付く助詞(終助詞「ね」「よ」「わ」)で終わる語か
        public var endsWithSentenceFinalParticle: Bool
        /// 助詞と助動詞(付属語)だけでできた語か(「が」「です」「にも」)．文節の中の名詞を絵文字にするとき，後ろが付属語だけかを見る
        public var isFunctionWord: Bool
        /// 一般名詞の語か(「家」「花」．代名詞・副詞にもなる名詞・固有名詞は含まない)．左の文脈の無い 1 語の第 1 候補を決めるのに使う(ContextlessNoun)
        public var isCommonNoun: Bool
        /// 固有名詞なら，その種類．直した名前を，ほかの文の同じ種類の名前にだけ使うのに使う(文脈学習)
        public var nameKind: NameKind?
        /// 読みが促音で終わる語か(数の「いっ」「はっ」「じゅっ」)．数のあとに助数詞でない語が続く崩れた候補(8精子)を見分けるのに使う
        public var endsWithSokuon: Bool
        /// 動詞か形容詞で終わる語か(「寝」「早く寝」「良」)．文の終わりとして成り立つかを見るのに使う(SentenceEnding)
        public var endsWithInflectedWord: Bool
        /// 後ろの名詞にかからない形で終わる語か(副詞，形容詞の連用形，です・ます・だ，て・で)．同じく SentenceEnding で使う
        public var cannotModifyNoun: Bool

        public init(
            text: String, readingCount: Int, startsWithParticle: Bool = false, endsWithParticle: Bool = false,
            startsWithNoun: Bool = false, startsWithPredicate: Bool = false,
            startsWithConjunctiveParticle: Bool = false, endsWithSentenceFinalParticle: Bool = false, isFunctionWord: Bool = false,
            isCommonNoun: Bool = false, endsWithSokuon: Bool = false, nameKind: NameKind? = nil,
            endsWithInflectedWord: Bool = false, cannotModifyNoun: Bool = false
        ) {
            self.text = text
            self.readingCount = readingCount
            self.startsWithParticle = startsWithParticle
            self.endsWithParticle = endsWithParticle
            self.startsWithNoun = startsWithNoun
            self.startsWithPredicate = startsWithPredicate
            self.startsWithConjunctiveParticle = startsWithConjunctiveParticle
            self.endsWithSentenceFinalParticle = endsWithSentenceFinalParticle
            self.isFunctionWord = isFunctionWord
            self.isCommonNoun = isCommonNoun
            self.nameKind = nameKind
            self.endsWithSokuon = endsWithSokuon
            self.endsWithInflectedWord = endsWithInflectedWord
            self.cannotModifyNoun = cannotModifyNoun
        }
    }

    public var text: String
    public var readingCount: Int
    public var origin: CandidateOrigin
    public var score: Double
    /// 末尾の語(エンジンが語の区切りを教えるときだけ)．打っている途中の語をかなのまま見せるのに使う
    public var trailingWord: TrailingWord?
    /// 候補を作る語の並び(エンジンが語の区切りを教えるときだけ)．文節に分けるのに使う(ClauseSplitter)
    public var words: [Word]
    /// 1 語だけの入力で，語が切れる見込みと文がここで終わる見込みの両方が選んだ候補か(CombinedSelectionJob)．
    /// 点で決めた答えなので，あとの決まり(ContextlessNoun)で 1 番目を替えない
    public var isWordEndChoice = false
    /// 確定したときに代わりに学習する元の語(エンジンの候補)．先頭の語を選び直して残りをつないだ候補(origin が combined)は，
    /// それ自体はエンジンの候補でないので，元の語を学ぶ(「にちじを」で 日児を を選んだら 日児 を学ぶ)
    public var learnedParts: [Candidate] = []
    /// 確定した履歴(学習)にある語句か．エンジンが学習から引いた語だけでできているとき true．入力中の予測で履歴にあるものを先に出すのに使う
    public var isLearned = false
    /// 辞書の 1 語だけでできた候補の，辞書の中での値(対数．大きいほどよく使う)．語をつないだ候補と，エンジンのほかの候補では nil．
    /// score は文の候補では語のつながりの点も含むので，同じ読みの語どうしを比べるときはこちらを使う
    public var dictionaryValue: Double?
    /// 語句全体の読み(ひらがな)．続く語句の予測(KanaKanjiConverting.predictions)で，エンジンが読みを教えるときだけ入る．
    /// 予測を選んで読みを補うのに使う(打った読みより長い)．無ければ nil
    public var reading: String?
    /// 利用者が決めたとおりの位置に出す候補か(登録した読みを全部打ったときの登録した語・取り込んだ辞書の短縮よみ・コマンド)．
    /// 前後の語や点数で並べ替えるときも，この候補の位置は変えない(placesRestored)
    public var keepsPlace = false
    /// ユーザー辞書の語に利用者が付けたコメント．候補のウィンドウで語の横に出し，押すとコメントを入れる．無ければ nil
    public var comment: String?

    public init(text: String, readingCount: Int, origin: CandidateOrigin, score: Double = 0, trailingWord: TrailingWord? = nil, words: [Word] = []) {
        self.text = text
        self.readingCount = readingCount
        self.origin = origin
        self.score = score
        self.trailingWord = trailingWord
        self.words = words
    }

    /// 変換エンジンが出した候補か．確定したときに学習に使うのはこれだけ
    public var isFromEngine: Bool {
        if case .engine = origin { true } else { false }
    }

    /// 確定したときに学習に渡すものがあるか(エンジンの候補か，学習する元の語を持つか，読みで選んだことを覚える絵文字)
    public var isLearnable: Bool { isFromEngine || origin == .emoji || learnedParts.contains(where: \.isFromEngine) }

    /// コマンドの候補なら，そのコマンドの id
    public var commandID: String? {
        if case .command(let id, _) = origin { id } else { nil }
    }

    /// コマンドの候補なら，そのコマンドの種類
    public var commandKind: LauncherCommand.Kind? {
        if case .command(_, let kind) = origin { kind } else { nil }
    }
}

extension [Candidate] {
    /// 並べ替えたあとの並びで，位置を変えない候補(Candidate.keepsPlace)を original での位置に戻す
    public func placesRestored(from original: [Candidate]) -> [Candidate] {
        let kept = original.enumerated().filter(\.element.keepsPlace)
        guard !kept.isEmpty else { return self }
        let texts = Set(kept.map(\.element.text))
        var result = filter { !texts.contains($0.text) }
        for (index, candidate) in kept { result.insert(candidate, at: Swift.min(index, result.count)) }
        return result
    }
}

extension Candidate: CustomStringConvertible, CustomDebugStringConvertible {
    // 候補の文字列は入力内容そのものなので，ログには長さだけを出す
    public var description: String { "Candidate(length: \(text.count), readingCount: \(readingCount), origin: \(origin))" }
    public var debugDescription: String { description }
}
