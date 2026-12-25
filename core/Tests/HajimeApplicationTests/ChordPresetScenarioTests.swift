import HajimeApplication
import HajimeDomain
import HajimeTestSupport
import Testing

/// 同梱の配列で，キーを打つ列を配列の行から作って入力セッションに流し，出るかなや操作が行のとおりになる
@MainActor
@Suite("同梱のかな配列の操作の流れ")
struct ChordPresetScenarioTests {
    /// 1 つの行を打つキー．thumb は親指シフトの判定を使う配列(行を持たない)の親指キー
    private struct Row {
        var keys: [String]
        var kind = ChordRule.Kind.simultaneous
        var output: String
    }

    private static let keyNames = "1234567890-^¥qwertyuiop@[asdfghjkl;:]zxcvbnm,./_".map(String.init)

    private static func rows(of choice: ThumbShiftLayoutChoice) throws -> [Row] {
        if let rules = choice.rules { return rules.map { Row(keys: $0.keys, kind: $0.kind, output: $0.output) } }
        let layout = try #require(choice.thumbShiftLayout)
        return keyNames.flatMap { key -> [Row] in
            let plain = layout.output(forKey: key, thumb: nil)
            let shifted = layout.shiftedOutput(for: KeyEvent(.character(key.first ?? " "), modifiers: .shift, keyLabel: key))
            return [plain.map { Row(keys: [key], output: $0) }, shifted.map { Row(keys: [ChordLayout.shiftName, key], kind: .held, output: $0) }].compactMap { $0 }
                + [(ThumbShiftLayout.Thumb.left, ChordLayout.leftThumbName), (.right, ChordLayout.rightThumbName)].compactMap { thumb, name in
                    layout.output(forKey: key, thumb: thumb).flatMap { $0 == plain ? nil : Row(keys: [key, name], output: $0) }
                }
        }
    }

    /// 入力先と時計
    @MainActor
    private final class Editor {
        let session: InputSession
        private(set) var marked = ""
        private(set) var committed = ""
        private(set) var sent: [KeyEvent] = []
        private var time: UInt32 = 1000

        init(_ choice: ThumbShiftLayoutChoice) {
            var settings = Settings()
            settings.inputStyle = .thumbShift
            settings.thumbShiftLayout = choice
            settings.liveConversion = false
            session = InputSession(converter: FakeConverter(), lexicon: FakeLexicon(), settings: FakeSettings(settings))
        }

        private func apply(_ actions: [ClientAction]) {
            for action in actions {
                switch action {
                case .setMarkedText(let text): marked = text.text
                case .commit(let text): committed += text
                case .sendKey(let event): sent.append(event)
                default: break
                }
            }
        }

        private func event(_ name: String, modifiers: KeyEvent.Modifiers = []) -> KeyEvent {
            let key: KeyEvent.Key = switch name {
            case "space": .space
            case "¥": .yen
            case ChordLayout.leftThumbName: .muhenkan
            case ChordLayout.rightThumbName: .henkan
            default: .character(Character(name))
            }
            return KeyEvent(key, modifiers: modifiers, keyLabel: name.count == 1 ? name : nil, pressedAt: time)
        }

        func down(_ name: String, after milliseconds: UInt32 = 20, modifiers: KeyEvent.Modifiers = []) {
            if let wait = session.thumbShiftWait, Int(milliseconds) > wait { apply(session.resolveThumbShift()) }
            time &+= milliseconds
            apply(session.handle(event(name, modifiers: modifiers), context: InputContext()).actions)
        }

        func up(_ name: String, after milliseconds: UInt32 = 10) {
            time &+= milliseconds
            apply(session.release(event(name)))
        }

        func type(_ row: Row) {
            if row.kind == .prefix {
                // 前置シフトは，離してから次を打つ
                for name in row.keys {
                    down(name, after: 300)
                    up(name)
                }
            } else if row.keys[0] == ChordLayout.shiftName {
                down(row.keys[1], after: 300, modifiers: .shift)
                up(row.keys[1])
            } else {
                // 相互シフトは，判定時間よりゆっくり重ねる
                for (index, name) in row.keys.enumerated() { down(name, after: index == 0 ? 300 : row.kind.isMutual ? 250 : 20) }
                for name in row.keys.reversed() { up(name) }
            }
        }

