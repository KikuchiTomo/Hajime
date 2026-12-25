import HajimeDomain
import Testing

/// 相互シフトの配列の判定．行は薙刀式と同じ組み立て(濁音のキー f・j，拗音の組，スペースのシフト)の小さい配列
@Suite("相互シフトの判定")
struct MutualChordJudgeTests {
    enum Step {
        case down(String), up(String), again(String)
    }

    static let layout = ChordLayout(rules: [
        ChordRule(keys: ["f"], output: "か"), ChordRule(keys: ["j"], output: "あ"), ChordRule(keys: ["k"], output: "い"), ChordRule(keys: ["d"], output: "と"),
        ChordRule(keys: ["r"], output: "し"), ChordRule(keys: ["i"], output: "る"), ChordRule(keys: ["h"], output: "く"), ChordRule(keys: ["g"], output: "っ"),
        ChordRule(keys: ["u"], output: "{backspace}"),
        ChordRule(keys: ["j", "f"], kind: .mutualShift, output: "が"), ChordRule(keys: ["j", "d"], kind: .mutualShift, output: "ど"),
        ChordRule(keys: ["j", "r"], kind: .mutualShift, output: "じ"), ChordRule(keys: ["f", "u"], kind: .mutualShift, output: "ざ"),
        ChordRule(keys: ["i", "r"], kind: .mutual, output: "しょ"), ChordRule(keys: ["i", "j", "r"], kind: .mutual, output: "じょ"),
        ChordRule(keys: ["h", "j"], kind: .mutual, output: "{on}"),
        ChordRule(keys: ["space", "j"], kind: .held, output: "の"), ChordRule(keys: ["space", "k"], kind: .held, output: "も"),
        ChordRule(keys: ["space", "f"], kind: .held, output: "ま"), ChordRule(keys: ["space", "f", "g"], kind: .held, output: "{off}"),
    ])

    private func event(_ name: String, isRepeat: Bool = false) -> KeyEvent {
        name == "space" ? KeyEvent(.space, isRepeat: isRepeat) : KeyEvent(.character(Character(name)), keyLabel: name, isRepeat: isRepeat)
    }

    /// キーの間はどれも 400 ミリ秒(同時打鍵の判定時間よりずっと長い)．時間の長さによらないことも一緒に確かめる
    private func decide(_ steps: [Step], layout: ChordLayout = layout) -> [String] {
        var judge = ChordJudge()
        var time: UInt32 = 1000
        var strokes: [ChordJudge.Stroke] = []
        for step in steps {
            time += 400
            switch step {
            case .down(let name): strokes += judge.press(event(name), at: time, window: 100, layout: layout)
            case .up(let name): strokes += judge.release(event(name), at: time, layout: layout)
            case .again(let name): strokes += judge.press(event(name, isRepeat: true), at: time, window: 100, layout: layout)
            }
            #expect(judge.wait(window: 100) == nil, "判定時間を待たない")
        }
        return strokes.map { stroke in
            switch stroke {
            case .text(let text, _): text
            case .plain(let event): event.key == .space ? "(space)" : "(\(event.keyLabel ?? ""))"
            }
        }
    }

    @Test("押している時間が重なれば，順にも時間の長さにもよらず組になる．重ならなければ単打", arguments: [
        ([Step.down("j"), .down("f"), .up("f"), .up("j")], ["が"]),
        ([.down("f"), .down("j"), .up("f"), .up("j")], ["が"]),
        ([.down("f"), .up("f"), .down("j"), .up("j")], ["か", "あ"]),
        ([.down("r"), .down("i"), .up("r"), .up("i")], ["しょ"]),
        ([.down("i"), .down("r"), .up("r"), .up("i")], ["しょ"]),
        ([.down("r"), .down("j"), .down("i"), .up("r"), .up("j"), .up("i")], ["じょ"]),
        ([.down("i"), .down("r"), .down("j"), .up("r"), .up("j"), .up("i")], ["じょ"]),
        // 組の行の無いキーは，重なっても 1 つずつ
        ([.down("k"), .down("d"), .up("k"), .up("d")], ["い", "と"]),
    ])
    func overlap(steps: [Step], expected: [String]) {
        #expect(decide(steps) == expected)
    }

    @Test("濁音のキーを押し続けると，続く文字も濁る．単打で文字を出したキーと，組で終わるキーは続けない", arguments: [
        ([Step.down("j"), .down("f"), .up("f"), .down("d"), .up("d"), .up("j")], ["が", "ど"]),
        ([.down("j"), .down("f"), .up("f"), .down("r"), .down("i"), .up("r"), .up("i"), .up("j")], ["が", "じょ"]),
        // 濁音のキーを離せば，次は清音
        ([.down("j"), .down("f"), .up("f"), .up("j"), .down("d"), .up("d")], ["が", "と"]),
        // 濁音のキーを離し遅れて打った「く」を，かな入力に切り替える組にしない
        ([.down("j"), .down("f"), .up("f"), .down("h"), .up("j"), .up("h")], ["が", "く"]),
        // 「しょ」の「よ」のキーを離し遅れて打った「し」は，「しょ」にしない
        ([.down("r"), .down("i"), .up("r"), .down("d"), .up("d"), .up("i")], ["しょ", "と"]),
    ])
    func continuing(steps: [Step], expected: [String]) {
        #expect(decide(steps) == expected)
    }

    @Test("スペースは押しているあいだ効くシフト．文字を打たずに離せば変換，文字を押したまま打っても変換", arguments: [
        ([Step.down("space"), .down("k"), .up("k"), .down("j"), .up("j"), .up("space")], ["も", "の"]),
        // 速く打って文字のキーどうしが重なっても，シフトの面の文字のまま
        ([.down("space"), .down("f"), .down("j"), .up("f"), .up("j"), .up("space")], ["ま", "の"]),
        ([.down("space"), .up("space")], ["(space)"]),
        ([.down("k"), .down("space"), .up("k"), .up("space")], ["い", "(space)"]),
        // シフトのキーを文字のキーより先に離しても，シフトの面の文字
        ([.down("space"), .down("f"), .up("space"), .up("f")], ["ま"]),
        ([.down("space"), .down("f"), .down("g"), .up("f"), .up("g"), .up("space")], ["{off}"]),
    ])
    func centerShift(steps: [Step], expected: [String]) {
        #expect(decide(steps) == expected)
    }

    @Test("押し続けて OS がくり返すキーは，Backspace などの操作だけをくり返し，かなはくり返さない")
    func repeats() {
        #expect(decide([.down("u"), .again("u"), .again("u"), .up("u")]) == ["{backspace}", "{backspace}", "{backspace}"])
        #expect(decide([.down("f"), .again("f"), .again("f"), .down("j"), .up("f"), .up("j")]) == ["が"])
        #expect(decide([.down("f"), .up("f"), .down("u"), .up("u")]) == ["か", "{backspace}"])
    }

    @Test("離したことが届かなかったキーを，いつまでもシフトにしない")
    func forgetsLostKeys() {
        var judge = ChordJudge()
        _ = judge.press(event("j"), at: 0, window: 100, layout: Self.layout)
        _ = judge.press(event("f"), at: 100, window: 100, layout: Self.layout)
        _ = judge.release(event("f"), at: 200, layout: Self.layout)
        let later = UInt32(DefaultSettings.maximumChordHold) + 200
        var strokes = judge.press(event("d"), at: later, window: 100, layout: Self.layout)
        strokes += judge.release(event("d"), at: later + 50, layout: Self.layout)
        #expect(strokes == [.text("と", event("d"))])
        #expect(judge.isIdle)
    }
}
