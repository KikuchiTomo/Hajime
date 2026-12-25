import AppKit
import HajimeDomain
import HajimePersistence
import SwiftUI

/// 読みで呼び出すコマンド(R-22)と，変換マクロ(R-18)
struct CommandsPage: View {
    @ObservedObject var model: SettingsModel
    let bookmarks: CommandBookmarks?
    @State private var editing: CommandDraft?
    @State private var selection = Set<LauncherCommand.ID>()
    /// 変換マクロを試す語と読み．空なら見本の語(DefaultSettings.macroSampleText)
    @State private var sampleText = ""
    @State private var sampleReading = ""
    /// 形の欄の下の書き方のチップを開いているか(次に開いたときも同じにする)
    @AppStorage("settings.templates.macros.open") private var templatesOpen = false

    var body: some View {
        Form {
            Section {
                ResettableToggle(model: model, title: UIStrings.Extras.launcherCommands, keyPath: \.launcherCommands)
                // 列の見出しは表の外に描く(FormTableHeader)．表の見出しは Form の中では行に重なる
                FormTableHeader(columns: [
                    .init(title: UIStrings.Extras.commandReading, width: DesignTokens.Size.Settings.commandReadingColumnWidth),
                    .init(title: UIStrings.Extras.commandTitle, width: DesignTokens.Size.Settings.commandTitleColumnWidth),
                    .init(title: UIStrings.Extras.commandKind, width: DesignTokens.Size.Settings.commandKindColumnWidth),
                    .init(title: UIStrings.Extras.commandTarget),
                ])
                commandTable
                HStack {
                    Button(UIStrings.Extras.addCommand) { editing = CommandDraft() }
                        .disabled(model.settings.commands.count >= DefaultSettings.maximumCommands)
                    Button(UIStrings.Extras.editCommand) {
                        if let id = selection.first, let command = model.settings.commands.first(where: { $0.id == id }) { editing = CommandDraft(command) }
                    }
                    .disabled(selection.count != 1)
                    Button(UIStrings.Extras.removeCommand) { removeSelected() }
                        .disabled(selection.isEmpty)
                    Spacer()
                }
            } header: {
                SettingsHeading(UIStrings.Extras.commandsSection)
            } footer: {
                Text(UIStrings.Extras.commandsStoredLocally).font(.caption).foregroundStyle(.secondary)
            }
            BuiltLater(stage: 1) {
                Section {
                    ResettableToggle(model: model, title: UIStrings.Arrange.conversionMacros, keyPath: \.conversionMacros, name: UIStrings.Extras.conversionMacros)
                    NotedRow(UIStrings.Arrange.macroSkipsNote) {
                        ResettableToggle(model: model, title: UIStrings.Arrange.macroSkipsSameReading, keyPath: \.macroSkipsSameReading, name: UIStrings.Extras.macroSkipsSameReading)
                    }
                    // 試す語と読み．チップの {text} と {reading} の値，形の欄の下の結果，下の「試す」の結果に使う
                    HStack {
                        TextField(UIStrings.Extras.tryMacroWord, text: $sampleText, prompt: Text(UIStrings.Extras.tryMacroWord))
                            .textFieldStyle(.roundedBorder)
                        TextField(UIStrings.Extras.tryMacroReading, text: $sampleReading, prompt: Text(UIStrings.Extras.tryMacroReading))
                            .textFieldStyle(.roundedBorder)
                    }
                    .labelsHidden()
                    RuleListEditor(
                        labels: .init(key: UIStrings.Extras.macroPattern, value: nil, empty: UIStrings.Extras.macrosEmpty),
                        items: model.settings.macros.map { RuleItem(id: $0.id, key: $0.pattern, value: "", isEnabled: $0.isEnabled) },
                        problem: { pattern, _ in ConversionMacro(pattern: pattern).isValid ? nil : UIStrings.Extras.invalidMacro },
                        save: { pattern, _, editing in saveMacro(pattern: pattern, replacing: editing?.id) },
                        remove: { items in
                            let ids = Set(items.map(\.id))
                            model.update { $0.macros.removeAll { ids.contains($0.id) } }
                        },
                        setEnabled: { item, enabled in
                            model.update { settings in
                                if let index = settings.macros.firstIndex(where: { $0.id == item.id }) { settings.macros[index].isEnabled = enabled }
                            }
                        }
                    )
                    .assistingTemplates(TemplateAssist(reference: UIStrings.Templates.macro, sample: macroSample, target: .key, isOpen: $templatesOpen))
                    .showingResult { pattern, _ in
                        let draft = pattern.trimmingCharacters(in: .whitespaces)
                        guard !draft.isEmpty, let result = macroResult(draft) else { return nil }
                        let sample = macroSample
                        let values = TextTemplate.Values(now: SystemCalendar(clock: Date.init).now(), uuid: { UUID().uuidString },
                                                         random: { Int.random(in: $0) }, text: sample.text, reading: sample.reading)
                        return RuleResult(text: result, problems: TextTemplate.problems(in: draft, values: values))
                    }
                    // 一覧の「結果」の列に，試す語と読みに当てた結果を出す
                    .showingItemResults { item in macroResult(item.key) }
                    DetailsRows(model: model, details: .macros, changes: [SettingsChange { $0.settings.macros.contains { macro in macro.shortcut != nil } }]) {}
                } header: {
                    SettingsHeading(UIStrings.Extras.macrosSection)
                }
                // マクロの数だけ行があるので，詳細設定を開いているあいだだけ出す(Windows と Linux では一覧の列にある)
                DetailsSections(details: .macros) { MacroShortcutsView(model: model) }
                if let preview = model.previewMacros {
                    macroPreview(preview)
                }
            }
        }
        .formStyle(.grouped)
        .sheet(item: $editing) { draft in
            CommandEditor(draft: draft, bookmarks: bookmarks) { command in
                saveCommand(command)
            }
        }
    }

