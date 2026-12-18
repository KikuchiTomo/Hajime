import AppKit
import HajimeApplication
import HajimeDomain
import SwiftUI

/// 読み込む前に確かめているキー設定のファイル(R-17)
struct PendingKeymapFile: Identifiable {
    let id = UUID()
    let path: String
    let file: KeymapFile

    var fileName: String { URL(fileURLWithPath: path).lastPathComponent }
    var keymap: Keymap { Keymap(file.entries) }
}

extension SettingsModel {
    /// ファイルを選んで読み，取り込める行と取り込めない行を返す．表は置き換えない(シートで確かめてから置き換える)
    func chooseKeymapFile(then chosen: @escaping @MainActor (PendingKeymapFile) -> Void) {
        guard let files else { return }
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        FilePanel.chooseOne(panel) { [self] url in
            Task {
                do throws(SettingsFileFailure) {
                    chosen(PendingKeymapFile(path: url.path, file: try await files.readKeymapFile(from: url.path)))
                } catch {
                    logger.error("キー設定のファイルを読めませんでした: \(String(describing: error), privacy: .public)")
                    message = UIStrings.Keys.importFileFailed
                }
            }
        }
    }

    func exportKeymap() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = UIStrings.Keys.exportFileName
        FilePanel.chooseOne(panel) { [self] url in
            runFileTask(failure: UIStrings.Keys.exportFileFailed) { files throws(SettingsFileFailure) in
                try await files.exportKeymap(to: url.path)
                return nil
            }
        }
    }
}

/// 読み込む前に，今ある検査の結果と取り込めなかった行を見せるシート
struct KeymapFileSheet: View {
    let pending: PendingKeymapFile
    let replace: () -> Void
    let cancel: () -> Void

    private typealias Keys = UIStrings.Keys

    var body: some View {
        let keymap = pending.keymap
        let hidden = keymap.entries.indices.filter { keymap.overlap(at: $0) != nil }.count
        let blocking = keymap.entries.filter(\.blocksTyping).count
        let missing = keymap.missingEssentials
        VStack(alignment: .leading, spacing: DesignTokens.Size.Space.section) {
            Text(Keys.importFileTitle).font(.headline)
            Text(Keys.fileSummary(name: pending.fileName, format: pending.file.format, accepted: pending.file.entries.count,
                                  skipped: pending.file.skipped.count))
                .fixedSize(horizontal: false, vertical: true)
            GroupBox(Keys.inspectionTitle) {
                VStack(alignment: .leading, spacing: DesignTokens.Size.Space.stack) {
                    if hidden == 0 && blocking == 0 && missing.isEmpty {
                        Text(Keys.inspectionClean)
                    }
                    if hidden > 0 { Label(Keys.inspectionHidden(hidden), systemImage: "exclamationmark.triangle.fill").symbolRenderingMode(.multicolor) }
                    if blocking > 0 { Label(Keys.inspectionBlocking(blocking), systemImage: "exclamationmark.triangle.fill").symbolRenderingMode(.multicolor) }
                    ForEach(Array(missing.enumerated()), id: \.offset) { _, item in
                        Label(Keys.missing(state: Keys.label(for: item.state), command: Keys.label(for: item.command)),
                              systemImage: "exclamationmark.triangle.fill").symbolRenderingMode(.multicolor)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            if !pending.file.skipped.isEmpty {
                GroupBox(Keys.skippedTitle) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: DesignTokens.Size.Space.stack) {
                            ForEach(Array(pending.file.skipped.enumerated()), id: \.offset) { _, row in
                                Text(Keys.skippedRow(line: row.line, text: row.text.replacingOccurrences(of: "\t", with: " "), reason: row.reason.label))
                                    .font(.caption)
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                    }
                    .frame(maxHeight: DesignTokens.Size.Settings.importPreviewTableHeight)
                }
            }
            HStack {
                Spacer()
                Button(Keys.cancel, role: .cancel, action: cancel).keyboardShortcut(.cancelAction)
                Button(Keys.replace, action: replace).keyboardShortcut(.defaultAction)
            }
        }
        .padding(DesignTokens.Size.Settings.formMargin)
        .frame(width: DesignTokens.Size.Settings.importPreviewWidth)
    }
}
