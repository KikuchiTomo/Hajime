import HajimeDomain
import Testing

@Suite("同時打鍵の配列の判定")
struct ChordJudgeTests {
    enum Step {
        case down(String, UInt32)
        case up(String, UInt32)
        case repeating(String, UInt32)
        case timeout
        case flush
    }

    /// 自分で作った小さい配列．a・s・d・f は単打，a+s・s+d・a+s+d・j+k は同時打鍵，
    /// 前置シフトは x(x→a で「ぱ」)，連続シフトは space(space を押しながら a で「ざ」)
    static let layout = ChordLayout(rules: [
        ChordRule(keys: ["a"], output: "あ"), ChordRule(keys: ["s"], output: "い"), ChordRule(keys: ["d"], output: "う"),
        ChordRule(keys: ["f"], output: "え"), ChordRule(keys: ["j"], output: "お"), ChordRule(keys: ["k"], output: "か"),
        ChordRule(keys: ["a", "s"], output: "き"), ChordRule(keys: ["s", "d"], output: "く"), ChordRule(keys: ["a", "s", "d"], output: "け"),
        ChordRule(keys: ["j", "k"], output: "こ"),
        ChordRule(keys: ["x", "a"], kind: .prefix, output: "ぱ"),
        ChordRule(keys: ["space", "a"], kind: .held, output: "ざ"), ChordRule(keys: ["space", "s"], kind: .held, output: "じ"),
        ChordRule(keys: ["x"], output: "ん"),
    ])

    private func event(_ name: String, isRepeat: Bool = false) -> KeyEvent {
        name == "space" ? KeyEvent(.space, isRepeat: isRepeat) : KeyEvent(.character(Character(name)), keyLabel: name, isRepeat: isRepeat)
    }

    /// 決まった文字列を並べる．配列にないキーは「(space)」
    private func decide(_ steps: [Step], window: Int = 100, layout: ChordLayout = layout) -> [String] {
        var judge = ChordJudge()
        var strokes: [ChordJudge.Stroke] = []
        for step in steps {
            switch step {
            case .down(let name, let time): strokes += judge.press(event(name), at: time, window: window, layout: layout)
            case .repeating(let name, let time): strokes += judge.press(event(name, isRepeat: true), at: time, window: window, layout: layout)
            case .up(let name, let time): strokes += judge.release(event(name), at: time, layout: layout)
            case .timeout: strokes += judge.settle(layout: layout)
            case .flush: strokes += judge.flush(layout: layout)
            }
        }
        strokes += judge.flush(layout: layout)
        return strokes.map { stroke in
            switch stroke {
            case .text(let text, _): text
            case .plain(let event): "(\(event.key))"
            }
        }
    }

    @Test("同時: 2 キーを判定時間以内に押せば，どちらを先に押しても同じ", arguments: [
        ([Step.down("a", 0), .down("s", 40), .timeout], ["き"]),
        ([.down("s", 0), .down("a", 40), .timeout], ["き"]),
        ([.down("a", 0), .down("s", 100), .timeout], ["き"]),
        ([.down("j", 0), .down("k", 30)], ["こ"]),
    ])
    func simultaneous(steps: [Step], expected: [String]) {
        #expect(decide(steps) == expected)
    }

    @Test("少しずれ: 判定時間を過ぎたら別々の打鍵にする", arguments: [
        ([Step.down("a", 0), .down("s", 101), .timeout], ["あ", "い"]),
        ([.down("j", 0), .down("k", 150)], ["お", "か"]),
        ([.down("a", 0), .timeout, .down("s", 50), .timeout], ["あ", "い"]),
    ])
    func apart(steps: [Step], expected: [String]) {
        #expect(decide(steps) == expected)
    }

    @Test("判定時間の設定で変わる", arguments: [(50, ["j", "k"]), (80, ["こ"])])
    func windowSetting(window: Int, expected: [String]) {
        let got = decide([.down("j", 0), .down("k", 80)], window: window)
        #expect(got == (expected == ["こ"] ? ["こ"] : ["お", "か"]))
    }

    @Test("離す順: 先に押したキーを離したら，待たずに決める．組になる前に離せば単打", arguments: [
        ([Step.down("a", 0), .down("s", 20), .up("a", 50), .up("s", 60)], ["き"]),
        ([.down("a", 0), .down("s", 20), .up("s", 50), .up("a", 60)], ["き"]),
        ([.down("a", 0), .up("a", 30), .down("s", 50), .up("s", 70)], ["あ", "い"]),
        ([.down("j", 0), .up("j", 10), .down("k", 20), .up("k", 30)], ["お", "か"]),
    ])
    func releaseOrder(steps: [Step], expected: [String]) {
        #expect(decide(steps) == expected)
    }

