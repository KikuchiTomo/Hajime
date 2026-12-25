import Foundation
import HajimeDomain
import Testing
@testable import HajimePersistence

@Suite("配列の表のファイルの読み込み")
struct LayoutFileReaderTests {
    // 以下の表はすべてこのテストのために自分で作った小さいもの

    @Test("形式を見分ける")
    func detectsFormat() {
        #expect(LayoutFileReader.read("ka\tか\n").format == .romajiTable)
        #expect(LayoutFileReader.read("# hajime-chord\na\tあ\n").format == .chord)
        #expect(LayoutFileReader.read("[ローマ字シフト無し]\nａ\n").format == .yamabuki)
        #expect(LayoutFileReader.read("/* 例 */\n[\na|b\n]\n").format == .dvorakJ)
        #expect(LayoutFileReader.read("{f}[\na|b\n]\n").format == .dvorakJ)
        // 「[」や「/*」を使うローマ字の表は，DvorakJ の表と取り違えない
        #expect(LayoutFileReader.read("# 記号 [\nka\tか\nx\t[\n/*\t※\n").format == .romajiTable)
    }

    @Test("ローマ字の表はそのまま行にする")
    func romajiTable() {
        let result = LayoutFileReader.read("ka\tか\nkk\tっ\tk\n")
        #expect(result.romajiRows == [RuleListRow(key: "ka", value: "か"), RuleListRow(key: "kk", value: "っ", next: "k")])
        #expect(result.chordRules.isEmpty)
    }

    @Test("同時打鍵の表: 単打・同時打鍵・前置シフト・連続シフト，読めない行は数える")
    func chordTable() {
        let text = "# hajime-chord\n# 例\na\tあ\na+s\tい\na+s+d\tう\nx>a\tえ\nspace&a\tお\nthumbL+a\tか\nA+s\tき\na+b+c+d\tく\nnoTab\n"
        let result = LayoutFileReader.read(text)
        #expect(result.chordRules == [
            ChordRule(keys: ["a"], output: "あ"), ChordRule(keys: ["a", "s"], output: "い"), ChordRule(keys: ["a", "s", "d"], output: "う"),
            ChordRule(keys: ["x", "a"], kind: .prefix, output: "え"), ChordRule(keys: ["space", "a"], kind: .held, output: "お"),
            ChordRule(keys: ["thumbL", "a"], output: "か"),
        ])
        #expect(result.skipped == [.malformedRow: 3])
        #expect(result.skippedCount == 3)
    }

    @Test("やまぶき R の形式: シフト無し・左右の親指シフトを読み，ローマ字の出力はかなにする")
    func yamabuki() {
        let text = """
        ;自作の例
        [ローマ字シフト無し]
        １,２,３
        '「',無,ｋａ,ｓａ
        ａ,ｉ,入,ｋ,Ｑ,ｌｔｕ,'：'
        ｚａ,ｎｎ,ｍ
        [ローマ字左親指シフト]
        ,,
        ,,ｇａ
        [ローマ字右親指シフト]
        ,,
        ,ｐａ
        [ローマ字小指シフト]
        ｋａ
        [英数シフト無し]
        ａ,ｂ
        """
        let result = LayoutFileReader.read(text)
        #expect(result.format == .yamabuki)
        func output(_ keys: [String]) -> String? { result.chordRules.first { $0.keys == keys }?.output }
        #expect(output(["1"]) == "１")
        #expect(output(["q"]) == "「")
        #expect(output(["w"]) == nil)
        #expect(output(["e"]) == "か")
        #expect(output(["r"]) == "さ")
        #expect(output(["a"]) == "あ")
        #expect(output(["s"]) == "い")
        #expect(output(["f"]) == nil)
        #expect(output(["h"]) == "っ")
        #expect(output(["j"]) == "：")
        #expect(output(["z"]) == "ざ")
        #expect(output(["x"]) == "ん")
        #expect(output(["e", ChordLayout.leftThumbName]) == "が")
        #expect(output(["w", ChordLayout.rightThumbName]) == "ぱ")
        // 入(特殊キー)が 1，「ｋ」「Ｑ」「ｍ」(かなにならない)が 3，小指シフトの 1 と英数の節の 2 は節ごと
        #expect(result.skipped[.unsupportedOutput] == 1)
        #expect(result.skipped[.unfinishedRomaji] == 3)
        #expect(result.skipped[.unsupportedSection] == 3)
        #expect(result.skippedCount == 7)
    }

    @Test("DvorakJ の形式: 単打の表と，先に打つキーの表を読み，操作キー・Shift・同時打鍵の節は数える")
    func dvorakJ() {
        let text = """
        /* 自作の例
        - 注釈の中の [ や ] は読まない */
        -option-input[
        {a} | -1E
        ]
        [
         | |
        q|w|か|{Enter}
        a|さ|た
        ]
        {f}[
         | |
         |に
        ]
        -shift,+73[
        |A|B
        ]
        -12[
        |()
        ]
        {f}{-}[
        |a
        ]
        """
        let result = LayoutFileReader.read(text)
        #expect(result.format == .dvorakJ)
        #expect(result.chordRules.contains(ChordRule(keys: ["e"], output: "か")))
        #expect(result.chordRules.contains(ChordRule(keys: ["s"], output: "さ")))
        #expect(result.chordRules.contains(ChordRule(keys: ["f", "w"], kind: .prefix, output: "に")))
        #expect(result.skipped[.unsupportedOutput] == 1)
        // Shift の表の 2 セル，同時打鍵の節の 1 つ，2 キー続きの節の 1 つ
        #expect(result.skipped[.unsupportedSection] == 4)
    }

    @Test("読み込める行が無い・段より多いセルはキーの位置が決まらない")
    func unknownKey() {
        let result = LayoutFileReader.read("[\n1|2|3|4|5|6|7|8|9|0|-|＾|¥|あ\n]\n/* x */")
        #expect(result.skipped[.unknownKey] == 1)
        #expect(result.chordRules.count == 13)
        #expect(LayoutFileReader.read("[\n]\n").chordRules.isEmpty)
    }

    @Test("文字コード: 先頭の BOM は読み飛ばす")
    func bom() {
        #expect(LayoutFileReader.read("\u{FEFF}# hajime-chord\na\tあ\n").format == .chord)
    }
}

