import Foundation
@testable import HajimeDomain
import Testing

@Suite("既定を変えた項目の前の既定を書き足す設定の引き上げ(バージョン 23 → 24)")
struct PreviousDefaultsTests {
    private func decode(_ json: String) throws -> Settings {
        try SettingsCoding.decode(Data(json.utf8))
    }

    private func value(_ field: String, in settings: Settings) throws -> JSONValue? {
        try SettingsCoding.object(of: settings)[field]
    }

    @Test("古い形式のファイルに無い項目は，前の既定になる", arguments: PreviousDefaults.version23.keys.sorted())
    func missingField(field: String) throws {
        let previous = PreviousDefaults.version23[field]
        for version in [1, 5, 23] {
            #expect(try value(field, in: decode(#"{"schemaVersion": \#(version)}"#)) == previous)
        }
        // バージョンを書いていないファイルは 1
        #expect(try value(field, in: decode(#"{"liveConversion": false}"#)) == previous)
    }

    @Test("今の形式のファイルに無い項目は，今の既定になる")
    func currentVersion() throws {
        #expect(try decode(#"{"schemaVersion": \#(SettingsSchema.currentVersion)}"#) == DefaultSettings.settings)
    }

    @Test("古い形式のファイルに書いてある値は，今の既定と同じ値でも，前の既定で上書きしない")
    func keepsSavedValues() throws {
        var object = try SettingsCoding.object(of: DefaultSettings.settings)
        object[SettingsSchema.versionKey] = .number(23)
        let settings = try SettingsCoding.decode(JSONEncoder().encode(JSONValue.object(object)))
        for field in PreviousDefaults.version23.keys {
            #expect(try value(field, in: settings) == object[field])
        }
    }

    @Test("値の壊れた項目があっても，ほかの項目を読む")
    func brokenValues() throws {
        let settings = try decode(#"{"schemaVersion": 23, "convertingArrowStyle": 3, "keymap": 1, "profileRules": "x", "liveConversion": false}"#)
        #expect(!settings.liveConversion)
        #expect(!settings.keymap.entries.isEmpty)
    }

    @Test("設定を保存せずに使っていた人の設定は，前の既定．保存して読み直しても変わらない")
    func returningUser() throws {
        let settings = SettingsSchema.settingsForReturningUser()
        for (field, previous) in PreviousDefaults.version23 {
            #expect(try value(field, in: settings) == previous)
        }
        #expect(settings.schemaVersion == SettingsSchema.currentVersion)
        #expect(try SettingsCoding.decode(SettingsCoding.encode(settings)) == settings)
    }
}