    @Test("3 キー: 3 つ押せば 1 つの行にし，2 つで止まれば 2 キーの行にする", arguments: [
        ([Step.down("a", 0), .down("s", 20), .down("d", 40)], ["け"]),
        ([.down("d", 0), .down("a", 10), .down("s", 20)], ["け"]),
        ([.down("a", 0), .down("s", 20), .timeout], ["き"]),
        ([.down("s", 0), .down("d", 20), .up("s", 30), .up("d", 35)], ["く"]),
        // 3 つめが判定時間を過ぎたら，2 キーの行と単打に分ける
        ([.down("a", 0), .down("s", 20), .down("d", 150), .timeout], ["き", "う"]),
        // 行の無い組(a と d)は，先に押したキーから決める
        ([.down("a", 0), .down("d", 20), .timeout], ["あ", "う"]),
    ])
    func threeKeys(steps: [Step], expected: [String]) {
        #expect(decide(steps) == expected)
    }

    @Test("続けて打ったキーは，前の打鍵を待たずに決める")
    func rollover() {
        var judge = ChordJudge()
        #expect(judge.press(event("a"), at: 0, window: 100, layout: Self.layout).isEmpty)
        let strokes = judge.press(event("f"), at: 20, window: 100, layout: Self.layout)
        #expect(strokes.count == 2)
    }

    @Test("前置シフト: シフトのキーを先に押せば，離しても次の 1 回に効く", arguments: [
        ([Step.down("x", 0), .down("a", 30), .up("a", 60), .up("x", 70)], ["ぱ"]),
        ([.down("x", 0), .up("x", 30), .down("a", 500)], ["ぱ"]),
        ([.down("x", 0), .up("x", 30), .down("a", 500), .up("a", 520), .down("a", 700)], ["ぱ", "あ"]),
        // 文字のキーが行になければ，シフトのキーの単打を出してから打つ
        ([.down("x", 0), .up("x", 30), .down("d", 100)], ["ん", "う"]),
        ([.down("x", 0), .up("x", 30), .flush], ["ん"]),
    ])
    func prefixShift(steps: [Step], expected: [String]) {
        #expect(decide(steps) == expected)
    }

    @Test("連続シフト: 押しているあいだ，何度でも効く．ほかのキーを打たずに離したら，シフトのキーの単打")
    func heldShift() {
        #expect(decide([.down("space", 0), .down("a", 500), .up("a", 520), .down("s", 700), .up("s", 720), .up("space", 800)]) == ["ざ", "じ"])
        #expect(decide([.down("space", 0), .up("space", 80)]) == ["(space)"])
        #expect(decide([.down("space", 0), .down("a", 30), .up("a", 50), .up("space", 90), .down("a", 400)]) == ["ざ", "あ"])
        // 連続シフトに行が無いキーは，普通に打つ
        #expect(decide([.down("space", 0), .down("d", 300), .up("d", 320), .up("space", 400)]) == ["う"])
    }

    @Test("長押し: 押し続けたキーは同じ文字列をくり返し，シフトのキーのくり返しは無視する", arguments: [
        ([Step.down("a", 0), .timeout, .repeating("a", 500), .repeating("a", 530)], ["あ", "あ", "あ"]),
        ([.down("space", 0), .down("a", 20), .repeating("a", 520), .repeating("space", 530), .repeating("a", 550)], ["ざ", "ざ", "ざ"]),
    ])
    func held(steps: [Step], expected: [String]) {
        #expect(decide(steps) == expected)
    }

    @Test("待つ時間は，同時打鍵を待つあいだだけ")
    func wait() {
        var judge = ChordJudge()
        #expect(judge.wait(window: 100) == nil)
        _ = judge.press(event("a"), at: 0, window: 100, layout: Self.layout)
        #expect(judge.wait(window: 100) == 100 && judge.isWaiting)
        _ = judge.settle(layout: Self.layout)
        #expect(judge.wait(window: 100) == nil && judge.isIdle)
        // シフトのキーは待たないが，離すまで idle ではない(離したことを受け取る)
        _ = judge.press(event("space"), at: 10, window: 100, layout: Self.layout)
        #expect(judge.wait(window: 100) == nil && !judge.isIdle)
    }

    @Test("時刻が 32 ビットで一周しても判定できる")
    func wrapsAround() {
        #expect(decide([.down("a", UInt32.max - 10), .down("s", 20)]) == ["き"])
        #expect(decide([.down("a", UInt32.max - 10), .down("s", 200)]) == ["あ", "い"])
    }

    @Test("配列にないキーは，待っている打鍵を決めてから普通のキーとして返す")
    func unknownKey() {
        var judge = ChordJudge()
        _ = judge.press(event("a"), at: 0, window: 100, layout: Self.layout)
        let strokes = judge.press(KeyEvent(.enter), at: 10, window: 100, layout: Self.layout)
        #expect(strokes.count == 2)
        #expect(strokes.last == .plain(KeyEvent(.enter)))
    }

