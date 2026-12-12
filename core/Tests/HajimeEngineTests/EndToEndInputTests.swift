import Foundation
import HajimeApplication
@testable import HajimeDomain
import HajimeEngine
import HajimeTestSupport
import Testing

/// 本物の変換エンジンにキーの列を流し込み，確定する文字を確かめる．OS の部分を除いた端から端までの確認
@Suite("キーから確定まで(本物のエンジン)")
@MainActor
struct EndToEndInputTests {
    private func run(_ keys: String, then finalKeys: [KeyEvent.Key] = [.enter], settings: Settings = DefaultSettings.settings,
                     lexicon: FakeLexicon = FakeLexicon(words: ["python"])) throws -> (committed: String, marked: String) {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("hajime-e2e-\(UUID().uuidString)")
        let engine = try AzooKeyConverterEngine(memoryDirectory: directory, versionString: "e2e")
        let session = InputSession(converter: engine.makeSession(), lexicon: lexicon, settings: FakeSettings(settings))
        var committed = ""
        var marked = ""
        func apply(_ result: KeyResult) {
            for action in result.actions {
                if case .commit(let text) = action { committed += text }
                if case .setMarkedText(let text) = action { marked = text.text }
            }
        }
        for key in keys { apply(session.handle(KeyEvent(.character(key)), context: InputContext())) }
        let markedBeforeFinal = marked
        for key in finalKeys { apply(session.handle(KeyEvent(key), context: InputContext())) }
        return (committed, markedBeforeFinal)
    }

    @Test("R-01: ライブ変換の結果を Enter で確定する")
    func liveConversion() throws {
        let result = try run("kyouhaiitenkidesune")
        #expect(result.committed == result.marked)
        #expect(result.committed.contains("天気"))
    }

    @Test("Space と Enter で第 1 候補を確定する")
    func spaceThenEnter() throws {
        let result = try run("henkann", then: [.space, .enter])
        #expect(result.committed == "変換")
    }

    @Test("R-02: ローマ字のまま打った英単語は英単語で確定する")
    func correction() throws {
        #expect(try run("python").committed == "python")
    }

    @Test("R-02: 英語の混ざる文は英単語のまま確定し，分岐図では英単語を 1 つの文節にする", arguments: [
        ("pythongasugoi", "pythonがすごい", "pythonが"),
        ("gitwotukau", "gitを使う", "gitを"),
        ("konoIMEha", "このIMEは", "IMEは"),
        ("AAAmade", "AAAまで", "AAAまで"),
    ])
    func englishMixed(keys: String, expected: String, column: String) throws {
        let settings = DefaultSettings.settings
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("hajime-e2e-\(UUID().uuidString)")
        let engine = try AzooKeyConverterEngine(memoryDirectory: directory, versionString: "e2e")
        let lexicon = FakeLexicon(words: ["python", "git"])
        #expect(try run(keys, settings: settings, lexicon: lexicon).committed == expected)
        let session = InputSession(converter: engine.makeSession(), lexicon: lexicon, settings: FakeSettings(settings))
        for key in keys { _ = session.handle(KeyEvent(.character(key)), context: InputContext()) }
        var columns: [String] = []
        for action in session.handle(KeyEvent(.space), context: InputContext()).actions {
            if case .showLattice(let panel) = action { columns = panel.columns.map(\.text) }
        }
        print("HAJIME_MIXED \(keys) → \(columns.joined(separator: "|"))")
        #expect(columns.contains(column))
        #expect(columns.joined() == expected)
    }

    @Test("R-01: konnnitiha で こんにちは")
    func konnichiha() throws {
        #expect(try run("konnnitiha").committed == "こんにちは")
    }

