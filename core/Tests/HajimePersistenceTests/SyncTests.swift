import Foundation
import HajimeApplication
@testable import HajimeDomain
@testable import HajimePersistence
import Testing

private func fixture(_ name: String) throws -> Data {
    try Data(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/\(name)"))
}

@Suite("設定の形式のバージョン(TODO 49)")
struct SettingsSchemaTests {
    @Test("バージョンを書いていない古い設定のファイル(バージョン 1)を読め，今のバージョンで書き戻す")
    func readsVersion1() throws {
        let settings = try SettingsCoding.decode(fixture("settings-v1.json"))
        #expect(settings.inputStyle == .kana)
        #expect(settings.liveConversion == false)
        #expect(settings.punctuation == .commaPeriod)
        // 品詞を書いていない語は，それまでと同じに変換するよう固有名詞として読む
        #expect(settings.userDictionary == [UserDictionaryEntry(reading: "えすきゅー", word: "hajime", wordClass: .properNoun)])
        #expect(settings.customRomaji.first?.keys == "wyi")
        #expect(settings.profileRules.first?.applicationPrefix == "com.example.editor")
        #expect(settings.candidateFontSize == 18)
        // 書いていない項目は既定値
        #expect(settings.initialFocus == DefaultSettings.settings.initialFocus)
        let written = try SettingsCoding.object(of: settings)
        #expect(written[SettingsSchema.versionKey] == .number(Double(SettingsSchema.currentVersion)))
    }

    @Test("新しいバージョンで書いた設定を開いて保存しても，知らない項目とバージョンを失わない")
    func keepsUnknownFields() throws {
        let settings = try SettingsCoding.decode(fixture("settings-v99.json"))
        #expect(settings.schemaVersion == 99)
        #expect(settings.unknownFields["futureOption"] == .object(["enabled": .bool(true), "level": .number(3)]))
        var changed = settings
        changed.liveConversion = false
        let again = try SettingsCoding.decode(SettingsCoding.encode(changed))
        #expect(again.unknownFields == settings.unknownFields)
        #expect(again.schemaVersion == 99)
        #expect(again.liveConversion == false)
    }

    @Test("移し替えは古いバージョンから順に当て，今より新しいバージョンには当てない")
    func migrate() {
        var old: [String: JSONValue] = ["inputStyle": .string("kana")]
        SettingsSchema.migrate(&old)
        #expect(old[SettingsSchema.versionKey] == .number(Double(SettingsSchema.currentVersion)))
        var future: [String: JSONValue] = [SettingsSchema.versionKey: .number(99)]
        SettingsSchema.migrate(&future)
        #expect(future[SettingsSchema.versionKey] == .number(99))
    }

    @Test("設定の項目はどれも，同期のまとまりのどれか 1 つだけに入る")
    func everyFieldHasOneGroup() {
        let grouped = SyncGroup.allCases.flatMap(\.fieldNames)
        #expect(Set(grouped) == Settings.fieldNames)
        #expect(grouped.count == Set(grouped).count)
    }
}

@Suite("同期の突き合わせ(R-15)")
struct SyncMergeTests {
    private let t0 = Date(timeIntervalSince1970: 1_000)
    private let t1 = Date(timeIntervalSince1970: 2_000)
    private let t2 = Date(timeIntervalSince1970: 3_000)

    private func object(_ change: (inout Settings) -> Void = { _ in }) throws -> [String: JSONValue] {
        var settings = Settings()
        change(&settings)
        return try SettingsCoding.object(of: settings)
    }

    @Test("同期のファイルの方が新しいまとまりは取り込み，この Mac の方が新しいまとまりは書き出す")
    func newerWins() throws {
        var remote = SyncDocument()
        remote.groups[.input] = .init(modifiedAt: t2, values: SyncMerge.values(of: .input, in: try object { $0.liveConversion = false }))
        remote.groups[.conversion] = .init(modifiedAt: t0, values: SyncMerge.values(of: .conversion, in: try object()))
        var ledger = SyncLedger()
        ledger.groupModifiedAt[.input] = t1
        ledger.groupModifiedAt[.conversion] = t1
        let local = try object { $0.calculation = false }
        let result = SyncMerge.merge(local: local, ledger: ledger, remote: remote, scopes: [:], now: t2)
        let merged = try SettingsCoding.settings(from: result.settings)
        #expect(merged.liveConversion == false)
        #expect(merged.calculation == false)
        #expect(result.document.groups[.conversion]?.values["calculation"] == .bool(false))
        #expect(result.document.groups[.conversion]?.modifiedAt == t1)
        #expect(result.changedLocal && result.changedRemote)
    }

    @Test("まとまりを同期していても，この Mac だけの項目は取り込まず，同期のファイルの値も変えない")
    func localField() throws {
        var remote = SyncDocument()
        remote.groups[.input] = .init(modifiedAt: t2, values: SyncMerge.values(of: .input, in: try object {
            $0.liveConversion = false
            $0.punctuationCommits = true
        }))
        var ledger = SyncLedger()
        ledger.groupModifiedAt[.input] = t1
        // 取り込み: ほかの項目は取り込み，この Mac だけの項目(liveConversion)は変えない
        let imported = SyncMerge.merge(local: try object(), ledger: ledger, remote: remote, scopes: [:], localFields: ["liveConversion"], now: t2)
        let merged = try SettingsCoding.settings(from: imported.settings)
        #expect(merged.liveConversion == true)
        #expect(merged.punctuationCommits == true)
        // 書き出し: この Mac の方が新しくても，この Mac だけの項目は同期のファイルの値(ほかの Mac のもの)を残す
        ledger.groupModifiedAt[.input] = t2.addingTimeInterval(10)
        let exported = SyncMerge.merge(local: try object { $0.punctuationCommits = false }, ledger: ledger, remote: remote, scopes: [:],
                                       localFields: ["liveConversion"], now: t2)
        #expect(exported.document.groups[.input]?.values["liveConversion"] == .bool(false))
        #expect(exported.document.groups[.input]?.values["punctuationCommits"] == .bool(false))
    }

    @Test("古いバージョンの Mac が書いた，項目の足りないまとまりを取り込んでも，この Mac の値を既定値に戻さない")
    func keepsFieldsMissingFromOlderVersion() throws {
        let newFields = ["commonEnglishWordPosition", "otherEnglishWordPosition", "otherEnglishWordMinimumLength"]
        // 古いバージョンは，知らない 3 項目を書かずに，変えた項目(calculation)だけを新しい時刻で書く
        var values = SyncMerge.values(of: .conversion, in: try object { $0.calculation = false })
        for name in newFields { values[name] = nil }
        var remote = SyncDocument()
        remote.groups[.conversion] = .init(modifiedAt: t2, values: values)
        var ledger = SyncLedger()
        ledger.groupModifiedAt[.conversion] = t1
        let local = try object {
            $0.otherEnglishWordPosition = DefaultSettings.hiddenEnglishWordPosition
            $0.commonEnglishWordPosition = DefaultSettings.englishWordPositionRange.upperBound
            $0.otherEnglishWordMinimumLength = DefaultSettings.otherEnglishWordMinimumLengthRange.upperBound
        }
        let imported = SyncMerge.merge(local: local, ledger: ledger, remote: remote, scopes: [:], now: t2)
        let merged = try SettingsCoding.settings(from: imported.settings)
        #expect(merged.calculation == false)
        #expect(merged.otherEnglishWordPosition == DefaultSettings.hiddenEnglishWordPosition)
        #expect(merged.commonEnglishWordPosition == DefaultSettings.englishWordPositionRange.upperBound)
        #expect(merged.otherEnglishWordMinimumLength == DefaultSettings.otherEnglishWordMinimumLengthRange.upperBound)
        #expect(imported.ledger.groupModifiedAt[.conversion] == t2)
        // 時刻が同じあいだは書き直さない．書いた Mac も同じように自分の値で書き直すと，互いに書き直し続ける
        let settled = SyncMerge.merge(local: imported.settings, ledger: imported.ledger, remote: imported.document, scopes: [:], now: t2)
        #expect(!settled.changedLocal && settled.document.groups[.conversion] == remote.groups[.conversion])
        // 残した値は，次にこの Mac でまとまりを変えたときに書く
        ledger = imported.ledger
        SyncMerge.noteChange(from: imported.settings, to: imported.settings.merging(["calculation": .bool(true)]) { $1 }, ledger: &ledger, now: t2)
        let exported = SyncMerge.merge(local: imported.settings.merging(["calculation": .bool(true)]) { $1 }, ledger: ledger, remote: imported.document,
                                       scopes: [:], now: t2)
        #expect(exported.document.groups[.conversion]?.values["calculation"] == .bool(true))
        for name in newFields { #expect(exported.document.groups[.conversion]?.values[name] == local[name]) }
    }

    @Test("新しいバージョンの Mac が書いた，このバージョンの知らない項目は，まとまりを書き出しても残す")
    func keepsUnknownFieldsOfNewerVersion() throws {
        let future = JSONValue.object(["enabled": .bool(true), "level": .number(3)])
        var values = SyncMerge.values(of: .conversion, in: try object())
        values["futureOption"] = future
        var remote = SyncDocument()
        remote.groups[.conversion] = .init(modifiedAt: t0, values: values)
        var ledger = SyncLedger()
        ledger.groupModifiedAt[.conversion] = t1
        // 書き出し: この Mac の方が新しい
        let exported = SyncMerge.merge(local: try object { $0.calculation = false }, ledger: ledger, remote: remote, scopes: [:], now: t2)
        #expect(exported.document.groups[.conversion]?.values["calculation"] == .bool(false))
        #expect(exported.document.groups[.conversion]?.values["futureOption"] == future)
        // 取り込み: 同期のファイルの方が新しいときは，まとまりを書き直さないので残る．この Mac の設定には入れない
        ledger.groupModifiedAt[.conversion] = .distantPast
        let imported = SyncMerge.merge(local: try object(), ledger: ledger, remote: remote, scopes: [:], now: t2)
        #expect(imported.document.groups[.conversion]?.values["futureOption"] == future)
        #expect(imported.settings["futureOption"] == nil)
        // 時刻が同じ(取り込んだあと)で中身も同じなら，同期のファイルを書き直さない
        let settled = SyncMerge.merge(local: imported.settings, ledger: imported.ledger, remote: imported.document, scopes: [:], now: t2)
        #expect(!settled.changedRemote && !settled.changedLocal)
    }

    @Test("古いキーの項目は，まとまりを書き出すときに残さない")
    func dropsLegacyFieldsOnExport() throws {
        var values = SyncMerge.values(of: .keys, in: try object())
        values[LegacyKeySettings.conversionKeysField] = .object(["commands": .object([:])])
        var remote = SyncDocument()
        remote.groups[.keys] = .init(modifiedAt: t0, values: values)
        var ledger = SyncLedger()
        ledger.groupModifiedAt[.keys] = t1
        let exported = SyncMerge.merge(local: try object(), ledger: ledger, remote: remote, scopes: [:], now: t2)
        #expect(exported.document.groups[.keys]?.values[LegacyKeySettings.conversionKeysField] == nil)
    }

    @Test("値が無いときに書かない項目(カスタムテーマの選択)は，取り込むまとまりに無ければ消す")
    func importsAbsentCustomTheme() throws {
        // nil のときに書かない項目は，この一覧にあるものだけ
        #expect(Settings.fieldNames.subtracting(try object().keys) == Settings.fieldNamesOmittedWhenNil)
        let black = try #require(HexColor("#000000"))
        let white = try #require(HexColor("#FFFFFF"))
        let theme = CustomTheme(id: "t", name: "夕焼け", base: .automatic, surface: white, text: black, textDetail: white, textMuted: black, selection: black,
                                selectionText: white, correction: black, line: black)
        let local = try object {
            $0.customThemes = [theme]
            $0.customThemeID = theme.id
        }
        #expect(local["customThemeID"] == .string(theme.id))
        // ほかの Mac が，カスタムテーマを選ばない状態にした
        var remote = SyncDocument()
        remote.groups[.appearance] = .init(modifiedAt: t2, values: SyncMerge.values(of: .appearance, in: try object { $0.customThemes = [theme] }))
        var ledger = SyncLedger()
        ledger.groupModifiedAt[.appearance] = t1
        let result = SyncMerge.merge(local: local, ledger: ledger, remote: remote, scopes: [.appearance: .synced], now: t2)
        #expect(result.settings["customThemeID"] == nil)
        let merged = try SettingsCoding.settings(from: result.settings)
        #expect(merged.customThemeID == nil)
        #expect(merged.customThemes == [theme])
    }

    @Test("この Mac だけの項目だけを変えたときは，まとまりを変えたことにしない")
    func localFieldChange() throws {
        var ledger = SyncLedger()
        SyncMerge.noteChange(from: try object(), to: try object { $0.liveConversion = false }, ledger: &ledger, localFields: ["liveConversion"], now: t1)
        #expect(ledger.groupModifiedAt[.input] == nil)
        SyncMerge.noteChange(from: try object(), to: try object { $0.punctuationCommits = true }, ledger: &ledger, localFields: ["liveConversion"], now: t1)
        #expect(ledger.groupModifiedAt[.input] == t1)
    }

    @Test("この Mac だけの項目を書く前のバージョンの同期の状態のファイルも読め，フォルダの選択を失わない")
    func readsOldSyncState() throws {
        let old = #"{"isEnabled":true,"folderName":"Dropbox","scopes":{},"ledger":{"groupModifiedAt":{},"dictionaryAddedAt":{},"dictionaryTombstones":{}}}"#
        let state = try SyncCoding.decoder.decode(SyncState.self, from: Data(old.utf8))
        #expect(state.isEnabled)
        #expect(state.folderName == "Dropbox")
        #expect(state.localFields.isEmpty)
    }

    @Test("この Mac だけのまとまりは，取り込みも書き出しもしない")
    func localScope() throws {
        var remote = SyncDocument()
        remote.groups[.appearance] = .init(modifiedAt: t2, values: SyncMerge.values(of: .appearance, in: try object { $0.theme = .neon }))
        var ledger = SyncLedger()
        ledger.groupModifiedAt[.appearance] = t1
        let result = SyncMerge.merge(local: try object { $0.theme = .washi }, ledger: ledger, remote: remote, scopes: [:], now: t2)
        #expect(try SettingsCoding.settings(from: result.settings).theme == .washi)
        #expect(result.document.groups[.appearance]?.values["theme"] == .string("neon"))
    }

    @Test("ユーザー辞書は和集合にし，削除の記録より前に登録した語は消し，あとで登録し直した語は残す")
    func dictionary() throws {
        var remote = SyncDocument()
        remote.dictionary = [
            .init(reading: "あ", word: "A", addedAt: t0),
            .init(reading: "い", word: "I", addedAt: t0),
            .init(reading: "う", word: "U", addedAt: t2),
        ]
        var ledger = SyncLedger()
        // この Mac で「い」を消し，「う」も消したが，ほかの Mac で「う」を消したあとに登録し直した
        ledger.dictionaryTombstones = [SyncMerge.key(reading: "い", word: "I"): t1, SyncMerge.key(reading: "う", word: "U"): t1]
        ledger.dictionaryAddedAt[SyncMerge.key(reading: "え", word: "E")] = t1
        let local = try object { $0.userDictionary = [UserDictionaryEntry(reading: "え", word: "E")] }
        let result = SyncMerge.merge(local: local, ledger: ledger, remote: remote, scopes: [:], now: t2)
        let words = try SettingsCoding.settings(from: result.settings).userDictionary.map(\.word)
        #expect(Set(words) == ["E", "A", "U"])
        #expect(result.document.tombstones[SyncMerge.key(reading: "い", word: "I")] == t1)
    }

    @Test("ユーザー辞書の品詞も届け，あとで品詞を変えた方を採る．品詞の無い古い語は品詞を足さずに渡す")
    func dictionaryWordClass() throws {
        var remote = SyncDocument()
        remote.dictionary = [
            .init(reading: "やまだ", word: "山田", wordClass: "surname", addedAt: t2),
            .init(reading: "あ", word: "亜", wordClass: "noun", addedAt: t0),
            .init(reading: "い", word: "井", addedAt: t0),
        ]
        var ledger = SyncLedger()
        ledger.dictionaryAddedAt[SyncMerge.key(reading: "やまだ", word: "山田")] = t1
        ledger.dictionaryAddedAt[SyncMerge.key(reading: "あ", word: "亜")] = t1
        let local = try object {
            $0.userDictionary = [UserDictionaryEntry(reading: "やまだ", word: "山田", wordClass: .place), UserDictionaryEntry(reading: "あ", word: "亜", wordClass: .adverb)]
        }
        let result = SyncMerge.merge(local: local, ledger: ledger, remote: remote, scopes: [:], now: t2)
        let entries = try SettingsCoding.settings(from: result.settings).userDictionary
        #expect(entries == [
            UserDictionaryEntry(reading: "やまだ", word: "山田", wordClass: .surname),
            UserDictionaryEntry(reading: "あ", word: "亜", wordClass: .adverb),
            UserDictionaryEntry(reading: "い", word: "井", wordClass: .properNoun),
        ])
        #expect(result.document.dictionary.map(\.wordClass) == ["surname", "adverb", nil])
    }

    @Test("品詞を変えた語は登録し直したものとして時刻を記す．品詞の無い古い語を保存し直しただけでは記さない")
    func noteWordClassChange() throws {
        var ledger = SyncLedger()
        let legacy: [String: JSONValue] = ["userDictionary": .array([.object(["reading": .string("あ"), "word": .string("亜")])])]
        let saved = try object { $0.userDictionary = [UserDictionaryEntry(reading: "あ", word: "亜", wordClass: .properNoun)] }
        SyncMerge.noteChange(from: legacy, to: saved, ledger: &ledger, now: t1)
        #expect(ledger.dictionaryAddedAt.isEmpty)
        let changed = try object { $0.userDictionary = [UserDictionaryEntry(reading: "あ", word: "亜", wordClass: .noun)] }
        SyncMerge.noteChange(from: saved, to: changed, ledger: &ledger, now: t2)
        #expect(ledger.dictionaryAddedAt[SyncMerge.key(reading: "あ", word: "亜")] == t2)
    }

    @Test("ユーザー辞書のコメントも届け，コメントを変えた語は登録し直したものとして時刻を記す")
    func dictionaryComment() throws {
        var remote = SyncDocument()
        remote.dictionary = [.init(reading: "かいしゃ", word: "会社", wordClass: "noun", comment: "本社", addedAt: t2)]
        let result = SyncMerge.merge(local: try object(), ledger: SyncLedger(), remote: remote, scopes: [:], now: t2)
        #expect(try SettingsCoding.settings(from: result.settings).userDictionary.map(\.comment) == ["本社"])
        var ledger = SyncLedger()
        let before = try object { $0.userDictionary = [UserDictionaryEntry(reading: "かいしゃ", word: "会社", comment: "本社")] }
        let after = try object { $0.userDictionary = [UserDictionaryEntry(reading: "かいしゃ", word: "会社", comment: "支社")] }
        SyncMerge.noteChange(from: before, to: after, ledger: &ledger, now: t1)
        #expect(ledger.dictionaryAddedAt[SyncMerge.key(reading: "かいしゃ", word: "会社")] == t1)
    }

    @Test("古い削除の記録は捨てる")
    func prunesTombstones() throws {
        var ledger = SyncLedger()
        ledger.dictionaryTombstones = ["old\tO": t0]
        let later = t0.addingTimeInterval(SyncMerge.tombstoneLifetime + 1)
        let result = SyncMerge.merge(local: try object(), ledger: ledger, remote: nil, scopes: [:], now: later)
        #expect(result.document.tombstones.isEmpty)
    }

    @Test("時計が遅れていても，取り込んだ語の削除と登録し直しは，取り込んだ記録より新しい時刻で記す")
    func noteDictionaryWithSlowClock() throws {
        let key = SyncMerge.key(reading: "あ", word: "A")
        var ledger = SyncLedger()
        ledger.dictionaryAddedAt[key] = t2
        let with = try object { $0.userDictionary = [UserDictionaryEntry(reading: "あ", word: "A")] }
        let without = try object { $0.userDictionary = [] }
        SyncMerge.noteChange(from: with, to: without, ledger: &ledger, now: t1)
        let removedAt = try #require(ledger.dictionaryTombstones[key])
        #expect(removedAt > t2 && ledger.dictionaryAddedAt[key] == nil)
        SyncMerge.noteChange(from: without, to: with, ledger: &ledger, now: t1)
        let addedAt = try #require(ledger.dictionaryAddedAt[key])
        #expect(addedAt > removedAt && ledger.dictionaryTombstones[key] == nil)
    }

    @Test("この Mac で変えたまとまりに時刻を記し，辞書の登録と削除を記す")
    func noteChange() throws {
        var ledger = SyncLedger()
        let old = try object { $0.userDictionary = [UserDictionaryEntry(reading: "あ", word: "A")] }
        let new = try object { $0.liveConversion = false; $0.userDictionary = [UserDictionaryEntry(reading: "い", word: "I")] }
        SyncMerge.noteChange(from: old, to: new, ledger: &ledger, now: t1)
        #expect(ledger.groupModifiedAt[.input] == t1)
        #expect(ledger.groupModifiedAt[.appearance] == nil)
        #expect(ledger.dictionaryAddedAt[SyncMerge.key(reading: "い", word: "I")] == t1)
        #expect(ledger.dictionaryTombstones[SyncMerge.key(reading: "あ", word: "A")] == t1)
    }
}

