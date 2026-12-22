import Foundation
import Testing
@testable import HajimeDomain

/// 標準の表を，表だけで決める表にしたもの(標準にもある行を「次の入力」付きで足すと切り替わる)
private let tableDrivenStandard = RomajiTable.standard(adding: [RomajiRule(keys: "tt", kana: "っ", next: "t")])

private func compose(_ keys: String, table: RomajiTable) -> Composition {
    var composition = Composition(table: table)
    for key in keys { composition.insertRomaji(key) }
    return composition
}

private typealias Boundary = Composition.Boundary

@Suite("ローマ字の表の「次の入力」")
struct RomajiTableResolutionTests {
    // MARK: - 表の選び方

    @Test("R-05: 「次の入力」を持つ綴りが無ければこれまでの表のまま，あれば表だけで決める表になる")
    func resolutionSelection() {
        #expect(RomajiTable.standard.resolution == .legacy)
        #expect(RomajiTable.standard(adding: []).resolution == .legacy)
        #expect(RomajiTable.standard(adding: [RomajiRule(keys: "wyi", kana: "ゐ")]).resolution == .legacy)
        #expect(RomajiTable.standard(adding: [RomajiRule(keys: "wyi", kana: "ゐ")]).nexts.isEmpty)
        #expect(tableDrivenStandard.resolution == .tableDriven)
        // 形の合わない行だけでは切り替えない
        #expect(RomajiTable.standard(adding: [RomajiRule(keys: "TT", kana: "っ", next: "t")]).resolution == .legacy)
        #expect(RomajiTable(rows: []).resolution == .tableDriven)
    }

    @Test("R-05: 表だけで決める標準の表で，これまでの表と違うのは促音と「ん」の行だけ")
    func standardRows() {
        let added = Set(tableDrivenStandard.entries.keys).subtracting(RomajiTable.standard.entries.keys)
        #expect(added == Set(RomajiTable.standardResolutionRows.map(\.keys)))
        #expect(tableDrivenStandard.prefixes == RomajiTable.standard.prefixes)
        #expect(tableDrivenStandard.rejectedRowCount == 0)
        // ほかの綴りの途中にもなる綴りは「n」だけ(続きを待ち，続かなければ「ん」)
        #expect(tableDrivenStandard.entries.keys.filter(tableDrivenStandard.isPrefix) == ["n"])
    }

    // MARK: - 標準の綴り

    @Test("R-05: 促音と「ん」を表の行で決める", arguments: [
        ("kitte", "きって"), ("matcha", "まっちゃ"), ("konnnitiha", "こんにちは"), ("kan'i", "かんい"), ("kanji", "かんじ"),
        ("kinnyuu", "きんゆう"), ("nyuusu", "にゅうす"), ("kissatende", "きっさてんで"), ("onna", "おんあ"), ("onnna", "おんな"),
        ("xtu", "っ"), ("n-", "んー"), ("zh", "←"), ("wwwa", "っっわ"),
    ])
    func standardSpellings(keys: String, reading: String) {
        let composition = compose(keys, table: tableDrivenStandard)
        #expect(composition.conversionReading == reading)
        #expect(composition.pending.isEmpty)
        #expect(!composition.containsInvalidRomaji)
        #expect(composition.rawKeys == keys)
    }

    @Test("R-05: tt は っ と打ちかけの t になり，っ と次のかなのあいだは区切りにしない")
    func sokuonKeepsConsonant() {
        var composition = compose("kit", table: tableDrivenStandard)
        composition.insertRomaji("t")
        #expect(composition.kana == "きっ")
        #expect(composition.pending == "t")
        #expect(!composition.isSettled)
        composition.insertRomaji("e")
        #expect(composition.kana == "きって")
        #expect(composition.boundaries == [Boundary(rawCount: 0, kanaCount: 0), Boundary(rawCount: 2, kanaCount: 1), Boundary(rawCount: 5, kanaCount: 3)])
    }

    @Test("R-05: n のあとに子音が続くと ん になり，そこを区切りにする．ny + 母音は にゃ行")
    func nasalBeforeConsonant() {
        let composition = compose("kank", table: tableDrivenStandard)
        #expect(composition.kana == "かん")
        #expect(composition.pending == "k")
        #expect(composition.boundaries.last == Boundary(rawCount: 3, kanaCount: 2))
        #expect(compose("kanya", table: tableDrivenStandard).kana == "かにゃ")
        #expect(compose("kana", table: tableDrivenStandard).kana == "かな")
    }

