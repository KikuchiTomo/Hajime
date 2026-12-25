import HajimeDomain
import SwiftUI

/// 設定の画面．項目の一覧は apps/docs-site/content/docs/settings.md
struct SettingsView: View {
    static let size = NSSize(width: DesignTokens.Size.Settings.windowWidth, height: DesignTokens.Size.Settings.windowHeight)
    @ObservedObject var model: SettingsModel
    let sync: SyncCoordinator
    /// 開いているページ．ウィンドウの外(計測など)からも切り替えられるように持ち出す
    @Bindable var navigation: SettingsNavigation
    private var page: Page? { navigation.page }

    @State private var query = ""

    var body: some View {
        NavigationSplitView {
            SettingsSidebar(query: query, selection: $navigation.page)
                .navigationSplitViewColumnWidth(DesignTokens.Size.Settings.sidebarWidth)
                // 左の一覧を畳むボタンは要らない(見出しに重なる)
                .toolbar(removing: .sidebarToggle)
                .searchable(text: $query, placement: .sidebar, prompt: UIStrings.Features.search)
        } detail: {
            SettingsPageStack(current: page ?? .input) { AnyView(detail(for: $0)) }
                .navigationTitle((page ?? .input).title)
        }
        .frame(width: Self.size.width, height: Self.size.height)
        // 一度開いたページは隠すだけで作ったまま残る(SettingsPageStack)ので，ページの onAppear では読み直せない
        // 「詳細設定」はページを開くたびに閉じ，検索の言葉に合う項目が入っているものだけを開いておく
        .onChange(of: page, initial: true) { _, page in
            model.showsLearned = page == .learned
            navigation.openDetails = SettingsDetails.matching(query, on: page)
        }
        .onChange(of: query) { _, query in navigation.openDetails.formUnion(SettingsDetails.matching(query, on: page)) }
        // ページの中のボタンからほかのページへ移れるようにする(パレットの「キー設定を開く」)
        .environment(navigation)
        .alert(model.message ?? "", isPresented: Binding(get: { model.message != nil }, set: { if !$0 { model.message = nil } })) {
            Button(UIStrings.Settings.ok) { model.message = nil }
        }
        // 辞書のファイルを取り込む前に中身を見せる(どのページから取り込んでも同じシート)
        .sheet(item: $model.pendingImport) { pending in
            ImportPreviewSheet(pending: pending, commit: { model.commitImport(pending) }, cancel: { model.pendingImport = nil })
        }
    }

    /// ページの中身(見本の書き出しでも，ページの全体を描くのに使う)
    @ViewBuilder
    func detail(for page: Page) -> some View {
        switch page {
        case .input: InputTab(model: model)
        case .live: LiveConversionPage(model: model)
        case .candidates: CandidatesPage(model: model)
        case .conversion: ConversionTab(model: model)
        case .correction: CorrectionPage(model: model)
        case .language: WordLanguagePage(model: model)
        case .symbols: SymbolsPage(model: model)
        case .palette: PalettePage(model: model)
        case .keys: KeymapPage(model: model)
        case .dictionary: DictionaryPage(model: model)
        case .commands: CommandsPage(model: model, bookmarks: model.commandBookmarks)
        case .romaji: RomajiPage(model: model)
        case .apps: ExclusionsPage(model: model)
        case .appearance: AppearancePage(model: model)
        case .learned: LearnedPage(model: model)
        case .usage: UsageTab(model: model)
        case .sync: SyncPage(sync: sync)
        case .backup: BackupPage(model: model)
        case .about: AboutPage(model: model)
        }
    }
}

/// 設定の画面の見本(初期設定ウィザードの舞台に縮めて出す)．本物と同じ左の一覧とページで，押しても何も起こさない
struct SettingsPreview: View {
    @ObservedObject var model: SettingsModel
    let sync: SyncCoordinator
    let page: SettingsView.Page

