import Foundation
@testable import HajimeDomain
import Testing

@Suite("変換が分かれた所を移るキーを足す設定の引き上げ(バージョン 22 → 23)")
struct RereadingKeyUpgradeTests {
    private func upgraded(_ keymap: Keymap, from version: Int = 22) throws -> Keymap {
        var object = try SettingsCoding.object(of: Settings())
        object["keymap"] = try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(keymap))
        object[SettingsSchema.versionKey] = .number(Double(version))
        return try SettingsCoding.decode(JSONEncoder().encode(JSONValue.object(object))).keymap
    }

    private let right = KeyStroke(.right), left = KeyStroke(.left), shiftTab = KeyStroke(.tab, shift: true)

    @Test("ひな形のまま保存した表は，今のそのひな形の表にする．入力中の → ← Shift+Tab は，前のひな形では使っていない")
    func presets() throws {
        for preset in KeymapPreset.allCases {
            let previous = RereadingKeyUpgrade.previous(preset)
            #expect(previous.entries.count == StandardKeysUpgrade.previous(preset).entries.count - 3)
            for stroke in [right, left, shiftTab] { #expect(previous.command(for: stroke, in: .composing) == nil) }
            let result = try upgraded(previous)
            #expect(result == StandardKeysUpgrade.upgraded(StandardKeysUpgrade.previous(preset)))
            #expect(result.command(for: right, in: .composing) == .nextUncertainSegment)
            #expect(result.command(for: left, in: .composing) == .previousUncertainSegment)
            #expect(result.command(for: shiftTab, in: .composing) == .revertSuggestion)
            // 変換中と入力文字なしのキーは変えない
            for state in [KeymapState.converting, .idle, .direct] {
                for stroke in [right, left, shiftTab] { #expect(result.command(for: stroke, in: state) == previous.command(for: stroke, in: state)) }
            }
            #expect(try upgraded(KanjiKeyUpgrade.previous(preset), from: 21) == StandardKeysUpgrade.upgraded(StandardKeysUpgrade.previous(preset)))
        }
    }

    @Test("変えた表には，空いているキーにだけ足す．利用者の決めたキーは変えない")
    func custom() throws {
        var custom = RereadingKeyUpgrade.previous(.standard)
        custom.entries.append(KeymapEntry(.composing, right, .convert))
        let result = try upgraded(custom)
        #expect(result.command(for: right, in: .composing) == .convert)
        #expect(result.command(for: left, in: .composing) == .previousUncertainSegment)
        #expect(result.command(for: shiftTab, in: .composing) == .revertSuggestion)
    }
}
