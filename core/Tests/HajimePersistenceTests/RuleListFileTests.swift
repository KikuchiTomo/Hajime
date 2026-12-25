import Foundation
import HajimeDomain
import HajimePersistence
import Testing

@Suite("決まりの一覧のファイル")
struct RuleListFileTests {
    @Test("「左<タブ>右」の行を読み，コメントと空の行は読まない．右の無い行は右を空にする")
    func parse() {
        let text = """
        # 置き換え
        teh\tthe\tメモ

        recieve\treceive
        ひとつだけ
        """
        #expect(RuleListFile.parse(text) == [
            RuleListFile.Row(key: "teh", value: "the"),
            RuleListFile.Row(key: "recieve", value: "receive"),
            RuleListFile.Row(key: "ひとつだけ", value: ""),
        ])
    }

    @Test("書き出したファイルを読み戻すと同じになる．中身のタブと改行は空白にする")
    func roundTrip() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("hajime-rules-\(UUID().uuidString).tsv")
        defer { try? FileManager.default.removeItem(at: url) }
        try RuleListFile.write([.init(key: "teh", value: "the"), .init(key: "python", value: ""), .init(key: "a\tb", value: "c\nd")], to: url)
        #expect(try RuleListFile.read(from: url) == [.init(key: "teh", value: "the"), .init(key: "python", value: ""), .init(key: "a b", value: "c d")])
    }

    @Test("ローマ字の表は 3 列目(次の入力)も読む．出力が空で次の入力だけの行，BOM，CRLF も読める")
    func parseNextColumn() {
        let text = "\u{FEFF}# 入力\t出力\t次の入力\r\ntt\tっ\tt\r\n;\tっ\r\nq\t\tk\tメモ\r\n\r\n# 終わり\r\n"
        #expect(RuleListFile.parse(text, readsNext: true) == [
            RuleListFile.Row(key: "tt", value: "っ", next: "t"),
            RuleListFile.Row(key: ";", value: "っ"),
            RuleListFile.Row(key: "q", value: "", next: "k"),
        ])
        // 3 列目を読まない一覧では，これまでどおり 2 列だけ
        #expect(RuleListFile.parse(text).map(\.next) == ["", "", ""])
        #expect(RuleListFile.parse(text).map(\.key) == ["tt", ";", "q"])
    }

    @Test("次の入力は，あるときだけ 3 列目に書く．読み戻すと同じになる")
    func roundTripNextColumn() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("hajime-rules-\(UUID().uuidString).tsv")
        defer { try? FileManager.default.removeItem(at: url) }
        let rows: [RuleListFile.Row] = [.init(key: "tt", value: "っ", next: "t"), .init(key: ";", value: "っ"), .init(key: "q", value: "", next: "k")]
        try RuleListFile.write(rows, to: url)
        #expect(try String(contentsOf: url, encoding: .utf8) == "tt\tっ\tt\n;\tっ\nq\t\tk\n")
        #expect(try RuleListFile.read(from: url, readsNext: true) == rows)
        #expect(try RuleListFile.read(from: url).map(\.next) == ["", "", ""])
    }

    @Test("左が「#」で始まる決まりも，書き出して読み戻すと同じになる")
    func roundTripHashKeys() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("hajime-rules-\(UUID().uuidString).tsv")
        defer { try? FileManager.default.removeItem(at: url) }
        let rows: [RuleListFile.Row] = [.init(key: "#", value: "＃"), .init(key: "##", value: "♯"), .init(key: "#a", value: "", next: "b"), .init(key: "#タグ", value: "")]
        try RuleListFile.write(rows, to: url)
        #expect(try RuleListFile.read(from: url, readsNext: true) == rows)
    }

    @Test("頭に空白の無い「#<タブ>出力」の行も，「#」のキーの行として読む．ほかの「#」で始まる行はコメント")
    func parseHashKey() {
        #expect(RuleListFile.parse("# 入力\t出力\n#\t＃\n#ka\tか\n") == [RuleListFile.Row(key: "#", value: "＃")])
    }

    @Test("大きすぎるファイルは読まない")
    func tooLarge() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("hajime-rules-\(UUID().uuidString).tsv")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data(count: DefaultSettings.maximumRuleListFileBytes + 1).write(to: url)
        #expect(throws: RuleListFile.FileError.self) { try RuleListFile.read(from: url) }
    }
}