    @Test("R-05: 末尾の n は表示では n のまま，変換では ん．読みは決まっているとみなす")
    func trailingNasal() {
        var composition = compose("hon", table: tableDrivenStandard)
        #expect(composition.displayReading == "ほn")
        #expect(composition.conversionReading == "ほん")
        #expect(composition.isSettled)
        // 数字を打つと，打ちかけの n は ん になる
        composition.insertLiteral("1", rawKey: "1")
        #expect(composition.kana == "ほん1")
        #expect(!composition.containsInvalidRomaji)

        var unsettled = compose("hok", table: tableDrivenStandard)
        #expect(!unsettled.isSettled)
        #expect(unsettled.conversionReading == "ほk")
        unsettled.insertLiteral("1", rawKey: "1")
        #expect(unsettled.kana == "ほk1")
        #expect(unsettled.containsInvalidRomaji)
    }

    @Test("R-05: これまでの表では，読みが決まっているのは打ちかけが無いときと n だけのとき")
    func settledInLegacy() {
        #expect(compose("", table: .standard).isSettled)
        #expect(compose("ka", table: .standard).isSettled)
        #expect(compose("kan", table: .standard).isSettled)
        #expect(!compose("kany", table: .standard).isSettled)
        #expect(!compose("kak", table: .standard).isSettled)
    }

    @Test("R-05: 表だけで決める表でも，消したキーで決まったかなや英字は打ちかけに戻る", arguments: [
        ("mondaisk", "ya", "もんだいしゃ"), ("tt", "a", "た"), ("kank", "a", "かな"), ("ska", "ya", "しゃ"), ("pyth", "on", "pyとん"),
    ])
    func backspaceReopensPending(typed: String, retyped: String, expected: String) {
        var composition = compose(typed, table: tableDrivenStandard)
        composition.deleteBackward()
        for key in retyped { composition.insertRomaji(key) }
        #expect(composition.conversionReading == expected)
    }

    @Test("R-02: 表だけで決める表では，打ち間違いの見直しに渡す標準の綴りのキーが無い")
    func noStandardSpellingFeatures() {
        let composition = compose("hannei", table: tableDrivenStandard)
        #expect(composition.conversionReading == "はんえい")
        #expect(composition.standardKeys(from: 0) == nil)
        #expect(compose("hannei", table: .standard).standardKeys(from: 0) == "hannei")
    }

    @Test("R-05: ny のあとに母音が続かないとき，これまでの表は ny を英字で残し，表だけで決める表は ん と y にする")
    func nasalBeforeYDiffers() {
        let legacy = compose("kanyk", table: .standard)
        #expect(legacy.kana == "かny")
        let tableDriven = compose("kanyk", table: tableDrivenStandard)
        #expect(tableDriven.kana == "かんy")
        #expect(tableDriven.pending == "k")
        #expect(tableDriven.containsInvalidRomaji)
        #expect(compose("kany", table: .standard).conversionReading == "かny")
        #expect(compose("kany", table: tableDrivenStandard).conversionReading == "かんy")
        #expect(!compose("kany", table: tableDrivenStandard).isSettled)
    }

    // MARK: - 行だけで作る表

    /// AZIK のように，子音のあとのキーで「ん」「い」の付く音を打つ表(このテストのために書いたもの)
    private static let shortcutTable = RomajiTable(rows: [
        RomajiRule(keys: "a", kana: "あ"), RomajiRule(keys: "i", kana: "い"), RomajiRule(keys: "u", kana: "う"),
        RomajiRule(keys: "ka", kana: "か"), RomajiRule(keys: "ki", kana: "き"), RomajiRule(keys: "kz", kana: "かん"), RomajiRule(keys: "kq", kana: "かい"),
        RomajiRule(keys: "sa", kana: "さ"), RomajiRule(keys: "sz", kana: "さん"),
        RomajiRule(keys: "ta", kana: "た"), RomajiRule(keys: "te", kana: "て"), RomajiRule(keys: "tt", kana: "っ", next: "t"),
        RomajiRule(keys: ";", kana: "っ"), RomajiRule(keys: "n", kana: "ん"), RomajiRule(keys: "na", kana: "な"),
    ])

