/// 変換が分かれた所(読み直し)を移るキーと戻すキーを，バージョン 22 までに保存したキー設定の表に足す(SettingsSchema のバージョン 22 → 23)．
/// どのひな形も，入力中の → と ← で次と前の所へ移り，Shift+Tab で元の表記に戻す．
///
/// - ひな形のまま保存した表は，今のそのひな形の表にする
/// - 利用者が変えた表は，入力中に同じ操作が無く，入力中のそのキーが空いていれば足す．利用者の決めたキーは変えない
enum RereadingKeyUpgrade {
    private static let commands: Set<KeymapCommand> = [.nextUncertainSegment, .previousUncertainSegment, .revertSuggestion]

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
        for entry in added(to: .standard) where keymap.strokes(for: entry.command, in: .composing).isEmpty
            && keymap.command(for: entry.stroke, in: .composing) == nil {
            result.entries.append(entry)
        }
        return result
    }

    /// バージョン 23 でひな形に足した行(ひな形のすべてに共通の行)
    static func added(to preset: KeymapPreset) -> [KeymapEntry] {
        StandardKeysUpgrade.previous(preset).entries.filter(isAdded)
    }

    /// バージョン 22 のひな形の表．今のひな形の表から足した行を除いたもの
    static func previous(_ preset: KeymapPreset) -> Keymap {
        Keymap(StandardKeysUpgrade.previous(preset).entries.filter { !isAdded($0) })
    }

    private static func isAdded(_ entry: KeymapEntry) -> Bool {
        entry.state == .composing && commands.contains(entry.command)
    }
}
