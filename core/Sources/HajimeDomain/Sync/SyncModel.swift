import Foundation

/// 同期するときの設定のまとまり(R-15)．まとまりごとに「同期する」「この Mac だけ」を選べる
public enum SyncGroup: String, Sendable, Equatable, Codable, CaseIterable, CodingKeyRepresentable {
    case input
    case keyboard
    case keys
    case conversion
    case correction
    case symbols
    case dictionary
    /// 取り込んだ辞書の一覧と設定．語の索引のファイルは同期のフォルダの hajime-dictionaries/ で運ぶ
    case importedDictionaries
    /// 連想の辞書の一覧．索引のファイルは運ばないので，既定ではこの Mac だけにする
    case associationDictionaries
    case appearance
    case exclusions
    case usage
    /// 読みで呼び出すコマンド．アプリやファイルを開くので，ほかの Mac から書き換えられないよう同期しない(isSyncable)
    case commands
    /// 更新の自動の確認．通信を始めるので，ほかの Mac から書き換えられて勝手に通信しないよう同期しない(isSyncable)
    case updates

    /// このまとまりに入る設定のファイルの項目の名前(Settings の CodingKeys)
    public var fieldNames: [String] {
        switch self {
        case .input:
            ["inputStyle", "customRomaji", "romajiTable", "romajiTableRows", "chordLayoutRows", "liveConversion", "englishInputLiveConversion", "yenKey", "punctuation", "brackets", "autoClosingBrackets", "slash", "spaceWidth", "alphanumericSpacing", "numberWidth",
             "alphabetWidth", "shiftStartsAlphabet", "numberSeparators", "alphanumericHyphen", "punctuationCommits", "keypadDirect",
             "questionExclamationCommits", "keypadCalculation", "cyclesLetterCase"]
        case .keyboard: ["keyboardLayout", "thumbShiftKeys", "thumbShiftWindow", "thumbShiftLayout"]
        case .keys: ["keymap"]
        case .conversion:
            ["typoCorrection", "candidatePresentation", "initialFocus", "suggestionDisplay", "predictionDisplay", "predictionDelay", "predictionKeepsComposing", "segmentEditEnterKeepsConverting", "suggestionSkipCount", "predictionPrefersHistory", "predictionFromCorrection", "hiddenPredictions", "listCandidatesPerPage", "branchCandidatesPerPage", "candidateGridColumns", "expandsGridOnPaging",
             "liveConversionDelay", "liveConversionSkipLength", "englishSkipLength", "correctionDelay", "rereading", "rereadingDelay", "dimsAgreedText", "reviewCorrectionTimeout", "lateCorrectionTimeout", "remembersRejectedCorrections", "correctionSensitivity", "showsSuggestions", "okuriganaStyle", "calculation", "postalCodeConversion", "handwriting", "homophoneNotes", "meaningPlacement", "meaningSenseLimit", "showsPartOfSpeech", "showsUsageExamples", "showsHomophones", "misuseNotes", "proofreading",
             "misreadings", "prefersKatakana", "showsVariantRow", "showsKeyHints", "showsReadingWindow", "alwaysShowsBranchHints", "showsFewerItems", "branchSegmentsPerGroup", "branchWindowWidth", "convertingArrowStyle", "branchShrinkDelay", "branchStartsOnTrunk", "numberKeySelection", "dateConversion", "symbolConversion", "emojiConversion", "emojiWordConversion", "emojiCandidatePosition", "emojiCandidateCount", "showsEmojiNames", "latexConversion",
             "valueConversion", "numberFormConversion", "numberFormGrouped", "numberFormCircled", "numberFormParenthesized", "numberFormKanji", "numberFormRoman", "learning", "contextLearning",
             "association", "associationLimit", "showsAssociationHint", "handShiftCorrection", "looseReadings", "phoneticSpelling", "dynamicDictionary",
             "conversionMacros", "macroSkipsSameReading", "zenzaiModel", "englishTermCandidates", "englishWordCandidates", "commonEnglishWordPosition", "otherEnglishWordPosition", "otherEnglishWordMinimumLength", "contextualSegmentCandidates", "listSegmentAlternatives", "candidateReranking",
             "jinenModel", "aiUsage", "zenzaiEnabled", "jinenEnabled", "nihongoKitEnabled"]
        case .correction: ["correction", "wordLanguage"]
        case .symbols: ["symbolRules", "macros", "palette", "paletteClosesAfterInsert", "paletteRecordsHistory"]
        case .dictionary: ["userDictionary", "englishTerms", "termDictionary", "termFields"]
        case .importedDictionaries: ["importedDictionaries"]
        case .associationDictionaries: ["associationDictionaries"]
        case .appearance: ["theme", "candidateFontSize", "showsModeIndicator", "modeIndicatorDuration", "customThemes", "customThemeID",
                           "paletteColumns", "paletteRows", "paletteCellSize", "paletteScale", "paletteShowsPreview", "paletteFrequentRows",
                           "paletteShowsUnicodeName", "paletteShowsReadings", "paletteShowsShortcodes", "paletteShowsCodePoints"]
        case .exclusions: ["escapeSwitchesToDirect", "terminalCommands", "restrainsLiveConversionInCode", "autoDirectModeInGames", "returnsToDirectInGames", "profileRules"]
        case .usage: ["recordsUsage"]
        case .commands: ["launcherCommands", "commands"]
        case .updates: ["checksForUpdates"]
        }
    }