    /// 試す語に，オンの変換マクロを当てた結果
    private func macroPreview(_ preview: (String, String, String?) -> [String]) -> some View {
        Section {
            // 書いている途中の形の結果は形の欄のすぐ下に出すので，ここではオンの形をすべて当てた結果を並べる
            WrappingStack(spacing: DesignTokens.Size.Settings.previewChipGap) {
                ForEach(Array(preview(sampleText, sampleReading, nil).enumerated()), id: \.offset) { _, result in
                    Text(result)
                        .padding(.horizontal, DesignTokens.Size.Settings.previewChipPaddingX)
                        .padding(.vertical, DesignTokens.Size.Settings.previewChipPaddingY)
                        .background(.quaternary, in: RoundedRectangle(cornerRadius: DesignTokens.Size.Settings.previewChipRadius))
                        .textSelection(.enabled)
                }
            }
        } header: {
            SettingsHeading(UIStrings.Extras.tryMacros)
        }
    }

    /// 形を試す語と読みに当てた結果(試せなければ nil)
    private func macroResult(_ pattern: String) -> String? {
        model.previewMacros?(sampleText, sampleReading, pattern).first
    }

    /// チップの {text} と {reading} の値に入れる語と読み．試す語が空なら見本の語(ConversionMacroPreview と同じ)
    private var macroSample: (text: String, reading: String) {
        let text = sampleText.trimmingCharacters(in: .whitespaces)
        let reading = KanaWidth.hiragana(from: sampleReading.trimmingCharacters(in: .whitespaces))
        guard !text.isEmpty else { return (DefaultSettings.macroSampleText, reading.isEmpty ? DefaultSettings.macroSampleReading : reading) }
        return (text, reading.isEmpty ? KanaWidth.hiragana(from: text) : reading)
    }

    private var commandTable: some View {
        FormTableHost {
            // 列の幅は表の外の見出し(FormTableHeader)とそろえる．最後の列は残りの幅
            Table(model.settings.commands, selection: $selection) {
                TableColumn(UIStrings.Extras.commandReading) { Text($0.reading).lineLimit(1) }
                    .width(DesignTokens.Size.Settings.commandReadingColumnWidth)
                TableColumn(UIStrings.Extras.commandTitle) { Text($0.title).lineLimit(1) }
                    .width(DesignTokens.Size.Settings.commandTitleColumnWidth)
                TableColumn(UIStrings.Extras.commandKind) { Text(UIStrings.Extras.label(for: $0.kind)).lineLimit(1) }
                    .width(DesignTokens.Size.Settings.commandKindColumnWidth)
                TableColumn(UIStrings.Extras.commandTarget) { Text($0.target).lineLimit(1).truncationMode(.middle) }
            }
            .tableColumnHeaders(.hidden)
            .contextMenu(forSelectionType: LauncherCommand.ID.self) { _ in
            } primaryAction: { ids in
                if let id = ids.first, let command = model.settings.commands.first(where: { $0.id == id }) { editing = CommandDraft(command) }
            }
            .overlay {
                if model.settings.commands.isEmpty {
                    EmptyListLabel(text: UIStrings.Extras.commandsEmpty)
                }
            }
        }
        .frame(height: DesignTokens.Size.Settings.ruleTableHeight)
    }

    private func saveCommand(_ command: LauncherCommand) {
        model.update { settings in
            if let index = settings.commands.firstIndex(where: { $0.id == command.id }) {
                settings.commands[index] = command
            } else if settings.commands.count < DefaultSettings.maximumCommands {
                settings.commands.append(command)
            }
        }
    }

