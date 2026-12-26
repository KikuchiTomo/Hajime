import Foundation
import KanaKanjiConverterModuleWithDefaultDictionary
import HajimeApplication
import HajimeDomain

/// 渡された辞書のディレクトリが辞書として読めない(BundledDictionary.requiredFiles のどれも無い)
public enum DictionaryDirectoryError: Error, Equatable {
    case notFound
}

/// 辞書と学習データを持つ変換エンジン．アプリ全体で 1 つ作り，入力欄ごとのセッションを渡す．
///
/// azooKey の型はこのモジュールの外に出さない(docs/dev/ARCHITECTURE.md)．
@MainActor
public final class AzooKeyConverterEngine: LearnedPhraseStoring {
    /// 変換器．メインスレッドと変換用のスレッド(conversionQueue)が順番に使う(ConverterGate)
    private let gate: ConverterGate
    /// 打鍵を待たせずに変換を求めるスレッド(AzooKeyConverterSession の裏の変換)．1 本ずつ流す
    nonisolated let conversionQueue = DispatchQueue(label: "men.haji.inputmethod.conversion", qos: .userInitiated)
    /// 合議の推論をするスレッド(FusionInference)
    nonisolated let fusionQueue = DispatchQueue(label: "men.haji.inputmethod.fusion", qos: .userInitiated)
    /// 読みのもっともらしさだけを求める変換器(Zenzai も学習も使わない軽い変換)．文の変換とは別に持ち，
    /// 文の変換(Zenzai)が動いているあいだも待たずに求められるようにする．辞書を別に読むぶん，メモリは増える
    private let lightGate: ConverterGate
    /// 読みのもっともらしさを裏で求めるスレッド
    nonisolated let lightQueue = DispatchQueue(label: "men.haji.inputmethod.plausibility", qos: .userInitiated)
    private let memoryDirectory: URL
    private let versionString: String
    /// 語をその読みで読む割合(辞書と一緒に作ったデータ)．無ければ nil(足さない)．辞書と一緒に切り替わる(useDictionary)
    private nonisolated var readingShares: ReadingShares? { models.withLock { $0.readingShares } }
    /// 精度を優先するモデル(small)と，速さを優先するモデル(xsmall)．どちらも確かめ済み．無ければ nil
    private let accurateZenzai: ZenzaiModel?
    private let fastZenzai: ZenzaiModel?
    /// 自前のモデル nihongoKit．変換の候補を作る位置では使わず，仲裁役(CandidateArbiter)に使う(打ち間違いの訂正にも，別の変換器で使う)．無ければ nil
    private let nihongoKit: ZenzaiModel?
    /// 設定で選んだモデルの使い方(apply(_:) で入れ替える)
    private var zenzaiChoice = ZenzaiModelChoice.accurate
    /// どのモデルを使うか(apply(_:) で入れ替える)．既定は nihongoKit(仲裁役)だけ
    private var zenzaiEnabled = DefaultSettings.settings.zenzaiEnabled
    private var jinenEnabled = DefaultSettings.settings.jinenEnabled
    private var nihongoKitEnabled = DefaultSettings.settings.nihongoKitEnabled
    /// AI のモデルをいつ使うか．使わないなら，モデルが無いときと同じに変換する
    private var aiUsage = AIUsage.automatic
    /// 変換に効く設定(学習・日付・絵文字)．apply(_:) で入れ替える
    private var learningType: LearningType = .inputAndOutput
    /// 絵文字の辞書．変換の設定(options)には渡さない．変換ライブラリが引くのは確定後の予測(requestPostCompositionPredictionCandidates)だけで，ここでは呼ばない
    private let emojiDictionary = EmojiDictionaryHolder()
    private var usesEmoji = true
    private var userDictionary: [UserDictionaryEntry] = []
    /// 設定のユーザー辞書(絞り込む前)．リンクした辞書の単語が変わったときに合わせ直すために持つ
    private var lastUserDictionary: [UserDictionaryEntry] = []
    /// リンクした辞書の単語(setLinkedDictionaryEntries で入れ替える)．ユーザー辞書の語と合わせてエンジンに渡す
    private var linkedDictionaryEntries: [UserDictionaryEntry] = []
    /// 入れる時に中身を決める語(TextTemplate)を使う設定か．apply(_:) で入れ替える
    private var expandsTemplates = DefaultSettings.settings.dynamicDictionary
    /// 取り込んだ辞書から引いた語(R-16)．ユーザー辞書と合わせて動的な辞書としてエンジンに渡す
    private var auxiliaryWords: [AuxiliaryWord] = []
    /// Zenzai を使った変換にかかった時間の移動平均(秒)．まだ測っていなければ nil
    private var zenzaiCost: Double?
    /// 合議に使う別のモデル(jinen の small と xsmall)．どちらのファイルも無ければ合議しない
    let otherModelSlot: ConversionModelSlot
    /// 設定で選んだ Jinen モデル(apply(_:) で入れ替える)
    private var jinenChoice = JinenModelChoice.automatic
    private let now: () -> ContinuousClock.Instant
    /// モデルを読めなかったときに，種類と理由を渡す(打った文字は渡さない)．標準エラーなどに書く
    public var onModelLoadFailure: ((_ model: String, _ reason: String) -> Void)? {
        get { otherModelSlot.onFailure }
        set { otherModelSlot.onFailure = newValue }
    }
    /// 合議を 1 歩進めるたびに呼ぶ．別のモデルを手放すまでの時間(IdleAction)を，要求だけでなく合議からも数え直すのに使う
    public var onFusionActivity: (() -> Void)?
    /// 合議 1 回(別のモデルの変換・読みにそろえる・採点)にかかった時間の移動平均(秒)
    private var fusionCost: Double?
    private var fusionCount = 0
    private var lastFusionTime: ContinuousClock.Instant?

    /// - Parameters:
    ///   - memoryDirectory: 学習データとユーザー辞書を置くディレクトリ．本人だけが読み書きできる権限で作る
    ///   - versionString: エンジンに渡すアプリのバージョンの文字列
    ///   - zenzai: 確かめ済みの Zenzai モデル(small)．nil なら Zenzai を使わない
    ///   - fastZenzai: 確かめ済みの速さを優先する Zenzai モデル(xsmall)．nil なら設定にかかわらず zenzai だけを使う
    ///   - dictionaryDirectory: かな漢字変換の辞書(dictionary.pack か louds/・cb/・p/ と，mm.binary を持つディレクトリ)．nil なら azooKey に同梱の辞書を使う
    ///   - jinen: 確かめ済みの Jinen モデル(small)．jinen と fastJinen の両方が nil なら合議しない(ADR 0016 の案 2)
    ///   - fastJinen: 確かめ済みの Jinen モデル(xsmall)
    ///   - nihongoKit: 確かめ済みの自前のモデル nihongoKit．Zenzai を使わない変換で，仲裁役(CandidateArbiter)に使う
    ///   - readingIndexFile: 辞書と一緒に作った索引(ReadingIndex)のファイル．nil か，形が合わなければ，起動のあとで裏で辞書の本文から作る
    ///   - buildsReadingIndex: 辞書の語の読みの前方一致の索引(ReadingIndex)を，起動のあとで裏で作るか．辞書のディレクトリを渡したときだけ作る．作らなければ予測は履歴とエンジンのものだけ
    /// 文字 n-gram の言語モデル．あれば，Zenzai を使わない変換の文全体の候補を，辞書のコストにこの点数を足して並べ直す
    fileprivate var languageModel: CharacterNGramModel? { models.withLock { $0.languageModel } }
    /// 探索の中で使う言語モデル(試作)．languageModel とこれの両方があれば，Zenzai を使わない文の変換で，
    /// 経路の表記の点を探索の中で足し，上位の候補を共起のデータで再ランキングする
    private var searchModel: SearchLanguageModel? { models.withLock { $0.searchModel } }
    /// 起動の後から入れ替わるデータ(useSearchTables)．変換のたびに今の値を読む
    private let models: ConversionModelsBox
    /// 今のデータの組の通し番号．useSearchTables で入れ替わるたびに 1 増える(セッションが，前のデータで求めた結果を捨てるために見る．
    /// 使い終えたオブジェクトの番地は次のオブジェクトに使い回されるので，番地では見分けられない)
    fileprivate var modelsRevision: Int { models.withLock { $0.revision } }

    /// 探索のデータを読み終えたら，その場で探索のデータを使う変換に切り替える．以後の変換から効く(いま変換中のものは，始めた時のデータで終える)．
    /// 点数の使い回し(PathScoreCache)はデータごとのものなので，作り直す
    public nonisolated func useSearchTables(languageModel: CharacterNGramModel, searchModel: SearchLanguageModel) {
        models.withLock { $0 = ConversionModels(languageModel: languageModel, searchModel: searchModel, readingShares: $0.readingShares, revision: $0.revision + 1) }
    }

    /// 同梱の辞書が合わずに azooKey の辞書で動き始めたあと，合った辞書に切り替える(retryDictionaryInBackground)．確かめ終えた辞書だけを渡す．
    /// 以後の変換から効き，前の辞書で求めた結果は，どの入力欄でも次の変換の前に捨てる(modelsRevision)．学習とモデルはそのまま使い続ける．
    /// - Returns: 切り替えたか．文字の番号の一覧が今の辞書と違うと，学習のデータを読み違えるので切り替えない
    @discardableResult
    nonisolated func useDictionary(_ dictionary: BundledDictionary) -> Bool {
        // 辞書を開くのは鍵の外で済ませ，打鍵を待たせない
        let store = DicdataStore(dictionaryURL: dictionary.url)
        let lightStore = DicdataStore(dictionaryURL: dictionary.url)
        guard gate.use({ $0.replaceDictionary(with: store) }) else { return false }
        _ = lightGate.use { $0.replaceDictionary(with: lightStore) }
        let shares = dictionary.readingShares
        models.withLock { $0 = ConversionModels(languageModel: $0.languageModel, searchModel: $0.searchModel, readingShares: shares, revision: $0.revision + 1) }
        readingIndex.beginBuilding()
        readingIndex.finishBuilding(ReadingIndex.load(file: dictionary.readingIndexURL, dictionaryDirectory: dictionary.url))
        return true
    }

