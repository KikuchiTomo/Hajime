import HajimeApplication
import HajimeDomain
import HajimeTestSupport
import Testing

@MainActor
@Suite("取り込んだ同時打鍵の配列の操作の流れ")
struct ChordLayoutScenarioTests {
    @MainActor
    private final class Editor {
        let session: InputSession
        let context = InputContext()
        private(set) var marked = ""
        private(set) var committed = ""
        private var time: UInt32 = 1000

        init(_ settings: Settings) {
            session = InputSession(converter: FakeConverter(), lexicon: FakeLexicon(), settings: FakeSettings(settings))
        }

        func event(_ key: KeyEvent.Key, label: String?, isRepeat: Bool = false) -> KeyEvent {
            KeyEvent(key, keyLabel: label, pressedAt: time, isRepeat: isRepeat)
        }

        @discardableResult
        func press(_ key: KeyEvent.Key, label: String? = nil, after milliseconds: UInt32 = 200) -> Bool {
            if let wait = session.thumbShiftWait, Int(milliseconds) > wait { apply(session.resolveThumbShift()) }
            time &+= milliseconds
            let result = session.handle(event(key, label: label), context: context)
            apply(result.actions)
            return result.handled
        }

        func key(_ name: String, after milliseconds: UInt32 = 200) {
            press(.character(Character(name)), label: name, after: milliseconds)
        }

        func release(_ key: KeyEvent.Key, label: String? = nil, after milliseconds: UInt32 = 10) {
            time &+= milliseconds
            apply(session.release(event(key, label: label)))
        }

        func wait() { apply(session.resolveThumbShift()) }

        func apply(_ actions: [ClientAction]) {
            for action in actions {
                if case .commit(let text) = action { committed += text }
                if case .setMarkedText(let text) = action { marked = text.text }
            }
        }
    }

    /// このテストのために作った小さい配列．a は「あ」，s は「い」，a と s の同時打鍵は「き」，d は「う」，
    /// x を先に押してから a は「ぱ」，Space を押しながら a は「ざ」，左の親指キーと s は「じ」
    private static let rules = [
        ChordRule(keys: ["a"], output: "あ"), ChordRule(keys: ["s"], output: "い"), ChordRule(keys: ["d"], output: "う"),
        ChordRule(keys: ["a", "s"], output: "き"), ChordRule(keys: ["x", "a"], kind: .prefix, output: "ぱ"),
        ChordRule(keys: ["space", "a"], kind: .held, output: "ざ"), ChordRule(keys: [ChordLayout.leftThumbName, "s"], output: "じ"),
    ]

    private func settings(_ change: (inout Settings) -> Void = { _ in }) -> Settings {
        var settings = Settings()
        settings.inputStyle = .thumbShift
        settings.romajiTable = .custom
        settings.chordLayoutRows = Self.rules
        settings.liveConversion = false
        settings.candidatePresentation = .list
        change(&settings)
        return settings
    }

    @Test("同時: 文字キーどうしを判定時間以内に打てば 1 つのかな，ずれたら別々のかな")
    func simultaneous() {
        let editor = Editor(settings())
        editor.key("a")
        editor.key("s", after: 30)
        editor.wait()
        #expect(editor.marked == "き")
        editor.key("d", after: 300)
        editor.key("a", after: 300)
        editor.key("s", after: 300)
        editor.wait()
        #expect(editor.marked == "きうあい")
    }

    @Test("離す順: 先に押したキーを離したら判定時間を待たずに決まる")
    func releasing() {
        let editor = Editor(settings())
        editor.key("a")
        editor.key("s", after: 20)
        editor.release(.character("a"), label: "a")
        #expect(editor.marked == "き")
    }

    @Test("前置シフトと連続シフトと設定の親指キー")
    func shifts() {
        let editor = Editor(settings())
        editor.key("x")
        editor.release(.character("x"), label: "x")
        editor.key("a", after: 400)
        #expect(editor.marked == "ぱ")
        editor.press(.space, after: 400)
        editor.key("a", after: 50)
        editor.release(.character("a"), label: "a")
        editor.release(.space)
        #expect(editor.marked == "ぱざ")
        // 設定の左の親指キー(無変換)と s の同時打鍵
        editor.press(.muhenkan, after: 400)
        editor.key("s", after: 20)
        editor.wait()
        #expect(editor.marked == "ぱざじ")
    }

    @Test("標準に戻すと NICOLA に戻り，配列の行は残る")
    func backToNicola() {
        let editor = Editor(settings { $0.romajiTable = .standard })
        editor.key("w")
        editor.wait()
        #expect(editor.marked == "か")
        #expect(settings { $0.romajiTable = .standard }.chordLayoutRows == Self.rules)
        #expect(settings { $0.romajiTable = .standard }.chordLayout == nil)
        #expect(settings().chordLayout != nil)
    }

    @Test("配列にないキーは，待っている打鍵を決めてから普通に処理する")
    func unlistedKey() {
        let editor = Editor(settings())
        editor.key("a")
        editor.press(.enter, after: 30)
        #expect(editor.committed == "あ")
    }
}