    /// 古いバージョンの Mac が同期のファイルのこのまとまりに書く項目．取り込むと新しい項目に移し替える(LegacyKeySettings)
    public var legacyFieldNames: [String] {
        switch self {
        case .keyboard: [LegacyKeySettings.modeKeysField]
        case .keys: [LegacyKeySettings.conversionKeysField]
        case .input, .conversion, .correction, .symbols, .dictionary, .importedDictionaries, .associationDictionaries, .appearance, .exclusions, .usage,
             .commands, .updates: []
        }
    }

    /// 同期できるまとまりか．更新の自動の確認は，通信するかどうかをこの Mac で利用者が選ぶものなので，どの範囲を選んでも同期しない．
    /// コマンドは，同期のフォルダに書けるもの(ほかの Mac や，フォルダを共有する別のアプリ)から
    /// アプリやファイルを開く指示を差し込まれないよう，どの範囲を選んでも同期しない
    public var isSyncable: Bool { self != .commands && self != .updates }

    /// 同期の画面に出すまとまり
    public static var syncableCases: [SyncGroup] { allCases.filter(\.isSyncable) }

    /// 既定の範囲．キーボードや画面の大きさ，使うアプリは Mac ごとに違ってよいので，この Mac だけにする
    public var defaultScope: SyncScope {
        switch self {
        case .keyboard, .appearance, .exclusions, .usage, .associationDictionaries, .commands, .updates: .local
        case .input, .keys, .conversion, .correction, .symbols, .dictionary, .importedDictionaries: .synced
        }
    }
}

/// まとまりを同期するか
public enum SyncScope: String, Sendable, Equatable, Codable, CaseIterable {
    case synced
    /// この Mac だけで持つ
    case local
}

/// この Mac の同期の記録．同期のファイルとは別に，この Mac にだけ置く
public struct SyncLedger: Sendable, Equatable, Codable {
    /// まとまりを最後にこの Mac で変えた時刻
    public var groupModifiedAt: [SyncGroup: Date] = [:]
    /// ユーザー辞書の語を登録した時刻(「読み<タブ>語」で引く)
    public var dictionaryAddedAt: [String: Date] = [:]
    /// 消した語と時刻(削除の記録)．ほかの Mac にも消したことを伝える
    public var dictionaryTombstones: [String: Date] = [:]
    public var lastSyncedAt: Date?
    /// 0.4.4 までのバージョンと最後にやり取りした値．どちらの側で変えた項目かを見分ける
    var legacy: [SyncGroup: LegacySync.Exchange] = [:]
    /// 最後に同期したときに知っていた項目．バージョンを上げて知った項目を見分ける．まとまりが無ければ，0.4.4 から上げて初めての同期
    public var knownFields: [SyncGroup: [String]] = [:]

    public init() {}

    private enum CodingKeys: String, CodingKey {
        case groupModifiedAt, dictionaryAddedAt, dictionaryTombstones, lastSyncedAt, legacy, knownFields
    }