    @Test("R-05: 行だけで作った表は，標準の綴りを持たず，行のとおりに読む", arguments: [
        ("kzsa;ta", "かんさった"), ("kqsz", "かいさん"), ("katte", "かって"), ("kzna", "かんな"), ("sznta", "さんんた"),
    ])
    func customTable(keys: String, reading: String) {
        let composition = compose(keys, table: Self.shortcutTable)
        #expect(composition.kana == reading)
        #expect(composition.pending.isEmpty)
        #expect(!composition.containsInvalidRomaji)
        #expect(composition.rawKeys == keys)
        #expect(composition.boundaries.last == Boundary(rawCount: keys.count, kanaCount: reading.count))
    }

    @Test("R-05: 行だけで作った表に無い綴りは，先頭の文字を英字のまま残して印を付ける")
    func customTableUnreadable() {
        // 標準の綴りの「ko」「shi」は，この表には無い
        let composition = compose("kosa", table: Self.shortcutTable)
        #expect(composition.kana == "koさ")
        #expect(composition.containsInvalidRomaji)
        #expect(Self.shortcutTable.rejectedRowCount == 0)
    }

    @Test("R-05: 入力には数字と記号も使える")
    func digitsAndSymbols() {
        let table = RomajiTable(rows: [
            RomajiRule(keys: "1", kana: "いち"), RomajiRule(keys: "2a", kana: "に"), RomajiRule(keys: "@", kana: "あっと"),
            RomajiRule(keys: "[[", kana: "『"), RomajiRule(keys: "~", kana: "", next: "2"),
        ])
        #expect(table.rejectedRowCount == 0)
        #expect(compose("1@", table: table).kana == "いちあっと")
        #expect(compose("2a[[", table: table).kana == "に『")
        // 出力が空で「次の入力」だけの行は，別の綴りの頭として読む
        #expect(compose("~a", table: table).kana == "に")
        let unreadable = compose("2b", table: table)
        #expect(unreadable.kana == "2b")
        #expect(unreadable.containsInvalidRomaji)
    }

    @Test("R-05: 打ったキーに無い「次の入力」は打ちかけに入り，続くキーと合わせて読む．途中は区切りにしない")
    func syntheticNext() {
        let table = RomajiTable(rows: [
            RomajiRule(keys: "q", kana: "かな", next: "x"), RomajiRule(keys: "xa", kana: "ぁ"), RomajiRule(keys: "ka", kana: "か"),
        ])
        var composition = compose("q", table: table)
        #expect(composition.kana == "かな")
        #expect(composition.pending == "x")
        #expect(composition.rawKeys == "q")
        #expect(composition.boundaries == [Boundary(rawCount: 0, kanaCount: 0)])
        #expect(!composition.isSettled)
        #expect(composition.conversionReading == "かなx")
        composition.insertRomaji("a")
        #expect(composition.kana == "かなぁ")
        #expect(composition.pending.isEmpty)
        #expect(composition.rawKeys == "qa")
        #expect(composition.boundaries == [Boundary(rawCount: 0, kanaCount: 0), Boundary(rawCount: 2, kanaCount: 3)])
    }

    @Test("R-05: 打ったキーに無い「次の入力」が入った直後に消すと，そのキーを打つ前に戻る")
    func backspaceAfterSyntheticNext() {
        let table = RomajiTable(rows: [
            RomajiRule(keys: "q", kana: "かな", next: "xy"), RomajiRule(keys: "xya", kana: "ゃ"), RomajiRule(keys: "ka", kana: "か"),
        ])
        var composition = compose("kaq", table: table)
        #expect(composition.displayReading == "かかなxy")
        composition.deleteBackward()
        #expect(composition.displayReading == "か")
        #expect(composition.rawKeys == nil)

        // 打ちかけの k のあとの q は，k を英字で残してから読む．消すと k を打ちかけに戻す
        var afterPending = compose("kq", table: table)
        #expect(afterPending.displayReading == "kかなxy")
        afterPending.deleteBackward()
        #expect(afterPending.kana.isEmpty)
        #expect(afterPending.pending == "k")
        afterPending.insertRomaji("a")
        #expect(afterPending.kana == "か")

        // 次のキーを打ったあとは，打ちかけを 1 文字ずつ消し，打ちかけが無くなったらかなを消す
        var typedOn = compose("q", table: table)
        typedOn.insertRomaji("q")
        #expect(typedOn.displayReading == "かなxyかなxy")
        typedOn.deleteBackward()
        #expect(typedOn.displayReading == "かなxy")
        typedOn.deleteBackward()
        #expect(typedOn.displayReading == "かなx")
        typedOn.deleteBackward()
        #expect(typedOn.displayReading == "かな")
        typedOn.deleteBackward()
        #expect(typedOn.displayReading == "か")
    }

