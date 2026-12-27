import Foundation
import HajimeConverter
import HajimeDomain
import HajimeEngine

/// 自作のかな漢字変換のエンジン(HajimeConverter)を，評価用の文で測る．azooKey の変換器は使わない．
/// 出力は --evaluate と同じく，行ごとの ○ / × と，最後の「正解: 数 / 数」．
/// 探索のデータ(--ngram と --search-table．--reading-table・--split-table もあれば)を渡すと，その点を経路の中で足して探す(今のエンジンの pathScorer と同じ重み)
enum ConverterEvaluation {
    static func run(file: String, dictionaryPath: String, printsRows: Bool) throws {
        let cases = try EvaluationCase.load(from: file)
        let dictionary: ConverterDictionary
        do {
            dictionary = try ConverterDictionary(contentsOf: URL(fileURLWithPath: dictionaryPath))
        } catch {
            print("自作のエンジンの辞書を読めません: \(error)")
            exit(1)
        }
        // 品詞の番号の意味は辞書の表から(表を入れていない辞書は辞書 0.6.2 の番号)．エンジンと同じ
        let classes: PartOfSpeechTable
        do {
            classes = try dictionary.partOfSpeechText.map { text throws(PartOfSpeechTable.ParseError) in try PartOfSpeechTable(text: text) } ?? .azooKey
        } catch {
            print("自作のエンジンの辞書の品詞の表を読めません: \(error)")
            exit(1)
        }
        let settings = latticeSettings(classes: classes)
        var converter = LatticeConverter(dictionary: dictionary, settings: settings)
        let writing = CandidateWriting(contentClasses: classes.contentWord, limit: DefaultSettings.maximumRewriteMemoEntries)
        converter.debugCounts = CommandLine.arguments.contains("--show-paths")
        var scorer = try searchScorer(classes: classes)
        scorer?.debugPrints = CommandLine.arguments.contains("--show-paths")
        // --converter-beam <本数>: 位置ごとに残す経路の数を替えて測る
        let beamWidth = Arguments().value(of: "--converter-beam").flatMap(Int.init) ?? DefaultSettings.converterBeamWidth
        print("探索のデータ: \(scorer == nil ? "なし" : "あり")，経路の数: \(beamWidth)")
        // --coverage <N>: 探索で残す経路を N 本(状態ごとにも N 本)にして，正解が上位 5・16・N 本の経路にある行を数えるだけ(古典の探索の幅を調べるため)
        if let count = Arguments().value(of: "--coverage").flatMap(Int.init), var scorer {
            var found = [0, 0, 0]
            for item in cases {
                let paths = converter.bestPaths(for: item.reading, context: item.leftContext ?? "", scorer: &scorer, beamWidth: beamWidth, variants: count, count: count)
                let ranked = scorer.reranked(paths, reading: item.reading, context: item.leftContext ?? "").map(\.text)
                for (index, limit) in [5, 16, count].enumerated() where ranked.prefix(limit).contains(where: item.expected.contains) { found[index] += 1 }
            }
            print("正解が上位 5 本: \(found[0])，16 本: \(found[1])，\(count) 本: \(found[2]) / \(cases.count)")
            return
        }
        let clock = ContinuousClock()
        var correct = 0
        var durations: [Duration] = []
        // --profile: 段ごとの時間の合計を最後に出す(調べるため)
        let profiles = CommandLine.arguments.contains("--profile")
        var profile: [String: Duration] = [:]
        // --assembled: 候補の一覧の組み立て(WholeConversion)から，読み全体の第 1 候補を取る(アプリにつなぐ形)
        let assembled = CommandLine.arguments.contains("--assembled")
        let whole = WholeConversion(converter: converter, assembly: CandidateAssembly(settings: .standard(classes: classes)), settings: .init(
            beamWidth: beamWidth,
            singleWord: (DefaultSettings.languageModelWeight, DefaultSettings.singleWordLanguageModelWeight, DefaultSettings.singleWordPhraseEndWeight),
            phraseEnds: DefaultSettings.singleWordPhraseEnds))
        for item in cases {
            var text = ""
            durations.append(clock.measure {
                if assembled {
                    let context = item.leftContext ?? ""
                    let result: ConversionResult
                    if var scorer {
                        result = whole.convert(item.reading, context: context, scorer: &scorer)
                    } else {
                        result = whole.convert(item.reading, context: context)
                    }
                    let startsSentence = item.leftContext.map { $0.last.map { $0.isNewline || DefaultSettings.languageModelSentenceEnds.contains($0) } ?? true } ?? false
                    let main = writing.writing(scorer?.preferringKanjiWord(result.main) ?? result.main, startsSentence: startsSentence, contextWriting: true)
                    let length = item.reading.unicodeScalars.count
                    text = main.first(where: { $0.readingCount == length })?.text ?? item.reading
                } else if var scorer {
                    let began = clock.now
                    let paths: [LatticeConverter.Path]
                    if profiles {
                        var timed = TimedPathScorer(scorer)
                        paths = converter.bestPaths(for: item.reading, context: item.leftContext ?? "", scorer: &timed, beamWidth: beamWidth)
                        scorer = timed.base
                        profile["探索の中の語の並びの点", default: .zero] += timed.sequenceTime
                        profile["探索の中の語の点", default: .zero] += timed.wordTime
                        profile["語の並びの点の回数(千)", default: .zero] += .milliseconds(timed.sequenceCalls)
                    } else {
                        paths = converter.bestPaths(for: item.reading, context: item.leftContext ?? "", scorer: &scorer, beamWidth: beamWidth)
                    }
                    let searched = clock.now
                    profile["探索", default: .zero] += searched - began
                    var ranked = scorer.reranked(paths, reading: item.reading, context: item.leftContext ?? "")
                    let reranked = clock.now
                    profile["並べ直し", default: .zero] += reranked - searched
                    defer { profile["1 語の選び直しと漢字", default: .zero] += clock.now - reranked }
                    // 1 語だけの入力は，経路の点を足さない候補で選び直す(今のエンジンと同じ)．--no-single-word で外して測る
                    if !CommandLine.arguments.contains("--no-single-word"), paths.contains(where: { $0.words.count == 1 }) {
                        var plainScorer = NoPathScorer()
                        let plain = converter.bestPaths(for: item.reading, context: item.leftContext ?? "", scorer: &plainScorer, beamWidth: beamWidth)
                        if let single = scorer.singleWordChoice(searched: paths, plain: plain, context: item.leftContext ?? "",
                                                                weights: (DefaultSettings.languageModelWeight, DefaultSettings.singleWordLanguageModelWeight,
                                                                          DefaultSettings.singleWordPhraseEndWeight),
                                                                phraseEnds: DefaultSettings.singleWordPhraseEnds) {
                            ranked = single
                        }
                    }
                    // 1 番目がひらがなだけの 1 語なら，よく書かれる漢字の語を前に出す(今のエンジンと同じ)
                    ranked = scorer.preferringKanjiWord(ranked, reading: item.reading)
                    text = ranked.first?.text ?? ""
                    // 今のエンジンと同じく，読みに合わない候補を外し，1 番目の書き方を読み・方針・使い方・前後で直す．--no-writing で外して測る
                    if !CommandLine.arguments.contains("--no-writing"),
                       let first = ranked.lazy.map({ $0.writingWords(reading: item.reading) }).first(where: writing.fitsReading) {
                        let startsSentence = item.leftContext.map { $0.last.map { $0.isNewline || DefaultSettings.languageModelSentenceEnds.contains($0) } ?? true } ?? false
                        var words = first
                        if let rewritten = writing.rewritten(first, startsSentence: startsSentence) {
                            for index in words.indices { words[index].text = rewritten[index] }
                        }
                        text = (CandidateWriting.contextRewritten(words) ?? words.map(\.text)).joined()
                    }
                    // --show-paths: 上位の候補(並べ直す前のコストの順)と語の区切りを出す(調べるため)
                    if CommandLine.arguments.contains("--show-paths") {
                        for path in paths.prefix(5) {
                            print("  \(String(format: "%.2f", path.cost))  \(path.words.map { "\($0.surface)/\($0.leftClass)/\(String(format: "%.1f", $0.cost))" }.joined(separator: " "))")
                        }
                        print("  並べ直したあとの 1 番: \(text)")
                    }
                } else {
                    text = converter.bestPath(for: item.reading)?.text ?? ""
                }
            })
            let ok = item.expected.contains(text)
            if ok { correct += 1 }
            if printsRows { print("\(ok ? "○" : "×")  \(item.reading)  → \(text)\(ok ? "" : "   期待: \(item.expected.joined(separator: "|"))")") }
        }
        let seconds = durations.map { Double($0.components.seconds) + Double($0.components.attoseconds) / 1e18 }.sorted()
        let median = seconds.isEmpty ? 0 : seconds[seconds.count / 2]
        let rate = cases.isEmpty ? 0 : Double(correct) / Double(cases.count) * 100
        if profiles {
            for (name, total) in profile.sorted(by: { $0.key < $1.key }) { print("段の時間 \(name): \(total)") }
        }
        print("正解: \(correct) / \(cases.count) (\(String(format: "%.1f", rate))%)  変換の時間 中央値: \(median) seconds")
    }

