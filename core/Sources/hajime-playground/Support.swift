import Foundation
import HajimeApplication
import HajimeDomain
import HajimeEngine
import HajimePersistence

/// macOS に入っている単語の一覧を英単語の辞書として使う．補正の候補は編集距離で探す．
///
/// アプリの辞書(macOS の NSSpellChecker)は AppKit にあり，ここでは使えない．単語の一覧には語の頻度が無いので，
/// 打ち間違いの起こり方で並べて NSSpellChecker の候補に近づける．
/// - 編集距離の近い順
/// - 最初の文字が同じもの．最初の文字はあまり打ち間違えない
/// - 打った綴りより短くならないもの．1 文字打ち落とした(pthon → python)か，入れ替えた(pyhton → python)ことが多い．
///   短くなるもの(pthon → phon)は打った文字を捨てるので後ろに回す
/// 頻度が無いので，同じ順位のもの(pyhton に対する phyton と python)は区別できない．
/// また一覧に無い語(javascript)は候補に出ない
/// 英単語の辞書．単語の一覧(/usr/share/dict/words)が無い Windows と Linux では，アプリと同じスペルチェッカー(Linux は Hunspell)を使う
@MainActor
func languageEvaluationLexicon() -> any EnglishLexicon {
    #if os(Windows)
    if !FileManager.default.fileExists(atPath: "/usr/share/dict/words") {
        let spellChecker = WindowsSpellCheckerLexicon()
        if spellChecker.isAvailable { return spellChecker }
    }
    #elseif os(Linux)
    if !FileManager.default.fileExists(atPath: "/usr/share/dict/words") {
        let hunspell = HunspellLexicon()
        if hunspell.isAvailable { return hunspell }
    }
    #endif
    return WordListLexicon()
}

@MainActor
final class WordListLexicon: EnglishLexicon {
    private let words: Set<String>

    init(path: String = "/usr/share/dict/words") {
        let text = (try? String(contentsOfFile: path, encoding: .utf8)) ?? ""
        words = Set(text.split(whereSeparator: \.isNewline).map { $0.lowercased() })
    }

    func isWord(_ text: String) -> Bool { words.contains(text.lowercased()) }

    func suggestions(for text: String) -> [String] {
        let target = text.lowercased()
        func rank(_ word: String, _ distance: Int) -> (Int, Int, Int, String) {
            (distance, word.first == target.first ? 0 : 1, word.count < target.count ? 1 : 0, word)
        }
        return words.filter { abs($0.count - target.count) <= DefaultSettings.maximumCorrectionDistance }
            .map { ($0, EditDistance.damerauLevenshtein($0, target)) }
            .filter { $0.1 <= DefaultSettings.maximumCorrectionDistance }
            .sorted { rank($0.0, $0.1) < rank($1.0, $1.1) }
            .prefix(3)
            .map(\.0)
    }
}

extension ConversionEngine {
    /// 評価の道具の中で変換器を作る．
    ///
    /// 変換器が消えるときの片付け(エンジンの中に持つ変換の状態を消す)は，メインアクターに頼んである．評価の道具は 1 文ごとに変換器を作って
    /// 休まず回るので，そのままでは片付けが最後まで動かず，文の数だけ状態がたまる(1,959 文で 3.7 GB)．
    /// 新しい変換器を作る前に，たまっている片付けを済ませる
    func makeEvaluationSession() -> any KanaKanjiConverting & CandidateScoring & CandidateFusing {
        _ = RunLoop.main.run(mode: .default, before: Date())
        return makeSession()
    }
}

@MainActor
final class StaticSettings: SettingsReading {
    let current: Settings
    init(_ settings: Settings) { current = settings }
}

