import HajimeApplication
import HajimeDomain
import HajimeTestSupport
import Testing

@MainActor
@Suite("親指シフト入力の操作の流れ")
struct ThumbShiftScenarioTests {
    /// 入力先と時計．キーは打った時刻(ミリ秒)と一緒に渡し，判定時間が過ぎたら InputSession に知らせる
    @MainActor
    private final class Editor {
        let settings: FakeSettings
        let session: InputSession
        var context = InputContext()
        private(set) var committed = ""
        private(set) var marked = ""
        private(set) var actions: [ClientAction] = []
        private var time: UInt32 = 1000

        init(_ settings: Settings, converter: FakeConverter = FakeConverter()) {
            self.settings = FakeSettings(settings)
            session = InputSession(converter: converter, lexicon: FakeLexicon(), settings: self.settings)
        }

        /// 前のキーから milliseconds たって打つ
        @discardableResult
        func press(_ key: KeyEvent.Key, after milliseconds: UInt32 = 200, label: String? = nil, modifiers: KeyEvent.Modifiers = [], isRepeat: Bool = false) -> Bool {
            if let wait = session.thumbShiftWait, Int(milliseconds) > wait { apply(session.resolveThumbShift()) }
            time &+= milliseconds
            let result = session.handle(KeyEvent(key, modifiers: modifiers, keyLabel: label, pressedAt: time, isRepeat: isRepeat), context: context)
            apply(result.actions)
            return result.handled
        }

        /// かなを打つ．親指キーの要るかなは，親指キーを 20 ミリ秒後に打つ
        func type(_ text: String) {
            let keys = "qwertyuiop@[asdfghjkl;zxcvbnm,./".map(String.init)
            for kana in text.map(String.init) {
                if let key = keys.first(where: { ThumbShiftLayout.nicola.output(forKey: $0, thumb: nil) == kana }) {
                    press(.character(Character(key)), label: key)
                } else if let key = keys.first(where: { ThumbShiftLayout.nicola.output(forKey: $0, thumb: .left) == kana }) {
                    press(.character(Character(key)), label: key)
                    press(.muhenkan, after: 20)
                } else if let key = keys.first(where: { ThumbShiftLayout.nicola.output(forKey: $0, thumb: .right) == kana }) {
                    press(.character(Character(key)), label: key)
                    press(.henkan, after: 20)
                }
            }
        }

        /// 打つのをやめて，判定時間が過ぎる
        func wait() { apply(session.resolveThumbShift()) }

        func apply(_ actions: [ClientAction]) {
            self.actions = actions
            for action in actions {
                if case .commit(let text) = action { committed += text }
                if case .setMarkedText(let text) = action { marked = text.text }
            }
        }
    }

    private func settings(_ change: (inout Settings) -> Void = { _ in }) -> Settings {
        var settings = Settings()
        settings.inputStyle = .thumbShift
        settings.liveConversion = false
        settings.candidatePresentation = .list
        change(&settings)
        return settings
    }

    @Test("単独・同側・反対側の親指キーで打ち，Space で変換し，Esc で読みに戻し，Backspace で消し，Enter で確定する")
    func conversionFlow() {
        let editor = Editor(settings(), converter: FakeConverter(["がっこう": [("学校", nil), ("がっこう", nil)]]))
        editor.type("がっこう")
        editor.wait()
        #expect(editor.marked == "がっこう")
        editor.press(.space)
        #expect(editor.marked == "学校")
        editor.press(.escape)
        #expect(editor.marked == "がっこう")
        editor.press(.backspace)
        #expect(editor.marked == "がっこ")
        #expect(editor.press(.enter))
        #expect(editor.committed == "がっこ")
        #expect(!editor.session.wantsAllKeys)
    }

    @Test("句読点と中黒は設定の文字にし，「，」のキーはそのまま入れる")
    func punctuationFollowsSettings() {
        let editor = Editor(settings { $0.punctuation = .commaPeriod; $0.slash = .slash })
        for key in ["@", "q", "/", "p"] { editor.press(.character(Character(key)), label: key) }
        editor.wait()
        #expect(editor.marked == "，．／，")
    }