/// 本物の 0.4.4 との組み合わせは tools/sync/check_old_version.sh で確かめる．ここでは決まりを 1 つずつ確かめる
@Suite("バージョンの違う Hajime IME との同期(R-15)")
struct SyncVersionTests {
    private let t1 = Date(timeIntervalSince1970: 2_000)
    private let t2 = Date(timeIntervalSince1970: 3_000)

    private func object(_ change: (inout Settings) -> Void = { _ in }) throws -> [String: JSONValue] {
        var settings = Settings()
        change(&settings)
        return try SettingsCoding.object(of: settings)
    }

    /// change を t1 に変えて同期したあとの，この Mac の状態
    private func synced(_ group: SyncGroup, _ change: (inout Settings) -> Void) throws -> SyncMerge.Result {
        var ledger = SyncLedger()
        ledger.groupModifiedAt[group] = t1
        return SyncMerge.merge(local: try object(change), ledger: ledger, remote: nil, scopes: [group: .synced], now: t1)
    }

    @Test("0.4.4 が読めない値は 0.4.4 の同期のファイルに書かず，0.4.4 が同じまとまりを変えても失わない")
    func keepsValuesUnreadableToOldVersion() throws {
        let own = try synced(.input) { $0.inputStyle = .thumbShift; $0.romajiTable = .azik }
        #expect(own.document.groups[.input]?.values["inputStyle"] == .string("thumbShift"))
        #expect(own.legacyDocument.groups[.input]?.values["inputStyle"] == .string("romaji"))
        #expect(own.legacyDocument.groups[.input]?.values["romajiTable"] == nil)
        var legacy = own.legacyDocument
        legacy.groups[.input]?.modifiedAt = t2
        legacy.groups[.input]?.values["liveConversion"] = .bool(false)
        let merged = SyncMerge.merge(local: own.settings, ledger: own.ledger, remote: own.document, legacy: legacy, scopes: [:], now: t2)
        let settings = try SettingsCoding.settings(from: merged.settings)
        #expect(settings.liveConversion == false)
        #expect(settings.inputStyle == .thumbShift && settings.romajiTable == .azik)
        // ほかの新しいバージョンにも，合わせた値を渡す
        #expect(merged.document.groups[.input]?.modifiedAt == t2)
        #expect(merged.document.groups[.input]?.values["inputStyle"] == .string("thumbShift"))
        #expect(merged.changedRemote && !merged.changedLegacy)
    }