/// 試す・測るためのエンジンを作る．学習データは一時ディレクトリに置き，終わったら消す(試した入力を残さないため)
@MainActor
struct PlaygroundEngine {
    /// --converter-dictionary を渡したときは自作のエンジン(HajimeConverterEngine)，渡さなければ azooKey の fork のエンジン
    let engine: any ConversionEngine
    /// azooKey の fork のエンジン．自作のエンジンのときは nil
    var azooKey: AzooKeyConverterEngine? { engine as? AzooKeyConverterEngine }
    /// azooKey の fork のエンジンにしか無い口を使う評価のために，そのエンジンを返す．自作のエンジンなら，分かる文を出して終える
    var azooKeyOnly: AzooKeyConverterEngine {
        guard let azooKey else {
            print("この評価は自作のエンジン(--converter-dictionary)では使えません．--converter-dictionary を外して azooKey のエンジンで動かしてください")
            exit(1)
        }
        return azooKey
    }
    /// アプリと同じく，打ち間違いの訂正を別の変換器で求めるもの(Zenzai があるときだけ)
    let typoService: (any EvaluationTypoService)?
    /// --dictionary の辞書の中の専門用語の辞書(R-29)．辞書を渡さないか，--no-terms を付けたときは nil
    let terms: TermDictionaryStore?
    /// 合議するか(--jinen を渡したか)
    private let hasJinen: Bool
    /// Jinen を渡さなくても，言語モデルなどのデータがあれば，点数を足して選ぶ．Zenzai を渡さずに nihongoKit を渡せば，仲裁役で選び直す
    var usesFusion: Bool {
        hasJinen || (azooKey.map { $0.selectsWithoutOtherModel || $0.arbitrates } ?? false) || ((engine as? HajimeConverterEngine)?.arbitrates ?? false)
    }
    private let memory: URL

