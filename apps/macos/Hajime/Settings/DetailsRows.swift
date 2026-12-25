import HajimeDomain
import SwiftUI

/// 節の下に置く「詳細設定」．細かい調整の項目を入れ，押すと出し入れする．
/// ページを開くたびに閉じ，検索の言葉に合う項目が入っているものだけを開いておく(SettingsNavigation)．
/// 中に既定から変えた項目があれば，閉じていても見出しに「変更あり」を出す
enum SettingsDetails: CaseIterable, Hashable {
    case characters, inputMode
    case live, rereading, prediction, suggestion
    case tree, grid, meaning
    case model, special, association
    case correction, exceptions
    case language, englishWords
    case emoji
    case palette
    case macros

    var page: SettingsView.Page {
        switch self {
        case .characters, .inputMode: .input
        case .live, .rereading, .prediction, .suggestion: .live
        case .tree, .grid, .meaning: .candidates
        case .model, .special, .association: .conversion
        case .correction, .exceptions: .correction
        case .language, .englishWords: .language
        case .emoji: .symbols
        case .palette: .palette
        case .macros: .commands
        }
    }

    /// 節の名前(見出し．無ければ 1 つ目の項目の名前)．どの詳細設定かを読み上げで伝える
    var section: String {
        switch self {
        case .characters: UIStrings.Arrange.punctuationAndSymbols
        case .inputMode: UIStrings.Arrange.inputMode
        case .live: UIStrings.Menu.liveConversion
        case .prediction: UIStrings.Arrange.prediction
        case .suggestion: UIStrings.Choice.suggestionDisplay
        case .tree: UIStrings.Arrange.tree
        case .grid: UIStrings.Arrange.listAndGrid
        case .meaning: UIStrings.Arrange.meaning
        case .model: UIStrings.Arrange.precisionAndOrder
        case .special: UIStrings.Settings.specialConversion
        case .rereading: UIStrings.Arrange.uncertain
        case .association: UIStrings.Association.enabled
        case .correction: UIStrings.Choice.typoCorrection
        case .exceptions: UIStrings.Features.exceptions
        case .language: UIStrings.Features.languageJudging
        case .englishWords: UIStrings.Arrange.englishCandidates
        case .emoji: UIStrings.Settings.emojiSection
        case .palette: UIStrings.Palette.look
        case .macros: UIStrings.Extras.macrosSection
        }
    }

    /// 中にある項目の，省かない名前(検索に使う)
    var names: [String] {
        switch self {
        case .characters: [UIStrings.Choice.yenKey, UIStrings.Settings.numberSeparators, UIStrings.Settings.alphanumericHyphen, UIStrings.Settings.spaceWidth, UIStrings.Settings.numberWidth, UIStrings.More.alphabetWidth]
        case .inputMode: [UIStrings.More.modeIndicatorDuration]
        case .live: [UIStrings.More.liveConversionDelay, UIStrings.More.liveConversionSkipLength]
        case .prediction: [UIStrings.Choice.predictionDelay, UIStrings.Choice.predictionPrefersHistory, UIStrings.Choice.predictionFromCorrection,
                           UIStrings.Choice.hiddenPredictions]
        case .suggestion: [UIStrings.More.suggestionSkipCount]
        case .tree: [UIStrings.Choice.branchSegments, UIStrings.Choice.branchWindowWidth, UIStrings.Choice.branchShrinkDelay, UIStrings.Choice.branchStartsOnTrunk,
                     UIStrings.Choice.convertingArrowStyle, UIStrings.Choice.branchHintsAlways]
        case .grid: [UIStrings.More.gridColumns, UIStrings.More.expandsGridOnPaging]
        case .meaning: [UIStrings.Settings.meaningPlacement, UIStrings.Settings.meaningSenseLimit, UIStrings.Settings.showsPartOfSpeech,
                        UIStrings.Settings.showsUsageExamples, UIStrings.Settings.showsHomophones]
        case .model: [UIStrings.Settings.aiUsage, UIStrings.Settings.nihongoKitEnabled, UIStrings.Settings.zenzaiEnabled, UIStrings.Settings.jinenEnabled,
                      UIStrings.Settings.jinenModel]
        case .special: [UIStrings.Settings.numberFormGrouped, UIStrings.Settings.numberFormCircled, UIStrings.Settings.numberFormParenthesized,
                        UIStrings.Settings.numberFormKanji, UIStrings.Settings.numberFormRoman, UIStrings.Settings.valueConversion]
        case .rereading: [UIStrings.More.rereadingDelay, UIStrings.More.dimsAgreedText]
        case .association: [UIStrings.Association.limit, UIStrings.Association.dictionaries]
        case .correction: [UIStrings.Features.correctsEnglish, UIStrings.Features.correctsJapanese, UIStrings.Features.correctsRepeatedKeys,
                           UIStrings.More.correctionDelay, UIStrings.More.reviewCorrectionTimeout, UIStrings.More.lateCorrectionTimeout]
        case .exceptions: [UIStrings.More.remembersRejectedCorrections]
        case .language: [UIStrings.Features.avoidsOffensive, UIStrings.More.englishSkipLength, UIStrings.Features.languageRules]
        case .englishWords: [UIStrings.Extras.otherEnglishWordPosition, UIStrings.Extras.otherEnglishWordMinimumLength, UIStrings.Extras.englishTerms]
        case .emoji: [UIStrings.Settings.emojiCandidatePosition, UIStrings.Settings.emojiCandidateCount, UIStrings.Settings.showsEmojiNames]
        case .palette: [UIStrings.Palette.cellSize, UIStrings.Palette.frequentRows, UIStrings.Palette.showsUnicodeName, UIStrings.Palette.showsReadings,
                        UIStrings.Palette.showsShortcodes, UIStrings.Palette.showsCodePoints]
        case .macros: [UIStrings.Extras.macroShortcuts]
        }
    }