    var body: some View {
        let navigation = SettingsNavigation(page: page)
        HStack(spacing: 0) {
            SettingsSidebar(query: "", selection: .constant(page)).frame(width: DesignTokens.Size.Settings.sidebarWidth)
            Divider()
            SettingsView(model: model, sync: sync, navigation: navigation).detail(for: page).environment(navigation)
        }
        .frame(width: SettingsView.size.width, height: SettingsView.size.height)
        .background(Color(nsColor: .windowBackgroundColor))
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// 左の一覧．見出しごとにまとめ，検索の言葉を含むページだけを並べる
struct SettingsSidebar: View {
    let query: String
    @Binding var selection: SettingsView.Page?

    var body: some View {
        List(selection: $selection) {
            ForEach(SettingsView.Group.allCases, id: \.self) { group in
                let pages = pages(in: group)
                if !pages.isEmpty {
                    Section(group.title) {
                        ForEach(pages, id: \.self) { page in
                            Label(page.title, systemImage: page.symbol)
                        }
                    }
                }
            }
        }
    }

    private func pages(in group: SettingsView.Group) -> [SettingsView.Page] {
        guard !query.isEmpty else { return group.pages }
        return group.pages.filter { page in ([page.title] + page.keywords).contains { $0.localizedCaseInsensitiveContains(query) } }
    }
}

/// 設定の画面で開いているページ
@MainActor @Observable
final class SettingsNavigation {
    var page: SettingsView.Page?
    /// 開いている「詳細設定」．画面の中だけの状態で，設定には保存しない
    var openDetails: Set<SettingsDetails> = []

    init(page: SettingsView.Page = .input) {
        self.page = page
    }

    /// 「詳細設定」を開け閉めする
    func toggle(_ details: SettingsDetails) {
        openDetails.formSymmetricDifference([details])
    }
}

/// 列挙の値を選ぶ項目．values を渡さなければすべての値を並べる．
/// example を渡すと，名前のすぐ後ろにその値で出る見本をタグの形で添える(titleWidth はタグの左の端をそろえる名前の幅．ExampleToggle と同じ)
struct ChoicePicker<Value: Hashable & CaseIterable>: View where Value.AllCases: RandomAccessCollection {
    let title: String
    let selection: Binding<Value>
    var values: [Value] = Array(Value.allCases)
    /// 選択肢を見出しの付いた組に分ける．空なら分けずに values を並べる
    var groups: [(title: String, values: [Value])] = []
    var example: (reading: String, candidate: String)?
    var titleWidth: CGFloat?
    let label: (Value) -> String

    var body: some View {
        Picker(selection: selection) {
            if groups.isEmpty {
                ForEach(values, id: \.self) { Text(label($0)).tag($0) }
            } else {
                ForEach(groups.indices, id: \.self) { index in
                    Section(groups[index].title) { ForEach(groups[index].values, id: \.self) { Text(label($0)).tag($0) } }
                }
            }
        } label: {
            if let example {
                HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Size.Space.group) {
                    Text(title).frame(minWidth: titleWidth, alignment: .leading)
                    CandidateExample(reading: example.reading, candidate: example.candidate)
                }
            } else {
                Text(title)
            }
        }
    }
}

/// 入力のページ
private struct InputTab: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        Form {
            Section(heading: UIStrings.Arrange.inputStyleSection) {
                InputStyleRows(model: model)
            }
            Section(heading: UIStrings.Arrange.punctuationAndSymbols) {
                ResettablePicker(model: model, title: UIStrings.Settings.punctuation, keyPath: \.punctuation, label: UIStrings.Settings.label(for:))
                ResettablePicker(model: model, title: UIStrings.Settings.brackets, keyPath: \.brackets, label: UIStrings.Settings.label(for:))
                ResettablePicker(model: model, title: UIStrings.Settings.slash, keyPath: \.slash, label: UIStrings.Settings.label(for:))
                ResettableToggle(model: model, title: UIStrings.Settings.autoClosingBrackets, keyPath: \.autoClosingBrackets)
                ResettablePicker(model: model, title: UIStrings.Arrange.alphanumericSpacing, keyPath: \.alphanumericSpacing, name: UIStrings.Settings.alphanumericSpacing, label: UIStrings.Settings.label(for:))
                DetailsRows(model: model, details: .characters, changes: [SettingsChange(\.yenKey), SettingsChange(\.numberSeparators), SettingsChange(\.alphanumericHyphen), SettingsChange(\.spaceWidth), SettingsChange(\.numberWidth), SettingsChange(\.alphabetWidth)]) {
                    ResettablePicker(model: model, title: UIStrings.Choice.yenKey, keyPath: \.yenKey, label: UIStrings.Choice.label(for:))
                    ExampleToggle(model: model, title: UIStrings.Arrange.numberSeparators, keyPath: \.numberSeparators,
                                  example: UIStrings.Settings.numberSeparatorsExample, titleWidth: exampleTitleWidth, name: UIStrings.Settings.numberSeparators)
                    ExampleToggle(model: model, title: UIStrings.Arrange.alphanumericHyphen, keyPath: \.alphanumericHyphen,
                                  example: UIStrings.Settings.alphanumericHyphenExample, titleWidth: exampleTitleWidth, name: UIStrings.Settings.alphanumericHyphen)
                    ResettablePicker(model: model, title: UIStrings.Settings.spaceWidth, keyPath: \.spaceWidth, label: UIStrings.Settings.label(for:))
                    ResettablePicker(model: model, title: UIStrings.Settings.numberWidth, keyPath: \.numberWidth, label: UIStrings.Settings.label(for:))
                    ResettablePicker(model: model, title: UIStrings.More.alphabetWidth, keyPath: \.alphabetWidth, label: UIStrings.Settings.label(for:))
                }
            }
            BuiltLater(stage: 1) {
                Section(heading: UIStrings.Arrange.letters) {
                    NotedRow(UIStrings.More.shiftStartsAlphabetNote) {
                        ResettableToggle(model: model, title: UIStrings.More.shiftStartsAlphabet, keyPath: \.shiftStartsAlphabet)
                    }
                    ResettableToggle(model: model, title: UIStrings.Arrange.cyclesLetterCase, keyPath: \.cyclesLetterCase, name: UIStrings.Settings.cyclesLetterCase)
                }
                Section(heading: UIStrings.Arrange.commit) {
                    ResettableToggle(model: model, title: UIStrings.Arrange.punctuationCommits, keyPath: \.punctuationCommits, name: UIStrings.Settings.punctuationCommits)
                    ResettableToggle(model: model, title: UIStrings.Arrange.questionExclamationCommits, keyPath: \.questionExclamationCommits, name: UIStrings.Settings.questionExclamationCommits)
                }
                Section(heading: UIStrings.Arrange.keypad) {
                    ResettableToggle(model: model, title: UIStrings.Arrange.keypadDirect, keyPath: \.keypadDirect, name: UIStrings.Features.keypadDirect)
                    ResettableToggle(model: model, title: UIStrings.Arrange.keypadCalculation, keyPath: \.keypadCalculation, name: UIStrings.Settings.keypadCalculation)
                }
            }
            BuiltLater(stage: 2) {
                Section(heading: UIStrings.Arrange.inputMode) {
                    ResettableToggle(model: model, title: UIStrings.Arrange.showsModeIndicator, keyPath: \.showsModeIndicator, name: UIStrings.Settings.showsModeIndicator)
                    DetailsRows(model: model, details: .inputMode, changes: [SettingsChange(\.modeIndicatorDuration)]) {
                        ResettableRow(model: model, keyPath: \.modeIndicatorDuration) {
                            SecondsSlider(title: UIStrings.Arrange.modeIndicatorDuration, value: model.binding(\.modeIndicatorDuration), range: DefaultSettings.modeIndicatorDurationRange, name: UIStrings.More.modeIndicatorDuration)
                        }
                            .disabled(model, unless: \.showsModeIndicator)
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    /// 見本のタグの左の端をそろえる
    private var exampleTitleWidth: CGFloat {
        ExampleToggle.titleWidth([UIStrings.Arrange.numberSeparators, UIStrings.Arrange.alphanumericHyphen])
    }
}

/// 入力方式とキー配列．英字入力と親指シフト入力の項目は，その入力方式を選んだときだけ出す
private struct InputStyleRows: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        let style = model.settings.inputStyle
        // 英字入力(自動)を選んだときだけ，名前のすぐ後ろに打った英文が日本語になる見本を出す
        let titleWidth = ExampleToggle.titleWidth([UIStrings.Arrange.inputStyle, UIStrings.Choice.englishInputLiveConversion])
        InputStylePicker(model: model, titleWidth: titleWidth)
        if style == .english {
            ExampleToggle(model: model, title: UIStrings.Choice.englishInputLiveConversion, keyPath: \.englishInputLiveConversion,
                          example: UIStrings.Choice.englishInputLiveConversionExample, titleWidth: titleWidth)
        }
        if style == .thumbShift {
            ResettablePicker(model: model, title: UIStrings.Choice.thumbShiftKeys, keyPath: \.thumbShiftKeys, label: UIStrings.Choice.label(for:))
            ResettablePicker(model: model, title: UIStrings.Choice.thumbShiftLayout, keyPath: \.thumbShiftLayout, groups: UIStrings.Choice.thumbShiftLayoutGroups,
                             label: UIStrings.Choice.label(for:))
            ResettableStepper(model: model, title: UIStrings.Choice.thumbShiftWindow, keyPath: \.thumbShiftWindow, range: DefaultSettings.thumbShiftWindowRange,
                              step: DefaultSettings.thumbShiftWindowStep, value: UIStrings.Choice.milliseconds)
        }
        ResettablePicker(model: model, title: UIStrings.Choice.keyboardLayout, keyPath: \.keyboardLayout, label: UIStrings.Choice.label(for:))
    }
}

/// 入力方式を選ぶ項目．英字入力(自動)を選んだときだけ見本を添えるので，選んだ値はこの行が読む
private struct InputStylePicker: View {
    @ObservedObject var model: SettingsModel
    let titleWidth: CGFloat

