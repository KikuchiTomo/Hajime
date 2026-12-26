import Foundation
import HajimeApplication
import HajimeConverter
import HajimeDomain

/// 自作のエンジンの学習・ユーザー辞書・取り込んだ辞書(今のエンジンと同じ決まり)
extension HajimeConverterEngine: LearnedPhraseStoring {
    /// 変換に効く設定を入れる．設定が変わるたびに呼ぶ
    public func apply(_ settings: Settings) {
        if learningMode != settings.effectiveLearning {
            learningMode = settings.effectiveLearning
            invalidateExtraWords()
        }
        expandsTemplates = settings.dynamicDictionary
        updateUserDictionary(settings.userDictionary)
    }

    /// リンクした辞書の単語を入れ替える．ファイルを読み直して単語が変わるたびに呼ぶ
    public func setLinkedDictionaryEntries(_ entries: [UserDictionaryEntry]) {
        guard entries != linkedDictionaryEntries else { return }
        linkedDictionaryEntries = entries
        updateUserDictionary(lastUserDictionary)
    }

    /// ユーザー辞書の語にリンクした辞書の単語を合わせ，変わっていれば格子に足す語を作り直す．同じ読みと単語はユーザー辞書の方を使う
    private func updateUserDictionary(_ source: [UserDictionaryEntry]) {
        lastUserDictionary = source
        // かなにならない読み(「gh」)と，入れる時に中身を決める語(TextTemplate)は，文の中の語にしない．
        // SupplementedConverter が読み全体の一致で候補に出す
        let passes: (UserDictionaryEntry) -> Bool = { [expandsTemplates] in
            $0.isValid && $0.hasKanaReading && !(expandsTemplates && TextTemplate.containsPlaceholder($0.word))
        }
        let user = Array(source.filter(passes).prefix(DefaultSettings.maximumUserDictionaryEntries))
        let entries = LinkedDictionaryMerging.merged(user: user, linked: linkedDictionaryEntries.filter(passes))
        guard entries != userDictionary else { return }
        userDictionary = entries
        invalidateExtraWords()
    }

    /// 取り込んだ辞書から引いた語を入れ替える．変わったら true
    func setAuxiliaryWords(_ words: [AuxiliaryWord]) -> Bool {
        guard words != auxiliaryWords else { return false }
        auxiliaryWords = words
        invalidateExtraWords()
        return true
    }

    /// 格子に足す語．学習は，学習を使う設定で，入力が学習を止めていないときだけ足す
    func extraWords(includesLearning: Bool) -> ExtraWords {
        let usesLearning = includesLearning && learningMode != .disabled
        if let found = usesLearning ? extraWithLearning : extraWithoutLearning { return found }
        // 短縮よみの語は文の中の語にしない(SupplementedConverter が読み全体の一致で候補に出す)
        let user = userDictionary.filter(\.wordClass.joinsSentences).map {
            ExtraWord(ruby: KanaWidth.katakana(from: $0.lookupReading ?? $0.reading), surface: $0.word, leftClass: PartOfSpeechMarks.partOfSpeechID(for: $0.wordClass),
                      rightClass: PartOfSpeechMarks.partOfSpeechID(for: $0.wordClass), meaning: DefaultSettings.converterAsTypedMeaning,
                      value: DefaultSettings.userDictionaryWordCost, kind: .userDictionary)
        }
        let imported = auxiliaryWords.filter(\.word.wordClass.joinsSentences).map {
            ExtraWord(ruby: KanaWidth.katakana(from: $0.word.reading), surface: $0.word.word, leftClass: PartOfSpeechMarks.partOfSpeechID(for: $0.word.wordClass),
                      rightClass: PartOfSpeechMarks.partOfSpeechID(for: $0.word.wordClass), meaning: DefaultSettings.converterAsTypedMeaning,
                      value: DefaultSettings.importedWordCost + $0.costOffset, kind: .userDictionary)
        }
        let learned = usesLearning ? learning.extraWords(maximumCount: learningRules.maximumCount) : []
        let words = ExtraWords(learned + user + imported)
        if usesLearning { extraWithLearning = words } else { extraWithoutLearning = words }
        return words
    }

    func invalidateExtraWords() {
        extraWithLearning = nil
        extraWithoutLearning = nil
        extraGeneration += 1
    }

    /// 確定した語を学ぶ(学習を使う設定のときだけ)
    func learn(_ words: [LearningMemory.Word]) {
        guard learningMode == .enabled, !words.isEmpty else { return }
        learning.learn(words, rules: learningRules, today: Self.today)
        learningChanged = true
        invalidateExtraWords()
    }