    /// 検索の言葉に合う項目の入っている，そのページの詳細設定
    static func matching(_ query: String, on page: SettingsView.Page?) -> Set<SettingsDetails> {
        let query = query.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return [] }
        return Set(allCases.filter { details in
            details.page == page && details.names.contains { $0.localizedCaseInsensitiveContains(query) }
        })
    }
}

/// 「詳細設定」の見出しと，開いているあいだの中の行．Form の Section の終わりに置く．
/// 設定の画面の外で描くとき(見本の書き出し)は開いておく
struct DetailsRows<Content: View>: View {
    @ObservedObject var model: SettingsModel
    @Environment(SettingsNavigation.self) private var navigation: SettingsNavigation?
    let details: SettingsDetails
    /// 中の項目が既定と違うか(1 つずつ．変更ありの印に使う)
    let changes: [SettingsChange]
    @ViewBuilder let content: () -> Content

    private var isOpen: Bool { navigation?.openDetails.contains(details) ?? true }

    var body: some View {
        let isChanged = changes.contains { $0.isChanged(model) }
        Button { navigation?.toggle(details) } label: {
            HStack(spacing: DesignTokens.Size.Space.inline) {
                Image(systemName: "chevron.right")
                    .rotationEffect(.degrees(isOpen ? 90 : 0))
                    .foregroundStyle(.secondary)
                    .imageScale(.small)
                Text(UIStrings.Arrange.details)
                Spacer()
                if isChanged { Text(UIStrings.Features.changed).font(.caption).foregroundStyle(.secondary) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel([details.section, UIStrings.Arrange.details, isChanged ? UIStrings.Features.changed : ""].filter { !$0.isEmpty }.joined(separator: "、"))
        .accessibilityValue(isOpen ? UIStrings.Dictionaries.hideDetails : UIStrings.Dictionaries.showDetails)
        if isOpen { content() }
    }
}

/// 開いている「詳細設定」の中の一覧などを，別の Section として置く
struct DetailsSections<Content: View>: View {
    @Environment(SettingsNavigation.self) private var navigation: SettingsNavigation?
    let details: SettingsDetails
    @ViewBuilder let content: () -> Content

    var body: some View {
        if navigation?.openDetails.contains(details) ?? true { content() }
    }
}

/// 設定の項目が既定と違うかを調べるもの．読む画面は，その項目だけを監視する
@MainActor
struct SettingsChange {
    let isChanged: (SettingsModel) -> Bool

    /// 項目の値の一部だけで決めるとき
    init(_ isChanged: @escaping (SettingsModel) -> Bool) {
        self.isChanged = isChanged
    }

    init<Value: Equatable>(_ keyPath: KeyPath<HajimeDomain.Settings, Value>) {
        isChanged = { $0.settings[keyPath] != DefaultSettings.settings[keyPath: keyPath] }
    }
}