    /// - Parameters:
    ///   - fastZenzaiPath: 速さを優先するモデル(xsmall)の場所．併用(zenzaiChoice)を試すときに渡す
    ///   - zenzaiChoice: 設定の「Zenzai モデル」．渡したときだけ既定の設定にこれを入れてエンジンに渡す(渡さなければ今までどおり設定を渡さない)
    @MainActor
    ///   - fastJinenPath: 小さい Jinen モデルの場所．渡すと，使う大きさを「自動」で決める(アプリの既定)
    ///   - jinenPath: 合議(ADR 0016 の案 2)に使う Jinen モデルの場所．渡したときだけ合議する
    init(zenzaiPath: String?, zenzaiVariant: ZenzaiModel.Variant = .small, fastZenzaiPath: String? = nil, zenzaiChoice: ZenzaiModelChoice? = nil,
         jinenPath: String? = nil, jinenVariant: JinenModel.Variant = .small, fastJinenPath: String? = nil, dictionaryPath: String?, usesTerms: Bool = true) throws {
        memory = FileManager.default.temporaryDirectory.appendingPathComponent("hajime-playground-\(UUID().uuidString)")
        // --zenzai-sha256 <ハッシュ>: 追加学習したモデルを試すとき，リポジトリに書いた値の代わりにこの SHA-256 で確かめる
        let experimentalSHA256 = Arguments().value(of: "--zenzai-sha256")
        let zenzai = try zenzaiPath.map { path in
            try experimentalSHA256.map { try ZenzaiModel.verified(at: URL(fileURLWithPath: path), experimentalSHA256: $0) }
                ?? ZenzaiModel.verified(at: URL(fileURLWithPath: path), variant: zenzaiVariant)
        }
        let fastZenzai = try fastZenzaiPath.map { try ZenzaiModel.verified(at: URL(fileURLWithPath: $0), variant: .xsmall) }
        // --jinen-sha256 <ハッシュ>: 新しく学習したモデルを合議の位置で試すとき，リポジトリに書いた値の代わりにこの SHA-256 で確かめる
        let jinenSHA256 = Arguments().value(of: "--jinen-sha256")
        let jinen = try jinenPath.map { path in
            try jinenSHA256.map { try JinenModel.verified(at: URL(fileURLWithPath: path), variant: jinenVariant, experimentalSHA256: $0) }
                ?? JinenModel.verified(at: URL(fileURLWithPath: path), variant: jinenVariant)
        }
        // --jinen-fast <ファイル>: 小さい Jinen モデルも渡し，アプリの既定と同じく大きさを「自動」で決める
        let fastJinen = try fastJinenPath.map { try JinenModel.verified(at: URL(fileURLWithPath: $0), variant: .xsmall) }
        // --nihongokit <ファイル>: 自前のモデル nihongoKit．--nihongokit-sha256 <ハッシュ> で，学習中の重みをそのハッシュで確かめて試す
        let nihongoKit = try Arguments().value(of: "--nihongokit").map { path in
            try Arguments().value(of: "--nihongokit-sha256").map { try ZenzaiModel.verified(at: URL(fileURLWithPath: path), experimentalSHA256: $0) }
                ?? ZenzaiModel.NihongoKit.verified(at: URL(fileURLWithPath: path))
        }
        // --ngram <ファイル>: 文字 n-gram の言語モデル(tools/language-model/build.py で作る)
        let languageModelPath = Arguments().value(of: "--ngram")
        // --search-table <ファイル>: 探索の中で使う文字の並びのデータ(試作)．--pair-table <ファイル> と --run-table <ファイル>: 上位の候補を再ランキングする
        // 共起のデータ(まとまりの組と，まとまり)．--reading-table <ファイル>: 読みの文脈のデータ．--split-table <ファイル>: 辞書の 1 語を読みの文脈のデータを引く単位に割るデータ．--ranking-table <ファイル>: 上位の候補を選び直す，学習した重み(共起のデータと一緒に渡す)．--search-end always: 文の終わりの点を，どの候補にも足す(既定は句点などで終わる候補にだけ足す)
        func table(_ name: String) throws -> FingerprintTable? {
            try Arguments().value(of: name).map { try FingerprintTable(data: try Data(contentsOf: URL(fileURLWithPath: $0), options: .alwaysMapped)) }
        }
        let searchModel = try Arguments().value(of: "--search-table").map {
            try SearchLanguageModel(sequences: SequenceTable(data: Data(contentsOf: URL(fileURLWithPath: $0), options: .alwaysMapped)),
                                    pairs: try table("--pair-table"), runs: try table("--run-table"),
                                    readingContext: try table("--reading-table"),
                                    wordSplits: try table("--split-table").map { try WordSplitTable(table: $0) },
                                    ranking: try Arguments().value(of: "--ranking-table").map {
                                        try SentenceRankingWeights(data: try Data(contentsOf: URL(fileURLWithPath: $0), options: .alwaysMapped))
                                    },
                                    alwaysCountsEnd: Arguments().value(of: "--search-end") == "always")
        }
        // 辞書と一緒に作った予測の索引があれば，アプリと同じくファイルのまま引く．--no-reading-index-file で，辞書の本文から作る(比べるため)
        let readingIndexFile = CommandLine.arguments.contains("--no-reading-index-file") ? nil : dictionaryPath.map {
            URL(fileURLWithPath: $0, isDirectory: true).appendingPathComponent(DefaultSettings.readingIndexFileName)
        }
        // 辞書と一緒に作った，語をその読みで読む割合．アプリと同じく，あれば使う．--no-reading-shares で使わない(比べるため)
        let readingShares = CommandLine.arguments.contains("--no-reading-shares") ? nil : dictionaryPath.flatMap {
            BundledDictionary.readingShares(at: URL(fileURLWithPath: $0, isDirectory: true).appendingPathComponent(DefaultSettings.readingSharesFileName))
        }
        let arguments = Arguments()
        var settings = DefaultSettings.settings.usingPassedModels()
        settings.userDictionary = arguments.registeredWords
        if let converterDictionary = arguments.value(of: "--converter-dictionary") {
            // 自作のエンジン．探索のデータは --ngram・--search-table などから，語を読む割合と予測の索引は --dictionary のディレクトリから読む
            // --converter-reading-index <ファイル>: 予測の索引を，自作のエンジンの辞書から作ったもの(--write-converter-reading-index)にする
            let ownIndex = arguments.value(of: "--converter-reading-index").map { URL(fileURLWithPath: $0) } ?? readingIndexFile
            let own = try HajimeConverterEngine(dictionaryFile: URL(fileURLWithPath: converterDictionary), readingShares: readingShares,
                                                memoryDirectory: memory, readingIndexFile: ownIndex, versionString: "hajime-playground") { adjusting in
                // --cost-limit: 経路に使う語のコストの上限をすべての語にかけて測る．--no-cost-limit: 上限をかけずに測る
                if CommandLine.arguments.contains("--cost-limit") { adjusting.limitsSymbolWordsOnly = false }
                // --distinct-texts / --no-distinct-texts: 状態ごとに表記の同じ経路を 1 本にするかを替えて測る
                if CommandLine.arguments.contains("--distinct-texts") { adjusting.keepsDistinctTexts = true }
                if CommandLine.arguments.contains("--no-distinct-texts") { adjusting.keepsDistinctTexts = false }
                if CommandLine.arguments.contains("--no-cost-limit") { adjusting.wordCostLimit = .infinity }
            }
            if let tables = try ConverterEvaluation.searchTables() { own.useSearchTables(tables) }
            // --nihongokit: 自作の推論エンジンで nihongoKit を動かし，仲裁役に使う(結果を待つ)．仲裁役の値は --arbiter-* で替えられる
            if let nihongoKit {
                own.useArbiter(model: try NihongoKitScorer(file: nihongoKit.url), rule: ConverterEvaluation.arbiterRule(from: DefaultSettings.converterArbiter))
                own.waitsForInference = true
            }
            // --arbiter-wide-count <数>・--arbiter-search-count <数>: 広げた探索の文を足して比べる文の数の合計と，広げる探索の経路の数
            if let count = arguments.value(of: "--arbiter-wide-count").flatMap(Int.init) { own.arbiterWideCount = count }
            if let gap = arguments.value(of: "--arbiter-wide-gap") { own.arbiterWideScoreGap = gap == "none" ? .infinity : Double(gap) ?? own.arbiterWideScoreGap }
            if let count = arguments.value(of: "--arbiter-search-count").flatMap(Int.init) { own.arbiterSearchCount = count }
            own.apply(settings)
            engine = own
            hasJinen = false
        } else {
            let engine = try AzooKeyConverterEngine(memoryDirectory: memory, versionString: "hajime-playground", zenzai: zenzai, fastZenzai: fastZenzai,
                                                jinen: jinen?.variant == .small ? jinen : nil, fastJinen: jinen?.variant == .xsmall ? jinen : fastJinen, nihongoKit: nihongoKit,
                                                dictionaryDirectory: dictionaryPath.map { URL(fileURLWithPath: $0, isDirectory: true) },
                                                languageModel: try languageModelPath.map { try LanguageModelFile.load(at: URL(fileURLWithPath: $0)) },
                                                searchModel: searchModel, readingIndexFile: readingIndexFile, buildsReadingIndex: !CommandLine.arguments.contains("--no-prediction-index"),
                                                readingShares: readingShares)
            // 渡したものだけを既定の設定に入れてエンジンに渡す(jinen は渡した大きさを使い，「自動」の測定をしない)．使うモデルは渡したものだけ
            // --arbiter-weight <w>・--arbiter-gap <点差．none で点差によらず呼ぶ>・--arbiter-min-length <字数>・--arbiter-count <個数>: 仲裁役の値を替えて測る．
            // --arbiter-generates on|off: nihongoKit が作った文も比べるか．--arbiter-generation-gap <点差>・--arbiter-generation-min-length <字数>: 文を作らせる条件．
            // --arbiter-generation-penalty <点>: 作った文の罰．--arbiter-short-length <字数>・--arbiter-short-weight <w>: この字数より短い読みの重み
            var arbiter = engine.candidateArbiter
            if let weight = arguments.value(of: "--arbiter-weight").flatMap(Double.init) { arbiter.modelWeight = weight }
            if let length = arguments.value(of: "--arbiter-short-length").flatMap(Int.init) { arbiter.shortReadingLength = length }
            if let weight = arguments.value(of: "--arbiter-short-weight").flatMap(Double.init) { arbiter.shortReadingWeight = weight }
            if let gap = arguments.value(of: "--arbiter-gap") { arbiter.scoreGap = gap == "none" ? .infinity : Double(gap) ?? arbiter.scoreGap }
            if let length = arguments.value(of: "--arbiter-min-length").flatMap(Int.init) { arbiter.minimumReadingLength = length }
            if let count = arguments.value(of: "--arbiter-count").flatMap(Int.init) { arbiter.candidateCount = count }
            if let generates = arguments.value(of: "--arbiter-generates") { arbiter.generates = generates == "on" }
            if let gap = arguments.value(of: "--arbiter-generation-gap").flatMap(Double.init) { arbiter.generationScoreGap = gap }
            if let length = arguments.value(of: "--arbiter-generation-min-length").flatMap(Int.init) { arbiter.generationMinimumReadingLength = length }
            if let penalty = arguments.value(of: "--arbiter-generation-penalty").flatMap(Double.init) { arbiter.generationPenalty = penalty }
            engine.candidateArbiter = arbiter
            settings = DefaultSettings.settings.usingPassedModels()
            settings.userDictionary = arguments.registeredWords
            if let zenzaiChoice { settings.zenzaiModel = zenzaiChoice }
            if let jinen { settings.jinenModel = fastJinen != nil ? .automatic : jinen.variant == .small ? .small : .xsmall }
            engine.apply(settings)
            self.engine = engine
            hasJinen = jinen != nil
        }
        terms = dictionaryPath.flatMap { path in
            let url = URL(fileURLWithPath: path, isDirectory: true).appendingPathComponent(DefaultSettings.termDictionaryFileName)
            return usesTerms && FileManager.default.fileExists(atPath: url.path) ? TermDictionaryStore(url: url) : nil
        }
        let directory = memory
        // 打ち間違いの訂正は，アプリと同じく nihongoKit があればそれ，無ければ Zenzai で求める．
        // 自作のエンジンでは，nihongoKit を自作の推論エンジンで動かす(azooKey の fork を使わない)
        // --no-typo-service: 打ち間違いの訂正を別に求めない．--azookey-typo-service: 自作のエンジンでも azooKey の fork の変換器で求める(どちらも比べるため)
        if CommandLine.arguments.contains("--no-typo-service") {
            typoService = nil
        } else if let own = engine as? HajimeConverterEngine, !CommandLine.arguments.contains("--azookey-typo-service") {
            typoService = try nihongoKit.map { try NihongoKitTypoService(file: $0.url, engine: own) }
        } else {
            typoService = (nihongoKit ?? zenzai).map { ZenzaiTypoService(zenzai: $0, memoryDirectory: directory, versionString: "hajime-playground") }
        }
    }

