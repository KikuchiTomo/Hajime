import AppKit
import HajimeApplication
import HajimeDomain

/// 設定の画面に出す，リンクした辞書 1 つ(一覧の項目と，最後に読んだ結果)
struct LinkedDictionaryRow: Identifiable, Equatable {
    let dictionary: LinkedDictionary
    let status: LinkedDictionaryStatus

    var id: String { dictionary.id }
}

/// リンクした辞書の追加・削除・有効と無効の切り替え・読み直し．
/// 一覧と状態は LinkedDictionaries が持ち，画面には写し(linkedDictionaryRows)を出す
extension SettingsModel {
    /// リンクできる数の上限に達していなければ true
    var canAddLinkedDictionary: Bool {
        linkedDictionaries != nil && linkedDictionaryRows.count < DefaultSettings.maximumLinkedDictionaries
    }

    /// 一覧と状態を画面に写す
    func showLinkedDictionaries() {
        guard let linkedDictionaries else { return }
        let rows = linkedDictionaries.dictionaries.map { dictionary in
            LinkedDictionaryRow(dictionary: dictionary, status: linkedDictionaries.status(of: dictionary.id) ?? LinkedDictionaryStatus())
        }
        if rows != linkedDictionaryRows { linkedDictionaryRows = rows }
    }

    /// 画面を出しているあいだ，ファイルの更新を確認して結果を写す．確認の間隔は入力のときと同じ
    func watchLinkedDictionaries() async {
        showLinkedDictionaries()
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(DefaultSettings.linkedDictionaryCheckInterval))
            guard !Task.isCancelled else { return }
            linkedDictionaries?.refresh()
            showLinkedDictionaries()
        }
    }

    /// 辞書のファイルを選んでリンクする
    func chooseLinkedDictionary() {
        guard canAddLinkedDictionary else {
            message = UIStrings.LinkedDictionaries.tooMany
            return
        }
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.plainText, .tabSeparatedText]
        // 開く窓は設定の窓のシートで出す(runModal はメインスレッドを止めるため．FilePanel)
        FilePanel.chooseOne(panel) { [self] url in
            addLinkedDictionary(url)
        }
    }

    private func addLinkedDictionary(_ url: URL) {
        guard let linkedDictionaries else { return }
        // サンドボックスの外のファイルは，選んだときに作ったブックマークでしか次の起動から読めない．リンクする前に覚える
        do {
            try linkedDictionaryBookmarks?.store(url)
        } catch {
            // パスはログに出さない
            logger.error("リンクするファイルのブックマークを作れませんでした")
            message = UIStrings.LinkedDictionaries.invalidPath
            return
        }
        do throws(LinkedDictionaries.EditFailure) {
            try linkedDictionaries.add(path: url.path)
        } catch {
            message = UIStrings.LinkedDictionaries.message(for: error)
        }
        pruneLinkedDictionaryBookmarks()
        showLinkedDictionaries()
    }

    /// リンクを外す．ファイルは削除しない
    func removeLinkedDictionary(_ dictionary: LinkedDictionary) {
        do throws(LinkedDictionaries.EditFailure) {
            try linkedDictionaries?.remove(id: dictionary.id)
        } catch {
            // 一覧に無い辞書は外れているので知らせない
            if error == .writeFailed { message = UIStrings.Settings.saveFailed }
        }
        pruneLinkedDictionaryBookmarks()
        showLinkedDictionaries()
    }

    func setLinkedDictionary(_ dictionary: LinkedDictionary, enabled: Bool) {
        do throws(LinkedDictionaries.EditFailure) {
            try linkedDictionaries?.setEnabled(enabled, id: dictionary.id)
        } catch {
            if error == .writeFailed { message = UIStrings.Settings.saveFailed }
        }
        showLinkedDictionaries()
    }

    /// 更新されていないファイルも読み直す
    func reloadLinkedDictionaries() {
        linkedDictionaries?.reload()
        showLinkedDictionaries()
    }

    /// 一覧に無いファイルのブックマークを捨てる(リンクできなかったファイルと，リンクを外したファイル)
    private func pruneLinkedDictionaryBookmarks() {
        guard let linkedDictionaries else { return }
        linkedDictionaryBookmarks?.prune(keeping: Set(linkedDictionaries.dictionaries.map(\.path)))
    }
}
