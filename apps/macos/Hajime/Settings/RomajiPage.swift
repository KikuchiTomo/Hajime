import HajimeDomain
import SwiftUI

/// ローマ字テーブル(R-05)．標準か，用意したテーブル(AZIK・月配列)に追加するルールか，インポートしたカスタムのテーブルを編集する
struct RomajiPage: View {
    @ObservedObject var model: SettingsModel

    private var isCustom: Bool { model.settings.romajiTable == .custom }

    /// 選んだテーブルの説明．標準のテーブルには無い
    private var note: String? {
        switch model.settings.romajiTable {
        case .standard: nil
        case .azik: UIStrings.Settings.romajiTableAZIKNote
        case .act, .dvorakJP: UIStrings.Settings.romajiTableDvorakNote
        case .gACT10, .sky: UIStrings.Settings.romajiTableExtendedNote
        case .tsuki: UIStrings.Settings.romajiTableTsukiNote
        case .custom: UIStrings.Settings.romajiTableCustomNote
        }
    }

    var body: some View {
        Form {
            Section {
                NotedRow {
                    ResettablePicker(model: model, title: UIStrings.Settings.romajiTable, keyPath: \.romajiTable, label: UIStrings.Settings.label(for:))
                } note: {
                    if let note { Text(note) }
                }
            }
            // 入力欄の書きかけを 2 つの一覧で混ぜないよう，一覧ごとに別の部品にする
            if isCustom {
                Section {
                    RuleListEditor(model: model, romaji: \.romajiTableRows, isValid: \.isValidRow, limit: DefaultSettings.maximumRomajiTableRows,
                                   file: .romajiTable, empty: UIStrings.Settings.romajiTableEmpty) { _ in UIStrings.Settings.invalidRomajiRow }
                    HStack {
                        Spacer()
                        // 行は消さない．カスタムを選び直せば同じテーブルに戻る
                        Button(UIStrings.Settings.romajiTableUseStandard) { useStandard() }
                    }
                } footer: {
                    Label(UIStrings.Settings.romajiTableCaution, systemImage: "exclamationmark.triangle")
                        .font(.caption).foregroundStyle(.secondary)
                }
            } else {
                Section {
                    RuleListEditor(model: model, romaji: \.customRomaji, isValid: \.isValid, limit: DefaultSettings.maximumRomajiRules,
                                   file: .romaji, empty: UIStrings.Settings.romajiEmpty) {
                        $0.next.isEmpty ? UIStrings.Settings.invalidRomaji : UIStrings.Settings.invalidRomajiRow
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    private func useStandard() {
        model.update { $0.romajiTable = .standard }
    }
}

private extension RuleListEditor {
    /// ローマ字の行(入力・出力・次の入力)の一覧．追加するルールとカスタムのテーブルで同じ 3 列にし，
    /// 「次の入力」のある行を編集しても 3 列目を落とさない．invalid は形の合わない行について出す文
    init(model: SettingsModel, romaji list: WritableKeyPath<HajimeDomain.Settings, [RomajiRule]>, isValid: @escaping (RomajiRule) -> Bool,
         limit: Int, file: RuleList, empty: String, invalid: @escaping (RomajiRule) -> String) {
        let rules = model.settings[list]
        self.init(
            labels: Labels(key: UIStrings.Settings.romajiKeys, value: UIStrings.Settings.romajiKana, empty: empty,
                           note: UIStrings.Settings.romajiNext, noteIsInline: true, valueIsOptional: true),
            items: rules.map { RuleItem(id: $0.keys, key: $0.keys, value: $0.kana, note: $0.next) },
            kinds: nil,
            // 形は「次の入力」も合わせて確かめる(rowProblem)
            problem: { _, _ in nil },
            save: { key, value, _, next, editing in
                model.editRules(failure: UIStrings.RuleList.full) { settings in
                    let rule = RuleListEditing.romajiRule(keys: key, kana: value, next: next ?? "")
                    return RuleListEditing.upsert(rule, key: \.keys, isValid: isValid, limit: limit, replacing: editing?.key, in: &settings[keyPath: list])
                }
            },
            remove: { items in
                let keys = Set(items.map(\.key))
                model.update { $0[keyPath: list].removeAll { keys.contains($0.keys) } }
            },
            importFile: { model.importRuleList(file) },
            exportFile: { model.exportRuleList(file) }
        )
        rowProblem = { key, value, next in
            let rule = RuleListEditing.romajiRule(keys: key, kana: value, next: next)
            return isValid(rule) ? nil : invalid(rule)
        }
    }
}
