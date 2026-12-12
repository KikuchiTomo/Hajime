/// 決まりの一覧のファイルの 1 行．左は打つもの(打った英字・入力・読み)，右は出すもの．1 列だけの一覧は右が空．
/// next はローマ字の表の 3 列目(「次の入力」)．ほかの一覧では空
public struct RuleListRow: Sendable, Equatable {
    public var key: String
    public var value: String
    public var next: String

    public init(key: String, value: String, next: String = "") {
        self.key = key
        self.value = value
        self.next = next
    }
}

/// 設定の画面でファイルに書き出し・読み込みできる決まりの一覧．
/// どの一覧も「左<タブ>右」の行で読み書きし(RuleListFile)，読み込んだ行はそれぞれの一覧の決まりで確かめて足す
public enum RuleList: String, Sendable, Equatable, CaseIterable {
    /// 補正の置き換え(打った英字 → 語)
    case correctionRules
    /// 補正で直さない語句
    case exceptions
    /// いつも英語にする語
    case englishWords
    /// いつも日本語にする語
    case japaneseWords
    /// ローマ字の綴りの追加
    case romaji
    /// ローマ字の表の全体(カスタムの表)．「入力<タブ>出力<タブ>次の入力」の行で，Mozc のローマ字テーブルと同じ形．
    /// 読み込むと足すのではなく表を置き換え，使う表をカスタムにする
    case romajiTable
    /// 続けて打った記号
    case symbolSequences
    /// 読みから引く記号
    case symbolReadings
    /// 記号のキーを 1 つ押したときの文字
    case symbolKeys
    /// 利用者が足した英語の語(R-24)．1 行に 1 語で，同梱の辞書(data/english/english-terms.txt)と同じ形
    case englishTerms
    /// 予測に表示しない語句
    case hiddenPredictions

    /// 書き出すファイルの既定の名前
    public var exportFileName: String {
        switch self {
        case .correctionRules: "replacements.tsv"
        case .exceptions: "exceptions.txt"
        case .englishWords: "english-words.txt"
        case .japaneseWords: "japanese-words.txt"
        case .romaji: "romaji.tsv"
        case .romajiTable: "romaji-table.tsv"
        case .symbolSequences: "symbol-sequences.tsv"
        case .symbolReadings: "symbol-readings.tsv"
        case .symbolKeys: "symbol-keys.tsv"
        case .englishTerms: "english-terms.txt"
        case .hiddenPredictions: "hidden-predictions.txt"
        }
    }

    /// 3 列目(「次の入力」)を読み書きする一覧か
    public var hasNextColumn: Bool { self == .romaji || self == .romajiTable }

    /// 書き出す行．記号は既定の決まりに利用者の決まりを重ね，有効なものだけ．記号のキーは，無効にしたものも半角の文字で書き出す
    public func rows(in settings: Settings) -> [RuleListRow] {
        switch self {
        case .correctionRules: settings.correction.rules.map { RuleListRow(key: $0.typed, value: $0.word) }
        case .exceptions: settings.correction.exceptions.map { RuleListRow(key: $0, value: "") }
        case .englishWords: settings.wordLanguage.englishWords.map { RuleListRow(key: $0, value: "") }
        case .japaneseWords: settings.wordLanguage.japaneseWords.map { RuleListRow(key: $0, value: "") }
        case .romaji: settings.customRomaji.map { RuleListRow(key: $0.keys, value: $0.kana, next: $0.next) }
        case .romajiTable: settings.romajiTableRows.map { RuleListRow(key: $0.keys, value: $0.kana, next: $0.next) }
        case .symbolSequences, .symbolReadings:
            SymbolRuleEditing.items(symbolKind, in: settings).filter(\.isEnabled).map { RuleListRow(key: $0.input, value: $0.output) }
        case .symbolKeys:
            SymbolRuleEditing.items(.key, in: settings).map { RuleListRow(key: $0.input, value: $0.isEnabled ? $0.output : $0.input) }
        case .englishTerms: settings.englishTerms.map { RuleListRow(key: $0, value: "") }
        case .hiddenPredictions: settings.hiddenPredictions.map { RuleListRow(key: $0, value: "") }
        }
    }

