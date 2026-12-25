import AppKit
import InputMethodKit
import os

private let logger = Logger(subsystem: AppIdentity.bundleIdentifier, category: "app")

// コマンド(hajime-ime)の頼みを渡す役で起動されたら，渡して終わる(CommandRelay)
CommandRelay.runIfRequested()

#if DEBUG
MainActor.assumeIsolated {
    SnapshotRenderer.runIfRequested()
    SettingsBenchmark.runIfRequested()
}
#endif

MainActor.assumeIsolated {
    do {
        try CompositionRoot.install()
    } catch {
        // 組み立てに失敗すると入力できないので，理由を残して終わる．入力内容はここに含まれない
        logger.fault("起動に失敗しました: \(String(describing: error), privacy: .public)")
        exit(1)
    }
}

// 入力ソースから外れていれば登録し直す(InputSourceRegistration)
MainActor.assumeIsolated {
    CompositionRoot.installed?.inputSourceRegistration.repairIfNeeded()
}

// 初期設定がまだ済んでいなければ，起動したときに 1 回だけ開く(開発版は --open-onboarding で済んでいても開く)
MainActor.assumeIsolated {
    #if DEBUG
    if CommandLine.arguments.contains("--open-onboarding") {
        CompositionRoot.installed?.onboarding.show()
        return
    }
    #endif
    CompositionRoot.installed?.onboarding.showIfNeeded()
}

#if DEBUG
// 開発版だけ: 起動してすぐ設定の画面を開く(入力メニューを使わずに，画面が出るかを確かめる)
if CommandLine.arguments.contains("--open-settings") {
    MainActor.assumeIsolated { CompositionRoot.installed?.settingsWindow.show() }
}
// 開発版だけ: 起動してすぐ手書きのウィンドウを開く(入力先が無いので，選んだら文字数だけを標準出力に出す．入力の中身は出さない)
if CommandLine.arguments.contains("--open-handwriting") {
    MainActor.assumeIsolated {
        let caret = NSRect(x: 200, y: (NSScreen.main?.frame.maxY ?? 800) - 200, width: 1, height: 18)
        CompositionRoot.installed?.handwriting.show(caret: caret, owner: NSApplication.shared) { text in
            FileHandle.standardError.write(Data("手書きの候補を選んだ: \(text.count) 字\n".utf8))
        }
    }
}
#endif

guard let connectionName = Bundle.main.infoDictionary?["InputMethodConnectionName"] as? String,
    let server = IMKServer(name: connectionName, bundleIdentifier: Bundle.main.bundleIdentifier) else {
    logger.fault("IMKServer を作れませんでした")
    exit(1)
}

// server はプロセスが終わるまで保持する
withExtendedLifetime(server) {
    NSApplication.shared.run()
}