    /// - Parameter readingShares: 語をその読みで読む割合．候補を選ぶ段で足す
    public init(memoryDirectory: URL, versionString: String, zenzai: ZenzaiModel? = nil, fastZenzai: ZenzaiModel? = nil,
                jinen: JinenModel? = nil, fastJinen: JinenModel? = nil, nihongoKit: ZenzaiModel? = nil, dictionaryDirectory: URL? = nil,
                languageModel: CharacterNGramModel? = nil, searchModel: SearchLanguageModel? = nil, readingIndexFile: URL? = nil, buildsReadingIndex: Bool = true,
                readingShares: ReadingShares? = nil,
                loadOtherModel: @escaping @Sendable (URL) throws -> any ConversionModel = { try JinenConversionModel(url: $0) },
                now: @escaping () -> ContinuousClock.Instant = { .now }) throws {
        self.now = now
        // 辞書の場所を誤ると，エンジンは何も言わずに語の無い状態で動き，変換がほぼすべて読みのままになる．作る前に止める
        if let dictionaryDirectory {
            guard BundledDictionary.isDictionary(at: dictionaryDirectory) else { throw DictionaryDirectoryError.notFound }
        }
        try FileManager.default.createDirectory(
            at: memoryDirectory,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        self.memoryDirectory = memoryDirectory
        self.models = ConversionModelsBox(ConversionModels(languageModel: languageModel, searchModel: searchModel, readingShares: readingShares))
        self.versionString = versionString
        self.accurateZenzai = zenzai
        self.fastZenzai = fastZenzai
        self.nihongoKit = nihongoKit
        self.otherModelSlot = ConversionModelSlot(label: "jinen", files: [jinen, fastJinen].compactMap { $0 }.map { .init(name: $0.variant.rawValue, url: $0.url) },
                                                  order: [], now: now, load: loadOtherModel)
        self.gate = ConverterGate(dictionaryDirectory.map { KanaKanjiConverter(dicdataStore: DicdataStore(dictionaryURL: $0)) } ?? KanaKanjiConverter.withDefaultDictionary())
        self.lightGate = ConverterGate(dictionaryDirectory.map { KanaKanjiConverter(dicdataStore: DicdataStore(dictionaryURL: $0)) } ?? KanaKanjiConverter.withDefaultDictionary())
        self.sentenceEndConnections = dictionaryDirectory.map(SentenceEndConnections.init(dictionaryDirectory:))
        // 読みどうしを比べる変換は，後ろが同じ読みをいくつも変換する(「gitをつかう」と「データをつかう」)．後ろの部分の辞書の語を読み直さない
        lightGate.use { $0.maximumCachedDictionaryWordCount = DefaultSettings.maximumCachedLightDictionaryWords }
        if let dictionaryDirectory, buildsReadingIndex {
            let box = readingIndex
            box.beginBuilding()
            DispatchQueue.global(qos: .utility).async { box.finishBuilding(ReadingIndex.load(file: readingIndexFile, dictionaryDirectory: dictionaryDirectory)) }
        }
        // 設定を受け取る前は，既定の設定のモデルの使い方にする
        otherModelSlot.choose(otherModelOrder)
    }

    /// 読みに合う絵文字(EmojiLooking)．肌の色などを変えた形は除く．パレットのデータを持たない作り(Linux)で使う．
    /// azooKey の絵文字の辞書は，どの絵文字にも絵文字の形を選ぶ印(U+FE0F)を後ろに付けている(「😀」の後ろにも付き，
    /// 「🖐」には 2 つ付く)．同じ絵文字のエンジンの辞書の語と重なって見えたり，確定した文字に余計な印が入ったりしないよう，
    /// 要らない印を除く．azooKey の絵文字の辞書は名前を持たないので，文節の語(word)とは照らし合わせない
    public func emoji(for reading: String, word: EmojiWord, limit: Int) -> [String] {
        var seen = Set<String>()
        // 辞書は変換器と別に持つが，変換用のスレッドと同時に引かないよう，変換器と同じ鍵をかけて引く
        let replacer = emojiDictionary.replacer
        return gate.use { _ in replacer.getSearchResult(query: reading, target: [.emoji], ignoreNonBaseEmoji: true) }
            .map { Self.withoutExtraEmojiStyle($0.text) }
            .filter { seen.insert($0).inserted }
            .prefix(max(limit, 0)).map { $0 }
    }

    /// 名前は持たない(パレットのデータに名前がある)
    public func name(of emoji: String) -> String? { nil }

    /// 選んだ絵文字は覚えない(覚えるのはパレットのデータを使うとき)
    public func didCommit(_ emoji: String, reading: String) {}

    /// 絵文字の形で描く字(Emoji_Presentation)のあとの U+FE0F と，続けて重なった U+FE0F を除く
    static func withoutExtraEmojiStyle(_ text: String) -> String {
        let style: Unicode.Scalar = "\u{FE0F}"
        var scalars = String.UnicodeScalarView()
        for scalar in text.unicodeScalars {
            if scalar == style, let previous = scalars.last, previous == style || previous.properties.isEmojiPresentation { continue }
            scalars.append(scalar)
        }
        return String(scalars)
    }

    /// 入力欄ひとつぶんの変換．検証木の採点(CandidateScoring)と合議(CandidateFusing)も同じものが受け持つ
    public func makeSession() -> any KanaKanjiConverting & CandidateScoring & CandidateFusing {
        // 読みのもっともらしさを測る変換は，表示する変換と状態を混ぜないよう別のセッションで行う
        let lightSessionID = lightGate.use { $0.createSession() }
        return gate.use { converter in
            AzooKeyConverterSession(engine: self, sessionID: converter.createSession(), scoringSessionID: converter.createSession(),
                                    typingSessionID: converter.createSession(), restSessionID: converter.createSession(), lightSessionID: lightSessionID)
        }
    }

    /// 最初の変換で Zenzai モデルの準備が走るので，起動時に一度変換しておく．入力内容は使わない
    /// 入力中の表示で Zenzai を使わないか．Zenzai の変換が 1 キーの時間に収まらない環境(GPU の無い Windows など)だけ true
    var skipsZenzaiWhileTyping: Bool {
        !waitsForModels && Self.exceedsTypingBudget(zenzaiCost, budget: typingBudget)
    }

    /// 入力中の表示で Zenzai を使ってよい 1 回の時間(秒)．評価の道具だけが，遅いマシンで速い PC の段取りを確かめるために替える
    public var typingBudget = DefaultSettings.zenzaiTypingBudget

    /// 評価の道具で，時間による切り替え(入力中の表示で Zenzai を使わない・採点と合議を Space で待たない)をすべてやめ，
    /// 言語モデルの結果を必ず待つ(マシンの負荷で評価の結果が変わらないように)．アプリでは使わない
    public var waitsForModels = false

    /// 評価の道具で，仲裁役で比べた候補と点数を読みごとに残す(ArbiterReporting)．アプリでは使わない
    public var recordsArbiterReports = false

    /// 辞書の語の読みの前方一致の索引(履歴が無くても，打った読みの続きを予測するため)．辞書のディレクトリを渡したときに，起動のあとで裏で作る
    let readingIndex = ReadingIndexBox()

    /// 索引から予測を出す条件(PredictionTuning)．評価の道具が替えて試す．アプリは既定のまま使う
    public var predictionTuning = PredictionTuning.standard

    /// 作った索引の語の数とバイト数(測るため)．作っていなければ nil
    public var readingIndexSummary: (words: Int, bytes: Int)? { readingIndex.current.map { ($0.count, $0.byteCount) } }

    /// 索引を作り終えるまで待つ(評価の道具で，作る前後で結果が揺れないように)．アプリでは使わない
    public func waitForReadingIndex() { readingIndex.wait() }

    /// Zenzai を使った変換の時間を覚える(打鍵が止まったときや Space の変換も測り，速い環境に戻ったら入力中にも使う)
    func recordZenzaiCost(_ duration: Duration) {
        zenzaiCost = Self.smoothedCost(zenzaiCost, adding: duration)
    }

    nonisolated static func smoothedCost(_ current: Double?, adding duration: Duration) -> Double {
        let seconds = Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1e18
        guard let current else { return seconds }
        return current + (seconds - current) * DefaultSettings.zenzaiCostSmoothing
    }

    nonisolated static func exceedsTypingBudget(_ cost: Double?, budget: Double = DefaultSettings.zenzaiTypingBudget) -> Bool {
        (cost ?? 0) > budget
    }

    /// Zenzai に渡す条件のタグ(プロフィール・話題・文体・好み．各 25 字まで)．既定は空で，空なら変換の結果は変わらない．
    /// 手で書いたタグが正解率を上げるかを測る評価の道具だけが入れる(アプリは入れない)．打った文字は入れない
    public var zenzaiConditions = ZenzaiConditions()

    /// 1 回の採点(検証木)で評価するトークンの数の上限．かかった時間では変えない(遅い PC でも候補の順が変わらないように)．
    /// 評価の道具だけが替える
    public var candidateTreeTokenLimit = DefaultSettings.candidateTreeTokenLimit

    /// 検証木の採点 1 回(プロンプトを評価し直す時間を含む)の時間の移動平均(秒)．まだ測っていなければ nil
    private var scoringCallCost: Double?
    /// 採点した回数．最初の 1 回は GPU の準備の時間を含むので，時間の平均に入れない
    private var scoringCallCount = 0
    /// 最後に採点した時刻．遅い環境とみなしたあとも，ときどき採点して速さを測り直すのに使う
    private var lastScoringTime: ContinuousClock.Instant?

    func recordScoringCallCost(_ duration: Duration) {
        scoringCallCount += 1
        lastScoringTime = .now
        guard scoringCallCount > 1 else { return }
        scoringCallCost = Self.smoothedCost(scoringCallCost, adding: duration)
    }

    /// 採点が遅い環境か．採点 1 回の時間の移動平均が DefaultSettings.candidateScoringSlowThreshold を超えたら，
    /// 打鍵の合間に前もって求めた点数だけを使う(Space で待たせない)．
    /// 最後の採点から DefaultSettings.candidateScoringProbeInterval たったら，次の 1 回は採点して速さを測り直す(混んでいたあと速さが戻るように)．
    /// 求めていなければ，候補を出したあとで求めて並べ替える．評価の道具で結果を待つときは，遅いとみなさない
    var prefersPrecomputedScores: Bool {
        guard !waitsForModels else { return false }
        // CPU で推論する環境では，測り直すための 1 回でも Space を待たせない(候補の多い一覧では数秒かかることがある)
        if Self.infersOnCPU { return true }
        guard (scoringCallCost ?? 0) > DefaultSettings.candidateScoringSlowThreshold else { return false }
        guard let lastScoringTime else { return true }
        return ContinuousClock.now - lastScoringTime < .seconds(DefaultSettings.candidateScoringProbeInterval)
    }

    /// Jinen モデルを「自動」にしたときに使う大きさ．設定の画面に出す．速さでは変えない(遅い PC でも同じ変換になるように)
    public var automaticJinenModel: JinenModelChoice? {
        guard usesZenzai, !otherModelSlot.isEmpty else { return .off }
        return otherModelSlot.has(JinenModel.Variant.small.rawValue) ? .small : .xsmall
    }

    /// 合議に使う jinen の大きさの順．設定で選んだもの(「自動」なら small)が先で，使えなければもう一方．使わない設定なら空
    private var otherModelOrder: [String] {
        guard aiUsage != .never, jinenEnabled else { return [] }
        let order: [JinenModel.Variant] = switch jinenChoice {
        case .off: []
        case .small, .automatic: [.small, .xsmall]
        case .xsmall: [.xsmall, .small]
        }
        return order.map(\.rawValue)
    }

    /// 合議に使う jinen の大きさ．使わない設定のときと，どちらのモデルも使えないときは nil
    public var resolvedJinenVariant: JinenModel.Variant? { otherModelSlot.resolvedName.flatMap(JinenModel.Variant.init(rawValue:)) }

    /// 別のモデルを使わない(使えない)ときに，Zenzai・言語モデル・探索の点数だけを足して選ぶか．言語モデルなどのデータが無ければ選ばない
    public var selectsWithoutOtherModel: Bool { usesZenzai && otherModelSlot.resolvedName == nil && combinedSelectionTable != nil }

    /// 合議に使う別のモデル．読み終わるまで待つ．使わないとき，モデルが無いとき，Zenzai を使わないとき，読めなかったときは nil
    var otherModel: (any ConversionModel)? { usesZenzai ? otherModelSlot.model() : nil }

    /// 合議に使う別のモデルを，待たずに使えるか．読んでいなければ，裏で読み始める
    func readyOtherModel() -> ConversionModelSlot.Readiness { usesZenzai ? otherModelSlot.ready() : .unavailable }

    /// 2 つのモデルが使える状態か(設定の「情報」に出す)
    public var modelStatuses: LanguageModelStatuses {
        // 1 つ目は，Zenzai を使う設定なら Zenzai，使わない設定なら仲裁役の nihongoKit
        let mainModel: ZenzaiModel?? = aiUsage == .never ? nil : zenzaiEnabled ? .some(zenzai) : nihongoKitEnabled ? .some(nihongoKit) : nil
        let main: LanguageModelStatus = mainModel.map { model in model.map { gate.hasFailedToLoad($0.url) ? .failed : .available } ?? .missing } ?? .unused
        let second: LanguageModelStatus
        if otherModelSlot.order.isEmpty {
            second = .unused
        } else if !otherModelSlot.order.contains(where: otherModelSlot.has) {
            // 使う順のどのファイルも無い(入れ物にほかのモデルのファイルがあっても，使う設定のものが無ければ無いと出す)
            second = .missing
        } else {
            // 選んだ大きさが読めず，もう一方で動いているときも，読めなかったことを知らせる
            second = otherModelSlot.hasFailures ? .failed : .available
        }
        return LanguageModelStatuses(main: main, second: second)
    }

    /// 読み込んでいる別のモデルを，最後の合議から idle たっていれば手放す．手放したら true．
    /// 手放しても変換の結果は変わらない(次の合議で読み直す)．読み直す時間は，その合議の 1 回目だけ増える．
    /// 合議の途中の手順は ConversionModelSlot.generation で見分けるので，使っている最中には手放さない
    @discardableResult
    public func releaseIdleOtherModel(after idle: Duration) -> Bool {
        guard otherModelSlot.loadedName != nil else { return false }
        if let lastFusionTime, now() - lastFusionTime < idle { return false }
        otherModelSlot.unload()
        return true
    }

    /// 確定したあと，時計で始めて，次の文の左の文脈を前もって言語モデルに読ませるか(AzooKeyConverterSession.warmUp)．
    /// 評価の道具だけが false にする．次の文の計算に割り込むかが速さで変わり，点数の端数が変わるため
    public var warmsLeftContext = true

    /// 前の文の計算の使い回しを捨てる．評価の道具が文ごとに呼び，前に流した文で結果が変わらないようにする．アプリでは使わない．
    /// 言語モデルは，前の計算のうち先頭が同じ分を使い回す．答えは同じはずだが，一度に計算する量が変わると点数の端数が変わり，僅差の候補が入れ替わる．
    /// Zenzai の計算の文脈は外から空にできないので，覚えた結果を捨ててから，いつも同じ短い読みを変換して，使い回せる分をいつも同じにする
    public func forgetPreviousInference() {
        otherModelSlot.unload()
        // 裏で読み込むと，間に合うかが速さで変わるので，ここで読み終える
        _ = otherModel
        gate.use { $0.purgeZenzaiMemoizationCache() }
        let session = makeSession()
        _ = session.candidates(for: "ぬるぽんず")
        session.endComposition()
        gate.use { $0.purgeZenzaiMemoizationCache() }
    }

    /// 言語モデルを CPU で推論する環境か(Windows と Linux の llama.cpp は CPU のライブラリだけを入れている)
    static var infersOnCPU: Bool {
        #if os(Windows) || os(Linux)
        true
        #else
        false
        #endif
    }

    /// 合議の 1 歩(推論 1 回など)にかかった時間を覚える
    func recordFusionStepCost(_ duration: Duration) {
        fusionCount += 1
        lastFusionTime = now()
        onFusionActivity?()
        // 最初の数歩はモデルの準備を含むので数えない
        guard fusionCount > 3 else { return }
        fusionCost = Self.smoothedCost(fusionCost, adding: duration)
    }

    /// 合議が遅い環境か．1 歩の時間の移動平均が DefaultSettings.fusionSlowStepThreshold を超えたら，打鍵の合間に前もって求めた結果だけを使い，
    /// Space では求めない．最後の合議から DefaultSettings.candidateScoringProbeInterval たったら，次は Space でも求めて速さを測り直す
    var prefersPrecomputedFusion: Bool {
        // 評価の道具で結果を待つときは，遅いとみなさない(prefersPrecomputedScores と同じ)
        guard !waitsForModels else { return false }
        // CPU で推論する環境(Windows・Linux)では，Space で合議を待たない
        if Self.infersOnCPU { return true }
        guard (fusionCost ?? 0) > DefaultSettings.fusionSlowStepThreshold else { return false }
        guard let lastFusionTime else { return true }
        return ContinuousClock.now - lastFusionTime < .seconds(DefaultSettings.candidateScoringProbeInterval)
    }

    /// 合議で，2 つのモデル・言語モデル・探索の点数を足して第 1 候補と候補の並びを決めるか(CombinedSelection)．
    /// 評価の道具が，同じビルドで今までの合議(2 つのモデルの点数だけで比べる)と比べるために切り替える
    public var usesCombinedSelection = true
    /// 終助詞だけが続く文の頭の動詞(いくぞ)を漢字にするか(UsageWriting)．評価の道具が，同じビルドで比べるために切り替える
    public var writesLeadingVerbInKanji = true
    /// 文がここで終わる見込み(SentenceEndMixture)．合議と，AI を使わない変換の選び直しで使う．評価の道具が，同じビルドで比べるために替える
    public var sentenceEndProbability = DefaultSettings.sentenceEndProbability
    /// AI を使わない変換でも，文がここで終わる見込みを使うか．混ぜ方の測定が済んでいないので使わない．評価の道具が，同じビルドで比べるために切り替える
    public var mixesSentenceEndWithoutModels = false
    /// 最後の語と文末のつながりの値．辞書の場所を渡されていないとき(azooKey に同梱の辞書)は nil
    private let sentenceEndConnections: SentenceEndConnections?
    /// 点数を足して選ぶときの重み．重みは言語モデルと探索のデータの点数の目盛りに合わせて決めた値なので，データを替えるときはこれも替える
    public var combinedSelectionWeights = DefaultSettings.combinedSelectionWeights
    /// 文全体の候補を学習した重みで選び直せたときの重み．nil なら，いつも combinedSelectionWeights を使う．
    /// 学習した重みの並びは，1 番目が今の重みの 1 番目より漢字が多いときだけ使う(CombinedSelection.order．
    /// 漢字が増えない直しで，かなと漢字の書き分けが壊れたため．評価で #827 が 1 行純減したのを受けた形)
    public var learnedSelectionWeights: CombinedSelection.Weights? = DefaultSettings.learnedSelectionWeights
    /// AI を使わない変換の点差がこの値を超えたら，AI に尋ねない．nil なら，いつも尋ねる
    public var settlingMargin: Double? = DefaultSettings.settlingMargin
    /// メインのモデルまでの点差がこの値を超えたら，別のモデルに尋ねない．nil なら，いつも尋ねる
    public var otherModelMargin: Double? = DefaultSettings.otherModelMargin
    /// 設定で「すべての文」を選んだら，点差に関わらず尋ねる
    fileprivate var effectiveSettlingMargin: Double? { aiUsage == .always ? nil : settlingMargin }
    fileprivate var effectiveOtherModelMargin: Double? { aiUsage == .always ? nil : otherModelMargin }
    /// 足し合わせる点のうち，別のモデルの点
    private static let otherModelTerm = SelectionTerm.model(1)
    /// 使う点に合わせた重み．別のモデルを使わなければ，その点を残りの点から見積もる
    fileprivate func selectionWeights(usesOtherModel: Bool) -> (base: CombinedSelection.Weights, learned: CombinedSelection.Weights?) {
        let removed: Set<SelectionTerm> = usesOtherModel ? [] : [Self.otherModelTerm]
        let covariance = DefaultSettings.selectionCovariance
        return (combinedSelectionWeights.removing(removed, covariance), learnedSelectionWeights?.removing(removed, covariance))
    }
    /// 点数を足して選ぶときに比べる，言語モデルを使わない変換の文全体の候補の数
    public var combinedSelectionSearchCount = DefaultSettings.combinedSelectionSearchCount
    /// 第 1 候補のかなを漢字に替えただけの表記を前に出す点数の差(NotationPromotion)．0 なら出さない
    public var notationPromotionMargin = DefaultSettings.notationPromotionMargin

    /// 点数を足して選ぶときに使う言語モデル．使わないときは nil(今までの合議で決める)．
    /// 探索の値の目盛りは探索の中で言語モデルの点を足す変換のものなので，その変換が使えるときだけ使う
    var combinedSelectionTable: CharacterNGramModel? {
        guard usesCombinedSelection, searchModel != nil else { return nil }
        return languageModel
    }

    /// jinen だけで読みを変換する(評価の道具が 1 文の時間を測るのに使う)．使う大きさは設定の jinenModel で決まる．使えなければ nil
    public func jinenConversion(reading: String, leftContext: String?) -> String? {
        otherModel?.convert(reading: reading, leftContext: leftContext ?? "")
    }

    /// 表記を読みにそろえられるか(評価の道具用)．そろえた表記を返す．そろえられなければ nil
    public func alignedText(_ text: String, reading: String) -> String? {
        let session = makeSession()
        defer { session.endComposition() }
        return (session as? AzooKeyConverterSession)?.alignedText(text, reading: reading)
    }

    public func warmUp() {
        let session = makeSession()
        _ = session.candidates(for: Self.warmUpReading)
        session.endComposition()
        // 最初の変換はモデルの準備の時間を含むので，Zenzai の時間として数えない
        zenzaiCost = nil
        // 絵文字の辞書は最初の変換には要らない．絵文字を使う設定なら，最初の変換のあとに裏で読んでおき，初めて引くときに待たせない
        if usesEmoji { emojiDictionary.preload() }
    }

    private static let warmUpReading = "きょうはいいてんきです"

    /// 学習データをファイルに書き出す．入力欄からフォーカスが外れたときなどに呼ぶ
    public func flushLearning() {
        guard learningType == .inputAndOutput else { return }
        settleLastPhrase(erased: false)
        gate.use { converter in
            restoreLearningConfig(converter)
            converter.stopComposition()
            converter.commitUpdateLearningData()
        }
    }

    /// プロセスが終わる前に，まだ書いていない学習をファイルに書き出す．裏の推論はやめさせる．
    /// 呼んだあとは，裏のスレッドが変換器を使わないうちにプロセスを終える(変換器を持ったまま戻る)．
    /// - Parameter limit: 変換器を使えるまで待つ時間の上限．過ぎたら書かずに false を返す(ファイルは前に書き出したときのまま残る)
    public func flushLearningBeforeExit(within limit: Duration) -> Bool {
        gate.takeForExit(until: .now + limit) { [learningType] converter in
            guard learningType == .inputAndOutput else { return }
            settleLastPhrase(erased: false)
            restoreLearningConfig(converter)
            converter.stopComposition()
            converter.commitUpdateLearningData()
        }
    }

    /// azooKey は学習の設定を変換器に 1 つだけ持ち，変換を求めるたびにその要求の設定で上書きする．学習を使わない要求
    /// (plausibility・語の区切り・辞書の候補)のあとに学習を書くと，「学習しない」設定のまま捨てられ，ファイルにも書き出されない
    /// (確定した語が次の変換で上に来ない)．学習を書く・忘れる・書き出す前に，今の学習の設定で 1 文字の軽い要求を通して設定を戻す
    /// type を渡すと，今の設定の代わりにその学習の設定にする(学習を読むだけ・無効にしていても，覚えた語句を消せるように)
    fileprivate func restoreLearningConfig(_ converter: KanaKanjiConverter, as type: LearningType? = nil) {
        restoringLearningConfig(as: type)(converter)
    }

    /// restoreLearningConfig と同じ操作を，今の設定で作っておき，あとで行える形にして返す
    fileprivate func restoringLearningConfig(as type: LearningType? = nil) -> @Sendable (KanaKanjiConverter) -> Void {
        var composing = ComposingText()
        composing.insertAtCursorPosition(Self.learningConfigReading, inputStyle: .direct)
        var options = options(leftContext: nil, usesZenzai: false, candidateCount: 1)
        options.textReplacer = .empty
        options.specialCandidateProviders = []
        options.typoCorrectionMode = .disabled
        if let type { options.learningType = type }
        return { [composing, options] converter in _ = converter.requestCandidates(composing, options: options) }
    }

    private static let learningConfigReading = "あ"

    /// 学ぶのを待っている語句と，1 回目の確定で学ばせなかった語句(PhraseLearning)
    private var phraseLearning = PhraseLearning()

    /// 確定した語句を，次の入力が始まるか書き出すまで，学ばせずに待つ
    /// - Parameter chosen: 利用者が選び直した候補か
    fileprivate func awaitPhrase(_ phrase: KanaKanjiConverterModule.Candidate, words: [DicdataElement], chosen: Bool) {
        settleLastPhrase(erased: false)
        // 学習を止めているあいだに確定した語句は，再開したあとで学ばないよう，待たせもしない
        guard learningType == .inputAndOutput else { return }
        // 前に学んだ語句は，打ち間違いかを見ずに学ぶ
        let isTrusted = chosen || words.allSatisfy { $0.metadata.contains(.isLearned) }
            || !typoCheck.looksMistyped(words.map { .init(text: $0.word, reading: KanaWidth.hiragana(from: $0.ruby)) })
        phraseLearning.wait(for: phrase, judgement: !isTrusted ? .doubtful : phrase.data.contains(where: looksMistyped) ? .confirmed : .plain)
    }

    /// 待っている語句を学ばせるか，やめる(KanaKanjiConverting.settleLastPhrase)．やめた語句を返す
    @discardableResult
    fileprivate func settleLastPhrase(erased: Bool) -> KanaKanjiConverterModule.Candidate? {
        if erased { return phraseLearning.discard() }
        let (phrase, times) = phraseLearning.settle()
        guard let phrase, times > 0 else { return nil }
        gate.use { converter in
            // 前の候補とのつながりは覚えない(語句だけを覚える)
            converter.stopComposition()
            restoreLearningConfig(converter)
            converter.stopComposition()
            for _ in 0..<times {
                converter.updateLearningData(phrase)
                converter.stopComposition()
            }
        }
        return nil
    }

    private var typoCheck: PhraseTypoCheck { PhraseTypoCheck(model: languageModel) }

    /// 1 回だけ確定して学んだ語句で，打ち間違いらしい所があるか．入力中の予測に出さない(この決まりができる前に学んだものも出さない)
    fileprivate func isDoubtfulHistory(_ data: [DicdataElement]) -> Bool {
        guard data.count == 1, data[0].metadata.contains(.isLearned), PhraseLearning.wasLearnedOnce(data[0]) else { return false }
        return looksMistyped(data[0])
    }

    private func looksMistyped(_ phrase: DicdataElement) -> Bool {
        typoCheck.looksMistyped(phrase: phrase.word, reading: KanaWidth.hiragana(from: phrase.ruby))
    }

    /// 学んだことをすべて消す
    public func resetLearning() {
        phraseLearning = PhraseLearning()
        gate.use { $0.resetMemory() }
    }

    /// 学習した語句の一覧．まだ書き出していない分も入るよう，書き出してからファイルを読む
    public func learnedPhrases() -> [LearnedEntry] {
        flushLearning()
        return gate.use { _ in LearnedMemoryFile(directory: memoryDirectory).entries() }
    }

    /// 選んだ語句を学習から消す．表記と読みが同じ語句だけが消える(品詞の違うものはまとめて消える)
    public func forget(_ phrases: [LearnedEntry]) {
        guard !phrases.isEmpty else { return }
        settleLastPhrase(erased: false)
        let data = phrases.map {
            DicdataElement(word: $0.text, ruby: $0.reading.applyingTransform(.hiraganaToKatakana, reverse: false) ?? $0.reading, cid: 0, mid: 0, value: 0)
        }
        gate.use { converter in
            restoreLearningConfig(converter, as: .inputAndOutput)
            converter.stopComposition()
            converter.forgetMemory(KanaKanjiConverterModule.Candidate(text: "", value: 0, composingCount: .surfaceCount(0), lastMid: 0, data: data))
            restoreLearningConfig(converter)
            converter.stopComposition()
        }
    }

    /// 変換に効く設定を入れる．設定が変わるたびに呼ぶ
    public func apply(_ settings: Settings) {
        usesEmoji = settings.emojiConversion
        learningType = switch settings.effectiveLearning {
        case .enabled: .inputAndOutput
        case .readOnly: .onlyOutput
        case .disabled: .nothing
        }
        let mainBefore = zenzai
        jinenChoice = settings.jinenModel
        aiUsage = settings.aiUsage
        zenzaiEnabled = settings.zenzaiEnabled
        jinenEnabled = settings.jinenEnabled
        nihongoKitEnabled = settings.nihongoKitEnabled
        zenzaiChoice = settings.zenzaiModel
        // 使わなくなったモデルとコンテキストを解放する(使わない設定にしたときと，大きさを替えたとき)．替えた大きさは次の合議で読む
        if otherModelOrder != otherModelSlot.order { otherModelSlot.choose(otherModelOrder) }
        if zenzai != mainBefore {
            // 測った時間は前のモデルのものなので，選び直したモデルで測り直す
            zenzaiCost = nil
            scoringCallCost = nil
            scoringCallCount = 0
            lastScoringTime = nil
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

    /// ユーザー辞書の語にリンクした辞書の単語を合わせ，変わっていればエンジンに渡す．同じ読みと単語はユーザー辞書の方を使う
    private func updateUserDictionary(_ source: [UserDictionaryEntry]) {
        lastUserDictionary = source
        // かなにならない読み(「gh」)と，入れる時に中身を決める語(TextTemplate)は，文の中の語として渡さない．
        // SupplementedConverter が読み全体の一致で候補に出す
        let passes: (UserDictionaryEntry) -> Bool = { [expandsTemplates] in
            $0.isValid && $0.hasKanaReading && !(expandsTemplates && TextTemplate.containsPlaceholder($0.word))
        }
        let user = Array(source.filter(passes).prefix(DefaultSettings.maximumUserDictionaryEntries))
        let entries = LinkedDictionaryMerging.merged(user: user, linked: linkedDictionaryEntries.filter(passes))
        if entries != userDictionary {
            userDictionary = entries
            importDynamicUserDictionary()
        }
    }

    /// 取り込んだ辞書から引いた語を入れ替える．変わったら true
    fileprivate func setAuxiliaryWords(_ words: [AuxiliaryWord]) -> Bool {
        guard words != auxiliaryWords else { return false }
        auxiliaryWords = words
        importDynamicUserDictionary()
        return true
    }

    /// ユーザー辞書と取り込んだ辞書の語を，動的な辞書としてエンジンに渡す．
    /// 短縮よみの語は文の中の語にしない(SupplementedConverter が読み全体の一致で候補に出す)
    private func importDynamicUserDictionary() {
        let user = userDictionary.filter(\.wordClass.joinsSentences).map {
            DicdataElement(word: $0.word, ruby: KanaWidth.katakana(from: $0.lookupReading ?? $0.reading), cid: Self.partOfSpeechID(for: $0.wordClass),
                           mid: MIDData.一般.mid, value: DefaultSettings.userDictionaryWordCost)
        }
        let imported = auxiliaryWords.filter(\.word.wordClass.joinsSentences).map {
            DicdataElement(word: $0.word.word, ruby: KanaWidth.katakana(from: $0.word.reading), cid: Self.partOfSpeechID(for: $0.word.wordClass),
                           mid: MIDData.一般.mid, value: DefaultSettings.importedWordCost + $0.costOffset)
        }
        // 打っているあいだに語が変わるたびに呼ばれるので，変換器の順番を待たない．次の変換の前に行われる
        let words = DynamicWords(elements: user + imported)
        gate.later { $0.importDynamicUserDictionary(words.elements) }
        lightGate.later { $0.importDynamicUserDictionary(words.elements) }
    }

    /// 変換器に渡す語の並び．作ったあとは変えないので，変換用のスレッドに渡せる
    private struct DynamicWords: @unchecked Sendable {
        let elements: [DicdataElement]
    }

    /// 品詞に当たる変換エンジンの品詞の ID．名前の無い ID は本体の辞書の語の ID(サ変名詞は「勉強」，形容動詞は「綺麗」，
    /// 副詞は「迚も」，感動詞は「ああ」)に合わせた．短縮よみは文の中の語にしないので使わない
    public nonisolated static func partOfSpeechID(for wordClass: WordClass) -> Int {
        switch wordClass {
        case .noun, .abbreviation: CIDData.一般名詞.cid
        case .properNoun: CIDData.固有名詞.cid
        case .personName: CIDData.人名一般.cid
        case .surname: CIDData.人名姓.cid
        case .givenName: CIDData.人名名.cid
        case .organization: CIDData.固有名詞組織.cid
        case .place: CIDData.地名一般.cid
        case .symbol: CIDData.記号.cid
        case .suruNoun: 1283
        case .adjectivalNoun: 1287
        case .adverb: 1281
        case .interjection: 3
        }
    }

    fileprivate func withSession<Result>(_ id: KanaKanjiConverter.ConversionSessionID, _ body: (KanaKanjiConverter) -> Result) -> Result? {
        gate.use { converter in try? converter.withSession(id) { body(converter) } }
    }

    /// 裏の変換に渡す変換器の入れ物
    fileprivate nonisolated var converterGate: ConverterGate { gate }
    /// 読みのもっともらしさを求める変換器の入れ物
    fileprivate nonisolated var plausibilityGate: ConverterGate { lightGate }

    fileprivate func removeLightSession(_ id: KanaKanjiConverter.ConversionSessionID) {
        lightGate.use { $0.removeSession(id) }
    }

    fileprivate func removeSession(_ id: KanaKanjiConverter.ConversionSessionID) {
        gate.use { $0.removeSession(id) }
    }

    public var usesZenzai: Bool { zenzai != nil }

    /// 打鍵が止まったときと変換(Space)に使うモデル．速さを優先するときだけ xsmall．Zenzai を使わない設定なら nil
    var zenzai: ZenzaiModel? {
        guard aiUsage != .never, zenzaiEnabled else { return nil }
        return switch zenzaiChoice {
        case .fast: fastZenzai ?? accurateZenzai
        case .accurate, .combined: accurateZenzai ?? fastZenzai
        }
    }

    /// 仲裁役(CandidateArbiter)の規則．評価の道具が値を替えて測るときだけ書き換える(製品は既定のまま)
    public var candidateArbiter = DefaultSettings.candidateArbiter

    /// 仲裁役に使うモデル．nihongoKit を使う設定で，そのファイルがあり，変換に Zenzai を使わないときだけ．
    /// Zenzai を使うときは今までの合議のままにし，仲裁役は動かさない
    var arbiterModel: ZenzaiModel? {
        guard aiUsage != .never, nihongoKitEnabled, zenzai == nil else { return nil }
        return nihongoKit
    }

    /// 仲裁役で第 1 候補を選び直すか(打鍵が止まったときと変換(Space)．合議と同じ時機)
    public var arbitrates: Bool { arbiterModel != nil }

    /// 仲裁役で候補に足す文を nihongoKit で作る変換の設定．Zenzai の変換(Space と同じ問い)と同じ設定で，モデルと推論の回数の上限だけを替える
    fileprivate func arbiterGenerationOptions(leftContext: String?, committedText: String, learned: LearnedScores) -> ConvertRequestOptions? {
        guard let model = arbiterModel else { return nil }
        return options(leftContext: leftContext, usesZenzai: true, generator: (model, DefaultSettings.arbiterInferenceLimit), rescores: true,
                       committedText: committedText, learned: learned)
    }

    /// 仲裁役の採点の設定．検証木の採点(segmentScoring)と同じ設定で，モデルだけを nihongoKit にする．右の文脈は渡さない
    fileprivate func arbiterOptions(leftContext: String?) -> ConvertRequestOptions? {
        guard let model = arbiterModel else { return nil }
        var options = options(leftContext: leftContext, usesZenzai: false)
        options.zenzaiMode = zenzaiMode(leftContext: leftContext, rightContext: nil, model: model)
        return options
    }

    /// 打っている間の表示に別に使うモデル．Zenzai の併用のときの xsmall．nil なら打っている間も zenzai を使う
    var typingZenzai: ZenzaiModel? {
        guard aiUsage != .never, zenzaiEnabled, zenzaiChoice == .combined, accurateZenzai != nil else { return nil }
        return fastZenzai
    }

    private func zenzaiMode(leftContext: String?, rightContext: String?, model: ZenzaiModel?,
                            inferenceLimit: Int = DefaultSettings.zenzaiInferenceLimit) -> ConvertRequestOptions.ZenzaiMode {
        guard let zenzai = model else { return .off }
        return .on(
            weight: zenzai.url,
            inferenceLimit: inferenceLimit,
            personalizationMode: nil,
            versionDependentMode: .v3(.init(
                profile: zenzaiConditions.profile,
                topic: zenzaiConditions.topic,
                style: zenzaiConditions.style,
                preference: zenzaiConditions.preference,
                leftSideContext: leftContext,
                rightSideContext: rightContext,
                maxLeftSideContextLength: DefaultSettings.maximumLeftContextLength,
                maxRightSideContextLength: DefaultSettings.maximumRightContextLength
            ))
        )
    }

    /// - Parameter usesTypingModel: 打っている間の表示を求めるとき true．併用なら xsmall で求める
    /// - Parameter rightContext: 読みの後ろにある文字．検証木で文節を採点するときだけ渡す(変換には使わない)
    /// - Parameter rescores: 文全体の候補を言語モデルで並べ直すか．文を変換するときだけ true にする．
    ///   文節や語だけの変換は前後の文字が無く，もっともらしさ(plausibility)は辞書のコストの目盛りで境目を決めてあるので使わない
    /// - Parameter learned: 文全体の候補を学習した重みで選び直したときの点数を受け取る入れ物．合議で使う変換だけが渡す
    /// - Parameter generator: Zenzai の代わりに変換に使うモデルと推論の回数の上限(仲裁役の候補を nihongoKit で作るとき)．nil なら設定のモデル
    fileprivate func options(leftContext: String?, rightContext: String? = nil, usesZenzai: Bool = true, usesTypingModel: Bool = false,
                             generator: (model: ZenzaiModel, inferenceLimit: Int)? = nil,
                             candidateCount: Int = DefaultSettings.engineCandidateCount, rescores: Bool = false,
                             committedText: String = "", learned: LearnedScores? = nil) -> ConvertRequestOptions {
        var options = ConvertRequestOptions(
            N_best: candidateCount,
            requireJapanesePrediction: .disabled,
            requireEnglishPrediction: .disabled,
            keyboardLanguage: .ja_JP,
            englishCandidateInRoman2KanaInput: false,
            fullWidthRomanCandidate: false,
            halfWidthKanaCandidate: false,
            learningType: learningType,
            memoryDirectoryURL: memoryDirectory,
            sharedContainerURL: memoryDirectory,
            textReplacer: .empty,
            // 和暦と西暦の読み替え(「れいわ8ねん」→「2026年」)や数の桁区切りは azooKey が出す．
            // 「きょう」→ 日付の候補は SupplementedConverter が出す(設定の dateConversion)
            specialCandidateProviders: KanaKanjiConverter.defaultSpecialCandidateProviders,
            zenzaiMode: usesZenzai ? zenzaiMode(leftContext: leftContext, rightContext: rightContext, model: generator?.model ?? (usesTypingModel ? typingZenzai ?? zenzai : zenzai),
                                                inferenceLimit: generator?.inferenceLimit ?? DefaultSettings.zenzaiInferenceLimit) : .off,
            metadata: .init(versionString: versionString)
        )
        // 言語モデルと探索のデータと点の使い回しは，起動後に入れ替わるので，この変換のぶんを 1 度に読んで同じ組で通す
        let snapshot = models.withLock { $0 }
        guard rescores, let languageModel = snapshot.languageModel else { return options }
        // 探索の中で言語モデルの点を足す変換(試作)を使うか．Zenzai を使う変換では使わない
        let search = !usesZenzai || (generator?.model ?? (usesTypingModel ? typingZenzai ?? zenzai : zenzai)) == nil ? snapshot.searchModel : nil
        // 左の文脈は並びの履歴に使う．探索の中で点を足す変換では，同じ入力の中で先に確定した文節も，残りの読みの前の文字として扱う
        let context = (leftContext ?? "") + (search == nil ? "" : committedText)
        // 文の終わりの点は，句点などで終わる候補にだけ足す(打っている途中の文には続きがある)
        let sentenceScore: @Sendable (String) -> (score: Float, ends: Bool) = { text in
            let ends = text.last.map(DefaultSettings.languageModelSentenceEnds.contains) ?? false
            return (languageModel.logProbability(of: text, after: context, countsEnd: ends), ends)
        }
        let rescorer: @Sendable ([String]) -> [Float] = { texts in texts.map { DefaultSettings.languageModelWeight * sentenceScore($0).score } }
        // 1 番目になる候補が辞書の 1 語だけのときは，言語モデルの点を弱め，候補のすぐあとで句が終わるもっともらしさを足して選び直す
        // (1 語だけの入力．「つくる」が「作」に，「まなぶ」が「学」にならないように)
        options.singleWordRescorer = { texts in
            texts.map { text in
                let (score, ends) = sentenceScore(text)
                let weighted = DefaultSettings.singleWordLanguageModelWeight * score
                // 句点などで終わる候補には文の終わりの点を足してあるので，句の終わりは足さない
                guard !ends else { return weighted }
                return weighted + DefaultSettings.singleWordPhraseEndWeight
                    * languageModel.logProbability(ofAny: DefaultSettings.singleWordPhraseEnds, after: context + text)
            }
        }
        if let search {
            searchOptions(&options, leftContext: context, languageModel: languageModel, searchModel: search, cache: snapshot.scores, learned: learned,
                          preceding: leftContext == nil && committedText.isEmpty ? nil : context)
            // 経路の点は 1 語だけの入力を 2 語に分けることがあるので，1 語だけの入力かどうかは，経路の点を足さない並び(辞書の値 + 言語モデルの点)で決める．
            // 同じ入力の中で先に確定した文節に続く残りは，確定した文字に続く並びとして経路の点で選ぶ(1 語だけの入力として扱わない)
            if committedText.isEmpty { options.singleWordDetector = rescorer }
        } else {
            options.candidateRescoreCount = DefaultSettings.languageModelCandidateCount
            options.candidateRescorer = rescorer
        }
        return options
    }
}

extension AzooKeyConverterEngine {
    /// 1 番目がひらがなだけの 1 語のとき(「まつ」「つらい」)，同じ読みで同じ品詞の漢字の語が，実際の文で同じかそれ以上によく書かれる表記なら，
    /// それを 1 番目にする(待つ，辛い)．1 語だけの入力では前後の語で選べず，辞書の値だけではかなの語が勝ちやすいため．
    /// どちらがよく書かれるかは読みの文脈のデータで決める．データが無いとき，データがどちらかの書き方を知らないときは，
    /// 漢字とかなの書き方の方針の一覧(KanjiPreferredWords)にある漢字の語を前に出す．学習した語とユーザー辞書の語は替えない
    fileprivate func preferringKanjiWord(_ candidates: [KanaKanjiConverterModule.Candidate]) -> [KanaKanjiConverterModule.Candidate] {
        guard !usesZenzai, let first = candidates.first, first.data.count == 1, let kana = first.data.first,
              EmojiRelevance.isHiragana(first.text),
              kana.metadata.isDisjoint(with: [.isLearned, .isFromUserDictionary]) else { return candidates }
        let kanaLikelihood = searchModel?.spellingLikelihood(of: first.text, ruby: kana.ruby)
        let reading = KanaWidth.hiragana(from: kana.ruby)
        let index = candidates.firstIndex { candidate in
            guard candidate.data.count == 1, let word = candidate.data.first, word.ruby == kana.ruby, EmojiRelevance.containsKanji(candidate.text) else { return false }
            if let kanaLikelihood, let likelihood = searchModel?.spellingLikelihood(of: candidate.text, ruby: kana.ruby) {
                return word.lcid == kana.lcid && likelihood >= kanaLikelihood
            }
            return KanjiPreferredWords.contains(reading: reading, written: candidate.text)
        }
        guard let index else { return candidates }
        var result = candidates
        result.insert(result.remove(at: index), at: 0)
        return result
    }

    /// 辞書の品詞の番号のうち，助詞・助動詞・記号でない語の範囲
    private static let contentWordClasses: [ClosedRange<Int>] = [1...3, 10...146, 555...1315]

    /// 候補の語の並びの，その読みで読む割合の点(ReadingShares)．データが無ければ 0
    /// - Parameter includesStanding: 1 語で立つ体言の点も足すか．辞書の値を含む点(探索の値)に足すときは，辞書の値にもう入っているので false
    /// - Parameter preceding: 変換する読みの前の文字．空なら前に何も無いと分かっている．nil なら分からない
    fileprivate nonisolated static func readingShare(_ shares: ReadingShares?, of data: [DicdataElement], includesStanding: Bool, preceding: String?) -> Double {
        guard let shares else { return 0 }
        return shares.score(of: data.map { element in
            let chosen = !element.metadata.isDisjoint(with: [.isLearned, .isFromUserDictionary])
            let kind: ReadingShares.Word.Kind = chosen ? .other : standingClasses.contains(element.lcid) ? .standing
                : attachingClasses.contains(element.lcid) ? .attaching : stemClasses.contains(element.lcid) ? .stem : .other
            return .init(surface: element.word, ruby: element.ruby, kind: kind, holdsNext: hostClasses.contains { $0.contains(element.rcid) },
                         joinsPrevious: nounClasses.contains(element.lcid), startsWithFunctionWord: functionClasses.contains { $0.contains(element.lcid) })
        }, includesStanding: includesStanding, preceding: preceding)
    }

    /// 語をその読みで読む割合のデータがあるか
    var hasReadingShares: Bool { readingShares != nil }

    fileprivate func readingShare(of data: [DicdataElement], preceding: String?) -> Double {
        Self.readingShare(readingShares, of: data, includesStanding: true, preceding: preceding)
    }

    /// 辞書の品詞の番号: 1 語で立つ体言(副詞・サ変名詞・ナイ形容詞語幹・一般名詞・形容動詞語幹・接続詞的・代名詞・副詞可能)
    private nonisolated static let standingClasses: Set<Int> = [1281, 1282, 1283, 1284, 1285, 1287, 1296, 1306, 1307, 1314]
    /// 記号，助詞と助動詞
    private nonisolated static let functionClasses: [ClosedRange<Int>] = [4...10, 147...554]
    /// 接頭詞，固有名詞と数，接尾の名詞．種類の無い固有名詞(1288)は，辞書が漢字 1 字ずつの読みを並べた行(少 = すこ)なので入れない．非自立の名詞は，前の語に付くのがふつうで割合のデータの対象でないので入れない
    private nonisolated static let attachingClasses: Set<Int> = Set(557...560).union(1289...1295).union(1297...1305)
    /// 後ろに体言が続くときだけの活用の形(IPAdic の「体言接続特殊２」)
    private nonisolated static let stemClasses: Set<Int> = Set([565, 575, 601, 776, 777, 888, 899, 909]).union(1117...1129)
    /// 名詞
    private nonisolated static let nounClasses: ClosedRange<Int> = 1283...1314
    /// 後ろに語が付くもの: 形容詞，接頭詞と動詞，名詞
    private nonisolated static let hostClasses: [ClosedRange<Int>] = [11...146, 557...1280, 1283...1314]

    /// 探索の中で言語モデルの点を足す変換の指定を入れる(試作)
    private func searchOptions(_ options: inout ConvertRequestOptions, leftContext: String, languageModel: CharacterNGramModel,
                               searchModel: SearchLanguageModel, cache: PathScoreCache, learned: LearnedScores?, preceding: String?) {
        // 履歴は，並びのデータの次数と同梱の言語モデルの次数の長い方に合わせる(経路が持つ文字の数まで)
        let historyCount = min(ConvertRequestOptions.PathHistory.capacity - 1, max(searchModel.sequences.order, languageModel.order) - 1)
        let context = Array(leftContext.unicodeScalars.suffix(historyCount))
        // 文頭に届いた経路は，カーソルの前の文字を履歴の前に足す
        var contextHistory = ScalarHistory()
        for scalar in context { contextHistory.append(scalar) }
        let wholeHistory = contextHistory
        // 文の変換だけに効かせる(候補を 1 件だけ求める採点用の変換は，経路の数をそのままにする)
        if options.N_best > DefaultSettings.searchPathCount { options.N_best = DefaultSettings.searchPathCount }
        options.mergesSameSurfacePaths = true
        // 読みの文脈の点は，助詞・助動詞・記号でない語にだけ足す(辞書の品詞の番号: 1〜3 と 10〜146，555 から名詞の終わりまで)
        var wordScore: (@Sendable (String, [Character], Range<Int>, Int) -> Float)?
        if searchModel.readingContext != nil {
            let classes = Self.contentWordClasses
            wordScore = { (word: String, reading: [Character], range: Range<Int>, lcid: Int) -> Float in
                let isContent = classes.contains { $0.contains(lcid) }
                // 割り方のデータがあれば，助詞で始まる語(「を掴む」)の中の内容語にも点が付く
                guard isContent || searchModel.wordSplits != nil else { return 0 }
                let scores = cache.use { _, readings in
                    searchModel.wordScores(of: word, reading: reading, range: range, isContent: isContent, cache: &readings)
                }
                return Float(DefaultSettings.readingContextWeight * scores.context + DefaultSettings.readingPriorWeight * scores.prior)
            }
        }
        // 経路の終わりごとに見るので，文字(Character)に直さずに比べる
        let sentenceEnds = DefaultSettings.languageModelSentenceEnds.flatMap(\.unicodeScalars)
        // 履歴(history)のあとに語(nil なら文の終わり)を足したときの，同梱の言語モデルの点と可変長の並びのデータの点(重みを掛ける前)
        let sequenceScores: @Sendable (String?, ScalarHistory, Bool, inout SequenceScoreCache) -> (bundled: Float, table: Float) = { word, history, isWhole, terms in
            if word == nil, !searchModel.alwaysCountsEnd,
               !(history.last.map(sentenceEnds.contains) ?? false) {
                return (0, 0)
            }
            // 同梱の言語モデルは文の始まりの印を自分で補う．可変長のデータには，文の始まりかどうかを渡す
            return searchModel.sequenceScores(of: word, after: history, startsSentence: isWhole && context.isEmpty,
                                              bundled: languageModel, cache: &terms)
        }
        options.pathScorer = .init(score: { histories, word in
            // 打っている途中の文の終わりには点を足さない(句点などで終わる経路が 1 つも無いとき)
            if word == nil, !searchModel.alwaysCountsEnd,
               histories.allSatisfy({ $0.scalar(fromEnd: 0).map { !sentenceEnds.contains($0) } ?? false }) {
                return Array(repeating: 0, count: histories.count)
            }
            return cache.use { terms, _ in
                // 同じ位置の経路は，直前の数文字が同じものが多い．同じものは 1 回だけ計算する
                var known: [(history: ScalarHistory, isWhole: Bool, score: Float)] = []
                known.reserveCapacity(histories.count)
                return histories.map { history in
                    // 履歴に入りきっている経路(文頭からの全部が入っている)か．入りきっていなければ，いちばん古い 1 字は使わない
                    let isWhole = history.scalar(fromEnd: historyCount) == nil
                    var recent = isWhole ? wholeHistory : ScalarHistory()
                    for index in stride(from: historyCount - 1, through: 0, by: -1) {
                        if let scalar = history.scalar(fromEnd: index) { recent.append(scalar) }
                    }
                    recent.keep(last: historyCount)
                    if let same = known.first(where: { $0.history == recent && $0.isWhole == isWhole }) { return same.score }
                    let scores = sequenceScores(word, recent, isWhole, &terms)
                    let score = DefaultSettings.searchBundledWeight * scores.bundled + DefaultSettings.searchTableWeight * scores.table
                    known.append((recent, isWhole, score))
                    return score
                }
            }
        }, wordScore: wordScore)
        if searchModel.pairs != nil {
            options.candidateRescoreCount = DefaultSettings.pairCandidateCount
            options.candidateRescorer = { texts in texts.map { DefaultSettings.pairWeight * searchModel.pairScore(of: $0) } }
        }
        // 学習した重みがあれば，共起の点の代わりに，語の並びから作った特徴で選び直す
        guard searchModel.ranking != nil else { return }
        let classes = Self.contentWordClasses
        // AI を使うときは，合議とその前の選び直しで混ぜるので，ここでは混ぜない(終わりの点を 2 回数えない)
        let endProbability = usesZenzai || !mixesSentenceEndWithoutModels ? 0 : sentenceEndProbability
        let endConnections = sentenceEndConnections
        let shares = readingShares
        options.candidateDetailRescorer = { candidates, reading in
            let read = candidates.map { Self.readingShare(shares, of: $0.data, includesStanding: false, preceding: preceding) }
            let characters = Array(reading)
            var described = cache.use { terms, readings in
                zip(candidates, read).map { candidate, share -> SentenceRankingCandidate in
                    var words: [SentenceRankingCandidate.Word] = []
                    var written: [Unicode.Scalar] = []
                    var position = 0
                    var bundled: Float = 0, table: Float = 0
                    var contextScore = 0.0, prior = 0.0
                    // 探索の中で足した点と同じ計算を，候補の語の並びでやり直して内訳を出す
                    func add(_ word: String?) {
                        let isWhole = written.count <= historyCount
                        var recent = isWhole ? wholeHistory : ScalarHistory()
                        for scalar in written.suffix(historyCount) { recent.append(scalar) }
                        recent.keep(last: historyCount)
                        let scores = sequenceScores(word, recent, isWhole, &terms)
                        bundled += scores.bundled
                        table += scores.table
                    }
                    for element in candidate.data {
                        let range = position..<(position + element.ruby.count)
                        position = range.upperBound
                        add(element.word)
                        written.append(contentsOf: element.word.unicodeScalars)
                        let scores = searchModel.wordScores(of: element.word, reading: characters, range: range,
                                                            isContent: classes.contains { $0.contains(element.lcid) }, cache: &readings)
                        contextScore += scores.context
                        prior += scores.prior
                        words.append(.init(surface: element.word, range: range, leftClass: element.lcid, rightClass: element.rcid,
                                           value: Float(element.value())))
                    }
                    add(nil)
                    return SentenceRankingCandidate(text: candidate.text, words: words, total: Float(candidate.value) + Float(share), bundled: bundled, table: table,
                                                    context: Float(contextScore), prior: Float(prior), connection: Float(candidate.clauseConnectionValue))
                }
            }
            guard var ranked = searchModel.ranked(described, reading: reading) else {
                return zip(candidates, read).map { DefaultSettings.pairWeight * searchModel.pairScore(of: $0.text) + Float($1) }
            }
            // 1 番目の終わりが，文を終われない形のときだけ，文末とのつながりの点(辞書の値と，句点が続く点)を混ぜて選び直す(SentenceEndMixture)
            if endProbability > 0, let first = ranked.values.indices.max(by: { ranked.values[$0] < ranked.values[$1] }),
               AzooKeyConverterSession.cannotEndSentence(candidates[first], reading: reading) {
                cache.use { terms, _ in
                    for (index, candidate) in candidates.enumerated() {
                        guard let last = candidate.data.last, let connection = endConnections?.value(after: last.rcid, end: CIDData.EOS.cid) else { continue }
                        let written = Array(candidate.data.map(\.word).joined().unicodeScalars)
                        let isWhole = written.count <= historyCount
                        var recent = isWhole ? wholeHistory : ScalarHistory()
                        for scalar in written.suffix(historyCount) { recent.append(scalar) }
                        recent.keep(last: historyCount)
                        let scores = sequenceScores(SentenceEndMixture.mark, recent, isWhole, &terms)
                        let ending = connection + DefaultSettings.searchBundledWeight * scores.bundled + DefaultSettings.searchTableWeight * scores.table
                        described[index].endAdjustment = SentenceEndMixture.adjustment(ending: Double(ending), probability: endProbability)
                    }
                }
                ranked = searchModel.ranked(described, reading: reading) ?? ranked
            }
            learned?.set(zip(candidates, ranked.learned).map { ($0.text, $1) })
            if ZenzaiTrace.isEnabled {
                let parts = candidates.indices.map { "\(candidates[$0].text):\(ranked.learned[$0]):\(ranked.values[$0]):\(candidates[$0].value)" }
                ZenzaiTrace.note("ranked \(reading.count) " + parts.joined(separator: " | "))
            }
            return zip(ranked.values, candidates).map { $0 - Float($1.value) }
        }
    }
}

/// 変換に使う言語モデルと探索のデータの組．入れ替えるときは組ごと替える(古いデータの点と新しいデータの点を混ぜない)
private struct ConversionModels: Sendable {
    var languageModel: CharacterNGramModel?
    var searchModel: SearchLanguageModel?
    var readingShares: ReadingShares?
    var scores = PathScoreCache()
    /// 入れ替えるたびに増える通し番号
    var revision: Int

    init(languageModel: CharacterNGramModel?, searchModel: SearchLanguageModel?, readingShares: ReadingShares?, revision: Int = 0) {
        self.languageModel = languageModel
        self.searchModel = searchModel
        self.readingShares = readingShares
        self.revision = revision
    }
}

/// 絵文字の辞書．読み込みが重い(約 30 ms)ので，初めて引くときか preload のときまで読まず，読んだら使い回す．エンジンごとに 1 つ持つ．
/// 変換ライブラリの変換には渡さない(渡した辞書を引くのは確定後の予測だけで，ここでは呼ばない)ので，最初の変換は読み込みを待たない
private final class EmojiDictionaryHolder: @unchecked Sendable {
    private let lock = NSLock()
    private var loaded: TextReplacer?

    /// 読み込み中に引かれたら，読み終わるまで待つ(二重に読まない)
    var replacer: TextReplacer {
        lock.lock()
        defer { lock.unlock() }
        if let loaded { return loaded }
        let made = TextReplacer.withDefaultEmojiDictionary()
        loaded = made
        return made
    }

    func preload() {
        DispatchQueue.global(qos: .utility).async { [self] in _ = replacer }
    }
}

private final class ConversionModelsBox: @unchecked Sendable {
    private let lock = NSLock()
    private var value: ConversionModels

    init(_ value: ConversionModels) { self.value = value }

    func withLock<T>(_ body: (inout ConversionModels) -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body(&value)
    }
}

/// 探索の中の点の計算で使い回すもの(文字ごとの点，読みの範囲ごとの特徴)を持つ．エンジンごとに 1 つ持つ．
/// 点を求めるクロージャは Sendable でなければならず，中身を書き換えるので，鍵で守って @unchecked Sendable にしている
private final class PathScoreCache: @unchecked Sendable {
    private let lock = NSLock()
    private var terms = SequenceScoreCache(count: DefaultSettings.searchScoreCacheCount)
    private var readings = ReadingContextCache()

    func use<T>(_ body: (inout SequenceScoreCache, inout ReadingContextCache) -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body(&terms, &readings)
    }
}

/// 文全体の候補を学習した重みで選び直したときの，表記ごとの点数．変換 1 回ごとに 1 つ作る．
/// 点数は変換器に渡したクロージャが書き，変換が終わったあとに合議が読む．書くスレッドと読むスレッドが違うので，鍵で守る
final class LearnedScores: @unchecked Sendable {
    private let lock = NSLock()
    private var scores: [String: Double] = [:]

    /// 覚える点数を入れ替える．変換を途中でやめて求め直したときに，前の点数を残さない
    func set(_ scores: [(text: String, score: Double)]) {
        lock.withLock { self.scores = Dictionary(scores.map { ($0.text, $0.score) }, uniquingKeysWith: { first, _ in first }) }
    }

    subscript(text: String) -> Double? { lock.withLock { scores[text] } }
}

extension AzooKeyConverterEngine: EmojiLooking {}

/// 入力欄ひとつぶんの変換の状態．
@MainActor
final class AzooKeyConverterSession: KanaKanjiConverting, CandidateScoring, CandidateFusing, PredictionTracing {
    private struct Result {
        var all: [HajimeDomain.Candidate]
        var clauses: [HajimeDomain.Candidate]
        /// 変換器が返した文全体の候補の上位(書き換える前のもの)．合議で，もう求めた変換を使い回すのに使う(searchSentences)
        var leading: [KanaKanjiConverterModule.Candidate]
        /// leading の候補を学習した重みで選び直したときの点数．使い回しても，求め直したときと同じ答えになるように一緒に持つ
        var learned: LearnedScores
        /// 前の部分をそろえる(ShownContinuity)前の，文全体の第 1 候補の字
        var typed: String?
        /// AI を使わない変換の点差が開いていて，AI に尋ねずに決めたか
        var isSettled = false
        /// AI を使わない変換の，1 番目と 2 番目の点差．確かめていないか，分からなければ nil
        var gap: Double?
    }

    /// 候補の語の書き直しの結果の覚え．語・読み・品詞が同じなら結果は同じなので，候補ごとに求め直さない(変換の結果の後処理を速くする)
    private let rewriteMemo = RewriteMemo()
    private let engine: AzooKeyConverterEngine
    private let sessionID: KanaKanjiConverter.ConversionSessionID
    private let scoringSessionID: KanaKanjiConverter.ConversionSessionID
    /// 読みのもっともらしさを求める変換器(AzooKeyConverterEngine.plausibilityGate)のセッション
    private let lightSessionID: KanaKanjiConverter.ConversionSessionID
    /// Zenzai が遅い環境で，打鍵が止まる前の表示を Zenzai なしで求めるセッション．azooKey は前の読みからの差分で変換するので，
    /// Zenzai を使う変換(止まったとき・Space)と同じセッションで交互に求めると，差分が使えず毎回一から変換して遅くなる
    private let typingSessionID: KanaKanjiConverter.ConversionSessionID
    /// 打っている文の続きでない読み(分岐図の文節より後ろの残りの読み・Backspace で戻った読み)を Zenzai で求めるセッション．
    /// 同じセッションで求めると，打っている文の差分の変換の状態が捨てられ，次の打鍵で文を一から変換し直して遅くなる
    private let restSessionID: KanaKanjiConverter.ConversionSessionID
    private var plausibilityCache: [String: Double] = [:]
    private var predictionCache: [String: [HajimeDomain.Candidate]] = [:]
    private var dictionaryCache: [String: [HajimeDomain.Candidate]] = [:]
    private var segmentCandidateCache: [String: [HajimeDomain.Candidate]] = [:]
    private var segmentationCache: [String: [HajimeDomain.Candidate.Word]] = [:]
    /// 検証木の点数(scores)．読み・前後の文字・表記をつないだものがキー．左の文脈が変わったときと入力を終えたときに捨てる
    private var scoreCache: [String: [Double?]] = [:]
    /// 合議の結果(prepareFusion)．読みがキー．重ねる候補と，それを第 1 候補にするか．左の文脈が変わったときと入力を終えたときに捨てる
    private var fusionCache: [String: Fusion] = [:]
    /// 第 1 候補を早く決めた読みの，そこまでの点で並べた結果．第 1 候補は替えず，別のモデルの文は，打鍵の合間に求めて 2 番目から後ろに足す(fusionCache)
    private var earlyFusions: [String: Fusion] = [:]
    /// 仲裁役で比べた候補と点数(engine.recordsArbiterReports のときだけ残す)．読みがキー
    private var arbiterReports: [String: ArbiterReport] = [:]
    /// 並びを求め終える前に決まった第 1 候補(CombinedSelectionJob.decidedFirst)．読みがキー
    private var decidedFirsts: [String: HajimeDomain.Candidate] = [:]
    /// 合議の前に，文がここで終わる見込みを混ぜて決めた第 1 候補(mixingSentenceEnd)．読みがキー
    private var mixedFirsts: [String: HajimeDomain.Candidate] = [:]
    /// 終わりをかなに替える案(SentenceEnding)と，替えた文の候補．替えないと決めたとき(二度寝)は candidate が nil．読みがキー
    private var sentenceEndings: [String: (proposal: SentenceEnding.Proposal, candidate: HajimeDomain.Candidate?)] = [:]
    /// 返した候補をエンジンの候補に戻すための対応づけ．Candidate の id はこの対応づけのキーで，入力を確定するまで使い回さない
    private var engineCandidates: [Int: KanaKanjiConverterModule.Candidate] = [:]
    private var nextID = 0
    private var cache: [String: Result] = [:]
    /// 前に変換を求めたときのデータの組(AzooKeyConverterEngine.modelsRevision)．起動のあとでデータが切り替わったら，前のデータで求めた結果を捨てる
    private var seenModels: Int?
    /// 打っている読みについて，最後に見せた Zenzai の変換の文．Zenzai が遅い環境で先に見せる変換の，読みの変わっていない前の部分をこれにそろえる
    private var refined: ShownContinuity?
    /// 打っている読みについて，最後に求めた Zenzai の変換の文(見せるときに前の書き方を残したものは，残す前の文)
    private var latestRefined: ShownContinuity?
    /// 打鍵が止まる前の表示だけに使う，前の書き方を残した Zenzai の変換の文と，その読み
    private var steadied: (reading: String, candidate: HajimeDomain.Candidate)?
    /// 打鍵が止まる前の表示を求めているか(setTyping)．Zenzai が遅い環境では，そのあいだ Zenzai を使わない
    private var typing = false
    /// セッションの流れごとに，前に変換を求めた読み．メインスレッドと裏の変換の両方が，変換器を使う順に書き換える
    private let streams = ConversionStreams()
    /// 裏の変換の結果を受け取る入れ物
    private let mailbox = ConversionMailbox()
    /// 裏で求めたい最新の読み(裏の変換が古い読みを求めているあいだに打ち進めたら，途中の読みは飛ばす)
    private let wanted = WantedReading()
    /// 打鍵の経路で，手元に無い変換を待たずに裏で求めるか(setDeferring)
    private var deferring = false
    /// 待たずに裏へ回した変換があったか(consumeDeferredMiss)
    private var deferredMiss = false
    /// 裏の変換が動いているか
    private var backgroundBusy = false
    /// 動いている裏の変換をやめさせる印
    private var backgroundCancellation: ConversionCancellation?
    /// 裏で次に求める読み．動いている変換が終わったら求める．settledOnly は prefetchCandidates で頼まれたもの
    private var backgroundPending: (reading: String, settledOnly: Bool)?
    /// 打鍵が止まったあとの変換(prefetchCandidates)を裏で求めようとして，求められなかった読み．求め直し続けないために覚える．
    /// 求めた変換を捨てるときと入力を終えたときに空にする
    private var failedPrefetches: Set<String> = []
    /// 入力の区切り．入力を終えたあとに届いた前の入力の結果を捨てる
    private var generation = 0
    /// 裏の変換の結果が届いたときに呼ぶ(setArrivalObserver)
    private var arrivalObserver: (@MainActor () -> Void)?
    /// 入力中の表示を Zenzai なしで求めた最後の読み．打鍵の合間に Zenzai で求めておく(performDeferredConversion)
    private var deferredReading: String?
    /// 入力位置の前にある文字列(左の文脈)．Zenzai が変換の手がかりに使う
    private var leftContext: String?
    /// 学習を使わずに変換しているか(suspendLearningUntilEnd)．入力を終えると戻す
    private var learningSuspended = false
    /// 今の入力で確定して学んだ候補．入力を終えたら lastCommitted に移す
    private var committedInComposition: [KanaKanjiConverterModule.Candidate] = []
    /// 最後に終えた入力で確定して学んだ候補(最後の学習を取り消すときに使う)
    private var lastCommitted: [KanaKanjiConverterModule.Candidate] = []
    /// 今の入力で確定を伝えられたか(学ばなかったときも)．入力を終えたら，この入力を最後の確定にする
    private var committedAnyInComposition = false
    /// 今の入力の中で確定した文節の表記(確定した順)．探索の中で言語モデルの点を足す変換が，残りの読みの前の文字として使う
    private var committedText = ""
    /// 最後に終えた入力で返した候補(engineCandidates)．確定を取り消したときに戻し，同じ候補のまま確定し直せるようにする
    private var lastEngineCandidates: [Int: KanaKanjiConverterModule.Candidate] = [:]

    init(engine: AzooKeyConverterEngine, sessionID: KanaKanjiConverter.ConversionSessionID, scoringSessionID: KanaKanjiConverter.ConversionSessionID,
         typingSessionID: KanaKanjiConverter.ConversionSessionID, restSessionID: KanaKanjiConverter.ConversionSessionID,
         lightSessionID: KanaKanjiConverter.ConversionSessionID) {
        self.lightSessionID = lightSessionID
        self.engine = engine
        self.sessionID = sessionID
        self.scoringSessionID = scoringSessionID
        self.typingSessionID = typingSessionID
        self.restSessionID = restSessionID
    }

    deinit {
        // deinit はどのスレッドで動くか決まっていないので，エンジンへの操作はメインアクターに頼む．
        // isolated deinit は Swift 6.2 からで，CI の Swift 6.1 では使えない
        let engine = engine
        let sessionIDs = [sessionID, scoringSessionID, typingSessionID, restSessionID]
        let lightSessionID = lightSessionID
        Task { @MainActor in
            sessionIDs.forEach(engine.removeSession)
            engine.removeLightSession(lightSessionID)
        }
    }

    func candidates(for reading: String) -> [HajimeDomain.Candidate] {
        let candidates = keepingLearnedFirst(mixingSentenceEnd(convertedCandidates(for: reading), reading: reading), reading: reading)
        // 打鍵が止まって見せた，合議で選んだ文も，続けて打ったときに書き戻さない
        if !typing, fusionCache[reading] != nil || decidedFirsts[reading] != nil, wanted.isLatest(reading),
           let first = candidates.first(where: { $0.readingCount == reading.count }).flatMap(engineCandidate) {
            refined = ShownContinuity(reading: reading, candidate: first)
        }
        return candidates
    }

    /// 合議がまだのとき(打ってすぐの Enter と Space，止まってすぐの表示)に，文がここで終わる見込みを混ぜて第 1 候補を決め直す(SentenceEndMixture)．
    /// 点数はメインのモデル 1 つと言語モデルで付ける．推論を増やすのは，言語モデルで見て，文末がほかの候補に有利にはたらくときだけ
    private func mixingSentenceEnd(_ candidates: [HajimeDomain.Candidate], reading: String) -> [HajimeDomain.Candidate] {
        let probability = engine.sentenceEndProbability
        guard probability > 0 || engine.hasReadingShares, engine.usesZenzai, !typing, !deferring, !isPreparing, fusionCache[reading] == nil, decidedFirsts[reading] == nil,
              let table = engine.combinedSelectionTable, reading.last.map(SentenceEndMixture.canEnd) == true else { return candidates }
        if mixedFirsts[reading] == nil {
            // 文末の点を使うのは，1 番目の終わりが，文を終われない形のときだけ(すぐに寝)．名詞(あの世)も言い切りも終助詞も文を終われるので，
            // 終われる形どうしの順は変えない(「。」を付けた点は 1 字の名詞より終助詞を好み，あの世 が あのよ になる)
            let current = candidates.first
            let ending = probability > 0 ? current.flatMap { candidateEndingAsSentence($0, among: candidates, reading: reading) } : nil
            // 1 番目に，その読みでは 1 語で立たない漢字(氷の上: ひょうのうえ)があるときも，文末の点を使わずに決め直す
            guard let current, ending != nil || readingShare(of: current, reading: reading) < 0 else {
                mixedFirsts[reading] = candidates.first
                return candidates
            }
            // Zenzai の候補には，1 番目のほかは読みのままの候補しか無いことがある(早く寝 と はやくね だけで，早くね が無い)．合議と同じく，Zenzai を使わない変換の候補も比べる
            var compared: [HajimeDomain.Candidate] = []
            for source in [candidates, segmentCandidates(for: reading)] {
                for candidate in source.lazy.filter({ $0.readingCount == reading.count }).prefix(engine.combinedSelectionSearchCount)
                where !compared.contains(where: { $0.text == candidate.text }) { compared.append(candidate) }
            }
            // どちらの候補にも，終わりだけを終助詞のかなにした文が無いことがある
            if let ending, !compared.contains(where: { $0.text == ending.text }) { compared.append(ending) }
            mixedFirsts[reading] = firstMixingSentenceEnd(compared, reading: reading, table: table, probability: ending == nil ? 0 : probability) ?? compared.first
        }
        guard let first = mixedFirsts[reading], first.text != candidates.first?.text else { return candidates }
        return [first] + candidates.filter { $0.text != first.text }
    }

    /// 合議の前に第 1 候補を決め直すときの，候補ごとの加点．重みをかけずに足す(合議の CombinedSelection.Entry の加点と同じ)．推論をしない点だけを入れる
    private func selectionBonus(of candidate: HajimeDomain.Candidate, reading: String) -> Double {
        (preferenceProvider?(candidate, reading) ?? 0) + readingShare(of: candidate, reading: reading)
    }

    /// 候補の語をその読みで読む割合の点(ReadingShares)．アプリが前の文字を教えず，この入力で確定した文字も無ければ，前は分からない(nil)
    private func readingShare(of candidate: HajimeDomain.Candidate, reading: String) -> Double {
        let preceding = leftContext == nil && committedText.isEmpty ? nil : (leftContext ?? "") + committedText
        guard let data = engineCandidate(of: candidate)?.data else { return 0 }
        let share = engine.readingShare(of: data, preceding: preceding)
        guard share < 0 else { return 0 }
        // 同じ文でも，切り方(少し|ね と 少|しね)で点が変わる．変換が返した同じ文の切り方があれば，いちばん高い点を使う
        let others = (cache[reading]?.all ?? []).lazy.filter { $0.text == candidate.text && $0.readingCount == candidate.readingCount }
        return others.compactMap { [self] in engineCandidate(of: $0)?.data }.map { [engine] in engine.readingShare(of: $0, preceding: preceding) }.reduce(share, max)
    }

    private static func milliseconds(_ duration: Duration) -> Int {
        Int(duration / .milliseconds(1))
    }

    private func firstMixingSentenceEnd(_ compared: [HajimeDomain.Candidate], reading: String, table: CharacterNGramModel, probability: Double) -> HajimeDomain.Candidate? {
        guard compared.count > 1 else { return nil }
        let texts = compared.map(\.text), endedTexts = texts.map { $0 + SentenceEndMixture.mark }
        let context = (leftContext ?? "") + committedText
        let open = texts.map { Double(table.logProbability(of: $0, after: context, countsEnd: false)) }
        let ended = endedTexts.map { Double(table.logProbability(of: $0, after: context, countsEnd: true)) }
        // 言語モデルで見た文末の付きやすさか，加点が，第 1 候補より良い候補だけを比べる
        let bonuses = compared.map { selectionBonus(of: $0, reading: reading) }
        let favored = compared.indices.dropFirst().filter { (probability > 0 && ended[$0] - open[$0] > ended[0] - open[0]) || bonuses[$0] > bonuses[0] }
        // 推論を増やしすぎないよう，言語モデルと加点で見てよいものだけを採点する
        let tableScores = compared.indices.map { SentenceEndMixture.mixed(open[$0], ended: ended[$0], probability: probability) + bonuses[$0] }
        let rivals = favored.sorted { tableScores[$0] > tableScores[$1] }.prefix(engine.combinedSelectionSearchCount)
        guard !rivals.isEmpty else { return nil }
        let indices = [0] + rivals
        let weights = DefaultSettings.singleModelSelectionWeights
        let started = ContinuousClock.now
        let openScores = scores(of: indices.map { texts[$0] }, reading: reading, before: committedText, after: "")
        guard probability > 0 else {
            // 文がここで終わる見込みを使わないときは，加点が第 1 候補より大きい候補だけを，足した点で比べる
            let totals = CombinedSelection.totals(zip(indices, openScores).map { .init(models: [$1], table: open[$0], search: nil, preference: bonuses[$0]) }, weights: weights)
            guard let current = totals[0] else { return nil }
            let better = totals.indices.dropFirst().filter { (totals[$0] ?? -.infinity) > current }
            return better.max { (totals[$0] ?? 0) < (totals[$1] ?? 0) }.map { compared[indices[$0]] }
        }
        let endedScores = scores(of: indices.map { endedTexts[$0] }, reading: reading + SentenceEndMixture.mark, before: committedText, after: "")
        if ZenzaiTrace.isEnabled { ZenzaiTrace.note("sentence-end \(reading.count) candidates=\(indices.count) ms=\(Self.milliseconds(ContinuousClock.now - started))") }
        func totals(_ models: [Double?], _ tables: [Double]) -> [Double?] {
            CombinedSelection.totals(zip(indices, models).map { .init(models: [$1], table: tables[$0], search: nil, preference: bonuses[$0]) }, weights: weights)
        }
        let openTotals = totals(openScores, open)
        // 文末の点はモデルの点だけにする．言語モデルの文末の点も足すと，漢字がかなになる行が出た(大体ね → だいたいね．2026-12-22 の開発用の文)
        let endedTotals = totals(endedScores, open)
        if ZenzaiTrace.isEnabled {
            ZenzaiTrace.note("sentence-end-scores \(reading)\t" + indices.indices.map { 
                [openTotals[$0], endedTotals[$0], openScores[$0], endedScores[$0], open[indices[$0]], ended[indices[$0]]].reduce(texts[indices[$0]]) { $0 + "\u{1}\($1 ?? .nan)" }
            }.joined(separator: "\t"))
        }
        let order = SentenceEndMixture.reordered(Array(indices.indices), totals: openTotals, ended: endedTotals, bonuses: indices.map { bonuses[$0] }, probability: probability)
        return order.first.map { compared[indices[$0]] }
    }

    /// 第 1 候補の終わりの漢字を，終助詞のかなにした文の候補(SentenceEnding)．品詞で見て，終助詞として読めなければ nil．
    /// 比べる候補に足すだけで，1 番目にするかは点で決める．ユーザー辞書の語で終わるときは，利用者が入れた語なので作らない
    private func candidateEndingAsSentence(_ first: HajimeDomain.Candidate, among candidates: [HajimeDomain.Candidate], reading: String) -> HajimeDomain.Candidate? {
        guard let proposal = SentenceEnding.proposal(for: first, reading: reading),
              engineCandidate(of: first)?.data.last?.metadata.contains(.isFromUserDictionary) != true else { return nil }
        if let cached = sentenceEndings[reading], cached.proposal == proposal { return cached.candidate }
        let found = sentenceEnding(proposal, for: first, among: candidates, reading: reading)
        sentenceEndings[reading] = (proposal, found)
        return found
    }

    /// 終わりをかなに替えた文の候補．打っているあいだにも通るので，Zenzai の推論を待たない軽い変換器でそろえる．
    /// 語の並びが終助詞で終わる候補だけをエンジンの候補として使い(確定したときに学ぶ)，無ければ終わりだけを替えた候補を作る
    private func sentenceEnding(_ proposal: SentenceEnding.Proposal, for first: HajimeDomain.Candidate, among candidates: [HajimeDomain.Candidate],
                                reading: String) -> HajimeDomain.Candidate? {
        if let head = proposal.uncheckedHead,
           !SentenceEnding.acceptsHead(alignedWords(of: head.text, reading: String(reading.prefix(head.readingCount))) ?? []) { return nil }
        let listed = candidates.first { $0.text == proposal.text && $0.readingCount == reading.count }
        if let listed, listed.words.last?.endsWithSentenceFinalParticle == true { return listed }
        let aligned = lightlyAligned(proposal.text, reading: reading).map { register($0, readingLength: reading.count) }
        if let aligned, aligned.text == proposal.text, aligned.words.last?.endsWithSentenceFinalParticle == true { return aligned }
        return SentenceEnding.replacing(first, with: proposal)
    }

    /// 入力の全体を 1 つの語句として確定したことがあり，第 1 候補の語はどれも確定したことが無いとき，その語句を第 1 候補にする．
    /// Zenzai は学習した語への加点が小さく，選び直しても次の変換で元の語に戻る．Zenzai の結果を待たない場面では学習した語句が先に出るので，
    /// PC の速さや起動してからの時間で順が変わっていた．
    /// 入力位置の前に文字があるときは，文脈で選べるので Zenzai に任せる．両方を確定したことがあるときも，どちらかを決めつけない
    private func keepingLearnedFirst(_ candidates: [HajimeDomain.Candidate], reading: String) -> [HajimeDomain.Candidate] {
        guard !learningSuspended, (leftContext ?? "").isEmpty, committedText.isEmpty, reading.count >= DefaultSettings.minimumKeptLearnedReadingLength,
              let first = candidates.first, let data = engineCandidate(of: first)?.data, !data.isEmpty,
              data.allSatisfy({ $0.metadata.isDisjoint(with: [.isLearned, .isFromUserDictionary]) }),
              let index = candidates.firstIndex(where: { candidate in
                  guard candidate.readingCount == reading.count, let data = engineCandidate(of: candidate)?.data else { return false }
                  return data.count == 1 && data[0].metadata.contains(.isLearned)
              }) else { return candidates }
        var result = candidates
        result.insert(result.remove(at: index), at: 0)
        return result
    }

    private func engineCandidate(of candidate: HajimeDomain.Candidate) -> KanaKanjiConverterModule.Candidate? {
        if case .engine(let id) = candidate.origin { engineCandidates[id] } else { nil }
    }

    private func convertedCandidates(for reading: String) -> [HajimeDomain.Candidate] {
        let all = request(reading)?.all ?? []
        // 合議の結果は，打鍵が止まったあとの変換(Space など)にだけ重ねる
        guard !typing else {
            // 打つ前に求め終えていた読み(「はn」で止まって求めた「はん」)は，届いたときには通していないので，ここで通す
            if let refined, refined.reading.count < reading.count, reading.hasPrefix(refined.reading), cache[reading] != nil {
                receiveRefined(keepingLearnedFirst(all, reading: reading), reading: reading)
            }
            guard let steadied, steadied.reading == reading, cache[reading] != nil else { return all }
            return [steadied.candidate] + all.filter { $0.text != steadied.candidate.text }
        }
        guard let fusion = fusionCache[reading] ?? earlyFusions[reading] else {
            guard let first = decidedFirsts[reading] else { return all }
            return [first] + all.filter { $0.text != first.text }
        }
        if !fusion.ranking.isEmpty {
            // 点数を足して並べた候補を，その順で先頭に置く
            let ranked = Set(fusion.ranking.map(\.text))
            return fusion.ranking + all.filter { !ranked.contains($0.text) }
        }
        guard let candidate = fusion.candidate else { return all }
        var result = all.filter { $0.text != candidate.text }
        result.insert(candidate, at: fusion.first ? 0 : min(1, result.count))
        return result
    }

    func setUrgent(_ urgent: Bool) {
        if urgent { cancelWarmUp() }
        engine.converterGate.setUrgent(urgent)
    }

    func setTyping(_ typing: Bool) {
        self.typing = typing
    }

    func setDeferring(_ deferring: Bool) {
        self.deferring = deferring
    }

    func consumeDeferredMiss() -> Bool {
        defer { deferredMiss = false }
        return deferredMiss
    }

    func setArrivalObserver(_ observer: (@MainActor () -> Void)?) {
        arrivalObserver = observer
    }

    /// 打鍵が止まったあとの処理が使う変換(打鍵が止まったときと同じ問い)を，待たずに裏で求めておく．
    /// 手元にあるか，求められなかった読みなら true(待っても届かないので，呼ぶ側は今までどおり待って求める)．
    /// 変換器に頼む変換とその順は，待って求めるとき(request)と同じにする: 動いている裏の変換は終わらせ，順番を待っていた変換は
    /// やめて(settleBackground と同じ)，そのあとにこの読みを求める．違うのは，求めるのがメインスレッドでなく変換用のスレッドであることだけ
    func prefetchCandidates(for reading: String) -> Bool {
        guard !reading.isEmpty, cache[reading] == nil, !failedPrefetches.contains(reading) else { return true }
        requestInBackground(reading, settledOnly: true)
        return false
    }

    /// body の中で要る変換が，すべて手元にあるか．無いものは裏で求め始めて false を返すので，少し待って呼び直す．
    /// true になってから同じ手順を行えば，変換を待たずに済む(メインスレッドを変換で塞がず，次のキーを待たせない)．
    /// 無い変換は空として body を続けるので，body は結果を捨ててよいもの(状態を変えないもの)だけにする
    func prepares(_ body: () -> Void) -> Bool {
        isPreparing = true
        missedLookup = false
        body()
        isPreparing = false
        return !missedLookup
    }

    /// 下調べ(prepares)の中で，手元に無かった変換を裏に頼む．1 つずつ求め，求め終えたものから手元に置く
    private func requestLookup(_ kind: BackgroundLookup.Kind, _ reading: String) {
        missedLookup = true
        let key = BackgroundLookup.Key(kind: kind, reading: reading)
        guard !lookups.contains(key) else { return }
        lookups.append(key)
        startLookup()
    }

    private func startLookup() {
        guard !lookupBusy, let key = lookups.first else { return }
        lookupBusy = true
        let job = BackgroundLookup(key: key, options: lookupOptions(key.kind), session: scoringSessionID, generation: generation, gate: engine.converterGate)
        engine.conversionQueue.async { [weak self] in
            let found = LookupResult(job.run())
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.lookupFinished(job, found) }
            }
        }
    }

    private func lookupFinished(_ job: BackgroundLookup, _ found: LookupResult) {
        lookupBusy = false
        lookups.removeAll { $0 == job.key }
        // 入力を終えたり語が替わったりしたあとに届いた結果は使わない
        if job.generation == generation { keep(found.data, kind: job.key.kind, reading: job.key.reading) }
        startLookup()
    }

    /// 求めた変換を手元に置く．待って求めたときも，裏で求めたときも，同じ形にする
    private func keep(_ found: BackgroundLookup.Found, kind: BackgroundLookup.Kind, reading: String) {
        switch kind {
        case .segment where segmentCandidateCache[reading] == nil: segmentCandidateCache[reading] = candidates(from: found.candidates, reading: reading)
        case .dictionary where dictionaryCache[reading] == nil: dictionaryCache[reading] = candidates(from: found.candidates, reading: reading)
        case .words where segmentationCache[reading] == nil: segmentationCache[reading] = Self.words(of: found.words)
        case .segment, .dictionary, .words: break
        }
    }

    private func candidates(from found: [KanaKanjiConverterModule.Candidate], reading: String) -> [HajimeDomain.Candidate] {
        var seen = Set<String>()
        return Self.addingReadingNotation(memo: rewriteMemo, to: Self.fittingReading(found)).filter { seen.insert($0.text).inserted }
            .map { register($0, readingLength: reading.count) }
    }

    /// 文節の候補・辞書の候補・語の区切りを求める変換の指定．文脈が無いので Zenzai は使わない
    private func lookupOptions(_ kind: BackgroundLookup.Kind) -> ConvertRequestOptions {
        switch kind {
        case .segment:
            var options = engine.options(leftContext: nil, usesZenzai: false)
            options.typoCorrectionMode = .disabled
            if learningSuspended { options.learningType = .nothing }
            return options
        case .dictionary:
            var options = engine.options(leftContext: nil, usesZenzai: false, candidateCount: DefaultSettings.headWordAlternativeCount * 2)
            options.typoCorrectionMode = .disabled
            options.learningType = .nothing
            return options
        case .words:
            return segmentationOptions
        }
    }

    /// 待って求める(手元にあるものは，呼ぶ側が先に返す)
    private func lookUp(_ kind: BackgroundLookup.Kind, _ reading: String) {
        keep(BackgroundLookup(key: .init(kind: kind, reading: reading), options: lookupOptions(kind), session: scoringSessionID, generation: generation,
                              gate: engine.converterGate).run(), kind: kind, reading: reading)
    }

    /// 下調べの中か(prepares)
    private var isPreparing = false
    /// 下調べの中で，手元に無い変換があったか
    private var missedLookup = false
    /// 裏で求める順に並べた変換
    private var lookups: [BackgroundLookup.Key] = []
    private var lookupBusy = false

    /// 裏の変換を始める．動いていれば，終わったあとに最新の読みを求める
    /// - Parameter settledOnly: 打鍵が止まったあとに使う変換だけを求める(速い変換を先に求めない．表示が「待っている」とも見なさない)
    private func requestInBackground(_ reading: String, settledOnly: Bool = false) {
        // 止まったあとに使う変換を頼まれただけでは，打ち進めたことにしない(動いている変換の Zenzai の段を飛ばさせない．待って求めるときと同じ)
        if !settledOnly {
            deferredMiss = true
            wanted.set(reading)
            // 打ち進めたので，前の読みのために頼んだ下調べはやめる(次の表示の変換を待たせない)
            lookups.removeAll()
        }
        guard !backgroundBusy else {
            backgroundPending = (reading, settledOnly)
            return
        }
        backgroundPending = nil
        backgroundBusy = true
        let cancellation = ConversionCancellation()
        backgroundCancellation = cancellation
        let usesTypingModel = engine.typingZenzai != nil
        let skipsZenzai = !usesTypingModel && engine.usesZenzai && engine.skipsZenzaiWhileTyping
        var stages: [BackgroundConversion.Stage] = []
        // 併用のときと Zenzai が遅い環境では，先に速い変換を求めて出し，そのあとで Zenzai の変換を求める
        if !settledOnly, skipsZenzai || usesTypingModel {
            let learned = LearnedScores()
            var options = engine.options(leftContext: leftContext, usesZenzai: !skipsZenzai, usesTypingModel: usesTypingModel, rescores: true,
                                         learned: learned)
            if learningSuspended { options.learningType = .nothing }
            stages.append(.init(stream: .typing, session: typingSessionID, options: options, learned: learned, key: Self.typingCacheKey(reading), usesZenzai: false,
                                onlyIfLatest: false, isQuick: skipsZenzai))
        }
        // 待って求める変換(request)と同じく，文全体の候補を言語モデルで並べ直す(Zenzai を使う変換では変換器が並べ直さない)
        let learned = LearnedScores()
        var options = engine.options(leftContext: leftContext, usesZenzai: true, usesTypingModel: false, rescores: true, learned: learned)
        if learningSuspended { options.learningType = .nothing }
        // 速い変換を先に出したときは，打ち進めていれば Zenzai の変換を飛ばす(次の読みの速い変換を待たせない)
        stages.append(.init(stream: nil, session: sessionID, options: options, learned: learned, key: reading, usesZenzai: engine.usesZenzai,
                            onlyIfLatest: !stages.isEmpty, settling: settling(committedText: "")))
        var building = BackgroundConversion(reading: reading, stages: stages, restSession: restSessionID, generation: generation, gate: engine.converterGate,
                                       streams: streams, mailbox: mailbox, wanted: wanted, cancellation: cancellation, reportsFailure: settledOnly)
        building.protectsFromInterruption = settledOnly && ZenzaiHistory.protectsSettledRequest
        let job = building
        // 速い変換を先に求めたときは，Zenzai の変換を待たずに届ける
        let stageFinished: @Sendable () -> Void = { [weak self] in
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.backgroundStageArrived() }
            }
        }
        engine.conversionQueue.async { [weak self] in
            job.run(stageFinished: stageFinished)
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.backgroundFinished() }
            }
        }
    }

    /// 裏の変換の途中の結果(速い変換)が届いた
    private func backgroundStageArrived() {
        if drainMailbox() { arrivalObserver?() }
    }

    /// 裏の変換が終わった．結果を取り込み，打ち進めていれば最新の読みを求め，届いたことを知らせる
    private func backgroundFinished() {
        backgroundBusy = false
        let arrived = drainMailbox()
        if let next = backgroundPending {
            backgroundPending = nil
            if cache[next.reading] == nil, !(next.settledOnly && failedPrefetches.contains(next.reading)) {
                requestInBackground(next.reading, settledOnly: next.settledOnly)
            }
            // 取り込みのために立てた印で，次の表示が「待っている」と見なさないようにする
            deferredMiss = false
        }
        if arrived { arrivalObserver?() }
    }

    /// 届いている裏の変換の結果を取り込む．前の入力の結果は捨てる
    @discardableResult
    private func drainMailbox() -> Bool {
        var arrived = false
        let taken = mailbox.take()
        for delivery in taken.deliveries where delivery.generation == generation {
            if delivery.usesZenzai { engine.recordZenzaiCost(delivery.duration) }
            guard cache[delivery.key] == nil else { continue }
            var result = makeResult(delivery.result, learned: delivery.learned, readingLength: delivery.reading.count)
            result.isSettled = delivery.isSettled
            result.gap = delivery.gap
            if delivery.key == delivery.reading {
                cache[delivery.key] = result
                // 打つ前に求めた続きの読みは，打ったときに通す(convertedCandidates)
                if wanted.isContinuation(of: delivery.reading) { receiveRefined(keepingLearnedFirst(result.all, reading: delivery.reading), reading: delivery.reading) }
            } else {
                cache[delivery.key] = continuingRefined(result, reading: delivery.reading)
            }
            if ZenzaiTrace.isEnabled {
                ZenzaiTrace.note("arrive key=\(delivery.key.hasPrefix("\u{0}") ? "typing" : "zenzai") \(delivery.reading.count) first=\(cache[delivery.key]?.all.first?.text ?? "-")")
            }
            arrived = true
        }
        for failure in taken.failures where failure.generation == generation { failedPrefetches.insert(failure.reading) }
        return arrived
    }

    /// 待って求める前に，動いている裏の変換を終わらせて結果を取り込む(同じ読みを二重に求めない)
    private func settleBackground() {
        guard backgroundBusy else { return }
        backgroundPending = nil
        engine.converterGate.waitForBackground { engine.conversionQueue.sync {} }
        drainMailbox()
    }

    /// 結果を使わない裏の変換を，求めている途中でもやめさせる．終わるのは待たない(キーの処理の中で呼ぶので，待つと打つ手が止まる)．
    /// 呼んだあとに generation を進めるので，やめる前に求め終えていた結果が届いても取り込まない．
    /// 次の変換は，やめさせた変換が戻ってから始まる(backgroundFinished)
    private func abandonBackground() {
        guard backgroundBusy else { return }
        backgroundPending = nil
        backgroundCancellation?.cancel()
        engine.converterGate.abandonRunning()
    }

    /// 打っている読みの Zenzai の変換が届いた．打鍵が止まる前の表示では，末尾から遠い所の書き方を何度も変えない(ShownContinuity.received)
    private func receiveRefined(_ candidates: [HajimeDomain.Candidate], reading: String) {
        guard engine.usesZenzai, let first = candidates.first(where: { $0.readingCount == reading.count }).flatMap(engineCandidate) else { return }
        let latest = ShownContinuity(reading: reading, candidate: first)
        let shown = refined?.received(first, reading: reading, latest: latestRefined) ?? latest
        steadied = shown.candidate.text == first.text ? nil : (reading, register(shown.candidate, readingLength: reading.count))
        latestRefined = latest
        refined = shown
    }

    /// 打鍵が止まる前の変換の第 1 候補を，前の部分を Zenzai の変換の文にそろえた候補にする．そろえる前の候補も残す．
    /// エンジンの候補として持つので，表示・Space・確定・学習のどれも同じ文になる．合議に渡す候補(leading)は変えない
    private func continuingRefined(_ result: Result, reading: String) -> Result {
        guard let index = result.all.firstIndex(where: { $0.readingCount == reading.count }), let first = engineCandidate(of: result.all[index]) else { return result }
        var result = result
        result.typed = first.text
        guard let refined, let continued = refined.continued(first, reading: reading, typed: { [cache] in cache[Self.typingCacheKey(String(reading.prefix($0)))]?.typed }) else { return result }
        result.all.removeAll { $0.text == continued.text }
        result.all.insert(register(continued, readingLength: reading.count), at: min(index, result.all.count))
        return result
    }

    private func forgetRefined() {
        refined = nil
        latestRefined = nil
        steadied = nil
    }

    /// 入力の最初の語が文の頭か．入力位置の前に文字が無いか，前の文が句点などで終わっている(「食べて」のあとの「いくね」は文の続き)
    private var startsSentence: Bool {
        guard engine.writesLeadingVerbInKanji, committedText.isEmpty else { return false }
        // 前が分からない(アプリが前の文字を教えない)ときは，文の続きかもしれない
        guard let leftContext else { return false }
        guard let last = leftContext.last else { return true }
        return last.isNewline || DefaultSettings.languageModelSentenceEnds.contains(last)
    }

    private func makeResult(_ result: ConversionResult, learned: LearnedScores, readingLength: Int) -> Result {
        // 1 語の入力で漢字の語を前に出す処理のあとに当てる(先に当てると，かなで書く読みの語がまた漢字に戻る)
        let main = Self.addingContextWriting(to: Self.addingReadingNotation(memo: rewriteMemo, startsSentence: startsSentence, to: Self.fittingReading(committedText.isEmpty ? engine.preferringKanjiWord(result.mainResults) : result.mainResults)))
        let firstClauses = Self.addingReadingNotation(memo: rewriteMemo, to: Self.fittingReading(result.firstClauseResults))
        var seen = Set<String>()
        var all: [HajimeDomain.Candidate] = []
        for candidate in main + firstClauses where seen.insert(candidate.text).inserted {
            all.append(register(candidate, readingLength: readingLength))
        }
        var clauseSeen = Set<String>()
        var clauses: [HajimeDomain.Candidate] = []
        for candidate in firstClauses where clauseSeen.insert(candidate.text).inserted {
            clauses.append(register(candidate, readingLength: readingLength))
        }
        return Result(all: all, clauses: clauses, leading: Array(result.mainResults.prefix(engine.combinedSelectionSearchCount)),
                      learned: learned)
    }

    /// 読みまで見て決まる書き方(ReadingNotation)に直した候補を，元の候補のすぐ前に足す．元の候補も残すので，元の書き方も選べる
    /// 語の終わりのかなが読みに無い候補(めずらしから → 珍し辛い: 辛い の読みは から で，い は読みに無い)と，1 つの数の途中で書き方が変わる候補(100-000一)を外す
    nonisolated static func fittingReading(_ candidates: [KanaKanjiConverterModule.Candidate]) -> [KanaKanjiConverterModule.Candidate] {
        candidates.filter { candidate in
            candidate.data.allSatisfy(endsAsRead) && TypedDigits.writesConsistently(candidate.data.map { ($0.word, $0.ruby) })
        }
    }

    /// 語の終わりのかなが，語の読みの終わりと同じか
    private nonisolated static func endsAsRead(_ element: DicdataElement) -> Bool {
        // 利用者が入れた語(ユーザー辞書・取り込んだ辞書)と学習した語は，読みに無いかなで終わってもよい(「電圧ピヨ」)
        guard element.metadata.isDisjoint(with: [.isLearned, .isFromUserDictionary]) else { return true }
        let tail = element.word.reversed().prefix { ("ぁ" ... "ゖ").contains($0) || ("ァ" ... "ヶ").contains($0) }
        guard !tail.isEmpty, tail.count < element.word.count else { return true }
        // づ と ず，ぢ と じ は辞書の読みでは同じに書く(見づらい の読みは みずらい)
        func plain(_ text: String) -> String { KanaWidth.hiragana(from: text).replacingOccurrences(of: "づ", with: "ず").replacingOccurrences(of: "ぢ", with: "じ") }
        return plain(element.ruby).hasSuffix(plain(String(tail.reversed())))
    }

    private nonisolated static func addingReadingNotation(memo: RewriteMemo, startsSentence: Bool = false, to candidates: [KanaKanjiConverterModule.Candidate]) -> [KanaKanjiConverterModule.Candidate] {
        candidates.flatMap { candidate in rewritten(candidate, memo: memo, startsSentence: startsSentence).map { [$0, candidate] } ?? [candidate] }
    }

    /// 前後の文字で書き方が決まる語(ContextWriting)に直した文全体の候補を，元の候補のすぐ前に足す．元の候補も残す
    private nonisolated static func addingContextWriting(to candidates: [KanaKanjiConverterModule.Candidate]) -> [KanaKanjiConverterModule.Candidate] {
        candidates.flatMap { candidate in contextRewritten(candidate).map { [$0, candidate] } ?? [candidate] }
    }

    /// 前後の文字で書き方を直した候補．語の区切りは変えず，語 1 つ全体を直す箇所だけを使う．変わらなければ nil．
    /// 学習した語とユーザー辞書の語は，利用者が選んだ書き方なので変えない
    nonisolated static func contextRewritten(_ candidate: KanaKanjiConverterModule.Candidate) -> KanaKanjiConverterModule.Candidate? {
        // 直すのは語 1 つ全体なので，一覧に載る語が無ければ文を調べない
        guard candidate.data.contains(where: { ContextWriting.hasRule(for: $0.word) }) else { return nil }
        guard candidate.text == candidate.data.lazy.map(\.word).joined() else { return nil }
        let matches = ContextWriting.matches(in: candidate.text)
        guard !matches.isEmpty else { return nil }
        var starts: [Int] = []
        var offset = 0
        for element in candidate.data {
            starts.append(offset)
            offset += element.word.count
        }
        var result = candidate
        var changed = false
        for match in matches {
            guard let index = starts.firstIndex(of: match.range.lowerBound), index < candidate.data.count,
                  starts[index] + candidate.data[index].word.count == match.range.upperBound,
                  candidate.data[index].metadata.isDisjoint(with: [.isLearned, .isFromUserDictionary]) else { continue }
            result.data[index].word = match.replacement
            changed = true
        }
        guard changed else { return nil }
        result.text = result.data.map(\.word).joined()
        return result
    }

    /// 語の書き方だけを直した候補．読みと語の区切りは変えない．変わらなければ nil．
    /// 学習した語とユーザー辞書の語は，利用者が選んだ書き方なので変えない
    /// - Parameters:
    ///   - memo: 書き直しの結果の覚え．変換のたびに数百の候補を直すので，セッションが持つ覚えを渡す
    ///   - startsSentence: 候補の最初の語が文の頭か
    nonisolated static func rewritten(_ candidate: KanaKanjiConverterModule.Candidate, memo: RewriteMemo = RewriteMemo(), startsSentence: Bool = false) -> KanaKanjiConverterModule.Candidate? {
        // 記号や日付のように，語をつないだ文字と候補の文字が違う候補は変えない
        guard candidate.text == candidate.data.lazy.map(\.word).joined() else { return nil }
        var result = candidate
        var changed = false
        for (index, element) in candidate.data.enumerated() where element.metadata.isDisjoint(with: [.isLearned, .isFromUserDictionary]) {
            guard let word = memo.word(element.word, ruby: element.ruby, lcid: element.lcid, compute: { reading in
                TypedDigits.restored(word: element.word, reading: reading) ?? ReadingNotation.rewritten(word: element.word, reading: reading)
                    ?? Self.kanjiPreferred(element.word, reading: reading, lcid: element.lcid)
            }) else { continue }
            result.data[index].word = word
            changed = true
        }
        let usage = UsageWriting.rewritten(
            words: result.data.map { (word: $0.word, reading: memo.hiragana($0.ruby)) },
            skip: Set(result.data.indices.filter { !result.data[$0].metadata.isDisjoint(with: [.isLearned, .isFromUserDictionary]) }),
            startsSentence: startsSentence, memo: memo.usage)
        for (index, word) in usage.enumerated() {
            guard let word else { continue }
            result.data[index].word = word
            changed = true
        }
        guard changed else { return nil }
        result.text = result.data.map(\.word).joined()
        return result
    }

    /// かなで書かれた語(きれい)が，方針で漢字にする語(綺麗)なら漢字の書き方．
    /// 読みが 2 字以下の語(ます，しろ)，助詞・助動詞・記号，読みから漢字が 1 つに決まらない語は替えない
    private nonisolated static func kanjiPreferred(_ word: String, reading: String, lcid: Int) -> String? {
        guard reading.count >= 3, word == reading, EmojiRelevance.isHiragana(word),
              (1...3).contains(lcid) || (10...146).contains(lcid) || (555...1315).contains(lcid) else { return nil }
        return KanjiPreferredWords.written(forReading: reading)
    }

    var hasDeferredConversion: Bool {
        deferredReading.map { cache[$0] == nil } ?? false
    }

    /// Zenzai を使うセッションで求める．前に Zenzai で求めた読みの続きなら差分で進むので，1 打鍵分の時間で済む
    func performDeferredConversion() {
        guard let reading = deferredReading else { return }
        deferredReading = nil
        let wasTyping = typing
        typing = false
        defer { typing = wasTyping }
        _ = request(reading)
    }

    func clauseCandidates(for reading: String) -> [HajimeDomain.Candidate] {
        request(reading)?.clauses ?? []
    }

    func segmentCandidates(for reading: String) -> [HajimeDomain.Candidate] {
        guard !reading.isEmpty else { return [] }
        if let cached = segmentCandidateCache[reading] { return cached }
        if isPreparing {
            requestLookup(.segment, reading)
            return []
        }
        lookUp(.segment, reading)
        return segmentCandidateCache[reading] ?? []
    }

    func dictionaryCandidates(for reading: String) -> [HajimeDomain.Candidate] {
        guard !reading.isEmpty else { return [] }
        if let cached = dictionaryCache[reading] { return cached }
        if isPreparing {
            requestLookup(.dictionary, reading)
            return []
        }
        lookUp(.dictionary, reading)
        return dictionaryCache[reading] ?? []
    }

    func predictions(for reading: String) -> [HajimeDomain.Candidate] {
        guard !reading.isEmpty else { return [] }
        if let cached = predictionCache[reading] { return cached }
        let predictions = predictionEntries(for: reading, tuning: engine.predictionTuning).prefix(DefaultSettings.suggestionCount).map(\.candidate)
        predictionCache[reading] = Array(predictions)
        return Array(predictions)
    }

    /// 予測の候補と，その求め方(評価の道具が見る)．エンジン自身の予測(履歴を含む)と，辞書の索引から引いた予測を，値の高い順に並べる
    private func predictionEntries(for reading: String, tuning: PredictionTuning) -> [(candidate: HajimeDomain.Candidate, trace: PredictionTraceEntry)] {
        var composing = ComposingText()
        composing.insertAtCursorPosition(reading, inputStyle: .direct)
        // 予測は Zenzai を使わない軽い変換で求める(打つたびに求めるため)．表示の変換と状態を混ぜないよう，採点用の変換器で求める
        var options = engine.options(leftContext: leftContext, usesZenzai: false, candidateCount: DefaultSettings.suggestionCount)
        options.requireJapanesePrediction = .manualMix
        options.typoCorrectionMode = .disabled
        let result = engine.withSession(scoringSessionID) { converter -> (predictions: [KanaKanjiConverterModule.Candidate], best: KanaKanjiConverterModule.Candidate?) in
            converter.stopComposition()
            defer { converter.stopComposition() }
            let conversion = converter.requestCandidates(composing, options: options)
            return (conversion.predictionResults, conversion.mainResults.first)
        }
        var seen = Set<String>()
        var entries: [(candidate: KanaKanjiConverterModule.Candidate, trace: PredictionTraceEntry)] = []
        for candidate in (result?.predictions ?? []) where seen.insert(candidate.text).inserted {
            let learned = !candidate.data.isEmpty && candidate.data.allSatisfy { $0.metadata.contains(.isLearned) }
            if learned, engine.isDoubtfulHistory(candidate.data) { continue }
            entries.append((candidate, PredictionTraceEntry(text: candidate.text, value: Double(candidate.value), source: .engine, isLearned: learned,
                                                             prefixCount: 0, wordScore: nil)))
        }
        if let best = result?.best {
            for extra in indexedPredictions(reading: reading, best: best, tuning: tuning) where seen.insert(extra.candidate.text).inserted {
                entries.append(extra)
            }
        }
        // 履歴で学んだ語は，値にかかわらず(InputSession が設定に従って)先に選ぶので，ここでは値の順に並べるだけ
        entries.sort { $0.trace.value > $1.trace.value }
        return entries.map { entry in
            // 予測は打った読み全体を置き換える
            let id = nextID
            nextID += 1
            engineCandidates[id] = entry.candidate
            var prediction = HajimeDomain.Candidate(text: entry.candidate.text, readingCount: reading.count, origin: .engine(id: id))
            prediction.isLearned = entry.trace.isLearned
            // 語句全体の読み(辞書の読みはカタカナ)．予測を選んで読みを補うのに使う
            if !entry.candidate.data.isEmpty { prediction.reading = KanaWidth.hiragana(from: entry.candidate.data.reduce(into: "") { $0 += $1.ruby }) }
            return (prediction, entry.trace)
        }
    }

    /// 第 1 候補の語のうち後ろの数語を，予測する読みの始まりにして，辞書の索引から続きの語を引く．
    /// 第 1 候補の前の部分(始まりより前の語)はそのまま使い，引いた語をつなぐ
    private func indexedPredictions(reading: String, best: KanaKanjiConverterModule.Candidate, tuning: PredictionTuning)
        -> [(candidate: KanaKanjiConverterModule.Candidate, trace: PredictionTraceEntry)] {
        guard tuning.usesIndex, let index = engine.readingIndex.current, !best.data.isEmpty else { return [] }
        let katakana = KanaWidth.katakana(from: reading)
        // 第 1 候補の語の読みが，打った読みと一致しないとき(読みのままの文字を含むとき)は，位置が合わないので使わない
        guard best.data.reduce(into: "", { $0 += $1.ruby }) == katakana else { return [] }
        var starts: [Int] = []
        var consumed = 0
        for element in best.data {
            starts.append(consumed)
            consumed += element.ruby.count
        }
        var results: [(candidate: KanaKanjiConverterModule.Candidate, trace: PredictionTraceEntry)] = []
        let characters = Array(katakana)
        for word in stride(from: best.data.count - 1, through: max(0, best.data.count - tuning.lookbackWords), by: -1) {
            let prefixCount = characters.count - starts[word]
            guard prefixCount >= tuning.minimumPrefix else { continue }
            let head = Array(best.data[..<word])
            // 第 1 候補の値(つなぎの点を含む)から，始まり以降の語の値を引いたものを，前の部分の値とする
            let headValue = best.value - best.data[word...].reduce(0 as PValue) { $0 + $1.value() }
            let headText = head.reduce(into: "") { $0 += $1.word }
            let matches = index.matches(prefix: String(characters[starts[word]...]), limit: tuning.count, lengthPenalty: tuning.lengthPenalty,
                                        minimumScore: tuning.minimumScore)
            for match in matches {
                let rest = match.reading.count - prefixCount
                let element = DicdataElement(word: match.word, ruby: match.reading, lcid: match.leftID, rcid: match.rightID, mid: match.middleID,
                                             value: PValue(match.value))
                let wordScore = match.value - tuning.lengthPenalty * Double(rest)
                let candidate = KanaKanjiConverterModule.Candidate(
                    text: headText + match.word, value: headValue + PValue(wordScore), composingCount: .surfaceCount(reading.count),
                    lastMid: match.middleID, data: head + [element])
                guard candidate.text != best.text else { continue }
                results.append((candidate, PredictionTraceEntry(text: candidate.text, value: Double(candidate.value), source: .index, isLearned: false,
                                                                prefixCount: prefixCount, wordScore: wordScore)))
            }
        }
        return results
    }

    func predictionTrace(for reading: String, tuning: PredictionTuning) -> [PredictionTraceEntry] {
        guard !reading.isEmpty else { return [] }
        return predictionEntries(for: reading, tuning: tuning).map(\.trace)
    }

    func plausibility(of reading: String) -> Double {
        guard !reading.isEmpty else { return -.infinity }
        if let cached = plausibilityCache[reading] { return cached }
        // 点数だけを使うので，Zenzai・絵文字・特別な候補・打ち間違いの補正を使わず，候補も 1 つだけ求める
        var options = engine.options(leftContext: nil, usesZenzai: false, candidateCount: 1)
        options.textReplacer = .empty
        options.specialCandidateProviders = []
        options.typoCorrectionMode = .disabled
        options.learningType = .nothing
        if deferring {
            // 打鍵の経路では待たない．裏で求め，届いたら知らせる(arrivalObserver)
            requestPlausibilityInBackground(reading, options: options)
            return -.infinity
        }
        let score = BackgroundPlausibility.score(of: reading, options: options, session: lightSessionID, gate: engine.plausibilityGate)
        plausibilityCache[reading] = score
        return score
    }

    /// 裏で求めている読みのもっともらしさ
    private var plausibilityBusy = false
    private var plausibilityPending: [String] = []
    private let plausibilityMailbox = PlausibilityMailbox()

    private func requestPlausibilityInBackground(_ reading: String, options: ConvertRequestOptions) {
        deferredMiss = true
        if !plausibilityPending.contains(reading) { plausibilityPending.append(reading) }
        guard !plausibilityBusy else { return }
        startPlausibilityJob(options: options)
    }

    private func startPlausibilityJob(options: ConvertRequestOptions) {
        guard !plausibilityPending.isEmpty else { return }
        plausibilityBusy = true
        let job = BackgroundPlausibility(readings: plausibilityPending, options: options, session: lightSessionID, generation: generation,
                                         gate: engine.plausibilityGate, mailbox: plausibilityMailbox)
        plausibilityPending = []
        engine.lightQueue.async { [weak self] in
            job.run()
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.plausibilityFinished(options: job.options) }
            }
        }
    }

    private func plausibilityFinished(options: ConvertRequestOptions) {
        plausibilityBusy = false
        var arrived = false
        for delivery in plausibilityMailbox.take() where delivery.generation == generation {
            plausibilityCache[delivery.reading] = delivery.score
            arrived = true
        }
        plausibilityPending.removeAll { plausibilityCache[$0] != nil }
        startPlausibilityJob(options: options)
        if arrived { arrivalObserver?() }
    }

    func sentenceScores(of texts: [String]) -> [Double]? {
        engine.languageModel.map { model in texts.map { Double(model.logProbability(of: $0)) } }
    }

    /// 語の区切りを求める変換の指定．語の区切りだけを使うので，Zenzai・絵文字・特別な候補・打ち間違いの補正を使わない(plausibility と同じ軽い変換)
    private var segmentationOptions: ConvertRequestOptions {
        var options = engine.options(leftContext: nil, usesZenzai: false, candidateCount: 1, rescores: true)
        options.textReplacer = .empty
        options.specialCandidateProviders = []
        options.typoCorrectionMode = .disabled
        options.learningType = .nothing
        return options
    }

    /// 裏で求めている語の区切りの読みと，その入力の区切り(generation)
    private var segmentationBusy: (reading: String, generation: Int)?
    private let segmentationMailbox = SegmentationMailbox()

    /// 語の区切りを軽い変換器のスレッドで求めておく．打鍵が止まったあとの読み直しで，長い文の変換がメインスレッドを塞がないようにする．
    /// 変換は途中で止められないので，求めているあいだに次の入力に移っても終わるまで待ち，届いた結果は捨てる
    func prepareSegmentationWords(for reading: String) -> Bool {
        guard !reading.isEmpty, segmentationCache[reading] == nil else { return true }
        for delivery in segmentationMailbox.take() where delivery.generation == generation {
            segmentationCache[delivery.reading] = Self.words(of: delivery.data)
        }
        if segmentationCache[reading] != nil { return true }
        guard segmentationBusy == nil else { return false }
        segmentationBusy = (reading, generation)
        let job = BackgroundSegmentation(reading: reading, options: segmentationOptions, session: lightSessionID, generation: generation,
                                         gate: engine.plausibilityGate, mailbox: segmentationMailbox)
        engine.lightQueue.async { [weak self] in
            job.run()
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.segmentationBusy = nil }
            }
        }
        return false
    }

    func segmentationWords(for reading: String) -> [HajimeDomain.Candidate.Word] {
        guard !reading.isEmpty else { return [] }
        if let cached = segmentationCache[reading] { return cached }
        if isPreparing {
            requestLookup(.words, reading)
            return []
        }
        lookUp(.words, reading)
        return segmentationCache[reading] ?? []
    }

    private var preferenceProvider: (@MainActor (HajimeDomain.Candidate, String) -> Double)?

    func setPreference(_ provider: (@MainActor (HajimeDomain.Candidate, String) -> Double)?) { preferenceProvider = provider }

    /// 表記を辞書の語の並びに切る．軽い変換器で引くので，裏で動いている Zenzai の推論を待たない．語の並びが表記と読みを覆わなければ nil
    func alignedWords(of text: String, reading: String) -> [HajimeDomain.Candidate.Word]? {
        guard let data = lightlyAligned(text, reading: reading)?.data else { return nil }
        let words = Self.words(of: data)
        guard words.map(\.text).joined() == text, words.reduce(0, { $0 + $1.readingCount }) == reading.count else { return nil }
        return words
    }

    func alignedScore(of text: String, reading: String) -> Double? {
        lightlyAligned(text, reading: reading).map { Double($0.value) }
    }

    /// 表記を軽い変換器で読みにそろえたもの．そろえられなければ nil
    private func lightlyAligned(_ text: String, reading: String) -> KanaKanjiConverterModule.Candidate? {
        guard !text.isEmpty, !reading.isEmpty else { return nil }
        let options = segmentationOptions
        let aligned: KanaKanjiConverterModule.Candidate?? = engine.plausibilityGate.use { converter in
            try? converter.withSession(lightSessionID) {
                converter.stopComposition()
                defer { converter.stopComposition() }
                return converter.experimentalAlignText(text, reading: reading, options: options)
            }
        }
        return aligned ?? nil
    }

    /// 語の品詞の ID と読みから，文節に分けるための印と，崩れた候補を見分けるための印を付ける．名詞の ID は azooKey の CIDData(一般名詞 1285〜数 1295)の並びの範囲
    nonisolated static func words(of data: [DicdataElement]) -> [HajimeDomain.Candidate.Word] {
        data.map { element in
            .init(text: element.word, readingCount: element.ruby.count, startsWithParticle: CIDData.isJoshi(cid: element.lcid),
                  endsWithParticle: CIDData.isJoshi(cid: element.rcid), startsWithNoun: nounIDs.contains(element.lcid),
                  startsWithPredicate: predicateIDs.contains { $0.contains(element.lcid) },
                  startsWithConjunctiveParticle: conjunctiveParticleIDs.contains(element.lcid),
                  endsWithSentenceFinalParticle: sentenceFinalParticleIDs.contains(element.rcid),
                  isFunctionWord: functionWordIDs.contains(element.lcid) && functionWordIDs.contains(element.rcid),
                  isCommonNoun: element.lcid == CIDData.一般名詞.cid,
                  endsWithSokuon: element.ruby.last.map("ッっ".contains) ?? false, nameKind: nameKind(of: element),
                  endsWithInflectedWord: inflectedWordIDs.contains { $0.contains(element.rcid) }, cannotModifyNoun: cannotModifyNoun(element))
        }
    }

    /// 読み全体を変換した候補の終わりが，文を終われない形か(SentenceEnding)
    fileprivate nonisolated static func cannotEndSentence(_ candidate: KanaKanjiConverterModule.Candidate, reading: String) -> Bool {
        SentenceEnding.proposal(for: .init(text: candidate.text, readingCount: reading.count, origin: .combined, words: words(of: candidate.data)), reading: reading) != nil
    }

    /// 後ろの名詞にかからない形で終わる語か．辞書では「早く」「一緒に」にも名詞の ID が付くことがあるので，漢字のあとが「く」「に」で終わる名詞は副詞とみる
    private nonisolated static func cannotModifyNoun(_ element: DicdataElement) -> Bool {
        cannotModifyNounIDs.contains { $0.contains(element.rcid) }
            || (nounIDs.contains(element.rcid) && EmojiRelevance.containsKanji(element.word) && (element.word.hasSuffix("く") || element.word.hasSuffix("に")))
    }

    /// 固有名詞の種類．辞書には「斎藤さん」のように敬称や助詞をつないだ語もあるので，語の頭の品詞で決める．辞書に無い読みのままの語と数も固有名詞の ID を持つので，漢字を含む語だけにする
    private nonisolated static func nameKind(of element: DicdataElement) -> NameKind? {
        guard element.word.unicodeScalars.contains(where: \.properties.isIdeographic) else { return nil }
        return switch element.lcid {
        case CIDData.人名一般.cid, CIDData.人名姓.cid, CIDData.人名名.cid: .person
        case CIDData.固有名詞組織.cid: .organization
        case CIDData.地名一般.cid: .place
        case CIDData.固有名詞.cid: .other
        default: nil
        }
    }

    /// 変換で語にならず，かなのまま残った部分の位置(読みの文字数の範囲)．助詞・助動詞(かなで書くのがふつうの語)は除く．
    /// かなの単位の訂正(KanaEditSearch)を試す場所に使う．隣どうしの部分はつなげる(「そう」「ゆう」→「そうゆう」)
    nonisolated static func unconvertedSpans(of data: [DicdataElement], minimumLength: Int = DefaultSettings.minimumUnconvertedSpanLength) -> [Range<Int>] {
        var spans: [Range<Int>] = []
        var position = 0
        for element in data {
            let length = element.ruby.count
            defer { position += length }
            let isFunctionWord = functionWordIDs.contains(element.lcid)
            guard !isFunctionWord, element.word == KanaWidth.hiragana(from: element.ruby) else { continue }
            if let last = spans.last, last.upperBound == position {
                spans[spans.count - 1] = last.lowerBound..<(position + length)
            } else {
                spans.append(position..<(position + length))
            }
        }
        return spans.filter { $0.count >= minimumLength }
    }

    /// 助詞(147〜368)と助動詞(369〜554)．かなで書くのがふつうなので，かなのまま残っても語にならなかったとはみなさない
    private nonisolated static let functionWordIDs = 147...554

    private nonisolated static let nounIDs = 1280...1316
    /// 名詞のほかの自立語の品詞の ID の範囲．azooKey の品詞の ID は品詞の名前の順に並ぶ．hajime-playground --words で語ごとの ID を見て確かめた
    /// (形容詞 19・20・35・43，接続詞 555，動詞 619・772・817，副詞 1281・1282，連体詞 1315)．助詞は 147〜368，助動詞は 369〜554
    private nonisolated static let predicateIDs: [ClosedRange<Int>] = [10...146, 555...1279, 1280...1284, 1315...1315]
    /// 助詞のうち，終助詞(ね 279・よ 288・わ 291)と接続助詞(て 307・で 308・ので 316・ば 318)の範囲．同じく語ごとの ID を見て決めた
    private nonisolated static let sentenceFinalParticleIDs = 263...295
    private nonisolated static let conjunctiveParticleIDs = 296...330
    /// 活用する自立語と補助の語: 形容詞(11〜146)と動詞(561〜1280)
    private nonisolated static let inflectedWordIDs: [ClosedRange<Int>] = [11...146, 561...1280]
    /// 後ろの名詞にかからない形．形容詞の連用形(自立 35・36・49・51，接尾 89〜91・104，非自立 129・130・145)，助動詞の連用形(たく 399・400・451，なく 481)，
    /// 言い切りの じゃ 430・だ 453・です 459〜461・ます 491・492，接続助詞の て・で 307・308，副詞 1281・1282
    private nonisolated static let cannotModifyNounIDs: [ClosedRange<Int>] = [
        35...36, 49...49, 51...51, 89...91, 104...104, 129...130, 145...145, 399...400, 430...430, 451...451, 453...453, 459...461, 481...481, 491...492,
        307...308, 1281...1282,
    ]

    func typoCorrections(forKeys keys: String) -> [ReadingCorrection] {
        guard engine.usesZenzai, !keys.isEmpty else { return [] }
        var composing = ComposingText()
        composing.insertAtCursorPosition(keys, inputStyle: .roman2kana)
        let options = engine.options(leftContext: leftContext)
        let config = ExperimentalTypoCorrectionConfig(
            beamSize: DefaultSettings.typoCorrectionBeamSize, topK: DefaultSettings.typoCorrectionTopK, nBest: DefaultSettings.typoCorrectionCandidateCount)
        // 訂正は表示する変換と状態を混ぜないよう，求めたあとに変換の状態を捨てる
        settleBackground()
        engine.converterGate.use { _ in streams.forget(.sentence) }
        let corrections = engine.withSession(sessionID) { converter -> [ZenzaiTypoCandidate] in
            defer { converter.stopComposition() }
            return converter.experimentalRequestTypoCorrection(
                leftSideContext: leftContext ?? "", composingText: composing, options: options, inputStyle: .roman2kana, config: config)
        } ?? []
        let beam = corrections.map {
            ReadingCorrection(keys: $0.correctedInput, reading: $0.convertedText, score: Double($0.score), cost: Double($0.channelCost))
        }
        // Zenzai の探索が拾わない誤り(かなの書き誤りなど)を，1 か所の打ち間違いを全部試して補う
        let edits = KeyEditSearch.corrections(of: keys, plausibility: plausibility(of:), languageModel: languageModelScores(forKeys:))
        return KeyEditSearch.merge(beam, edits)
    }

    func languageModelScores(forKeys keys: [String]) -> [Double?] {
        guard engine.usesZenzai, !keys.isEmpty else { return keys.map { _ in nil } }
        let inputs = keys.map { key -> ComposingText in
            var composing = ComposingText()
            composing.insertAtCursorPosition(key, inputStyle: .roman2kana)
            return composing
        }
        let options = engine.options(leftContext: leftContext)
        settleBackground()
        engine.converterGate.use { _ in streams.forget(.sentence) }
        let scores = engine.withSession(sessionID) { converter -> [Float?] in
            defer { converter.stopComposition() }
            return converter.experimentalScoreTypoInputs(leftSideContext: leftContext ?? "", inputs: inputs, options: options, inputStyle: .roman2kana)
        } ?? keys.map { _ in nil }
        return scores.map { $0.map(Double.init) }
    }

    /// 表記を Zenzai の検証木で採点する．前の文節の文字は左の文脈に続け，後ろの文節の文字は右の文脈にする．
    /// 採点は変換の状態を変えないので，採点用のセッションで行う．同じ問いは入力を終えるまで覚えておく
    /// (打鍵の合間に前もって求め，Space で使うため)
    func scores(of texts: [String], reading: String, before: String, after: String) -> [Double?] {
        guard engine.usesZenzai, !texts.isEmpty, !reading.isEmpty else { return texts.map { _ in nil } }
        let key = Self.scoreKey(texts, reading: reading, before: before, after: after)
        if let cached = scoreCache[key] { return cached }
        let started = ContinuousClock.now
        let scores = segmentScoring(texts, reading: reading, before: before, after: after)() ?? texts.map { _ in nil }
        engine.recordScoringCallCost(ContinuousClock.now - started)
        scoreCache[key] = scores
        return scores
    }

    /// 検証木での採点．メインスレッドでも裏のスレッドでも動かせる
    /// キーの処理のために途中でやめさせられたら nil
    private func segmentScoring(_ texts: [String], reading: String, before: String, after: String) -> @Sendable () -> [Double?]? {
        let left = (leftContext ?? "") + before
        let options = engine.options(leftContext: left.isEmpty ? nil : left, rightContext: after.isEmpty ? nil : after)
        let gate = engine.converterGate
        let session = scoringSessionID
        let limit = engine.candidateTreeTokenLimit
        return {
            let result = gate.infer { converter in
                try? converter.withSession(session) {
                    converter.experimentalScoreCandidates(texts, convertTarget: reading, options: options, maximumTreeTokens: limit,
                                                          maximumCandidates: DefaultSettings.candidateTreeCandidateLimit)
                }
            }
            guard let result else { return nil }
            return result.map { $0.scores.map { $0.map(Double.init) } } ?? texts.map { _ in nil }
        }
    }

    /// 裏で動いている文節の候補の採点
    private var segmentInference: (inference: FusionInference, started: ContinuousClock.Instant)?

    func prepareScores(of texts: [String], reading: String, before: String, after: String) -> Bool {
        let key = Self.scoreKey(texts, reading: reading, before: before, after: after)
        guard engine.usesZenzai, !texts.isEmpty, !reading.isEmpty, scoreCache[key] == nil else { return true }
        // 左の文脈が替わっていれば別の問いにする
        let question = FusionInference.Key(job: 0, kind: .scoringSegment((leftContext ?? "") + "\u{0}" + key))
        if let running = segmentInference, running.inference.key == question {
            if case .interrupted? = running.inference.output { segmentInference = nil }
            guard case .scores(let scores)? = running.inference.output else { return false }
            engine.recordScoringCallCost(ContinuousClock.now - running.started)
            segmentInference = nil
            scoreCache[key] = scores
            return true
        }
        let inference = FusionInference(key: question)
        segmentInference = (inference, .now)
        let work = segmentScoring(texts, reading: reading, before: before, after: after)
        engine.fusionQueue.async { inference.finish(work().map { .scores($0) } ?? .interrupted) }
        return false
    }

    func cachedScores(of texts: [String], reading: String, before: String, after: String) -> [Double?]? {
        scoreCache[Self.scoreKey(texts, reading: reading, before: before, after: after)]
    }

    var prefersPrecomputedScores: Bool { engine.prefersPrecomputedScores }

    /// 合議の結果．candidate は重ねる候補(読みにそろえた別のモデルの候補．重ねるものが無ければ nil)
    private struct Fusion {
        var candidate: HajimeDomain.Candidate?
        var first: Bool
        /// 結果の種類(読み直しが，別のモデルの文と点数の差を受け取る)
        var outcome: FusionOutcome
        /// 点数を足して並べた候補(CombinedSelection)．今までの合議で決めたときは空
        var ranking: [HajimeDomain.Candidate] = []
        /// 候補ごとの点数(評価の道具用)
        var report: [CombinedSelectionReport] = []

        /// 重ねる候補が無い結果
        static func empty(_ outcome: FusionOutcome) -> Fusion { Fusion(candidate: nil, first: false, outcome: outcome) }
    }

    /// 途中まで進めた合議．読みが変わったら捨てて始め直す
    private struct FusionJob {
        enum Stage {
            /// 別のモデルで 1 トークンずつ変換している
            case generating(ModelConversion)
            /// 別のモデルの表記を読みにそろえる
            case aligning(String)
            /// 今の第 1 候補と，読みにそろえた別のモデルの候補を Zenzai で採点する
            case scoringMain(HajimeDomain.Candidate)
            /// 同じ 2 つを別のモデルで採点し，2 つのモデルの点数で比べる(1 歩を短くするため，Zenzai の採点と分ける)
            case scoringOther(HajimeDomain.Candidate, main: [Double?])
            /// 言語モデルを使わない変換の候補も合わせ，2 つのモデル・言語モデル・探索の点数を足して並べる(CombinedSelectionJob)．
            /// challenger は読みにそろえた別のモデルの候補(そろえられなければ nil)
            case selecting(CombinedSelectionJob, challenger: HajimeDomain.Candidate?, table: CharacterNGramModel)
            /// 別のモデルに尋ねる前に，メインのモデル・言語モデル・探索の点数だけを足して並べる．点差が開いていれば，そこで決める
            case screening(CombinedSelectionJob, table: CharacterNGramModel)
            /// AI を使わずに第 1 候補を決めた読みを，メインのモデルでも変換する．第 1 候補は替えず，2 番目から後ろに使う
            case converting(table: CharacterNGramModel)
            /// 仲裁役(CandidateArbiter)で比べる文を，nihongoKit で読みに沿って作る(Zenzai の変換と同じ作り方)．listed は古典の上位の候補
            case arbiterGenerating([HajimeDomain.Candidate])
            /// nihongoKit が作った文を，古典の 1 位と一緒に辞書の語の並びにそろえ，その道の点から古典の点を決める
            case arbiterAligning([HajimeDomain.Candidate], generated: HajimeDomain.Candidate)
            /// Zenzai を使わない変換で，古典エンジンの上位の候補(上から順)と nihongoKit が作った文を nihongoKit で採点し，仲裁役で選び直す
            case arbitrating([HajimeDomain.Candidate], generated: ArbiterGenerated?)
        }

        /// 仲裁役で比べる，nihongoKit が作った文と，その古典の点(CandidateArbiter.generatedScore．罰を足す前)
        struct ArbiterGenerated {
            var candidate: HajimeDomain.Candidate
            var score: Double
        }

        var reading: String
        var current: HajimeDomain.Candidate
        var stage: Stage
        /// 合議の番号と，別のモデルの変換を進めた歩の数(FusionInference.Key)
        var id: Int
        var generationSteps = 0
        /// 一緒に比べる候補(converting で求めた，メインのモデルの文)
        var compared: [HajimeDomain.Candidate] = []
        /// 仲裁役で nihongoKit が作った文の表記(古典の上位の候補と同じでも入れる．ArbiterReport 用)
        var arbiterGeneratedText: String?
        /// 始めたときに読み込んでいた別のモデル(ConversionModelSlot.generation)．替わったら始め直す
        var generation: Int
    }

    private var fusionJob: FusionJob?
    private var nextFusionJob = 0
    /// AI を使わない変換の点差が開いていて，AI に尋ねずに決めた読みか
    private func isSettled(_ reading: String) -> Bool { cache[reading]?.isSettled == true }

    /// AI に尋ねる前に，AI を使わない変換だけで決められるかを確かめる変換．確かめないときは nil
    private func settling(committedText: String) -> SettlingQuestion? {
        guard let margin = engine.effectiveSettlingMargin, engine.usesZenzai, engine.typingZenzai == nil else { return nil }
        let learned = LearnedScores()
        var options = engine.options(leftContext: leftContext, usesZenzai: false, rescores: true, committedText: committedText, learned: learned)
        if learningSuspended { options.learningType = .nothing }
        return SettlingQuestion(options: options, learned: learned, session: typingSessionID, margin: margin)
    }

    /// 裏で動いている合議の推論
    private var fusionInference: FusionInference?
    /// 合議の推論が終わるまで待つか(continueFusion だけが待たない)
    private var waitsForInference = true
    /// 求めている合議の結果で，第 1 候補を替えないか(prepareFusion の keepingFirst)
    private var keepsFusionFirst = false

    /// 読み全体を別のモデルでも変換し，読みにそろえてから，今の第 1 候補(Zenzai)と比べる．
    /// 2 つのモデルの点数(FirstCandidateArbitration)で上回れば第 1 候補に，そうでなければ 2 番目に重ねる
    func prepareFusion(for reading: String, keepingFirst: Bool) {
        let other = engine.otherModel
        // AI を使わずに第 1 候補を決めた読みでは，待たない．2 番目から後ろは，打鍵の合間に求め終えていれば使う
        guard other != nil || selectsWithoutOtherModel, !isSettled(reading) else { return }
        keepsFusionFirst = keepingFirst
        defer { keepsFusionFirst = false }
        // 第 1 候補が決まったら待たない．残りは，打鍵の合間に求める
        while earlyFusions[reading] == nil, !advanceRecordingCost(reading, other: other) {}
    }

    /// 打鍵の合間に，合議を 1 歩(推論 1 回か，読みにそろえる 1 回か，採点 1 回)進める．結果を覚え終えたら(重ねるものが無いときも) true
    func advanceFusion(for reading: String) -> Bool {
        let other = engine.otherModel
        guard other != nil || selectsWithoutOtherModel else { return true }
        return advanceRecordingCost(reading, other: other)
    }

    /// 別のモデルを使わずに第 1 候補を選び直せるか(点数を足して選ぶか，Zenzai を使わない変換の仲裁役)
    var selectsWithoutOtherModel: Bool { engine.selectsWithoutOtherModel || engine.arbitrates }

    var canFuse: Bool { engine.arbitrates || (engine.usesZenzai && (engine.otherModelSlot.resolvedName != nil || engine.selectsWithoutOtherModel)) }

    func continueFusion(for reading: String) -> FusionProgress {
        // 評価の道具で結果を待つときも，アプリと同じに裏で求める(結果は変わらない)
        // 比べるのは Zenzai の変換なので，届くまで待つ
        guard cache[reading] != nil || !keepsWaitingForZenzai(reading) || prefetchCandidates(for: reading) else { return .waiting }
        waitsForInference = false
        defer { waitsForInference = true }
        // 仲裁役は別のモデルを使わない
        if engine.arbitrates { return stepFusion(for: reading, using: nil) }
        switch engine.readyOtherModel() {
        case .unavailable: return engine.selectsWithoutOtherModel ? stepFusion(for: reading, using: nil) : .finished
        case .loading: return .waiting
        case .ready(let other): return stepFusion(for: reading, using: other)
        }
    }

    private func stepFusion(for reading: String, using other: (any ConversionModel)?) -> FusionProgress {
        guard !advanceFusion(for: reading, using: other) else { return .finished }
        return fusionInference == nil ? .advanced : .waiting
    }

    /// 推論 1 回を裏で動かす．終わっていれば結果を返し，まだなら nil．待つとき(waitsForInference)は終わるまで待つ
    private func infer(_ kind: FusionInference.Key.Kind, _ work: @escaping @Sendable () -> FusionInference.Output) -> FusionInference.Output? {
        guard let job = runningFusionJob else { return nil }
        let key = FusionInference.Key(job: job, kind: kind)
        let inference: FusionInference
        if let running = fusionInference, running.key == key {
            inference = running
        } else {
            inference = FusionInference(key: key)
            fusionInference = inference
            engine.fusionQueue.async { inference.finish(work()) }
        }
        if waitsForInference {
            engine.converterGate.waitForBackground {
                inference.wait()
                // 推論に渡したモデルを手放すまで待つ(設定を替えたときにすぐ解放できるように)
                engine.fusionQueue.sync {}
            }
        }
        guard let output = inference.output else { return nil }
        fusionInference = nil
        // 途中でやめさせられた推論は，次に呼ばれたとき(待つときは今)求め直す
        if case .interrupted = output { return waitsForInference ? infer(kind, work) : nil }
        return output
    }

    /// 進めている合議で，メインのモデルが付けた点(読みと文ごと)
    private var mainScores: (job: Int?, values: [String: Double?]) = (nil, [:])
    /// 進めている合議の番号(advanceFusion の中だけ)
    private var runningFusionJob: Int?

    private func advanceRecordingCost(_ reading: String, other: (any ConversionModel)?) -> Bool {
        guard !reading.isEmpty, fusionCache[reading] == nil else { return true }
        let started = ContinuousClock.now
        defer { engine.recordFusionStepCost(ContinuousClock.now - started) }
        return advanceFusion(for: reading, using: other)
    }

    /// other が nil なら，別のモデルの変換を求めずに，Zenzai・言語モデル・探索の点数を足して選ぶ
    private func advanceFusion(for reading: String, using other: (any ConversionModel)?) -> Bool {
        guard !reading.isEmpty, fusionCache[reading] == nil else { return true }
        guard var job = fusionJob, job.reading == reading, job.generation == engine.otherModelSlot.generation else {
            fusionJob = startFusion(reading, other: other)
            return fusionJob == nil
        }
        let left = leftContext ?? ""
        runningFusionJob = job.id
        defer { runningFusionJob = nil }
        switch job.stage {
        case .generating(let before):
            guard let other else { return finishFusion(reading, .empty(.failed)) }
            let box = ConversionModelBox(model: other)
            guard case .progress(let progress)? = infer(.generating(step: job.generationSteps), {
                var progress = before
                box.model.advance(&progress)
                return .progress(progress)
            }) else { return false }
            job.generationSteps += 1
            switch progress.state {
            case .running:
                job.stage = .generating(progress)
            case .finished(let text?):
                job.stage = .aligning(text)
            case .finished(nil), .failed:
                return finishFusion(reading, .empty(.failed))
            }
        case .aligning(let text):
            let aligned = align(text, reading: reading)
            if let table = engine.combinedSelectionTable {
                // 点数を足して選ぶときは，読みにそろえられなくても，同じ表記でも，言語モデルを使わない変換の候補と比べる
                job.stage = .selecting(selectionJob(reading, current: job.current, challenger: aligned, comparing: job.compared), challenger: aligned, table: table)
                break
            }
            guard let challenger = aligned else {
                return finishFusion(reading, .empty(.unaligned))
            }
            guard challenger.text != job.current.text else {
                return finishFusion(reading, .empty(.agreed))
            }
            job.stage = .scoringMain(challenger)
        case .scoringMain(let challenger):
            let texts = [job.current.text, challenger.text]
            // 比べる 2 つの表記は必ず採点する．打鍵の合間の採点の上限(時間で増減する)ではなく，合議の上限を使う
            guard let main = zenzaiLogProbabilities(of: texts, reading: reading, leftContext: left) else { return false }
            job.stage = .scoringOther(challenger, main: main)
        case .scoringOther(let challenger, let main):
            guard let other else { return finishFusion(reading, .empty(.failed)) }
            let texts = [job.current.text, challenger.text]
            guard let byOther = otherLogProbabilities(of: texts, other: other, reading: reading, leftContext: left) else { return false }
            var first = false
            var margin: Double?
            if let currentByMain = main[0], let challengerByMain = main[1], let currentByOther = byOther[0], let challengerByOther = byOther[1] {
                let scores = FirstCandidateArbitration.Scores(currentByMain: currentByMain, challengerByMain: challengerByMain,
                                                              currentByOther: currentByOther, challengerByOther: challengerByOther)
                first = !keepsFusionFirst
                    && FirstCandidateArbitration.prefersChallenger(scores, weight: DefaultSettings.fusionOtherModelWeight, margin: DefaultSettings.fusionMargin)
                margin = FirstCandidateArbitration.margin(scores, weight: DefaultSettings.fusionOtherModelWeight)
            }
            let outcome = FusionOutcome.differs(challenger: challenger, current: job.current, adopted: first, margin: margin)
            return finishFusion(reading, Fusion(candidate: challenger, first: first, outcome: outcome))
        case .selecting(var selection, let challenger, let table):
            let weights = engine.selectionWeights(usesOtherModel: other != nil)
            guard let result = selection.advance(selectionSources(reading, other: other, table: table), weights: weights.base, learnedWeights: weights.learned,
                                                 searchCount: engine.combinedSelectionSearchCount, promotionMargin: engine.notationPromotionMargin) else {
                job.stage = .selecting(selection, challenger: challenger, table: table)
                if let first = selection.decidedFirst, !keepsFusionFirst, earlyFusions[reading] == nil {
                    if ZenzaiTrace.isEnabled, decidedFirsts[reading] == nil { ZenzaiTrace.note("decided \(reading.count) current=\(job.current.text) first=\(first.text)") }
                    decidedFirsts[reading] = first
                }
                break
            }
            return finishFusion(reading, selectedFusion(result, current: job.current, challenger: challenger, shownFirst: decidedFirsts[reading], mixedFirst: mixedFirsts[reading],
                                                        keepingCurrent: isSettled(reading) || earlyFusions[reading] != nil))
        case .converting(let table):
            guard case .candidates(let found, _)? = infer(.converting, conversionQuestion(for: reading)) else { return false }
            // 変換器は，文全体の候補のよいものを先頭に返す
            job.compared = found.first { Self.readingCount($0.composingCount, readingLength: reading.count) == reading.count }
                .map { [register(Self.rewritten($0, memo: rewriteMemo, startsSentence: startsSentence) ?? $0, readingLength: reading.count)] } ?? []
            job.stage = screeningStage(reading, current: job.current, comparing: job.compared, table: table)
        case .screening(var selection, let table):
            let weights = engine.selectionWeights(usesOtherModel: false)
            guard let result = selection.advance(selectionSources(reading, other: nil, table: table), weights: weights.base, learnedWeights: weights.learned,
                                                 searchCount: engine.combinedSelectionSearchCount, promotionMargin: engine.notationPromotionMargin) else {
                job.stage = .screening(selection, table: table)
                break
            }
            let isSure = engine.effectiveOtherModelMargin.flatMap { margin in result.margin.map { $0 > margin } } ?? false
            let screened = selectedFusion(result, current: job.current, challenger: nil, shownFirst: decidedFirsts[reading], mixedFirst: mixedFirsts[reading],
                                          keepingCurrent: isSettled(reading))
            guard let other else { return finishFusion(reading, screened) }
            if isSettled(reading) || (isSure && reading.count < DefaultSettings.otherModelLongReading), let first = screened.ranking.first {
                earlyFusions[reading] = screened
                decidedFirsts[reading] = first
            }
            guard let stage = generatingStage(reading, current: job.current, other: other) else { return finishFusion(reading, .empty(.failed)) }
            job.stage = stage
        case .arbiterGenerating(let listed):
            guard case .candidates(let found, _)? = infer(.arbiterGenerating, arbiterGenerationQuestion(for: reading)) else { return false }
            // 変換器は，文全体の候補のよいもの(Zenzai の変換ではモデルが作った文)を先頭に返す
            let generated = found.first { Self.readingCount($0.composingCount, readingLength: reading.count) == reading.count }
                .map { register(Self.rewritten($0, memo: rewriteMemo, startsSentence: startsSentence) ?? $0, readingLength: reading.count) }
            job.arbiterGeneratedText = generated?.text
            // 古典の上位の候補にある文なら足さない
            if let generated, !listed.contains(where: { $0.text == generated.text }) {
                job.stage = .arbiterAligning(listed, generated: generated)
            } else {
                job.stage = .arbitrating(listed, generated: nil)
            }
        case .arbiterAligning(let listed, let generated):
            guard let aligned = arbiterAlignedScores(of: [listed[0].text, generated.text], reading: reading) else { return false }
            let score = CandidateArbiter.generatedScore(topScore: listed[0].score, topAligned: aligned[0], aligned: aligned[1])
            job.stage = .arbitrating(listed, generated: score.map { FusionJob.ArbiterGenerated(candidate: generated, score: $0) })
        case .arbitrating(let listed, let generated):
            let compared = listed + (generated.map { [$0.candidate] } ?? [])
            guard let scores = arbiterLogProbabilities(of: compared.map(\.text), reading: reading) else { return false }
            // 1 番を採点できなければ，古典の 1 番のまま
            let index = scores.first.flatMap({ $0 }) == nil ? 0
                : engine.candidateArbiter.choice(readingLength: reading.count, scores: listed.map(\.score),
                                                 generatedScores: generated.map { [$0.score] } ?? [], logProbabilities: scores)
            recordArbiter(reading, listed: listed, models: scores, generated: generated, job: job, choice: index)
            guard scores.first.flatMap({ $0 }) != nil else { return finishFusion(reading, .empty(.failed)) }
            guard index != 0 else { return finishFusion(reading, .empty(.agreed)) }
            // 選んだ候補を一覧の先頭に出す(ほかの順は変えない)．見えている文を替えない Space では 2 番目に置く
            let chosen = compared[index], first = !keepsFusionFirst
            return finishFusion(reading, Fusion(candidate: chosen, first: first, outcome: .differs(challenger: chosen, current: job.current, adopted: first, margin: nil)))
        }
        fusionJob = job
        return false
    }

    /// 仲裁役で比べる，古典エンジンの読み全体の候補(一覧と同じ順．同じ表記は 1 つ)．上から CandidateArbiter.candidateCount 個
    private func arbiterCandidates(for reading: String) -> [HajimeDomain.Candidate] {
        var seen = Set<String>()
        let listed = keepingLearnedFirst(request(reading)?.all ?? [], reading: reading)
        return Array(listed.filter { $0.readingCount == reading.count && seen.insert($0.text).inserted }.prefix(engine.candidateArbiter.candidateCount))
    }

    /// 仲裁役の採点．nihongoKit の log P(表記, 出力の終わり | 読み, 左の文脈) を，検証木で 1 回の推論にまとめて裏で求める．
    /// 比べる候補はどれも採点する(上限は DefaultSettings.arbiterTreeTokenLimit)．
    /// 左の文脈は，入力位置の前の文字と，この入力で先に確定した文字．求めている途中なら nil
    private func arbiterLogProbabilities(of texts: [String], reading: String) -> [Double?]? {
        let left = (leftContext ?? "") + committedText
        guard let options = engine.arbiterOptions(leftContext: left.isEmpty ? nil : left) else { return texts.map { _ in nil } }
        let gate = engine.converterGate
        let session = scoringSessionID
        let output = infer(.arbitrating(texts)) {
            let result = gate.infer { converter in
                try? converter.withSession(session) {
                    converter.experimentalScoreCandidates(texts, convertTarget: reading, options: options, maximumTreeTokens: DefaultSettings.arbiterTreeTokenLimit,
                                                          maximumCandidates: texts.count)
                }
            }
            guard let result else { return .interrupted }
            return .scores(result?.scores.map { $0.map(Double.init) } ?? texts.map { _ in nil })
        }
        guard case .scores(let scores)? = output else { return nil }
        return scores
    }

    /// 点数を足して並べる手順．第 1 候補が文を終われない形(早く寝)なら，終わりを終助詞にした文(早くね)も比べる．合議の前の選び直しと同じ候補にする
    private func selectionJob(_ reading: String, current: HajimeDomain.Candidate, challenger: HajimeDomain.Candidate?,
                              comparing: [HajimeDomain.Candidate]) -> CombinedSelectionJob {
        let ending = engine.sentenceEndProbability > 0 ? candidateEndingAsSentence(current, among: cache[reading]?.all ?? [], reading: reading) : nil
        return CombinedSelectionJob(current: current, challenger: challenger, endings: (ending.map { [$0] } ?? []) + comparing)
    }

    /// 別のモデルに尋ねる前の並べ方で始める
    private func screeningStage(_ reading: String, current: HajimeDomain.Candidate, comparing: [HajimeDomain.Candidate] = [], table: CharacterNGramModel) -> FusionJob.Stage {
        .screening(selectionJob(reading, current: current, challenger: nil, comparing: comparing), table: table)
    }

    private func generatingStage(_ reading: String, current: HajimeDomain.Candidate, other: any ConversionModel) -> FusionJob.Stage? {
        // 2 つのモデルの文は多くが同じか一部だけ違うので，今の第 1 候補を出力の見込みに渡し，まとめて確かめる(出力は変わらない)
        other.beginConversion(reading: reading, leftContext: leftContext ?? "", draft: current.text).map { .generating($0) }
    }

    /// 点数を足して並べた結果を，合議の結果にする．今の第 1 候補を採点できなかったときは並びを使わず，第 1 候補を替えない
    /// - Parameter keepingCurrent: 早く決めた第 1 候補か．替えずに，2 番目から後ろだけを並べる
    private func selectedFusion(_ result: CombinedSelectionJob.Outcome, current: HajimeDomain.Candidate, challenger: HajimeDomain.Candidate?,
                                shownFirst: HajimeDomain.Candidate?, mixedFirst: HajimeDomain.Candidate?, keepingCurrent: Bool) -> Fusion {
        var ranking = result.ranking.contains { $0.text == current.text } ? result.ranking : []
        // 見えている第 1 候補(決まったものがあればそれ)を保つ
        let shown = shownFirst?.text ?? mixedFirst?.text ?? current.text
        if keepsFusionFirst || keepingCurrent, let index = ranking.firstIndex(where: { $0.text == shown }) {
            ranking.insert(ranking.remove(at: index), at: 0)
        }
        guard let challenger else { return Fusion(candidate: nil, first: false, outcome: .unaligned, ranking: ranking, report: result.report) }
        guard challenger.text != current.text else { return Fusion(candidate: nil, first: false, outcome: .agreed, ranking: ranking, report: result.report) }
        // 読み直しに渡す点数の差は，今までの合議と同じ求め方(2 つのモデルの点数)にする
        let margin = result.arbitration.flatMap { FirstCandidateArbitration.margin($0, weight: DefaultSettings.fusionOtherModelWeight) }
        let adopted = ranking.first?.text == challenger.text
        return Fusion(candidate: challenger, first: adopted, outcome: .differs(challenger: challenger, current: current, adopted: adopted, margin: margin),
                      ranking: ranking, report: result.report)
    }

    /// 点数を足して選ぶときの，候補と点数の求め方(CombinedSelectionJob)．選ぶ手順は変換器の型を使わない．
    /// モデルは「文と読みを渡すと対数確率が返る口」(SentenceScoring)で渡し，変換器を通す呼び方はその後ろに隠す(SentenceScorers.swift)
    private func selectionSources(_ reading: String, other: (any ConversionModel)?, table: CharacterNGramModel) -> CombinedSelectionJob.Sources {
        let left = leftContext ?? ""
        // 言語モデルに渡す前の文字は，文の変換の再ランキング(AzooKeyConverterEngine.options)と同じにする
        // 使うモデルの数は重みの数で決まる(CombinedSelectionJob)．モデルを替えたり減らしたりするときは，この並びと重みを替える
        var models: [any SentenceScoring] = [ZenzaiSentenceScorer(session: self)]
        if let other { models.append(ConversionModelScorer(session: self, other: other)) }
        return CombinedSelectionJob.Sources(reading: reading, leftContext: left, searchCandidates: { [self] in searchSentences(for: reading) },
                                            models: models,
                                            table: table, tableContext: left + committedText,
                                            preference: { [self] candidate in preferenceProvider?(candidate, reading) ?? 0 },
                                            readingShare: { [self] candidate in readingShare(of: candidate, reading: reading) }, endProbability: engine.sentenceEndProbability)
    }

    /// 言語モデルを使わない変換(文の変換と同じ再ランキング)の，文全体の候補と値(値の高い順)．
    /// 打っているあいだに同じ問いで求めた変換(Zenzai が遅い環境で先に見せる変換)があれば使う．無ければ，採点用のセッションで裏で求める
    /// (ライブ変換の状態を変えず，メインスレッドも塞がない)．求めている途中なら nil
    private func searchSentences(for reading: String) -> [CombinedSelectionJob.Searched]? {
        let results: [KanaKanjiConverterModule.Candidate]
        let learned: LearnedScores
        if committedText.isEmpty, engine.typingZenzai == nil, let typed = cache[Self.typingCacheKey(reading)] {
            results = typed.leading
            learned = typed.learned
        } else {
            let question = searchQuestion(for: reading)
            guard case .candidates(let found, let scores)? = infer(.searching, question) else { return nil }
            results = found
            learned = scores
        }
        // 変換器は，文全体の候補の上位を先頭に返す．そのあとに続く文節や語の候補は値の目盛りが違うので使わない
        return results.prefix(engine.combinedSelectionSearchCount)
            .filter { Self.readingCount($0.composingCount, readingLength: reading.count) == reading.count }
            .sorted { $0.value > $1.value }
            .map { .init(candidate: register(Self.rewritten($0, memo: rewriteMemo, startsSentence: startsSentence) ?? $0, readingLength: reading.count), value: Double($0.value), learned: learned[$0.text]) }
    }

    private func searchQuestion(for reading: String) -> @Sendable () -> FusionInference.Output {
        var composing = ComposingText()
        composing.insertAtCursorPosition(reading, inputStyle: .direct)
        let learned = LearnedScores()
        var options = engine.options(leftContext: leftContext, usesZenzai: false, rescores: true, committedText: committedText, learned: learned)
        if learningSuspended { options.learningType = .nothing }
        let gate = engine.converterGate
        let session = scoringSessionID
        return { [composing, options] in
            let found: [KanaKanjiConverterModule.Candidate] = gate.use { converter in
                try? converter.withSession(session) {
                    converter.stopComposition()
                    defer { converter.stopComposition() }
                    return converter.requestCandidates(composing, options: options).mainResults
                }
            } ?? []
            return .candidates(found, learned: learned)
        }
    }

    /// 仲裁役で比べる文を nihongoKit で作る問い．Zenzai の変換(conversionQuestion)と同じ求め方で，モデルだけを nihongoKit にする
    private func arbiterGenerationQuestion(for reading: String) -> @Sendable () -> FusionInference.Output {
        var composing = ComposingText()
        composing.insertAtCursorPosition(reading, inputStyle: .direct)
        let learned = LearnedScores()
        guard var options = engine.arbiterGenerationOptions(leftContext: leftContext, committedText: committedText, learned: learned) else {
            return { .candidates([], learned: learned) }
        }
        if learningSuspended { options.learningType = .nothing }
        let gate = engine.converterGate
        let session = scoringSessionID
        return { [composing, options] in
            let found: [KanaKanjiConverterModule.Candidate]?? = gate.infer { converter in
                try? converter.withSession(session) {
                    converter.stopComposition()
                    defer { converter.stopComposition() }
                    return converter.requestCandidates(composing, options: options).mainResults
                }
            }
            guard let found else { return .interrupted }
            return .candidates(found ?? [], learned: learned)
        }
    }

    /// 表記を辞書の語の並びで読みにそろえたときの道の点(alignedScore と同じ)を，軽い変換器で裏で求める．そろえられなければその表記は nil．
    /// 求めている途中なら nil
    private func arbiterAlignedScores(of texts: [String], reading: String) -> [Double?]? {
        let options = segmentationOptions
        let gate = engine.plausibilityGate
        let session = lightSessionID
        let output = infer(.arbiterAligning(texts)) {
            let scores: [Double?] = gate.use { converter in
                texts.map { text in
                    let aligned = try? converter.withSession(session) {
                        converter.stopComposition()
                        defer { converter.stopComposition() }
                        return converter.experimentalAlignText(text, reading: reading, options: options)
                    }
                    return (aligned ?? nil).map { Double($0.value) }
                }
            }
            return .scores(scores)
        }
        guard case .scores(let scores)? = output else { return nil }
        return scores
    }

    /// メインのモデル(Zenzai)の変換を，採点用のセッションで求める問い(ライブ変換の状態を変えない)
    private func conversionQuestion(for reading: String) -> @Sendable () -> FusionInference.Output {
        var composing = ComposingText()
        composing.insertAtCursorPosition(reading, inputStyle: .direct)
        let learned = LearnedScores()
        var options = engine.options(leftContext: leftContext, usesZenzai: true, rescores: true, committedText: committedText, learned: learned)
        if learningSuspended { options.learningType = .nothing }
        let gate = engine.converterGate
        let session = scoringSessionID
        return { [composing, options] in
            let found: [KanaKanjiConverterModule.Candidate]?? = gate.infer { converter in
                try? converter.withSession(session) {
                    converter.stopComposition()
                    defer { converter.stopComposition() }
                    return converter.requestCandidates(composing, options: options).mainResults
                }
            }
            guard let found else { return .interrupted }
            return .candidates(found ?? [], learned: learned)
        }
    }

    /// メインのモデル(Zenzai)の対数確率を，検証木で 1 回の推論にまとめて求める(ZenzaiSentenceScorer の中身)．
    /// 裏で求めている途中なら nil
    ///
    /// 点は，まとめて採点する文の組が変わると 0.1 ほど揺れるが，別のモデルに尋ねる前に採点した文(点差が DefaultSettings.screeningGap 以上の読み)の点は，
    /// 使い回して採点を増やさない
    func zenzaiLogProbabilities(of texts: [String], reading: String, leftContext left: String) -> [Double?]? {
        if mainScores.job != runningFusionJob { mainScores = (runningFusionJob, [:]) }
        let missing = texts.filter { mainScores.values[reading + "\n" + $0] == nil }
        if !missing.isEmpty {
            guard let scores = inferZenzaiLogProbabilities(of: missing, reading: reading, leftContext: left) else { return nil }
            for (text, score) in zip(missing, scores) { mainScores.values[reading + "\n" + text] = .some(score) }
        }
        return texts.map { mainScores.values[reading + "\n" + $0] ?? nil }
    }

    private func inferZenzaiLogProbabilities(of texts: [String], reading: String, leftContext left: String) -> [Double?]? {
        let options = engine.options(leftContext: left.isEmpty ? nil : left)
        let gate = engine.converterGate
        let session = scoringSessionID
        let output = infer(.scoringMain(texts)) {
            let result = gate.infer { converter in
                try? converter.withSession(session) {
                    converter.experimentalScoreCandidates(texts, convertTarget: reading, options: options,
                                                          maximumTreeTokens: DefaultSettings.fusionScoringTokenLimit, maximumCandidates: texts.count)
                }
            }
            guard let result else { return .interrupted }
            return .scores(result?.scores.map { $0.map(Double.init) } ?? texts.map { _ in nil })
        }
        guard case .scores(let scores)? = output else { return nil }
        return scores
    }

    /// 別のモデルの対数確率(ConversionModelScorer の中身)．裏で求めている途中なら nil
    func otherLogProbabilities(of texts: [String], other: any ConversionModel, reading: String, leftContext left: String) -> [Double?]? {
        let model = ConversionModelBox(model: other)
        let output = infer(.scoringOther(texts)) {
            .scores(model.model.logProbabilities(of: texts, reading: reading, leftContext: left))
        }
        guard case .scores(let scores)? = output else { return nil }
        return scores
    }

    /// 合議を始める．今の第 1 候補(Space と同じ問い)を求め，別のモデルのプロンプトを作る．始められなければ結果なしで終える
    private func startFusion(_ reading: String, other: (any ConversionModel)?) -> FusionJob? {
        let wasTyping = typing
        typing = false
        defer { typing = wasTyping }
        if engine.arbitrates { return startArbitration(reading) }
        guard let current = request(reading)?.all.first(where: { $0.readingCount == reading.count }),
              let stage = firstStage(reading, current: current, other: other) else {
            _ = finishFusion(reading, .empty(.failed))
            return nil
        }
        nextFusionJob += 1
        return FusionJob(reading: reading, current: current, stage: stage, id: nextFusionJob, generation: engine.otherModelSlot.generation)
    }

    /// 仲裁役を始める．選び直す条件に当たらなければ(古典の点差が開いているときなど)，推論せずに古典の 1 番のままで終える
    private func startArbitration(_ reading: String) -> FusionJob? {
        let listed = arbiterCandidates(for: reading)
        guard let current = listed.first, engine.candidateArbiter.calls(readingLength: reading.count, scores: listed.map(\.score)) else {
            recordArbiter(reading, listed: listed, models: [], generated: nil, job: nil, choice: 0)
            _ = finishFusion(reading, .empty(listed.isEmpty ? .failed : .agreed))
            return nil
        }
        nextFusionJob += 1
        let generates = engine.candidateArbiter.generates(readingLength: reading.count, scores: listed.map(\.score))
        let stage: FusionJob.Stage = generates ? .arbiterGenerating(listed) : .arbitrating(listed, generated: nil)
        return FusionJob(reading: reading, current: current, stage: stage, id: nextFusionJob, generation: engine.otherModelSlot.generation)
    }

    private func firstStage(_ reading: String, current: HajimeDomain.Candidate, other: (any ConversionModel)?) -> FusionJob.Stage? {
        if isSettled(reading) { return engine.combinedSelectionTable.map { .converting(table: $0) } }
        let screens = engine.effectiveOtherModelMargin != nil && (cache[reading]?.gap ?? 0) >= DefaultSettings.screeningGap
        if let table = engine.combinedSelectionTable, other == nil || screens { return screeningStage(reading, current: current, table: table) }
        return other.flatMap { generatingStage(reading, current: current, other: $0) }
    }

    private func finishFusion(_ reading: String, _ found: Fusion) -> Bool {
        // 別のモデルの文を求められなかったら，早く決めたときの並びを残す
        let fusion = found.ranking.isEmpty ? earlyFusions[reading] ?? found : found
        fusionCache[reading] = fusion
        if ZenzaiTrace.isEnabled {
            ZenzaiTrace.note("fused \(reading.count) " + fusion.report.map { "\($0.text):\($0.models.map { $0 ?? .nan }):\($0.table):\($0.search ?? .nan):\($0.total ?? .nan)" }.joined(separator: " | "))
        }
        fusionJob = nil
        return true
    }

    /// 表記を読みにそろえられるか(評価の道具が，合議で別のモデルの候補が落ちた理由を調べるのに使う)．そろえた表記を返す
    func alignedText(_ text: String, reading: String) -> String? {
        align(text, reading: reading)?.text
    }

    func hasDecidedFirst(for reading: String) -> Bool {
        fusionCache[reading] != nil || decidedFirsts[reading] != nil || isSettled(reading)
    }

    /// 仲裁役で比べた候補と点数を残す(engine.recordsArbiterReports のときだけ)．listed は古典の上位の候補(そろえる前の点)，
    /// models は比べた並び(上位の候補のあとに作った文)のモデルの対数確率(採点しなかったときは空)
    private func recordArbiter(_ reading: String, listed: [HajimeDomain.Candidate], models: [Double?], generated: FusionJob.ArbiterGenerated?,
                               job: FusionJob?, choice: Int) {
        guard engine.recordsArbiterReports else { return }
        let ordered = CandidateArbiter.monotone(listed.map(\.score))
        let scored = listed.indices.map { index in
            ArbiterReport.Scored(text: listed[index].text, score: ordered[index], model: models.indices.contains(index) ? models[index] : nil)
        }
        let generatedModel = models.indices.contains(listed.count) ? models[listed.count] : nil
        let made = generated.map { ArbiterReport.Scored(text: $0.candidate.text, score: $0.score, model: generatedModel) }
        let tried = job != nil && engine.candidateArbiter.generates(readingLength: reading.count, scores: listed.map(\.score))
        arbiterReports[reading] = ArbiterReport(called: job != nil, listed: scored, generationTried: tried, generatedText: job?.arbiterGeneratedText,
                                                generated: made, choice: choice)
    }

    func arbiterReport(for reading: String) -> ArbiterReport? {
        arbiterReports[reading]
    }

    func hasFusion(for reading: String) -> Bool {
        fusionCache[reading] != nil
    }

    func fusionOutcome(for reading: String) -> FusionOutcome? {
        fusionCache[reading]?.outcome
    }

    func fusionRanking(for reading: String) -> [HajimeDomain.Candidate] {
        (fusionCache[reading] ?? earlyFusions[reading])?.ranking ?? []
    }

    func combinedSelectionReport(for reading: String) -> [CombinedSelectionReport] {
        (fusionCache[reading] ?? earlyFusions[reading])?.report ?? []
    }

    var prefersPrecomputedFusion: Bool { engine.prefersPrecomputedFusion }

    /// 別のモデルの表記を，辞書の語の読みで読み全体を作れるかで確かめ(読みにそろえる)，作れればエンジンの候補にする．
    /// 別のモデルは NFKC の表記を出すので，そのままで作れないときは，読みにある全角の記号を全角に戻して試す
    private func align(_ text: String, reading: String) -> HajimeDomain.Candidate? {
        var options = engine.options(leftContext: nil, usesZenzai: false)
        options.typoCorrectionMode = .disabled
        if learningSuspended { options.learningType = .nothing }
        for attempt in Self.alignmentAttempts(text, reading: reading) {
            let aligned = engine.withSession(scoringSessionID) { converter in
                converter.experimentalAlignText(attempt, reading: reading, options: options)
            } ?? nil
            if let aligned { return register(Self.rewritten(aligned, memo: rewriteMemo, startsSentence: startsSentence) ?? aligned, readingLength: reading.count) }
        }
        return nil
    }

    /// 読みにそろえるときに試す表記．そのままの表記と，読みにある全角の記号(「（」「？」など)に当たる半角の記号を全角に戻した表記
    static func alignmentAttempts(_ text: String, reading: String) -> [String] {
        let fullWidth = Set(reading.unicodeScalars.filter { (0xFF01 ... 0xFF5E).contains($0.value) })
        guard !fullWidth.isEmpty else { return [text] }
        var scalars = String.UnicodeScalarView()
        for scalar in text.unicodeScalars {
            if (0x21 ... 0x7E).contains(scalar.value), let wide = Unicode.Scalar(scalar.value + 0xFEE0), fullWidth.contains(wide) {
                scalars.append(wide)
            } else {
                scalars.append(scalar)
            }
        }
        let restored = String(scalars)
        return restored == text ? [text] : [text, restored]
    }

    /// 点数を覚えるキー．読み・前後の文字・表記を，読みや表記に出ない文字でつなぐ
    private static func scoreKey(_ texts: [String], reading: String, before: String, after: String) -> String {
        ([reading, before, after] + texts).joined(separator: "\u{0}")
    }

    /// 左の文脈を AI モデル(Zenzai と別のモデル)に読ませ，モデルの途中の値(KV)を残す．次の変換は，文脈の部分を計算し直さずに使う．
    /// 打鍵が止まっているときだけ動かす．確定してから contextWarmupDelay のあいだキーが来なければ始め，始めたあとにキーが来たら，
    /// 物理バッチの区切りの境目で止める．同じ文脈は 2 回読ませない
    func warmUp(leftContext text: String?) {
        guard engine.warmsLeftContext, engine.usesZenzai, let text, !text.isEmpty, text != warmedContext else { return }
        warmedContext = text
        let options = engine.options(leftContext: text)
        let gate = engine.converterGate
        // 確定の返事を待たせないよう，読み込んでいなければ裏で読み始め，仕事の中で読み終わるのを待つ
        var model: ConversionModelBox?
        var load: ConversionModelLoad?
        switch engine.readyOtherModel() {
        case .ready(let other): model = ConversionModelBox(model: other)
        case .loading(let loading): load = loading
        case .unavailable: break
        }
        let schedule = warmUpSchedule
        let ticket = schedule.begin { [model, load] in
            _ = gate.infer { converter in converter.experimentalPreloadLeftContext(options: options, shouldStop: { !schedule.isCurrent }) }
            (model ?? (try? load?.result()))?.model.preload(leftContext: text, shouldStop: { !schedule.isCurrent })
        }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + DefaultSettings.contextWarmupDelay) { [engine] in
            engine.fusionQueue.async { schedule.run(ticket) }
        }
    }

    /// 前もって読ませる文脈(同じものを続けて読ませないため)
    private var warmedContext: String?
    private let warmUpSchedule = WarmUpSchedule()

    /// 前もって読ませる仕事を，待たずに今すぐ済ませる(評価の道具が，打つ前に済ませた状態を作るのに使う)
    func settleWarmUp() {
        let schedule = warmUpSchedule
        engine.fusionQueue.sync { schedule.runPending() }
    }

    /// キーを打ちはじめた．まだ始まっていない前もって読ませる仕事はやめ，動いているものは境目で止める
    private func cancelWarmUp() {
        if warmUpSchedule.cancel() { warmedContext = nil }
    }

    func setLeftContext(_ text: String?) {
        warmedContext = nil
        guard text != leftContext else { return }
        leftContext = text
        forgetRefined()
        cache = [:]
        scoreCache = [:]
        fusionCache = [:]
        earlyFusions = [:]
        arbiterReports = [:]
        decidedFirsts = [:]
        mixedFirsts = [:]
        sentenceEndings = [:]
    }

    func didCommit(_ candidate: HajimeDomain.Candidate) {
        committedAnyInComposition = true
        forgetRefined()
        committedText += candidate.text
        guard case .engine(let id) = candidate.origin, let engineCandidate = engineCandidates[id] else {
            // つないだ候補は，元の語(エンジンの候補)を学ぶ
            learn(candidate.learnedParts.compactMap { part in
                if case .engine(let id) = part.origin { engineCandidates[id] } else { nil }
            })
            return
        }
        let learns = !learningSuspended
        // 確定の返事を，裏の推論がやめるのを待たせないよう，変換器の操作はあとでまとめて行う(次に変換器を使うときに，この順で行われる)
        let restore: (@Sendable (KanaKanjiConverter) -> Void)? = learns ? restoringLearningConfig() : nil
        let session = sessionID
        engine.converterGate.later { converter in
            restore?(converter)
            try? converter.withSession(session) {
                converter.setCompletedData(engineCandidate)
                if learns { converter.updateLearningData(engineCandidate) }
            }
        }
        if learns { committedInComposition.append(engineCandidate) }
        // 確定すると学習で順位が変わるので，同じ読みでも求め直す
        cache = [:]
    }

    func didCommitWithoutLearning(_ candidate: HajimeDomain.Candidate) {
        committedAnyInComposition = true
        forgetRefined()
        committedText += candidate.text
        guard case .engine(let id) = candidate.origin, let engineCandidate = engineCandidates[id] else { return }
        let session = sessionID
        engine.converterGate.later { converter in try? converter.withSession(session) { converter.setCompletedData(engineCandidate) } }
        cache = [:]
    }

    /// 候補をつないで 1 つの語にして学ばせる(語が 1 つだけの候補は，語ごと・文節のつながりの学習をせず，その語句だけを覚える)．
    /// 学ぶのは，次の入力が始まるか書き出すとき(AzooKeyConverterEngine.awaitPhrase)
    func learnPhrase(_ candidates: [HajimeDomain.Candidate], chosen: Bool) {
        guard !learningSuspended else { return }
        let elements = candidates.flatMap { candidate -> [DicdataElement] in
            if case .engine(let id) = candidate.origin { engineCandidates[id]?.data ?? [] } else { [] }
        }
        // 語の並びが候補の読みを覆わなければ(語を持たない候補が混じるとき)，一部だけを覚えないようにやめる
        let length = elements.reduce(0) { $0 + $1.ruby.count }
        guard let first = elements.first, let last = elements.last, length == candidates.reduce(0, { $0 + $1.readingCount }),
              length >= DefaultSettings.minimumLearnedPhraseLength else { return }
        let word = DicdataElement(word: elements.map(\.word).joined(), ruby: elements.map(\.ruby).joined(), lcid: first.lcid, rcid: last.rcid, mid: last.mid,
                                  value: elements.reduce(0) { $0 + $1.value() })
        let phrase = KanaKanjiConverterModule.Candidate(text: word.word, value: word.value(), composingCount: .surfaceCount(length), lastMid: last.mid, data: [word])
        engine.awaitPhrase(phrase, words: elements, chosen: chosen)
        committedInComposition.append(phrase)
        cache = [:]
    }

    func settleLastPhrase(erased: Bool) {
        guard let discarded = engine.settleLastPhrase(erased: erased) else { return }
        // 学ばなかった語句は，あとで最後の学習を取り消しても消さない(前に学んだ分を残す)
        lastCommitted.removeAll { $0.text == discarded.text && $0.data == discarded.data }
    }

    private func learn(_ parts: [KanaKanjiConverterModule.Candidate]) {
        guard !parts.isEmpty, !learningSuspended else { return }
        restoreLearningConfig()
        _ = engine.withSession(sessionID) { converter in parts.forEach(converter.updateLearningData) }
        committedInComposition.append(contentsOf: parts)
        cache = [:]
    }

    /// 学習の設定を戻す(AzooKeyConverterEngine.restoreLearningConfig)．表示の変換の状態を捨てないよう，採点用の変換器で行う
    private func restoreLearningConfig() {
        _ = engine.withSession(scoringSessionID) { converter in
            converter.stopComposition()
            defer { converter.stopComposition() }
            engine.restoreLearningConfig(converter)
        }
    }

    /// restoreLearningConfig と同じ操作を，あとで行う形で返す
    private func restoringLearningConfig() -> @Sendable (KanaKanjiConverter) -> Void {
        let session = scoringSessionID
        let restore = engine.restoringLearningConfig()
        return { converter in
            try? converter.withSession(session) {
                converter.stopComposition()
                defer { converter.stopComposition() }
                restore(converter)
            }
        }
    }

    func forget(_ candidate: HajimeDomain.Candidate) {
        guard case .engine(let id) = candidate.origin, let engineCandidate = engineCandidates[id] else { return }
        restoreLearningConfig()
        _ = engine.withSession(sessionID) { $0.forgetMemory(engineCandidate) }
        cache = [:]
    }

    func forget(_ candidate: HajimeDomain.Candidate, readingRange range: Range<Int>) {
        guard case .engine(let id) = candidate.origin, var engineCandidate = engineCandidates[id] else { return }
        restoreLearningConfig()
        // 読みの range に掛かる語だけを残す(語の読みはカタカナで，字の数はひらがなの読みと同じ)
        var start = 0
        engineCandidate.data = engineCandidate.data.filter { element in
            defer { start += element.ruby.count }
            return start < range.upperBound && start + element.ruby.count > range.lowerBound
        }
        guard !engineCandidate.data.isEmpty else { return }
        _ = engine.withSession(sessionID) { $0.forgetMemory(engineCandidate) }
        cache = [:]
    }

    func forgetLastCommit() -> Bool {
        guard !lastCommitted.isEmpty else { return false }
        // まだ学んでいない語句は，学ぶのをやめるだけにする(前に確定して学んだ分は消さない)
        settleLastPhrase(erased: true)
        let targets = lastCommitted
        lastCommitted = []
        _ = engine.withSession(sessionID) { converter in targets.forEach(converter.forgetMemory) }
        cache = [:]
        return true
    }

    func reopenLastCommit() {
        engineCandidates.merge(lastEngineCandidates) { current, _ in current }
    }

    func suspendLearningUntilEnd() {
        guard !learningSuspended else { return }
        learningSuspended = true
        forgetRefined()
        // 学習を使った結果を使い回さないよう，前の結果を捨てて一から変換する
        invalidateConversions()
    }

    /// 求めた変換を捨て，次は差分ではなく一から変換する．裏で求めている途中の結果も使わない
    private func invalidateConversions() {
        abandonBackground()
        generation += 1
        lookups.removeAll()
        cache = [:]
        failedPrefetches = []
        // 変換器の順番は待たない．次の変換の前に，頼んだ順に行われる(ConverterGate.later)
        let streams = streams
        streams.discardSoon()
        engine.converterGate.later { _ in streams.reset() }
        deferredReading = nil
    }

    /// 探索のデータが切り替わっていたら，前のデータで求めた結果を捨てる(前から使っている入力欄でも，次の変換から探索のデータを使う結果にする)
    private func dropResultsOfReplacedTables() {
        let current = engine.modelsRevision
        defer { seenModels = current }
        guard let seen = seenModels, seen != current else { return }
        invalidateConversions()
        dictionaryCache = [:]
        segmentCandidateCache = [:]
        segmentationCache = [:]
        scoreCache = [:]
        fusionCache = [:]
        earlyFusions = [:]
        arbiterReports = [:]
        decidedFirsts = [:]
        mixedFirsts = [:]
        sentenceEndings = [:]
    }

    /// 取り込んだ辞書の語が変わったら，前の結果は使えないので捨て，次は差分ではなく一から変換する
    func setAuxiliaryWords(_ words: [AuxiliaryWord]) {
        guard engine.setAuxiliaryWords(words) else { return }
        invalidateConversions()
        segmentCandidateCache = [:]
    }

    func endComposition() {
        abandonBackground()
        committedText = ""
        generation += 1
        lookups.removeAll()
        failedPrefetches = []
        plausibilityPending = []
        let streams = streams
        streams.discardSoon()
        engine.converterGate.later { _ in streams.reset() }
        deferredReading = nil
        learningSuspended = false
        // 学ばなかった入力(学習を使わない変換)も最後の確定にし，その前の入力の学習を取り消さないようにする
        if committedAnyInComposition { lastCommitted = committedInComposition }
        committedAnyInComposition = false
        committedInComposition = []
        // 候補の id は使い回さないので，前の入力の候補を残しても別の候補と取り違えない
        if !engineCandidates.isEmpty { lastEngineCandidates = engineCandidates }
        let sessions = [sessionID, scoringSessionID, typingSessionID, restSessionID]
        engine.converterGate.later { converter in
            for session in sessions { try? converter.withSession(session) { converter.stopComposition() } }
        }
        plausibilityCache = [:]
        predictionCache = [:]
        dictionaryCache = [:]
        segmentationCache = [:]
        segmentCandidateCache = [:]
        scoreCache = [:]
        fusionCache = [:]
        earlyFusions = [:]
        arbiterReports = [:]
        decidedFirsts = [:]
        mixedFirsts = [:]
        sentenceEndings = [:]
        engineCandidates = [:]
        cache = [:]
        forgetRefined()
    }

    private func request(_ reading: String) -> Result? {
        guard !reading.isEmpty else { return nil }
        dropResultsOfReplacedTables()
        // 併用のときは，打鍵が止まる前の表示を速いモデル(xsmall)で求める．
        // そうでなく Zenzai が遅い環境では，打鍵が止まる前の表示を Zenzai なしで求める．
        // どちらの結果も止まったときに求め直すので，止まったときの結果とは別のキーで覚える(止まったときの結果があればそれを使う)
        let usesTypingModel = typing && engine.typingZenzai != nil
        // ライブ変換の表示と候補一覧で同じ読みを続けて求めることが多いので，結果を使い回す
        if let cached = cache[reading] { return cached }
        let answersWithShown = !typing && !deferring && keepsWaitingForZenzai(reading)
        let skipsZenzai = (typing || answersWithShown) && !usesTypingModel && engine.usesZenzai && engine.skipsZenzaiWhileTyping
        // 打っている読みの Zenzai の変換がまだなら，裏で求め続け，ここでは見えている変換(Zenzai なし)で答える
        // (Space や，打鍵が止まったときの表示で待たせない．届いたら表示を出し直す)
        if isPreparing {
            // 下調べでは待たない．裏で求め始め，届いてから呼び直してもらう．裏で求められない読みは，今までどおり本番の中で求める
            if !prefetchCandidates(for: reading) { missedLookup = true }
            return cache[reading]
        }
        if answersWithShown { _ = prefetchCandidates(for: reading) }
        let key = skipsZenzai || usesTypingModel ? Self.typingCacheKey(reading) : reading
        if let cached = cache[key] { return cached }
        if deferring {
            // 打鍵の経路では待たない．裏で求め，届いたら表示を出し直す(arrivalObserver)
            requestInBackground(reading)
            return nil
        }
        // 裏で求めている途中なら終わるのを待ち，その結果があれば使う
        if !answersWithShown { settleBackground() }
        if let cached = cache[reading] ?? cache[key] { return cached }
        var composing = ComposingText()
        composing.insertAtCursorPosition(reading, inputStyle: .direct)
        let learned = LearnedScores()
        var options = engine.options(leftContext: leftContext, usesZenzai: !skipsZenzai, usesTypingModel: usesTypingModel, rescores: true,
                                     committedText: committedText, learned: learned)
        if learningSuspended { options.learningType = .nothing }
        // azooKey は前に求めた読みからの差分で変換を進める．前の読みの続きでない読み(文節ごとの残りの読みなど)を
        // そのまま渡すと前の結果が混ざる(「ひとだ」→「非とだ」)ので，続きでなければ状態を捨ててから求める
        let separatesTyping = skipsZenzai || usesTypingModel
        let started = ContinuousClock.now
        let streams = streams
        let ids = (typing: typingSessionID, sentence: sessionID, rest: restSessionID)
        var stream = ConversionStreams.Stream.sentence
        let settling = separatesTyping ? nil : settling(committedText: committedText)
        var isSettled = false
        var gap: Double?
        let result: ConversionResult? = engine.converterGate.use { converter in
            if let settling, let found = settling.answer(composing, reading: reading, converter: converter, streams: streams) {
                gap = found.gap
                if let known = found.gap, known > settling.margin {
                    isSettled = true
                    return found.result
                }
            }
            stream = streams.stream(for: reading, separatesTyping: separatesTyping)
            let continues = streams.last(stream).map(reading.hasPrefix) ?? false
            let session = switch stream {
            case .typing: ids.typing
            case .sentence: ids.sentence
            case .rest: ids.rest
            }
            let result = try? converter.withSession(session) {
                if !continues { converter.stopComposition() }
                return converter.requestCandidates(composing, options: options)
            }
            if result != nil { streams.setLast(reading, for: stream) }
            return result
        }
        guard let result else { return nil }
        if stream == .typing, !answersWithShown { deferredReading = reading }
        if stream != .typing, engine.usesZenzai, !isSettled { engine.recordZenzaiCost(ContinuousClock.now - started) }
        var value = makeResult(result, learned: isSettled ? settling?.learned ?? learned : learned, readingLength: reading.count)
        value.isSettled = isSettled
        value.gap = gap
        if separatesTyping { value = continuingRefined(value, reading: reading) }
        cache[key] = value
        return value
    }

    /// Zenzai が遅い環境で，打っている読み(裏で求めている最新の読み)の Zenzai の変換を，待たずに裏で求め続けるか
    private func keepsWaitingForZenzai(_ reading: String) -> Bool {
        engine.usesZenzai && engine.typingZenzai == nil && engine.skipsZenzaiWhileTyping && wanted.isLatest(reading) && !failedPrefetches.contains(reading)
    }

    /// 打鍵が止まる前に求めた表示(Zenzai なしか，併用のときの速いモデル)を覚えるキー(読みの前に読みには出ない文字を付ける)
    nonisolated static func typingCacheKey(_ reading: String) -> String {
        "\u{0}" + reading
    }

    private func register(_ candidate: KanaKanjiConverterModule.Candidate, readingLength: Int) -> HajimeDomain.Candidate {
        let id = nextID
        nextID += 1
        engineCandidates[id] = candidate
        var result = HajimeDomain.Candidate(
            text: candidate.text,
            readingCount: Self.readingCount(candidate.composingCount, readingLength: readingLength),
            origin: .engine(id: id),
            score: Double(candidate.value),
            trailingWord: candidate.data.last.map { .init(readingCount: $0.ruby.count, textCount: $0.word.count) },
            words: Self.words(of: candidate.data)
        )
        if candidate.data.count == 1 { result.dictionaryValue = Double(candidate.data[0].value()) }
        return result
    }

    /// 入力を .direct で渡しているので，入力の数と読みの文字数は同じになる
    nonisolated static func readingCount(_ count: ComposingCount, readingLength: Int) -> Int {
        switch count {
        case .inputCount(let value), .surfaceCount(let value):
            return min(value, readingLength)
        case .composite(let lhs, let rhs):
            return min(readingCount(lhs, readingLength: readingLength) + readingCount(rhs, readingLength: readingLength), readingLength)
        }
    }
}

