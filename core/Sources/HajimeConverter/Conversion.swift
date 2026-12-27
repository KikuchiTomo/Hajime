import HajimeDomain

/// 変換の候補の語
public struct ConvertedWord: Sendable, Equatable {
    public var surface: String
    /// 読み(カタカナ)
    public var ruby: String
    public var leftClass: Int
    public var rightClass: Int
    /// 意味の番号(無ければ noMeaning)
    public var meaning: Int
    /// 語の値(大きいほどよい．辞書のコストの符号を変えたもの)
    public var value: Float
    public var isLearned = false
    public var isFromUserDictionary = false

    public init(surface: String, ruby: String, leftClass: Int, rightClass: Int, meaning: Int, value: Float) {
        self.surface = surface
        self.ruby = ruby
        self.leftClass = leftClass
        self.rightClass = rightClass
        self.meaning = meaning
        self.value = value
    }
}

/// 変換の候補．値は大きいほどよい(今のエンジンの値と同じ向きにして，境目の設定をそのまま使えるようにする)
public struct ConvertedCandidate: Sendable, Equatable {
    public enum Kind: Sendable, Equatable {
        /// 読み全体の文
        case sentence
        /// 読みの頭の文節
        case clause
        /// 読みの頭から始まる辞書の語
        case word
        /// 読みをそのままカタカナ・ひらがな・大文字にしたもの
        case asTyped
        /// 数・日付などの特別な候補
        case special
    }

    public var text: String
    public var value: Float
    /// 読みの何字ぶんか
    public var readingCount: Int
    public var words: [ConvertedWord]
    public var kind: Kind

    public init(text: String, value: Float, readingCount: Int, words: [ConvertedWord], kind: Kind) {
        self.text = text
        self.value = value
        self.readingCount = readingCount
        self.words = words
        self.kind = kind
    }
}

/// 読み全体の変換の結果．main は文全体の候補・頭の文節・頭の語・付け足しの候補をこの順に並べたもの．firstClauses は頭の文節だけ
public struct ConversionResult: Sendable, Equatable {
    public var main: [ConvertedCandidate]
    public var firstClauses: [ConvertedCandidate]
}

/// 文全体の候補・頭の文節・頭の語を，候補の一覧の形にまとめる(今のエンジンの一覧と同じ並べ方)
public struct CandidateAssembly: Sendable {
    public struct Settings: Sendable {
        /// 文全体の候補と頭の文節の候補の数
        public var sentenceCount: Int
        public var clauseCount: Int
        /// 特別な候補を頭の語の並びのどこに入れるか
        public var specialIndex: Int
        /// 読みのままの候補の値(カタカナ・ひらがな・大文字)と，その品詞と意味の番号
        public var katakanaValue: Float
        public var hiraganaValue: Float
        public var uppercasedValue: Float
        public var asTypedClass: Int
        public var asTypedMeaning: Int
        /// カタカナの語らしさ: この字があればカタカナの値に掛ける数(小さいほどカタカナの候補が上に来る)
        public var katakanaFactors: [(characters: String, factor: Float)]
        public var noMeaning: Int

        public init(sentenceCount: Int, clauseCount: Int, specialIndex: Int, katakanaValue: Float, hiraganaValue: Float, uppercasedValue: Float,
                    asTypedClass: Int, asTypedMeaning: Int, katakanaFactors: [(characters: String, factor: Float)], noMeaning: Int) {
            self.sentenceCount = sentenceCount
            self.clauseCount = clauseCount
            self.specialIndex = specialIndex
            self.katakanaValue = katakanaValue
            self.hiraganaValue = hiraganaValue
            self.uppercasedValue = uppercasedValue
            self.asTypedClass = asTypedClass
            self.asTypedMeaning = asTypedMeaning
            self.katakanaFactors = katakanaFactors
            self.noMeaning = noMeaning
        }
    }

    public var settings: Settings

    public init(settings: Settings) {
        self.settings = settings
    }

    /// - Parameters:
    ///   - sentences: 文全体の経路と，並べ直したあとの値(大きいほどよい)
    ///   - paths: 頭の文節を取り出す経路(探索で残ったもの)
    ///   - clauseLength: 経路の頭の文節の語の数
    ///   - startWords: 読みの頭から始まる辞書の語
    ///   - special: 特別な候補
    public func assemble(reading: String, sentences: [(path: LatticeConverter.Path, value: Float)], paths: [LatticeConverter.Path],
                         clauseLength: (LatticeConverter.Path) -> Int, startWords: [LatticeConverter.Word],
                         special: [ConvertedCandidate] = []) -> ConversionResult {
        let rubies = Self.katakana(reading)
        func converted(_ word: LatticeConverter.Word) -> ConvertedWord { convertedWord(word, rubies: rubies) }
        let length = reading.unicodeScalars.count
        // 文全体の候補: 値のよい順に sentenceCount 本(同じ値なら前のもの)
        let whole = Self.unique(sentences.map { ConvertedCandidate(text: $0.path.text, value: $0.value, readingCount: length, words: $0.path.words.map(converted), kind: .sentence) })
        let top = Self.sorted(whole) { $0.value > $1.value }.prefix(settings.sentenceCount)
        var seen = Set(top.map(\.text))
        // 頭の文節: 読みの長い順，同じなら値の順に clauseCount 本(文全体の候補と同じ表記は除く)
        let clauseCandidates = paths.compactMap { path -> ConvertedCandidate? in
            let count = clauseLength(path)
            guard count > 0 else { return nil }
            let words = Array(path.words.prefix(count))
            guard let last = words.last else { return nil }
            return ConvertedCandidate(text: words.map(\.surface).joined(), value: -last.total, readingCount: last.range.upperBound, words: words.map(converted), kind: .clause)
        }
        let byLength: (ConvertedCandidate, ConvertedCandidate) -> Bool = { $0.readingCount != $1.readingCount ? $0.readingCount > $1.readingCount : $0.value > $1.value }
        let firstClauses = Array(Self.sorted(Self.unique(clauseCandidates), by: byLength).prefix(settings.clauseCount))
        let clauses = Array(Self.sorted(Self.unique(clauseCandidates, seen: seen), by: byLength).prefix(settings.clauseCount))
        seen.formUnion(clauses.map(\.text))
        // 頭の語: 辞書の語と読みのままの候補を，読みの長い順，同じなら値の順に．特別な候補は specialIndex 番目に入れる
        let dictionaryWords = startWords.map { word in
            ConvertedCandidate(text: word.surface, value: -word.cost, readingCount: word.range.upperBound, words: [converted(word)], kind: .word)
        }
        var words = Self.sorted(Self.unique(dictionaryWords + asTyped(reading), seen: seen), by: byLength)
        seen.formUnion(words.map(\.text))
        words.insert(contentsOf: Self.unique(special, seen: seen), at: min(settings.specialIndex, words.count))
        return ConversionResult(main: Array(top) + clauses + words, firstClauses: firstClauses)
    }

