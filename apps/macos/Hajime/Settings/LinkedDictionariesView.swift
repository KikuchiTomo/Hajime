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
                VStack(alignment: .leading, spacing: DesignTokens.Size.Space.group) {
                    HStack {
                        Button(UIStrings.LinkedDictionaries.addFile) { model.chooseLinkedDictionary() }
                            .disabled(!model.canAddLinkedDictionary)
                        Button(UIStrings.LinkedDictionaries.reload) { model.reloadLinkedDictionaries() }
                            .disabled(model.linkedDictionaryRows.isEmpty || model.isReadingLinkedDictionaries)
                        if model.isReadingLinkedDictionaries { ProgressView().controlSize(.small) }
                        Spacer()
                    }
                    Text(UIStrings.LinkedDictionaries.note).font(.caption).foregroundStyle(.secondary)
                }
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
                    // ファイルの名前は 1 行目に必ず出す．フォルダは収まらなければ先頭を省き，ファイルに近い側を残す
                    Text(file.lastPathComponent)
                    Text(file.deletingLastPathComponent().path).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.head)
                    Text(UIStrings.LinkedDictionaries.summary(row.status, isEnabled: row.dictionary.isEnabled)).font(.caption).foregroundStyle(.secondary)
                    if row.dictionary.isEnabled, let failure = row.status.failure {
                        Text(UIStrings.LinkedDictionaries.message(for: failure)).font(.caption).foregroundStyle(.red)
                    }
                }
            }
            .toggleStyle(.switch)
            .help(row.dictionary.path)
            .disabled(model.isReadingLinkedDictionaries)
            Spacer()
            Button(UIStrings.Settings.remove, role: .destructive) { model.removeLinkedDictionary(row.dictionary) }
                .disabled(model.isReadingLinkedDictionaries)
        }
    }

    private var file: URL { URL(fileURLWithPath: row.dictionary.path) }
}