    /// 正解の文が辞書の語だけで作れるか(表記を読みにそろえた経路があるか)を行ごとに出す(--check-aligned)．
    /// 古典の候補に正解が出ないとき，語が辞書に無いのか，辞書にあるのに点が低くて落ちているのかを見分けるため．
    /// 1 行に「印<TAB>読みの長さ<TAB>最短の経路のコスト<TAB>正解の経路のコスト」(印は ○ 作れる，× 作れない)
    static func checkAligned(file: String, dictionaryPath: String) throws {
        let cases = try EvaluationCase.load(from: file)
        let dictionary = try ConverterDictionary(contentsOf: URL(fileURLWithPath: dictionaryPath))
        let classes = try dictionary.partOfSpeechText.map { text throws(PartOfSpeechTable.ParseError) in try PartOfSpeechTable(text: text) } ?? .azooKey
        let converter = LatticeConverter(dictionary: dictionary, settings: latticeSettings(classes: classes))
        for item in cases {
            let best = converter.bestPath(for: item.reading)?.cost
            let aligned = item.expected.compactMap { converter.alignedPath(text: $0, reading: item.reading)?.cost }.min()
            print("\(aligned == nil ? "×" : "○")\t\(item.reading.count)\t\(best.map { String(format: "%.2f", $0) } ?? "-")\t\(aligned.map { String(format: "%.2f", $0) } ?? "-")")
        }
    }

