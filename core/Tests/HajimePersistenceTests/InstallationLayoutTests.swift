import Foundation
@testable import HajimePersistence
import Testing

@Suite("配布物の中の置き場所")
struct InstallationLayoutTests {
    private let root = URL(fileURLWithPath: "/install/Hajime", isDirectory: true)

    @Test("app の下の版ごとのフォルダなら，設定の画面はインストール先，データは一覧のフォルダ")
    func versioned() {
        let program = root.appendingPathComponent("app/0.5.0", isDirectory: true)
        let layout = InstallationLayout(program: program, list: "Dictionary=Dictionary-0123abcd\r\nZenzai=Zenzai-ff00\r\n")
        #expect(layout.root.path == "/install/Hajime")
        #expect(layout.data("Dictionary").path == "/install/Hajime/data/Dictionary-0123abcd")
        #expect(layout.data("Zenzai").path == "/install/Hajime/data/Zenzai-ff00")
        // 一覧に無い種類は，実行ファイルと同じ場所
        #expect(layout.data("Jinen").path == "/install/Hajime/app/0.5.0/Jinen")
    }

    @Test("一覧が無ければ(Linux・開発中)，すべて実行ファイルと同じ場所")
    func flat() {
        let layout = InstallationLayout(program: root, list: nil)
        #expect(layout.root == root)
        #expect(layout.data("Dictionary").path == "/install/Hajime/Dictionary")
    }

    @Test("data の外を指す行と，形の違う行は使わない", arguments: ["Dictionary=..\\..\\x", "Dictionary=../x", "Dictionary=", "=x", "Dictionary=a=b", "Dictionary=C:x"])
    func unsafeLines(line: String) {
        let layout = InstallationLayout(program: root.appendingPathComponent("app/1", isDirectory: true), list: line)
        #expect(layout.data("Dictionary").path == "/install/Hajime/app/1/Dictionary")
    }

    @Test("配布物のバージョンをファイルから読む．無いか，バージョンの形でなければ nil", arguments: [("1.2.3\n", "1.2.3"), ("", nil), ("1.2.3 <b>", nil), (nil, nil)] as [(String?, String?)])
    func version(text: String?, version: String?) throws {
        let program = FileManager.default.temporaryDirectory.appendingPathComponent("layout-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: program, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: program) }
        if let text { try Data(text.utf8).write(to: program.appendingPathComponent(InstallationLayout.versionFileName)) }
        #expect(InstallationLayout(program: program).version == version)
    }

    @Test("一覧をファイルから読む")
    func readsFile() throws {
        let program = FileManager.default.temporaryDirectory.appendingPathComponent("layout-\(UUID().uuidString)/app/9.9.9", isDirectory: true)
        try FileManager.default.createDirectory(at: program, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: program.deletingLastPathComponent().deletingLastPathComponent()) }
        try Data("Jinen=Jinen-1\n".utf8).write(to: program.appendingPathComponent(InstallationLayout.listFileName))
        #expect(InstallationLayout(program: program).data("Jinen").lastPathComponent == "Jinen-1")
    }
}