    // MARK: - 当たり続ける行

    @Test("R-05: 新しいキーを打たずに当たり続ける行は表に入れず，数だけを数える")
    func rejectsLoops() {
        let selfLoop = RomajiTable(rows: [RomajiRule(keys: "a", kana: "", next: "a"), RomajiRule(keys: "i", kana: "い")])
        #expect(selfLoop.entries == ["i": "い"])
        #expect(selfLoop.rejectedRowCount == 1)

        let cycle = RomajiTable(rows: [RomajiRule(keys: "a", kana: "あ", next: "b"), RomajiRule(keys: "b", kana: "い", next: "a")])
        #expect(cycle.entries.isEmpty)
        #expect(cycle.rejectedRowCount == 2)

        let growing = RomajiTable(rows: [RomajiRule(keys: "a", kana: "あ", next: "aa")])
        #expect(growing.entries.isEmpty)
        #expect(growing.rejectedRowCount == 1)

        // 残りのキーと合わせて同じ行に戻るもの(bc → ac → bc)
        let viaRest = RomajiTable(rows: [RomajiRule(keys: "a", kana: "", next: "b"), RomajiRule(keys: "bc", kana: "", next: "ac")])
        #expect(viaRest.entries.keys.sorted() == ["a"])
        #expect(viaRest.rejectedRowCount == 1)
    }

    @Test("R-05: 別の綴りへ 1 回だけ読み替える行は当たり続けないので入れる．当たり続ける行を外すと，同じ入力の前の行に戻る")
    func keepsTerminatingRows() {
        let alias = RomajiTable(rows: [RomajiRule(keys: "x", kana: "", next: "y"), RomajiRule(keys: "y", kana: "わい")])
        #expect(alias.rejectedRowCount == 0)
        #expect(compose("x", table: alias).kana == "わい")

        let restored = RomajiTable(rows: [RomajiRule(keys: "a", kana: "あ"), RomajiRule(keys: "a", kana: "", next: "a")])
        #expect(restored.entries == ["a": "あ"])
        #expect(restored.nexts.isEmpty)
        #expect(restored.rejectedRowCount == 1)

        // 標準の表に重ねた行が当たり続けるときは，その行だけを外し，標準の行はそのまま使う
        let standard = RomajiTable.standard(adding: [RomajiRule(keys: "tt", kana: "っ", next: "tt"), RomajiRule(keys: "kz", kana: "かん", next: "")])
        #expect(standard.resolution == .tableDriven)
        #expect(standard.rejectedRowCount == 1)
        #expect(compose("kitte", table: standard).kana == "きって")
    }

    @Test("R-05: 形の合わない行は入れずに数える")
    func rejectsInvalidRows() {
        let table = RomajiTable(rows: [
            RomajiRule(keys: "", kana: "あ"), RomajiRule(keys: "K", kana: "か"), RomajiRule(keys: "k a", kana: "か"), RomajiRule(keys: "か", kana: "か"),
            RomajiRule(keys: "a", kana: "", next: ""), RomajiRule(keys: "a", kana: "あ", next: "T"),
            RomajiRule(keys: String(repeating: "a", count: DefaultSettings.maximumRomajiInputLength + 1), kana: "あ"),
            RomajiRule(keys: "a", kana: String(repeating: "あ", count: DefaultSettings.maximumRomajiOutputLength + 1)),
            RomajiRule(keys: "a", kana: "あ", next: String(repeating: "b", count: DefaultSettings.maximumRomajiNextLength + 1)),
            RomajiRule(keys: String(repeating: "z", count: DefaultSettings.maximumRomajiInputLength), kana: String(repeating: "ず", count: DefaultSettings.maximumRomajiOutputLength)),
        ])
        #expect(table.entries.count == 1)
        #expect(table.rejectedRowCount == 9)
    }

    // MARK: - 綴りの形と保存

