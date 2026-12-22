/// 漢字のパレットを開くキー(⌃⌥J．J は 字 の j)を，バージョン 21 までに保存したキー設定の表に足す(SettingsSchema のバージョン 21 → 22)．
///
/// - ひな形のまま保存した表は，今のそのひな形の表にする
/// - 利用者が変えた表は，漢字のパレットのキーが無く，どの状態でもそのキーが空いていれば足す．利用者の決めたキーは変えない
enum KanjiKeyUpgrade {
    static func upgrade(_ object: inout [String: JSONValue]) {
        // 表を書いていない設定は，読むときに今の標準の表になる
        guard let value = object["keymap"], let keymap = LegacyKeySettings.decode(Keymap.self, from: value) else { return }
        guard let upgraded = LegacyKeySettings.encode(upgraded(keymap)) else { return }
        object["keymap"] = upgraded
    }

    static func upgraded(_ keymap: Keymap) -> Keymap {
        if let preset = KeymapPreset.allCases.first(where: { previous($0).entries == keymap.entries }) {
            var current = StandardKeysUpgrade.previous(preset)
            current.unknownEntries = keymap.unknownEntries
            return current
        }
        var result = keymap
        for entry in added(to: .standard) where !keymap.entries.contains(where: { $0.command == entry.command })
            && KeymapState.concrete.allSatisfy({ keymap.command(for: entry.stroke, in: $0) == nil }) {
            result.entries.append(entry)
        }
        return result
    }

    /// バージョン 22 でひな形に足した行(ひな形のすべてに共通の行)
    static func added(to preset: KeymapPreset) -> [KeymapEntry] {
        StandardKeysUpgrade.previous(preset).entries.filter { $0.command == .kanjiPalette }
    }

    /// バージョン 21 のひな形の表．バージョン 22 のひな形の表(RereadingKeyUpgrade)から足した行を除いたもの
    static func previous(_ preset: KeymapPreset) -> Keymap {
        Keymap(RereadingKeyUpgrade.previous(preset).entries.filter { $0.command != .kanjiPalette })
    }
}
