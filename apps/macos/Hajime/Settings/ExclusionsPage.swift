import HajimeDomain
import SwiftUI

/// アプリ毎の設定．アプリごとに入力の扱いを変える(IME を使わない・入力先を移したときのモード・記号を半角・コマンドを英字)．
/// アプリは /Applications から選んで足し，CSV で読み込み・書き出しできる
struct ExclusionsPage: View {
    @ObservedObject var model: SettingsModel
    @State private var selection = Set<ProfileRule>()
    @State private var newProfile = AppProfile.direct

    /// 表に出す決まり．Windows のアプリ(実行ファイルの名前)の決まりは出さずに残す(設定は同期で Windows と同じものを読む)
    private var rules: [ProfileRule] { model.settings.profileRules.shown(on: .macOS) }

    var body: some View {
        Form {
            Section {
                // 列の見出しは表の外に描く(FormTableHeader)．Form の中でも表の中でスクロールできるよう，表は FormTableHost に入れる
                FormTableHeader(columns: [
                    .init(title: UIStrings.More.apps),
                    .init(title: UIStrings.More.behavior, width: DesignTokens.Size.Settings.ruleProfileColumnWidth,
                          leadingInset: DesignTokens.Size.Settings.tablePopupTextInset),
                ])
                FormTableHost {
                    Table(rules, selection: $selection) {
                        TableColumn(UIStrings.More.apps) { rule in
                            Text(rule.applicationPrefix).lineLimit(1).truncationMode(.middle)
                        }
                        TableColumn(UIStrings.More.behavior) { rule in
                            // 名前は見せないが，VoiceOver には読ませる
                            Picker(UIStrings.More.behavior, selection: Binding(get: { rule.profile }, set: { change(rule, to: $0) })) {
                                ForEach(Self.profiles, id: \.self) { Text(UIStrings.Settings.label(for: $0)).tag($0) }
                            }
                            .labelsHidden()
                        }
                        .width(DesignTokens.Size.Settings.ruleProfileColumnWidth)
                    }
                    .tableColumnHeaders(.hidden)
                    .onDeleteCommand(perform: removeSelected)
                    .contextMenu(forSelectionType: ProfileRule.self) { picked in
                        if !picked.isEmpty {
                            Button(UIStrings.Settings.remove) {
                                selection = picked
                                removeSelected()
                            }
                        }
                    }
                    .overlay {
                        if rules.isEmpty {
                            EmptyListLabel(text: UIStrings.More.exclusionsEmpty)
                        }
                    }
                }
                .frame(height: DesignTokens.Size.Settings.ruleTableHeight)
                HStack {
                    Picker(UIStrings.More.behavior, selection: $newProfile) {
                        ForEach(Self.profiles, id: \.self) { Text(UIStrings.Settings.label(for: $0)).tag($0) }
                    }
                    .labelsHidden()
                    .fixedSize()
                    Button(UIStrings.More.addApps) { model.addApplications(profile: newProfile) }
                    Spacer()
                    // 上にある決まりが先に効くので，並びを変えられるようにする
                    Button { move(by: -1) } label: { Image(systemName: "chevron.up") }
                        .help(UIStrings.Dictionaries.moveUp)
                        .accessibilityLabel(UIStrings.Dictionaries.moveUp)
                        .disabled(!canMove(by: -1))
                    Button { move(by: 1) } label: { Image(systemName: "chevron.down") }
                        .help(UIStrings.Dictionaries.moveDown)
                        .accessibilityLabel(UIStrings.Dictionaries.moveDown)
                        .disabled(!canMove(by: 1))
                    Button(UIStrings.Settings.remove, action: removeSelected)
                        .disabled(selection.isEmpty)
                }
            } footer: {
                Text(UIStrings.More.exclusionsOrder).font(.caption).foregroundStyle(.secondary)
            }
            Section {
                HStack {
                    Button(UIStrings.More.importCSV) { model.importProfileRules() }
                    Button(UIStrings.More.exportCSV) { model.exportProfileRules() }
                }
            }
            Section(heading: UIStrings.Arrange.editors) {
                ResettableToggle(model: model, title: UIStrings.Arrange.terminalCommands, keyPath: \.terminalCommands, name: UIStrings.More.terminalCommands)
                ResettableToggle(model: model, title: UIStrings.Arrange.escapeToDirect, keyPath: \.escapeSwitchesToDirect, name: UIStrings.Settings.escapeSwitchesToDirect)
                ResettableToggle(model: model, title: UIStrings.Arrange.restrainsLiveConversion, keyPath: \.restrainsLiveConversionInCode,
                                 name: UIStrings.More.restrainsLiveConversionInCode)
            }
            Section(heading: UIStrings.Arrange.games) {
                ResettableToggle(model: model, title: UIStrings.Arrange.autoDirectMode, keyPath: \.autoDirectModeInGames, name: UIStrings.More.autoDirectModeInGames)
                ResettableToggle(model: model, title: UIStrings.Arrange.returnsToDirect, keyPath: \.returnsToDirectInGames, name: UIStrings.More.returnsToDirectInGames)
                    .disabled(model, unless: \.autoDirectModeInGames)
            }
        }
        .formStyle(.grouped)
    }

    /// 選べる扱い．標準はアプリを一覧から消すのと同じなので並べない
    private static let profiles: [AppProfile] = [.direct, .imeOff, .imeOn, .remembersMode, .programming, .terminal]

    /// 選んだ 1 つの決まりを上か下へ 1 つ動かす
    private func move(by offset: Int) {
        guard canMove(by: offset), let rule = selection.first else { return }
        model.update { $0.profileRules.move(rule, by: offset, shownOn: .macOS) }
    }

    private func canMove(by offset: Int) -> Bool {
        guard selection.count == 1, let rule = selection.first else { return false }
        return model.settings.profileRules.canMove(rule, by: offset, shownOn: .macOS)
    }

    private func removeSelected() {
        model.update { $0.profileRules.removeAll { selection.contains($0) } }
        selection = []
    }

    private func change(_ rule: ProfileRule, to profile: AppProfile) {
        model.update { current in
            guard let index = current.profileRules.firstIndex(of: rule) else { return }
            current.profileRules[index].profile = profile
        }
    }
}
