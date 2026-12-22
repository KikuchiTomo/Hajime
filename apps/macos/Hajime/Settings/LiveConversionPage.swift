import HajimeDomain
import SwiftUI

/// ライブ変換と予測のページ．入力中に表示するもの(ライブ変換・誤変換の可能性・予測・入力中の候補)
struct LiveConversionPage: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        Form {
            Section(heading: UIStrings.Arrange.live) {
                ResettableToggle(model: model, title: UIStrings.Arrange.liveEnabled, keyPath: \.liveConversion, name: UIStrings.Menu.liveConversion)
                ResettableToggle(model: model, title: UIStrings.Choice.readingWindow, keyPath: \.showsReadingWindow)
                DetailsRows(model: model, details: .live, changes: [SettingsChange(\.liveConversionDelay), SettingsChange(\.liveConversionSkipLength)]) {
                    ResettableRow(model: model, keyPath: \.liveConversionDelay) {
                        SecondsSlider(title: UIStrings.Arrange.liveDelay, value: model.binding(\.liveConversionDelay), range: DefaultSettings.liveConversionDelayRange, name: UIStrings.More.liveConversionDelay)
                    }
                        .disabled(model, unless: \.liveConversion)
                    ResettableStepper(model: model, title: UIStrings.Arrange.liveSkipLength, keyPath: \.liveConversionSkipLength, range: DefaultSettings.liveConversionSkipLengthRange, name: UIStrings.More.liveConversionSkipLength,
                                      value: UIStrings.More.skipLength)
                        .disabled(model, unless: \.liveConversion)
                }
            }
            Section(heading: UIStrings.Arrange.uncertain) {
                ResettableToggle(model: model, title: UIStrings.Arrange.rereading, keyPath: \.rereading, name: UIStrings.More.rereading)
                    .disabled(model, unless: \.liveConversion)
                Text(UIStrings.Arrange.rereadingNote).font(.caption).foregroundStyle(.secondary)
                DetailsRows(model: model, details: .rereading, changes: [SettingsChange(\.rereadingDelay), SettingsChange(\.dimsAgreedText)]) {
                    ResettableRow(model: model, keyPath: \.rereadingDelay) {
                        SecondsSlider(title: UIStrings.Arrange.rereadingDelay, value: model.binding(\.rereadingDelay), range: DefaultSettings.rereadingDelayRange, name: UIStrings.More.rereadingDelay)
                    }
                        .disabled(model, unless: \.rereading)
                    ResettableToggle(model: model, title: UIStrings.Arrange.dimsAgreedText, keyPath: \.dimsAgreedText, name: UIStrings.More.dimsAgreedText)
                        .disabled(model, unless: \.rereading)
                }
            }
            Section(heading: UIStrings.Arrange.prediction) {
                ResettablePicker(model: model, title: UIStrings.Arrange.predictionDisplay, keyPath: \.predictionDisplay, name: UIStrings.Choice.predictionDisplay, label: UIStrings.Choice.label(for:))
                ResettableToggle(model: model, title: UIStrings.Arrange.predictionKeepsComposing, keyPath: \.predictionKeepsComposing, name: UIStrings.Choice.predictionKeepsComposing)
                    .disabled(model, when: \.predictionDisplay, is: .off)
                DetailsRows(model: model, details: .prediction, changes: [SettingsChange(\.predictionDelay), SettingsChange(\.predictionPrefersHistory), SettingsChange(\.predictionFromCorrection), SettingsChange(\.hiddenPredictions)]) {
                    ResettableRow(model: model, keyPath: \.predictionDelay) {
                        SecondsSlider(title: UIStrings.Arrange.predictionDelay, value: model.binding(\.predictionDelay), range: DefaultSettings.predictionDelayRange, name: UIStrings.Choice.predictionDelay)
                    }
                        .disabled(model, unless: \.predictionDisplay, is: .afterPause)
                    ResettableToggle(model: model, title: UIStrings.Arrange.predictionPrefersHistory, keyPath: \.predictionPrefersHistory, name: UIStrings.Choice.predictionPrefersHistory)
                        .disabled(model, when: \.predictionDisplay, is: .off)
                    ResettableToggle(model: model, title: UIStrings.Arrange.predictionFromCorrection, keyPath: \.predictionFromCorrection, name: UIStrings.Choice.predictionFromCorrection)
                        .disabled(model, when: \.predictionDisplay, is: .off)
                }
            }
            DetailsSections(details: .prediction) {
                Section(heading: UIStrings.Choice.hiddenPredictions) {
                    RuleListEditor(model: model, spec: .hiddenPredictions, labels: .init(
                        key: UIStrings.Choice.hiddenPredictionPlaceholder, value: nil,
                        empty: UIStrings.Choice.hiddenPredictionsEmpty))
                }
            }
            Section(heading: UIStrings.Arrange.suggestion) {
                ResettablePicker(model: model, title: UIStrings.Arrange.suggestionDisplay, keyPath: \.suggestionDisplay, name: UIStrings.Choice.suggestionDisplay, label: UIStrings.Choice.label(for:))
                DetailsRows(model: model, details: .suggestion, changes: [SettingsChange(\.suggestionSkipCount)]) {
                    ResettableStepper(model: model, title: UIStrings.Arrange.suggestionSkipCount, keyPath: \.suggestionSkipCount, range: DefaultSettings.suggestionSkipCountRange, name: UIStrings.More.suggestionSkipCount,
                                      value: UIStrings.More.skipCount)
                        .disabled(model, when: \.suggestionDisplay, is: .off)
                }
            }
        }
        .formStyle(.grouped)
    }
}
