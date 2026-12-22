import HajimeDomain
import SwiftUI

/// 打ち間違いの補正の決まり(R-02)．直すものの種類，直さない語，置き換えの決まり
struct CorrectionPage: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        Form {
            Section(heading: UIStrings.Arrange.correctionSection) {
                ResettablePicker(model: model, title: UIStrings.Arrange.correctionScope, keyPath: \.typoCorrection, name: UIStrings.Choice.typoCorrection, label: UIStrings.Choice.label(for:))
                ResettablePicker(model: model, title: UIStrings.More.correctionSensitivity, keyPath: \.correctionSensitivity, label: UIStrings.More.label(for:))
                    .disabled(model, unless: \.typoCorrection, is: .standard)
                ResettableToggle(model: model, title: UIStrings.More.showsSuggestions, keyPath: \.showsSuggestions)
                    .disabled(model, unless: \.typoCorrection, is: .standard)
                DetailsRows(model: model, details: .correction, changes: [SettingsChange(\.correction.english), SettingsChange(\.correction.japanese), SettingsChange(\.correction.repeatedKeys), SettingsChange(\.correctionDelay), SettingsChange(\.reviewCorrectionTimeout), SettingsChange(\.lateCorrectionTimeout)]) {
                    // 修正の対象は，「タイプミスの修正」で選んだ範囲の中でだけ効く(オフなら何も直さず，英単語のみなら日本語は直さない)
                    ResettableToggle(model: model, title: UIStrings.Features.correctsEnglish, keyPath: \.correction.english)
                        .disabled(model, when: \.typoCorrection, is: .off)
                    ResettableToggle(model: model, title: UIStrings.Features.correctsJapanese, keyPath: \.correction.japanese)
                        .disabled(model, unless: \.typoCorrection, is: .standard)
                    ResettableToggle(model: model, title: UIStrings.Features.correctsRepeatedKeys, keyPath: \.correction.repeatedKeys)
                        .disabled(model, unless: \.correctsJapaneseTypos)
                    Group {
                        ResettableRow(model: model, keyPath: \.correctionDelay) {
                            SecondsSlider(title: UIStrings.More.correctionDelay, value: model.binding(\.correctionDelay), range: DefaultSettings.correctionDelayRange)
                        }
                        ResettableRow(model: model, keyPath: \.reviewCorrectionTimeout) {
                            SecondsSlider(title: UIStrings.More.reviewCorrectionTimeout, value: model.binding(\.reviewCorrectionTimeout), range: DefaultSettings.reviewCorrectionTimeoutRange, step: DefaultSettings.correctionTimeoutStep)
                        }
                        ResettableRow(model: model, keyPath: \.lateCorrectionTimeout) {
                            SecondsSlider(title: UIStrings.Arrange.lateCorrectionTimeout, value: model.binding(\.lateCorrectionTimeout), range: DefaultSettings.lateCorrectionTimeoutRange, step: DefaultSettings.correctionTimeoutStep, name: UIStrings.More.lateCorrectionTimeout)
                        }
                    }
                    .disabled(model, unless: \.typoCorrection, is: .standard)
                }
            }
            Section(heading: UIStrings.Arrange.remembered) {
                ResettableToggle(model: model, title: UIStrings.Arrange.misreadings, keyPath: \.misreadings, name: UIStrings.Features.misreadings)
                ExampleToggle(model: model, title: UIStrings.Arrange.looseReadings, keyPath: \.looseReadings,
                              example: UIStrings.Extras.looseReadingsExample, titleWidth: exampleTitleWidth, name: UIStrings.Extras.looseReadings)
                ExampleToggle(model: model, title: UIStrings.Arrange.phoneticSpelling, keyPath: \.phoneticSpelling,
                              example: UIStrings.Extras.phoneticSpellingExample, titleWidth: exampleTitleWidth, name: UIStrings.Extras.phoneticSpelling)
            }
            BuiltLater(stage: 1) {
                Section(heading: UIStrings.Features.exceptions) {
                    RuleListEditor(model: model, spec: .exceptions, labels: .init(
                        key: UIStrings.Features.exceptionPlaceholder, value: nil,
                        empty: UIStrings.Features.exceptionsEmpty))
                    DetailsRows(model: model, details: .exceptions, changes: [SettingsChange(\.remembersRejectedCorrections)]) {
                        ResettableToggle(model: model, title: UIStrings.More.remembersRejectedCorrections, keyPath: \.remembersRejectedCorrections)
                            .disabled(model, unless: \.typoCorrection, is: .standard)
                    }
                }
            }
            BuiltLater(stage: 2) {
                Section(heading: UIStrings.Features.rules) {
                    RuleListEditor(model: model, spec: .correctionRules, labels: .init(
                        key: UIStrings.Features.typed, value: UIStrings.Features.replacement,
                        empty: UIStrings.Features.rulesEmpty))
                }
                Section(heading: UIStrings.Arrange.experimental) {
                    ExampleToggle(model: model, title: UIStrings.Arrange.handShift, keyPath: \.handShiftCorrection,
                                  example: UIStrings.Extras.handShiftExample, name: UIStrings.Extras.handShift)
                        .disabled(model, unless: \.correctsJapaneseTypos)
                }
            }
        }
        .formStyle(.grouped)
    }

    /// 見本のタグを添える行の名前のうちいちばん長いものの幅(タグの左の端を節の中でそろえる)
    private var exampleTitleWidth: CGFloat {
        ExampleToggle.titleWidth([UIStrings.Arrange.looseReadings, UIStrings.Arrange.phoneticSpelling])
    }
}

private extension HajimeDomain.Settings {
    /// 日本語のタイプミスを直すか(同じキーの重なりと手のずれは，その中の種類)
    var correctsJapaneseTypos: Bool {
        typoCorrection == .standard && correction.japanese
    }
}
