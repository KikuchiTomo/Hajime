/// ひな形から外したキーを，バージョン 23 までに保存したキー設定の表からも外す(SettingsSchema のバージョン 23 → 24)．
/// 外すのは，ライブ変換の切り替えの ⌃⌥L．アプリのショートカット(コードの整形など)と重なり，押すとアプリに届かないままライブ変換がオフになって保存されていた．
///
/// - ひな形のまま保存した表から外す．初期設定が書き換える切り替えのキー(英数・かなの行と，無変換・変換の行)の違いは，ひな形のままとみなす
/// - 利用者が変えた表は変えない(利用者の決めたキーを変えない)
/// - Windows と Linux では，標準の表に字種の Ctrl+U などを足し，どのひな形からも再変換の Ctrl+Shift+R を外したが，保存した表では変えない．
///   ほかの行は足しも引きもしない．前から使っている人の動きを変えないため，ひな形の表そのものには替えない
/// - 表を書いていない設定には，同じように外したバージョン 23 の標準の表を書く(読むときに今の標準の表になって，キーが変わらないように)
enum StandardKeysUpgrade {
    static func upgrade(_ object: inout [String: JSONValue]) {
        guard let value = object["keymap"] else {
            object["keymap"] = LegacyKeySettings.encode(upgraded(previous(.standard)))
            return
        }
        guard let keymap = LegacyKeySettings.decode(Keymap.self, from: value),
              let upgraded = LegacyKeySettings.encode(upgraded(keymap)) else { return }
        object["keymap"] = upgraded
    }

    static func upgraded(_ keymap: Keymap) -> Keymap {
        let rows = comparable(keymap)
        guard KeymapPreset.allCases.contains(where: { comparable(previous($0)) == rows }) else { return keymap }
        var result = keymap
        result.entries.removeAll { $0 == liveConversion }
        return result
    }

    /// バージョン 23 のひな形の表．それより前のバージョンの表は，ここからさかのぼって求める(RereadingKeyUpgrade.previous など)
    static func previous(_ preset: KeymapPreset) -> Keymap {
        let added = preset == .standard ? Set(Keymap.rows(from: KeymapPreset.standardPlatformRows)) : []
        return Keymap(preset.keymap.entries.filter { $0 != reconvert && !added.contains($0) }.flatMap { entry in
            // どのひな形でも，⌃⌥L は設定を開くキーのすぐあとに，再変換の ⌃⇧R は変換キーの再変換のすぐ前にあった
            switch entry {
            case openSettings: [entry, liveConversion]
            case reconvertByHenkan: [reconvert, entry]
            default: [entry]
            }
        })
    }

    private static let openSettings = KeymapEntry(.anywhere, KeyStroke(.character(","), control: true, option: true), .openSettings)
    private static let liveConversion = KeymapEntry(.anywhere, KeyStroke(.character("l"), control: true, option: true), .toggleLiveConversion)

    private static let reconvert = KeymapEntry(.idle, KeyStroke(.character("r"), shift: true, control: true), .reconvert)
    private static let reconvertByHenkan = KeymapEntry(.idle, KeyStroke(.henkan), .reconvert)

    /// 比べるための行．並びと，初期設定が書き換える行を除く(macOS は英数・かなの行を外して後ろに足し，Windows と Linux は無変換・変換の行を足す)
    private static func comparable(_ keymap: Keymap) -> Set<KeymapEntry> {
        Set(keymap.entries.filter { entry in
            !setupEntries.contains(entry) && !(entry.state == .anywhere && setupKeys.contains(entry.stroke) && entry.command.changesMode)
        })
    }

    private static let setupKeys: Set<KeyStroke> = [KeyStroke(.eisu), KeyStroke(.kana)]
    /// 初期設定の「無変換キーと変換キーで分ける」が足す行(apps/windows/crates/settings/src/wizard.rs の SEPARATE_ROWS)
    private static let setupEntries: Set<KeymapEntry> = [
        KeymapEntry(.idle, KeyStroke(.muhenkan), .directMode), KeymapEntry(.direct, KeyStroke(.henkan), .japaneseMode),
    ]
}
