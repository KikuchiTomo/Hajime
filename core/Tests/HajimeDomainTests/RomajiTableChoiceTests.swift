import Foundation
import Testing
@testable import HajimeDomain

/// テストのために書いた小さな表．「;」で促音，「kz」で「かん」，子音の重ね打ちは「次の入力」で促音にする
private let sampleRows = [
    RomajiRule(keys: "a", kana: "あ"), RomajiRule(keys: "ka", kana: "か"), RomajiRule(keys: "ta", kana: "た"),
    RomajiRule(keys: "tt", kana: "っ", next: "t"), RomajiRule(keys: ";", kana: "っ"), RomajiRule(keys: "kz", kana: "かん"),
    RomajiRule(keys: "k1", kana: "かい"), RomajiRule(keys: "n", kana: "ん"),
]

private func compose(_ keys: String, table: RomajiTable) -> Composition {
    var composition = Composition(table: table)
    for key in keys { composition.insertRomaji(key) }
    return composition
}

@Suite("ローマ字の表の選択(設定)")
struct RomajiTableChoiceTests {
    private func decode(_ json: String) throws -> Settings {
        try JSONDecoder().decode(Settings.self, from: Data(json.utf8))
    }

    @Test("R-05: 既定は標準の表で，カスタムの表は空")
    func defaults() {
        #expect(DefaultSettings.settings.romajiTable == .standard)
        #expect(DefaultSettings.settings.romajiTableRows.isEmpty)
        #expect(Settings.fieldNames.isSuperset(of: ["romajiTable", "romajiTableRows"]))
        #expect(SyncGroup.input.fieldNames.contains("romajiTable"))
        #expect(SyncGroup.input.fieldNames.contains("romajiTableRows"))
    }

    @Test("R-05: 表の選択と行は，書いて読み戻すと同じになる．「次の入力」が無い行には next を書かない")
    func roundTrip() throws {
        var settings = Settings()
        settings.romajiTable = .custom
        settings.romajiTableRows = sampleRows
        let data = try JSONEncoder().encode(settings)
        let decoded = try JSONDecoder().decode(Settings.self, from: data)
        #expect(decoded.romajiTable == .custom)
        #expect(decoded.romajiTableRows == sampleRows)
        let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(object["romajiTable"] as? String == "custom")
        let rows = try #require(object["romajiTableRows"] as? [[String: String]])
        #expect(rows.first == ["keys": "a", "kana": "あ"])
        #expect(rows.contains(["keys": "tt", "kana": "っ", "next": "t"]))
    }

