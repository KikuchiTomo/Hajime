import HajimeDomain

extension SettingsView {
    /// 左の一覧の見出し．システム設定と同じく，近い項目をまとめて見出しを付ける
    enum Group: CaseIterable {
        case input, dictionary, data, about

        var title: String {
            switch self {
            case .input: UIStrings.Settings.inputGroup
            case .dictionary: UIStrings.Settings.dictionaryGroup
            case .data: UIStrings.Settings.dataGroup
            case .about: UIStrings.Settings.aboutGroup
            }
        }

        var pages: [Page] { Page.allCases.filter { $0.group == self } }
    }

    /// 左の一覧の項目．システム設定と同じく，左で選んだ項目を右に出す(上のタブには収まらない)．並びは左の一覧の並び
    enum Page: CaseIterable, Hashable {
        case input, live, candidates, conversion, correction, language, romaji, keys, apps, appearance, dictionary, symbols, palette, commands, learned, usage, sync, backup, about

        var group: Group {
            switch self {
            case .input, .live, .candidates, .conversion, .correction, .language, .romaji, .keys, .apps, .appearance: .input
            case .dictionary, .symbols, .palette, .commands: .dictionary
            case .learned, .usage, .sync, .backup: .data
            case .about: .about
            }
        }

        var title: String {
            switch self {
            case .input: UIStrings.Settings.inputTab
            case .live: UIStrings.Arrange.livePage
            case .candidates: UIStrings.Arrange.candidatesPage
            case .conversion: UIStrings.Arrange.conversionPage
            case .correction: UIStrings.Features.correctionPage
            case .language: UIStrings.Features.languagePage
            case .symbols: UIStrings.Arrange.emojiAndSymbolsPage
            case .palette: UIStrings.Arrange.palettePage
            case .keys: UIStrings.Keys.tab
            case .dictionary: UIStrings.Settings.dictionaryTab
            case .commands: UIStrings.Arrange.commandsPage
            case .romaji: UIStrings.Settings.romajiTab
            case .apps: UIStrings.Settings.appsTab
            case .appearance: UIStrings.Settings.appearanceTab
            case .learned: UIStrings.Arrange.learningPage
            case .usage: UIStrings.Settings.usageTab
            case .sync: UIStrings.Sync.page
            case .backup: UIStrings.More.backup
            case .about: UIStrings.More.about
            }
        }

        /// SF Symbols の名前．文字の形の記号(textformat.abc など)は言語によって「あいう」に変わり，ほかの画像と揃わないので使わない
        var symbol: String {
            switch self {
            case .input: "keyboard"
            case .live: "bolt"
            case .candidates: "list.bullet"
            case .conversion: "character.book.closed.ja"
            case .correction: "wand.and.stars"
            case .language: "character.bubble"
            case .symbols: "arrow.right.square"
            case .palette: "face.smiling"
            case .keys: "command"
            case .dictionary: "text.book.closed"
            case .commands: "terminal"
            case .romaji: "tablecells"
            case .apps: "nosign.app"
            case .appearance: "paintbrush"
            case .learned: "brain"
            case .usage: "chart.line.uptrend.xyaxis"
            case .sync: "arrow.triangle.2.circlepath"
            case .backup: "externaldrive"
            case .about: "info.circle"
            }
        }

        /// 検索で見つけるための言葉．ページの名前に加え，そのページにある項目の名前と，画面に出さない別の呼び方
        var keywords: [String] { itemNames + detailNames + aliases }

        /// 「詳細設定」の中の項目の名前
        private var detailNames: [String] { SettingsDetails.allCases.filter { $0.page == self }.flatMap(\.names) }

        /// 前の名前などの，画面に出さない呼び方
        private var aliases: [String] {
            switch self {
            case .input: UIStrings.SearchAlias.input
            case .live: UIStrings.SearchAlias.live
            case .candidates: UIStrings.SearchAlias.candidates
            case .conversion: UIStrings.SearchAlias.conversion
            case .symbols: UIStrings.SearchAlias.symbols
            case .learned: UIStrings.SearchAlias.learned
            case .correction: UIStrings.SearchAlias.correction
            case .language: UIStrings.SearchAlias.language
            case .palette: UIStrings.SearchAlias.palette
            case .keys: UIStrings.SearchAlias.keys
            case .apps: UIStrings.SearchAlias.apps
            case .dictionary: UIStrings.SearchAlias.dictionary
            case .appearance: UIStrings.SearchAlias.appearance
            case .usage: UIStrings.SearchAlias.usage
            default: []
            }
        }