@Suite("同時打鍵の表の書き出し")
struct ChordLayoutWriteTests {
    @Test("書き出した表を読むと同じ行に戻る(記号のキー・区切りと同じ文字のキーを含む)")
    func roundTrip() {
        let rules = [
            ChordRule(keys: ["a"], output: "あ"), ChordRule(keys: ["a", "s"], output: "い"), ChordRule(keys: ["a", "s", "d"], output: "う"),
            ChordRule(keys: ["x", "a"], kind: .prefix, output: "え"), ChordRule(keys: ["space", "a"], kind: .held, output: "お"),
            ChordRule(keys: ["thumbL", "k"], output: "か"), ChordRule(keys: ["#"], output: "＃"), ChordRule(keys: ["+"], output: "＋"),
            ChordRule(keys: ["+", "a"], output: "き"), ChordRule(keys: ["a", ">"], kind: .prefix, output: "く"), ChordRule(keys: ["muhenkan", "&"], kind: .held, output: "け"),
            ChordRule(keys: ["henkan", "s", "d"], output: "こ"),
        ]
        let text = LayoutFileReader.chordText(for: rules)
        #expect(text.hasPrefix("# hajime-chord\n"))
        let result = LayoutFileReader.read(text)
        #expect(result.format == .chord)
        #expect(result.chordRules == rules)
        #expect(result.skippedCount == 0)
    }

    @Test("形の誤った行は書き出さない")
    func skipsInvalid() {
        let text = LayoutFileReader.chordText(for: [ChordRule(keys: ["a", "b", "c", "d"], output: "あ"), ChordRule(keys: ["a"], output: "い")])
        #expect(LayoutFileReader.read(text).chordRules == [ChordRule(keys: ["a"], output: "い")])
    }
}