    @Test("0.4.4 がテーマの別の色を変えても，説明の文字の色を失わない")
    func keepsThemeDetailColor() throws {
        let color = try #require(HexColor("#336699")), black = try #require(HexColor("#000000")), white = try #require(HexColor("#FFFFFF"))
        let theme = CustomTheme(id: "t", name: "夕焼け", base: .automatic, surface: white, text: black, textDetail: color, textMuted: black,
                                selection: black, selectionText: white, correction: black, line: black)
        let own = try synced(.appearance) { $0.customThemes = [theme] }
        var legacy = own.legacyDocument
        guard case .array(let themes)? = legacy.groups[.appearance]?.values["customThemes"], case .object(var fields)? = themes.first else {
            Issue.record("テーマが無い")
            return
        }
        #expect(fields["textDetail"] == nil)
        fields["line"] = .string("#112233")
        legacy.groups[.appearance] = .init(modifiedAt: t2, values: (legacy.groups[.appearance]?.values ?? [:]).merging(["customThemes": .array([.object(fields)])]) { $1 })
        let merged = SyncMerge.merge(local: own.settings, ledger: own.ledger, remote: own.document, legacy: legacy, scopes: [.appearance: .synced], now: t2)
        let result = try SettingsCoding.settings(from: merged.settings).customThemes
        #expect(result.first?.textDetail == color && result.first?.line.hex == "#112233")
    }