/// 変換器をメインスレッドと変換用のスレッドで順番に使うための入れ物．azooKey の変換器はスレッドセーフではないので，
/// 使うあいだは鍵をかける．打鍵の経路は変換器に触れない(AzooKeyConverterSession.setDeferring)ので，鍵を待つのは
/// 変換を待ってよい操作(Space・Enter・打鍵が止まったあとの処理)だけになる
final class ConverterGate: @unchecked Sendable {
    private let lock = UrgentLock()
    private let converter: KanaKanjiConverter

    /// 裏で動いている Zenzai の推論を途中でやめさせる印
    private let interruption = InferenceInterruption()

    init(_ converter: KanaKanjiConverter) {
        self.converter = converter
        converter.inferenceInterruption = interruption
    }

    /// キーの処理を始めた・終えた．処理の中では，裏の推論の終わりを待たず，途中でやめさせて変換器を使う．
    /// やめた推論は，キーの処理が終わってから求め直す(処理のあいだに取り直すと，キーの側に順番が回らなくなる)
    func setUrgent(_ urgent: Bool) {
        if urgent { lock.beginUrgent() } else { lock.endUrgent() }
    }

    /// キーの処理の中で，裏の計算が終わるのを待つ．待つあいだだけ，裏が変換器を使えるようにする
    func waitForBackground(_ body: () -> Void) {
        let isUrgent = lock.isUrgent
        if isUrgent { lock.endUrgent() }
        body()
        if isUrgent { lock.beginUrgent() }
    }