    @Test("R-05: 項目の無い古い設定と，知らない表の名前は標準の表になる．読めない行だけを飛ばし，形の合わない行は残さない")
    func decoding() throws {
        let old = try decode(#"{"customRomaji":[{"keys":"wyi","kana":"ゐ"}]}"#)
        #expect(old.romajiTable == .standard)
        #expect(old.romajiTableRows.isEmpty)
        #expect(old.customRomaji == [RomajiRule(keys: "wyi", kana: "ゐ")])
        #expect(try decode(#"{"romajiTable":"someFuturePreset"}"#).romajiTable == .standard)
        let rows = try decode(#"{"romajiTable":"custom","romajiTableRows":[{"keys":";","kana":"っ"},7,{"keys":"KA","kana":"か"},{"keys":"x","kana":"","next":""}]}"#)
        #expect(rows.romajiTable == .custom)
        #expect(rows.romajiTableRows == [RomajiRule(keys: ";", kana: "っ")])
    }

    @Test("R-05: 行の数は上限までにする")
    func rowLimit() {
        var settings = Settings()
        settings.romajiTableRows = (0..<(DefaultSettings.maximumRomajiTableRows + 5)).map { RomajiRule(keys: "q\($0)", kana: "あ") }
        settings.clampToValidRanges()
        #expect(settings.romajiTableRows.count == DefaultSettings.maximumRomajiTableRows)
    }

    @Test("R-05: 標準を選ぶと，標準の表に足した綴りを重ねた今までの表．カスタムの表の行は使わない")
    func standardChoice() {
        let additions = [RomajiRule(keys: "wyi", kana: "ゐ")]
        let table = RomajiTable.selected(.standard, rows: sampleRows, additions: additions)
        #expect(table.resolution == .legacy)
        #expect(!table.isCustom)
        #expect(table.entries == RomajiTable.standard(adding: additions).entries)
        #expect(RomajiTable.selected(.standard, rows: sampleRows, additions: []).entries == RomajiTable.standard.entries)
    }

    @Test("R-05: カスタムを選ぶと，取り込んだ行だけの表．足した綴りは使わない")
    func customChoice() {
        let table = RomajiTable.selected(.custom, rows: sampleRows, additions: [RomajiRule(keys: "wyi", kana: "ゐ")])
        #expect(table.isCustom)
        #expect(table.resolution == .tableDriven)
        #expect(Set(table.entries.keys) == Set(sampleRows.map(\.keys)))
        #expect(compose("katta", table: table).conversionReading == "かった")
        #expect(compose("ka;takz", table: table).conversionReading == "かったかん")
    }

    @Test("R-05: カスタムを選んでも，使える行が 1 つも無ければ標準の表(足した綴りも重ねる)", arguments: [
        [RomajiRule](),
        [RomajiRule(keys: "KA", kana: "か"), RomajiRule(keys: "", kana: "あ")],
        // 新しいキーを打たずに当たり続ける行だけ
        [RomajiRule(keys: "a", kana: "あ", next: "a")],
    ])
    func customWithoutUsableRows(rows: [RomajiRule]) {
        let additions = [RomajiRule(keys: "wyi", kana: "ゐ")]
        let table = RomajiTable.selected(.custom, rows: rows, additions: additions)
        #expect(!table.isCustom)
        #expect(table.resolution == .legacy)
        #expect(table.entries == RomajiTable.standard(adding: additions).entries)
    }

    @Test("R-05: 数字と記号は，打ちかけに続けた並びかそのキーだけが表の行(かその途中)になるときだけ，ローマ字の続きとして読む")
    func readsSymbolsByTable() {
        let custom = RomajiTable(rows: sampleRows)
        #expect(Composition(table: custom).readsAsRomajiByTable(";"))
        #expect(!Composition(table: custom).readsAsRomajiByTable("1"))
        #expect(!Composition(table: custom).readsAsRomajiByTable(","))
        #expect(compose("k", table: custom).readsAsRomajiByTable("1"))
        #expect(!compose("t", table: custom).readsAsRomajiByTable("1"))
        // 打ちかけの続きにならなくても，そのキーだけで行になるなら読む(打ちかけは表で打ち切られる)
        #expect(compose("n", table: custom).readsAsRomajiByTable(";"))
        #expect(compose("n;", table: custom).conversionReading == "んっ")
        // これまでの標準の表では読まない
        #expect(!Composition().readsAsRomajiByTable(";"))
        #expect(!compose("z", table: .standard).readsAsRomajiByTable("."))
    }
}

@Suite("ローマ字の表の書き出しと読み込み")
struct RomajiTableRuleListTests {
    @Test("R-05: ローマ字の綴りの追加は 3 列目(次の入力)も読み書きする．無い行はこれまでと同じ")
    func romajiWithNext() {
        var settings = Settings()
        let rows = [RuleListRow(key: "WYI", value: "ゐ"), RuleListRow(key: "vv", value: "っ", next: "K"), RuleListRow(key: "a1", value: "あ")]
        #expect(RuleList.romaji.merge(rows, into: &settings) == 2)
        #expect(settings.customRomaji == [RomajiRule(keys: "wyi", kana: "ゐ"), RomajiRule(keys: "vv", kana: "っ", next: "k")])
        #expect(settings.romajiTable == .standard)
        #expect(RuleList.romaji.rows(in: settings) == [RuleListRow(key: "wyi", value: "ゐ"), RuleListRow(key: "vv", value: "っ", next: "k")])
    }

    @Test("R-05: ローマ字の表は足さずに置き換え，使う表をカスタムにする．形の合わない行と当たり続ける行は入れず，同じ入力は後ろの行を使う")
    func replacesTable() {
        var settings = Settings()
        settings.romajiTableRows = [RomajiRule(keys: "zz", kana: "古")]
        settings.customRomaji = [RomajiRule(keys: "wyi", kana: "ゐ")]
        let rows = [
            RuleListRow(key: "a", value: "あ"), RuleListRow(key: ";", value: "っ"), RuleListRow(key: "tt", value: "っ", next: "t"),
            RuleListRow(key: "a", value: "ア"), RuleListRow(key: "あ", value: "a"), RuleListRow(key: "x", value: ""),
            RuleListRow(key: "q", value: "く", next: "q"),
        ]
        #expect(RuleList.romajiTable.merge(rows, into: &settings) == 3)
        #expect(settings.romajiTable == .custom)
        #expect(settings.romajiTableRows == [
            RomajiRule(keys: ";", kana: "っ"), RomajiRule(keys: "tt", kana: "っ", next: "t"), RomajiRule(keys: "a", kana: "ア"),
        ])
        // 足した綴りは消さない
        #expect(settings.customRomaji == [RomajiRule(keys: "wyi", kana: "ゐ")])
        #expect(RuleList.romajiTable.rows(in: settings) == [
            RuleListRow(key: ";", value: "っ"), RuleListRow(key: "tt", value: "っ", next: "t"), RuleListRow(key: "a", value: "ア"),
        ])
        #expect(RuleList.romajiTable.hasNextColumn)
        #expect(!RuleList.correctionRules.hasNextColumn)
    }

    @Test("R-05: 使える行が 1 つも無いローマ字の表は読み込まず，今の表と選択を残す")
    func keepsTableWhenNothingUsable() {
        var settings = Settings()
        settings.romajiTableRows = [RomajiRule(keys: "zz", kana: "古")]
        let before = settings
        #expect(RuleList.romajiTable.merge([RuleListRow(key: "あ", value: "a"), RuleListRow(key: "q", value: "く", next: "q")], into: &settings) == 0)
        #expect(settings == before)
    }

    @Test("R-05: ローマ字の表の行は上限まで")
    func rowLimit() {
        let rows = (0..<(DefaultSettings.maximumRomajiTableRows + 3)).map { RuleListRow(key: "q\($0)", value: "あ") }
        #expect(RuleList.romajiTableRows(from: rows).count == DefaultSettings.maximumRomajiTableRows)
    }
}
