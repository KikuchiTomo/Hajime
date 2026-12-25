import Foundation
import HajimeApplication
import HajimeDomain
@testable import HajimePersistence
import Testing

@Suite("コマンド(hajime-ime)の標準入力と，画面を開くアプリ")
struct ControlAdapterTests {
    /// 書き終えて閉じたパイプから読む
    private func read(_ data: Data) throws -> (words: [UserDictionaryEntry], skipped: Int) {
        let pipe = Pipe()
        Thread {
            try? pipe.fileHandleForWriting.write(contentsOf: data)
            try? pipe.fileHandleForWriting.close()
        }.start()
        return try StandardInputWords(input: pipe.fileHandleForReading).readWords()
    }

    @Test("R-40: ユーザー辞書のファイルと同じ形の行を読み，形の誤った行を数える")
    func words() throws {
        let result = try read(Data("はじめ\t一\t名詞\t覚え書き\n# 注\n読めない行\nにほん\t日本\n".utf8))
        #expect(result.words.map(\.word) == ["一", "日本"])
        #expect(result.words.first?.comment == "覚え書き")
        #expect(result.skipped == 1)
        #expect(try read(Data()).words.isEmpty)
    }

    @Test("パイプに一度に入らない量も，終わりまで読む")
    func many() throws {
        let lines = (0..<DefaultSettings.maximumUserDictionaryEntries).map { "よみ\t語\($0)" }.joined(separator: "\n")
        #expect(try read(Data(lines.utf8)).words.count == DefaultSettings.maximumUserDictionaryEntries)
    }

    @Test("大きすぎる入力は，終わりまで読まずに断る")
    func tooLarge() {
        #expect(throws: ControlFailure.tooLarge) { try read(Data(repeating: 0x61, count: DefaultSettings.maximumUserDictionaryFileBytes + 1)) }
    }

    #if !os(Windows)
    /// 起動の代わりに，引数を書き出して code で終わるスクリプト
    private func application(exitingWith code: Int, in folder: URL) throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let script = folder.appendingPathComponent("settings")
        try Data("#!/bin/sh\necho \"$#:$*\" > \"$0.arguments\"\nexit \(code)\n".utf8).write(to: script)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: script.path)
        return script
    }

    @Test("R-40: 設定の画面は引数なし，初期設定は --setup で開く", arguments: [(ControlScreen.settings, "0:"), (.setup, "1:--setup")])
    func opens(screen: ControlScreen, arguments: String) throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("opener-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let application = try application(exitingWith: 0, in: folder)
        try SettingsAppOpener(application: application, watch: 10).open(screen)
        let written = try String(contentsOf: application.appendingPathExtension("arguments"), encoding: .utf8)
        #expect(written == arguments + "\n")
    }

    @Test("起動できないか，起動してすぐに失敗して終わったら，開いたと答えない")
    func cannotOpen() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("opener-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let failing = try application(exitingWith: 1, in: folder)
        #expect(throws: ControlFailure.cannotOpen) { try SettingsAppOpener(application: failing, watch: 10).open(.settings) }
        #expect(throws: ControlFailure.cannotOpen) { try SettingsAppOpener(application: folder.appendingPathComponent("none"), watch: 10).open(.settings) }
    }
    #endif
}
