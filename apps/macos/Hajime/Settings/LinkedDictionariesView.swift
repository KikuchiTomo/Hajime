import HajimeDomain
import SwiftUI

/// リンクしたファイルの一覧．利用者が管理する辞書のファイルを読み取り専用で参照し，更新されたら読み直す．
/// ファイルごとにオン・オフ，単語の数，最後に読んだ時刻，読めなかった理由を出す
struct LinkedDictionariesView: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        Form {
            Section {
                if model.linkedDictionaryRows.isEmpty {
                    Text(UIStrings.LinkedDictionaries.empty).foregroundStyle(.secondary)
                }
                ForEach(model.linkedDictionaryRows) { row in
                    LinkedDictionaryRowView(model: model, row: row)
                }
            } footer: {
                HStack {
                    Button(UIStrings.LinkedDictionaries.addFile) { model.chooseLinkedDictionary() }
                        .disabled(!model.canAddLinkedDictionary)
                    Button(UIStrings.LinkedDictionaries.reload) { model.reloadLinkedDictionaries() }
                        .disabled(model.linkedDictionaryRows.isEmpty)
                    Spacer()
                }
            }
            Section {
                Text(UIStrings.LinkedDictionaries.note).font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .task { await model.watchLinkedDictionaries() }
    }
}

private struct LinkedDictionaryRowView: View {
    @ObservedObject var model: SettingsModel
    let row: LinkedDictionaryRow

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            // ファイルの名前と状態をスイッチのラベルにする(ラベルを隠すと VoiceOver でスイッチを切り替えられない)
            Toggle(isOn: Binding(get: { row.dictionary.isEnabled }, set: { model.setLinkedDictionary(row.dictionary, enabled: $0) })) {
                VStack(alignment: .leading) {
                    Text(URL(fileURLWithPath: row.dictionary.path).lastPathComponent)
                    Text(row.dictionary.path).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    Text(UIStrings.LinkedDictionaries.summary(row.status, isEnabled: row.dictionary.isEnabled)).font(.caption).foregroundStyle(.secondary)
                    if row.dictionary.isEnabled, let failure = row.status.failure {
                        Text(UIStrings.LinkedDictionaries.message(for: failure)).font(.caption).foregroundStyle(.red)
                    }
                }
            }
            .toggleStyle(.switch)
            .help(row.dictionary.path)
            Spacer()
            Button(UIStrings.Settings.remove, role: .destructive) { model.removeLinkedDictionary(row.dictionary) }
        }
    }
}