    @Test("R-05: 「次の入力」の無い綴りの形はこれまでどおり．ある綴りは表の行の形で確かめる")
    func ruleValidity() {
        #expect(RomajiRule(keys: "wyi", kana: "ゐ").isValid)
        #expect(!RomajiRule(keys: "toolong", kana: "x").isValid)
        #expect(!RomajiRule(keys: ";", kana: "っ").isValid)
        #expect(!RomajiRule(keys: "wyi", kana: "").isValid)
        #expect(RomajiRule(keys: ";", kana: "っ").isValidRow)
        #expect(RomajiRule(keys: "toolong;", kana: "", next: "k").isValid)
        #expect(RomajiRule(keys: "tt", kana: "っ", next: "t").isValid)
        #expect(!RomajiRule(keys: "tT", kana: "っ", next: "t").isValid)
    }

    @Test("R-05: 入力と「次の入力」には日本語も書ける．空白・制御文字・英大文字は書けない")
    func japaneseRowKeys() {
        #expect(RomajiRule(keys: "k", kana: "", next: "か行").isValidRow)
        #expect(RomajiRule(keys: "か行a", kana: "か").isValidRow)
        #expect(RomajiRule(keys: "ー", kana: "ー").isValidRow)
        for keys in ["か 行", "か\u{3000}行", "か\u{200B}", "か\u{0}", "\u{E000}", "Kあ", "か\n"] {
            #expect(!RomajiRule(keys: keys, kana: "か").isValidRow)
            #expect(!RomajiRule(keys: "k", kana: "", next: keys).isValidRow)
        }
    }

    /// 打ちかけを日本語で見せる表
    private static let japanesePendingRows = [
        RomajiRule(keys: "k", kana: "", next: "か行"), RomajiRule(keys: "か行a", kana: "か"), RomajiRule(keys: "か行i", kana: "き"),
        RomajiRule(keys: "か行y", kana: "", next: "きy"), RomajiRule(keys: "きya", kana: "きゃ"), RomajiRule(keys: "か行z", kana: "かん"),
        RomajiRule(keys: "r", kana: "", next: "っ"), RomajiRule(keys: "っa", kana: "ぁ"), RomajiRule(keys: "a", kana: "あ"),
        RomajiRule(keys: "n", kana: "", next: "な行"), RomajiRule(keys: "な行n", kana: "ん"), RomajiRule(keys: "な行a", kana: "な"),
    ]

    @Test("R-05: 打ちかけを日本語で見せる表で，読みを組み立てる", arguments: [
        ("kaki", "かき", ""), ("kya", "きゃ", ""), ("kza", "かんあ", ""), ("ra", "ぁ", ""), ("ann", "あん", ""),
        // 続きを待っているあいだは，「次の入力」を打ちかけとして見せる
        ("k", "", "か行"), ("ky", "", "きy"), ("kak", "か", "か行"),
        // 続きにならないキーが来たら，打ちかけの「っ」は文字のまま残る
        ("arka", "あっか", ""),
    ])
    func japanesePending(keys: String, kana: String, pending: String) {
        var composition = Composition(table: RomajiTable(rows: Self.japanesePendingRows))
        for key in keys { composition.insertRomaji(key) }
        #expect(composition.kana == kana)
        #expect(composition.pending == pending)
        #expect(composition.conversionReading == kana + pending)
    }

    @Test("R-05: 日本語で始まる入力は，どれかの行の「次の入力」に続くものだけを入れる．列が逆の表は使える行が無い")
    func unreachableRows() {
        let reversed = RomajiTable(rows: [RomajiRule(keys: "あ", kana: "a"), RomajiRule(keys: "か", kana: "ka")])
        #expect(reversed.entries.isEmpty)
        #expect(reversed.rejectedRowCount == 2)
        let table = RomajiTable(rows: Self.japanesePendingRows + [RomajiRule(keys: "さ行a", kana: "さ")])
        #expect(table.entries.count == Self.japanesePendingRows.count)
        #expect(table.rejectedRowCount == 1)
    }

    @Test("R-05: 打ちかけを日本語で見せる表でも，Backspace は最後のキーを打つ前に戻す")
    func japanesePendingBackspace() {
        var composition = Composition(table: RomajiTable(rows: Self.japanesePendingRows))
        for key in "aky" { composition.insertRomaji(key) }
        composition.deleteBackward()
        #expect(composition.kana + composition.pending == "あか行")
        composition.deleteBackward()
        #expect(composition.kana + composition.pending == "あ")
        for key in "ka" { composition.insertRomaji(key) }
        #expect(composition.conversionReading == "あか")
    }