    @Test("行の形: 形の誤った行は入れず，同じキーの行は後ろを使う")
    func rules() {
        let layout = ChordLayout(rules: [
            ChordRule(keys: ["a"], output: "あ"), ChordRule(keys: ["a"], output: "い"),
            ChordRule(keys: [], output: "う"), ChordRule(keys: ["A"], output: "う"), ChordRule(keys: ["a", "b", "c", "d"], output: "う"),
            ChordRule(keys: ["a", "a"], output: "う"), ChordRule(keys: ["a"], output: ""), ChordRule(keys: ["x", "y"], kind: .prefix, output: "え"),
            ChordRule(keys: ["x"], kind: .held, output: "お"),
        ])
        #expect(decide([.down("a", 0)], layout: layout) == ["い"])
        #expect(layout.acceptedCount == 2)
        #expect(layout.rejectedCount == 7)
        #expect(!layout.isEmpty)
        #expect(ChordLayout(rules: []).isEmpty)
    }

    /// 同時打鍵の連続シフト: space を押しながら a で「ざ」，s で「じ」．a と s は単打もある
    static let sustainedLayout = ChordLayout(rules: [
        ChordRule(keys: ["a"], output: "あ"), ChordRule(keys: ["s"], output: "い"),
        ChordRule(keys: ["space", "a"], kind: .sustained, output: "ざ"), ChordRule(keys: ["space", "s"], kind: .sustained, output: "じ"),
    ])

    @Test("同時打鍵の連続シフト: 文字のキーが先でもシフトのキーが先でも同じ文字になり，押しているあいだは続く", arguments: [
        ([Step.down("space", 0), .down("a", 30)], ["ざ"]),
        ([.down("a", 0), .down("space", 30)], ["ざ"]),
        ([.down("space", 0), .down("a", 30), .down("s", 200), .up("s", 250), .up("a", 260), .up("space", 300)], ["ざ", "じ"]),
        ([.down("a", 0), .down("space", 30), .down("s", 200), .up("space", 300)], ["ざ", "じ"]),
        ([.down("a", 0), .down("s", 300)], ["あ", "い"]),
        // 判定時間を過ぎたあとのシフトのキーは組にしない．シフトのキーの単打は，ほかのキーを打たずに離したときに出す
        ([.down("a", 0), .timeout, .down("space", 400), .up("space", 480)], ["あ", "(space)"]),
        ([.down("a", 0), .down("space", 400), .up("space", 480)], ["あ", "(space)"]),
        ([.down("space", 0), .up("space", 100)], ["(space)"]),
    ])
    func sustained(steps: [Step], expected: [String]) {
        #expect(decide(steps, layout: Self.sustainedLayout) == expected)
    }

    @Test("同梱の配列: 同時に打つ 2 つのキーの行は，どちらのキーを先に押しても，その行の文字になる",
          arguments: ThumbShiftLayoutChoice.allCases.filter { $0.rules != nil && $0 != .naginata })
    func presetPairsInBothOrders(choice: ThumbShiftLayoutChoice) throws {
        let rules = try #require(choice.rules)
        let layout = ChordLayout(rules: rules)
        let special: [String: KeyEvent.Key] = [ChordLayout.leftThumbName: .muhenkan, ChordLayout.rightThumbName: .henkan, "space": .space]
        func event(_ name: String) -> KeyEvent {
            special[name].map { KeyEvent($0) } ?? KeyEvent(.character(Character(name)), keyLabel: name)
        }
        // 連続シフト(held．新 JIS)と前置シフトは，シフトのキーを先に押す決まりなので，逆の順は確かめない．相互シフトは MutualChordJudgeTests で確かめる
        for rule in rules where rule.keys.count == 2 && rule.keys[0] != ChordLayout.shiftName {
            for keys in rule.kind == .held || rule.kind == .prefix ? [rule.keys] : [rule.keys, rule.keys.reversed()] {
                var judge = ChordJudge()
                var strokes = judge.press(event(keys[0]), at: 0, window: 100, layout: layout)
                strokes += judge.press(event(keys[1]), at: 30, window: 100, layout: layout)
                strokes += judge.settle(layout: layout)
                let texts = strokes.map { stroke in
                    if case .text(let text, _) = stroke { text } else { "" }
                }
                #expect(texts == [rule.output], "\(keys)")
            }
        }
    }

    @Test("ログに打ったキーや配列を出さない")
    func redacted() {
        var judge = ChordJudge()
        _ = judge.press(event("a"), at: 0, window: 100, layout: Self.layout)
        #expect("\(judge)" == "ChordJudge(isIdle: false)")
        #expect(!"\(ChordRule(keys: ["a"], output: "あ"))".contains("あ"))
    }
}