    var body: some View {
        ResettablePicker(model: model, title: UIStrings.Arrange.inputStyle, keyPath: \.inputStyle,
                         example: model.settings.inputStyle == .englishAuto ? UIStrings.Choice.englishAutoExample : nil, titleWidth: titleWidth, name: UIStrings.Choice.inputStyle,
                         label: UIStrings.Choice.label(for:))
    }
}

/// 変換のページ．精度と並び順，表記，特殊変換，表現の指摘，連想変換
private struct ConversionTab: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        Form {
            Section(heading: UIStrings.Arrange.precisionAndOrder) {
                NotedRow {
                    ResettablePicker(model: model, title: UIStrings.Settings.zenzaiModel, keyPath: \.zenzaiModel, label: UIStrings.Settings.label(for:))
                        .disabled(model, unless: \.zenzaiEnabled)
                } note: {
                    ZenzaiCombinedNote(model: model)
                }
                ResettableToggle(model: model, title: UIStrings.Arrange.segmentOrder, keyPath: \.contextualSegmentCandidates, name: UIStrings.More.contextualSegmentCandidates)
                ResettableToggle(model: model, title: UIStrings.Arrange.candidateOrder, keyPath: \.candidateReranking, name: UIStrings.Settings.candidateReranking)
                DetailsRows(model: model, details: .model, changes: [SettingsChange(\.aiUsage), SettingsChange(\.nihongoKitEnabled), SettingsChange(\.zenzaiEnabled),
                                                                     SettingsChange(\.jinenEnabled), SettingsChange(\.jinenModel)]) {
                    ResettablePicker(model: model, title: UIStrings.Settings.aiUsage, keyPath: \.aiUsage, label: UIStrings.Settings.label(for:))
                    ResettableToggle(model: model, title: UIStrings.Settings.nihongoKitEnabled, keyPath: \.nihongoKitEnabled)
                        .disabled(model, when: \.aiUsage, is: .never)
                    ResettableToggle(model: model, title: UIStrings.Settings.zenzaiEnabled, keyPath: \.zenzaiEnabled)
                        .disabled(model, when: \.aiUsage, is: .never)
                    ResettableToggle(model: model, title: UIStrings.Settings.jinenEnabled, keyPath: \.jinenEnabled)
                        .disabled(model, when: \.aiUsage, is: .never)
                    ResettablePicker(model: model, title: UIStrings.Settings.jinenModel, keyPath: \.jinenModel) { choice in
                        UIStrings.Settings.label(for: choice, automaticResult: model.automaticJinenModel?())
                    }
                    .disabled(model, when: \.aiUsage, is: .never)
                    .disabled(model, unless: \.jinenEnabled)
                }
            }
            Section(heading: UIStrings.Features.notation) {
                ResettablePicker(model: model, title: UIStrings.Features.okurigana, keyPath: \.okuriganaStyle, label: UIStrings.Features.label(for:))
                ResettableToggle(model: model, title: UIStrings.Features.prefersKatakana, keyPath: \.prefersKatakana)
            }
            Section(heading: UIStrings.Settings.specialConversion) {
                ResettableToggle(model: model, title: UIStrings.Arrange.date, keyPath: \.dateConversion, name: UIStrings.Settings.dateConversion)
                ResettableToggle(model: model, title: UIStrings.Features.calculation, keyPath: \.calculation)
                ResettableToggle(model: model, title: UIStrings.Arrange.postalCode, keyPath: \.postalCodeConversion, name: UIStrings.Features.postalCode)
                ResettableToggle(model: model, title: UIStrings.Arrange.numberForms, keyPath: \.numberFormConversion, name: UIStrings.Settings.numberFormConversion)
                DetailsRows(model: model, details: .special, changes: [SettingsChange(\.numberFormGrouped), SettingsChange(\.numberFormCircled), SettingsChange(\.numberFormParenthesized), SettingsChange(\.numberFormKanji), SettingsChange(\.numberFormRoman), SettingsChange(\.valueConversion)]) {
                    Group {
                        ResettableToggle(model: model, title: UIStrings.Settings.numberFormGrouped, keyPath: \.numberFormGrouped)
                        ResettableToggle(model: model, title: UIStrings.Settings.numberFormCircled, keyPath: \.numberFormCircled)
                        ResettableToggle(model: model, title: UIStrings.Arrange.parenthesizedNumbers, keyPath: \.numberFormParenthesized, name: UIStrings.Settings.numberFormParenthesized)
                        ResettableToggle(model: model, title: UIStrings.Settings.numberFormKanji, keyPath: \.numberFormKanji)
                        ResettableToggle(model: model, title: UIStrings.Settings.numberFormRoman, keyPath: \.numberFormRoman)
                    }
                    .disabled(model, unless: \.numberFormConversion)
                    ResettableToggle(model: model, title: UIStrings.Arrange.values, keyPath: \.valueConversion, name: UIStrings.Settings.valueConversion)
                }
            }
            BuiltLater(stage: 1) {
                Section(heading: UIStrings.Arrange.expression) {
                    ResettableToggle(model: model, title: UIStrings.Arrange.proofreading, keyPath: \.proofreading, name: UIStrings.Settings.proofreading)
                    ResettableToggle(model: model, title: UIStrings.Arrange.misuse, keyPath: \.misuseNotes, name: UIStrings.Settings.misuseNotes)
                }
            }
            BuiltLater(stage: 2) {
                AssociationSection(model: model)
            }
        }
        .formStyle(.grouped)
    }
}

