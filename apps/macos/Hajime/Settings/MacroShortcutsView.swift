import HajimeDomain
import SwiftUI

/// 変換マクロごとのショートカット(R-22)．変換中にそのキーを押すと，選んでいる候補にマクロをかけた結果を，その文節に採る．
/// キー設定の表(R-17)の変換中の行と重なるときは，表が先に効くことを知らせる
struct MacroShortcutsView: View {
    @ObservedObject var model: SettingsModel
    /// キーを記録している行のマクロの ID
    @State private var recording: String?
    /// 割り当てられないキーを選んだ行のマクロの ID(次に選ぶか，ほかの行を選ぶまで知らせる)
    @State private var rejected: String?

    private typealias Extras = UIStrings.Extras

    var body: some View {
        Section {
            ForEach(model.settings.macros) { macro in
                row(macro)
            }
        } header: {
            Text(Extras.macroShortcuts)
        } footer: {
            Text(Extras.macroShortcutsDetail).font(.caption).foregroundStyle(.secondary)
        }
    }

    private func row(_ macro: ConversionMacro) -> some View {
        VStack(alignment: .leading, spacing: DesignTokens.Size.Space.inline) {
            HStack(spacing: DesignTokens.Size.Space.inline) {
                Text(macro.pattern)
                    .font(.system(.body, design: .monospaced))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .foregroundStyle(macro.isEnabled ? .primary : .secondary)
                KeyField(stroke: macro.shortcut, isRecording: recording == macro.id,
                         onRecord: { starts in recording = starts ? macro.id : (recording == macro.id ? nil : recording) },
                         onChange: { stroke in assign(stroke, to: macro.id) })
                    .equatable()
                    .frame(width: DesignTokens.Size.Settings.keymapKeyWidth)
                Button {
                    assign(nil, to: macro.id)
                } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }
                .buttonStyle(.borderless)
                .disabled(macro.shortcut == nil)
                .help(Extras.macroShortcutClear)
                .accessibilityLabel(Extras.macroShortcutClear)
            }
            if let note = note(for: macro) {
                Text(note).font(.caption).foregroundStyle(.orange)
            }
        }
    }

    /// 行の下に出す知らせ．割り当てられないキーを選んだとき，重なって効かないとき
    private func note(for macro: ConversionMacro) -> String? {
        if rejected == macro.id { return Extras.macroShortcutNeedsModifier }
        guard macro.isEnabled else { return nil }
        switch ConversionMacros.conflict(of: macro, in: model.settings.macros, keymap: model.settings.keymap) {
        case .keymap(let command)?: return Extras.macroShortcutOverlapsKeymap(UIStrings.Keys.label(for: command))
        case .macro?: return Extras.macroShortcutOverlapsMacro
        case nil: return nil
        }
    }

    private func assign(_ stroke: KeyStroke?, to id: String) {
        if let stroke, !ConversionMacro.canBind(stroke) {
            rejected = id
            return
        }
        rejected = nil
        model.update { settings in
            if let index = settings.macros.firstIndex(where: { $0.id == id }) { settings.macros[index].shortcut = stroke }
        }
    }
}