    /// 文全体の候補を，値のよい順にすべて(同じ表記は 1 つ．sentenceCount で切らない)．仲裁役が広く比べるため
    public func sentences(reading: String, sentences: [(path: LatticeConverter.Path, value: Float)]) -> [ConvertedCandidate] {
        let rubies = Self.katakana(reading)
        let length = reading.unicodeScalars.count
        let whole = Self.unique(sentences.map { item in
            ConvertedCandidate(text: item.path.text, value: item.value, readingCount: length,
                               words: item.path.words.map { convertedWord($0, rubies: rubies) }, kind: .sentence)
        })
        return Self.sorted(whole) { $0.value > $1.value }
    }

    /// 経路の語を候補の語にする(assemble と同じ)
    private func convertedWord(_ word: LatticeConverter.Word, rubies: [Unicode.Scalar]) -> ConvertedWord {
        let range = word.range.clamped(to: rubies.indices)
        var result = ConvertedWord(surface: word.surface, ruby: String(String.UnicodeScalarView(rubies[range])), leftClass: word.leftClass,
                                   rightClass: word.rightClass, meaning: word.meaning < 0 ? settings.noMeaning : word.meaning, value: -word.cost)
        result.isLearned = word.extraKind == .learned
        result.isFromUserDictionary = word.extraKind == .userDictionary
        return result
    }

    /// 読みをそのままカタカナ・ひらがな・大文字にした候補
    func asTyped(_ reading: String) -> [ConvertedCandidate] {
        let katakana = String(String.UnicodeScalarView(Self.katakana(reading)))
        let hiragana = KanaWidth.hiragana(from: katakana)
        let length = reading.unicodeScalars.count
        func candidate(_ text: String, value: Float) -> ConvertedCandidate {
            ConvertedCandidate(text: text, value: value, readingCount: length,
                               words: [ConvertedWord(surface: text, ruby: katakana, leftClass: settings.asTypedClass, rightClass: settings.asTypedClass,
                                                     meaning: settings.asTypedMeaning, value: value)], kind: .asTyped)
        }
        var factor: Float = 1
        for character in katakana {
            if let found = settings.katakanaFactors.first(where: { $0.characters.contains(character) }) { factor *= found.factor }
        }
        return [candidate(katakana, value: settings.katakanaValue * factor), candidate(hiragana, value: settings.hiraganaValue),
                candidate(katakana.uppercased(), value: settings.uppercasedValue)]
    }

    /// 同じ表記の候補は 1 つにする．あとの候補のほうが値が大きいか読みが長ければ，それに替える(位置は最初に出た所)．seen の表記と空の表記は除く
    static func unique(_ candidates: [ConvertedCandidate], seen: Set<String> = []) -> [ConvertedCandidate] {
        var result: [ConvertedCandidate] = []
        var index: [String: Int] = [:]
        for candidate in candidates where !candidate.text.isEmpty && !seen.contains(candidate.text) {
            if let found = index[candidate.text] {
                if result[found].value < candidate.value || result[found].readingCount < candidate.readingCount { result[found] = candidate }
            } else {
                index[candidate.text] = result.count
                result.append(candidate)
            }
        }
        return result
    }

    /// 安定な並べ替え(同じ順位なら前のもの)
    static func sorted(_ candidates: [ConvertedCandidate], by order: (ConvertedCandidate, ConvertedCandidate) -> Bool) -> [ConvertedCandidate] {
        candidates.enumerated().sorted { order($0.element, $1.element) || (!order($1.element, $0.element) && $0.offset < $1.offset) }.map(\.element)
    }

    /// ひらがなをカタカナにしたスカラー値の並び(辞書の読みと同じ形)
    static func katakana(_ reading: String) -> [Unicode.Scalar] {
        reading.unicodeScalars.map { scalar in
            (0x3041...0x3096).contains(scalar.value) || scalar.value == 0x309D || scalar.value == 0x309E ? Unicode.Scalar(scalar.value + 0x60) ?? scalar : scalar
        }
    }
}