/// Zenzai の 2 つのモデルを合わせて使う設定のときだけ出す注記
private struct ZenzaiCombinedNote: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        if model.settings.zenzaiModel == .combined {
            Text(UIStrings.Settings.zenzaiCombinedNote)
        }
    }
}

extension ProfileRule: @retroactive Identifiable {
    public var id: Self { self }
}

/// 使い方の記録．回数だけを端末の中に持つ
private struct UsageTab: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        let counts = model.usageCounts
        Form {
            Section {
                NotedRow(UIStrings.Settings.usageNote) {
                    ResettableToggle(model: model, title: UIStrings.Settings.recordsUsage, keyPath: \.recordsUsage)
                }
            }
            Section(heading: UIStrings.Settings.usageTab) {
                LabeledContent(UIStrings.Settings.firstCandidateRate, value: counts.firstCandidateRate.map { "\(Int(($0 * 100).rounded()))%" } ?? "-")
                LabeledContent(UIStrings.Settings.commits, value: "\(counts.commits)")
                LabeledContent(UIStrings.Settings.conversionsOpened, value: "\(counts.conversionsOpened)")
                LabeledContent(UIStrings.Settings.segmentsChanged, value: "\(counts.segmentsChanged)")
                LabeledContent(UIStrings.Settings.readingCorrections, value: "\(counts.readingCorrections) / \(counts.readingCorrectionsUndone)")
                LabeledContent(UIStrings.Settings.englishCorrections, value: "\(counts.englishCorrections) / \(counts.englishCorrectionsUndone)")
            }
            Section {
                Button(UIStrings.Settings.resetUsage, role: .destructive) { model.resetUsage() }
            }
        }
        .formStyle(.grouped)
    }
}

