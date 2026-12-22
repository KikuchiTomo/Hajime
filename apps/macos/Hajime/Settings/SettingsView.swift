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
        .onChange(of: page, initial: true) { _, page in model.showsLearned = page == .learned }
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

    @ViewBuilder
    private func detail(for page: Page) -> some View {
        switch page {
        case .input: InputTab(model: model)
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

    init(page: SettingsView.Page = .input) {
        self.page = page
    }
}

/// 列挙の値を選ぶ項目．values を渡さなければすべての値を並べる．
/// example を渡すと，名前のすぐ後ろにその値で出る見本をタグの形で添える(titleWidth はタグの左の端をそろえる名前の幅．ExampleToggle と同じ)
struct ChoicePicker<Value: Hashable & CaseIterable>: View where Value.AllCases: RandomAccessCollection {
    let title: String
    let selection: Binding<Value>
    var values: [Value] = Array(Value.allCases)
    var example: (reading: String, candidate: String)?
    var titleWidth: CGFloat?
    let label: (Value) -> String

    var body: some View {
        Picker(selection: selection) {
            ForEach(values, id: \.self) { Text(label($0)).tag($0) }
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

private struct InputTab: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        Form {
            Section(UIStrings.Settings.inputStyleSection) {
                // 英字入力(自動)を選んだときだけ，名前のすぐ後ろに打った英文が日本語になる見本を出す
                let titleWidth = ExampleToggle.titleWidth([UIStrings.Choice.inputStyle, UIStrings.Choice.englishInputLiveConversion])
                InputStylePicker(model: model, titleWidth: titleWidth)
                ExampleToggle(model: model, title: UIStrings.Choice.englishInputLiveConversion, keyPath: \.englishInputLiveConversion,
                              example: UIStrings.Choice.englishInputLiveConversionExample, titleWidth: titleWidth)
                    .disabled(model, unless: \.inputStyle, is: .english)
                ResettablePicker(model: model, title: UIStrings.Choice.thumbShiftKeys, keyPath: \.thumbShiftKeys, label: UIStrings.Choice.label(for:))
                    .disabled(model, unless: \.inputStyle, is: .thumbShift)
                ResettablePicker(model: model, title: UIStrings.Choice.thumbShiftLayout, keyPath: \.thumbShiftLayout, label: UIStrings.Choice.label(for:))
                    .disabled(model, unless: \.inputStyle, is: .thumbShift)
                ResettableStepper(model: model, title: UIStrings.Choice.thumbShiftWindow, keyPath: \.thumbShiftWindow, range: DefaultSettings.thumbShiftWindowRange,
                                  step: DefaultSettings.thumbShiftWindowStep, value: UIStrings.Choice.milliseconds)
                    .disabled(model, unless: \.inputStyle, is: .thumbShift)
                // macOS は OS が持つ配列にしか切り替えられない．同期などで持たない配列になっていれば，その値だけ残して表示する
                ResettablePicker(model: model, title: UIStrings.Choice.keyboardLayout, keyPath: \.keyboardLayout,
                                 values: KeyboardLayout.allCases.filter { $0.isProvidedByMacOS || $0 == model.settings.keyboardLayout },
                                 label: UIStrings.Choice.label(for:))
            }
            Section(UIStrings.Settings.characters) {
                ResettablePicker(model: model, title: UIStrings.Settings.punctuation, keyPath: \.punctuation, label: UIStrings.Settings.label(for:))
                ResettablePicker(model: model, title: UIStrings.Settings.brackets, keyPath: \.brackets, label: UIStrings.Settings.label(for:))
                ResettableToggle(model: model, title: UIStrings.Settings.autoClosingBrackets, keyPath: \.autoClosingBrackets)
                ResettablePicker(model: model, title: UIStrings.Settings.slash, keyPath: \.slash, label: UIStrings.Settings.label(for:))
                BuiltLater(stage: 1) {
                    ResettablePicker(model: model, title: UIStrings.Choice.yenKey, keyPath: \.yenKey, label: UIStrings.Choice.label(for:))
                    ResettablePicker(model: model, title: UIStrings.Settings.spaceWidth, keyPath: \.spaceWidth, label: UIStrings.Settings.label(for:))
                    ResettablePicker(model: model, title: UIStrings.Settings.alphanumericSpacing, keyPath: \.alphanumericSpacing, label: UIStrings.Settings.label(for:))
                    ResettablePicker(model: model, title: UIStrings.Settings.numberWidth, keyPath: \.numberWidth, label: UIStrings.Settings.label(for:))
                    ResettablePicker(model: model, title: UIStrings.More.alphabetWidth, keyPath: \.alphabetWidth, label: UIStrings.Settings.label(for:))
                    ResettableToggle(model: model, title: UIStrings.More.shiftStartsAlphabet, keyPath: \.shiftStartsAlphabet)
                    Text(UIStrings.More.shiftStartsAlphabetNote).font(.caption).foregroundStyle(.secondary)
                    ResettableToggle(model: model, title: UIStrings.Settings.numberSeparators, keyPath: \.numberSeparators)
                    ResettableToggle(model: model, title: UIStrings.Settings.alphanumericHyphen, keyPath: \.alphanumericHyphen)
                    ResettableToggle(model: model, title: UIStrings.Features.keypadDirect, keyPath: \.keypadDirect)
                    ResettableToggle(model: model, title: UIStrings.Settings.keypadCalculation, keyPath: \.keypadCalculation)
                }
            }
            BuiltLater(stage: 2) {
                Section(UIStrings.Settings.keys) {
                    ResettableToggle(model: model, title: UIStrings.Settings.punctuationCommits, keyPath: \.punctuationCommits)
                    ResettableToggle(model: model, title: UIStrings.Settings.questionExclamationCommits, keyPath: \.questionExclamationCommits)
                    ResettableToggle(model: model, title: UIStrings.Settings.cyclesLetterCase, keyPath: \.cyclesLetterCase)
                    ResettableToggle(model: model, title: UIStrings.Settings.numberKeySelection, keyPath: \.numberKeySelection)
                    ResettableToggle(model: model, title: UIStrings.Settings.showsModeIndicator, keyPath: \.showsModeIndicator)
                    ResettableRow(model: model, keyPath: \.modeIndicatorDuration) {
                        SecondsSlider(title: UIStrings.More.modeIndicatorDuration, value: model.binding(\.modeIndicatorDuration),
                                      range: DefaultSettings.modeIndicatorDurationRange)
                    }
                    .disabled(model, unless: \.showsModeIndicator)
                }
            }
        }
        .formStyle(.grouped)
    }
}

/// 入力方式を選ぶ項目．英字入力(自動)を選んだときだけ見本を添えるので，選んだ値はこの行が読む
private struct InputStylePicker: View {
    @ObservedObject var model: SettingsModel
    let titleWidth: CGFloat

    var body: some View {
        ResettablePicker(model: model, title: UIStrings.Choice.inputStyle, keyPath: \.inputStyle,
                         example: model.settings.inputStyle == .englishAuto ? UIStrings.Choice.englishAutoExample : nil, titleWidth: titleWidth,
                         label: UIStrings.Choice.label(for:))
    }
}

private struct ConversionTab: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        Form {
            Section(UIStrings.Settings.conversion) {
                ResettableToggle(model: model, title: UIStrings.Menu.liveConversion, keyPath: \.liveConversion)
                ResettablePicker(model: model, title: UIStrings.Choice.presentation, keyPath: \.candidatePresentation, label: UIStrings.Choice.label(for:))
                ResettablePicker(model: model, title: UIStrings.Choice.initialFocus, keyPath: \.initialFocus, label: UIStrings.Choice.label(for:))
                ResettablePicker(model: model, title: UIStrings.Choice.suggestionDisplay, keyPath: \.suggestionDisplay, label: UIStrings.Choice.label(for:))
                ResettableStepper(model: model, title: UIStrings.More.suggestionSkipCount, keyPath: \.suggestionSkipCount, range: DefaultSettings.suggestionSkipCountRange,
                                  value: UIStrings.More.skipCount)
                .disabled(model, when: \.suggestionDisplay, is: .off)
                ResettablePicker(model: model, title: UIStrings.Choice.predictionDisplay, keyPath: \.predictionDisplay, label: UIStrings.Choice.label(for:))
                ResettableRow(model: model, keyPath: \.predictionDelay) {
                    SecondsSlider(title: UIStrings.Choice.predictionDelay, value: model.binding(\.predictionDelay),
                                  range: DefaultSettings.predictionDelayRange)
                }
                .disabled(model, unless: \.predictionDisplay, is: .afterPause)
                ResettableToggle(model: model, title: UIStrings.Choice.predictionKeepsComposing, keyPath: \.predictionKeepsComposing)
                    .disabled(model, when: \.predictionDisplay, is: .off)
                ResettableToggle(model: model, title: UIStrings.Choice.predictionPrefersHistory, keyPath: \.predictionPrefersHistory)
                    .disabled(model, when: \.predictionDisplay, is: .off)
                ResettableToggle(model: model, title: UIStrings.Choice.predictionFromCorrection, keyPath: \.predictionFromCorrection)
                    .disabled(model, when: \.predictionDisplay, is: .off)
                ResettableToggle(model: model, title: UIStrings.Choice.readingWindow, keyPath: \.showsReadingWindow)
                BuiltLater(stage: 1) {
                    ResettableToggle(model: model, title: UIStrings.Choice.variantRow, keyPath: \.showsVariantRow)
                    ResettableToggle(model: model, title: UIStrings.Choice.keyHints, keyPath: \.showsKeyHints)
                    ResettableToggle(model: model, title: UIStrings.Choice.branchHintsAlways, keyPath: \.alwaysShowsBranchHints)
                        .disabled(model, unless: \.showsKeyHints)
                    ResettableToggle(model: model, title: UIStrings.Choice.fewerItems, keyPath: \.showsFewerItems)
                    ResettableToggle(model: model, title: UIStrings.Choice.branchStartsOnTrunk, keyPath: \.branchStartsOnTrunk)
                    ResettablePicker(model: model, title: UIStrings.Choice.convertingArrowStyle, keyPath: \.convertingArrowStyle, label: UIStrings.Choice.label(for:))
                    ConvertingArrowNote(model: model)
                    ResettableStepper(model: model, title: UIStrings.Choice.branchSegments, keyPath: \.branchSegmentsPerGroup,
                                      range: DefaultSettings.branchSegmentsPerGroupRange, value: UIStrings.Choice.branchSegmentCount)
                    ResettablePicker(model: model, title: UIStrings.Choice.branchWindowWidth, keyPath: \.branchWindowWidth, label: UIStrings.Choice.label(for:))
                    ResettableRow(model: model, keyPath: \.branchShrinkDelay) {
                        SecondsSlider(title: UIStrings.Choice.branchShrinkDelay, value: model.binding(\.branchShrinkDelay),
                                      range: DefaultSettings.branchShrinkDelayRange)
                    }
                    ResettableRow(model: model, keyPath: \.liveConversionDelay) {
                        SecondsSlider(title: UIStrings.More.liveConversionDelay, value: model.binding(\.liveConversionDelay),
                                      range: DefaultSettings.liveConversionDelayRange)
                    }
                    .disabled(model, unless: \.liveConversion)
                    ResettableStepper(model: model, title: UIStrings.More.liveConversionSkipLength, keyPath: \.liveConversionSkipLength, range: DefaultSettings.liveConversionSkipLengthRange,
                                      value: UIStrings.More.skipLength)
                    .disabled(model, unless: \.liveConversion)
                }
            }
            BuiltLater(stage: 1) {
                Section(UIStrings.Choice.hiddenPredictions) {
                    RuleListEditor(model: model, spec: .hiddenPredictions, labels: .init(
                        key: UIStrings.Choice.hiddenPredictionPlaceholder, value: nil,
                        empty: UIStrings.Choice.hiddenPredictionsEmpty))
                }
            }
            BuiltLater(stage: 2) {
                Section(UIStrings.More.candidates) {
                    ResettableStepper(model: model, title: UIStrings.More.branchCandidates, keyPath: \.branchCandidatesPerPage, range: DefaultSettings.candidatesPerPageRange)
                    ResettableStepper(model: model, title: UIStrings.More.listCandidates, keyPath: \.listCandidatesPerPage, range: DefaultSettings.candidatesPerPageRange)
                    // 表に広げたときの大きさ(一覧の候補数の行 × 列数)を値に出す
                    ResettableStepper(model: model, title: UIStrings.More.gridColumns, keyPath: \.candidateGridColumns, range: DefaultSettings.candidateGridColumnsRange,
                                      value: { [model] in UIStrings.More.gridSize(rows: model.settings.listCandidatesPerPage, columns: $0) })
                    ResettableToggle(model: model, title: UIStrings.More.expandsGridOnPaging, keyPath: \.expandsGridOnPaging)
                    ResettableToggle(model: model, title: UIStrings.More.contextualSegmentCandidates, keyPath: \.contextualSegmentCandidates)
                    // 見本はこのまとまりに 1 つだけなので名前のすぐ後ろに置く(見出しで区切った「絵文字」の見本とはそろえない)
                    ExampleToggle(model: model, title: UIStrings.More.listSegmentAlternatives, keyPath: \.listSegmentAlternatives,
                                  example: UIStrings.More.listSegmentAlternativesExample)
                }
            }
            BuiltLater(stage: 3) {
                Section(UIStrings.More.typo) {
                    ResettablePicker(model: model, title: UIStrings.Choice.typoCorrection, keyPath: \.typoCorrection, label: UIStrings.Choice.label(for:))
                    ResettableStepper(model: model, title: UIStrings.More.englishSkipLength, keyPath: \.englishSkipLength, range: DefaultSettings.englishSkipLengthRange,
                                      value: UIStrings.More.skipLength)
                    Group {
                        ResettablePicker(model: model, title: UIStrings.More.correctionSensitivity, keyPath: \.correctionSensitivity, label: UIStrings.More.label(for:))
                        ResettableToggle(model: model, title: UIStrings.More.showsSuggestions, keyPath: \.showsSuggestions)
                        ResettableRow(model: model, keyPath: \.correctionDelay) {
                            SecondsSlider(title: UIStrings.More.correctionDelay, value: model.binding(\.correctionDelay), range: DefaultSettings.correctionDelayRange)
                        }
                        ResettableRow(model: model, keyPath: \.reviewCorrectionTimeout) {
                            SecondsSlider(title: UIStrings.More.reviewCorrectionTimeout, value: model.binding(\.reviewCorrectionTimeout),
                                          range: DefaultSettings.reviewCorrectionTimeoutRange, step: DefaultSettings.correctionTimeoutStep)
                        }
                        ResettableRow(model: model, keyPath: \.lateCorrectionTimeout) {
                            SecondsSlider(title: UIStrings.More.lateCorrectionTimeout, value: model.binding(\.lateCorrectionTimeout),
                                          range: DefaultSettings.lateCorrectionTimeoutRange, step: DefaultSettings.correctionTimeoutStep)
                        }
                        ResettableToggle(model: model, title: UIStrings.More.remembersRejectedCorrections, keyPath: \.remembersRejectedCorrections)
                    }
                    .disabled(model, unless: \.typoCorrection, is: .standard)
                }
            }
            BuiltLater(stage: 4) {
                Section(UIStrings.More.rereadingSection) {
                    ResettableToggle(model: model, title: UIStrings.More.rereading, keyPath: \.rereading)
                        .disabled(model, unless: \.liveConversion)
                    ResettableRow(model: model, keyPath: \.rereadingDelay) {
                        SecondsSlider(title: UIStrings.More.rereadingDelay, value: model.binding(\.rereadingDelay), range: DefaultSettings.rereadingDelayRange)
                    }
                    .disabled(model, unless: \.rereading)
                    ResettableToggle(model: model, title: UIStrings.More.dimsAgreedText, keyPath: \.dimsAgreedText)
                        .disabled(model, unless: \.rereading)
                }
                Section(UIStrings.Features.notation) {
                    ResettablePicker(model: model, title: UIStrings.Features.okurigana, keyPath: \.okuriganaStyle, label: UIStrings.Features.label(for:))
                    ResettableToggle(model: model, title: UIStrings.Features.prefersKatakana, keyPath: \.prefersKatakana)
                }
                AssociationSection(model: model)
            }
            BuiltLater(stage: 5) {
                Section(UIStrings.Settings.specialConversion) {
                    ResettableToggle(model: model, title: UIStrings.Features.calculation, keyPath: \.calculation)
                    ResettableToggle(model: model, title: UIStrings.Features.postalCode, keyPath: \.postalCodeConversion)
                    ResettableToggle(model: model, title: UIStrings.Features.handwriting, keyPath: \.handwriting)
                    ResettableToggle(model: model, title: UIStrings.Settings.dateConversion, keyPath: \.dateConversion)
                    ResettableToggle(model: model, title: UIStrings.Settings.misuseNotes, keyPath: \.misuseNotes)
                    ResettableToggle(model: model, title: UIStrings.Settings.proofreading, keyPath: \.proofreading)
                    ResettableToggle(model: model, title: UIStrings.Settings.symbolConversion, keyPath: \.symbolConversion)
                    ResettableToggle(model: model, title: UIStrings.Settings.latexConversion, keyPath: \.latexConversion)
                    ResettableToggle(model: model, title: UIStrings.Settings.valueConversion, keyPath: \.valueConversion)
                }
            }
            BuiltLater(stage: 6) {
                EmojiSection(model: model)
                Section(UIStrings.Settings.numberForms) {
                    ResettableToggle(model: model, title: UIStrings.Settings.numberFormConversion, keyPath: \.numberFormConversion)
                    Group {
                        ResettableToggle(model: model, title: UIStrings.Settings.numberFormGrouped, keyPath: \.numberFormGrouped)
                        ResettableToggle(model: model, title: UIStrings.Settings.numberFormCircled, keyPath: \.numberFormCircled)
                        ResettableToggle(model: model, title: UIStrings.Settings.numberFormParenthesized, keyPath: \.numberFormParenthesized)
                        ResettableToggle(model: model, title: UIStrings.Settings.numberFormKanji, keyPath: \.numberFormKanji)
                        ResettableToggle(model: model, title: UIStrings.Settings.numberFormRoman, keyPath: \.numberFormRoman)
                    }
                    .disabled(model, unless: \.numberFormConversion)
                }
            }
            BuiltLater(stage: 7) {
                Section(UIStrings.Settings.meaning) {
                    ResettableToggle(model: model, title: UIStrings.Settings.homophoneNotes, keyPath: \.homophoneNotes)
                    Group {
                        ResettablePicker(model: model, title: UIStrings.Settings.meaningPlacement, keyPath: \.meaningPlacement, label: UIStrings.Settings.label(for:))
                        ResettableStepper(model: model, title: UIStrings.Settings.meaningSenseLimit, keyPath: \.meaningSenseLimit, range: DefaultSettings.meaningSenseLimitRange)
                        ResettableToggle(model: model, title: UIStrings.Settings.showsPartOfSpeech, keyPath: \.showsPartOfSpeech)
                        ResettableToggle(model: model, title: UIStrings.Settings.showsUsageExamples, keyPath: \.showsUsageExamples)
                        ResettableToggle(model: model, title: UIStrings.Settings.showsHomophones, keyPath: \.showsHomophones)
                    }
                    .disabled(model, unless: \.homophoneNotes)
                }
            }
            BuiltLater(stage: 8) {
                Section(UIStrings.Settings.zenzaiModel) {
                    ResettablePicker(model: model, title: UIStrings.Settings.zenzaiModel, keyPath: \.zenzaiModel, label: UIStrings.Settings.label(for:))
                    ZenzaiCombinedNote(model: model)
                }
                Section {
                    ResettableToggle(model: model, title: UIStrings.Settings.candidateReranking, keyPath: \.candidateReranking)
                }
                Section {
                    ResettablePicker(model: model, title: UIStrings.Settings.jinenModel, keyPath: \.jinenModel) { choice in
                        UIStrings.Settings.label(for: choice, automaticResult: model.automaticJinenModel?())
                    }
                }
                Section(UIStrings.Settings.learning) {
                    ResettablePicker(model: model, title: UIStrings.Settings.learning, keyPath: \.learning, label: UIStrings.Settings.label(for:))
                    ResettableToggle(model: model, title: UIStrings.Settings.contextLearning, keyPath: \.contextLearning)
                    Button(UIStrings.Settings.resetLearning, role: .destructive) { model.resetLearning() }
                }
            }
        }
        .formStyle(.grouped)
    }
}

/// 変換中の → キーを「自動」にしているときだけ出す注記
private struct ConvertingArrowNote: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        if model.settings.convertingArrowStyle == .automatic {
            Text(UIStrings.Choice.convertingArrowNote).font(.caption).foregroundStyle(.secondary)
        }
    }
}

/// Zenzai の 2 つのモデルを合わせて使う設定のときだけ出す注記
private struct ZenzaiCombinedNote: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        if model.settings.zenzaiModel == .combined {
            Text(UIStrings.Settings.zenzaiCombinedNote).font(.caption).foregroundStyle(.secondary)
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
                ResettableToggle(model: model, title: UIStrings.Settings.recordsUsage, keyPath: \.recordsUsage)
                Text(UIStrings.Settings.usageNote).font(.caption).foregroundStyle(.secondary)
            }
            Section(UIStrings.Settings.usageTab) {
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
                Text(UIStrings.More.seconds(editing ?? value.wrappedValue)).monospacedDigit()
                    .frame(width: DesignTokens.Size.Settings.secondsLabelWidth, alignment: .trailing)
            }
        }
    }
}
