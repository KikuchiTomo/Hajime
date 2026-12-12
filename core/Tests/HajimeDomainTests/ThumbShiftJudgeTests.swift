import HajimeDomain
import Testing

@Suite("親指シフト入力の同時打鍵の判定")
struct ThumbShiftJudgeTests {
    /// 打鍵．時刻はミリ秒
    enum Step {
        /// 文字のキーを押す
        case key(Character, UInt32)
        case left(UInt32)
        case right(UInt32)
        /// 押し続けて OS がくり返したキー
        case keyRepeat(Character, UInt32)
        case rightRepeat(UInt32)
        case keyUp(Character, UInt32)
        case leftUp
        case rightUp
        /// 判定時間が過ぎた
        case timeout
    }

    /// 決まった打鍵を，文字のキーと「左」「右」で表す．「が」なら「w右」，親指キーの単独なら「(右)」
    private func decide(_ steps: [Step], window: Int = 100) -> [String] {
        var judge = ThumbShiftJudge()
        var strokes: [ThumbShiftJudge.Stroke] = []
        func character(_ character: Character, isRepeat: Bool = false) -> KeyEvent {
            KeyEvent(.character(character), keyLabel: String(character), isRepeat: isRepeat)
        }
        for step in steps {
            switch step {
            case .key(let key, let time): strokes += judge.press(character: character(key), at: time, window: window)
            case .keyRepeat(let key, let time): strokes += judge.press(character: character(key, isRepeat: true), at: time, window: window)
            case .left(let time): strokes += judge.press(thumb: .left, event: KeyEvent(.muhenkan), at: time, window: window)
            case .right(let time): strokes += judge.press(thumb: .right, event: KeyEvent(.henkan), at: time, window: window)
            case .rightRepeat(let time): strokes += judge.press(thumb: .right, event: KeyEvent(.henkan, isRepeat: true), at: time, window: window)
            case .keyUp(let key, let time): strokes += judge.release(character: String(key), at: time)
            case .leftUp: strokes += judge.release(thumb: .left)
            case .rightUp: strokes += judge.release(thumb: .right)
            case .timeout: strokes += judge.flush()
            }
        }
        #expect(judge.isIdle)
        return strokes.map { stroke in
            switch stroke {
            case .character(let event, let thumb):
                (event.keyLabel ?? "") + (thumb.map { $0 == .left ? "左" : "右" } ?? "")
            case .thumb(let event):
                event.key == .muhenkan ? "(左)" : "(右)"
            }
        }
    }

    @Test("同時: どちらを先に押しても，判定時間以内なら同時とみなす", arguments: [
        ([Step.key("w", 0), .right(0), .timeout], ["w右"]),
        ([.key("w", 0), .right(100), .timeout], ["w右"]),
        ([.right(0), .key("w", 30), .timeout], ["w右"]),
        ([.right(0), .key("w", 100), .timeout], ["w右"]),
        ([.left(0), .key("w", 100), .timeout], ["w左"]),
    ])
    func simultaneous(steps: [Step], expected: [String]) {
        #expect(decide(steps) == expected)
    }

    @Test("少しずれ: 判定時間を過ぎたら別々の打鍵にする．時計の知らせが遅れても，押した時刻で決める", arguments: [
        ([Step.key("w", 0), .right(101), .timeout], ["w", "(右)"]),
        ([.right(0), .key("w", 101), .timeout], ["(右)", "w"]),
        ([.key("w", 0), .timeout, .right(150), .timeout], ["w", "(右)"]),
        ([.right(0), .timeout, .key("w", 150), .timeout], ["(右)", "w"]),
    ])
    func apart(steps: [Step], expected: [String]) {
        #expect(decide(steps) == expected)
    }

    @Test("判定時間の設定で変わる", arguments: [(50, ["w", "(右)"]), (80, ["w右"]), (200, ["w右"])])
    func windowSetting(window: Int, expected: [String]) {
        #expect(decide([.key("w", 0), .right(80), .timeout], window: window) == expected)
    }

