/// 初期設定ウィザードで使う設定の名前(pages.json の settings)と，Settings の項目の対応．名前から値を読み書きする．
/// 値の形は設定のファイルと同じ(選ぶ項目は rawValue の文字)．名前が抜けていないことは OnboardingValuesTests で確かめる
struct OnboardingField: Sendable {
    let read: @Sendable (Settings) -> JSONValue
    /// 書けない値(知らない選択肢など)なら変えずに false
    let write: @Sendable (JSONValue, inout Settings) -> Bool

    /// name の項目．値を持たない項目(一覧で編集するもの・複数の値をまとめたもの)は nil
    static func named(_ name: String) -> OnboardingField? {
        toggles[name].map(toggle) ?? integers[name].map(integer) ?? decimals[name].map(decimal) ?? choices[name]
    }

    private typealias Path<Value> = WritableKeyPath<Settings, Value> & Sendable

    private static func toggle(_ path: Path<Bool>) -> OnboardingField {
        OnboardingField(read: { .bool($0[keyPath: path]) }, write: { value, settings in
            guard case .bool(let isOn) = value else { return false }
            settings[keyPath: path] = isOn
            return true
        })
    }

    private static func integer(_ path: Path<Int>) -> OnboardingField {
        OnboardingField(read: { .number(Double($0[keyPath: path])) }, write: { value, settings in
            guard case .number(let number) = value, let whole = Int(exactly: number.rounded()) else { return false }
            settings[keyPath: path] = whole
            return true
        })
    }

    private static func decimal(_ path: Path<Double>) -> OnboardingField {
        OnboardingField(read: { .number($0[keyPath: path]) }, write: { value, settings in
            guard case .number(let number) = value else { return false }
            settings[keyPath: path] = number
            return true
        })
    }

    private static func choice<Value: RawRepresentable & Sendable>(_ path: Path<Value>) -> OnboardingField where Value.RawValue == String {
        OnboardingField(read: { .string($0[keyPath: path].rawValue) }, write: { value, settings in
            guard case .string(let name) = value, let chosen = Value(rawValue: name) else { return false }
            settings[keyPath: path] = chosen
            return true
        })
    }

    private static let toggles: [String: Path<Bool>] = [
        "liveConversion": \.liveConversion, "checksForUpdates": \.checksForUpdates, "englishInputLiveConversion": \.englishInputLiveConversion,
        "wordLanguage.usesContext": \.wordLanguage.usesContext, "wordLanguage.avoidsOffensive": \.wordLanguage.avoidsOffensive,
        "englishWordCandidates": \.englishWordCandidates, "predictionKeepsComposing": \.predictionKeepsComposing, "segmentEditEnterKeepsConverting": \.segmentEditEnterKeepsConverting,
        "predictionPrefersHistory": \.predictionPrefersHistory, "predictionFromCorrection": \.predictionFromCorrection,
        "showsReadingWindow": \.showsReadingWindow, "numberSeparators": \.numberSeparators, "alphanumericHyphen": \.alphanumericHyphen,
        "keypadDirect": \.keypadDirect, "autoClosingBrackets": \.autoClosingBrackets, "punctuationCommits": \.punctuationCommits,
        "questionExclamationCommits": \.questionExclamationCommits, "shiftStartsAlphabet": \.shiftStartsAlphabet,
        "correction.repeatedKeys": \.correction.repeatedKeys, "showsSuggestions": \.showsSuggestions,
        "remembersRejectedCorrections": \.remembersRejectedCorrections, "misreadings": \.misreadings, "looseReadings": \.looseReadings,
        "phoneticSpelling": \.phoneticSpelling, "handShiftCorrection": \.handShiftCorrection, "rereading": \.rereading,
        "dimsAgreedText": \.dimsAgreedText, "proofreading": \.proofreading, "misuseNotes": \.misuseNotes, "showsKeyHints": \.showsKeyHints,
        "alwaysShowsBranchHints": \.alwaysShowsBranchHints, "showsFewerItems": \.showsFewerItems, "branchStartsOnTrunk": \.branchStartsOnTrunk,
        "numberKeySelection": \.numberKeySelection, "expandsGridOnPaging": \.expandsGridOnPaging, "cyclesLetterCase": \.cyclesLetterCase,
        "showsVariantRow": \.showsVariantRow, "homophoneNotes": \.homophoneNotes, "showsPartOfSpeech": \.showsPartOfSpeech,
        "showsUsageExamples": \.showsUsageExamples, "showsHomophones": \.showsHomophones,
        "contextualSegmentCandidates": \.contextualSegmentCandidates, "listSegmentAlternatives": \.listSegmentAlternatives,
        "candidateReranking": \.candidateReranking, "prefersKatakana": \.prefersKatakana, "dateConversion": \.dateConversion,
        "nihongoKitEnabled": \.nihongoKitEnabled, "zenzaiEnabled": \.zenzaiEnabled, "jinenEnabled": \.jinenEnabled,
        "calculation": \.calculation, "keypadCalculation": \.keypadCalculation, "postalCodeConversion": \.postalCodeConversion,
        "numberFormConversion": \.numberFormConversion, "numberFormGrouped": \.numberFormGrouped, "numberFormCircled": \.numberFormCircled,
        "numberFormParenthesized": \.numberFormParenthesized, "numberFormKanji": \.numberFormKanji, "numberFormRoman": \.numberFormRoman,
        "valueConversion": \.valueConversion, "emojiConversion": \.emojiConversion, "emojiWordConversion": \.emojiWordConversion,
        "showsEmojiNames": \.showsEmojiNames, "symbolConversion": \.symbolConversion, "latexConversion": \.latexConversion,
        "englishTermCandidates": \.englishTermCandidates, "association": \.association, "showsAssociationHint": \.showsAssociationHint,
        "conversionMacros": \.conversionMacros, "macroSkipsSameReading": \.macroSkipsSameReading, "launcherCommands": \.launcherCommands,
        "palette": \.palette, "paletteClosesAfterInsert": \.paletteClosesAfterInsert, "paletteRecordsHistory": \.paletteRecordsHistory,
        "paletteShowsPreview": \.paletteShowsPreview, "paletteShowsUnicodeName": \.paletteShowsUnicodeName,
        "paletteShowsReadings": \.paletteShowsReadings, "paletteShowsShortcodes": \.paletteShowsShortcodes,
        "paletteShowsCodePoints": \.paletteShowsCodePoints, "handwriting": \.handwriting, "terminalCommands": \.terminalCommands,
        "restrainsLiveConversionInCode": \.restrainsLiveConversionInCode, "autoDirectModeInGames": \.autoDirectModeInGames,
        "returnsToDirectInGames": \.returnsToDirectInGames, "dynamicDictionary": \.dynamicDictionary, "termDictionary": \.termDictionary,
        "escapeSwitchesToDirect": \.escapeSwitchesToDirect, "showsModeIndicator": \.showsModeIndicator, "contextLearning": \.contextLearning,
        "recordsUsage": \.recordsUsage,
    ]