    @Test("0.4.4 が同じ時刻のまま別の中身を書き戻しても，書き直さない")
    func leavesRewrittenFile() throws {
        let own = try synced(.input) { $0.inputStyle = .thumbShift }
        var legacy = own.legacyDocument
        legacy.groups[.input]?.values["slash"] = nil
        let merged = SyncMerge.merge(local: own.settings, ledger: own.ledger, remote: own.document, legacy: legacy, scopes: [:], now: t2)
        #expect(!merged.changedLocal && !merged.changedRemote && !merged.changedLegacy)
    }

    @Test("新しいバージョンの値の中の知らない部分とまとまりを，変えたところのほかは残して書き戻す")
    func keepsUnknownPartsOfNewerVersion() throws {
        let own = try synced(.symbols) { _ in }
        var remote = own.document
        guard case .array(var macros)? = remote.groups[.symbols]?.values["macros"], case .object(var macro)? = macros.last else {
            Issue.record("マクロが無い")
            return
        }
        macro["futureColor"] = .string("red")
        macros[macros.count - 1] = .object(macro)
        remote.groups[.symbols]?.values["macros"] = .array(macros)
        remote.unknownGroups["future"] = .object(["modifiedAt": .string("2030-01-01T00:00:00Z")])
        let data = try SyncCoding.encoder.encode(remote)
        remote = try SyncCoding.decoder.decode(SyncDocument.self, from: data)
        let changed = try object { $0.macros[0].isEnabled.toggle() }
        var ledger = own.ledger
        SyncMerge.noteChange(from: own.settings, to: changed, ledger: &ledger, now: t2)
        let exported = SyncMerge.merge(local: changed, ledger: ledger, remote: remote, scopes: [:], now: t2)
        guard case .array(let written)? = exported.document.groups[.symbols]?.values["macros"] else {
            Issue.record("マクロが無い")
            return
        }
        #expect(written.last == .object(macro))
        #expect(written.first != macros.first)
        #expect(exported.document.unknownGroups.keys.sorted() == ["future"])
    }