        func settle() { apply(session.resolveThumbShift()) }
    }

    @Test("どの行も，その行のキーを打つと，行の文字が入る", arguments: ThumbShiftLayoutChoice.allCases)
    func everyRow(choice: ThumbShiftLayoutChoice) throws {
        var checked = 0
        for row in try Self.rows(of: choice) {
            // 文字だけを出す行．操作を出す行は，下のテストで確かめる
            guard let output = ChordOutput(row.output), case .text(let text)? = output.steps.first, output.steps.count == 1 else { continue }
            let editor = Editor(choice)
            editor.type(row)
            editor.settle()
            #expect(editor.marked + editor.committed == text, "\(choice) \(row.keys)")
            checked += 1
        }
        #expect(checked >= 60)
    }

    private static let voiced: [Character: (Character, String)] = {
        var table: [Character: (Character, String)] = [:]
        for (plain, marked) in zip("かきくけこさしすせそたちつてとはひふへほう", "がぎぐげござじずぜぞだぢづでどばびぶべぼゔ") { table[marked] = (plain, "゛") }
        for (plain, marked) in zip("はひふへほ", "ぱぴぷぺぽ") { table[marked] = (plain, "゜") }
        return table
    }()

    /// 読みを打つ行の並び．直接打てる並びを先頭から長く当て，無ければ濁点・半濁点に分ける．打てなければ nil
    private static func plan(_ reading: String, _ rows: [Row]) -> [Row]? {
        var byOutput: [String: Row] = [:]
        for row in rows where byOutput[row.output] == nil { byOutput[row.output] = row }
        var steps: [Row] = []
        var rest = Substring(reading)
        while let first = rest.first {
            if let length = (1...min(3, rest.count)).reversed().first(where: { byOutput[String(rest.prefix($0))] != nil }), let row = byOutput[String(rest.prefix(length))] {
                steps.append(row)
                rest = rest.dropFirst(length)
            } else if let (base, mark) = voiced[first], let plain = byOutput[String(base)], let marker = byOutput[mark] {
                steps += [plain, marker]
                rest = rest.dropFirst()
            } else {
                return nil
            }
        }
        return steps
    }

    @Test("文を打つキーの列で，正しいかなが出る", arguments: ThumbShiftLayoutChoice.allCases.filter { $0 != .romajiChord },
          ["きょうはいいてんきですね", "ありがとうございます", "しゃしんをとりました", "ぱんとぎゅうにゅう", "ちょっとふるいじてんしゃにのってへやへもどる",
           "ひゃくえんでぬのをかったのはゆめだ", "あめがふるまえにせんたくものをとりこむ"])
    func typing(choice: ThumbShiftLayoutChoice, reading: String) throws {
        let editor = Editor(choice)
        // ナラコードには「ゃ」だけを打つキーが無い(「しゃ」「きゃ」のように組で打つ)
        guard let steps = Self.plan(reading, try Self.rows(of: choice)) else {
            #expect(choice == .nara && reading.contains("ゃ"), "\(choice) で打てない")
            return
        }
        for step in steps { editor.type(step) }
        editor.settle()
        #expect(editor.marked + editor.committed == reading)
    }

    // MARK: 薙刀式

    @Test("薙刀式: Backspace・矢印・Enter は，組み立て中は組み立て中の文字に，組み立てていなければアプリに効く")
    func naginataEditing() {
        let editor = Editor(.naginata)
        editor.type(Row(keys: ["u"], output: ""))
        #expect(editor.sent == [KeyEvent(.backspace)])
        editor.type(Row(keys: ["j"], output: ""))
        editor.type(Row(keys: ["k"], output: ""))
        #expect(editor.marked == "あい")
        editor.type(Row(keys: ["u"], output: ""))
        #expect(editor.marked == "あ")
        // v と m で Enter．組み立て中は確定し，もう一度で改行
        editor.type(Row(keys: ["v", "m"], kind: .mutual, output: ""))
        #expect(editor.committed == "あ")
        #expect(editor.sent.count == 1)
        editor.type(Row(keys: ["v", "m"], kind: .mutual, output: ""))
        #expect(editor.sent.last == KeyEvent(.enter))
    }

