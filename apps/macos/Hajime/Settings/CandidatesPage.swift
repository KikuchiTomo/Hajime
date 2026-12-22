import HajimeDomain
import SwiftUI

/// 候補のページ．候補の表示のしかたと操作，ツリー表示・一覧と表・意味の表示
struct CandidatesPage: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        Form {
            Section(heading: UIStrings.Arrange.display) {
                ResettablePicker(model: model, title: UIStrings.Arrange.presentation, keyPath: \.candidatePresentation, name: UIStrings.Choice.presentation, label: UIStrings.Choice.label(for:))
                ResettableToggle(model: model, title: UIStrings.Arrange.keyHints, keyPath: \.showsKeyHints, name: UIStrings.Choice.keyHints)
            }
            Section(heading: UIStrings.Arrange.operation) {
                ResettablePicker(model: model, title: UIStrings.Choice.initialFocus, keyPath: \.initialFocus, label: UIStrings.Choice.label(for:))
                ResettableToggle(model: model, title: UIStrings.Arrange.numberKeySelection, keyPath: \.numberKeySelection, name: UIStrings.Settings.numberKeySelection)
                ResettableToggle(model: model, title: UIStrings.Arrange.segmentEditKeepsConverting, keyPath: \.segmentEditEnterKeepsConverting, name: UIStrings.Choice.segmentEditEnterKeepsConverting)
            }
            Section(heading: UIStrings.Arrange.tree) {
                ResettableStepper(model: model, title: UIStrings.Arrange.branchCandidates, keyPath: \.branchCandidatesPerPage, range: DefaultSettings.candidatesPerPageRange, name: UIStrings.More.branchCandidates)
                ResettableToggle(model: model, title: UIStrings.Arrange.fewerItems, keyPath: \.showsFewerItems, name: UIStrings.Choice.fewerItems)
                DetailsRows(model: model, details: .tree, changes: [SettingsChange(\.branchSegmentsPerGroup), SettingsChange(\.branchWindowWidth), SettingsChange(\.branchShrinkDelay), SettingsChange(\.branchStartsOnTrunk), SettingsChange(\.convertingArrowStyle), SettingsChange(\.alwaysShowsBranchHints)]) {
                    ResettableStepper(model: model, title: UIStrings.Arrange.branchSegments, keyPath: \.branchSegmentsPerGroup, range: DefaultSettings.branchSegmentsPerGroupRange, name: UIStrings.Choice.branchSegments,
                                      value: UIStrings.Choice.branchSegmentCount)
                    ResettablePicker(model: model, title: UIStrings.Arrange.branchWidth, keyPath: \.branchWindowWidth, name: UIStrings.Choice.branchWindowWidth, label: UIStrings.Choice.label(for:))
                    ResettableRow(model: model, keyPath: \.branchShrinkDelay) {
                        SecondsSlider(title: UIStrings.Arrange.branchShrinkDelay, value: model.binding(\.branchShrinkDelay), range: DefaultSettings.branchShrinkDelayRange, name: UIStrings.Choice.branchShrinkDelay)
                    }
                    ResettableToggle(model: model, title: UIStrings.Arrange.branchStartsOnTrunk, keyPath: \.branchStartsOnTrunk, name: UIStrings.Choice.branchStartsOnTrunk)
                    NotedRow {
                        ResettablePicker(model: model, title: UIStrings.Choice.convertingArrowStyle, keyPath: \.convertingArrowStyle, label: UIStrings.Choice.label(for:))
                    } note: {
                        ConvertingArrowNote(model: model)
                    }
                    ResettableToggle(model: model, title: UIStrings.Arrange.branchHintsAlways, keyPath: \.alwaysShowsBranchHints, name: UIStrings.Choice.branchHintsAlways)
                        .disabled(model, unless: \.showsKeyHints)
                }
            }
            BuiltLater(stage: 1) {
                Section(heading: UIStrings.Arrange.listAndGrid) {
                    ResettableStepper(model: model, title: UIStrings.Arrange.listCandidates, keyPath: \.listCandidatesPerPage, range: DefaultSettings.candidatesPerPageRange, name: UIStrings.More.listCandidates)
                    ResettableToggle(model: model, title: UIStrings.Arrange.variantRow, keyPath: \.showsVariantRow, name: UIStrings.Choice.variantRow)
                    ExampleToggle(model: model, title: UIStrings.Arrange.listSegmentAlternatives, keyPath: \.listSegmentAlternatives,
                                  example: UIStrings.More.listSegmentAlternativesExample, name: UIStrings.More.listSegmentAlternatives)
                    DetailsRows(model: model, details: .grid, changes: [SettingsChange(\.candidateGridColumns), SettingsChange(\.expandsGridOnPaging)]) {
                        // 表に展開したときの大きさ(一覧の候補数の行 × 列数)を値に出す
                        ResettableStepper(model: model, title: UIStrings.More.gridColumns, keyPath: \.candidateGridColumns, range: DefaultSettings.candidateGridColumnsRange,
                                          value: { [model] in UIStrings.More.gridSize(rows: model.settings.listCandidatesPerPage, columns: $0) })
                        ResettableToggle(model: model, title: UIStrings.More.expandsGridOnPaging, keyPath: \.expandsGridOnPaging)
                    }
                }
            }
            BuiltLater(stage: 2) {
                Section(heading: UIStrings.Arrange.meaning) {
                    ResettableToggle(model: model, title: UIStrings.Arrange.meaningEnabled, keyPath: \.homophoneNotes, name: UIStrings.Settings.homophoneNotes)
                    DetailsRows(model: model, details: .meaning, changes: [SettingsChange(\.meaningPlacement), SettingsChange(\.meaningSenseLimit), SettingsChange(\.showsPartOfSpeech), SettingsChange(\.showsUsageExamples), SettingsChange(\.showsHomophones)]) {
                        Group {
                            ResettablePicker(model: model, title: UIStrings.Arrange.meaningPlacement, keyPath: \.meaningPlacement, name: UIStrings.Settings.meaningPlacement, label: UIStrings.Settings.label(for:))
                            ResettableStepper(model: model, title: UIStrings.Arrange.meaningSenseLimit, keyPath: \.meaningSenseLimit, range: DefaultSettings.meaningSenseLimitRange, name: UIStrings.Settings.meaningSenseLimit)
                            ResettableToggle(model: model, title: UIStrings.Settings.showsPartOfSpeech, keyPath: \.showsPartOfSpeech)
                            ResettableToggle(model: model, title: UIStrings.Settings.showsUsageExamples, keyPath: \.showsUsageExamples)
                            ResettableToggle(model: model, title: UIStrings.Settings.showsHomophones, keyPath: \.showsHomophones)
                        }
                        .disabled(model, unless: \.homophoneNotes)
                    }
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
            Text(UIStrings.Choice.convertingArrowNote)
        }
    }
}