    @Test("バージョンを上げて知った項目は，時刻が同じでも同期のファイルから取り込む")
    func importsFieldsLearnedByUpgrade() throws {
        let other = try synced(.input) { $0.autoClosingBrackets = true }
        var ledger = SyncLedger()
        ledger.groupModifiedAt[.input] = t1
        ledger.knownFields[.input] = SyncGroup.input.fieldNames.filter { $0 != "autoClosingBrackets" }
        let merged = SyncMerge.merge(local: try object(), ledger: ledger, remote: other.document, legacy: other.legacyDocument, scopes: [:], now: t2)
        #expect(try SettingsCoding.settings(from: merged.settings).autoClosingBrackets)
        #expect(!merged.changedRemote)
    }

    @Test("時計が遅れていても，取り込んだあとに変えたまとまりは，取り込んだものより新しくする")
    func changeIsNewerThanImported() throws {
        var ledger = SyncLedger()
        ledger.groupModifiedAt[.input] = t2
        SyncMerge.noteChange(from: try object(), to: try object { $0.liveConversion = false }, ledger: &ledger, now: t1)
        #expect(try #require(ledger.groupModifiedAt[.input]) > t2)
    }

    @Test("ユーザー辞書の並びだけが違っても，同期のファイルを書き直さない")
    func ignoresDictionaryOrder() throws {
        let entries = [UserDictionaryEntry(reading: "あ", word: "亜"), UserDictionaryEntry(reading: "い", word: "井")]
        let own = SyncMerge.merge(local: try object { $0.userDictionary = entries }, ledger: SyncLedger(), remote: nil, scopes: [:], now: t1)
        var legacy = own.legacyDocument
        legacy.dictionary.reverse()
        let merged = SyncMerge.merge(local: own.settings, ledger: own.ledger, remote: own.document, legacy: legacy, scopes: [:], now: t2)
        #expect(!merged.changedLocal && !merged.changedRemote && !merged.changedLegacy)
    }