    /// 確定した語句を，次の入力が始まるか書き出すまで，学ばせずに待つ
    /// - Parameters:
    ///   - words: 語句を作った語(打ち間違いらしい所があるかを見る)
    ///   - chosen: 利用者が選び直した候補か
    func awaitPhrase(_ phrase: LearningMemory.Word, words: [ConvertedWord], chosen: Bool) {
        settleLastPhrase(erased: false)
        // 学習を止めているあいだに確定した語句は，再開したあとで学ばないよう，待たせもしない
        guard learningMode == .enabled else { return }
        let check = PhraseTypoCheck(model: scorer?.characterModel)
        // 前に学んだ語句は，打ち間違いかを見ずに学ぶ
        let isTrusted = chosen || words.allSatisfy(\.isLearned)
            || !check.looksMistyped(words.map { .init(text: $0.surface, reading: KanaWidth.hiragana(from: $0.ruby)) })
        let looksMistyped = check.looksMistyped(phrase: phrase.surface, reading: KanaWidth.hiragana(from: phrase.ruby))
        phraseLearning.wait(for: phrase, word: phrase.surface, ruby: phrase.ruby, judgement: !isTrusted ? .doubtful : looksMistyped ? .confirmed : .plain)
    }

    /// 待っている語句を学ばせるか，やめる．やめた語句を返す
    @discardableResult
    func settleLastPhrase(erased: Bool) -> LearningMemory.Word? {
        if erased { return phraseLearning.discard() }
        let (phrase, times) = phraseLearning.settle()
        guard let phrase, times > 0 else { return nil }
        for _ in 0..<times { learn([phrase]) }
        return nil
    }

    /// 語を学習から消す．表記と読みが同じものをまとめて消す
    func forget(_ words: [LearningMemory.Word]) {
        guard !words.isEmpty else { return }
        for word in words { learning.forget(ruby: word.ruby, surface: word.surface) }
        learningChanged = true
        invalidateExtraWords()
    }

    /// 学習データをファイルに書き出す．入力欄からフォーカスが外れたときなどに呼ぶ
    public func flushLearning() {
        guard learningMode == .enabled else { return }
        settleLastPhrase(erased: false)
        saveLearning()
    }

    /// プロセスが終わる前に，まだ書いていない学習をファイルに書き出す(変換器を待つことは無いので，すぐ書く)
    public func flushLearningBeforeExit(within limit: Duration) -> Bool {
        flushLearning()
        return true
    }

    /// 学んだことをすべて消す
    public func resetLearning() {
        phraseLearning = PhraseLearning<LearningMemory.Word>()
        learning.removeAll()
        learningChanged = true
        invalidateExtraWords()
        saveLearning()
    }

    /// 学習した語句の一覧(設定の「学習した語句」)
    public func learnedPhrases() -> [LearnedEntry] {
        settleLastPhrase(erased: false)
        return learning.all.map { LearnedEntry(kind: .phrase, reading: KanaWidth.hiragana(from: $0.ruby), text: $0.surface, count: $0.count, lastDay: $0.lastDay) }
    }

    /// 選んだ語句を学習から消す．表記と読みが同じ語句だけが消える(品詞の違うものはまとめて消える)．学習の設定によらず消す
    public func forget(_ phrases: [LearnedEntry]) {
        for phrase in phrases { learning.forget(ruby: KanaWidth.katakana(from: phrase.reading), surface: phrase.text) }
        learningChanged = true
        invalidateExtraWords()
        saveLearning()
    }

    /// 今日(1970-01-01 からの日数)
    static var today: Int { Int(Date().timeIntervalSince1970) / 86_400 }

    private func saveLearning() {
        guard learningChanged, let memoryDirectory else { return }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(learning) else { return }
        try? FileManager.default.createDirectory(at: memoryDirectory, withIntermediateDirectories: true)
        // 書き途中で止まっても前のファイルが残るよう，別のファイルに書いてから置き換える
        guard (try? data.write(to: memoryDirectory.appendingPathComponent(DefaultSettings.converterLearningFileName), options: .atomic)) != nil else { return }
        learningChanged = false
    }

    /// 学習のファイルを読む．無ければ，今のエンジン(azooKey)の学習のファイルから移す(学習を失わない)
    nonisolated static func loadLearning(from directory: URL) -> (memory: LearningMemory, migrated: Bool) {
        let file = directory.appendingPathComponent(DefaultSettings.converterLearningFileName)
        if let data = try? Data(contentsOf: file), let memory = try? JSONDecoder().decode(LearningMemory.self, from: data) { return (memory, false) }
        let memory = LearningMemory(entries: LearnedMemoryFile(directory: directory).words())
        return (memory, !memory.isEmpty)
    }
}
