import AppKit
import HajimeApplication
import HajimeDomain
import SwiftUI
import UniformTypeIdentifiers

/// 追加の語彙(利用者が選んだ配布物のファイルから入れる，同梱の辞書の代わりに使う大きい辞書)の状態と，入れる・消すボタン．
/// 入れた結果と消した結果は，次に起動したときから変換に使う
struct ExtraVocabularySection: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        if let status = model.extraVocabularyStatus {
            Section {
                Text(model.isInstallingExtraVocabulary ? UIStrings.ExtraVocabulary.installing : UIStrings.ExtraVocabulary.label(for: status.state))
                HStack {
                    if [.notInstalled, .endsNextTime, .rejected].contains(status.state) {
                        Button(UIStrings.ExtraVocabulary.add) { model.chooseExtraVocabulary() }
                    }
                    if [.inUse, .startsNextTime, .rejected].contains(status.state) {
                        Button(UIStrings.ExtraVocabulary.remove, role: .destructive) { model.removeExtraVocabulary() }
                    }
                    if model.isInstallingExtraVocabulary { ProgressView().controlSize(.small) }
                }
                .disabled(model.isInstallingExtraVocabulary)
            } header: {
                SettingsHeading(UIStrings.ExtraVocabulary.title)
            } footer: {
                Text(UIStrings.ExtraVocabulary.note).font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

extension SettingsModel {
    /// 追加の語彙のファイルを選んで入れる．ファイルの確認と展開はメインスレッドの外で進む
    func chooseExtraVocabulary() {
        guard let extraVocabulary, !isInstallingExtraVocabulary else { return }
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.gzip]
        FilePanel.chooseOne(panel) { [self] url in
            isInstallingExtraVocabulary = true
            Task {
                do throws(SettingsFileFailure) {
                    try await extraVocabulary.install(from: url.path)
                } catch {
                    message = UIStrings.ExtraVocabulary.message(for: error)
                }
                isInstallingExtraVocabulary = false
                extraVocabularyStatus = extraVocabulary.status
            }
        }
    }

    /// 次に起動したときに消す
    func removeExtraVocabulary() {
        guard let extraVocabulary else { return }
        do throws(SettingsFileFailure) {
            try extraVocabulary.remove()
        } catch {
            message = UIStrings.Settings.saveFailed
        }
        extraVocabularyStatus = extraVocabulary.status
    }
}
