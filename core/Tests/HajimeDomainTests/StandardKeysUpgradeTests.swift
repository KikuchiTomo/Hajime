import Foundation
@testable import HajimeDomain
import Testing

@Suite("ひな形から外したキーを保存した表からも外す設定の引き上げ(バージョン 23 → 24)")
struct StandardKeysUpgradeTests {
    private let liveConversionKey = KeyStroke(.character("l"), control: true, option: true)

    /// 設定の JSON を version で保存したことにして読む
    private func decoded(version: Int, _ change: (inout [String: JSONValue]) throws -> Void) throws -> Settings {
        var object = try SettingsCoding.object(of: Settings())
        try change(&object)
        object[SettingsSchema.versionKey] = .number(Double(version))
        return try SettingsCoding.decode(JSONEncoder().encode(JSONValue.object(object)))
    }

    private func upgraded(_ keymap: Keymap, version: Int = 23) throws -> Keymap {
        try decoded(version: version) { $0["keymap"] = try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(keymap)) }.keymap
    }

    private func expected(_ keymap: Keymap) -> [KeymapEntry] {
        keymap.entries.filter { $0.command != .toggleLiveConversion }
    }

    @Test("ひな形のまま保存した表からは ⌃⌥L だけを外し，ほかの行は変えない")
    func presets() throws {
        for preset in KeymapPreset.allCases {
            let previous = StandardKeysUpgrade.previous(preset)
            #expect(previous.command(for: liveConversionKey, in: .direct) == .toggleLiveConversion)
            #expect(try upgraded(previous).entries == expected(previous))
            #expect(!preset.keymap.entries.contains { $0.command == .toggleLiveConversion })
        }
    }

    @Test("初期設定で切り替えのキーを選んだ表も，ひな形のままとみなす")
    func afterSetup() throws {
        var windows = StandardKeysUpgrade.previous(.standard)
        windows.entries += [KeymapEntry(.idle, KeyStroke(.muhenkan), .directMode), KeymapEntry(.direct, KeyStroke(.henkan), .japaneseMode)]
        #expect(try upgraded(windows).entries == expected(windows))
        for style in ModeSwitchStyle.allCases {
            let mac = style.applied(to: StandardKeysUpgrade.previous(.standard))
            #expect(try upgraded(mac).entries == expected(mac))
        }
    }

    @Test("利用者が変えた表は変えない")
    func custom() throws {
        var added = StandardKeysUpgrade.previous(.standard)
        added.entries.append(KeymapEntry(.idle, KeyStroke(.function(5)), .reconvert))
        #expect(try upgraded(added) == added)
        var removed = StandardKeysUpgrade.previous(.standard)
        removed.entries.removeAll { $0.command == .openMenu }
        #expect(try upgraded(removed) == removed)
        // 切り替えのキーでも，初期設定に無い割り当ては利用者の変更
        var henkan = StandardKeysUpgrade.previous(.standard)
        henkan.entries.append(KeymapEntry(.anywhere, KeyStroke(.henkan), .japaneseMode))
        #expect(try upgraded(henkan) == henkan)
    }

    @Test("もっと古いバージョンのひな形の表も，続けて引き上げる")
    func olderVersions() throws {
        for preset in KeymapPreset.allCases {
            let result = try upgraded(BranchKeyUpgrade.previous(preset), version: 19)
            #expect(result.entries == expected(StandardKeysUpgrade.previous(preset)))
        }
    }

    @Test("表の無い設定と，読めない表の設定も読める．表の無い設定は，⌃⌥L のほかはバージョン 23 の標準の表のまま")
    func missingOrBroken() throws {
        let missing = try decoded(version: 23) { $0["keymap"] = nil }
        #expect(missing.keymap.entries == expected(StandardKeysUpgrade.previous(.standard)))
        let broken = try decoded(version: 23) { $0["keymap"] = .string("壊れた値") }
        #expect(broken.keymap == KeymapPreset.standard.keymap)
        #expect(broken.schemaVersion == SettingsSchema.currentVersion)
    }

    @Test("今のバージョンで保存した表は，⌃⌥L を割り当て直していても変えない")
    func current() throws {
        let assigned = StandardKeysUpgrade.previous(.standard)
        #expect(try upgraded(assigned, version: SettingsSchema.currentVersion) == assigned)
    }
}