    @Test("薙刀式: 句読点はスペースを押しながら打ち，そこまでを確定する")
    func naginataPunctuation() {
        let editor = Editor(.naginata)
        editor.type(Row(keys: ["j"], output: ""))
        editor.type(Row(keys: ["space", "m"], kind: .held, output: ""))
        #expect(editor.committed == "あ。")
        #expect(editor.sent.isEmpty)
    }

    @Test("薙刀式: 編集モードの操作．選びながらの移動・切り取り・括弧と改行")
    func naginataEditMode() {
        let editor = Editor(.naginata)
        editor.type(Row(keys: ["c", "v", "l"], kind: .mutualShift, output: ""))
        #expect(editor.sent == Array(repeating: KeyEvent(.left, modifiers: .shift), count: 7))
        editor.type(Row(keys: ["c", "v", "u"], kind: .mutualShift, output: ""))
        #expect(editor.sent.last == KeyEvent(.character("x"), modifiers: .control))
        // 」と改行と「．改行のあとに文字が続くので，順が入れ替わらないよう，改行も文字として入れる
        editor.type(Row(keys: ["m", ",", "v"], kind: .mutualShift, output: ""))
        #expect(editor.committed == "」\n「")
        #expect(editor.sent.count == 8)
        #expect(editor.marked.isEmpty)
    }

    @Test("薙刀式: 編集モードのキーを押し続けて，続けて動かせる")
    func naginataHeldEditMode() {
        let editor = Editor(.naginata)
        for key in ["d", "f"] { editor.down(key) }
        for _ in 0..<3 {
            editor.down("j")
            editor.up("j")
        }
        for key in ["d", "f"] { editor.up(key) }
        #expect(editor.sent == Array(repeating: KeyEvent(.up), count: 3))
        #expect(editor.marked.isEmpty)
    }

    @Test("薙刀式: f と g で英数，スペースの単打は変換")
    func naginataModes() {
        let editor = Editor(.naginata)
        editor.type(Row(keys: ["f", "g"], kind: .mutual, output: ""))
        #expect(editor.session.mode == .direct)
    }

    // MARK: そのほか

    @Test("括弧の組を出す行は，閉じ括弧を右に置いて，中から打ち始める", arguments: [
        (ThumbShiftLayoutChoice.hachimitsuKoume, ["p"], ["k"], "「い」"), (.kawasemi, ["v", "u"], ["l"], "「い」"), (.shinGeta, ["f", "g"], ["k"], "「い」"),
    ])
    func brackets(choice: ThumbShiftLayoutChoice, opening: [String], letter: [String], expected: String) {
        let editor = Editor(choice)
        editor.type(Row(keys: opening, output: ""))
        editor.type(Row(keys: letter, output: ""))
        editor.settle()
        #expect(editor.marked == expected)
    }

    @Test("ローマ字入力用 QWERTY: 子音と母音は，どちらを先に打っても同時ならかな．続けて打てば，ふつうのローマ字")
    func romajiChord() {
        let editor = Editor(.romajiChord)
        editor.type(Row(keys: ["a", "k"], output: ""))
        editor.type(Row(keys: ["k", "a"], output: ""))
        for key in ["s", "h", "i"] { editor.type(Row(keys: [key], output: "")) }
        editor.settle()
        #expect(editor.marked == "かかし")
    }

    @Test("数字のキーは，どの配列でもローマ字入力と同じに入る(4 段目にかなを置く配列と，1 つずつずらす orz を除く)", arguments: ThumbShiftLayoutChoice.allCases)
    func digits(choice: ThumbShiftLayoutChoice) throws {
        let usesDigits = try Self.rows(of: choice).contains { $0.keys == ["1"] && $0.output != "{key}" }
        guard !usesDigits else {
            #expect([.jisKanaThumb, .kanaKai, .gojuon, .nara].contains(choice))
            return
        }
        func typed(_ choice: ThumbShiftLayoutChoice, _ keys: String) -> String {
            let editor = Editor(choice)
            for key in keys { editor.type(Row(keys: [String(key)], output: "")) }
            editor.settle()
            return editor.marked + editor.committed
        }
        #expect(typed(choice, choice == .orz ? "12345789 0-".filter { $0 != " " } : "1234567890") == typed(.nicola, "1234567890"))
    }
}
