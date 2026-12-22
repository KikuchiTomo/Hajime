import HajimeDomain

extension SettingsView {
    /// 左の一覧の見出し．システム設定と同じく，近い項目をまとめて見出しを付ける
    enum Group: CaseIterable {
        case input, dictionary, appearance, data, about

        var title: String {
            switch self {
            case .input: UIStrings.Settings.inputGroup
            case .dictionary: UIStrings.Settings.dictionaryGroup
            case .appearance: UIStrings.Settings.appearanceGroup
            case .data: UIStrings.Settings.dataGroup
            case .about: UIStrings.Settings.aboutGroup
            }
        }

        var pages: [Page] { Page.allCases.filter { $0.group == self } }
    }

    /// 左の一覧の項目．システム設定と同じく，左で選んだ項目を右に出す(上のタブには収まらない)．並びは左の一覧の並び
    enum Page: CaseIterable, Hashable {
        case input, conversion, correction, language, romaji, keys, apps, dictionary, symbols, palette, commands, appearance, learned, usage, sync, backup, about

        var group: Group {
            switch self {
            case .input, .conversion, .correction, .language, .romaji, .keys, .apps: .input
            case .dictionary, .symbols, .palette, .commands: .dictionary
            case .appearance: .appearance
            case .learned, .usage, .sync, .backup: .data
            case .about: .about
            }
        }

        var title: String {
            switch self {
            case .input: UIStrings.Settings.inputTab
            case .conversion: UIStrings.Settings.conversionTab
            case .correction: UIStrings.Features.correctionPage
            case .language: UIStrings.Features.languagePage
            case .symbols: UIStrings.Features.symbolsPage
            case .palette: UIStrings.Palette.page
            case .keys: UIStrings.Keys.tab
            case .dictionary: UIStrings.Settings.dictionaryTab
            case .commands: UIStrings.Extras.commandsPage
            case .romaji: UIStrings.Settings.romajiTab
            case .apps: UIStrings.Settings.appsTab
            case .appearance: UIStrings.Settings.appearanceTab
            case .learned: UIStrings.Learned.page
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
            case .conversion: "character.book.closed.ja"
            case .correction: "wand.and.stars"
            case .language: "character.bubble"
            case .symbols: "arrow.right.square"
            case .palette: "face.smiling"
            case .keys: "command"
            case .dictionary: "text.book.closed"
            case .commands: "bolt.horizontal"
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
        var keywords: [String] { itemNames + aliases }

        /// 前の名前などの，画面に出さない呼び方
        private var aliases: [String] {
            switch self {
            case .input: UIStrings.SearchAlias.input
            case .conversion: UIStrings.SearchAlias.conversion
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
            case .input: [UIStrings.Choice.inputStyle, UIStrings.Choice.keyboardLayout, UIStrings.Settings.punctuation, UIStrings.Settings.autoClosingBrackets, UIStrings.Settings.alphanumericSpacing, UIStrings.Features.keypadDirect,
                          UIStrings.Settings.numberSeparators, UIStrings.Settings.alphanumericHyphen, UIStrings.Settings.questionExclamationCommits,
                          UIStrings.Settings.keypadCalculation, UIStrings.Settings.cyclesLetterCase]
            case .conversion: [UIStrings.Menu.liveConversion, UIStrings.Choice.presentation, UIStrings.Choice.initialFocus, UIStrings.Choice.convertingArrowStyle, UIStrings.Features.okurigana, UIStrings.Features.prefersKatakana,
                               UIStrings.Choice.suggestionDisplay, UIStrings.Choice.predictionDisplay, UIStrings.Choice.hiddenPredictions, UIStrings.More.typo, UIStrings.More.showsSuggestions,
                               UIStrings.Features.calculation, UIStrings.Features.postalCode, UIStrings.Features.handwriting,
                               UIStrings.Settings.dateConversion, UIStrings.Settings.emojiConversion, UIStrings.Settings.emojiWordConversion, UIStrings.Settings.emojiCandidatePosition,
                               UIStrings.Settings.emojiCandidateCount, UIStrings.Settings.showsEmojiNames, UIStrings.Settings.latexConversion,
                               UIStrings.Settings.numberFormConversion, UIStrings.Settings.valueConversion, UIStrings.Association.enabled,
                               UIStrings.Association.limit, UIStrings.Association.dictionaries]
            case .correction: [UIStrings.Features.exceptions, UIStrings.Features.rules, UIStrings.Features.correctsEnglish, UIStrings.Features.misreadings,
                               UIStrings.Extras.handShift, UIStrings.Extras.looseReadings, UIStrings.Extras.phoneticSpelling]
            case .language: [UIStrings.Features.englishWords, UIStrings.Features.japaneseWords, UIStrings.Features.languageRules,
                             UIStrings.Features.tryLanguage, UIStrings.Choice.label(for: .englishAuto), UIStrings.Extras.englishTermsSection,
                             UIStrings.Extras.englishTerms, UIStrings.Extras.englishWordCandidates, UIStrings.Extras.commonEnglishWordPosition,
                             UIStrings.Extras.otherEnglishWordPosition, UIStrings.Extras.otherEnglishWordMinimumLength]
            case .symbols: [UIStrings.Features.symbolKeys, UIStrings.Features.sequences, UIStrings.Features.readings]
            case .palette: [UIStrings.Palette.enabled, UIStrings.Palette.emojiKey, UIStrings.Palette.symbolKey, UIStrings.Palette.kaomojiKey, UIStrings.Palette.kanjiKey,
                             UIStrings.Palette.closesAfterInsert,
                            UIStrings.Palette.recordsHistory, UIStrings.Palette.clearHistory, UIStrings.Palette.columns, UIStrings.Palette.rows,
                            UIStrings.Palette.cellSize, UIStrings.Palette.frequentRows, UIStrings.Palette.showsPreview, UIStrings.Palette.showsUnicodeName,
                            UIStrings.Palette.showsReadings, UIStrings.Palette.showsShortcodes, UIStrings.Palette.showsCodePoints]
            // コマンドと状態の名前でも見つける(「全角空白」「英数」「切り替え」で キー設定 を出す)
            case .keys: [UIStrings.Keys.presetMenu] + KeymapCommand.allCases.map(UIStrings.Keys.label(for:))
                + KeymapState.allCases.map(UIStrings.Keys.label(for:)) + KeymapPreset.allCases.map(UIStrings.Keys.label(for:))
            case .dictionary: [UIStrings.Settings.reading, UIStrings.Settings.word, UIStrings.Dictionaries.imported, UIStrings.LinkedDictionaries.title,
                               UIStrings.Extras.dynamicDictionary]
            case .commands: [UIStrings.Extras.launcherCommands, UIStrings.Extras.macrosSection, UIStrings.Extras.conversionMacros,
                              UIStrings.Extras.macroSkipsSameReading, UIStrings.Extras.tryMacros]
            case .appearance: [UIStrings.More.theme, UIStrings.More.customThemes, UIStrings.More.font]
            case .learned: [UIStrings.Settings.learning, UIStrings.Settings.resetLearning]
            case .sync: [UIStrings.Sync.folder, UIStrings.Sync.scopes, UIStrings.Sync.label(for: .dictionary)]
            default: []
            }
        }
    }
}
