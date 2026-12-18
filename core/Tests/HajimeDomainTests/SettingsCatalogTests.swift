import Foundation
import Testing
@testable import HajimeDomain

/// Windows の設定の画面(Rust)が読む，設定の項目の名前と値の範囲・上限の写し(protocol/settings-catalog.json)．
/// 範囲と上限は DefaultSettings だけに書き，Rust には写しを渡す．写しが古くなればこのテストが落ちる．
/// 既定値は写さず，画面がエンジンに頼んで読む(readSettingsFields)．作り直すときは `make settings-catalog`
@Suite("設定の範囲の写し")
struct SettingsCatalogTests {
    private static let writeKey = "HAJIME_WRITE_SETTINGS_CATALOG"

    private static var url: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("protocol/settings-catalog.json")
    }

    private static func range(_ range: ClosedRange<Double>) -> JSONValue {
        .array([.number(range.lowerBound), .number(range.upperBound)])
    }

    private static func range(_ range: ClosedRange<Int>) -> JSONValue {
        .array([.number(Double(range.lowerBound)), .number(Double(range.upperBound))])
    }

    private static func limit(_ value: Int) -> JSONValue { .number(Double(value)) }

    static func catalog() throws -> JSONValue {
        .object([
            "fields": .array(Settings.fieldNames.sorted().map(JSONValue.string)),
            "ranges": .object([
                "candidatesPerPage": range(DefaultSettings.candidatesPerPageRange),
                "candidateGridColumns": range(DefaultSettings.candidateGridColumnsRange),
                "liveConversionDelay": range(DefaultSettings.liveConversionDelayRange),
                "liveConversionSkipLength": range(DefaultSettings.liveConversionSkipLengthRange),
                "suggestionSkipCount": range(DefaultSettings.suggestionSkipCountRange),
                "englishSkipLength": range(DefaultSettings.englishSkipLengthRange),
                "correctionDelay": range(DefaultSettings.correctionDelayRange),
                "rereadingDelay": range(DefaultSettings.rereadingDelayRange),
                "predictionDelay": range(DefaultSettings.predictionDelayRange),
                "reviewCorrectionTimeout": range(DefaultSettings.reviewCorrectionTimeoutRange),
                "lateCorrectionTimeout": range(DefaultSettings.lateCorrectionTimeoutRange),
                "modeIndicatorDuration": range(DefaultSettings.modeIndicatorDurationRange),
                "branchShrinkDelay": range(DefaultSettings.branchShrinkDelayRange),
                "candidateFontSize": range(DefaultSettings.candidateFontSizeRange),
                "customThemeCornerRadius": range(DefaultSettings.customThemeCornerRadiusRange),
                "associationLimit": range(DefaultSettings.associationLimitRange),
                "thumbShiftWindow": range(DefaultSettings.thumbShiftWindowRange),
                "meaningSenseLimit": range(DefaultSettings.meaningSenseLimitRange),
                "branchSegmentsPerGroup": range(DefaultSettings.branchSegmentsPerGroupRange),
                "emojiCandidatePosition": range(DefaultSettings.emojiCandidatePositionRange),
                "emojiCandidateCount": range(DefaultSettings.emojiCandidateCountRange),
                "commonEnglishWordPosition": range(DefaultSettings.englishWordPositionRange),
                "otherEnglishWordPosition": range(DefaultSettings.otherEnglishWordPositionRange),
                "otherEnglishWordMinimumLength": range(DefaultSettings.otherEnglishWordMinimumLengthRange),
                "paletteColumns": range(DefaultSettings.paletteColumnsRange),
                "paletteRows": range(DefaultSettings.paletteRowsRange),
                "paletteCellSize": range(DefaultSettings.paletteCellSizeRange),
                "paletteScale": range(DefaultSettings.paletteScaleRange),
                "paletteFrequentRows": range(DefaultSettings.paletteFrequentRowsRange),
            ]),
            "associationLimitStep": .number(Double(DefaultSettings.associationLimitStep)),
            "thumbShiftWindowStep": .number(Double(DefaultSettings.thumbShiftWindowStep)),
            "paletteCellSizeStep": .number(DefaultSettings.paletteCellSizeStep),
            "paletteScaleStep": .number(DefaultSettings.paletteScaleStep),
            "secondsStep": .number(DefaultSettings.secondsStep),
            "correctionTimeoutStep": .number(DefaultSettings.correctionTimeoutStep),
            "limits": .object([
                "settingsFileBytes": limit(DefaultSettings.maximumSettingsFileBytes),
                "usageFileBytes": limit(DefaultSettings.maximumUsageFileBytes),
                "ruleListFileBytes": limit(DefaultSettings.maximumRuleListFileBytes),
                "userDictionaryFileBytes": limit(DefaultSettings.maximumUserDictionaryFileBytes),
                "profileRuleFileBytes": limit(DefaultSettings.maximumProfileRuleFileBytes),
                "romajiKeysLength": limit(DefaultSettings.maximumRomajiKeysLength),
                "romajiKanaLength": limit(DefaultSettings.maximumRomajiKanaLength),
                "romajiRules": limit(DefaultSettings.maximumRomajiRules),
                "romajiInputLength": limit(DefaultSettings.maximumRomajiInputLength),
                "romajiOutputLength": limit(DefaultSettings.maximumRomajiOutputLength),
                "romajiNextLength": limit(DefaultSettings.maximumRomajiNextLength),
                "romajiTableRows": limit(DefaultSettings.maximumRomajiTableRows),
                "symbolRules": limit(DefaultSettings.maximumSymbolRules),
                "correctionRules": limit(DefaultSettings.maximumCorrectionRules),
                "exceptionLength": limit(DefaultSettings.maximumExceptionLength),
                "wordLanguageEntries": limit(DefaultSettings.maximumWordLanguageEntries),
                "wordLanguageWordLength": limit(DefaultSettings.maximumWordLanguageWordLength),
                "userDictionaryEntries": limit(DefaultSettings.maximumUserDictionaryEntries),
                "commands": limit(DefaultSettings.maximumCommands),
                "macros": limit(DefaultSettings.maximumMacros),
                "userDictionaryReadingLength": limit(DefaultSettings.maximumUserDictionaryReadingLength),
                "userDictionaryWordLength": limit(DefaultSettings.maximumUserDictionaryWordLength),
                "profileRules": limit(DefaultSettings.maximumProfileRules),
                "applicationIdentifierLength": limit(DefaultSettings.maximumApplicationIdentifierLength),
                "customThemes": limit(DefaultSettings.maximumCustomThemes),
                "themeNameLength": limit(DefaultSettings.maximumThemeNameLength),
                "importedDictionaries": limit(DefaultSettings.maximumImportedDictionaries),
                "associationDictionaries": limit(DefaultSettings.maximumAssociationDictionaries),
                "linkedDictionaries": limit(DefaultSettings.maximumLinkedDictionaries),
                "keymapEntries": limit(DefaultSettings.maximumKeymapEntries),
                "correctionRuleTypedMinimum": limit(DefaultSettings.correctionRuleTypedLength.lowerBound),
                "correctionRuleTypedMaximum": limit(DefaultSettings.correctionRuleTypedLength.upperBound),
                "correctionRuleWordLength": limit(DefaultSettings.maximumCorrectionRuleWordLength),
                "symbolSequenceMinimum": limit(DefaultSettings.symbolSequenceInputLength.lowerBound),
                "symbolInputLength": limit(DefaultSettings.symbolSequenceInputLength.upperBound),
                "symbolOutputLength": limit(DefaultSettings.maximumSymbolOutputLength),
                "englishTerms": limit(DefaultSettings.maximumEnglishTerms),
                "englishTermMinimum": limit(DefaultSettings.englishTermLengthRange.lowerBound),
                "englishTermMaximum": limit(DefaultSettings.englishTermLengthRange.upperBound),
                "hiddenPredictions": limit(DefaultSettings.maximumHiddenPredictions),
                "hiddenPredictionLength": limit(DefaultSettings.maximumHiddenPredictionLength),
            ]),
            "timing": .object([
                "responseTimeout": .number(DefaultSettings.settingsAppResponseTimeout),
                "reconnectInterval": .number(DefaultSettings.settingsAppReconnectInterval),
                "fileTimeout": .number(DefaultSettings.settingsAppFileTimeout),
                "linkedDictionaryCheckInterval": .number(DefaultSettings.linkedDictionaryCheckInterval),
            ]),
            // 自動で更新できないときに開く最新のリリースのページ
            "latestReleaseURL": .string(DefaultSettings.latestReleaseURL),
            // 更新の確認(R-19)
            "update": .object([
                "manifestURL": .string(DefaultSettings.updateManifestURL),
                "downloadBaseURL": .string(DefaultSettings.updateDownloadBaseURL),
                "manifestBytes": limit(DefaultSettings.maximumUpdateManifestBytes),
                "packageBytes": limit(DefaultSettings.maximumUpdatePackageBytes),
                "manifestTimeout": .number(DefaultSettings.updateManifestTimeout),
                "downloadTimeout": .number(DefaultSettings.updateDownloadTimeout),
                "notesLength": limit(DefaultSettings.maximumUpdateNotesLength),
                "autoCheckArgument": .string(DefaultSettings.updateAutoCheckArgument),
                "autoCheckInterval": .number(DefaultSettings.updateAutoCheckInterval),
                "noticeFileName": .string(DefaultSettings.updateNoticeFileName),
                "noticeLifetime": .number(DefaultSettings.updateNoticeLifetime),
            ]),
            // 書き出すファイルの既定の名前(一覧の値は protocol の RuleList と同じ名前)
            "exportFileNames": .object(Dictionary(uniqueKeysWithValues: RuleList.allCases.map { ($0.rawValue, JSONValue.string($0.exportFileName)) })),
            // キー設定のコマンドを置ける状態(KeymapCommand.states．「いつでも」はどのコマンドも置ける)．
            // Windows のキー設定は，新しい行の状態に合うコマンドだけを選べるようにする(macOS の KeymapPage)
            "keymapCommandStates": .object(Dictionary(uniqueKeysWithValues: KeymapCommand.allCases.map { command in
                (command.rawValue, JSONValue.array(KeymapState.allCases.filter { command.states.contains($0) }.map { .string($0.rawValue) }))
            })),
        ])
    }

    static func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(catalog()) + Data("\n".utf8)
    }

    @Test("写しが Settings と DefaultSettings に合う")
    func matchesDefaults() throws {
        let expected = try Self.encoded()
        if ProcessInfo.processInfo.environment[Self.writeKey] == "1" {
            try expected.write(to: Self.url)
        }
        let actual = try Data(contentsOf: Self.url)
        #expect(actual == expected, "protocol/settings-catalog.json が古い．make settings-catalog で作り直す")
    }
}