    func use<T>(_ body: (KanaKanjiConverter) throws -> T) rethrows -> T {
        // 裏の計算をやめさせるのはキーの処理の中だけ
        // やめさせる頼みは，頼んだ相手が放したら消す(次に使う側には向けない)
        lock.acquire(whenBusy: requestInterruption, whenTaken: interruption.reset)
        defer { lock.release() }
        runDeferred()
        defer { noteModelStatus() }
        return try body(converter)
    }

    /// 読めなかった Zenzai モデルの URL．変換器は変換のたびに読もうとするので，読めたら消える
    private var failedModels: Set<String> = []
    private let failedModelsLock = NSLock()

    /// 変換器の鍵を持ったまま呼ぶ．変換器は，読んだ結果を「load <URL>」，読めなければその後ろに空白 4 つと理由を付けて持つ
    private func noteModelStatus() {
        guard let (model, reason) = Self.loadResult(converter.zenzStatus) else { return }
        failedModelsLock.withLock {
            if reason == nil { failedModels.remove(model) } else { failedModels.insert(model) }
        }
    }

    static func loadResult(_ status: String) -> (model: String, reason: String?)? {
        guard status.hasPrefix("load ") else { return nil }
        let rest = status.dropFirst("load ".count)
        guard let gap = rest.range(of: "    ") else { return (String(rest), nil) }
        return (String(rest[..<gap.lowerBound]), String(rest[gap.upperBound...]))
    }

