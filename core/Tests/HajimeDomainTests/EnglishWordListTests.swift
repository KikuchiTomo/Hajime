import HajimeDomain
import Testing

@Suite("同梱の英単語のデータ")
struct EnglishWordListTests {
    private let list = EnglishWordList(bytes: Array("# 注記\nGoogle\nNASA\ncolour\nwindow\nwindows\n".utf8))

    @Test("R-24: データの語を引ける．データに無い語と，語の途中までは引けない")
    func contains() {
        #expect(list.count == 5)
        #expect(list.contains("window"))
        #expect(list.contains("windows"))
        #expect(list.contains("colour"))
        #expect(!list.contains("windo"))
        #expect(!list.contains("windowsx"))
        #expect(!list.contains("注記"))
        #expect(!list.contains(""))
    }

    @Test("R-02: 綴りの誤りを直した語になりうる語があるかを，綴りの補正の決まりと同じに答える", arguments: [
        ("windwo", true), ("wimdow", true), ("widow", true), ("windowss", true), ("gogle", true), ("colur", true),
        ("wind", false), ("windo", false), ("eindow", false), ("wxndow", false), ("konnichiha", false), ("", false), ("-----", false),
    ])
    func hasCorrection(keys: String, expected: Bool) {
        #expect(list.hasCorrection(for: keys) == expected)
        let rule = TypoCorrectionRule(level: .standard)
        #expect((rule.correction(for: keys, isWord: false, suggestions: ["Google", "NASA", "colour", "window", "windows"]) != nil) == expected)
    }

    @Test("R-24: 小文字の語は先頭を大文字にしても，すべて大文字でも引ける．固有名詞は小文字では引けない")
    func letterCase() {
        #expect(list.contains("Window"))
        #expect(list.contains("WINDOW"))
        #expect(!list.contains("wINDOW"))
        #expect(list.contains("Google"))
        #expect(list.contains("GOOGLE"))
        #expect(!list.contains("google"))
        #expect(list.contains("NASA"))
        #expect(!list.contains("Nasa"))
        #expect(!list.contains("nasa"))
    }

    @Test("R-24: 空のデータと，末尾に改行の無い表")
    func edges() {
        #expect(EnglishWordList(bytes: []).isEmpty)
        #expect(EnglishWordList(bytes: Array("# 注記だけ\n".utf8)).isEmpty)
        #expect(EnglishWordList(bytes: Array("apple\nbanana".utf8)).contains("banana"))
    }

    @Test("R-02: 語のあとのタブに続く語彙の大きさを引ける．タブの後ろは語に含めず，綴りの誤りも同じに見つける")
    func vocabularySize() {
        let sized = EnglishWordList(bytes: Array("# 注記\nGoogle\t35\nkana\t60\nmake\t35\nwindow\t35\nwindows\nzz\t\n".utf8))
        #expect(sized.vocabularySize(of: "kana") == 60)
        #expect(sized.vocabularySize(of: "make") == 35)
        #expect(sized.vocabularySize(of: "Make") == 35)
        #expect(sized.vocabularySize(of: "GOOGLE") == 35)
        #expect(sized.vocabularySize(of: "google") == nil)
        #expect(sized.vocabularySize(of: "windows") == nil)
        #expect(sized.vocabularySize(of: "zz") == nil)
        #expect(sized.vocabularySize(of: "kan") == nil)
        #expect(sized.contains("window"))
        #expect(!sized.contains("window\t35"))
        #expect(!sized.contains("kanaa"))
        #expect(sized.hasCorrection(for: "windwo"))
        #expect(list.vocabularySize(of: "window") == nil)
    }
}