    @Test("文節格子: 本物のエンジンで文を文節に分け，Space と Enter で確定する")
    func lattice() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("hajime-e2e-\(UUID().uuidString)")
        let engine = try AzooKeyConverterEngine(memoryDirectory: directory, versionString: "e2e")
        let session = InputSession(converter: engine.makeSession(), lexicon: FakeLexicon(), settings: FakeSettings())
        var lattice: LatticePanel?
        var committed = ""
        for key in "watashinonamaehanakanodesu" { _ = session.handle(KeyEvent(.character(key)), context: InputContext()) }
        for action in session.handle(KeyEvent(.space), context: InputContext()).actions {
            if case .showLattice(let panel) = action { lattice = panel }
        }
        let columns = try #require(lattice?.columns)
        #expect(columns.count >= 2)
        // 注目している文節だけが枝(候補)を持つ
        #expect(columns.filter(\.isFocused).count == 1)
        #expect(columns.allSatisfy { $0.isFocused == !$0.alternatives.isEmpty })
        for action in session.handle(KeyEvent(.enter), context: InputContext()).actions {
            if case .commit(let text) = action { committed += text }
        }
        #expect(committed == columns.map(\.text).joined())
        print("HAJIME_LATTICE", columns.map { "\($0.text)[\($0.alternatives.prefix(3).joined(separator: ","))]" }.joined(separator: " | "))
    }

    /// text の文字だけを知っている言語モデルの表(ほかの文字のある候補は点が大きく下がる)
    private func languageModel(knowing text: String) throws -> CharacterNGramModel {
        let keys = Set(text.unicodeScalars.map { CharacterNGramModel.hash([$0]) }).sorted()
        var data = Data(Array("HJLM1".utf8) + [0, 0, 0])
        func append<T>(_ value: T) { withUnsafeBytes(of: value) { data.append(contentsOf: $0) } }
        append(UInt32(1).littleEndian)
        append(UInt32(keys.count).littleEndian)
        append(Float(-30).bitPattern.littleEndian)
        append(Float(-1).bitPattern.littleEndian)
        for key in keys { append(key.littleEndian) }
        for _ in keys { append(Float(-0.1).bitPattern.littleEndian) }
        return try CharacterNGramModel(data: data)
    }

    @Test("R-01: 言語モデルで並べ直した文(R-25)の語の切れ目が並べ直す前と違っても，Space で見えている字を変えない(分岐図の 1 段目は入力中の表示と同じ)")
    func latticeKeepsRescoredSentence() throws {
        let shown = "今朝早く家を出た"
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("hajime-e2e-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let engine = try AzooKeyConverterEngine(memoryDirectory: directory, versionString: "e2e", languageModel: try languageModel(knowing: shown))
        let converter = engine.makeSession()
        let session = InputSession(converter: converter, lexicon: FakeLexicon(), settings: FakeSettings())
        var marked = ""
        var columns: [String] = []
        func apply(_ actions: [ClientAction]) {
            for action in actions {
                if case .setMarkedText(let text) = action { marked = text.text }
                if case .showLattice(let panel) = action { columns = panel.columns.map(\.text) }
            }
        }
        for key in "kesahayakuiewodeta" { apply(session.handle(KeyEvent(.character(key)), context: InputContext()).actions) }
        apply(session.settle(context: InputContext()))
        // 前提: 並べ直した文が見えていて，並べ直す前の語の並び(今朝は｜約｜…)とは字も切れ目も違う
        #expect(marked == shown)
        #expect(converter.segmentationWords(for: "けさはやくいえをでた").map(\.text).joined() != shown)
        apply(session.handle(KeyEvent(.space), context: InputContext()).actions)
        #expect(columns.count >= 2)
        #expect(columns.joined() == shown)
        #expect(marked == shown)
    }

    @Test("nn は必ず ん．あとの母音・や行は そのまま読む(標準のローマ字)．Enter でも Space のあとでも同じ読みから変換する", arguments: [
        ("kannei", "寛永"),
        ("kinnenn", "禁煙|近縁"),
        ("sinnai", "親愛"),
        ("hannei", "反映"),
        ("hunniki", "雰囲気"),
        ("honnya", "本屋"),
        ("sennen", "1000円|千円"),
        ("kannnei", "甘寧|かんねい"),
        ("kinnnenn", "近年"),
        ("konnnichiha", "こんにちは"),
        ("konnnitiha", "こんにちは"),
        ("onnna", "女"),
        ("nihon", "日本"),
        ("kanji", "漢字|感じ|幹事"),
    ])
    func doubleNIsNasal(keys: String, expected: String) throws {
        let accepted = expected.split(separator: "|").map(String.init)
        let entered = try run(keys)
        let converted = try run(keys, then: [.space, .enter])
        #expect(accepted.contains(entered.committed))
        #expect(accepted.contains(converted.committed))
    }

    @Test("nn のあとの母音の読みは，Space のあと Esc で戻って続けて打っても変わらない(kannei → 寛永)")
    func doubleNStaysAfterEscape() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("hajime-e2e-\(UUID().uuidString)")
        let engine = try AzooKeyConverterEngine(memoryDirectory: directory, versionString: "e2e")
        let session = InputSession(converter: engine.makeSession(), lexicon: FakeLexicon(), settings: FakeSettings())
        var committed = ""
        var marked = ""
        func press(_ key: KeyEvent.Key) {
            for action in session.handle(KeyEvent(key), context: InputContext()).actions {
                if case .commit(let text) = action { committed += text }
                if case .setMarkedText(let text) = action { marked = text.text }
            }
        }
        for key in "kannei" { press(.character(key)) }
        #expect(marked == "寛永")
        press(.space)
        #expect(marked == "寛永")
        press(.escape)
        #expect(marked == "かんえい")
        for key in "no" { press(.character(key)) }
        press(.enter)
        #expect(committed == "寛永の")
    }
}