    func removeMemory() {
        try? FileManager.default.removeItem(at: memory)
    }
}

/// コマンドラインの「--名前 値」を読む
struct Arguments {
    private let values: [String]

    init(_ values: [String] = CommandLine.arguments) {
        self.values = values
    }

    func value(of name: String) -> String? {
        guard let index = values.firstIndex(of: name), values.indices.contains(index + 1) else { return nil }
        return values[index + 1]
    }

    /// 同じ名前を何度も付けたときの値をすべて(「--exclude a --exclude b」)
    func values(of name: String) -> [String] {
        values.indices.filter { values[$0] == name && values.indices.contains($0 + 1) }.map { values[$0 + 1] }
    }

    /// --user-words <読み=語,読み=語:品詞,…>: ユーザー辞書に登録した語として使う(品詞は WordClass の名前．無ければ名詞)
    var registeredWords: [UserDictionaryEntry] {
        (value(of: "--user-words") ?? "").split(separator: ",").compactMap { item in
            let parts = item.split(separator: "=", maxSplits: 1).map(String.init)
            guard parts.count == 2 else { return nil }
            let word = parts[1].split(separator: ":", maxSplits: 1).map(String.init)
            return UserDictionaryEntry(reading: parts[0], word: word[0], wordClass: word.count == 2 ? WordClass(rawValue: word[1]) ?? .noun : DefaultSettings.userWordClass)
        }
    }
}

