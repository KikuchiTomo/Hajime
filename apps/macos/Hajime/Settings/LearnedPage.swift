import HajimeDomain
import SwiftUI

/// 学習のページ．学習するかの設定と，学習した内容の一覧．確定して覚えた語句と，選び直した変換の記録を並べ，選んだものだけを消せる．
/// 入力した内容なので，このページを見せているあいだだけ持つ(SettingsModel.showsLearned)
struct LearnedPage: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        Form {
            Section {
                ResettablePicker(model: model, title: UIStrings.Settings.learning, keyPath: \.learning, label: UIStrings.Settings.label(for:))
                ResettableToggle(model: model, title: UIStrings.Settings.contextLearning, keyPath: \.contextLearning)
            }
            Section(heading: UIStrings.Arrange.learnedList) {
                RuleListEditor(
                    labels: .init(key: UIStrings.Learned.reading, value: UIStrings.Learned.text, empty: UIStrings.Learned.empty),
                    items: Self.items(model.learnedEntries),
                    problem: { _, _ in nil },
                    save: { _, _, _ in false },
                    remove: { items in
                        let picked = Set(items.map(\.id))
                        model.removeLearned(model.learnedEntries.enumerated().filter { picked.contains(String($0.offset)) }.map(\.element))
                    },
                    keysAreUnique: false,
                    tableHeight: DesignTokens.Size.Settings.userDictionaryTableHeight
                )
                .readOnly()
                Button(UIStrings.Arrange.clearLearned, role: .destructive) { model.resetLearning() }
                    .accessibilityLabel(UIStrings.Settings.resetLearning)
            }
        }
        .formStyle(.grouped)
    }

    /// 行の番号を ID にする(同じ読みと語句の行が，覚えた語句と選び直しの両方にあることがある)
    private static func items(_ entries: [LearnedEntry]) -> [RuleItem] {
        entries.enumerated().map { index, entry in
            let value = switch entry.kind {
            case .phrase: entry.text
            case .correction(let rejected): UIStrings.Learned.correction(from: rejected, to: entry.text)
            }
            return RuleItem(id: String(index), key: entry.reading, value: value, badge: UIStrings.Learned.count(entry.count))
        }
    }
}