    @Test("既定値の違う項目は，それぞれの側で変えたときだけ変わる")
    func differentDefaults() throws {
        // 今の既定は true，0.4.4 の既定は false
        let field = "remembersRejectedCorrections"
        #expect(LegacySync.currentDefaults[field] == .bool(true) && LegacyDefaults.values[field] == .bool(false))
        let own = try synced(.conversion) { $0.calculation = false }
        #expect(own.legacyDocument.groups[.conversion]?.values["calculation"] == .bool(false))
        #expect(own.legacyDocument.groups[.conversion]?.values[field] == .bool(false))
        // 0.4.4 が別の項目を変えても，今の既定のまま
        func edited(_ result: SyncMerge.Result, _ values: [String: JSONValue]) -> SyncMerge.Result {
            var legacy = result.legacyDocument
            let time = legacy.groups[.conversion]?.modifiedAt.addingTimeInterval(60) ?? t2
            legacy.groups[.conversion] = .init(modifiedAt: time, values: (legacy.groups[.conversion]?.values ?? [:]).merging(values) { $1 })
            return SyncMerge.merge(local: result.settings, ledger: result.ledger, remote: result.document, legacy: legacy, scopes: [:], now: time)
        }
        var result = edited(own, ["calculation": .bool(true)])
        #expect(result.settings["calculation"] == .bool(true) && result.settings[field] == .bool(true))
        // 0.4.4 で今の既定と同じ値にし，元に戻すと，元に戻したことが届く
        result = edited(edited(result, [field: .bool(true)]), [field: .bool(false)])
        #expect(result.settings[field] == .bool(false))
        // 今の版で今の既定と同じ値に変えたことも，0.4.4 に届く
        let changed = result.settings.merging([field: .bool(true)]) { $1 }
        SyncMerge.noteChange(from: result.settings, to: changed, ledger: &result.ledger, now: t2)
        let exported = SyncMerge.merge(local: changed, ledger: result.ledger, remote: result.document, legacy: result.legacyDocument, scopes: [:], now: t2)
        #expect(exported.legacyDocument.groups[.conversion]?.values[field] == .bool(true))
    }