    @Test("打ってすぐ Enter や Space を押しても，決まっていない文字を落とさない")
    func decidesBeforeOtherKeys() {
        let editor = Editor(settings(), converter: FakeConverter(["か": [("蚊", nil)]]))
        editor.press(.character("w"), label: "w")
        #expect(editor.marked.isEmpty)
        #expect(editor.session.wantsAllKeys)
        #expect(editor.press(.enter, after: 10))
        #expect(editor.committed == "か")
        editor.press(.character("w"), label: "w")
        editor.press(.space, after: 10)
        #expect(editor.marked == "蚊")
        editor.press(.enter)
        #expect(editor.committed == "か蚊")
    }

    @Test("判定時間を過ぎて打った親指キーは，そのキーの働きをする．過ぎる前なら同時打鍵になる")
    func thumbAloneConverts() {
        let editor = Editor(settings(), converter: FakeConverter(["か": [("蚊", nil)], "が": [("蛾", nil)]]))
        editor.press(.character("w"), label: "w")
        editor.press(.henkan, after: 150)
        #expect(editor.marked == "か")
        editor.wait()
        #expect(editor.marked == "蚊")
        editor.press(.enter)
        editor.press(.character("w"), label: "w")
        editor.press(.henkan, after: 100)
        editor.wait()
        #expect(editor.marked == "が")
        editor.press(.henkan)
        editor.wait()
        #expect(editor.marked == "蛾")
    }

    @Test("同時打鍵の判定時間は設定で変わる", arguments: [(50, "か"), (200, "が")])
    func windowSetting(window: Int, expected: String) {
        let editor = Editor(settings { $0.thumbShiftWindow = window })
        editor.press(.character("w"), label: "w")
        editor.press(.henkan, after: 120)
        editor.wait()
        #expect(editor.marked == expected)
    }

    @Test("変換中に打つと，選んでいる候補で確定してから新しい読みを始める")
    func typingWhileConverting() {
        let editor = Editor(settings(), converter: FakeConverter(["か": [("蚊", nil)]]))
        editor.type("か")
        editor.press(.space)
        #expect(editor.marked == "蚊")
        editor.type("が")
        editor.wait()
        #expect(editor.committed == "蚊")
        #expect(editor.marked == "が")
    }

    @Test("Space を親指キーにしても，単独なら空白・変換・次の候補になり，文字と同時なら親指シフトになる")
    func spaceAsThumb() {
        let editor = Editor(settings { $0.thumbShiftKeys = .spaceHenkan }, converter: FakeConverter(["え": [("絵", nil), ("江", nil)]]))
        // 入力していないときの空白．キーはもうアプリに渡せないので確定して入れる
        #expect(editor.press(.space))
        editor.wait()
        #expect(editor.committed == " ")
        editor.press(.space)
        editor.press(.character("w"), after: 30, label: "w")
        editor.wait()
        #expect(editor.marked == "え")
        editor.press(.space)
        editor.wait()
        #expect(editor.marked == "絵")
        editor.press(.space)
        editor.wait()
        #expect(editor.marked == "江")
        editor.press(.enter)
        #expect(editor.committed == " 江")
    }

    @Test("入力していないときに無変換・変換を単独で押しても，文字は入らない")
    func thumbAloneWhileIdle() {
        let editor = Editor(settings())
        for key in [KeyEvent.Key.muhenkan, .henkan] {
            #expect(editor.press(key))
            editor.wait()
        }
        #expect(editor.committed.isEmpty && editor.marked.isEmpty)
        #expect(!editor.session.wantsAllKeys)
    }

    @Test("入力欄を離れる・英数に切り替えるときに，決まっていない文字を落とさない")
    func leavingDecides() {
        let editor = Editor(settings())
        editor.press(.character("w"), label: "w")
        editor.apply(editor.session.deactivate())
        #expect(editor.committed == "か")
        editor.press(.character("e"), label: "e")
        editor.apply(editor.session.setMode(.direct))
        #expect(editor.committed == "かた")
        // 英数のモードでは判定せず，アプリに渡す
        #expect(!editor.press(.character("w"), label: "w"))
        #expect(!editor.press(.space))
        #expect(!editor.session.wantsAllKeys)
    }

    @Test("確定の取り消しは，同時打鍵の判定を挟んでも次のキーで戻せる")
    func undoCommit() {
        let editor = Editor(settings(), converter: FakeConverter(["か": [("蚊", nil)]]))
        editor.context.canReplacePrecedingText = true
        editor.type("か")
        editor.press(.space)
        editor.press(.enter)
        #expect(editor.committed == "蚊")
        #expect(editor.session.hasUndoableCommit)
        editor.context.precedingText = "蚊"
        editor.press(.backspace, modifiers: .control)
        #expect(editor.marked == "蚊")
    }

