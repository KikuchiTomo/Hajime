import HajimeDomain
import SwiftUI

/// 学習した内容の一覧．確定して覚えた語句と，選び直した変換の記録を並べ，選んだものだけを消せる．
/// 入力した内容なので，このページを開いたときにだけ読み，閉じたら捨てる
struct LearnedPage: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        Form {
            Section {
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
            } footer: {
                Text(UIStrings.Learned.note).font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .onAppear { model.refreshLearned() }
        .onDisappear { model.forgetListedLearned() }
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