    @Test("前から使っている人の既定(PreviousDefaults)は，0.4.4 の既定値と同じ")
    func previousDefaultsMatch() {
        #expect(!LegacyDefaults.values.isEmpty)
        for (name, value) in PreviousDefaults.version23 where LegacySync.knows(name) { #expect(LegacyDefaults.values[name] == value) }
    }

    @Test("0.4.4 の同期の記録を読める")
    func readsOldLedger() throws {
        let ledger = try SyncCoding.decoder.decode(SyncLedger.self, from: Data(
            #"{"groupModifiedAt":{"input":"2026-11-20T00:00:00Z"},"dictionaryAddedAt":{},"dictionaryTombstones":{}}"#.utf8))
        #expect(ledger.groupModifiedAt.count == 1 && ledger.legacy.isEmpty && ledger.knownFields.isEmpty)
    }

    @Test("相手が変えたところだけを当てる．相手の知らない要素と項目は残し，並べ替えは相手に合わせる")
    func threeWay() {
        func rows(_ names: String...) -> JSONValue { .array(names.map(JSONValue.string)) }
        #expect(SyncThreeWay.merge(ours: rows("a", "new", "b"), base: rows("a", "b"), edited: rows("b")) == rows("new", "b"))
        #expect(SyncThreeWay.merge(ours: rows("a", "new", "b"), base: rows("a", "b"), edited: rows("a", "b", "c")) == rows("a", "new", "b", "c"))
        #expect(SyncThreeWay.merge(ours: rows("a", "new", "b"), base: rows("a", "b"), edited: rows("b", "a")) == rows("b", "new", "a"))
        let ours: JSONValue = .object(["name": .string("n"), "font": .string("f"), "new": .bool(true)])
        let base: JSONValue = .object(["name": .string("n"), "font": .string("f")])
        #expect(SyncThreeWay.merge(ours: ours, base: base, edited: .object(["name": .string("m")])) == .object(["name": .string("m"), "new": .bool(true)]))
    }
}

/// 同期のファイルを覚えておくだけの置き場所
private final class MemoryBackend: SyncBackend, @unchecked Sendable {
    var files = SyncFiles()
    func read() throws -> SyncFiles { files }
    func write(_ files: SyncFiles) throws {
        self.files = SyncFiles(current: files.current ?? self.files.current, legacy: files.legacy ?? self.files.legacy)
    }
}

@MainActor
private final class MemoryStateStore: SyncStateStoring {
    var state = SyncState()
    func save(_ state: SyncState) throws { self.state = state }
}

@MainActor
@Suite("2 台の Mac の同期")
struct SettingsSynchronizerTests {
    private func mac(_ directory: URL, _ name: String, clock: @escaping () -> Date) -> (FileSettingsStore, SettingsSynchronizer) {
        let store = FileSettingsStore(fileURL: directory.appendingPathComponent("\(name).json"))
        return (store, SettingsSynchronizer(settings: store, stateStore: MemoryStateStore(), clock: clock))
    }

    @Test("A で変えた設定と登録した語が B に届き，B で消した語は A でも消える")
    func twoMacs() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        var time = Date(timeIntervalSince1970: 10_000)
        let clock = { time }
        let backend = MemoryBackend()
        let (a, syncA) = mac(directory, "a", clock: clock)
        let (b, syncB) = mac(directory, "b", clock: clock)

        try a.update { $0.liveConversion = false; $0.userDictionary = [UserDictionaryEntry(reading: "えすきゅー", word: "hajime")] }
        try a.update { $0.theme = .neon }
        try syncA.sync(with: backend)
        time += 10
        try syncB.sync(with: backend)
        #expect(b.current.liveConversion == false)
        #expect(b.current.userDictionary.map(\.word) == ["hajime"])
        // 外観はこの Mac だけ
        #expect(b.current.theme == DefaultSettings.settings.theme)

        time += 10
        try b.update { $0.userDictionary = [] }
        try syncB.sync(with: backend)
        time += 10
        try syncA.sync(with: backend)
        #expect(a.current.userDictionary.isEmpty)
        #expect(a.current.theme == .neon)
    }

    @Test("同期のファイルが壊れていれば上書きせずに止める")
    func unreadable() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let backend = MemoryBackend()
        backend.files.legacy = Data("not json".utf8)
        let (_, sync) = mac(directory, "a", clock: Date.init)
        #expect(throws: SettingsSynchronizer.SyncError.unreadableDocument) { try sync.sync(with: backend) }
        #expect(backend.files.legacy == Data("not json".utf8))
    }

    @Test("フォルダの同期先は，新しいファイルと 0.4.4 までのファイルを分けて書いて読む")
    func folderBackend() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let backend = FolderSyncBackend(folder: directory)
        #expect(try backend.read().isEmpty)
        try backend.write(SyncFiles(current: Data("{}".utf8)))
        #expect(try backend.read() == SyncFiles(current: Data("{}".utf8)))
        // 書き直さないファイルは残す
        try backend.write(SyncFiles(legacy: Data("[]".utf8)))
        #expect(try backend.read() == SyncFiles(current: Data("{}".utf8), legacy: Data("[]".utf8)))
        #expect(FileManager.default.fileExists(atPath: directory.appendingPathComponent(FolderSyncBackend.fileName).path))
    }

    @Test("同期のファイルに書いているあいだに変えた設定と消した語も，次の同期で届く")
    func keepsChangesMadeWhileWriting() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        var time = Date(timeIntervalSince1970: 10_000)
        let clock = { time }
        let backend = MemoryBackend()
        let (a, syncA) = mac(directory, "a", clock: clock)
        let (b, syncB) = mac(directory, "b", clock: clock)
        try a.update { $0.userDictionary = [UserDictionaryEntry(reading: "えすきゅー", word: "hajime")] }

        let merged = try syncA.merge(remote: try backend.read())
        // 書き終える前に，設定を変えて語を消す(時計は同じ秒のまま)
        try a.update { $0.liveConversion.toggle(); $0.userDictionary = [] }
        try backend.write(merged.written)
        try syncA.commit(merged)
        time += 10
        try syncA.sync(with: backend)
        time += 10
        try syncB.sync(with: backend)
        #expect(b.current.liveConversion == a.current.liveConversion)
        #expect(b.current.liveConversion != DefaultSettings.settings.liveConversion)
        #expect(a.current.userDictionary.isEmpty && b.current.userDictionary.isEmpty)
    }
}