extension Settings {
    /// playground では，渡したモデルだけを使う(--zenzai で Zenzai，--jinen で合議，--nihongokit で仲裁役)．
    /// アプリの既定(nihongoKit だけ)のままだと，--zenzai を渡しても使わないので，評価で比べられない
    func usingPassedModels() -> Settings {
        var settings = self
        let arguments = Arguments()
        settings.zenzaiEnabled = arguments.value(of: "--zenzai") != nil
        settings.jinenEnabled = arguments.value(of: "--jinen") != nil
        settings.nihongoKitEnabled = arguments.value(of: "--nihongokit") != nil
        return settings
    }
}

/// 試す・測るときの絵文字の引き方．アプリと同じくパレットのデータ(data/palette/palette.tsv．リポジトリの頭で動かしたときに読む)から引き，
/// 選んだ記録はこのプロセスの中にだけ持つ．--emoji-source azookey なら，パレットのデータを持たない作り(Linux)と同じく azooKey の絵文字の辞書から引く
@MainActor
enum PlaygroundEmoji {
    static let paletteURL = URL(fileURLWithPath: "data/palette").appendingPathComponent(DefaultSettings.bundledPaletteFileName)
    static let synonymsURL = URL(fileURLWithPath: "data/palette").appendingPathComponent(DefaultSettings.bundledEmojiSynonymsFileName)

