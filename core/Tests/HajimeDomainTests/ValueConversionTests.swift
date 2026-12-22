import Testing
@testable import HajimeDomain

@Suite("単位・進数・色の値の変換")
struct ValueConversionTests {
    @Test("数と単位の読みを，ほかの単位にする", arguments: [
        ("10いんち", "25.4cm"), ("5まいる", "8.05km"), ("6ふぃーと", "1.83m"), ("100ぽんど", "45.36kg"), ("8おんす", "226.8g"),
        ("1がろん", "3.79L"), ("10つぼ", "33.06㎡"), ("6じょう", "9.72㎡"), ("170せんち", "66.93インチ"), ("3.5いんち", "8.89cm"),
        ("１０いんち", "25.4cm"), ("20のっと", "37.04km/h"), ("1すん", "3.03cm"), ("1しょう", "1.8L"), ("5みり", "0.2インチ"),
    ])
    func units(reading: String, expected: String) {
        #expect(UnitConversion.candidates(for: reading).first == expected)
    }

    @Test("元の値に添えた形も出す．数の無い読み・知らない単位・0 で割るような形には出さない")
    func unitForms() {
        #expect(UnitConversion.candidates(for: "10いんち") == ["25.4cm", "10インチ(25.4cm)"])
        #expect(UnitConversion.candidates(for: "かし100ど") == ["37.78℃", "100℉(37.78℃)"])
        #expect(UnitConversion.candidates(for: "せっし25ど").first == "77℉")
        for reading in ["いんち", "10", "10にん", "1.2.3いんち", ".いんち", "", "かしど"] { #expect(UnitConversion.candidates(for: reading).isEmpty) }
    }

    @Test("16 進数・2 進数・8 進数を書き換える", arguments: [
        ("0xff", ["255", "0b11111111", "0o377"]), ("0b1010", ["10", "0xA"]), ("255じゅうろくしんすう", ["0xFF", "FF"]),
        ("10にしん", ["0b1010", "1010"]), ("8はっしんすう", ["0o10", "10"]), ("0xzz", []), ("じゅうろくしんすう", []), ("99999999999999999999じゅうろくしん", []),
    ] as [(String, [String])])
    func bases(reading: String, expected: [String]) {
        #expect(CodeValue.candidates(for: reading) == expected)
    }

    @Test("色の値を rgb と hsl にする．8 桁は不透明度も出す", arguments: [
        ("#ff8800", ["rgb(255, 136, 0)", "hsl(32, 100%, 50%)", "#FF8800"]), ("#F80", ["rgb(255, 136, 0)", "hsl(32, 100%, 50%)", "#f80"]),
        ("#000000", ["rgb(0, 0, 0)", "hsl(0, 0%, 0%)"]), ("#ff880080", ["rgba(255, 136, 0, 0.5)", "hsla(32, 100%, 50%, 0.5)", "#FF880080"]),
        ("＃ff8800", ["rgb(255, 136, 0)", "hsl(32, 100%, 50%)", "#FF8800"]), ("#ff88", []), ("#gggggg", []), ("#", []),
    ] as [(String, [String])])
    func colors(reading: String, expected: [String]) {
        #expect(CodeValue.candidates(for: reading) == expected)
    }

    @Test("打ったキーが値の形か．かなとして読めて数字を含まないもの(#dabada)は見分けない")
    func typedCode() {
        #expect(CodeValue.isTypedCode("0xff", readsAsKana: false))
        #expect(CodeValue.isTypedCode("0xf", readsAsKana: false) && !CodeValue.isTypedCode("0x", readsAsKana: false))
        #expect(CodeValue.isTypedCode("#ff8800", readsAsKana: true))
        #expect(CodeValue.isTypedCode("#ffffff", readsAsKana: false))
        #expect(!CodeValue.isTypedCode("#dabada", readsAsKana: true))
        #expect(!CodeValue.isTypedCode("#ff", readsAsKana: false) && !CodeValue.isTypedCode("#cafe", readsAsKana: true))
        #expect(!CodeValue.isTypedCode("#10da", readsAsKana: true) && !CodeValue.isTypedCode("#ff88001122", readsAsKana: false))
    }

    @Test("数字の混ざる英字の名前か．日本語のあとの名前と，「ん」や母音のあとの数字は見分けない")
    func mixedNames() {
        for name in ["utf8", "web3", "a1b2c3", "ff8800"] { #expect(CodeValue.isTypedCode(name, readsAsKana: false), "\(name)") }
        for name in ["kyouhav2", "hon3", "co2", "123", "utf", "utf-8"] { #expect(!CodeValue.isTypedCode(name, readsAsKana: false), "\(name)") }
        #expect(!CodeValue.isTypedCode("a1", readsAsKana: true))
    }

    @Test("色の値のあとに文字を続けたとき，色の値の部分の長さ")
    func colorLength() {
        #expect(CodeValue.colorLength(in: "#f80") == 4)
        #expect(CodeValue.colorLength(in: "#ff8800de") == 7)
        #expect(CodeValue.colorLength(in: "#feedb") == nil && CodeValue.colorLength(in: "0xff") == nil)
    }
}