    @Test("R-15: 「次の入力」ができる前に保存した綴りを読める．無い綴りはこれまでと同じ形で書く")
    func codable() throws {
        let old = try JSONDecoder().decode([RomajiRule].self, from: Data(#"[{"kana":"ゐ","keys":"wyi"}]"#.utf8))
        #expect(old == [RomajiRule(keys: "wyi", kana: "ゐ")])
        #expect(old.first?.next == "")

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let withoutNext = try encoder.encode(RomajiRule(keys: "wyi", kana: "ゐ"))
        #expect(String(decoding: withoutNext, as: UTF8.self) == #"{"kana":"ゐ","keys":"wyi"}"#)

        let rule = RomajiRule(keys: "tt", kana: "っ", next: "t")
        let data = try encoder.encode(rule)
        #expect(String(decoding: data, as: UTF8.self) == #"{"kana":"っ","keys":"tt","next":"t"}"#)
        #expect(try JSONDecoder().decode(RomajiRule.self, from: data) == rule)
    }

    @Test("表と行は，ログに出しても中身を出さない")
    func hidesContent() {
        let rule = RomajiRule(keys: "hm", kana: "秘密", next: "zq")
        let table = RomajiTable(rows: [rule])
        for shown in [String(reflecting: rule), String(describing: rule), String(reflecting: table), String(describing: table)] {
            #expect(!shown.contains("秘密") && !shown.contains("hm") && !shown.contains("zq"))
        }
    }
}

@Suite("ローマ字の表だけでの解決と，これまでの解決の一致")
struct RomajiResolutionEquivalenceTests {
    /// 決まった種から同じ列を作る乱数(SplitMix64)
    private struct Generator {
        var state: UInt64

        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var value = state
            value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
            value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
            return value ^ (value >> 31)
        }

        mutating func pick(_ characters: [Character]) -> Character {
            characters[Int(next() % UInt64(characters.count))]
        }
    }

    private static let vowels = Array("aiueo")
    private static let allKeys = Array("abcdefghijklmnopqrstuvwxyz-'")
    /// n・促音になる子音・拗音の y を多く混ぜる
    private static let consonantRuns = Array("nnnnttkkssyychx'-")

    /// 標準の表では，2 つの解決は同じ読みになる．違うのは「ny」のあとに母音が続かないときだけ:
    /// これまでの解決は「ny」を英字のまま残し，表だけの解決は「n」の行が当たって「ん」と「y」になる(nasalBeforeYDiffers)．
    /// 行の形(入力・出力・次の入力)では「続きが母音でないときだけ読まない」を書けないため．
    /// そこで，打ちかけが「ny」のあいだだけ，次のキーを母音に限り，打ち切った読みを比べない
    @Test("R-05: 標準の表では，表だけでの解決はこれまでの解決と同じ読み・区切り・打ったキーになる")
    func matchesLegacy() {
        var generator = Generator(state: 20_261_211)
        var steps = 0
        for round in 0..<4000 {
            var legacy = Composition(table: .standard)
            var tableDriven = Composition(table: tableDrivenStandard)
            var typed = ""
            let length = 1 + Int(generator.next() % 28)
            let style = round % 4
            for _ in 0..<length {
                let roll = generator.next() % 100
                if roll < 8 {
                    legacy.deleteBackward()
                    tableDriven.deleteBackward()
                    typed += "<"
                } else {
                    let key: Character
                    if legacy.pending == "ny" {
                        key = generator.pick(Self.vowels)
                    } else {
                        switch style {
                        case 0: key = generator.pick(Self.allKeys)
                        case 1: key = roll < 60 ? generator.pick(Self.consonantRuns) : generator.pick(Self.allKeys)
                        case 2: key = roll < 45 ? generator.pick(Self.vowels) : generator.pick(Self.allKeys)
                        default: key = roll < 30 ? "n" : (roll < 55 ? generator.pick(Self.vowels) : generator.pick(Self.consonantRuns))
                        }
                    }
                    legacy.insertRomaji(key)
                    tableDriven.insertRomaji(key)
                    typed.append(key)
                }
                steps += 1
                // 失敗したときに出すのは，このテストが作った列だけ(利用者の入力ではない)
                let comment = Comment(rawValue: "列: \(typed)")
                #expect(tableDriven.kana == legacy.kana, comment)
                #expect(tableDriven.pending == legacy.pending, comment)
                #expect(tableDriven.rawKeys == legacy.rawKeys, comment)
                #expect(tableDriven.boundaries == legacy.boundaries, comment)
                #expect(tableDriven.containsInvalidRomaji == legacy.containsInvalidRomaji, comment)
                #expect(tableDriven.isSettled == legacy.isSettled, comment)
                guard legacy.pending != "ny" else { continue }
                #expect(tableDriven.conversionReading == legacy.conversionReading, comment)
                // 打ちかけを打ち切る(数字を打つ)
                var flushedLegacy = legacy
                var flushedTableDriven = tableDriven
                flushedLegacy.insertLiteral("1", rawKey: "1")
                flushedTableDriven.insertLiteral("1", rawKey: "1")
                #expect(flushedTableDriven.kana == flushedLegacy.kana, comment)
                #expect(flushedTableDriven.containsInvalidRomaji == flushedLegacy.containsInvalidRomaji, comment)
                #expect(flushedTableDriven.boundaries == flushedLegacy.boundaries, comment)
            }
        }
        #expect(steps > 40_000)
    }

    @Test("R-05: 2 つ以上続けて打った w は，打ち切れば打ったとおり．w と綴りになるキーが続けば促音，ならなければ w を残して続きを読む", arguments: [
        // w が 1 つなら今までどおり
        ("w", "w"), ("wa", "わ"), ("omosiroiw", "おもしろいw"), ("wdesu", "wです"),
        // 打ち切ったとき
        ("ww", "ww"), ("wwww", "wwww"), ("omosiroiwww", "おもしろいwww"),
        // 母音か，w で始まる綴りが続くとき
        ("wwa", "っわ"), ("wwwa", "っっわ"), ("wwi", "っうぃ"), ("wwha", "っうぁ"), ("wwwo", "っっを"),
        // ほかのキーが続くとき
        ("wwk", "wwk"), ("wwka", "wwか"), ("wwwdesu", "wwwです"), ("wwwyabai", "wwwやばい"), ("www-", "wwwー"), ("wwwnn", "wwwん"),
        ("wwwtte", "wwwって"),
        // ほかの子音の重ね打ちは変えない
        ("kitte", "きって"), ("kkk", "っっk"),
    ])
    func repeatedW(keys: String, reading: String) {
        for table in [RomajiTable.standard, tableDrivenStandard] {
            let composition = compose(keys, table: table)
            #expect(composition.conversionReading == reading)
            #expect(composition.displayReading == reading)
        }
    }

    @Test("R-05: 続けて打った w は Backspace で 1 つずつ消せる．続きのキーを消したら，打ちかけの w に戻る")
    func deletesRepeatedW() {
        for table in [RomajiTable.standard, tableDrivenStandard] {
            var composition = compose("omoiwwwd", table: table)
            composition.deleteBackward()
            #expect(composition.displayReading == "おもいwww")
            composition.insertRomaji("a")
            #expect(composition.displayReading == "おもいっっわ")
            composition = compose("omoiwww", table: table)
            composition.deleteBackward()
            composition.deleteBackward()
            composition.insertRomaji("a")
            #expect(composition.displayReading == "おもいわ")
        }
    }

    @Test("R-05: 「ww」に別の読みを割り当てた表では，その読みを使う")
    func repeatedWWithOwnSpelling() {
        let table = RomajiTable.standard(adding: [RomajiRule(keys: "ww", kana: "笑")])
        #expect(compose("ww", table: table).conversionReading == "笑")
    }

    @Test("R-05: よく打つ文でも，表だけでの解決はこれまでの解決と同じになる", arguments: [
        "kyouhaiitenkidesune", "konnnitiha", "kissatendematteimasu", "gakkounisshinitchokusen", "shinbunwoyonndeimasu",
        "pythondekaku", "arigatougozaimasita", "zenninnnokinnyuukikan", "han'inosinjitu", "wwwtte", "xtsuxn",
    ])
    func matchesLegacyOnSentences(keys: String) {
        let legacy = compose(keys, table: .standard)
        let tableDriven = compose(keys, table: tableDrivenStandard)
        #expect(tableDriven.kana == legacy.kana)
        #expect(tableDriven.pending == legacy.pending)
        #expect(tableDriven.conversionReading == legacy.conversionReading)
        #expect(tableDriven.boundaries == legacy.boundaries)
        #expect(tableDriven.rawKeys == legacy.rawKeys)
        #expect(tableDriven.tails() == legacy.tails())
    }
}