    private static let integers: [String: Path<Int>] = [
        "liveConversionSkipLength": \.liveConversionSkipLength, "englishSkipLength": \.englishSkipLength,
        "commonEnglishWordPosition": \.commonEnglishWordPosition, "otherEnglishWordPosition": \.otherEnglishWordPosition,
        "otherEnglishWordMinimumLength": \.otherEnglishWordMinimumLength, "suggestionSkipCount": \.suggestionSkipCount,
        "branchCandidatesPerPage": \.branchCandidatesPerPage, "branchSegmentsPerGroup": \.branchSegmentsPerGroup,
        "listCandidatesPerPage": \.listCandidatesPerPage, "candidateGridColumns": \.candidateGridColumns, "meaningSenseLimit": \.meaningSenseLimit,
        "emojiCandidatePosition": \.emojiCandidatePosition, "emojiCandidateCount": \.emojiCandidateCount, "associationLimit": \.associationLimit,
        "paletteFrequentRows": \.paletteFrequentRows, "paletteColumns": \.paletteColumns, "paletteRows": \.paletteRows,
        "thumbShiftWindow": \.thumbShiftWindow,
    ]

    private static let decimals: [String: Path<Double>] = [
        "liveConversionDelay": \.liveConversionDelay, "predictionDelay": \.predictionDelay, "correctionDelay": \.correctionDelay,
        "rereadingDelay": \.rereadingDelay, "branchShrinkDelay": \.branchShrinkDelay, "paletteCellSize": \.paletteCellSize,
        "paletteScale": \.paletteScale, "modeIndicatorDuration": \.modeIndicatorDuration, "candidateFontSize": \.candidateFontSize,
    ]

    private static let choices: [String: OnboardingField] = [
        "inputStyle": choice(\.inputStyle), "candidatePresentation": choice(\.candidatePresentation), "theme": choice(\.theme),
        "predictionDisplay": choice(\.predictionDisplay), "suggestionDisplay": choice(\.suggestionDisplay), "punctuation": choice(\.punctuation),
        "brackets": choice(\.brackets), "slash": choice(\.slash), "yenKey": choice(\.yenKey), "spaceWidth": choice(\.spaceWidth),
        "numberWidth": choice(\.numberWidth), "alphabetWidth": choice(\.alphabetWidth), "alphanumericSpacing": choice(\.alphanumericSpacing),
        "typoCorrection": choice(\.typoCorrection), "correctionSensitivity": choice(\.correctionSensitivity),
        "branchWindowWidth": choice(\.branchWindowWidth), "initialFocus": choice(\.initialFocus),
        "convertingArrowStyle": choice(\.convertingArrowStyle), "meaningPlacement": choice(\.meaningPlacement), "zenzaiModel": choice(\.zenzaiModel),
        "jinenModel": choice(\.jinenModel), "aiUsage": choice(\.aiUsage), "okuriganaStyle": choice(\.okuriganaStyle), "keyboardLayout": choice(\.keyboardLayout),
        "romajiTable": choice(\.romajiTable), "thumbShiftLayout": choice(\.thumbShiftLayout), "thumbShiftKeys": choice(\.thumbShiftKeys),
        "learning": choice(\.learning),
    ]
}