    /// そのモデルを読めなかったか．変換を待たずに答える
    func hasFailedToLoad(_ url: URL) -> Bool { failedModelsLock.withLock { failedModels.contains(url.absoluteString) } }

    /// プロセスを終える前に使い，そのまま放さない(終わるまでのあいだに，裏の推論を始めさせない)．deadline までに使えなければ false
    func takeForExit(until deadline: ContinuousClock.Instant, _ body: (KanaKanjiConverter) -> Void) -> Bool {
        lock.beginUrgent()
        guard lock.acquire(until: deadline, whenBusy: interruption.request, whenTaken: interruption.reset) else { return false }
        runDeferred()
        body(converter)
        return true
    }

    /// 返事を待たせずに済ませたい変換器の操作(確定の学習・入力を終えるときの片付けなど)．結果は使わない．
    /// 次に変換器を使う処理(use・infer)が，自分の操作より先に，頼まれた順にまとめて行う(変換器から見た順序は，その場で行うときと同じ)．
    /// 誰も使わなくても行われるよう，裏のスレッドでも頼む
    func later(_ operation: @escaping @Sendable (KanaKanjiConverter) -> Void) {
        deferredLock.withLock { deferredOperations.append(operation) }
        DispatchQueue.global(qos: .utility).async { [self] in use { _ in } }
    }