    @Test("文字のキーが続けば，前の文字は待たずに単独に決まる")
    func rollover() {
        var judge = ThumbShiftJudge()
        #expect(judge.press(character: KeyEvent(.character("w"), keyLabel: "w"), at: 0, window: 100).isEmpty)
        #expect(judge.press(character: KeyEvent(.character("e"), keyLabel: "e"), at: 20, window: 100)
            == [.character(KeyEvent(.character("w"), keyLabel: "w"), thumb: nil)])
        #expect(!judge.isIdle)
    }

    @Test("3 つのキーが続いたら，押した時刻の近いほうを組にする．同じなら前を組にする(規格書の 5.4.2)", arguments: [
        ([Step.key("w", 0), .right(30), .key("e", 80), .timeout], ["w右", "e"]),
        ([.key("w", 0), .right(40), .key("e", 80), .timeout], ["w右", "e"]),
        ([.key("w", 0), .right(60), .key("e", 80), .timeout], ["w", "e右"]),
        // 組の変わった後の文字にもっと近い親指キーが来たときと，次の文字と組になるとき
        ([.key("w", 0), .right(60), .key("e", 80), .left(110), .key("r", 120), .timeout], ["w", "e右", "r左"]),
        ([.left(0), .key("w", 30), .right(90), .key("e", 100), .timeout], ["w左", "e右"]),
        ([.left(0), .key("w", 80), .right(100), .timeout], ["(左)", "w右"]),
    ])
    func threeKeys(steps: [Step], expected: [String]) {
        #expect(decide(steps) == expected)
    }

    @Test("長押し: 親指キーだけを押し続けたら単独の打鍵をくり返し，組にした親指キーを押し続けても単独にしない", arguments: [
        ([Step.right(0), .timeout, .rightRepeat(500), .rightRepeat(530)], ["(右)", "(右)", "(右)"]),
        ([.key("w", 0), .right(20), .timeout, .rightRepeat(520), .rightRepeat(550)], ["w右"]),
        ([.right(0), .key("w", 20), .timeout, .keyRepeat("w", 520), .keyRepeat("w", 550)], ["w右", "w右", "w右"]),
        ([.key("w", 0), .timeout, .keyRepeat("w", 500)], ["w", "w"]),
        // 組にしたあとで押し直した親指キーは，単独の打鍵になる
        ([.key("w", 0), .right(20), .timeout, .right(400), .timeout, .rightRepeat(900)], ["w右", "(右)", "(右)"]),
        // 親指キーを押し続けていても，次の文字には効かない
        ([.right(0), .key("w", 20), .timeout, .key("e", 300), .timeout], ["w右", "e"]),
    ])
    func held(steps: [Step], expected: [String]) {
        #expect(decide(steps) == expected)
    }

    @Test("離す順: 同時に打ったあとは，どちらを先に離しても結果は同じ", arguments: [
        [Step.key("w", 0), .right(20), .keyUp("w", 90), .rightUp],
        [.key("w", 0), .right(20), .rightUp, .keyUp("w", 90)],
        [.right(0), .key("w", 20), .keyUp("w", 60), .rightUp],
        [.right(0), .key("w", 20), .rightUp, .keyUp("w", 60)],
        // 離したことを知らせない OS
        [.right(0), .key("w", 20), .timeout],
    ])
    func releaseOrder(steps: [Step]) {
        #expect(decide(steps) == ["w右"])
    }

    @Test("離す順: 組になるキーを押す前に離したら，判定時間を待たずに単独に決める", arguments: [
        ([Step.key("w", 0), .keyUp("w", 40), .right(60), .rightUp], ["w", "(右)"]),
        ([.right(0), .rightUp, .key("w", 60), .keyUp("w", 100)], ["(右)", "w"]),
        ([.left(0), .leftUp, .right(50), .key("w", 70), .timeout], ["(左)", "w右"]),
    ])
    func releasedBeforePartner(steps: [Step], expected: [String]) {
        #expect(decide(steps) == expected)
    }

    @Test("離す順: 親指キーを押した直後に文字のキーを離したら，続けて打ったものとみなす(規格書の 5.5.2)", arguments: [
        // ずれ 80，重なり 20．続けて打った
        ([Step.key("w", 0), .right(80), .keyUp("w", 100), .timeout], ["w", "(右)"]),
        // ずれ 30，重なり 20．同時に打って短く離した
        ([.key("w", 0), .right(30), .keyUp("w", 50), .rightUp], ["w右"]),
        // 続けて打った親指キーは，次の文字と組になる
        ([.key("w", 0), .right(80), .keyUp("w", 95), .key("e", 110), .timeout], ["w", "e右"]),
    ])
    func sequentialOverlap(steps: [Step], expected: [String]) {
        #expect(decide(steps) == expected)
    }

    @Test("関係の無いキーを離しても，決まっていない打鍵は変わらない")
    func unrelatedRelease() {
        #expect(decide([.key("e", 0), .key("w", 50), .keyUp("e", 70), .right(80), .leftUp, .timeout]) == ["e", "w右"])
    }

    @Test("待つ時間は，組が変わりうるあいだだけにする")
    func wait() {
        var judge = ThumbShiftJudge()
        #expect(judge.wait(window: 100) == nil)
        _ = judge.press(character: KeyEvent(.character("w"), keyLabel: "w"), at: 1000, window: 100)
        #expect(judge.wait(window: 100) == 100)
        _ = judge.press(thumb: .right, event: KeyEvent(.henkan), at: 1030, window: 100)
        // 次の文字のほうが近くなるのは，30 ミリ秒より前に来たときだけ
        #expect(judge.wait(window: 100) == 30)
        _ = judge.flush()
        #expect(judge.wait(window: 100) == nil)
    }

    @Test("時刻が 32 ビットで一周しても，逆順に届いても判定できる")
    func wrapsAround() {
        #expect(decide([.key("w", UInt32.max - 10), .right(20), .timeout]) == ["w右"])
        #expect(decide([.key("w", UInt32.max - 10), .right(200), .timeout]) == ["w", "(右)"])
        #expect(decide([.key("w", 100), .right(95), .timeout]) == ["w右"])
    }

    @Test("ログに打ったキーを出さない")
    func redacted() {
        var judge = ThumbShiftJudge()
        _ = judge.press(character: KeyEvent(.character("w"), keyLabel: "w"), at: 0, window: 100)
        #expect(!"\(judge)".contains("w\"") && !"\(judge)".contains("character"))
    }
}