/// 秒で値を選ぶ項目．今の値を右に出す．動かしている間は保存せず，手を離したときに保存する(1 段ごとに設定のファイルを書き直さない)
struct SecondsSlider: View {
    /// 刻みに合わせた値．スライダーは刻みを浮動小数点で足していくので，そのままでは 1.5000000000000002 のように
    /// 範囲の上の端を少し越えた値や 0.30000000000000004 を保存してしまう．刻みの逆数を掛けて丸め，範囲に収める
    static func snapped(_ value: Double, step: Double, in range: ClosedRange<Double>) -> Double {
        let scale = step < 1 ? (1 / step).rounded() : 1 / step
        return min(max((value * scale).rounded() / scale, range.lowerBound), range.upperBound)
    }

    let title: String
    let value: Binding<Double>
    let range: ClosedRange<Double>
    var step = DefaultSettings.secondsStep
    /// 読み上げの名前(ResettableStepper と同じ)
    var name: String?
    @State private var editing: Double?

    var body: some View {
        LabeledContent(title) {
            HStack {
                Slider(value: Binding(get: { editing ?? value.wrappedValue }, set: { editing = $0 }), in: range, step: step) { isEditing in
                    guard !isEditing, let editing else { return }
                    value.wrappedValue = Self.snapped(editing, step: step, in: range)
                    self.editing = nil
                }
                .frame(width: DesignTokens.Size.Settings.secondsSliderWidth)
                .accessibilityLabel(name ?? title)
                Text(UIStrings.More.seconds(editing ?? value.wrappedValue)).monospacedDigit()
                    .frame(width: DesignTokens.Size.Settings.secondsLabelWidth, alignment: .trailing)
            }
        }
    }
}
