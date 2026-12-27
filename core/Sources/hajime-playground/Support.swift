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

/// 試す・測るためのエンジン(自作の HajimeConverterEngine)を作る．学習データは一時ディレクトリに置き，終わったら消す(試した入力を残さないため)
@MainActor
struct PlaygroundEngine {
    let engine: HajimeConverterEngine
    /// アプリと同じく，打ち間違いの訂正を別に求めるもの(--nihongokit を渡したときだけ)
    let typoService: (any EvaluationTypoService)?
    /// --dictionary の辞書の中の専門用語の辞書(R-29)．辞書を渡さないか，--no-terms を付けたときは nil
    let terms: TermDictionaryStore?
    /// 仲裁役(nihongoKit)で選び直すか
    var usesFusion: Bool { engine.arbitrates }
    private let memory: URL

    /// 外した道具の引数．渡されたら，何を測っているかを取り違えないよう止める
    static let removedArguments = ["--zenzai", "--zenzai-fast", "--zenzai-variant", "--zenzai-model", "--zenzai-sha256", "--jinen", "--jinen-fast",
                                   "--jinen-variant", "--jinen-sha256", "--zenzai-profile", "--zenzai-topic", "--zenzai-style", "--zenzai-preference",
                                   "--no-combined-selection", "--sentence-end", "--sentence-end-classic", "--selection-weights", "--settling-margin",
                                   "--other-margin", "--selection-search-count", "--notation-margin", "--azookey-typo-service", "--emoji-source",
                                   "--no-prediction-index", "--no-protect-settled", "--language-model"]

    /// - Parameter dictionaryPath: 辞書のディレクトリ(--dictionary)．--converter-dictionary <HJCD> を渡さなければ，このディレクトリの HJCD で変換する．
    ///   語をその読みで読む割合・予測の索引・専門用語の辞書も，このディレクトリから読む
    init(dictionaryPath: String?, usesTerms: Bool = true) throws {
        if let removed = Self.removedArguments.first(where: CommandLine.arguments.contains) {
            print("\(removed) は使えなくなりました(Zenzai・Jinen・azooKey の fork を外しました)．AI のモデルは --nihongokit で渡してください")
            exit(1)
        }
        memory = FileManager.default.temporaryDirectory.appendingPathComponent("hajime-playground-\(UUID().uuidString)")
        // --nihongokit <ファイル>: 自前のモデル nihongoKit．--nihongokit-sha256 <ハッシュ> で，学習中の重みをそのハッシュで確かめて試す
        let nihongoKit = try Arguments().value(of: "--nihongokit").map { path in
            try Arguments().value(of: "--nihongokit-sha256").map { try NihongoKitModel.verified(at: URL(fileURLWithPath: path), experimentalSHA256: $0) }
                ?? NihongoKitModel.verified(at: URL(fileURLWithPath: path))
        }
        // 辞書と一緒に作った予測の索引があれば，アプリと同じくファイルのまま引く．--no-reading-index-file で使わない(比べるため)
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
        // 辞書(HJCD)は --converter-dictionary か，--dictionary のディレクトリの中のもの．
        // 探索のデータは --search-table などから，語を読む割合と予測の索引は --dictionary のディレクトリから読む
        guard let converterDictionary = arguments.value(of: "--converter-dictionary")
            ?? dictionaryPath.map({ URL(fileURLWithPath: $0, isDirectory: true).appendingPathComponent(DefaultSettings.converterDictionaryFileName).path }) else {
            print("--dictionary <辞書のディレクトリ> か --converter-dictionary <HJCD のファイル> を付けてください")
            exit(1)
        }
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
        terms = dictionaryPath.flatMap { path in
            let url = URL(fileURLWithPath: path, isDirectory: true).appendingPathComponent(DefaultSettings.termDictionaryFileName)
            return usesTerms && FileManager.default.fileExists(atPath: url.path) ? TermDictionaryStore(url: url) : nil
        }
        // 打ち間違いの訂正は，アプリと同じく nihongoKit を自作の推論エンジンで動かして求める．--no-typo-service: 別に求めない(比べるため)
        if CommandLine.arguments.contains("--no-typo-service") {
            typoService = nil
        } else {
            typoService = try nihongoKit.map { try NihongoKitTypoService(file: $0.url, engine: own) }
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
    /// playground では，渡したモデルだけを使う(--nihongokit で仲裁役)．渡さなければ古典の変換だけで測る
    func usingPassedModels() -> Settings {
        var settings = self
        let arguments = Arguments()
        settings.nihongoKitEnabled = arguments.value(of: "--nihongokit") != nil
        return settings
    }
}

/// 試す・測るときの絵文字の引き方．アプリと同じくパレットのデータ(data/palette/palette.tsv．リポジトリの頭で動かしたときに読む)から引き，
/// 選んだ記録はこのプロセスの中にだけ持つ
@MainActor
enum PlaygroundEmoji {
    static let paletteURL = URL(fileURLWithPath: "data/palette").appendingPathComponent(DefaultSettings.bundledPaletteFileName)
    static let synonymsURL = URL(fileURLWithPath: "data/palette").appendingPathComponent(DefaultSettings.bundledEmojiSynonymsFileName)

    static func lookup(engine: any ConversionEngine, arguments: Arguments) -> any EmojiLooking {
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

extension NihongoKitTypoService: EvaluationTypoService {}

/// 前の文の計算の使い回しを捨てる．文の順や，一緒に流す文で結果が変わらないように，評価の道具が文ごとに呼ぶ
@MainActor
func forgetPreviousInference(engine: any ConversionEngine, service: (any EvaluationTypoService)?) {
    if let service { waitFor { await service.forgetPreviousInference() } }
}
