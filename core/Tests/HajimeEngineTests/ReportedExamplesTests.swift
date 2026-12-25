import Foundation
import HajimeApplication
import HajimeDomain
import HajimeEngine
import HajimeTestSupport
import Testing

/// 利用者から報告された例を，本物の Zenzai でキーから確定まで確かめる．
/// モデルが要るので，環境変数 HAJIME_ZENZAI_MODEL にモデルの場所があるときだけ動かす
@Suite("報告された例(Zenzai)", .serialized, .enabled(if: ProcessInfo.processInfo.environment["HAJIME_ZENZAI_MODEL"] != nil))
@MainActor
struct ReportedExamplesTests {
    /// pauses なら，打鍵が止まって表示が止まったあとの変換(Zenzai)に替わってから Enter を押す．
    /// 止まる前の Enter は見えている文を確定するので，Zenzai が遅い環境では Zenzai の答えにならない
    private func commit(_ keys: String, precedingText: String? = nil, pauses: Bool = false) throws -> String {
        let path = try #require(ProcessInfo.processInfo.environment["HAJIME_ZENZAI_MODEL"])
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("hajime-reported-\(UUID().uuidString)")
        let engine = try AzooKeyConverterEngine(memoryDirectory: directory, versionString: "reported", zenzai: try ZenzaiModel.verified(at: URL(fileURLWithPath: path)))
        engine.apply(.zenzaiAndJinen)
        let session = InputSession(converter: engine.makeSession(), lexicon: FakeLexicon(words: ["python"]), settings: FakeSettings())
        var committed = ""
        let context = InputContext(precedingText: precedingText)
        for key in keys {
            for action in session.handle(KeyEvent(.character(key)), context: context).actions {
                if case .commit(let text) = action { committed += text }
            }
        }
        if pauses { _ = session.settle(context: context) }
        for action in session.handle(KeyEvent(.enter), context: context).actions {
            if case .commit(let text) = action { committed += text }
        }
        return committed
    }

    @Test("「pythonがすごい」を Enter 1 回で打てる")
    func pythonGa() throws {
        #expect(try commit("pythongasugoi").hasPrefix("pythonが"))
    }

    @Test("「AAA」のあとの「まで」は「間で」にしない")
    func madeAfterAAA() throws {
        #expect(try commit("made", precedingText: "AAA") == "まで")
    }

    @Test("辞書に無いカタカナ語(ubuntu → うぶんつ)を，分岐図で「ウブ｜ンツ」「ウブン｜ツ」と切らない")
    func katakanaWordStaysTogether() throws {
        let path = try #require(ProcessInfo.processInfo.environment["HAJIME_ZENZAI_MODEL"])
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("hajime-reported-\(UUID().uuidString)")
        let engine = try AzooKeyConverterEngine(memoryDirectory: directory, versionString: "reported", zenzai: try ZenzaiModel.verified(at: URL(fileURLWithPath: path)))
        engine.apply(.zenzaiAndJinen)
        var settings = DefaultSettings.settings
        settings.typoCorrection = .off
        let session = InputSession(converter: engine.makeSession(), lexicon: FakeLexicon(), settings: FakeSettings(settings))
        for key in "ubuntuwoireru" { _ = session.handle(KeyEvent(.character(key)), context: InputContext()) }
        var columns: [String] = []
        for action in session.handle(KeyEvent(.space), context: InputContext()).actions {
            if case .showLattice(let panel) = action { columns = panel.columns.map(\.text) }
        }
        #expect(columns.count > 0)
        #expect(!columns.contains { $0.first.map { !ClauseSplitter.canStartClause(with: $0) } ?? false })
        #expect(!zip(columns, columns.dropFirst()).contains { SegmentSplitter.cutsWord(before: $0, after: $1) })
    }

    @Test("「更新お願いします」の「ん」を nn で打っても「更新の願いします」にしない", arguments: ["kousinnonegaisimasu", "koushinnonegaishimasu"])
    func requestAfterNasal(keys: String) throws {
        #expect(try commit(keys) == "更新お願いします")
    }

    /// 英字が残っていないか
    private static func isJapanese(_ text: String) -> Bool { !text.contains { $0.isASCII } }

    @Test("「めちゃくちゃ」の途中(metyaku)で打鍵が止まっても，途中の met を英単語にしない．続きを打てば「めちゃくちゃ」になり，止まったまま変換しても日本語が出る")
    func pauseInsideWord() throws {
        let path = try #require(ProcessInfo.processInfo.environment["HAJIME_ZENZAI_MODEL"])
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("hajime-reported-\(UUID().uuidString)")
        let engine = try AzooKeyConverterEngine(memoryDirectory: directory, versionString: "reported", zenzai: try ZenzaiModel.verified(at: URL(fileURLWithPath: path)))
        engine.apply(.zenzaiAndJinen)
        func session() -> InputSession {
            InputSession(converter: engine.makeSession(), lexicon: FakeLexicon(words: ["met"]), settings: FakeSettings())
        }
        func marked(_ actions: [ClientAction]) -> String? {
            actions.compactMap { if case .setMarkedText(let text) = $0 { text.text } else { nil } }.last
        }
        let typing = session()
        for key in "metyaku" { _ = typing.handle(KeyEvent(.character(key)), context: InputContext()) }
        let settled = try #require(marked(typing.settle(context: InputContext())))
        #expect(Self.isJapanese(settled), "\(settled)")
        for key in "tya" { _ = typing.handle(KeyEvent(.character(key)), context: InputContext()) }
        var committed = ""
        for action in typing.handle(KeyEvent(.enter), context: InputContext()).actions {
            if case .commit(let text) = action { committed += text }
        }
        #expect(committed == "めちゃくちゃ")
        // 止まったまま変換しても，日本語の変換が出る
        let converting = session()
        for key in "metyaku" { _ = converting.handle(KeyEvent(.character(key)), context: InputContext()) }
        _ = converting.settle(context: InputContext())
        var column: LatticePanel.Column?
        for action in converting.handle(KeyEvent(.space), context: InputContext()).actions {
            if case .showLattice(let panel) = action { column = panel.columns.first }
        }
        #expect(column.map { Self.isJapanese($0.text) } == true)
        #expect(column?.alternatives.contains { !$0.contains(where: \.isASCII) } == true)
    }

    @Test("「Cloudflareで取ったドメイン」")
    func cloudflare() throws {
        #expect(try commit("kuraudohureadetottadomeinn", pauses: true).contains("取った"))
    }

    @Test("「Cloudflareで取ったドメイン」を止まらずに打って確定すると，そのとき見えていた文がそのまま入る")
    func cloudflareWithoutPause() throws {
        let path = try #require(ProcessInfo.processInfo.environment["HAJIME_ZENZAI_MODEL"])
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("hajime-reported-\(UUID().uuidString)")
        let engine = try AzooKeyConverterEngine(memoryDirectory: directory, versionString: "reported", zenzai: try ZenzaiModel.verified(at: URL(fileURLWithPath: path)))
        engine.apply(.zenzaiAndJinen)
        let session = InputSession(converter: engine.makeSession(), lexicon: FakeLexicon(), settings: FakeSettings())
        var shown = ""
        for key in "kuraudohureadetottadomeinn" {
            for action in session.handle(KeyEvent(.character(key)), context: InputContext()).actions {
                if case .setMarkedText(let text) = action { shown = text.text }
            }
        }
        let committed = session.handle(KeyEvent(.enter), context: InputContext()).actions.compactMap { if case .commit(let text) = $0 { text } else { nil } }.joined()
        #expect(shown.hasSuffix("ドメイン"))
        #expect(committed == shown)
    }
}
