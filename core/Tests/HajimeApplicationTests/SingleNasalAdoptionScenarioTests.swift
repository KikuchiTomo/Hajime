import HajimeApplication
import HajimeDomain
import HajimeTestSupport
import Testing

/// 「ん」のつもりで n を 1 つだけ打った入力(konya)は，打ったとおりの読み(こにゃ)と「ん」に読み替えた読み(こんや)の 2 通りに読める．
/// 変換は 2 つを比べ，読み替えたほうがはっきりもっともらしいときだけ，ライブ変換・Enter・Space のどれでも読み替えた読みを使う(R-02)
@Suite("n を 1 つだけ打った入力の 2 通りの読み")
@MainActor
struct SingleNasalAdoptionScenarioTests {
    private func converter() -> FakeConverter {
        let converter = FakeConverter([
            "こにゃ": [("コニャ", nil)], "こんや": [("今夜", nil)],
            "きにゅう": [("記入", nil)], "きんゆう": [("金融", nil)],
            "かな": [("かな", nil)], "かんあ": [("缶あ", nil)],
            "みんあ": [("見んあ", nil)], "みんな": [("みんな", nil)],
            "げにん": [("下人", nil)], "げんいん": [("原因", nil)],
        ])
        converter.scores = [
            "こにゃ": -16.6, "こんや": -11.5,
            // 差が境目に届かない(どちらも語になる)
            "きにゅう": -13.3, "きんゆう": -13.3 + DefaultSettings.singleNasalAdoptionGain - 1,
            "かな": -8, "かんあ": -30,
            "みんあ": -27, "みんな": -9,
            // n のあとの母音(ni)は な行．読み替えたほうがもっともらしくても，ん+母音 には読み替えない
            "げにん": -17, "げんいん": -10,
        ]
        return converter
    }

    @Test("打って止まる・止まらずに Enter・Space のどれでも「今夜」になる．打っている途中は打ったとおりの読み")
    func sameResultEverywhere() {
        let typing = Harness(converter: converter())
        typing.type("konya")
        #expect(typing.marked.text == "コニャ")
        typing.settle()
        #expect(typing.marked.text == "今夜")

        let enter = Harness(converter: converter())
        enter.type("konya")
        enter.press(.enter)
        #expect(enter.committed == "今夜")

        let space = Harness(converter: converter())
        space.type("konya")
        space.press(.space)
        #expect(space.marked.text == "今夜")
        space.press(.enter)
        #expect(space.committed == "今夜")
    }

    @Test("Esc で打ったままの読みに戻せる．戻した入力は読み替えない")
    func escape() {
        let harness = Harness(converter: converter())
        harness.type("konya")
        harness.settle()
        #expect(harness.marked.text == "今夜")
        harness.press(.escape)
        #expect(harness.marked.text == "コニャ")
        harness.settle()
        #expect(harness.marked.text == "コニャ")
    }

    @Test("差が境目に届かない入力と，n のあとが母音の入力(な行)は，打ったとおりの読みのまま")
    func keepsTypedReading() {
        for (keys, expected) in [("kinyuu", "記入"), ("kana", "かな"), ("genin", "下人")] {
            let harness = Harness(converter: converter())
            harness.type(keys)
            harness.settle()
            #expect(harness.marked.text == expected)
            harness.press(.enter)
            #expect(harness.committed == expected)
        }
    }

    @Test("「nn」と打った入力は読み替えない(「nn」は必ず「ん」)．n を 3 つ打てば な行になる")
    func doubleNIsNotRead() {
        let harness = Harness(converter: converter())
        harness.type("minna")
        harness.settle()
        #expect(harness.marked.text == "見んあ")
        let standard = Harness(converter: converter())
        standard.type("minnna")
        standard.settle()
        #expect(standard.marked.text == "みんな")
    }

    @Test("打ち間違いの補正を切った設定では読み替えない")
    func withoutCorrection() {
        var settings = DefaultSettings.settings
        settings.typoCorrection = .off
        let harness = Harness(converter: converter(), settings: settings)
        harness.type("konya")
        harness.settle()
        #expect(harness.marked.text == "コニャ")
    }
}