    /// 前のバージョンで書いた記録も読めるよう，無い項目は空にする
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        groupModifiedAt = try container.decodeIfPresent([SyncGroup: Date].self, forKey: .groupModifiedAt) ?? [:]
        dictionaryAddedAt = try container.decodeIfPresent([String: Date].self, forKey: .dictionaryAddedAt) ?? [:]
        dictionaryTombstones = try container.decodeIfPresent([String: Date].self, forKey: .dictionaryTombstones) ?? [:]
        lastSyncedAt = try container.decodeIfPresent(Date.self, forKey: .lastSyncedAt)
        legacy = try container.decodeIfPresent([SyncGroup: LegacySync.Exchange].self, forKey: .legacy) ?? [:]
        knownFields = try container.decodeIfPresent([SyncGroup: [String]].self, forKey: .knownFields) ?? [:]
    }
}

extension SyncLedger: CustomStringConvertible, CustomDebugStringConvertible {
    // 設定の値と語を含むので，ログには数だけを出す
    public var description: String { "SyncLedger(groups: \(groupModifiedAt.count), dictionary: \(dictionaryAddedAt.count) 語)" }
    public var debugDescription: String { description }
}

/// 同期のファイルの中身．どの Mac も同じ形で読み書きする
public struct SyncDocument: Sendable, Equatable, Codable {
    public struct GroupPayload: Sendable, Equatable, Codable {
        public var modifiedAt: Date
        public var values: [String: JSONValue]
    }

    public struct DictionaryEntry: Sendable, Equatable, Codable {
        public var reading: String
        public var word: String
        /// 品詞(WordClass の rawValue)．品詞を選べるようになる前のバージョンが書いた語には無い．
        /// 知らない品詞も書き換えずに渡すため文字列のまま持つ
        public var wordClass: String?
        /// コメント．無ければ書かない
        public var comment: String?
        /// 登録した時刻．品詞やコメントを変えたときも変えた時刻にする
        public var addedAt: Date

        public init(reading: String, word: String, wordClass: String? = nil, comment: String? = nil, addedAt: Date) {
            self.reading = reading
            self.word = word
            self.wordClass = wordClass
            self.comment = comment
            self.addedAt = addedAt
        }
    }

    public static let currentVersion = 1
    public var version = SyncDocument.currentVersion
    public var groups: [SyncGroup: GroupPayload] = [:]
    public var dictionary: [DictionaryEntry] = []
    public var dictionaryModifiedAt: Date = .distantPast
    public var tombstones: [String: Date] = [:]
    /// このバージョンの知らないまとまり(新しいバージョンが足したもの)．読まずにそのまま書き戻す
    var unknownGroups: [String: JSONValue] = [:]

    public init() {}

    private enum CodingKeys: String, CodingKey {
        case version, groups, dictionary, dictionaryModifiedAt, tombstones
    }

    private struct GroupName: CodingKey {
        let stringValue: String
        var intValue: Int? { nil }
        init(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        version = try container.decode(Int.self, forKey: .version)
        let groups = try container.nestedContainer(keyedBy: GroupName.self, forKey: .groups)
        for name in groups.allKeys {
            if let group = SyncGroup(rawValue: name.stringValue) {
                self.groups[group] = try groups.decode(GroupPayload.self, forKey: name)
            } else {
                unknownGroups[name.stringValue] = try groups.decode(JSONValue.self, forKey: name)
            }
        }
        dictionary = try container.decode([DictionaryEntry].self, forKey: .dictionary)
        dictionaryModifiedAt = try container.decode(Date.self, forKey: .dictionaryModifiedAt)
        tombstones = try container.decode([String: Date].self, forKey: .tombstones)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(version, forKey: .version)
        var groups = container.nestedContainer(keyedBy: GroupName.self, forKey: .groups)
        for (group, payload) in self.groups { try groups.encode(payload, forKey: GroupName(stringValue: group.rawValue)) }
        for (name, value) in unknownGroups { try groups.encode(value, forKey: GroupName(stringValue: name)) }
        try container.encode(dictionary, forKey: .dictionary)
        try container.encode(dictionaryModifiedAt, forKey: .dictionaryModifiedAt)
        try container.encode(tombstones, forKey: .tombstones)
    }
}

extension SyncDocument: CustomStringConvertible, CustomDebugStringConvertible {
    // ユーザー辞書の語を含むので，ログには数だけを出す
    public var description: String { "SyncDocument(groups: \(groups.count), dictionary: \(dictionary.count) 語)" }
    public var debugDescription: String { description }
}
