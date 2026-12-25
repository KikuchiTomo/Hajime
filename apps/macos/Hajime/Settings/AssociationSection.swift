import HajimeDomain
import SwiftUI

/// 変換のページの連想変換(R-18)の節．連想変換のオン・オフ，候補数，案内と，取り込んだ連想の辞書の一覧
struct AssociationSection: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        Section(heading: UIStrings.Arrange.associative) {
            ResettableToggle(model: model, title: UIStrings.Arrange.associationEnabled, keyPath: \.association, name: UIStrings.Association.enabled)
            ResettableToggle(model: model, title: UIStrings.Arrange.associationHint, keyPath: \.showsAssociationHint, name: UIStrings.Association.hint)
                .disabled(model, unless: \.association)
            DetailsRows(model: model, details: .association, changes: [SettingsChange(\.associationLimit), SettingsChange(\.associationDictionaries)]) {
                ResettableStepper(model: model, title: UIStrings.Arrange.associationLimit, keyPath: \.associationLimit, range: DefaultSettings.associationLimitRange, step: DefaultSettings.associationLimitStep,
                                  name: UIStrings.Association.limit)
                    .disabled(model, unless: \.association)
            }
        }
        DetailsSections(details: .association) { dictionaries }
    }

    /// 連想辞書の一覧．「詳細設定」を開いているあいだだけ出す
    private var dictionaries: some View {
        Section {
            if model.settings.associationDictionaries.isEmpty {
                Text(UIStrings.Association.empty).foregroundStyle(.secondary)
            }
            ForEach(Array(model.settings.associationDictionaries.enumerated()), id: \.element.id) { index, dictionary in
                AssociationDictionaryRow(model: model, dictionary: dictionary, isFirst: index == 0,
                                         isLast: index == model.settings.associationDictionaries.count - 1)
            }
        } header: {
            SettingsHeading(UIStrings.Association.dictionaries)
        } footer: {
            // 一覧についての 1 行は一覧のすぐ下に，読み込めるファイルの見本は取り込むボタンの下に置く
            VStack(alignment: .leading, spacing: DesignTokens.Size.Space.group) {
                Text(UIStrings.Association.note).font(.caption).foregroundStyle(.secondary)
                HStack {
                    Button(UIStrings.Association.importFile) { model.importAssociationFile() }
                        .disabled(model.isImportingDictionary || model.associations == nil)
                    if model.isImportingDictionary { ProgressView().controlSize(.small) }
                    Spacer()
                }
                FileExample(text: UIStrings.Association.fileExample)
            }
        }
    }
}

private struct AssociationDictionaryRow: View {
    @ObservedObject var model: SettingsModel
    let dictionary: AssociationDictionary
    let isFirst: Bool
    let isLast: Bool
    @State private var expanded = false

    var body: some View {
        DictionaryRowHeader(isExpanded: $expanded,
                            isEnabled: Binding(get: { dictionary.isEnabled },
                                               set: { value in model.updateAssociationDictionary(dictionary.id) { $0.isEnabled = value } }),
                            name: dictionary.name, summary: UIStrings.Association.summary(dictionary), isFirst: isFirst, isLast: isLast) {
            model.moveAssociationDictionary(dictionary, by: $0)
        }
        if expanded {
            TextField(UIStrings.Dictionaries.name, text: Binding(get: { dictionary.name },
                                                                 set: { value in model.updateAssociationDictionary(dictionary.id) { $0.name = value } }))
            // 同梱の辞書は取り込み直しも削除もできない(使わないときはオフにする)
            if !dictionary.isBundled {
                HStack {
                    Button(UIStrings.Dictionaries.reimport) { model.importAssociationFile(replacing: dictionary) }
                        .disabled(model.isImportingDictionary)
                    Spacer()
                    Button(UIStrings.Settings.remove, role: .destructive) { model.removeAssociationDictionary(dictionary) }
                }
            }
        }
    }
}

/// 読み込めるファイルの中身の見本(1 行)．ファイルの行のまま等幅の字で書く．押せない飾りなので，ホバーで色を変えない
private struct FileExample: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.caption.monospaced())
            .foregroundStyle(.secondary)
            .padding(.horizontal, DesignTokens.Size.Settings.previewChipPaddingX)
            .padding(.vertical, DesignTokens.Size.Settings.previewChipPaddingY)
            .background(.quaternary, in: RoundedRectangle(cornerRadius: DesignTokens.Size.Settings.previewChipRadius))
    }
}
