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
/// 一覧と状態は LinkedDictionaries が持ち，画面には写し(linkedDictionaryRows)を出す．
/// リンクする・有効にする・読み直す操作は，ファイルを読み終えるか時間の上限まで待つ．読むのはメインスレッドの外なので画面は止まらない．
/// 待つあいだは一覧を変える操作を受けない(isReadingLinkedDictionaries)
extension SettingsModel {
    /// リンクできる数の上限に達していなければ true
    var canAddLinkedDictionary: Bool {
        linkedDictionaries != nil && !isReadingLinkedDictionaries && linkedDictionaryRows.count < DefaultSettings.maximumLinkedDictionaries
    }

    /// 一覧と状態を画面に写す
    func showLinkedDictionaries() {
        guard let linkedDictionaries else { return }
        let rows = linkedDictionaries.dictionaries.map { dictionary in
            LinkedDictionaryRow(dictionary: dictionary, status: linkedDictionaries.status(of: dictionary.id) ?? LinkedDictionaryStatus())
        }
        if rows != linkedDictionaryRows { linkedDictionaryRows = rows }
    }

    /// 画面を出しているあいだ，一覧と状態を写し続ける．ファイルの更新の確認は composition root のタイマーが行うので，
    /// ここでは確認せず，同じ間隔で結果を写すだけにする
    func watchLinkedDictionaries() async {
        showLinkedDictionaries()
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(DefaultSettings.linkedDictionaryCheckInterval))
            guard !Task.isCancelled else { return }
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
        // 開くウィンドウは設定のウィンドウのシートで出す(runModal はメインスレッドを止めるため．FilePanel)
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
        readLinkedDictionaries { [self] in
            do throws(LinkedDictionaries.EditFailure) {
                try await linkedDictionaries.add(path: url.path)
            } catch {
                message = UIStrings.LinkedDictionaries.message(for: error)
            }
            pruneLinkedDictionaryBookmarks()
        }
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
        guard let linkedDictionaries else { return }
        readLinkedDictionaries { [self] in
            do throws(LinkedDictionaries.EditFailure) {
                try await linkedDictionaries.setEnabled(enabled, id: dictionary.id)
            } catch {
                if error == .writeFailed { message = UIStrings.Settings.saveFailed }
            }
        }
    }

    /// 更新されていないファイルも読み直す
    func reloadLinkedDictionaries() {
        guard let linkedDictionaries else { return }
        readLinkedDictionaries { await linkedDictionaries.reload() }
    }

    /// ファイルを読む操作を行い，終わったら一覧と状態を写す．前の操作が終わるまで次の操作は受けない
    private func readLinkedDictionaries(_ work: @escaping @MainActor () async -> Void) {
        guard !isReadingLinkedDictionaries else { return }
        isReadingLinkedDictionaries = true
        Task {
            await work()
            isReadingLinkedDictionaries = false
            showLinkedDictionaries()
        }
    }

    /// 一覧に無いファイルのブックマークを捨てる(リンクできなかったファイルと，リンクを外したファイル)
    private func pruneLinkedDictionaryBookmarks() {
        guard let linkedDictionaries else { return }
        linkedDictionaryBookmarks?.prune(keeping: Set(linkedDictionaries.dictionaries.map(\.path)))
    }
}