    private let deferredLock = NSLock()
    private var deferredOperations: [@Sendable (KanaKanjiConverter) -> Void] = []

    /// 変換器の鍵を持ったまま呼ぶ
    private func runDeferred() {
        let operations = deferredLock.withLock { () -> [@Sendable (KanaKanjiConverter) -> Void] in
            defer { deferredOperations = [] }
            return deferredOperations
        }
        for operation in operations { operation(converter) }
    }

    /// 裏の推論をやめさせてほしいと頼む．やめさせずに最後までやらせる推論(protectsRunning)には頼まない
    private func requestInterruption() {
        if !progressLock.withLock({ progress.protectsRunning }) { interruption.request() }
    }

    /// 裏の推論が続けてやめさせられた回数と，最後までやらせている最中かの印
    private struct InferenceProgress {
        /// 推論が 1 度でも終わったか(起動のモデルの読み込みと最初の推論は，やめさせずに終わらせる)
        var hasCompleted = false
        /// 終わらないまま続けてやめさせられた回数
        var consecutiveInterruptions = 0
        var protectsRunning = false
        /// 動いている推論の結果が要らなくなって，やめさせたか
        var abandoned = false
    }
    private let progressLock = NSLock()
    private var progress = InferenceProgress()

    /// 続けてやめさせてよい回数．キーが続くあいだ，やめさせた計算の求め直しが毎回やめさせられ，終わらなくなるのを防ぐ
    /// (越えたら，次の 1 回は最後までやらせる．キーの処理が待つのは，その推論 1 回分だけ)
    static let maximumConsecutiveInterruptions = 3