    /// 自作のエンジンのセッション(HajimeConverterEngine)を，今のエンジンと同じ評価(--evaluate と同じ物差し．SupplementedConverter も通す)で測る．
    /// 探索のデータは --ngram・--search-table などから読み，--reading-shares があれば並べ直しで足す
    @MainActor
    static func runSessions(file: String, dictionaryPath: String) throws {
        let shares = try Arguments().value(of: "--reading-shares").map { try ReadingShares(text: String(contentsOfFile: $0, encoding: .utf8)) }
        let engine = try HajimeConverterEngine(dictionaryFile: URL(fileURLWithPath: dictionaryPath), readingShares: shares) { settings in
            // --cost-limit: 経路に使う語のコストの上限をすべての語にかけて測る．--no-cost-limit: 上限をかけずに測る
            if CommandLine.arguments.contains("--cost-limit") { settings.limitsSymbolWordsOnly = false }
            if CommandLine.arguments.contains("--distinct-texts") { settings.keepsDistinctTexts = true }
            if CommandLine.arguments.contains("--no-distinct-texts") { settings.keepsDistinctTexts = false }
            if CommandLine.arguments.contains("--no-cost-limit") { settings.wordCostLimit = .infinity }
        }
        if let tables = try searchTables() { engine.useSearchTables(tables) }
        // --nihongokit <GGUF>: 自作の推論エンジンで nihongoKit を動かし，仲裁役に使う(結果を待つ)
        if let path = Arguments().value(of: "--nihongokit") {
            engine.useArbiter(model: try NihongoKitScorer(file: URL(fileURLWithPath: path)), rule: arbiterRule(from: DefaultSettings.converterArbiter))
            engine.waitsForInference = true
        }
        // --arbiter-search-count <数>: 仲裁役が広げる探索の経路の数．--arbiter-wide-count <数>: 広げた探索の文を足して比べる文の数の合計
        if let count = Arguments().value(of: "--arbiter-search-count").flatMap(Int.init) { engine.arbiterSearchCount = count }
        if let count = Arguments().value(of: "--arbiter-wide-count").flatMap(Int.init) { engine.arbiterWideCount = count }
        // --arbiter-wide-gap <点差>: 深い候補の歯止め(none で歯止めなし)
        if let gap = Arguments().value(of: "--arbiter-wide-gap") { engine.arbiterWideScoreGap = gap == "none" ? .infinity : Double(gap) ?? engine.arbiterWideScoreGap }
        // --dump-ranking-features: 並べ直しの学習の材料を JSON Lines で出す(この行より前には何も出さない)
        if CommandLine.arguments.contains("--dump-ranking-features") {
            try dumpRankingFeatures(cases: try EvaluationCase.load(from: file), engine: engine)
            return
        }
        print("自作のエンジンのセッション．探索のデータ:\(engine.hasSearchTables ? "あり" : "なし")，仲裁役: \(Arguments().value(of: "--nihongokit") == nil ? "なし" : "あり")")
        // --dump-ranked --wide <K>: 一覧の文の候補のあとに，探索を広げた文(--arbiter-search-count．既定 DefaultSettings.converterArbiterSearchCount)を足し，
        // 上位 K 個まで出す(仲裁役が比べる並び．点は一覧の候補は一覧の点，足した文は広げた探索の点)
        if CommandLine.arguments.contains("--dump-ranked"), let wide = Arguments().value(of: "--wide").flatMap(Int.init) {
            let searchCount = Arguments().value(of: "--arbiter-search-count").flatMap(Int.init) ?? DefaultSettings.converterArbiterSearchCount
            struct Ranked: Encodable { var text: String; var words: [[String]]; var score: Double }
            struct Record: Encodable { var id: Int; var reading: String; var context: String; var candidates: [Ranked] }
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.withoutEscapingSlashes]
            for (index, item) in try EvaluationCase.load(from: file).enumerated() {
                let session = engine.makeSession()
                session.setLeftContext(item.leftContext)
                var seen = Set<String>()
                var ranked = session.candidates(for: item.reading).filter { $0.readingCount == item.reading.count && seen.insert($0.text).inserted }.prefix(5).map {
                    Ranked(text: $0.text, words: $0.words.map { [$0.text, String($0.readingCount)] }, score: $0.score)
                }
                for candidate in engine.widerSentences(for: item.reading, context: item.leftContext ?? "", searchCount: searchCount)
                    where ranked.count < wide && seen.insert(candidate.text).inserted {
                    ranked.append(Ranked(text: candidate.text, words: candidate.words.map { [$0.surface, String($0.ruby.count)] }, score: Double(candidate.value)))
                }
                guard let line = try? encoder.encode(Record(id: index, reading: item.reading, context: item.leftContext ?? "", candidates: Array(ranked))) else { continue }
                print(String(decoding: line, as: UTF8.self))
            }
            return
        }
        // --dump-ranked: 読み全体の候補を JSON Lines で出す(今のエンジンの --dump-ranked と同じ形)
        if CommandLine.arguments.contains("--dump-ranked") {
            Evaluation.dumpRanked(cases: try EvaluationCase.load(from: file), makeSession: { engine.makeSession() },
                                  count: Arguments().value(of: "--count").flatMap(Int.init) ?? DefaultSettings.candidateTreeCandidateLimit)
            return
        }
        Evaluation.conversion(cases: try EvaluationCase.load(from: file), makeSession: { engine.makeSession() },
                              fusion: Arguments().value(of: "--nihongokit") != nil)
    }

    /// 並べ直しの学習の材料(--dump-ranking-features)．1 行に 1 つの読みで，セッションと同じ探索の並べ直す前の上位の候補ごとに，
    /// 表記(text)・書き方を直した表記(written)・読みに合うか(fits)・正解か(answer．written が期待のどれかと同じ)・密な特徴 48 個(dense)・疎な特徴の番号(sparse)を出す．
    /// 特徴はエンジンの計算(SearchLanguageModel.rankingFeatures)そのもの．dense の 30〜33 は今の重みの疎な重みの合計．
    /// 大きさを抑えるため，全部の候補に同じ回数ずつ出る疎な特徴は落とす(候補どうしの点の差に効かない)．
    /// text も written も期待と合う候補が無い行は，候補の特徴を出さない(count だけ)
    @MainActor
    private static func dumpRankingFeatures(cases: [EvaluationCase], engine: HajimeConverterEngine) throws {
        struct Candidate: Encodable { var text: String; var written: String; var fits: Bool; var answer: Bool; var dense: [Float]; var sparse: [UInt32] }
        struct Record: Encodable { var id: Int; var reading: String; var context: String?; var expected: [String]; var count: Int; var candidates: [Candidate] }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        for (index, item) in cases.enumerated() {
            let samples = engine.rankingSamples(for: item.reading, leftContext: item.leftContext) ?? []
            var candidates: [Candidate] = []
            if samples.contains(where: { item.expected.contains($0.written) || item.expected.contains($0.text) }) {
                var shared: [UInt32: Int]?
                for sample in samples {
                    let counts = sample.features.sparse.reduce(into: [UInt32: Int]()) { $0[$1, default: 0] += 1 }
                    shared = shared.map { $0.filter { counts[$0.key] == $0.value } } ?? counts
                }
                candidates = samples.map { sample in
                    Candidate(text: sample.text, written: sample.written, fits: sample.fitsReading, answer: item.expected.contains(sample.written),
                              dense: sample.features.dense.map(Float.init), sparse: sample.features.sparse.filter { shared?[$0] == nil })
                }
            }
            let line = try encoder.encode(Record(id: index, reading: item.reading, context: item.leftContext, expected: item.expected,
                                                 count: samples.count, candidates: candidates))
            print(String(decoding: line, as: UTF8.self))
        }
    }

    /// --ngram・--search-table などから探索のデータの組を読む．--search-table が無ければ nil
    static func searchTables() throws -> SearchTables? {
        let arguments = Arguments()
        guard let sequencesPath = arguments.value(of: "--search-table"), let languagePath = arguments.value(of: "--ngram") else { return nil }
        func table(_ name: String) throws -> FingerprintTable? {
            try arguments.value(of: name).map { try FingerprintTable(data: try Data(contentsOf: URL(fileURLWithPath: $0), options: .alwaysMapped)) }
        }
        let model = try SearchLanguageModel(sequences: SequenceTable(data: Data(contentsOf: URL(fileURLWithPath: sequencesPath), options: .alwaysMapped)),
                                            pairs: try table("--pair-table"), runs: try table("--run-table"),
                                            readingContext: try table("--reading-table"),
                                            wordSplits: try table("--split-table").map { try WordSplitTable(table: $0) },
                                            ranking: try arguments.value(of: "--ranking-table").map {
                                                try SentenceRankingWeights(data: try Data(contentsOf: URL(fileURLWithPath: $0), options: .alwaysMapped))
                                            },
                                            alwaysCountsEnd: arguments.value(of: "--search-end") == "always")
        return SearchTables(model: model, languageModel: try LanguageModelFile.load(at: URL(fileURLWithPath: languagePath)))
    }

    /// 仲裁役の決まり(既定値に --arbiter-weight・--arbiter-gap・--arbiter-min-length・--arbiter-count・--arbiter-short-length・--arbiter-short-weight を当てたもの)
    static func arbiterRule(from base: CandidateArbiter) -> CandidateArbiter {
        let arguments = Arguments()
        var arbiter = base
        if let weight = arguments.value(of: "--arbiter-weight").flatMap(Double.init) { arbiter.modelWeight = weight }
        if let length = arguments.value(of: "--arbiter-short-length").flatMap(Int.init) { arbiter.shortReadingLength = length }
        if let weight = arguments.value(of: "--arbiter-short-weight").flatMap(Double.init) { arbiter.shortReadingWeight = weight }
        if let gap = arguments.value(of: "--arbiter-gap") { arbiter.scoreGap = gap == "none" ? .infinity : Double(gap) ?? arbiter.scoreGap }
        if let length = arguments.value(of: "--arbiter-min-length").flatMap(Int.init) { arbiter.minimumReadingLength = length }
        if let count = arguments.value(of: "--arbiter-count").flatMap(Int.init) { arbiter.candidateCount = count }
        return arbiter
    }

    /// 格子の設定(既定値と，測るために替える引数)．品詞は辞書の表から
    static func latticeSettings(classes: PartOfSpeechTable) -> LatticeConverter.Settings {
        var settings = LatticeConverter.Settings(
            beginClass: classes.begin, endClass: classes.end,
            unknownClass: classes.unknown, unknownCost: DefaultSettings.converterUnknownCost,
            // --span-words <数>: 読みの同じ区間に置く語の数の上限を替えて測る
            maximumWordsPerSpan: Arguments().value(of: "--span-words").flatMap(Int.init) ?? DefaultSettings.converterMaximumWordsPerSpan,
            // --no-meaning: 文節どうしの意味のつながりを足さずに測る
            clauses: CommandLine.arguments.contains("--no-meaning") ? nil : .init(
                attachingClasses: classes.attaching, suffixClasses: classes.suffix,
                prefixClasses: classes.prefix, noMeaning: classes.noMeaning))
        // --state-margin <コスト>・--max-states <数>: 位置ごとに先に進める状態の差と数の上限を替えて測る
        settings.stateCostMargin = Arguments().value(of: "--state-margin").flatMap(Float.init) ?? DefaultSettings.converterStateCostMargin
        settings.maximumStatesPerPosition = Arguments().value(of: "--max-states").flatMap(Int.init) ?? DefaultSettings.converterMaximumStatesPerPosition
        // --end-connection: 文の終わりの品詞の接続のコストも足して測る
        settings.addsEndConnection = CommandLine.arguments.contains("--end-connection") || DefaultSettings.converterAddsEndConnection
        // 経路に使う語のコストの上限(既定は記号だけの語に)．--cost-limit ならすべての語に，--no-cost-limit なら上限をかけない
        settings.limitsSymbolWordsOnly = !CommandLine.arguments.contains("--cost-limit") && DefaultSettings.converterLimitsSymbolWordsOnly
        // --distinct-texts / --no-distinct-texts: 状態ごとに表記の同じ経路を 1 本にするかを替えて測る
        settings.keepsDistinctTexts = CommandLine.arguments.contains("--distinct-texts") || (DefaultSettings.converterKeepsDistinctTexts && !CommandLine.arguments.contains("--no-distinct-texts"))
        if !CommandLine.arguments.contains("--no-cost-limit") {
            settings.wordCostLimit = DefaultSettings.converterWordCostLimit
            settings.wordCostLengthAllowance = DefaultSettings.converterWordCostLengthAllowance
        }
        return settings
    }

    /// 今のエンジンと同じ引数(--ngram・--search-table・--reading-table・--split-table)から探索のデータの点の部品を作る．--search-table が無ければ nil
    private static func searchScorer(classes: PartOfSpeechTable) throws -> SearchPathScorer? {
        let arguments = Arguments()
        guard let sequencesPath = arguments.value(of: "--search-table"), let languagePath = arguments.value(of: "--ngram") else { return nil }
        func table(_ name: String) throws -> FingerprintTable? {
            try arguments.value(of: name).map { try FingerprintTable(data: try Data(contentsOf: URL(fileURLWithPath: $0), options: .alwaysMapped)) }
        }
        let model = try SearchLanguageModel(sequences: SequenceTable(data: Data(contentsOf: URL(fileURLWithPath: sequencesPath), options: .alwaysMapped)),
                                            pairs: try table("--pair-table"), runs: try table("--run-table"),
                                            readingContext: try table("--reading-table"),
                                            wordSplits: try table("--split-table").map { try WordSplitTable(table: $0) },
                                            ranking: try arguments.value(of: "--ranking-table").map {
                                                try SentenceRankingWeights(data: try Data(contentsOf: URL(fileURLWithPath: $0), options: .alwaysMapped))
                                            },
                                            alwaysCountsEnd: arguments.value(of: "--search-end") == "always")
        let languageModel = try LanguageModelFile.load(at: URL(fileURLWithPath: languagePath))
        // --reading-shares <reading-shares.tsv>: 語をその読みで読む割合を，上位の候補の並べ直しで足す(今のエンジンと同じ)
        let shares = try arguments.value(of: "--reading-shares").map { try ReadingShares(text: String(contentsOfFile: $0, encoding: .utf8)) }
        return SearchPathScorer.standard(model: model, languageModel: languageModel, readingShares: shares, classes: classes)
    }
}