    /// いつも英語にする語・いつも日本語にする語を足す．足した語はもう一方の一覧から除く(同じ語を両方に置かない)
    private static func mergeLanguageWords(_ rows: [RuleListRow], into settings: inout WordLanguageSettings, language: WordLanguage) -> Int {
        let words = rows.map { languageWord($0.key) }
        let list: WritableKeyPath<WordLanguageSettings, [String]> = language == .english ? \.englishWords : \.japaneseWords
        let count = RuleListEditing.merge(words, key: { $0 }, isValid: WordLanguageSettings.isValidWord,
                                          limit: DefaultSettings.maximumWordLanguageEntries, into: &settings[keyPath: list])
        settings.removeFromOtherList(words.filter { settings[keyPath: list].contains($0) }, addedTo: language)
        return count
    }

    /// 読み込んだ行から作る，ローマ字の表(カスタムの表)の行．形の誤った行・上限を超えた行・新しいキーを打たずに当たり続ける行は除き，
    /// 同じ入力の行は後ろのものを残す．使える行が無ければ空
    public static func romajiTableRows(from rows: [RuleListRow]) -> [RomajiRule] {
        var seen = Set<String>()
        let shaped = rows.map { RuleListEditing.romajiRule(keys: $0.key, kana: $0.value, next: $0.next) }.filter(\.isValidRow)
        let unique = Array(shaped.reversed().filter { seen.insert($0.keys).inserted }.reversed().prefix(DefaultSettings.maximumRomajiTableRows))
        // 当たり続ける行は表を作るときに外れる(RomajiTable.rejectedRowCount)．表に入った行だけを設定に残す
        let table = RomajiTable(rows: unique)
        return unique.filter { table.entries[$0.keys] != nil }
    }

    private static func replaceRomajiTable(with rows: [RuleListRow], in settings: inout Settings) -> Int {
        let table = romajiTableRows(from: rows)
        guard !table.isEmpty else { return 0 }
        settings.romajiTableRows = table
        settings.romajiTable = .custom
        return table.count
    }

    /// 読み込んだ行を一覧に足す．同じ左の決まりは上書きし，形の誤った行と上限を超えた行は足さない．足した(上書きを含む)数を返す．
    /// ローマ字の表(romajiTable)だけは足さずに置き換え，使う表をカスタムにする．使える行が 1 つも無ければ何も変えずに 0 を返す
    public func merge(_ rows: [RuleListRow], into settings: inout Settings) -> Int {
        switch self {
        case .correctionRules:
            RuleListEditing.merge(rows.map { RuleListEditing.correctionRule(typed: $0.key, word: $0.value) }, key: \.typed, isValid: \.isValid,
                                  limit: DefaultSettings.maximumCorrectionRules, into: &settings.correction.rules)
        case .exceptions:
            RuleListEditing.merge(rows.map(\.key), key: { $0 }, isValid: RuleListEditing.isValidException,
                                  limit: DefaultSettings.maximumCorrectionRules, into: &settings.correction.exceptions)
        case .englishWords:
            Self.mergeLanguageWords(rows, into: &settings.wordLanguage, language: .english)
        case .japaneseWords:
            Self.mergeLanguageWords(rows, into: &settings.wordLanguage, language: .japanese)
        case .romaji:
            RuleListEditing.merge(rows.map { RuleListEditing.romajiRule(keys: $0.key, kana: $0.value, next: $0.next) }, key: \.keys,
                                  isValid: \.isValid, limit: DefaultSettings.maximumRomajiRules, into: &settings.customRomaji)
        case .romajiTable:
            Self.replaceRomajiTable(with: rows, in: &settings)
        case .symbolSequences, .symbolReadings, .symbolKeys:
            rows.reduce(0) { count, row in
                SymbolRuleEditing.save(SymbolRule(kind: symbolKind, input: row.key, output: row.value), in: &settings) ? count + 1 : count
            }
        case .englishTerms:
            // 書き方そのものが語なので，大文字小文字はそのまま比べる
            RuleListEditing.merge(rows.map(\.key.trimmed), key: { $0 }, isValid: EnglishTermDictionary.isValidTerm,
                                  limit: DefaultSettings.maximumEnglishTerms, into: &settings.englishTerms)
        case .hiddenPredictions:
            RuleListEditing.merge(rows.map(\.key.trimmed), key: { $0 }, isValid: RuleListEditing.isValidHiddenPrediction,
                                  limit: DefaultSettings.maximumHiddenPredictions, into: &settings.hiddenPredictions)
        }
    }

    /// 英語と日本語の語は小文字で照らし合わせる
    public static func languageWord(_ text: String) -> String {
        text.trimmed.lowercased()
    }

    private var symbolKind: SymbolRule.Kind {
        switch self {
        case .symbolSequences: .sequence
        case .symbolKeys: .key
        default: .reading
        }
    }
}