    @Test("数字・Shift を押した英字・テンキー・Ctrl の組み合わせは判定せず，ローマ字入力と同じに扱う")
    func otherKeys() {
        let editor = Editor(settings())
        editor.press(.character("1"), label: "1")
        #expect(editor.marked == "1")
        editor.type("か")
        editor.press(.character("2"), after: 10, label: "2")
        #expect(editor.marked == "1か2")
        editor.press(.enter)
        #expect(!editor.press(.character("c"), label: "c", modifiers: .control))
    }

    @Test("押し続けたキーは，親指キーと組にした文字をくり返す")
    func repeats() {
        let editor = Editor(settings())
        editor.press(.henkan)
        editor.press(.character("w"), after: 20, label: "w")
        editor.press(.character("w"), after: 500, label: "w", isRepeat: true)
        editor.press(.character("w"), after: 30, label: "w", isRepeat: true)
        #expect(editor.marked == "ががが")
    }

    @Test("ライブ変換でも，決まった文字だけを変換して見せる")
    func liveConversion() {
        let editor = Editor(settings { $0.liveConversion = true }, converter: FakeConverter(["がっこう": [("学校", nil)]]))
        editor.type("がっこう")
        editor.wait()
        editor.apply(editor.session.settle(context: editor.context))
        #expect(editor.marked == "学校")
        editor.press(.enter)
        #expect(editor.committed == "学校")
    }

    @Test("濁点と半濁点のキーは，前のかなと合わせる")
    func voicedMarks() {
        let editor = Editor(settings())
        editor.type("か")
        editor.press(.character("["), label: "[")
        editor.type("は")
        editor.press(.character("["), label: "[")
        editor.press(.muhenkan, after: 20)
        editor.wait()
        #expect(editor.marked == "がぱ")
    }

    @Test("文節をその場で打ち直すときも親指シフトで打てる")
    func inlineEdit() {
        let editor = Editor(settings {
            $0.candidatePresentation = .segmentList
            $0.keymap.entries.append(KeymapEntry(.converting, KeyStroke(.function(12)), .editSegment))
        }, converter: FakeConverter(["か": [("蚊", nil)], "が": [("蛾", nil)]], clauses: ["か": [("蚊", 1)], "が": [("蛾", 1)]]))
        editor.type("か")
        editor.press(.space)
        editor.press(.function(12))
        editor.type("が")
        editor.press(.space)
        editor.press(.enter)
        #expect(editor.committed == "蛾")
    }

    @Test("パスワード欄と，IME を使わないアプリでは，キーをすべてアプリに渡す")
    func passesKeysThrough() {
        let editor = Editor(settings())
        editor.context = InputContext(isSecure: true)
        for key in [KeyEvent.Key.character("w"), .henkan, .muhenkan, .space] { #expect(!editor.press(key, label: "w")) }
        editor.context = InputContext(profile: .direct)
        for key in [KeyEvent.Key.character("w"), .henkan, .muhenkan, .space] { #expect(!editor.press(key, label: "w")) }
        #expect(editor.committed.isEmpty && editor.marked.isEmpty)
    }

    @Test("決まっていない打鍵を持ったままパスワード欄に移っても，その文字を入れない")
    func dropsPendingInSecureField() {
        let editor = Editor(settings())
        editor.press(.character("w"), label: "w")
        editor.context = InputContext(isSecure: true)
        #expect(!editor.press(.character("e"), after: 10, label: "e"))
        #expect(!editor.session.wantsAllKeys)
        editor.wait()
        #expect(editor.committed.isEmpty && editor.marked.isEmpty)
    }

    @Test("ほかの入力方式では，親指キーもこれまでどおりに働き，キーを待たせない", arguments: InputStyle.allCases.filter { $0 != .thumbShift })
    func otherStylesUnaffected(style: InputStyle) {
        let editor = Editor(settings { $0.inputStyle = style })
        for key in [KeyEvent.Key.character("w"), .henkan, .muhenkan, .space, .character("e")] {
            editor.press(key, label: "w")
            #expect(editor.session.thumbShiftWait == nil)
            #expect(editor.session.resolveThumbShift().isEmpty)
        }
    }
}