    static func lookup(engine: any ConversionEngine, arguments: Arguments) -> any EmojiLooking {
        if arguments.value(of: "--emoji-source") == "azookey", let emoji = engine as? any EmojiLooking { return emoji }
        let text = (try? String(contentsOf: paletteURL, encoding: .utf8)) ?? ""
        var catalog = PaletteCatalog(text: text)
        // アプリと同じく，この Mac の書体で描けない新しい絵文字を除く
        #if canImport(CoreText)
        if let version = PaletteCatalogFile.newestRenderableVersion(of: catalog, canRender: {
            EmojiGlyphProbe.canRender($0, size: LayoutTokens.Palette.probeFontSize)
        }) {
            catalog = catalog.limited(to: version)
        }
        #endif
        let synonyms = (try? String(contentsOf: synonymsURL, encoding: .utf8)).map(EmojiSynonyms.init(text:)) ?? EmojiSynonyms()
        return PaletteEmojiLookup(catalog: LoadedPalette(PaletteIndex(catalog: catalog, synonyms: synonyms)), usage: MemoryPaletteUsage(),
                                  settings: StaticSettings(DefaultSettings.settings), now: { Date() })
    }

    /// 引数で変える絵文字の設定(--no-emoji で文節全体と文節の中の語の両方を切る・--emoji-position <何番目>・--emoji-count <数>)
    static func adjust(_ settings: inout Settings, arguments: Arguments) {
        settings.userDictionary = arguments.registeredWords
        if CommandLine.arguments.contains("--no-emoji") {
            settings.emojiConversion = false
            settings.emojiWordConversion = false
        }
        if let position = arguments.value(of: "--emoji-position").flatMap(Int.init) { settings.emojiCandidatePosition = position }
        if let count = arguments.value(of: "--emoji-count").flatMap(Int.init) { settings.emojiCandidateCount = count }
    }
}

@MainActor
private final class LoadedPalette: PaletteCatalogProviding {
    let index: PaletteIndex?
    init(_ index: PaletteIndex) { self.index = index }
}

@MainActor
final class MemoryPaletteUsage: PaletteUsageStoring {
    private(set) var usage = PaletteUsage()
    func update(_ change: (inout PaletteUsage) -> Void) { change(&usage) }
}

/// 評価の道具で使う打ち間違いの訂正(文ごとに，前の文で覚えたことを捨てられるもの)
protocol EvaluationTypoService: TypoCorrecting {
    func forgetPreviousInference() async
}

extension ZenzaiTypoService: EvaluationTypoService {}

extension NihongoKitTypoService: EvaluationTypoService {}

/// 前の文の計算の使い回しを捨てる．文の順や，一緒に流す文で結果が変わらないように，評価の道具が文ごとに呼ぶ
@MainActor
func forgetPreviousInference(engine: any ConversionEngine, service: (any EvaluationTypoService)?) {
    (engine as? AzooKeyConverterEngine)?.forgetPreviousInference()
    if let service { waitFor { await service.forgetPreviousInference() } }
}