    private func removeSelected() {
        let ids = selection
        model.update { $0.commands.removeAll { ids.contains($0.id) } }
        bookmarks?.prune(keeping: Set(model.settings.commands.map(\.id)))
        selection = []
    }

    private func saveMacro(pattern: String, replacing id: String?) -> Bool {
        model.editRules(failure: UIStrings.RuleList.full) { $0.macros.save(pattern: pattern, replacing: id) }
    }
}

/// 編集しているコマンド
struct CommandDraft: Identifiable {
    var id: String
    var reading: String
    var title: String
    var kind: LauncherCommand.Kind
    var target: String

    init(_ command: LauncherCommand? = nil) {
        id = command?.id ?? UUID().uuidString
        reading = command?.reading ?? ""
        title = command?.title ?? ""
        kind = command?.kind ?? .openApplication
        target = command?.target ?? ""
    }

    var command: LauncherCommand {
        LauncherCommand(id: id, reading: reading.trimmingCharacters(in: .whitespaces), title: title.trimmingCharacters(in: .whitespaces),
                        kind: kind, target: target.trimmingCharacters(in: .whitespaces))
    }
}

/// コマンドを足す・書き換えるシート．アプリとファイルは開くパネルで選ぶ(サンドボックスの外のファイルは選んだときにしか開けないため)
private struct CommandEditor: View {
    @State var draft: CommandDraft
    let bookmarks: CommandBookmarks?
    let save: (LauncherCommand) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var chosenFile: URL?
    /// 選んだファイルを開く許可(ブックマーク)を保存できなかった
    @State private var storeFailed = false

    init(draft: CommandDraft, bookmarks: CommandBookmarks?, save: @escaping (LauncherCommand) -> Void) {
        _draft = State(initialValue: draft)
        self.bookmarks = bookmarks
        self.save = save
    }

    var body: some View {
        Form {
            TextField(UIStrings.Extras.commandReading, text: $draft.reading)
            TextField(UIStrings.Extras.commandTitle, text: $draft.title)
            Picker(UIStrings.Extras.commandKind, selection: $draft.kind) {
                ForEach(LauncherCommand.Kind.allCases, id: \.self) { Text(UIStrings.Extras.label(for: $0)).tag($0) }
            }
            .onChange(of: draft.kind) {
                // 対象の書き方は動作ごとに違うので，前の動作の対象を残さない
                draft.target = ""
                chosenFile = nil
            }
            HStack {
                TextField(UIStrings.Extras.commandTarget, text: $draft.target, prompt: Text(prompt))
                    .disabled(draft.kind == .openFile)
                if draft.kind == .openApplication || draft.kind == .openFile {
                    Button(draft.kind == .openApplication ? UIStrings.Extras.chooseApplication : UIStrings.Extras.chooseFile) { choose() }
                }
            }
            if storeFailed {
                Label(UIStrings.Settings.saveFailed, systemImage: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(.orange)
            } else if !isValid, !draft.reading.isEmpty || !draft.title.isEmpty || !draft.target.isEmpty {
                Label(UIStrings.Extras.invalidCommand, systemImage: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(.orange)
            }
        }
        .formStyle(.grouped)
        .frame(width: DesignTokens.Size.Settings.commandEditorWidth)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button(UIStrings.Extras.cancel) { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button(UIStrings.Extras.save) {
                    if draft.kind == .openFile, let chosenFile, let bookmarks {
                        do {
                            try bookmarks.store(chosenFile, id: draft.id)
                        } catch {
                            storeFailed = true
                            return
                        }
                    }
                    save(draft.command)
                    dismiss()
                }
                .disabled(!isValid)
            }
        }
    }

    /// ファイルは，選んだときのブックマークが無ければ開けない(CommandLauncher)ので，選んでいなければ保存させない
    private var isValid: Bool {
        draft.command.isValid && (draft.kind != .openFile || chosenFile != nil || bookmarks == nil || bookmarks?.resolve(id: draft.id) != nil)
    }

    private var prompt: String {
        switch draft.kind {
        case .openURL: UIStrings.Extras.targetPlaceholderURL
        case .runShortcut: UIStrings.Extras.targetPlaceholderShortcut
        case .openApplication, .openFile: ""
        }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = draft.kind == .openFile
        panel.allowsMultipleSelection = false
        if draft.kind == .openApplication {
            panel.allowedContentTypes = [.application]
            panel.directoryURL = URL(fileURLWithPath: "/Applications")
        }
        FilePanel.chooseOne(panel) { url in
            draft.target = url.path
            if draft.kind == .openFile { chosenFile = url }
            storeFailed = false
            if draft.title.isEmpty { draft.title = url.deletingPathExtension().lastPathComponent }
        }
    }
}