    /// 裏での Zenzai を使う変換と採点．途中でやめさせられたら，cleanUp で状態を捨てて nil を返す
    /// - Parameter protected: 変換器を使うほかの処理(打鍵が止まったあとの処理など)にやめさせられず，最後までやらせる
    func infer<T>(protected: Bool = false, _ body: (KanaKanjiConverter) -> T, cleanUp: (KanaKanjiConverter) -> Void = { _ in }) -> T? {
        // 前に使っていた側への頼みは，こちらが取ったら消す(use と同じ．待たずにやめさせたときは，消す側がここになる)
        lock.acquire(whenTaken: interruption.reset)
        defer { lock.release() }
        runDeferred()
        interruption.begin()
        progressLock.withLock {
            progress.protectsRunning = protected || !progress.hasCompleted || progress.consecutiveInterruptions >= Self.maximumConsecutiveInterruptions
        }
        let value = body(converter)
        noteModelStatus()
        let wasInterrupted = interruption.wasInterrupted
        progressLock.withLock {
            progress.protectsRunning = false
            if wasInterrupted, progress.abandoned {
                // 結果が要らなくてやめさせた分は，続けてやめさせられた回数に数えない(求め直さないので，終わらなくなることはない)
            } else if wasInterrupted {
                progress.consecutiveInterruptions += 1
            } else {
                progress.hasCompleted = true
                progress.consecutiveInterruptions = 0
            }
            progress.abandoned = false
        }
        guard wasInterrupted else { return value }
        cleanUp(converter)
        return nil
    }

