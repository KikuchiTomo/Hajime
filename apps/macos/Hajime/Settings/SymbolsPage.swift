import HajimeDomain
import HajimePersistence
import SwiftUI

/// 絵文字と記号のページ．変換で出す絵文字と記号の設定と，記号の決まり(項目 47)．既定の決まりを一覧にし，書き換え・無効化・追加・既定に戻すができる．
/// 既定の決まりは変えず，変えた分だけを設定に重ねるので，バージョンが上がって既定が増えても変更は残る
struct SymbolsPage: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        Form {
            EmojiSection(model: model)
            Section(heading: UIStrings.Arrange.symbols) {
                ResettableToggle(model: model, title: UIStrings.Settings.symbolConversion, keyPath: \.symbolConversion)
                ResettableToggle(model: model, title: UIStrings.Arrange.latex, keyPath: \.latexConversion, name: UIStrings.Settings.latexConversion)
            }
            BuiltLater(stage: 1) {
                section(.key)
            }
            BuiltLater(stage: 2) {
                section(.sequence)
            }
            BuiltLater(stage: 3) {
                section(.reading)
            }
        }
        .formStyle(.grouped)
    }

    private func section(_ kind: SymbolRule.Kind) -> some View {
        let list = Self.list(of: kind)
        return Section {
            RuleListEditor(
                labels: .init(key: kind == .reading ? UIStrings.Features.readingInput : kind == .key ? UIStrings.Features.symbolKey : UIStrings.Features.input,
                              value: kind == .reading ? UIStrings.Features.readingOutput : UIStrings.Features.output,
                              empty: UIStrings.Features.symbolsEmpty),
                items: Self.items(kind, in: model.settings.all),
                problem: { input, output in
                    SymbolRule(kind: kind, input: input, output: output).isValid ? nil : Self.problem(of: kind)
                },
                save: { input, output, editing in
                    let rule = SymbolRule(kind: kind, input: input, output: output, isEnabled: editing?.isEnabled ?? true)
                    return model.editRules(failure: UIStrings.RuleList.full) { SymbolRuleEditing.save(rule, replacing: editing?.key, in: &$0) }
                },
                remove: { items in
                    let inputs = Set(items.map(\.key))
                    model.update { $0.symbolRules.removeAll { $0.kind == kind && inputs.contains($0.input) } }
                },
                setEnabled: { item, isEnabled in
                    let rule = SymbolRule(kind: kind, input: item.key, output: item.value, isEnabled: isEnabled)
                    model.update { _ = SymbolRuleEditing.save(rule, in: &$0) }
                },
                importFile: { model.importRuleList(list) },
                exportFile: { model.exportRuleList(list) },
                tableHeight: kind == .reading ? DesignTokens.Size.Settings.userDictionaryTableHeight : DesignTokens.Size.Settings.ruleTableHeight
            )
        } header: {
            SettingsHeading(Self.title(of: kind))
        } footer: {
            if kind == .key {
                Text(UIStrings.Features.symbolKeysNote).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private static func title(of kind: SymbolRule.Kind) -> String {
        switch kind {
        case .key: UIStrings.Features.symbolKeys
        case .sequence: UIStrings.Features.sequences
        case .reading: UIStrings.Features.readings
        }
    }

    private static func problem(of kind: SymbolRule.Kind) -> String {
        switch kind {
        case .key: UIStrings.Features.invalidSymbolKey
        case .sequence: UIStrings.Features.invalidSymbol
        case .reading: UIStrings.Features.invalidReadingSymbol
        }
    }

    private static func list(of kind: SymbolRule.Kind) -> RuleList {
        switch kind {
        case .key: .symbolKeys
        case .sequence: .symbolSequences
        case .reading: .symbolReadings
        }
    }

    /// 一覧の行．既定の決まりに利用者の決まりを重ね，利用者が足した決まりを後ろに並べる
    private static func items(_ kind: SymbolRule.Kind, in settings: HajimeDomain.Settings) -> [RuleItem] {
        SymbolRuleEditing.items(kind, in: settings).map { item in
            switch item.origin {
            case .standard:
                RuleItem(id: item.input, key: item.input, value: item.output, isEnabled: item.isEnabled, badge: nil, removal: .none, isKeyFixed: true)
            case .changed:
                RuleItem(id: item.input, key: item.input, value: item.output, isEnabled: item.isEnabled, badge: UIStrings.Features.changed,
                         removal: .restore, isKeyFixed: true)
            case .added:
                RuleItem(id: item.input, key: item.input, value: item.output, isEnabled: item.isEnabled, badge: UIStrings.Features.added)
            }
        }
    }
}