        /// そのページにある項目の名前
        private var itemNames: [String] {
            switch self {
            case .input: [UIStrings.Choice.inputStyle, UIStrings.Choice.englishInputLiveConversion, UIStrings.Choice.thumbShiftKeys, UIStrings.Choice.thumbShiftLayout,
                 UIStrings.Choice.thumbShiftWindow, UIStrings.Choice.keyboardLayout, UIStrings.Arrange.punctuationAndSymbols, UIStrings.Settings.punctuation,
                 UIStrings.Settings.brackets, UIStrings.Settings.slash, UIStrings.Settings.autoClosingBrackets, UIStrings.Settings.alphanumericSpacing,
                 UIStrings.Settings.numberSeparators, UIStrings.Settings.alphanumericHyphen, UIStrings.More.shiftStartsAlphabet, UIStrings.Settings.cyclesLetterCase,
                 UIStrings.Settings.punctuationCommits, UIStrings.Settings.questionExclamationCommits, UIStrings.Features.keypadDirect, UIStrings.Settings.keypadCalculation,
                 UIStrings.Settings.showsModeIndicator]
            case .live: [UIStrings.Menu.liveConversion, UIStrings.Choice.readingWindow, UIStrings.Choice.predictionDisplay, UIStrings.Choice.predictionKeepsComposing,
                 UIStrings.Choice.suggestionDisplay]
            case .candidates: [UIStrings.Choice.presentation, UIStrings.Choice.initialFocus, UIStrings.Settings.numberKeySelection, UIStrings.Choice.segmentEditEnterKeepsConverting, UIStrings.Choice.keyHints,
                 UIStrings.Arrange.tree, UIStrings.More.branchCandidates, UIStrings.Choice.fewerItems, UIStrings.More.listCandidates,
                 UIStrings.Choice.variantRow, UIStrings.More.listSegmentAlternatives, UIStrings.More.contextualSegmentCandidates, UIStrings.Settings.candidateReranking,
                 UIStrings.Settings.homophoneNotes]
            case .conversion: [UIStrings.Settings.zenzaiModel, UIStrings.Features.okurigana, UIStrings.Features.prefersKatakana, UIStrings.Settings.specialConversion,
                 UIStrings.Settings.dateConversion, UIStrings.Features.calculation, UIStrings.Features.postalCode, UIStrings.Settings.numberFormConversion,
                 UIStrings.Settings.proofreading, UIStrings.Settings.misuseNotes, UIStrings.More.rereading, UIStrings.Association.enabled,
                 UIStrings.Association.hint]
            case .correction: [UIStrings.Choice.typoCorrection, UIStrings.More.correctionSensitivity, UIStrings.More.showsSuggestions, UIStrings.Features.misreadings,
                 UIStrings.Extras.looseReadings, UIStrings.Extras.phoneticSpelling, UIStrings.Features.exceptions, UIStrings.Features.rules,
                 UIStrings.Extras.handShift]
            case .language: [UIStrings.Features.usesContext, UIStrings.Extras.englishTermCandidates, UIStrings.Extras.englishWordCandidates, UIStrings.Extras.commonEnglishWordPosition,
                 UIStrings.Features.englishWords, UIStrings.Features.japaneseWords, UIStrings.Features.languageRules, UIStrings.Extras.englishTerms,
                 UIStrings.Features.tryLanguage, UIStrings.Choice.label(for: .englishAuto)]
            case .symbols: [UIStrings.Settings.emojiConversion, UIStrings.Settings.emojiWordConversion, UIStrings.Settings.symbolConversion, UIStrings.Settings.latexConversion,
                 UIStrings.Features.symbolKeys, UIStrings.Features.sequences, UIStrings.Features.readings]
            case .palette: [UIStrings.Palette.enabled, UIStrings.Palette.emojiKey, UIStrings.Palette.symbolKey, UIStrings.Palette.kaomojiKey,
                 UIStrings.Palette.kanjiKey, UIStrings.Palette.closesAfterInsert, UIStrings.Palette.recordsHistory, UIStrings.Palette.clearHistory,
                 UIStrings.Palette.columns, UIStrings.Palette.rows, UIStrings.Palette.scale, UIStrings.Palette.showsPreview,
                 UIStrings.Features.handwriting]
            // コマンドと状態の名前でも見つける(「全角空白」「英数」「切り替え」で キー設定 を出す)
            case .keys: [UIStrings.Keys.presetMenu] + KeymapCommand.allCases.map(UIStrings.Keys.label(for:))
                + KeymapState.allCases.map(UIStrings.Keys.label(for:)) + KeymapPreset.allCases.map(UIStrings.Keys.label(for:))
            case .dictionary: [UIStrings.Settings.reading, UIStrings.Settings.word, UIStrings.Dictionaries.imported, UIStrings.LinkedDictionaries.title,
                               UIStrings.Extras.dynamicDictionary]
            case .commands: [UIStrings.Extras.launcherCommands, UIStrings.Extras.macrosSection, UIStrings.Extras.conversionMacros,
                              UIStrings.Extras.macroSkipsSameReading, UIStrings.Extras.tryMacros]
            case .appearance: [UIStrings.More.theme, UIStrings.More.customThemes, UIStrings.More.font]
            case .apps: [UIStrings.More.terminalCommands, UIStrings.Settings.escapeSwitchesToDirect, UIStrings.More.restrainsLiveConversionInCode,
                         UIStrings.More.autoDirectModeInGames, UIStrings.More.returnsToDirectInGames]
            case .learned: [UIStrings.Settings.learning, UIStrings.Settings.contextLearning, UIStrings.Settings.resetLearning]
            case .usage: [UIStrings.Settings.recordsUsage]
            case .sync: [UIStrings.Sync.folder, UIStrings.Sync.scopes, UIStrings.Sync.label(for: .dictionary)]
            default: []
            }
        }
    }
}