    /// 動いている裏の推論をやめさせる(結果が要らなくなったとき)．終わるのは待たない．頼みは，次に変換器を使う側が消す
    func abandonRunning() {
        guard lock.isHeldByOther else { return }
        progressLock.withLock { progress.abandoned = true }
        interruption.request()
    }
}

/// セッションの流れごとに，前に変換を求めた読み．変換器を使うあいだ(ConverterGate.use の中)だけ読み書きする
final class ConversionStreams: @unchecked Sendable {
    /// 変換を求めるセッションの流れ
    enum Stream {
        /// 打鍵が止まる前の表示(Zenzai なしか，併用のときの速いモデル)
        case typing
        /// 打っている文．前の読みの続きを差分で変換する
        case sentence
        /// 打っている文の続きでない読み
        case rest
    }

    private var lastSentence: String?
    private var lastTyping: String?
    private var lastRest: String?
    /// 流れを捨てる合図の数．捨てるのが変換器の順番待ちで遅れても，捨てる合図を出した時点から前の読みを使わない(別の文の読みが残らないように)
    private let discardLock = NSLock()
    private var discards = 0
    private var seenDiscards = 0

    /// 流れを捨てる合図を出す(どのスレッドからでもよい)．次に変換器を使うときに前の読みを捨てる
    func discardSoon() { discardLock.withLock { discards += 1 } }

    /// 捨てる合図が出ていれば，前の読みを捨てる(変換器を使うあいだに呼ぶ)
    private func applyDiscard() {
        let current = discardLock.withLock { discards }
        if current != seenDiscards {
            seenDiscards = current
            lastSentence = nil
            lastTyping = nil
            lastRest = nil
        }
    }

    func stream(for reading: String, separatesTyping: Bool) -> Stream {
        applyDiscard()
        if separatesTyping { return .typing }
        return lastSentence.map(reading.hasPrefix) ?? true ? .sentence : .rest
    }

    func last(_ stream: Stream) -> String? {
        applyDiscard()
        switch stream {
        case .typing: return lastTyping
        case .sentence: return lastSentence
        case .rest: return lastRest
        }
    }

    func setLast(_ reading: String, for stream: Stream) {
        applyDiscard()
        switch stream {
        case .typing: lastTyping = reading
        case .sentence: lastSentence = reading
        case .rest: lastRest = reading
        }
    }

    func forget(_ stream: Stream) {
        switch stream {
        case .typing: lastTyping = nil
        case .sentence: lastSentence = nil
        case .rest: lastRest = nil
        }
    }

    func reset() {
        lastSentence = nil
        lastTyping = nil
        lastRest = nil
        seenDiscards = discardLock.withLock { discards }
    }
}

/// 裏で求めたい最新の読み．裏の変換が，打ち進めたかを確かめるのに使う
final class WantedReading: @unchecked Sendable {
    private let lock = NSLock()
    private var reading: String?

    func set(_ reading: String) {
        lock.withLock { self.reading = reading }
    }

    func isLatest(_ reading: String) -> Bool {
        lock.withLock { self.reading == reading }
    }

    /// 求めたい読みが，reading か，その続きを打った読みか
    func isContinuation(of reading: String) -> Bool {
        lock.withLock { self.reading?.hasPrefix(reading) ?? false }
    }
}

/// 裏の変換の結果を，メインスレッドが取り込むまで置いておく
final class ConversionMailbox: @unchecked Sendable {
    struct Delivery {
        var reading: String
        var key: String
        var result: ConversionResult
        var learned: LearnedScores
        var duration: Duration
        var usesZenzai: Bool
        /// AI に尋ねずに決めたか
        var isSettled = false
        /// AI を使わない変換の，1 番目と 2 番目の点差．確かめていないか，分からなければ nil
        var gap: Double?
        var generation: Int
    }

    /// 求められなかった変換(打鍵が止まったあとに使う変換を頼まれたときだけ置く)
    struct Failure {
        var reading: String
        var generation: Int
    }

    private let lock = NSLock()
    private var deliveries: [Delivery] = []
    private var failures: [Failure] = []

    func put(_ delivery: Delivery) {
        lock.withLock { deliveries.append(delivery) }
    }

    func put(_ failure: Failure) {
        lock.withLock { failures.append(failure) }
    }

    func take() -> (deliveries: [Delivery], failures: [Failure]) {
        lock.withLock {
            defer {
                deliveries = []
                failures = []
            }
            return (deliveries, failures)
        }
    }
}

/// 裏の変換 1 回をやめさせる印．結果が要らなくなったときに立てる(終わるのは待たない)．
/// 1 回ごとに持つので，次の入力がすぐ始まっても，やめさせた変換が動き直すことはない
final class ConversionCancellation: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false

    var isCancelled: Bool { lock.withLock { cancelled } }
    func cancel() { lock.withLock { cancelled = true } }
}

/// AI に尋ねる前に，AI を使わない変換だけで決められるかを確かめる変換 1 回分．
/// 文全体の候補の 1 番目と 2 番目の点差(学習した重みで選び直した点)が margin を超えたら，その結果を答えにする
struct SettlingQuestion: @unchecked Sendable {
    var options: ConvertRequestOptions
    var learned: LearnedScores
    /// 打っているあいだの変換と同じセッション．前の読みからの差分で求められる
    var session: KanaKanjiConverter.ConversionSessionID
    var margin: Double

    /// もう求めてある変換(打っているあいだに先に見せたもの．options の問いは同じ)の，1 番目と 2 番目の点差．分からなければ nil
    func gap(_ result: ConversionResult, learned: LearnedScores, reading: String) -> Double? {
        let whole = result.mainResults.filter { AzooKeyConverterSession.readingCount($0.composingCount, readingLength: reading.count) == reading.count }
        guard let first = whole.first, let score = learned[first.text] else { return nil }
        // 点の無い候補(選び直していない候補)が混ざっていたら，点差が分からないので AI に尋ねる
        guard let second = whole.dropFirst().filter({ $0.text != first.text }).compactMap({ learned[$0.text] }).max() else { return nil }
        return score - second
    }

    /// AI を使わない変換と，その点差
    func answer(_ composing: ComposingText, reading: String, converter: KanaKanjiConverter, streams: ConversionStreams) -> (result: ConversionResult, gap: Double?)? {
        let continues = streams.last(.typing).map(reading.hasPrefix) ?? false
        let result = try? converter.withSession(session) {
            if !continues { converter.stopComposition() }
            return converter.requestCandidates(composing, options: options)
        }
        guard let result else { return nil }
        streams.setLast(reading, for: .typing)
        return (result, gap(result, learned: learned, reading: reading))
    }
}

/// 裏の変換 1 回分．変換用のスレッドで動かす．メインスレッドの状態には触れず，結果は ConversionMailbox に置く
struct BackgroundConversion: @unchecked Sendable {
    struct Stage {
        /// 求める流れ．nil なら，変換器を使うときに文の続きか別の読みかを決める
        var stream: ConversionStreams.Stream?
        var session: KanaKanjiConverter.ConversionSessionID
        var options: ConvertRequestOptions
        /// options の変換で求めた，学習した重みの点数を受け取る入れ物
        var learned: LearnedScores
        var key: String
        var usesZenzai: Bool
        /// 打ち進めていたら(求めたい最新の読みが変わっていたら)求めない
        var onlyIfLatest: Bool
        /// 先に，AI を使わない変換だけで決められるかを確かめる
        var settling: SettlingQuestion?
        /// AI を使わずに，先に見せる変換か
        var isQuick = false
    }

    var reading: String
    var stages: [Stage]
    var restSession: KanaKanjiConverter.ConversionSessionID
    var generation: Int
    var gate: ConverterGate
    var streams: ConversionStreams
    var mailbox: ConversionMailbox
    var wanted: WantedReading
    var cancellation: ConversionCancellation
    /// 求められなかったことも届けるか(届くまで待っている相手がいるとき)
    var reportsFailure = false
    /// 打鍵が止まったあとの読み全体の求めか(変換器を使うほかの処理にやめさせない)
    var protectsFromInterruption = false

    /// - Parameter stageFinished: 最後でない段を求め終えるたびに呼ぶ(途中の結果を先に届ける)
    func run(stageFinished: @Sendable () -> Void) {
        var composing = ComposingText()
        composing.insertAtCursorPosition(reading, inputStyle: .direct)
        // 先に見せる変換(AI を使わない)の結果．次の段で，AI に尋ねずに決められるかを，求め直さずに確かめる
        var quick: (result: ConversionResult, learned: LearnedScores)?
        for (index, stage) in stages.enumerated() {
            guard !cancellation.isCancelled else { return }
            if stage.onlyIfLatest, !wanted.isLatest(reading) { continue }
            let started = ContinuousClock.now
            var result: ConversionResult?
            var settled: ConversionResult?
            var gap: Double?
            // キーの処理が変換器を使うために途中でやめさせられたら，一から求め直す
            while !cancellation.isCancelled {
                if let settling = stage.settling {
                    let found = quick.map { ($0.result, settling.gap($0.result, learned: $0.learned, reading: reading)) }
                        ?? gate.use { settling.answer(composing, reading: reading, converter: $0, streams: streams) }
                    gap = found?.1
                    if let found, let gap, gap > settling.margin {
                        settled = found.0
                        break
                    }
                }
                var used: (stream: ConversionStreams.Stream, session: KanaKanjiConverter.ConversionSessionID)?
                let attempt: ConversionResult?? = gate.infer(protected: protectsFromInterruption && stage.usesZenzai) { converter in
                    let stream = stage.stream ?? streams.stream(for: reading, separatesTyping: false)
                    let continues = streams.last(stream).map(reading.hasPrefix) ?? false
                    let session = stream == .rest ? restSession : stage.session
                    used = (stream, session)
                    let result = try? converter.withSession(session) {
                        if !continues { converter.stopComposition() }
                        return converter.requestCandidates(composing, options: stage.options)
                    }
                    if result != nil { streams.setLast(reading, for: stream) }
                    return result
                } cleanUp: { converter in
                    guard let used else { return }
                    streams.forget(used.stream)
                    try? converter.withSession(used.session) { converter.stopComposition() }
                }
                if let attempt {
                    result = attempt
                    break
                }
            }
            guard !cancellation.isCancelled else { return }
            if let settled, let settling = stage.settling {
                mailbox.put(.init(reading: reading, key: stage.key, result: settled, learned: quick?.learned ?? settling.learned, duration: ContinuousClock.now - started,
                                  usesZenzai: false, isSettled: true, gap: gap, generation: generation))
                if index < stages.count - 1 { stageFinished() }
                continue
            }
            guard let result else {
                if reportsFailure { mailbox.put(ConversionMailbox.Failure(reading: reading, generation: generation)) }
                continue
            }
            if stage.isQuick { quick = (result, stage.learned) }
            mailbox.put(.init(reading: reading, key: stage.key, result: result, learned: stage.learned, duration: ContinuousClock.now - started,
                              usesZenzai: stage.usesZenzai, gap: gap, generation: generation))
            if index < stages.count - 1 { stageFinished() }
        }
    }
}

/// 文節の候補・辞書の候補・語の区切りを求める変換 1 回分．待って求めるときも，変換用のスレッドで求めるときも，同じものを使う
struct BackgroundLookup: @unchecked Sendable {
    enum Kind { case segment, dictionary, words }

    struct Key: Equatable {
        var kind: Kind
        var reading: String
    }

    /// 求めたもの．candidates は文節と辞書の候補，words は語の並び
    struct Found {
        var candidates: [KanaKanjiConverterModule.Candidate] = []
        var words: [DicdataElement] = []
    }

    var key: Key
    var options: ConvertRequestOptions
    var session: KanaKanjiConverter.ConversionSessionID
    var generation: Int
    var gate: ConverterGate

    /// ライブ変換の状態を捨てないよう，採点用のセッションで求める
    func run() -> Found {
        var composing = ComposingText()
        composing.insertAtCursorPosition(key.reading, inputStyle: .direct)
        let reading = key.reading
        let found = gate.use { converter in
            try? converter.withSession(session) { () -> Found in
                converter.stopComposition()
                defer { converter.stopComposition() }
                let result = converter.requestCandidates(composing, options: options)
                switch key.kind {
                case .segment: return Found(candidates: result.mainResults + result.firstClauseResults)
                case .dictionary: return Found(candidates: result.mainResults)
                case .words:
                    let whole = result.mainResults.first { AzooKeyConverterSession.readingCount($0.composingCount, readingLength: reading.count) == reading.count }
                    return Found(words: whole?.data ?? [])
                }
            }
        }
        return found ?? Found()
    }
}

/// 変換用のスレッドで求めたものを，メインスレッドに渡す入れ物．作ったあとは変えない
struct LookupResult: @unchecked Sendable {
    let data: BackgroundLookup.Found

    init(_ data: BackgroundLookup.Found) { self.data = data }
}

/// 裏で求めた読みのもっともらしさを，メインスレッドが取り込むまで置いておく
final class PlausibilityMailbox: @unchecked Sendable {
    struct Delivery {
        var reading: String
        var score: Double
        var generation: Int
    }

    private let lock = NSLock()
    private var deliveries: [Delivery] = []

    func put(_ delivery: Delivery) {
        lock.withLock { deliveries.append(delivery) }
    }

    func take() -> [Delivery] {
        lock.withLock {
            defer { deliveries = [] }
            return deliveries
        }
    }
}

/// 読みのもっともらしさ(候補を作らない軽い変換の点数)を求める．変換用のスレッドでまとめて求めるときにも使う
struct BackgroundPlausibility: @unchecked Sendable {
    var readings: [String]
    var options: ConvertRequestOptions
    var session: KanaKanjiConverter.ConversionSessionID
    var generation: Int
    var gate: ConverterGate
    var mailbox: PlausibilityMailbox

    func run() {
        for reading in readings {
            mailbox.put(.init(reading: reading, score: Self.score(of: reading, options: options, session: session, gate: gate), generation: generation))
        }
    }

    /// 点だけを求める方法(experimentalBestWholeConversion)を使う．候補の一覧を作らないので速く，辞書の語を読み直さない．
    /// この方法で求められない読みは，ふつうの変換で求める．値はどちらも同じ
    static func score(of reading: String, options: ConvertRequestOptions, session: KanaKanjiConverter.ConversionSessionID, gate: ConverterGate) -> Double {
        let best: Double?? = gate.use { converter in
            try? converter.withSession(session) {
                if let whole = converter.experimentalBestWholeConversion(of: reading, options: options) { return Double(whole.value) }
                var composing = ComposingText()
                composing.insertAtCursorPosition(reading, inputStyle: .direct)
                return converter.requestCandidates(composing, options: options).mainResults
                    .first { AzooKeyConverterSession.readingCount($0.composingCount, readingLength: reading.count) == reading.count }
                    .map { Double($0.value) }
            }
        }
        return (best ?? nil) ?? -.infinity
    }
}

/// 裏で求めた語の区切りを，メインスレッドが取り込むまで置いておく
final class SegmentationMailbox: @unchecked Sendable {
    struct Delivery {
        var reading: String
        var data: [DicdataElement]
        var generation: Int
    }

    private let lock = NSLock()
    private var deliveries: [Delivery] = []

    func put(_ delivery: Delivery) {
        lock.withLock { deliveries.append(delivery) }
    }

    func take() -> [Delivery] {
        lock.withLock {
            defer { deliveries = [] }
            return deliveries
        }
    }
}

/// 語の区切り(AzooKeyConverterSession.segmentationWords)を，軽い変換器のスレッドで求める
struct BackgroundSegmentation: @unchecked Sendable {
    var reading: String
    var options: ConvertRequestOptions
    var session: KanaKanjiConverter.ConversionSessionID
    var generation: Int
    var gate: ConverterGate
    var mailbox: SegmentationMailbox

    func run() {
        var composing = ComposingText()
        composing.insertAtCursorPosition(reading, inputStyle: .direct)
        let data: [DicdataElement]?? = gate.use { converter in
            try? converter.withSession(session) {
                // 同じセッションを読みのもっともらしさ(BackgroundPlausibility)も使う．指定の違う変換の途中の状態を互いに引き継がせない
                converter.stopComposition()
                defer { converter.stopComposition() }
                return converter.requestCandidates(composing, options: options).mainResults
                    .first { AzooKeyConverterSession.readingCount($0.composingCount, readingLength: reading.count) == reading.count }?.data
            }
        }
        mailbox.put(.init(reading: reading, data: (data ?? nil) ?? [], generation: generation))
    }
}

/// Zenzai の求め方の切り替え(調べるときに切れる)
public enum ZenzaiHistory {
    /// 打鍵が止まったあとの読み全体の求めを，変換器を使うほかの処理(settle・読み直しなど)にやめさせず最後までやらせるか
    nonisolated(unsafe) public static var protectsSettledRequest = ProcessInfo.processInfo.environment["HAJIME_PROTECT_SETTLED"] != "0"
}

/// 語の書き直し(読みに合う書き方・方針の漢字)の結果と，読みのひらがな化の結果の覚え．どちらも語・読み・品詞だけで決まる．
/// 変換のたびに数百の候補の語ごとに求めると，Enter の変換が遅くなる
final class RewriteMemo: @unchecked Sendable {
    private struct Key: Hashable {
        let word: String
        let ruby: String
        let lcid: Int
    }

    /// 結果が「書き直さない」のときも覚える
    private enum Rewrite {
        case unchanged
        case changed(String)
    }

    /// 使い方で変わる語の規則の覚え
    let usage: UsageWritingMemo
    private let limit: Int
    private let lock = NSLock()
    private var words: [Key: Rewrite] = [:]
    private var readings: [String: String] = [:]

    /// - Parameter limit: 覚える数の上限．越えたら捨てて覚え直す(使うメモリを抑える)
    init(limit: Int = DefaultSettings.maximumRewriteMemoEntries) {
        self.limit = limit
        usage = UsageWritingMemo(limit: limit)
    }

    func hiragana(_ ruby: String) -> String {
        if let found = lock.withLock({ readings[ruby] }) { return found }
        let converted = KanaWidth.hiragana(from: ruby)
        lock.withLock {
            if readings.count >= limit { readings.removeAll(keepingCapacity: true) }
            readings[ruby] = converted
        }
        return converted
    }

    /// - Parameter compute: 覚えていないときに，読み(ひらがな)から書き直した語を求める
    func word(_ word: String, ruby: String, lcid: Int, compute: (String) -> String?) -> String? {
        let key = Key(word: word, ruby: ruby, lcid: lcid)
        if let found = lock.withLock({ words[key] }) {
            if case .changed(let text) = found { return text }
            return nil
        }
        let result = compute(hiragana(ruby))
        lock.withLock {
            if words.count >= limit { words.removeAll(keepingCapacity: true) }
            words[key] = result.map(Rewrite.changed) ?? .unchanged
        }
        return result
    }
}

/// 確定のあとに前もって読ませる仕事の予約．予約した仕事は，キーが来る(cancel)と取り消され，動いている仕事は止まる
final class WarmUpSchedule: @unchecked Sendable {
    private let lock = NSLock()
    private var generation = 0
    /// 動いている仕事の番号(動いていなければ 0)
    private var running = 0
    private var pending: (() -> Void)?

    /// 仕事を予約する．前の予約は取り消す．返す番号は，run に渡して予約が生きているかを確かめるのに使う
    func begin(_ work: @escaping () -> Void) -> Int {
        lock.withLock {
            generation += 1
            pending = work
            return generation
        }
    }

    /// 動いている仕事が，続けてよいか(キーが来ていなければ true)
    var isCurrent: Bool { lock.withLock { running == generation } }

    /// 予約が取り消されていなければ，仕事を行う
    func run(_ ticket: Int) {
        let work: (() -> Void)? = lock.withLock {
            guard generation == ticket, let work = pending else { return nil }
            pending = nil
            running = ticket
            return work
        }
        work?()
        lock.withLock { if running == ticket { running = 0 } }
    }

    /// 待たずに，予約している仕事を今行う
    func runPending() {
        run(lock.withLock { generation })
    }

    /// 予約を取り消す．取り消すものがあった(予約中か実行中だった)ときは true
    @discardableResult
    func cancel() -> Bool {
        lock.withLock {
            let had = pending != nil || (running != 0 && running == generation)
            generation += 1
            pending = nil
            return had
        }
    }
}