@Suite("親指シフト入力の配列")
struct ThumbShiftLayoutTests {
    private static let letters = ["q", "w", "e", "r", "t", "y", "u", "i", "o", "p", "@", "a", "s", "d", "f", "g", "h", "j", "k", "l", ";",
                                  "z", "x", "c", "v", "b", "n", "m", ",", ".", "/"]

    @Test("規格書の「4. 文字の選択」の並びと同じ", arguments: [
        // 左領域(D01〜05・C01〜05・B01〜05)
        ("qwert" + "asdfg" + "zxcvb", nil, "。かたこさうしてけせ．ひすふへ"),
        ("qwert" + "asdfg" + "zxcvb", ThumbShiftLayout.Thumb.left, "ぁえりゃれをあなゅもぅーろやぃ"),
        ("wert" + "sdfg" + "xcvb", .right, "がだござじでげぜびずぶべ"),
        // 右領域(D06〜11・C06〜10・B06〜10)
        ("yuiop@" + "hjkl;" + "nm,./", nil, "らちくつ，、はときいんめそねほ・"),
        ("yuiop" + "hjkl;" + "nm,./", .right, "よにるまぇみおのょっぬゆむわぉ"),
        ("yuiop" + "hjkl" + "nm,.", .left, "ぱぢぐづぴばどぎぽぷぞぺぼ"),
    ])
    func matchesSpecification(keys: String, thumb: ThumbShiftLayout.Thumb?, expected: String) {
        #expect(keys.compactMap { ThumbShiftLayout.kana(forKey: String($0), thumb: thumb) }.joined() == expected)
    }

    @Test("すべてのかなを打てる．同じかなを 2 つのキーに割り当てない")
    func coversAllKana() {
        var typed: [String] = []
        for key in Self.letters + ["["] {
            let plain = ThumbShiftLayout.kana(forKey: key, thumb: nil)
            typed += [plain].compactMap(\.self)
            for thumb in ThumbShiftLayout.Thumb.allCases {
                // 割り当ての無い組み合わせは，単独の文字になる
                if let kana = ThumbShiftLayout.kana(forKey: key, thumb: thumb), kana != plain { typed.append(kana) }
            }
        }
        let wanted = "あいうえおかきくけこさしすせそたちつてとなにぬねのはひふへほまみむめもやゆよらりるれろわをん"
            + "がぎぐげござじずぜぞだぢづでどばびぶべぼぱぴぷぺぽぁぃぅぇぉゃゅょっーゔ゛゜、。，．・"
        for kana in wanted { #expect(typed.contains(String(kana)), "\(kana)") }
        let counts = Dictionary(grouping: typed, by: \.self).mapValues(\.count).filter { $0.key != "゜" }
        #expect(counts.values.allSatisfy { $0 == 1 })
    }

    @Test("句読点と中黒は設定の文字にし，「，」「．」のキーはそのまま入れる．表に無いキーは nil")
    func settingsText() {
        var settings = Settings()
        settings.punctuation = .commaPeriod
        settings.slash = .slash
        #expect(ThumbShiftLayout.text(forKey: "@", thumb: nil, settings: settings) == "，")
        #expect(ThumbShiftLayout.text(forKey: "q", thumb: nil, settings: settings) == "．")
        #expect(ThumbShiftLayout.text(forKey: "/", thumb: nil, settings: settings) == "／")
        #expect(ThumbShiftLayout.text(forKey: "p", thumb: nil, settings: Settings()) == "，")
        #expect(ThumbShiftLayout.kana(forKey: "1", thumb: nil) == nil)
        #expect(ThumbShiftLayout.kana(forKey: "`", thumb: .left) == nil)
    }

    @Test("親指キーの組", arguments: [
        (ThumbShiftKeys.muhenkanHenkan, [KeyEvent.Key.muhenkan, .eisu], [KeyEvent.Key.henkan, .kana]),
        (.spaceHenkan, [.space], [.henkan, .kana]),
        (.muhenkanSpace, [.muhenkan, .eisu], [.space]),
    ])
    func thumbKeys(keys: ThumbShiftKeys, left: [KeyEvent.Key], right: [KeyEvent.Key]) {
        for key in [KeyEvent.Key.muhenkan, .eisu, .henkan, .kana, .space, .enter, .character("a")] {
            let expected: ThumbShiftLayout.Thumb? = left.contains(key) ? .left : right.contains(key) ? .right : nil
            #expect(keys.thumb(for: key) == expected)
        }
        #expect(Set(keys.keys.map { "\($0)" }) == Set((left + right).map { "\($0)" }))
    }
}
